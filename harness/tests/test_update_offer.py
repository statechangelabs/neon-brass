import base64
import hashlib
import json
import os
import subprocess
import sys
import tempfile
import types
import unittest
from pathlib import Path
from unittest import mock

from scripts import update_offer

ROOT = Path(__file__).resolve().parents[2]


def manifest(version="0.2.0"):
    files = {}
    for platform, suffix in (("mac", "mac.zip"), ("windows", "windows-x86_64.zip"), ("linux", "linux-x86_64.tar.gz")):
        name = "neon-brass-%s-%s" % (version, suffix)
        files[platform] = {
            "name": name,
            "size": 1234,
            "sha256": hashlib.sha256(platform.encode()).hexdigest(),
            "url": "/download/files/%s/%s" % (version, name),
        }
    return {"version": version, "files": files}


class UpdateOffer(unittest.TestCase):
    def setUp(self):
        self.scratch_root = ROOT / ".graveyard"
        self.scratch_root.mkdir(mode=0o700, exist_ok=True)
        self.temp = tempfile.TemporaryDirectory(dir=self.scratch_root, prefix="update-offer-test-")
        self.addCleanup(self.temp.cleanup)
        self.work = Path(self.temp.name)
        self.pem = subprocess.run(
            ["openssl", "genpkey", "-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:2048"],
            check=True, capture_output=True,
        ).stdout
        self.public = subprocess.run(["openssl", "pkey", "-pubout"], input=self.pem, check=True,
                                     capture_output=True).stdout.decode("ascii")

    def assert_no_private_files(self):
        for path in self.scratch_root.rglob("*"):
            if not path.is_file():
                continue
            self.assertNotEqual(path.suffix.lower(), ".key", "signing created a key file")
            content = path.read_bytes()
            self.assertNotIn(b"-----BEGIN PRIVATE KEY-----", content, "signing wrote private PEM bytes")
            self.assertNotIn(b"-----BEGIN RSA PRIVATE KEY-----", content, "signing wrote private PEM bytes")

    def test_payload_order_and_signature_round_trip(self):
        offer = manifest()
        expires = 2_000_000_000
        payload = update_offer.offer_payload(offer, "release", expires)
        expected = (
            b"Neon Brass signed update offer v1\nkey=release\nversion=0.2.0\nexpires=2000000000\n"
            + b"mac|neon-brass-0.2.0-mac.zip|1234|" + hashlib.sha256(b"mac").hexdigest().encode() + b"|/download/files/0.2.0/neon-brass-0.2.0-mac.zip\n"
            + b"windows|neon-brass-0.2.0-windows-x86_64.zip|1234|" + hashlib.sha256(b"windows").hexdigest().encode() + b"|/download/files/0.2.0/neon-brass-0.2.0-windows-x86_64.zip\n"
            + b"linux|neon-brass-0.2.0-linux-x86_64.tar.gz|1234|" + hashlib.sha256(b"linux").hexdigest().encode() + b"|/download/files/0.2.0/neon-brass-0.2.0-linux-x86_64.tar.gz\n"
        )
        self.assertEqual(payload, expected)
        openssl_calls = []
        real_run = subprocess.run
        scratch_entries = set(self.scratch_root.iterdir())

        def run_and_record(args, *pos, **kwargs):
            self.assert_no_private_files()
            self.assertEqual(set(self.scratch_root.iterdir()), scratch_entries)
            key_path = args[-1]
            self.assertRegex(key_path, r"^/dev/fd/\d+$")
            self.assertFalse(Path(key_path).is_file())
            self.assertIn(int(key_path.rsplit("/", 1)[1]), kwargs.get("pass_fds", ()))
            openssl_calls.append((list(args), kwargs.get("input")))
            return real_run(args, *pos, **kwargs)

        with mock.patch.object(update_offer.subprocess, "run", side_effect=run_and_record), \
                mock.patch.object(update_offer.tempfile, "TemporaryDirectory", side_effect=AssertionError("signing must not create temp files")):
            signed = update_offer.sign_offer(offer, "release", expires, self.pem)
        self.assertTrue(openssl_calls)
        self.assertTrue(all("PRIVATE KEY" not in " ".join(args) for args, _ in openssl_calls))
        self.assertEqual(len(openssl_calls), 1)
        args, piped_payload = openssl_calls[0]
        self.assertEqual(args[:5], ["openssl", "dgst", "-sha256", "-binary", "-sign"])
        self.assertEqual(piped_payload, payload)
        self.assert_no_private_files()
        self.assertEqual(set(self.scratch_root.iterdir()), scratch_entries)
        self.assertEqual(set(signed["signature"]), {"key", "expires_at", "value"})
        self.assertEqual(signed["signature"]["key"], "release")
        self.assertEqual(signed["signature"]["expires_at"], expires)
        self.assertEqual(base64.b64decode(signed["signature"]["value"], validate=True).__len__(), 256)
        signature_path = self.work / "signature.bin"
        signature_path.write_bytes(base64.b64decode(signed["signature"]["value"]))
        payload_path = self.work / "payload"
        payload_path.write_bytes(payload)
        (self.work / "public.pem").write_text(self.public, encoding="ascii")
        check = subprocess.run(["openssl", "dgst", "-sha256", "-verify", str(self.work / "public.pem"), "-signature", str(signature_path), str(payload_path)],
                               check=True, capture_output=True, text=True)
        self.assertIn("Verified OK", check.stdout)
        self.assertNotIn(b"PRIVATE KEY", str(signed).encode())

    def test_incomplete_or_ambiguous_offer_is_not_signed(self):
        dated_preview = manifest("2027.01.02-0752df8")
        self.assertTrue(update_offer.VERSION_RE.fullmatch(dated_preview["version"]))
        self.assertTrue(update_offer.offer_payload(dated_preview, "release", 2_000_000_000))
        hashed_preview = manifest("0.1.21-preview.0752df8")
        signed_preview = update_offer.sign_offer(hashed_preview, "release", 2_000_000_000, self.pem)
        self.assertTrue(update_offer.verify_offer(signed_preview, {"release": self.public}, 1_900_000_000)["ok"])
        self.assertFalse(update_offer.VERSION_RE.fullmatch("0.2.0-preview.abc"))
        for change in (
            lambda m: m["files"].pop("windows"),
            lambda m: m["files"]["linux"].update(size=True),
            lambda m: m["files"]["mac"].update(url="/download/files/0.2.0/x.zip?next=evil"),
            lambda m: m["files"]["linux"].update(url="/download/files/0.2.0/../x.zip"),
        ):
            bad = manifest()
            change(bad)
            with self.assertRaises(update_offer.OfferSignatureError):
                update_offer.offer_payload(bad, "release", 2_000_000_000)

    def test_signing_never_creates_private_key_files(self):
        scratch_entries = set(self.scratch_root.iterdir())
        update_offer.sign_offer(manifest(), "release", 2_000_000_000, self.pem)
        self.assertEqual(set(self.scratch_root.iterdir()), scratch_entries)
        self.assert_no_private_files()

    def test_windows_fallback_passes_the_pem_to_cryptography_in_memory(self):
        calls = []

        class FakeRSAKey:
            def sign(self, payload, padding, algorithm):
                calls.append((payload, padding, algorithm))
                return b"disposable signature"

        cryptography = types.ModuleType("cryptography")
        cryptography.__path__ = []
        hazmat = types.ModuleType("cryptography.hazmat")
        hazmat.__path__ = []
        primitives = types.ModuleType("cryptography.hazmat.primitives")
        primitives.__path__ = []
        asymmetric = types.ModuleType("cryptography.hazmat.primitives.asymmetric")
        asymmetric.__path__ = []
        hashes = types.ModuleType("cryptography.hazmat.primitives.hashes")
        hashes.SHA256 = lambda: "SHA256"
        serialization = types.ModuleType("cryptography.hazmat.primitives.serialization")
        serialization.load_pem_private_key = lambda data, password=None: (self.assertEqual(data, self.pem) or FakeRSAKey())
        padding = types.ModuleType("cryptography.hazmat.primitives.asymmetric.padding")
        padding.PKCS1v15 = lambda: "PKCS1v15"
        rsa = types.ModuleType("cryptography.hazmat.primitives.asymmetric.rsa")
        rsa.RSAPrivateKey = FakeRSAKey
        primitives.hashes, primitives.serialization = hashes, serialization
        asymmetric.padding, asymmetric.rsa = padding, rsa
        hazmat.primitives, primitives.asymmetric = primitives, asymmetric
        cryptography.hazmat = hazmat
        modules = {
            "cryptography": cryptography,
            "cryptography.hazmat": hazmat,
            "cryptography.hazmat.primitives": primitives,
            "cryptography.hazmat.primitives.hashes": hashes,
            "cryptography.hazmat.primitives.serialization": serialization,
            "cryptography.hazmat.primitives.asymmetric": asymmetric,
            "cryptography.hazmat.primitives.asymmetric.padding": padding,
            "cryptography.hazmat.primitives.asymmetric.rsa": rsa,
        }
        scratch_entries = set(self.scratch_root.iterdir())
        payload = update_offer.offer_payload(manifest(), "release", 2_000_000_000)
        with mock.patch.dict(sys.modules, modules):
            signature = update_offer._sign_with_cryptography(payload, self.pem)
        self.assertEqual(signature, b"disposable signature")
        self.assertEqual(calls, [(payload, "PKCS1v15", "SHA256")])
        self.assertEqual(set(self.scratch_root.iterdir()), scratch_entries)
        self.assert_no_private_files()

    def test_keyboard_interrupt_and_process_errors_close_the_key_pipe_without_files(self):
        for error in (OSError("disposable OpenSSL failure"), KeyboardInterrupt()):
            key_fds = []

            def fail_after_pipe(args, **kwargs):
                key_fd = int(args[-1].rsplit("/", 1)[1])
                key_fds.append(key_fd)
                self.assertIn(key_fd, kwargs.get("pass_fds", ()))
                self.assert_no_private_files()
                raise error

            with mock.patch.object(update_offer.subprocess, "run", side_effect=fail_after_pipe):
                expected = update_offer.OfferSignatureError if isinstance(error, OSError) else KeyboardInterrupt
                with self.assertRaises(expected):
                    update_offer.sign_offer(manifest(), "release", 2_000_000_000, self.pem)
            self.assertEqual(len(key_fds), 1)
            with self.assertRaises(OSError):
                os.fstat(key_fds[0])
            self.assert_no_private_files()

    def test_cli_reads_private_material_from_stdin_and_outputs_only_the_signed_manifest(self):
        source = self.work / "manifest.json"
        source.write_text(json.dumps(manifest()), encoding="utf-8")
        run = subprocess.run(["python3", str(ROOT / "scripts" / "update_offer.py"), str(source), "--key=release", "--expires-at=2000000000"],
                             input=self.pem, capture_output=True, text=False, cwd=ROOT)
        self.assertEqual(run.returncode, 0, run.stderr.decode("utf-8", errors="replace"))
        self.assertNotIn(b"PRIVATE KEY", run.stdout)
        self.assertEqual(json.loads(run.stdout)["signature"]["key"], "release")

    def test_verification_checks_signature_and_expiry_for_current_and_rollback_offers(self):
        trusted = {"release": self.public}
        current = update_offer.sign_offer(manifest("0.2.0"), "release", 2_000_000_100, self.pem)
        rollback = update_offer.sign_offer(manifest("0.1.9"), "release", 2_000_000_100, self.pem)
        self.assertTrue(update_offer.verify_offer(current, trusted, 2_000_000_000)["ok"])
        self.assertTrue(update_offer.verify_offer(rollback, trusted, 2_000_000_000)["ok"])
        expired = dict(rollback, signature=dict(rollback["signature"], expires_at=1_999_999_999))
        self.assertFalse(update_offer.verify_offer(expired, trusted, 2_000_000_000)["ok"])
        tampered = dict(current, version="0.2.1")
        self.assertFalse(update_offer.verify_offer(tampered, trusted, 2_000_000_000)["ok"])
        self.assertFalse(update_offer.verify_offer(current, {"release": "not a PEM"}, 2_000_000_000)["ok"])


if __name__ == "__main__":
    unittest.main()
