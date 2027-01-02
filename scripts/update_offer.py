#!/usr/bin/env python3
"""Canonical signed update offers. Private PEM text is accepted only in memory and never logged or written to disk."""
import base64
import os
import re
import subprocess
import sys
import tempfile
import time
from pathlib import Path

DOMAIN = b"Neon Brass signed update offer v1\n"
PLATFORMS = ("mac", "windows", "linux")
NAME_RE = re.compile(r"^neon-brass-[0-9A-Za-z._-]+\.(?:zip|tar\.gz)$")
VERSION_RE = re.compile(r"^(?:\d{1,9}\.\d{1,9}\.\d{1,9}|\d{4}\.\d{2}\.\d{2}-[0-9A-Fa-f]{7}|\d{1,9}\.\d{1,9}\.\d{1,9}-preview\.[0-9A-Fa-f]{7})$")
SHA_RE = re.compile(r"^[0-9a-fA-F]{64}$")
PATH_RE = re.compile(r"^/[A-Za-z0-9/._-]+$")
MAX_PACKAGE_BYTES = 600 * 1024 * 1024


class OfferSignatureError(ValueError):
    pass


def offer_payload(manifest, key_id, expires_at):
    """The byte encoding verified by game/runner/updater.gd."""
    if key_id not in ("release", "recovery"):
        raise OfferSignatureError("unknown update signing key")
    version = manifest.get("version") if isinstance(manifest, dict) else None
    if not isinstance(version, str) or not VERSION_RE.fullmatch(version):
        raise OfferSignatureError("signed update version is invalid")
    if type(expires_at) is not int or expires_at <= 0:
        raise OfferSignatureError("signed update expiry is invalid")
    files = manifest.get("files")
    if not isinstance(files, dict):
        raise OfferSignatureError("signed update files are missing")

    rows = []
    for platform in PLATFORMS:
        file = files.get(platform)
        if not isinstance(file, dict):
            raise OfferSignatureError("signed update is missing a platform")
        name, size, digest, path = (file.get("name"), file.get("size"), file.get("sha256"), file.get("url"))
        if not isinstance(name, str) or not NAME_RE.fullmatch(name):
            raise OfferSignatureError("signed update package name is invalid")
        if type(size) is not int or size <= 0 or size > MAX_PACKAGE_BYTES:
            raise OfferSignatureError("signed update package size is invalid")
        if not isinstance(digest, str) or not SHA_RE.fullmatch(digest):
            raise OfferSignatureError("signed update package hash is invalid")
        if not isinstance(path, str) or not PATH_RE.fullmatch(path):
            raise OfferSignatureError("signed update package path is invalid")
        if ".." in path or "//" in path:
            raise OfferSignatureError("signed update package path is invalid")
        rows.append("%s|%s|%d|%s|%s\n" % (platform, name, size, digest.lower(), path))
    return DOMAIN + ("key=%s\nversion=%s\nexpires=%d\n" % (key_id, version, expires_at)).encode("ascii") + "".join(rows).encode("ascii")


def _sign_with_openssl_pipe(payload, key_bytes, openssl):
    """Use an inherited anonymous pipe for the PEM and stdin for the public offer payload."""
    if len(key_bytes) > 4096:
        raise OfferSignatureError("update signing key is too large")
    read_fd, write_fd = os.pipe()
    try:
        pending = memoryview(key_bytes)
        while pending:
            pending = pending[os.write(write_fd, pending):]
        os.close(write_fd)
        write_fd = -1
        result = subprocess.run(
            [openssl, "dgst", "-sha256", "-binary", "-sign", "/dev/fd/%d" % read_fd],
            input=payload,
            capture_output=True,
            check=True,
            timeout=30,
            pass_fds=(read_fd,),
        )
        return result.stdout
    finally:
        os.close(read_fd)
        if write_fd >= 0:
            os.close(write_fd)


def _sign_with_cryptography(payload, key_bytes):
    """Native Windows fallback: pyca/cryptography parses and signs from PEM bytes in memory."""
    try:
        from cryptography.hazmat.primitives import hashes, serialization
        from cryptography.hazmat.primitives.asymmetric import padding, rsa
    except ImportError:
        raise OfferSignatureError("zero-disk signing on Windows requires cryptography") from None
    try:
        key = serialization.load_pem_private_key(key_bytes, password=None)
        if not isinstance(key, rsa.RSAPrivateKey):
            raise OfferSignatureError("update signing key is not RSA")
        return key.sign(payload, padding.PKCS1v15(), hashes.SHA256())
    except OfferSignatureError:
        raise
    except Exception:
        raise OfferSignatureError("in-memory RSA signing failed") from None


