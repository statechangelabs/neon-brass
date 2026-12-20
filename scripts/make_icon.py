#!/usr/bin/env python3
"""Draws the Neon Brass app icon (#112) and writes every file the exports need.

    python3 scripts/make_icon.py            # icon files + docs/screens/icon-*.png
    python3 scripts/make_icon.py --sheet    # also the contact sheet of the designs tried

Needs Pillow (pip install pillow) and, for the .icns, macOS's `iconutil`. The art is drawn here,
from the game's palette (game/render/art.gd) and its title face (Audiowide, SIL OFL, already in
game/assets/fonts/audiowide); no third-party image goes into it. Outputs:

    game/icon.png              1024x1024 master (project.godot config/icon, Linux, the window)
    game/icons/icon.icns      macOS, every standard size (16..1024 incl. @2x)
    game/icons/icon.ico       Windows, 16 24 32 48 64 128 256 (PNG-compressed entries)
    docs/screens/icon-*.png    checks: 16/32/128/1024 on dark and light, the sheet

Re-run it after changing a design here; the outputs are committed so nobody needs Pillow to build.
"""
import io
import math
import os
import shutil
import struct
import subprocess
import sys
import tempfile

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FONT = os.path.join(ROOT, "game/assets/fonts/audiowide/Audiowide-Regular.ttf")
PORTRAIT = os.path.join(ROOT, "game/assets/ui/neon_brass_concept/portrait_hackers.png")

# game/render/art.gd and web/site/style.css
NIGHT = (6, 8, 15)
NIGHT2 = (13, 17, 30)
IRON = (41, 43, 51)
CYAN = (38, 242, 255)
MAGENTA = (255, 56, 158)
AMBER = (255, 173, 51)
BRASS = (199, 148, 74)
BRASS_DARK = (107, 77, 36)
LAMP = (255, 204, 148)

S = 2048  # drawn at twice the master size, then reduced
M = 1024


def new():
    return Image.new("RGBA", (S, S), (0, 0, 0, 0))


def glow(layer, color, radius, strength=1.0):
    """Neon bloom: a blurred copy of the layer, tinted, to be composited below the sharp one."""
    a = layer.getchannel("A").filter(ImageFilter.GaussianBlur(radius))
    a = a.point(lambda v: min(255, int(v * strength)))
    out = Image.new("RGBA", layer.size, color + (0,))
    out.putalpha(a)
    return out


def plate(margin=112, radius=380, top=NIGHT2, bottom=NIGHT):
    """Dark rounded plate with a faint vertical gradient and an iron rim."""
    mask = Image.new("L", (S, S), 0)
    ImageDraw.Draw(mask).rounded_rectangle([margin, margin, S - margin, S - margin], radius, fill=255)
    grad = Image.new("RGBA", (S, S))
    px = ImageDraw.Draw(grad)
    for y in range(S):
        t = y / (S - 1)
        c = tuple(int(top[i] * (1 - t) + bottom[i] * t) for i in range(3))
        px.line([(0, y), (S, y)], fill=c + (255,))
    img = new()
    img.paste(grad, (0, 0), mask)
    rim = Image.new("L", (S, S), 0)
    ImageDraw.Draw(rim).rounded_rectangle([margin, margin, S - margin, S - margin], radius, outline=255, width=14)
    img.paste(Image.new("RGBA", (S, S), IRON + (255,)), (0, 0), rim)
    return img, mask


def diamond(cx, cy, r, squash=1.0):
    return [(cx, cy - r * squash), (cx + r, cy), (cx, cy + r * squash), (cx - r, cy)]


def stroke_poly(img, pts, color, width):
    d = ImageDraw.Draw(img)
    d.line(pts + [pts[0], pts[1]], fill=color, width=width, joint="curve")


