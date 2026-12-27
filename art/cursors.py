"""Mouse cursors of the new look, drawn by this script alone: iron rim, brass body with a bevel, one lit part that says what a click does.

    python art/cursors.py [--sheet=<png>]

Writes game/assets/ui/foundry/cursor/<name>.png. Where each one points stands in UiTheme.POINTS.
"""
import math
import os
import sys

import numpy as np
from PIL import Image, ImageDraw
from scipy.ndimage import distance_transform_edt, gaussian_filter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "game", "assets", "ui", "foundry", "cursor")
SIZE, K = 40, 16                       # points on the screen; how much finer it is drawn
BRASS = np.array([[58, 34, 14], [122, 78, 32], [196, 140, 62], [255, 226, 150]], np.float32)
STEEL = np.array([[26, 28, 34], [66, 70, 82], [128, 134, 148], [226, 232, 240]], np.float32)
RED, CYAN, AMBER, PALE = (255, 62, 34), (60, 236, 255), (255, 186, 70), (255, 236, 200)


class Sheet:
    """Parts are drawn in points (0 to 40) and kept as masks: brass, steel, lit."""

    def __init__(self):
        self.parts = []

    def part(self, kind, draw, cut=None):
        im = Image.new("L", (SIZE * K, SIZE * K), 0)
        draw(ImageDraw.Draw(im))
        if cut:
            cut(ImageDraw.Draw(im))
        self.parts.append((kind, np.asarray(im) > 127))
        return self

    def picture(self):
        n = SIZE * K
        rgb, a = np.zeros((n, n, 3), np.float32), np.zeros((n, n), np.float32)
        whole = np.zeros((n, n), bool)
        for _, m in self.parts:
            whole |= m
        out = distance_transform_edt(~whole) / K
        shade = gaussian_filter((np.roll(whole, (int(1.6 * K), int(1.2 * K)), (0, 1))).astype(np.float32), 1.3 * K)
        a = np.maximum(shade * .55, np.clip(1.75 - out, 0, 1))         # a shadow on the street, then the dark rim
        rgb[:] = (9, 8, 10)
        for kind, m in self.parts:
            d = distance_transform_edt(m) / K
            if isinstance(kind, tuple):
                c = np.array(kind, np.float32)
                hot = np.clip(d / 1.1, 0, 1)[..., None]
                rgb = np.where(m[..., None], c * (1 - hot * .55) + 255 * hot * .55, rgb)
                glow = np.exp(-distance_transform_edt(~m) / K / 1.5) * .75 * ~m       # its light on the metal beside it
                rgb = rgb + c * (glow * (whole if kind == PALE else a > .5))[..., None]       # pale light would wash out the dark rim
                continue
            h = gaussian_filter(np.minimum(d, 1.5), .22 * K)                          # a bevel of a point and a half
            gy, gx = np.gradient(h, 1 / K)
            light = np.clip(.46 - (gx * .62 + gy * .78) * .62, 0, 1)
            pal = BRASS if kind == "brass" else STEEL
            t = light * 3
            i = np.clip(t.astype(int), 0, 2)
            col = pal[i] + (pal[i + 1] - pal[i]) * (t - i)[..., None]
            seam = np.clip(1 - d / .45, 0, 1)[..., None]                              # parts are parted by a dark line
            rgb = np.where(m[..., None], col * (1 - seam * .75), rgb)
        im = Image.fromarray(np.dstack([np.clip(rgb, 0, 255), np.clip(a, 0, 1) * 255]).astype(np.uint8), "RGBA")
        # premultiplied, so that no dark or bright seam comes in at the edges
        p = np.asarray(im).astype(np.float32); p[..., :3] *= p[..., 3:] / 255
        p = p.reshape(SIZE, K, SIZE, K, 4).mean((1, 3)); p[..., :3] /= np.maximum(p[..., 3:] / 255, 1e-3)
        return Image.fromarray(np.clip(p + .5, 0, 255).astype(np.uint8), "RGBA")


def poly(*pts):
    return lambda d: d.polygon([(x * K, y * K) for x, y in pts], fill=255)


def ring(x, y, r, w, a=0, b=360):
    return lambda d: d.arc([(x - r) * K, (y - r) * K, (x + r) * K, (y + r) * K], a, b, fill=255, width=int(w * K))


def dot(x, y, r, fill=255):
    return lambda d: d.ellipse([(x - r) * K, (y - r) * K, (x + r) * K, (y + r) * K], fill=fill)


def many(*fs):
    return lambda d: [f(d) for f in fs]


def turn(pts, deg, x=20, y=20):
    c, s = math.cos(math.radians(deg)), math.sin(math.radians(deg))
    return [(x + (px - x) * c - (py - y) * s, y + (px - x) * s + (py - y) * c) for px, py in pts]


ARROW = [(3, 3), (3, 31), (10.2, 24.9), (14.8, 35), (20, 32.6), (15.4, 22.8), (24.8, 22.2)]