def sign_offer(manifest, key_id, expires_at, private_key_pem, openssl="openssl"):
    """Return an RSA-SHA256 signature without putting private PEM bytes on disk."""
    payload = offer_payload(manifest, key_id, expires_at)
    key_bytes = private_key_pem.encode("utf-8") if isinstance(private_key_pem, str) else bytes(private_key_pem)
    if b"-----BEGIN " not in key_bytes or b"PRIVATE KEY-----" not in key_bytes:
        raise OfferSignatureError("update signing key is not PEM")
    try:
        signed_bytes = _sign_with_cryptography(payload, key_bytes) if os.name == "nt" else _sign_with_openssl_pipe(payload, key_bytes, openssl)
    except OfferSignatureError:
        raise
    except Exception:
        raise OfferSignatureError("OpenSSL could not sign the update offer") from None
    result = dict(manifest)
    result["signature"] = {
        "key": key_id,
        "expires_at": expires_at,
        "value": base64.b64encode(signed_bytes).decode("ascii"),
    }
    return result


def verify_offer(manifest, trusted_keys, now_unix=None, openssl="openssl"):
    """Verify an offer signature and expiry with a pinned public key; never reveal key material."""
    import time

    failed = {"ok": False, "error": "update offer signature or expiry is invalid"}
    if not isinstance(manifest, dict) or not isinstance(trusted_keys, dict):
        return failed
    signature = manifest.get("signature")
    if not isinstance(signature, dict):
        return failed
    key_id = signature.get("key")
    expires_at = signature.get("expires_at")
    value = signature.get("value")
    if key_id not in ("release", "recovery") or type(expires_at) is not int or not isinstance(value, str):
        return failed
    if expires_at <= (int(time.time()) if now_unix is None else int(now_unix)):
        return failed
    public_key = trusted_keys.get(key_id)
    if not isinstance(public_key, str) or "-----BEGIN PUBLIC KEY-----" not in public_key:
        return failed
    try:
        payload = offer_payload(manifest, key_id, expires_at)
        raw_signature = base64.b64decode(value, validate=True)
        if not raw_signature:
            return failed
        scratch = Path(__file__).resolve().parents[1] / ".graveyard"
        scratch.mkdir(mode=0o700, exist_ok=True)
        with tempfile.TemporaryDirectory(prefix="update-offer-verify-", dir=scratch) as directory:
            public_path = Path(directory) / "trusted.pub"
            data_path = Path(directory) / "offer.data"
            signature_path = Path(directory) / "offer.sig"
            public_path.write_text(public_key, encoding="ascii")
            data_path.write_bytes(payload)
            signature_path.write_bytes(raw_signature)
            checked = subprocess.run(
                [openssl, "dgst", "-sha256", "-verify", str(public_path), "-signature", str(signature_path), str(data_path)],
                capture_output=True, check=False, timeout=30,
            )
    except (OSError, ValueError, subprocess.SubprocessError, OfferSignatureError):
        return failed
    if checked.returncode != 0 or b"Verified OK" not in checked.stdout:
        return failed
    return {"ok": True, "error": ""}


def main(argv=None):
    import argparse
    import json

    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", help="local manifest JSON; output is a signed JSON manifest on stdout")
    parser.add_argument("--key", choices=("release", "recovery"), default="release")
    parser.add_argument("--expires-at", type=int, default=0, help="Unix seconds; default is one year from now")
    args = parser.parse_args(argv)
    try:
        manifest = json.loads(Path(args.manifest).read_text(encoding="utf-8"))
        pem = sys.stdin.buffer.read()
        expiry = args.expires_at or int(time.time()) + 365 * 86400
        signed = sign_offer(manifest, args.key, expiry, pem)
    except (OSError, ValueError, OfferSignatureError):
        print("update_offer: could not sign manifest", file=sys.stderr)
        return 1
    json.dump(signed, sys.stdout, indent=2)
    sys.stdout.write("\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
