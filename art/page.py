"""Cuts the pictures of the pages for the game: the start page, the last page and the portraits of the five sides.

    python art/page.py

Reads art/sources/title_street.webp, title_airship.webp, end_street.webp, brass_plate.webp, ui_frame.webp, ui_plate.webp and docs/concept/look4/portrait_*_a.webp,
writes game/assets/ui/foundry/. <page>_sky.webp is white where the sky is, so that clouds can drift and a ship can sink behind the
roofs. No picture carries words: they are set as text in the game (game/ui/foundry/brass_title.gd).
"""
import os

import cv2
import numpy as np
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC, OUT = os.path.join(ROOT, "art", "sources"), os.path.join(ROOT, "game", "assets", "ui", "foundry")
os.makedirs(OUT, exist_ok=True)


def save(im, name, q):
    im.save(os.path.join(OUT, name + ".webp"), quality=q, method=6)
    print(name, im.size, os.path.getsize(os.path.join(OUT, name + ".webp")) // 1024, "KB")


def sky(rgb, sure_sky, sure_town, town=()):
    """White above the roofs. The two shares of the height say what is sky and what is town for certain; so do the corners in `town`."""
    small = cv2.resize(rgb, None, fx=.5, fy=.5, interpolation=cv2.INTER_AREA)
    h, w = small.shape[:2]
    m = np.full((h, w), cv2.GC_PR_BGD, np.uint8)
    m[:int(h * (sure_sky + sure_town) / 2)] = cv2.GC_PR_FGD
    m[:int(h * sure_sky)] = cv2.GC_FGD
    m[int(h * sure_town):] = cv2.GC_BGD
    for shape in town:
        cv2.fillPoly(m, [np.int32([[x * w, y * h] for x, y in shape])], cv2.GC_BGD)
    # rain and grain would lead it astray
    soft = cv2.bilateralFilter(cv2.medianBlur(small, 7), 9, 30, 9)
    soft = np.clip(soft.astype(np.float32) * 2.2, 0, 255).astype(np.uint8)
    cv2.grabCut(soft[..., ::-1].copy(), m, None, np.zeros((1, 65)), np.zeros((1, 65)), 6, cv2.GC_INIT_WITH_MASK)
    s = ((m == cv2.GC_FGD) | (m == cv2.GC_PR_FGD)).astype(np.uint8)
    # sky is what can be reached from above
    n, lab = cv2.connectedComponents(s)
    s = np.isin(lab, np.unique(lab[0][s[0] > 0])).astype(np.uint8)
    s = cv2.morphologyEx(s, cv2.MORPH_CLOSE, np.ones((5, 5), np.uint8))
    return Image.fromarray(cv2.GaussianBlur(s * 255, (0, 0), 1.1))


if __name__ == "__main__":
    # what the colors alone do not tell: slate roofs that shine like the sky, and houses that melt into the night
    roofs = [[(.862, .345), (1, .345), (1, .5), (.775, .5), (.775, .44)], [(.29, .295), (.321, .262), (.354, .295)], [(0, .455), (.11, .455), (.115, .43), (.155, .43), (.155, .5), (0, .5)]]
    for name, a, b, town in (("title_street", .12, .50, roofs), ("end_street", .08, .56, ())):
        im = Image.open(os.path.join(SRC, name + ".webp")).convert("RGB")
        save(im, name, 90)
        save(sky(np.array(im), a, b, town), name + "_sky", 80)
    ship = Image.open(os.path.join(SRC, "title_airship.webp")).convert("RGBA")
    save(ship.crop(ship.getbbox()).resize((1280, round(1280 * ship.getbbox()[3] / ship.getbbox()[2])), Image.LANCZOS), "title_airship", 90)
    if os.path.exists(os.path.join(SRC, "brass_plate.webp")):
        save(Image.open(os.path.join(SRC, "brass_plate.webp")).convert("RGB").resize((512, 512), Image.LANCZOS), "brass_plate", 88)
    # a frame and a plate for panels and buttons: cut to their outline and small enough that their rims are drawn pixel by pixel;
    # the empty middle of the frame becomes dark glass
    f = Image.open(os.path.join(SRC, "ui_frame.webp")).convert("RGBA")
    f = np.array(f.crop(f.getchannel("A").point(lambda v: 255 * (v > 127)).getbbox()).resize((560, 560), Image.LANCZOS)).astype(np.float32) / 255
    y, x = np.mgrid[:560, :560]
    room = ((np.minimum(x, 559 - x) >= 8) & (np.minimum(y, 559 - y) >= 8)).astype(np.float32)[..., None] * .93
    a = f[..., 3:]
    back = np.float32([.016, .021, .030])
    all_ = a + room * (1 - a)
    f = np.dstack([(f[..., :3] * a + back * room * (1 - a)) / np.maximum(all_, 1e-4), all_])
    save(Image.fromarray((f * 255 + .5).astype(np.uint8)), "ui_frame", 92)
    p = Image.open(os.path.join(SRC, "ui_plate.webp")).convert("RGBA")
    p = p.crop(p.getchannel("A").point(lambda v: 255 * (v > 127)).getbbox())
    save(p.resize((round(72 * p.width / p.height), 72), Image.LANCZOS), "ui_plate", 92)
    # the leaders of the five sides stand on the left of their drawings; the empty right side takes a name, set as text
    for side in ("suits", "hackers", "breakers", "lamplighters", "caravan"):
        im = Image.open(os.path.join(ROOT, "docs", "concept", "look4", f"portrait_{side}_a.webp")).convert("RGB")
        save(im.resize((1008, 567), Image.LANCZOS), "portrait_" + side, 88)