def text_layer(txt, size, color, cx, cy, tracking=0):
    font = ImageFont.truetype(FONT, size)
    layer = new()
    d = ImageDraw.Draw(layer)
    widths = [d.textlength(ch, font=font) for ch in txt]
    total = sum(widths) + tracking * (len(txt) - 1)
    x = cx - total / 2
    asc, desc = font.getmetrics()
    bbox = d.textbbox((0, 0), txt, font=font)
    y = cy - (bbox[1] + bbox[3]) / 2
    for ch, w in zip(txt, widths):
        d.text((x, y), ch, font=font, fill=color)
        x += w + tracking
    return layer


def compose(base, *layers):
    for layer in layers:
        base = Image.alpha_composite(base, layer)
    return base


def clip(img, mask):
    out = new()
    out.paste(img, (0, 0), mask)
    return out


def neon(layer, color, r1=26, r2=70):
    return [glow(layer, color, r2, 1.6), glow(layer, color, r1, 1.4), layer]


# ---- the designs --------------------------------------------------------------------------------

def design_diamond():
    """A: the site favicon grown up: brass diamond, magenta neon rim."""
    base, mask = plate()
    lay = new()
    d = ImageDraw.Draw(lay)
    d.polygon(diamond(S / 2, S / 2, 640), fill=BRASS)
    d.polygon(diamond(S / 2, S / 2, 330), fill=BRASS_DARK)
    rim = new()
    stroke_poly(rim, diamond(S / 2, S / 2, 640), MAGENTA + (255,), 56)
    return compose(base, clip(compose(lay, *neon(rim, MAGENTA)), mask))


def design_mono():
    """B: NB monogram in magenta neon on the dark plate, brass bar below."""
    base, mask = plate()
    t = text_layer("NB", 900, MAGENTA + (255,), S / 2, S / 2 - 40, tracking=-20)
    bar = new()
    ImageDraw.Draw(bar).rounded_rectangle([420, 1470, S - 420, 1530], 30, fill=BRASS)
    return compose(base, clip(compose(*neon(t, MAGENTA), bar), mask))


def design_diamond_n():
    """C: brass diamond with a neon N in it; the diamond is the game's mark, the N is the title face."""
    base, mask = plate()
    lay = new()
    d = ImageDraw.Draw(lay)
    d.polygon(diamond(S / 2, S / 2, 700), fill=BRASS_DARK)
    d.polygon(diamond(S / 2, S / 2, 650), fill=BRASS)
    d.polygon(diamond(S / 2, S / 2, 560), fill=NIGHT)
    bevel = new()
    stroke_poly(bevel, diamond(S / 2, S / 2, 560), LAMP + (255,), 10)
    n = text_layer("N", 760, MAGENTA + (255,), S / 2, S / 2 - 6)
    rim = new()
    stroke_poly(rim, diamond(S / 2, S / 2, 700), CYAN + (255,), 22)
    return compose(base, clip(compose(lay, bevel, *neon(rim, CYAN, 20, 50), *neon(n, MAGENTA)), mask))


def design_ring():
    """D: brass ring with the NB monogram; reads as a badge."""
    base, mask = plate()
    lay = new()
    d = ImageDraw.Draw(lay)
    d.ellipse([S / 2 - 700, S / 2 - 700, S / 2 + 700, S / 2 + 700], fill=BRASS_DARK)
    d.ellipse([S / 2 - 660, S / 2 - 660, S / 2 + 660, S / 2 + 660], fill=BRASS)
    d.ellipse([S / 2 - 560, S / 2 - 560, S / 2 + 560, S / 2 + 560], fill=NIGHT)
    t = text_layer("NB", 560, CYAN + (255,), S / 2, S / 2 - 4, tracking=-10)
    return compose(base, clip(compose(lay, *neon(t, CYAN)), mask))


