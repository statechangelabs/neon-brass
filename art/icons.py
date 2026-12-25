"""Icons for the panels of a match, cut from what is drawn already: every unit and building from its own source picture, so that an
icon shows exactly what stands on the street, and commands and signs from two concept sheets.

    python art/icons.py

Reads art/sources/<type>_<side>.webp and docs/concept/look4/icons_{commands,signs}_a.webp, writes game/assets/ui/foundry/icon/.
Cyan stays in the pictures; the game puts the owner's color in its place (game/ui/foundry/icon.gdshader).
"""
import glob
import os

import numpy as np
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "game", "assets", "ui", "foundry", "icon")
SIDES = ("hackers", "suits", "breakers", "lamplighters", "caravan")
PEOPLE = ("worker", "infantry", "antiarmor", "raider")
SIZE = 168
SHEETS = {"icons_commands_a": "move attack stop anchor turn build repair retreat rally bomb lamp scout".split(),
          "icons_signs_a": "brass people time health armor clash sight speed fire smoke alarm crown".split()}


def save(im, name):
    im.save(os.path.join(OUT, name + ".webp"), quality=86, method=6)


if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    n = 0
    for path in sorted(glob.glob(os.path.join(ROOT, "art", "sources", "*.webp"))):
        id = os.path.basename(path)[:-5]
        kind, side = id.rsplit("_", 1) if "_" in id else (id, "")
        if side not in SIDES or kind in ("rifle", "dish"):
            continue
        im = Image.open(path).convert("RGBA")
        im = im.crop(im.getchannel("A").point(lambda v: 255 * (v > 127)).getbbox())
        if kind in PEOPLE and im.height > im.width * 1.25:        # of people the head and the shoulders, or they would be matchsticks
            a = np.asarray(im.getchannel("A"))
            wide = int(im.height * .50)
            top = np.nonzero(a[:int(im.height * .3)].max(0) > 127)[0]
            mid = int(np.average(np.arange(im.width), weights=(a[:int(im.height * .22)] > 127).sum(0) + 1e-6)) if len(top) else im.width // 2
            im = im.crop((mid - wide // 2, 0, mid - wide // 2 + wide, wide))
        side_ = max(im.size)
        sq = Image.new("RGBA", (side_, side_), (0, 0, 0, 0))
        sq.paste(im, ((side_ - im.width) // 2, (side_ - im.height) // 2 if kind not in PEOPLE else side_ - im.height))
        save(sq.resize((SIZE, SIZE), Image.LANCZOS), id)
        n += 1
    for sheet, names in SHEETS.items():
        im = np.asarray(Image.open(os.path.join(ROOT, "docs", "concept", "look4", sheet + ".webp")).convert("RGB")).astype(np.float32) / 255
        h, w = im.shape[0] // 3, im.shape[1] // 4
        for i, name in enumerate(names):
            c = im[i // 4 * h:(i // 4 + 1) * h, i % 4 * w:(i % 4 + 1) * w]
            edge = np.concatenate([c[:6].reshape(-1, 3), c[-6:].reshape(-1, 3), c[:, :6].reshape(-1, 3), c[:, -6:].reshape(-1, 3)])
            back = np.median(edge, 0)
            a = np.clip((np.abs(c - back).max(2) - .035) / .16, 0, 1)
            rgb = np.clip((c - back * (1 - a[..., None])) / np.maximum(a[..., None], .02), 0, 1)
            cell = Image.fromarray((np.dstack([rgb, a]) * 255 + .5).astype(np.uint8))
            box = cell.getchannel("A").point(lambda v: 255 * (v > 150)).getbbox()
            r = max(box[2] - box[0], box[3] - box[1]) // 2 + 10
            x, y = (box[0] + box[2]) // 2, (box[1] + box[3]) // 2
            save(cell.crop((x - r, y - r, x + r, y + r)).resize((SIZE, SIZE), Image.LANCZOS), "sign_" + name)
            n += 1
    print(n, "icons,", sum(os.path.getsize(f) for f in glob.glob(OUT + "/*.webp")) // 1024, "KB")
