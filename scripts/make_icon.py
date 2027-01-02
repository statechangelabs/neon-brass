#!/usr/bin/env python3
"""Build the Neon Brass app icons from the leader portrait art and Circuit brand asset.

    python3 scripts/make_icon.py            # all platform icon files and dark/light checks
    python3 scripts/make_icon.py --sheet    # also the icon size contact sheet

Needs Pillow and, for the macOS icon, Apple's `iconutil`. Source art is kept in the
repository so a future build can reproduce the same full-bleed icon and badge.

Outputs:
    game/icon.png                 1024x1024 RGB project/window icon
    game/icons/icon.icns          macOS, 16..1024 px including Retina sizes
    game/icons/icon.ico           Windows, 16, 24, 32, 48, 64, 128, 256 px
    game/icons/ios/icon-*.png     1024, 180 and 120 px opaque iOS sources
    docs/screens/icon-*.png       dark/light size checks, plus optional contact sheet
"""
import io
import math
import os
import shutil
import struct
import subprocess
import sys
import tempfile

from PIL import Image, ImageChops, ImageDraw, ImageEnhance, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PORTRAIT = os.path.join(ROOT, "game/assets/ui/neon_brass_concept/portrait_suits.png")
CIRCUIT_BADGE = os.path.join(ROOT, "art/branding/circuit-icon-1024.png")
SCRATCH = os.path.join(ROOT, ".graveyard")

MASTER = 1024
BADGE_SIDE = 320


def cover_crop(img, box, size=MASTER):
    """Crop a square from source art and scale it edge-to-edge without a matte."""
    img = img.convert("RGB").crop(box)
    return img.resize((size, size), Image.Resampling.LANCZOS)


def portrait_art():
    """Use the Suits leader portrait, tightened to make the face read at small sizes."""
    source = Image.open(PORTRAIT)
    art = cover_crop(source, (106, 32, 446, 372))
    art = ImageEnhance.Contrast(art).enhance(1.08)
    art = ImageEnhance.Color(art).enhance(1.04)
    return ImageEnhance.Sharpness(art).enhance(1.12)


def circuit_source():
    """Return the original Circuit badge cropped only to its nontransparent pixels."""
    source = Image.open(CIRCUIT_BADGE).convert("RGBA")
    bounds = source.getchannel("A").getbbox()
    if not bounds:
        raise RuntimeError(f"{CIRCUIT_BADGE} is fully transparent")
    crop = source.crop(bounds)
    pixels = crop.load()
    mark = Image.new("L", crop.size, 0)
    mark_pixels = mark.load()
    for y in range(crop.height):
        for x in range(crop.width):
            r, g, b, a = pixels[x, y]
            if a > 64 and r > 225 and g > 225 and b > 225:
                mark_pixels[x, y] = a
    return crop, mark


def badge_layer():
    """Place the real rounded Circuit icon flush to the canvas bottom and right."""
    layer = Image.new("RGBA", (MASTER, MASTER), (0, 0, 0, 0))
    badge, _ = circuit_source()
    badge = badge.resize((BADGE_SIDE, BADGE_SIDE), Image.Resampling.LANCZOS)
    layer.alpha_composite(badge, (MASTER - BADGE_SIDE, MASTER - BADGE_SIDE))
    return layer


def circuit_mark_layer():
    """Rasterize the official white mark from the source icon for mask-clearance checks."""
    _, mark = circuit_source()
    mark = mark.resize((BADGE_SIDE, BADGE_SIDE), Image.Resampling.LANCZOS)
    layer = Image.new("L", (MASTER, MASTER), 0)
    layer.paste(mark, (MASTER - BADGE_SIDE, MASTER - BADGE_SIDE))
    return layer


def final_icon():
    art = portrait_art().convert("RGBA")
    art = Image.alpha_composite(art, badge_layer())
    return art.convert("RGB")


def sized(img, n):
    return img.resize((n, n), Image.Resampling.LANCZOS)


