#!/usr/bin/env python3
"""Sign a disposable offer with OpenSSL and run the Godot updater suite against it."""
import hashlib
import json
import os
import shutil
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
import sys
sys.path.insert(0, str(ROOT / "scripts"))
import update_offer


def make_manifest(version="0.2.0"):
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


def main():
    godot = os.environ.get("GODOT", "godot")
    if not (shutil.which(godot) or Path(godot).is_file()):
        raise SystemExit("test_update_signature_interop: Godot 4.7 is required")
    scratch = ROOT / ".graveyard"
    scratch.mkdir(mode=0o700, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=scratch, prefix="update-signature-interop-") as directory:
        work = Path(directory)
        trusted_keys = {}
        private_keys = {}
        for key_id, bits in (("release", 2048), ("recovery", 3072)):
            private = work / (key_id + ".private.pem")
            public = work / (key_id + ".public.pem")
            subprocess.run(["openssl", "genpkey", "-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:%d" % bits, "-out", str(private)],
                           check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            os.chmod(private, 0o600)
            subprocess.run(["openssl", "pkey", "-in", str(private), "-pubout", "-out", str(public)],
                           check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            os.chmod(public, 0o600)
            private_keys[key_id] = private.read_bytes()
            trusted_keys[key_id] = public.read_text(encoding="ascii")
        now_unix = 2_000_000_000
        expiry = now_unix + 30 * 86400
        cases = []
        for key_id in ("release", "recovery"):
            offer = update_offer.sign_offer(make_manifest(), key_id, expiry, private_keys[key_id])
            payload = update_offer.offer_payload(offer, key_id, expiry).decode("ascii")
            cases.append({"manifest": offer, "payload": payload, "key_id": key_id, "now_unix": now_unix, "expect_update": True})
        preview = update_offer.sign_offer(make_manifest("0.1.21-preview.0752df8"), "release", expiry, private_keys["release"])
        preview_payload = update_offer.offer_payload(preview, "release", expiry).decode("ascii")
        cases.append({"manifest": preview, "payload": preview_payload, "key_id": "release",
                      "now_unix": now_unix, "expect_update": False})
        fixture_path = work / "fixture.json"
        fixture_path.write_text(json.dumps({"cases": cases, "trusted_keys": trusted_keys}), encoding="utf-8")
        env = dict(os.environ, NB_TEST_UPDATE_SIGNATURE_FIXTURE=str(fixture_path))
        run = subprocess.run([godot, "--headless", "--path", str(ROOT / "game"), "-s", "res://ai/tests/update_offer_interop.gd"],
                             env=env, cwd=ROOT, capture_output=True, text=True)
        if run.stdout:
            print(run.stdout, end="")
        if run.stderr:
            print(run.stderr, end="", file=sys.stderr)
        if run.returncode:
            raise SystemExit(run.returncode)
    print("test_update_signature_interop: 2048-bit release and 3072-bit recovery OpenSSL keys and fixture removed")


if __name__ == "__main__":
    main()
