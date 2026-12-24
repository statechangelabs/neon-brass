"""Tells Godot how to read the new look's textures: compressed on the graphics card, with small sizes. Run after new ones appear."""
import glob
import os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TEXT = """[remap]

importer="texture"
type="CompressedTexture2D"

[deps]

[params]

compress/mode=2
compress/high_quality=false
compress/lossy_quality=0.7
compress/normal_map=0
compress/channel_pack=0
mipmaps/generate=true
mipmaps/limit=-1
roughness/mode=0
process/fix_alpha_border=true
process/size_limit=0
detect_3d/compress_to=0
"""
for f in glob.glob(ROOT + "/game/assets/*/foundry/*.webp"):
    old = open(f + ".import").read() if os.path.exists(f + ".import") else ""
    if "valid=false" in old:            # it was read while it was being written; Godot remembers that and would not try again
        for m in glob.glob(ROOT + "/game/.godot/imported/" + os.path.basename(f) + "-*.md5"):
            os.remove(m)
        old = ""
    if not old:
        open(f + ".import", "w").write(TEXT)
        print(os.path.relpath(f, ROOT))