def design_portrait():
    """E: the Hackers portrait from the concept art in a brass frame."""
    base, mask = plate()
    p = Image.open(PORTRAIT).convert("RGBA")
    w, h = p.size
    side = min(w, h)
    p = p.crop(((w - side) // 2, 0, (w - side) // 2 + side, side)).resize((1180, 1180), Image.LANCZOS)
    circ = Image.new("L", (1180, 1180), 0)
    ImageDraw.Draw(circ).ellipse([0, 0, 1179, 1179], fill=255)
    lay = new()
    lay.paste(p, (S // 2 - 590, S // 2 - 590), circ)
    ring = new()
    ImageDraw.Draw(ring).ellipse([S / 2 - 640, S / 2 - 640, S / 2 + 640, S / 2 + 640], outline=BRASS + (255,), width=64)
    ImageDraw.Draw(ring).ellipse([S / 2 - 664, S / 2 - 664, S / 2 + 664, S / 2 + 664], outline=MAGENTA + (255,), width=14)
    return compose(base, clip(compose(lay, ring), mask))


def design_chevron():
    """F: two brass chevrons (faction markers) over a magenta horizon line."""
    base, mask = plate()
    lay = new()
    d = ImageDraw.Draw(lay)
    for dy, col in ((-170, BRASS), (120, AMBER)):
        pts = [(S / 2 - 520, S / 2 + dy + 200), (S / 2, S / 2 + dy - 120), (S / 2 + 520, S / 2 + dy + 200)]
        d.line(pts, fill=col + (255,), width=150, joint="curve")
    hz = new()
    ImageDraw.Draw(hz).rounded_rectangle([420, 1560, S - 420, 1600], 20, fill=MAGENTA + (255,))
    return compose(base, clip(compose(lay, *neon(hz, MAGENTA)), mask))


def design_final():
    """The pick: C refined. A thick brass diamond frame with a cyan neon edge round a dark core
    and one magenta N from the title face. At 16 px it is a bright diamond with a pink mark."""
    base, mask = plate()
    lay = new()
    d = ImageDraw.Draw(lay)
    d.polygon(diamond(S / 2, S / 2, 800), fill=BRASS_DARK)
    d.polygon(diamond(S / 2, S / 2, 760), fill=BRASS)
    d.polygon(diamond(S / 2, S / 2, 560), fill=NIGHT)
    bevel = new()
    stroke_poly(bevel, diamond(S / 2, S / 2, 560), AMBER + (255,), 16)
    n = text_layer("N", 640, MAGENTA + (255,), S / 2, S / 2 - 4)
    rim = new()
    stroke_poly(rim, diamond(S / 2, S / 2, 800), CYAN + (255,), 30)
    return compose(base, clip(compose(lay, bevel, *neon(rim, CYAN, 18, 50), *neon(n, MAGENTA, 20, 56)), mask))


DESIGNS = [
    ("A  brass diamond", design_diamond),
    ("B  NB monogram", design_mono),
    ("C  diamond + N", design_diamond_n),
    ("D  ring + NB", design_ring),
    ("E  faction portrait", design_portrait),
    ("F  chevrons", design_chevron),
]


# ---- outputs ------------------------------------------------------------------------------------

def master(fn):
    return fn().resize((M, M), Image.LANCZOS)


def sized(img, n):
    # Reduce in steps so small sizes keep clean edges.
    cur = img
    while cur.width // 2 >= n and cur.width > n * 2:
        cur = cur.resize((cur.width // 2, cur.height // 2), Image.LANCZOS)
    return cur.resize((n, n), Image.LANCZOS)


def write_ico(img, path, sizes=(16, 24, 32, 48, 64, 128, 256)):
    blobs = []
    for n in sizes:
        buf = io.BytesIO()
        sized(img, n).save(buf, "PNG")
        blobs.append((n, buf.getvalue()))
    head = struct.pack("<HHH", 0, 1, len(blobs))
    offset = 6 + 16 * len(blobs)
    entries, data = b"", b""
    for n, b in blobs:
        entries += struct.pack("<BBBBHHII", n % 256, n % 256, 0, 0, 1, 32, len(b), offset + len(data))
        data += b
    with open(path, "wb") as f:
        f.write(head + entries + data)


def write_icns(img, path):
    tmp = tempfile.mkdtemp()
    iconset = os.path.join(tmp, "icon.iconset")
    os.mkdir(iconset)
    for base in (16, 32, 128, 256, 512):
        sized(img, base).save(os.path.join(iconset, f"icon_{base}x{base}.png"))
        sized(img, base * 2).save(os.path.join(iconset, f"icon_{base}x{base}@2x.png"))
    subprocess.run(["iconutil", "-c", "icns", iconset, "-o", path], check=True)
    shutil.rmtree(tmp)


def checks(img, outdir):
    """The icon at 16, 32, 128 and 1024 px on a dark and a light ground, one PNG per ground."""
    sizes = (16, 32, 128, 1024)
    for name, bg in (("dark", (18, 20, 28)), ("light", (238, 240, 246))):
        pad = 40
        w = sum(s for s in sizes) + pad * (len(sizes) + 1)
        sheet = Image.new("RGBA", (w, 1024 + 2 * pad), bg + (255,))
        x = pad
        for s in sizes:
            ic = sized(img, s) if s != 1024 else img
            sheet.alpha_composite(ic, (x, pad + (1024 - s) // 2))
            x += s + pad
        sheet.convert("RGB").save(os.path.join(outdir, f"icon-sizes-{name}.png"))


def contact_sheet(final, path):
    cells = [(label, master(fn)) for label, fn in DESIGNS] + [("FINAL (G)", final)]
    cols, cell, pad, label_h = 4, 360, 36, 60
    rows = math.ceil(len(cells) / cols)
    sheet = Image.new("RGB", (cols * (cell + pad) + pad, rows * (cell + 150 + pad) + pad), (18, 20, 28))
    d = ImageDraw.Draw(sheet)
    font = ImageFont.truetype(FONT, 26)
    for i, (label, img) in enumerate(cells):
        r, c = divmod(i, cols)
        x = pad + c * (cell + pad)
        y = pad + r * (cell + 150 + pad)
        sheet.paste(img.resize((cell, cell), Image.LANCZOS), (x, y), img.resize((cell, cell), Image.LANCZOS))
        # small sizes under each, dark then light
        sx = x
        for n in (16, 32, 64):
            for bg in ((18, 20, 28), (238, 240, 246)):
                pass
        sx = x
        for n in (16, 32, 48):
            tile = Image.new("RGB", (n + 16, n + 16), (238, 240, 246))
            tile.paste(sized(img, n), (8, 8), sized(img, n))
            sheet.paste(tile, (sx, y + cell + 12))
            sx += n + 24
        sx2 = x + 150
        for n in (16, 32, 48):
            tile = Image.new("RGB", (n + 16, n + 16), (6, 8, 15))
            tile.paste(sized(img, n), (8, 8), sized(img, n))
            sheet.paste(tile, (sx2, y + cell + 12))
            sx2 += n + 24
        d.text((x, y + cell + 90), label, font=font, fill=(255, 56, 158) if "FINAL" in label else (230, 237, 255))
    sheet.save(path)


def main():
    final = master(design_final)
    final.save(os.path.join(ROOT, "game/icon.png"))
    os.makedirs(os.path.join(ROOT, "game/icons"), exist_ok=True)
    write_ico(final, os.path.join(ROOT, "game/icons/icon.ico"))
    write_icns(final, os.path.join(ROOT, "game/icons/icon.icns"))
    shots = os.path.join(ROOT, "docs/screens")
    os.makedirs(shots, exist_ok=True)
    checks(final, shots)
    if "--sheet" in sys.argv:
        contact_sheet(final, os.path.join(shots, "icon-contact-sheet.png"))
    print("icon files written")


if __name__ == "__main__":
    main()
