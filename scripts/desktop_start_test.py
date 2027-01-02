#!/usr/bin/env python3
"""Start a new desktop package on this machine before any player gets it (docs/release-command.md).

  python3 scripts/desktop_start_test.py --platform=linux --package=<new> --manifest=<its manifest.json> \\
      --old=<package or https address of the version players have> --old-sha256=<...> --expect-hash=<...> --out=<folder>

  start    scripts/desktop_check.py: checksum, a headless match with the same final hash as the editor's on the
           same commit, the menu, and the menu drawn, whose picture must show something
  update   scripts/desktop_update_test.py: the version players have updates itself to the new one, and refuses a
           damaged, a cut off and a foreign package

--parts=start or --parts=update runs one of them. The folder then holds result.json, menu.png and a log of each part.
Exit 0 when all passed. Standard library only: it runs on a fresh machine with Python on it, next to those two scripts.
"""
import argparse
import hashlib
import json
import os
import shutil
import struct
import subprocess
import sys
import time
import urllib.request
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))


def picture(path):
    """(width, height, how many different colours of a coarse sample) of an 8-bit RGB or RGBA PNG. An empty picture has
    one colour or a handful; the menu has hundreds."""
    with open(path, "rb") as f:
        data = f.read()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("not a PNG")
    pos, packed, head = 8, b"", None
    while pos < len(data):
        size, kind = struct.unpack(">I4s", data[pos:pos + 8])
        body = data[pos + 8:pos + 8 + size]
        if kind == b"IHDR":
            head = struct.unpack(">IIBBBBB", body)
        elif kind == b"IDAT":
            packed += body
        pos += 12 + size
    width, height, depth, colour, _, _, interlaced = head
    if depth != 8 or colour not in (2, 6) or interlaced:
        raise ValueError("a kind of PNG this does not read")
    bpp = 3 if colour == 2 else 4
    raw, stride, before, seen = zlib.decompress(packed), width * bpp, bytearray(width * bpp), set()
    for y in range(height):
        start = y * (stride + 1)
        how, line = raw[start], bytearray(raw[start + 1:start + 1 + stride])
        if how == 2:
            for i in range(stride):
                line[i] = (line[i] + before[i]) & 255
        elif how:
            for i in range(stride):
                a = line[i - bpp] if i >= bpp else 0
                b = before[i]
                if how == 1:
                    guess = a
                elif how == 3:
                    guess = (a + b) // 2
                else:
                    c = before[i - bpp] if i >= bpp else 0
                    pa, pb, pc = abs(b - c), abs(a - c), abs(a + b - 2 * c)
                    guess = a if pa <= pb and pa <= pc else b if pb <= pc else c
                line[i] = (line[i] + guess) & 255
        if y % 8 == 0:
            for x in range(0, stride, bpp * 8):
                seen.add((line[x] >> 3, line[x + 1] >> 3, line[x + 2] >> 3))
        before = line
    return width, height, len(seen)


def fetch(where, sha, folder):
    """The package at a path or an https address, with its checksum compared."""
    path = where
    if where.startswith("https://"):
        path = os.path.join(folder, where.rsplit("/", 1)[1])
        req = urllib.request.Request(where, headers={"User-Agent": "neon-brass-desktop-check"})
        with urllib.request.urlopen(req, timeout=300) as r, open(path, "wb") as f:
            for chunk in iter(lambda: r.read(1 << 20), b""):
                f.write(chunk)
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    if sha and h.hexdigest() != sha:
        raise ValueError("%s does not have the checksum it should have" % os.path.basename(path))
    return path


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--platform", required=True, choices=["mac", "windows", "linux"])
    ap.add_argument("--package", required=True)
    ap.add_argument("--manifest", required=True)
    ap.add_argument("--current-manifest", help="the exact current signed offer, used for the no-update scenario")
    ap.add_argument("--old", required=True)
    ap.add_argument("--old-sha256", default="")
    ap.add_argument("--expect-hash", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--parts", default="start,update")
    ap.add_argument("--no-picture", action="store_true", help="for a machine that cannot draw: says so in the result")
    a = ap.parse_args()
    out = os.path.abspath(a.out)
    os.makedirs(out, exist_ok=True)
    result = {"platform": a.platform, "ok": False, "failures": [], "seconds": {}}

    def part(name, script, *args):
        began, report, log = time.time(), os.path.join(out, name + ".json"), os.path.join(out, name + ".log")
        with open(log, "w") as f:
            code = subprocess.call([sys.executable, os.path.join(HERE, script), "--platform=" + a.platform, "--workdir=" + os.path.join(out, name),
                                    "--json-out=" + report, *args], stdout=f, stderr=subprocess.STDOUT)
        result["seconds"][name] = round(time.time() - began)
        result[name] = json.load(open(report)) if os.path.isfile(report) else {}
        if not code:  # the copies of the game it unpacked; kept when there is something to look into
            shutil.rmtree(os.path.join(out, name), ignore_errors=True)
        if code or not result[name].get("ok"):
            why = result[name].get("failures") or [open(log, errors="replace").read()[-1500:]]
            result["failures"] += ["%s: %s" % (name, w) for w in why]

    parts = a.parts.split(",")
    if "start" in parts:
        shot = os.path.join(out, "menu.png")
        part("start", "desktop_check.py", "--package=" + os.path.abspath(a.package), "--manifest=" + a.manifest,
             "--expect-hash=" + a.expect_hash, *([] if a.no_picture else ["--screenshot=" + shot]))
        if a.no_picture:
            result["picture"] = "not drawn on this machine"
        elif os.path.isfile(shot):
            width, height, colours = picture(shot)
            result["picture"] = {"width": width, "height": height, "colours": colours}
            if colours < 100:
                result["failures"].append("start: the drawn menu is empty (%d colours)" % colours)
    if "update" in parts:
        try:
            old = fetch(a.old, a.old_sha256, out)
        except (OSError, ValueError) as e:
            result["failures"].append("update: the version before could not be fetched: %s" % e)
        else:
            current_offer = ["--current-manifest=" + os.path.abspath(a.current_manifest)] if a.current_manifest else []
            part("update", "desktop_update_test.py", "--old=" + os.path.abspath(old), "--new=" + os.path.abspath(a.package),
                 "--new-manifest=" + a.manifest, *current_offer)
            if old != a.old and result["update"].get("ok"):
                os.remove(old)
    result["ok"] = not result["failures"]
    name = "result.json" if set(parts) == {"start", "update"} else "result-%s.json" % "-".join(parts)
    with open(os.path.join(out, name), "w") as f:
        json.dump(result, f, indent=2)
    print("desktop_start_test: %s %s %s" % (a.platform, "+".join(parts), "passed" if result["ok"] else "FAILED"))
    for f in result["failures"]:
        print("  " + f.splitlines()[0])
    return 0 if result["ok"] else 1


if __name__ == "__main__":
    sys.exit(main())
