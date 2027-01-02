import base64
import hashlib
import json
import os
import subprocess
import tempfile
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
        self.before = set(self.scratch_root.iterdir())
        self.temp = tempfile.TemporaryDirectory(dir=self.scratch_root, prefix="update-offer-test-")
        self.addCleanup(self.temp.cleanup)
        self.work = Path(self.temp.name)
        self.key = self.work / "private.pem"
        self.public = self.work / "public.pem"
        subprocess.run(
            ["openssl", "genpkey", "-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:2048", "-out", str(self.key)],
            check=True,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        os.chmod(self.key, 0o600)
        subprocess.run(["openssl", "pkey", "-in", str(self.key), "-pubout", "-out", str(self.public)], check=True,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.pem = self.key.read_bytes()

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

        def run_and_record(args, *pos, **kwargs):
            openssl_calls.append((list(args), kwargs.get("input"), Path(args[5]).is_file()))
            return real_run(args, *pos, **kwargs)

        with mock.patch.object(update_offer.subprocess, "run", side_effect=run_and_record):
            signed = update_offer.sign_offer(offer, "release", expires, self.pem)
        self.assertTrue(openssl_calls)
        self.assertTrue(all("/dev/stdin" not in " ".join(args) for args, _, _ in openssl_calls))
        self.assertEqual(len(openssl_calls), 1)
        args, piped_payload, key_existed_during_signing = openssl_calls[0]
        self.assertEqual(args[:5], ["openssl", "dgst", "-sha256", "-binary", "-sign"])
        self.assertTrue(key_existed_during_signing)
        self.assertEqual(piped_payload, payload)
        self.assertEqual(set(signed["signature"]), {"key", "expires_at", "value"})
        self.assertEqual(signed["signature"]["key"], "release")
        self.assertEqual(signed["signature"]["expires_at"], expires)
        self.assertEqual(base64.b64decode(signed["signature"]["value"], validate=True).__len__(), 256)
        signature_path = self.work / "signature.bin"
        signature_path.write_bytes(base64.b64decode(signed["signature"]["value"]))
        payload_path = self.work / "payload"
        payload_path.write_bytes(payload)
        check = subprocess.run(["openssl", "dgst", "-sha256", "-verify", str(self.public), "-signature", str(signature_path), str(payload_path)],
                               check=True, capture_output=True, text=True)
        self.assertIn("Verified OK", check.stdout)
        self.assertNotIn(b"PRIVATE KEY", str(signed).encode())

    def test_incomplete_or_ambiguous_offer_is_not_signed(self):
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

    def test_private_key_tempfiles_are_removed(self):
        # The temporary PEM key, signature and payload files are all gone on return.
        update_offer.sign_offer(manifest(), "release", 2_000_000_000, self.pem)
        self.assertEqual(set(self.scratch_root.iterdir()), self.before | {Path(self.temp.name)})

    def test_cli_reads_private_material_from_stdin_and_outputs_only_the_signed_manifest(self):
        source = self.work / "manifest.json"
        source.write_text(json.dumps(manifest()), encoding="utf-8")
        run = subprocess.run(["python3", str(ROOT / "scripts" / "update_offer.py"), str(source), "--key=release", "--expires-at=2000000000"],
                             input=self.pem, capture_output=True, text=False, cwd=ROOT)
        self.assertEqual(run.returncode, 0, run.stderr.decode("utf-8", errors="replace"))
        self.assertNotIn(b"PRIVATE KEY", run.stdout)
        self.assertEqual(json.loads(run.stdout)["signature"]["key"], "release")

    def test_verification_checks_signature_and_expiry_for_current_and_rollback_offers(self):
        with open(self.public, encoding="ascii") as f:
            trusted = {"release": f.read()}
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