def write_ico(img, path, sizes=(16, 24, 32, 48, 64, 128, 256)):
    blobs = []
    for n in sizes:
        buf = io.BytesIO()
        sized(img, n).save(buf, "PNG", optimize=True)
        blobs.append((n, buf.getvalue()))
    header = struct.pack("<HHH", 0, 1, len(blobs))
    offset = 6 + 16 * len(blobs)
    entries, data = b"", b""
    for n, blob in blobs:
        entries += struct.pack("<BBBBHHII", n % 256, n % 256, 0, 0, 1, 32,
                               len(blob), offset + len(data))
        data += blob
    with open(path, "wb") as f:
        f.write(header + entries + data)


def write_icns(img, path):
    os.makedirs(SCRATCH, exist_ok=True)
    tmp = tempfile.mkdtemp(prefix="make-icon-", dir=SCRATCH)
    try:
        iconset = os.path.join(tmp, "icon.iconset")
        os.mkdir(iconset)
        for base in (16, 32, 128, 256, 512):
            sized(img, base).save(os.path.join(iconset, f"icon_{base}x{base}.png"))
            sized(img, base * 2).save(os.path.join(iconset, f"icon_{base}x{base}@2x.png"))
        subprocess.run(["iconutil", "-c", "icns", iconset, "-o", path], check=True)
    finally:
        shutil.rmtree(tmp)


def write_ios(img, outdir):
    os.makedirs(outdir, exist_ok=True)
    for n in (1024, 180, 120):
        sized(img, n).convert("RGB").save(
            os.path.join(outdir, f"icon-{n}.png"), optimize=True,
        )


