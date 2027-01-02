#!/usr/bin/env python3
"""Build and publish the desktop-offer manifest schema used by the updater and rollback gate."""
import hashlib
import json
import os
import sys
import time


def bundle_manifest(out, version, commit, godot, previous, entries, built_at=None):
    files = {}
    for item in entries:
        platform, name = item.split("=", 1)
        path = os.path.join(out, name)
        digest = hashlib.sha256()
        with open(path, "rb") as source:
            for chunk in iter(lambda: source.read(1 << 20), b""):
                digest.update(chunk)
        files[platform] = {"name": name, "size": os.path.getsize(path), "sha256": digest.hexdigest()}
    return {"version": version, "commit": commit, "godot": godot,
            "built_at": built_at or time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
            "previous": previous or "", "files": files}


def published_manifest(manifest, channel, previous, published_at=None):
    result = json.loads(json.dumps(manifest))
    result["channel"] = channel
    result["published_at"] = published_at or time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    result["previous"] = previous or ""
    prefix = "/download/" if channel == "latest" else "/download/%s/" % channel
    for platform, file in result["files"].items():
        file["key"] = "desktop/%s/%s" % (result["version"], file["name"])
        file["url"] = "/download/files/%s/%s" % (result["version"], file["name"])
        file["download"] = prefix + platform
    return result


def previous_for_deploy(version, previous_manifest):
    """Preserve the true predecessor on a same-version redeploy instead of pointing to itself."""
    if not isinstance(previous_manifest, dict):
        return ""
    old_version = str(previous_manifest.get("version", ""))
    if not old_version:
        return ""
    return str(previous_manifest.get("previous", "") or "") if version == old_version else old_version


def main(argv=None):
    args = list(sys.argv[1:] if argv is None else argv)
    if not args:
        raise SystemExit("usage: desktop_manifest.py bundle|publish ...")
    if args[0] == "bundle" and len(args) >= 7:
        _, out, version, commit, godot, previous, *entries = args
        result = bundle_manifest(out, version, commit, godot, previous, entries)
    elif args[0] == "publish" and len(args) == 4:
        _, path, channel, previous = args
        with open(path, encoding="utf-8") as source:
            result = published_manifest(json.load(source), channel, previous)
    elif args[0] == "previous" and len(args) == 3:
        _, version, path = args
        previous_manifest = None
        if path and os.path.isfile(path) and os.path.getsize(path):
            with open(path, encoding="utf-8") as source:
                previous_manifest = json.load(source)
        sys.stdout.write(previous_for_deploy(version, previous_manifest) + "\n")
        return 0
    else:
        raise SystemExit("invalid desktop_manifest.py arguments")
    json.dump(result, sys.stdout, indent=2)
    sys.stdout.write("\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
