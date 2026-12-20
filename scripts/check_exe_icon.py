#!/usr/bin/env python3
"""Checks that a Windows .exe carries the Neon Brass icon (#112), by reading its resources.

    python3 scripts/check_exe_icon.py "Neon Brass.exe" [--ico game/icons/icon.ico]
    python3 scripts/check_exe_icon.py --list "Neon Brass.exe"      # print the icon sizes it has

Godot 4.7 writes the export preset's `application/icon` into the .exe itself (no rcedit or wine
needed), but a preset that loses the option, or a missing .ico, silently leaves the Godot icon.
This reads the PE resource tree (RT_GROUP_ICON, RT_ICON) and exits 1 unless the 16, 32, 48 and
256 px images of the .ico are in the .exe byte for byte (Godot drops the 24 px one).
Pure Python, no dependencies, so it runs on the Linux CI runner and on a Mac.
"""
import argparse
import os
import struct
import sys

RT_ICON, RT_GROUP_ICON = 3, 14
REQUIRED = (16, 32, 48, 256)


def read_pe_resources(data):
    """{type: [(name_or_id, lang, bytes)]} from the .rsrc section."""
    if data[:2] != b"MZ":
        raise ValueError("not a PE file")
    pe = struct.unpack_from("<I", data, 0x3C)[0]
    if data[pe:pe + 4] != b"PE\0\0":
        raise ValueError("no PE header")
    nsec, = struct.unpack_from("<H", data, pe + 6)
    optsize, = struct.unpack_from("<H", data, pe + 20)
    opt = pe + 24
    magic, = struct.unpack_from("<H", data, opt)
    dd = opt + (112 if magic == 0x20B else 96)  # data directories
    rsrc_rva, rsrc_size = struct.unpack_from("<II", data, dd + 2 * 8)
    if not rsrc_rva:
        return {}
    sections = []
    sec = opt + optsize
    for i in range(nsec):
        vsize, va, rawsize, rawptr = struct.unpack_from("<IIII", data, sec + 40 * i + 8)
        sections.append((va, max(vsize, rawsize), rawptr))

    def off(rva):
        for va, size, ptr in sections:
            if va <= rva < va + size:
                return rva - va + ptr
        raise ValueError(f"rva {rva:#x} outside every section")

    base = off(rsrc_rva)

    def directory(rel):
        _, _, _, _, nnamed, nid = struct.unpack_from("<IIHHHH", data, base + rel)
        out = []
        for i in range(nnamed + nid):
            name, target = struct.unpack_from("<II", data, base + rel + 16 + 8 * i)
            out.append((name & 0x7FFFFFFF if not name & 0x80000000 else ("named", name & 0x7FFFFFFF),
                        target & 0x7FFFFFFF, bool(target & 0x80000000)))
        return out

    found = {}
    for rtype, trel, tdir in directory(0):
        if not tdir:
            continue
        for rname, nrel, ndir in directory(trel):
            if not ndir:
                continue
            for lang, lrel, ldir in directory(nrel):
                if ldir:
                    continue
                rva, size = struct.unpack_from("<II", data, base + lrel)
                start = off(rva)
                found.setdefault(rtype, []).append((rname, lang, data[start:start + size]))
    return found


def ico_images(ico):
    _, kind, count = struct.unpack_from("<HHH", ico, 0)
    if kind != 1:
        raise ValueError("not an .ico")
    out = []
    for i in range(count):
        w, h, _, _, _, _, size, offset = struct.unpack_from("<BBBBHHII", ico, 6 + 16 * i)
        out.append((w or 256, h or 256, ico[offset:offset + size]))
    return out


def exe_icon_sizes(res):
    sizes = set()
    for _, _, blob in res.get(RT_GROUP_ICON, []):
        _, _, count = struct.unpack_from("<HHH", blob, 0)
        for i in range(count):
            w, h = struct.unpack_from("<BB", blob, 6 + 14 * i)
            sizes.add((w or 256, h or 256))
    return sizes


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("exe")
    ap.add_argument("--ico", default=os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "game/icons/icon.ico"))
    ap.add_argument("--list", action="store_true")
    a = ap.parse_args()
    res = read_pe_resources(open(a.exe, "rb").read())
    have = exe_icon_sizes(res)
    print(f"{a.exe}: icon sizes {sorted(s[0] for s in have) or 'none'}")
    if a.list:
        return 0
    want = [i for i in ico_images(open(a.ico, "rb").read()) if i[0] in REQUIRED]
    if len(want) != len(REQUIRED):
        print(f"FAIL: {a.ico} lacks one of {REQUIRED}", file=sys.stderr)
        return 1
    blobs = {b for _, _, b in res.get(RT_ICON, [])}
    missing = [f"{w}x{h}" for w, h, b in want if b not in blobs]
    if missing or {(w, h) for w, h, _ in want} - have:
        print(f"FAIL: the .exe does not carry {a.ico}: missing {', '.join(missing) or 'group entries'}. "
              "It still has the Godot icon: check application/icon in the Windows preset of game/export_presets.cfg.", file=sys.stderr)
        return 1
    print(f"ok: all {len(want)} images of {os.path.basename(a.ico)} are embedded")
    return 0


if __name__ == "__main__":
    sys.exit(main())