def checks(img, outdir):
    """Make dark/light size checks and the rounded macOS icon sample."""
    sizes = (16, 32, 128, 1024)
    for name, bg in (("dark", (18, 20, 28)), ("light", (238, 240, 246))):
        pad = 40
        width = sum(sizes) + pad * (len(sizes) + 1)
        sheet = Image.new("RGB", (width, 1024 + 2 * pad), bg)
        x = pad
        for n in sizes:
            icon = sized(img, n)
            sheet.paste(icon, (x, pad + (1024 - n) // 2))
            x += n + pad
        sheet.save(os.path.join(outdir, f"icon-sizes-{name}.png"))
    n = 512
    scale = 4
    mask = Image.new("L", (n * scale, n * scale), 0)
    ImageDraw.Draw(mask).rounded_rectangle(
        (0, 0, n * scale - 1, n * scale - 1), int(n * 0.22 * scale), fill=255,
    )
    mask = mask.resize((n, n), Image.Resampling.LANCZOS)
    mac = sized(img, n).convert("RGBA")
    mac.putalpha(mask)
    mac.save(os.path.join(outdir, "icon-mac-app.png"), optimize=True)


def contact_sheet(img, path):
    """Show the full icon beside the physical small sizes on dark and light."""
    cell, pad = 500, 32
    sheet = Image.new("RGB", (2 * (cell + pad) + pad, cell + 260 + 2 * pad), (18, 20, 28))
    try:
        font = ImageFont.truetype(os.path.join(ROOT, "game/assets/fonts/audiowide/Audiowide-Regular.ttf"), 18)
    except OSError:
        font = ImageFont.load_default()
    d = ImageDraw.Draw(sheet)
    for col, (name, bg) in enumerate((("Dark", (18, 20, 28)), ("Light", (238, 240, 246)))):
        x = pad + col * (cell + pad)
        y = pad
        d.rectangle((x, y + cell + 1, x + cell, y + cell + 260), fill=bg)
        d.rounded_rectangle((x, y, x + cell, y + cell), 24, fill=bg)
        sheet.paste(sized(img, cell), (x, y))
        ink = (234, 238, 245) if col == 0 else (32, 38, 46)
        d.text((x, y + cell + 10), f"{name} · 1024 px source", font=font, fill=ink)
        sx = x + 20
        sy = y + cell + 44
        for n in (32, 60, 120, 180):
            sy_icon = sy + (180 - n) // 2
            sheet.paste(sized(img, n), (sx, sy_icon))
            label = str(n)
            text_w = d.textbbox((0, 0), label, font=font)[2]
            d.text((sx + (n - text_w) // 2, sy + 184), label, font=font, fill=ink)
            sx += n + 18
    sheet.save(path)


def rounded_mask(size, radius):
    mask = Image.new("L", (size, size), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, size - 1, size - 1), radius, fill=255)
    return mask


def verify_ico(path):
    data = open(path, "rb").read()
    reserved, kind, count = struct.unpack_from("<HHH", data, 0)
    if (reserved, kind) != (0, 1):
        raise RuntimeError(f"{path}: not an ICO")
    sizes = []
    for i in range(count):
        w, h, _, _, _, _, length, offset = struct.unpack_from("<BBBBHHII", data, 6 + 16 * i)
        n = w or 256
        if n != (h or 256):
            raise RuntimeError(f"{path}: non-square {n}x{h}")
        Image.open(io.BytesIO(data[offset:offset + length])).load()
        sizes.append(n)
    expected = [16, 24, 32, 48, 64, 128, 256]
    if sorted(sizes) != expected:
        raise RuntimeError(f"{path}: has {sorted(sizes)}, expected {expected}")
    return sorted(sizes)


def verify_rgb_png(path, size):
    data = open(path, "rb").read()
    if data[:8] != b"\x89PNG\r\n\x1a\n" or data[12:16] != b"IHDR":
        raise RuntimeError(f"{path}: not a PNG with an IHDR")
    width, height, bit_depth, color_type, _, _, _ = struct.unpack_from(">IIBBBBB", data, 16)
    if (width, height) != (size, size) or (bit_depth, color_type) != (8, 2):
        raise RuntimeError(f"{path}: PNG IHDR is {width}x{height}, depth {bit_depth}, color type {color_type}")
    offset = 8
    has_trns = False
    while offset + 12 <= len(data):
        length = struct.unpack_from(">I", data, offset)[0]
        kind = data[offset + 4:offset + 8]
        has_trns |= kind == b"tRNS"
        offset += length + 12
        if kind == b"IEND":
            break
    if has_trns:
        raise RuntimeError(f"{path}: transparent tRNS chunk is present")
    image = Image.open(path)
    if image.mode != "RGB" or "transparency" in image.info:
        raise RuntimeError(f"{path}: Pillow reads {image.mode} with transparency metadata")


def verify_outputs(img):
    expected_pngs = ((os.path.join(ROOT, "game/icon.png"), 1024),
                     (os.path.join(ROOT, "game/icons/ios/icon-1024.png"), 1024),
                     (os.path.join(ROOT, "game/icons/ios/icon-180.png"), 180),
                     (os.path.join(ROOT, "game/icons/ios/icon-120.png"), 120))
    for path, size in expected_pngs:
        verify_rgb_png(path, size)
    preset = open(os.path.join(ROOT, "game/export_presets.cfg")).read()
    project = open(os.path.join(ROOT, "game/project.godot")).read()
    preset_paths = {
        "icons/app_store_1024x1024": "res://icons/ios/icon-1024.png",
        "icons/icon_1024x1024": "res://icons/ios/icon-1024.png",
        "icons/iphone_120x120": "res://icons/ios/icon-120.png",
        "icons/iphone_180x180": "res://icons/ios/icon-180.png",
    }
    for key, value in preset_paths.items():
        if f'{key}="{value}"' not in preset:
            raise RuntimeError(f"iOS export preset does not point {key} at {value}")
    for key, value in (("config/icon", "res://icon.png"),
                       ("config/macos_native_icon", "res://icons/icon.icns"),
                       ("config/windows_native_icon", "res://icons/icon.ico")):
        if f'{key}="{value}"' not in project:
            raise RuntimeError(f"project.godot does not point {key} at {value}")
    if img.size != (MASTER, MASTER):
        raise RuntimeError(f"master is {img.size}, expected 1024x1024")

    # The edge lines must contain varied portrait pixels and the master must be opaque RGB.
    edge_lines = (img.crop((0, 0, MASTER, 1)), img.crop((0, MASTER - 1, MASTER, MASTER)),
                  img.crop((0, 0, 1, MASTER)), img.crop((MASTER - 1, 0, MASTER, MASTER)))
    if any(max(max(ch) - min(ch) for ch in line.getextrema()) < 20 for line in edge_lines):
        raise RuntimeError("the full-bleed artwork has a uniform outer edge")

    badge_bounds = badge_layer().getchannel("A").getbbox()
    expected_bounds = (MASTER - BADGE_SIDE, MASTER - BADGE_SIDE, MASTER, MASTER)
    if badge_bounds != expected_bounds:
        raise RuntimeError(f"Circuit badge is not flush to the canvas: {badge_bounds}")
    source_mark = circuit_mark_layer()
    for n in (1024, 180, 60, 32):
        mark = source_mark.resize((n, n), Image.Resampling.LANCZOS).point(
            lambda v: 255 if v > 32 else 0,
        )
        for name, radius in (("iOS", 230), ("macOS", 180)):
            mask_radius = math.ceil(radius * n / MASTER)
            outside = ImageChops.subtract(mark, rounded_mask(n, mask_radius))
            if outside.getbbox():
                raise RuntimeError(f"Circuit white mark crosses {name} mask at {n}px")

    ico_sizes = verify_ico(os.path.join(ROOT, "game/icons/icon.ico"))
    os.makedirs(SCRATCH, exist_ok=True)
    tmp = tempfile.mkdtemp(prefix="verify-iconset-", dir=SCRATCH)
    try:
        out = os.path.join(tmp, "icon.iconset")
        subprocess.run(["iconutil", "-c", "iconset", os.path.join(ROOT, "game/icons/icon.icns"),
                        "-o", out], check=True, capture_output=True, text=True)
        icns_sizes = sorted({int(name.split("_")[1].split("x")[0]) * (2 if "@2x" in name else 1)
                             for name in os.listdir(out) if name.endswith(".png")})
        expected = [16, 32, 64, 128, 256, 512, 1024]
        if icns_sizes != expected:
            raise RuntimeError(f"ICNS has sizes {icns_sizes}, expected {expected}")
        for name in os.listdir(out):
            if name.endswith(".png"):
                Image.open(os.path.join(out, name)).load()
    finally:
        shutil.rmtree(tmp)
    print("Verified PNGs: game/icon.png 1024 RGB; iOS icon-1024/180/120 RGB, exact dimensions")
    print(f"Verified ICO: {ico_sizes}; ICNS: {icns_sizes}; mark clears iOS/macOS masks at 1024/180/60/32; badge is flush bottom/right")
    print("Verified full-bleed edges: all four outer edges contain varied artwork")
    print("Verified export wiring: iOS preset, project icon, macOS and Windows native icons")


def main():
    final = final_icon()
    final.save(os.path.join(ROOT, "game/icon.png"), format="PNG", optimize=True)
    icon_dir = os.path.join(ROOT, "game/icons")
    os.makedirs(icon_dir, exist_ok=True)
    write_ico(final, os.path.join(icon_dir, "icon.ico"))
    write_icns(final, os.path.join(icon_dir, "icon.icns"))
    write_ios(final, os.path.join(icon_dir, "ios"))
    shots = os.path.join(ROOT, "docs/screens")
    os.makedirs(shots, exist_ok=True)
    checks(final, shots)
    if "--sheet" in sys.argv:
        contact_sheet(final, os.path.join(shots, "icon-contact-sheet.png"))
    verify_outputs(final)


if __name__ == "__main__":
    main()
