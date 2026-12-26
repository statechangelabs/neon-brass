"""Tells Godot how to store the new look's pictures and forms, as small as they can be without anybody seeing it.
Run after new ones appear, then let Godot import. A second run changes nothing; --check only names what is not right (exit 1).

Pictures: compressed on the graphics card, with small sizes. Icons are drawn flat and few at a time, so they stay WebP.
A mask says where paint, lamps and steam are: soft shapes, which half the points carry as well. Not so the houses of the
city: with smaller pictures or masks they were picked out in a blind comparison.
Forms: no shader of this look reads tangents (thing.gdshaderinc gets the slope of the bricks from the screen), and a second
copy of the form for shadows changes no point of the picture. Houses are boxes of a few hundred faces: a coarser copy saves
nothing there, and made without tangents it smeared their roofs."""
import glob
import os
import re
import sys

from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ASSETS = ROOT + "/game/assets/"
HOUSES = ("hq_", "barracks_", "factory_", "lab_", "depot_", "refinery_", "city_")
NEW = """[remap]

importer="texture"
type="CompressedTexture2D"

[deps]

[params]

compress/mode=2
mipmaps/generate=true
"""


def wanted(f):
    name = os.path.basename(f)
    if f.endswith(".glb"):
        w = {"meshes/ensure_tangents": "false", "meshes/create_shadow_meshes": "false"}
        return {**w, "meshes/generate_lods": "false"} if name.startswith(HOUSES) else w
    if "/icon/" in f:
        return {"compress/mode": "1", "compress/lossy_quality": "0.9", "mipmaps/generate": "true", "detect_3d/compress_to": "0"}
    part = 0.5 if name.endswith("_mask.webp") and "/models/" in f and not name.startswith("city_") else 0
    return {"compress/mode": "2", "mipmaps/generate": "true", "detect_3d/compress_to": "0",
            "process/size_limit": str(int(max(Image.open(f).size) * part))}


wrong = 0
for f in sorted(glob.glob(ASSETS + "*/foundry/*.webp") + glob.glob(ASSETS + "ui/foundry/icon/*.webp") + glob.glob(ASSETS + "models/foundry/*.glb")):
    old = open(f + ".import").read() if os.path.exists(f + ".import") else ""
    if f.endswith(".glb") and not old:
        print("not imported yet, run Godot's import first:", os.path.relpath(f, ROOT))
        wrong += 1
        continue
    # Read by Godot while it was being written: it remembers that and would not try again.
    text = NEW if not old or "valid=false" in old else old
    for key, value in wanted(f).items():
        line = key + "=" + value
        text, n = re.subn("^" + re.escape(key) + "=.*$", line, text, flags=re.M)
        if not n:
            text = text.rstrip("\n") + "\n" + line + "\n"
    if text == old:
        continue
    wrong += 1
    print(os.path.relpath(f, ROOT))
    if "--check" not in sys.argv:
        open(f + ".import", "w").write(text)
        for m in glob.glob(ROOT + "/game/.godot/imported/" + os.path.basename(f) + "-*.md5"):
            os.remove(m)
sys.exit(1 if wrong and "--check" in sys.argv else 0)
