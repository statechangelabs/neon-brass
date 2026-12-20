#!/usr/bin/env python3
"""Unpack and repack the Windows package around the signing step (#111).

  python3 scripts/desktop_repack_windows.py unpack <package.zip> <folder>
  python3 scripts/desktop_repack_windows.py pack   <folder> <package.zip>

The package holds one top-level folder, `Neon Brass/`. Packing writes it back with forward-slash
names and the same layout, so the updater and scripts/desktop_check.py read it as before.
Standard library only (the Windows runner has no zip command in its bash).
"""
import os
import sys
import zipfile


def unpack(pkg, dest):
    os.makedirs(dest, exist_ok=True)
    with zipfile.ZipFile(pkg) as z:
        names = z.namelist()
        if not names or any(not n.startswith("Neon Brass/") for n in names):
            sys.exit("desktop_repack_windows: the package is not laid out as 'Neon Brass/...'")
        z.extractall(dest)


def pack(folder, pkg):
    top = os.path.join(folder, "Neon Brass")
    if not os.path.isdir(top):
        sys.exit(f"desktop_repack_windows: no 'Neon Brass' folder in {folder}")
    tmp = pkg + ".tmp"
    with zipfile.ZipFile(tmp, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        for root, dirs, files in os.walk(top):
            dirs.sort()
            for name in sorted(files):
                path = os.path.join(root, name)
                z.write(path, os.path.relpath(path, folder).replace(os.sep, "/"))
    os.replace(tmp, pkg)


def main(argv):
    if len(argv) != 3 or argv[0] not in ("unpack", "pack"):
        print(__doc__, file=sys.stderr)
        return 2
    (unpack if argv[0] == "unpack" else pack)(argv[1], argv[2])
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
