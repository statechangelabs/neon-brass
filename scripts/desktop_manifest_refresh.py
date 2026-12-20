#!/usr/bin/env python3
"""Bring manifest.json back in step with the package files after a signing step rewrote them (#111).

  python3 scripts/desktop_manifest_refresh.py export/desktop [--signed=mac,windows]

Recomputes every file's size and SHA-256 and, for --signed, records which platforms' packages carry
a publisher signature (`"signed": {"mac": true, ...}`, informational: the game's updater ignores it).
"""
import hashlib, json, os, sys


def main(argv):
    args = [a for a in argv if not a.startswith("--")]
    signed = []
    for a in argv:
        if a.startswith("--signed="):
            signed = [p for p in a.split("=", 1)[1].split(",") if p]
    if len(args) != 1:
        print(__doc__, file=sys.stderr)
        return 2
    out = args[0]
    path = os.path.join(out, "manifest.json")
    with open(path) as f:
        manifest = json.load(f)
    for platform, entry in manifest["files"].items():
        pkg = os.path.join(out, entry["name"])
        h = hashlib.sha256()
        with open(pkg, "rb") as f:
            for chunk in iter(lambda: f.read(1 << 20), b""):
                h.update(chunk)
        entry["size"] = os.path.getsize(pkg)
        entry["sha256"] = h.hexdigest()
    manifest["signed"] = {p: (p in signed) for p in manifest["files"]}
    with open(path, "w") as f:
        json.dump(manifest, f, indent=2)
        f.write("\n")
    print("desktop_manifest_refresh:", ", ".join(f"{p}={'signed' if manifest['signed'][p] else 'unsigned'}" for p in manifest["signed"]))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