def arrow(s):
    # the pale inlay is what the eye finds on a dark street
    return s.part("brass", poly(*ARROW)).part(PALE, poly((5.6, 9.2), (5.6, 25.2), (10.9, 20.7), (18.3, 20.2)))


def gear(x, y, r, teeth, hole):
    pts = []
    for i in range(teeth * 4):
        q = r if i % 4 in (0, 1) else r * .78
        t = 2 * math.pi * (i + .5) / (teeth * 4)
        pts.append((x + q * math.cos(t), y + q * math.sin(t)))
    return lambda d: (poly(*pts)(d), dot(x, y, hole, 0)(d))


def shapes():
    s = {}
    s["default"] = arrow(Sheet())
    s["select"] = arrow(Sheet()).part("brass", ring(30, 10.5, 7, 2.4)).part(AMBER, dot(30, 10.5, 2.7))
    blade = [(20, 15.4), (17.4, 5.2), (20, 1.8), (22.6, 5.2)]
    s["attack"] = Sheet().part("steel", ring(20, 20, 13, 2.8)).part("brass", many(*[poly(*turn(blade, q)) for q in (0, 90, 180, 270)])).part(RED, dot(20, 20, 2.1))
    chev = [(20, 14.6), (13.4, 7), (13.4, 2.6), (20, 9.6), (26.6, 2.6), (26.6, 7)]
    lit = [(20, 12.1), (14.6, 6), (14.6, 5.2), (20, 10.9), (25.4, 5.2), (25.4, 6)]          # brass alone is lost on lit stones: each has a pale part
    s["move"] = Sheet().part("brass", many(*[poly(*turn(chev, q)) for q in (0, 90, 180, 270)])).part(PALE, many(*[poly(*turn(lit, q)) for q in (0, 90, 180, 270)])).part(AMBER, dot(20, 20, 2.4))
    bolt = [(22.8, 8.4), (13.6, 21.4), (18.8, 21.4), (16.6, 31.6), (26.4, 17.6), (21, 17.6)]
    s["ability"] = Sheet().part("brass", many(*[ring(20, 20, 17, 3, q + 14, q + 106) for q in (0, 120, 240)])).part(CYAN, poly(*bolt))
    s["build"] = Sheet().part("steel", poly((15.5, 12.5), (19, 9), (36, 30.5), (31.5, 35))).part("brass", poly((3, 14.6), (14.6, 3), (18, 3.6), (24.4, 10), (19.2, 15.2), (15.8, 12.8), (9.4, 19.4), (4, 18.6))).part(PALE, poly((6, 15), (14.8, 6.2), (17, 6.4), (20.4, 9.8), (18.6, 11.6), (15.6, 9.6), (8.6, 16.6), (6, 16.4)))
    def tip_first(*pts):                                                                     # its tip is where it clicks
        return poly(*turn(pts, 90))
    s["gather"] = Sheet().part("steel", tip_first((12.6, 15.4), (15.8, 12.2), (36, 33), (32.6, 36))).part("brass", tip_first((3, 27.5), (4.4, 17.5), (9.6, 9.8), (17.5, 4.4), (27.5, 3), (20.4, 8.6), (15.6, 15.6), (8.6, 20.4))) \
        .part(PALE, tip_first((5, 22.6), (6.2, 18.2), (11, 11.2), (18.2, 6.2), (22.6, 5), (18.6, 8), (13.6, 13.6), (8, 18.6)))
    s["forbidden"] = Sheet().part("steel", ring(20, 20, 15.5, 4.2)).part(RED, poly(*turn([(8, 18.2), (32, 18.2), (32, 21.8), (8, 21.8)], 45)))
    s["busy"] = Sheet().part("brass", gear(20, 20, 16, 8, 8.4)).part(AMBER, ring(20, 20, 6, 2.4, -60, 200))
    return s


if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    pics = {k: v.picture() for k, v in shapes().items()}
    for k, im in pics.items():
        im.save(os.path.join(OUT, k + ".png"), optimize=True)
    print(len(pics), "cursors,", sum(os.path.getsize(os.path.join(OUT, k + ".png")) for k in pics) // 1024, "KB")
    for arg in sys.argv[1:]:
        if arg.startswith("--sheet="):
            sh = Image.new("RGB", (len(pics) * 170, 3 * 170), (20, 24, 34))
            for i, im in enumerate(pics.values()):
                for r, back in enumerate(((20, 24, 34), (120, 110, 96), (70, 200, 215))):
                    sh.paste(Image.new("RGB", (170, 170), back), (i * 170, r * 170))
                    big = im.resize((120, 120), Image.LANCZOS)
                    sh.paste(big, (i * 170 + 5, r * 170 + 5), big)
                    sh.paste(im, (i * 170 + 125, r * 170 + 125), im)
            sh.save(arg[8:])
