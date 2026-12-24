"""Makes a drawn piece of ground repeat without a seam, and gives it relief.

    python art/surface.py <id>...

Reads art/sources/<id>.webp and writes into game/assets/terrain/foundry/:
    <id>.webp         its color, evenly lit
    <id>_relief.webp  red and green = slope, blue = height (joints are low, so water stands in them)
"""
import os
import sys

import cv2
import numpy as np
from PIL import Image

cv2.setNumThreads(2)
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "game", "assets", "terrain", "foundry")
SIDE = 1024


def loop(im, k):
    """Lets the last k pixels fade into the first ones, both ways."""
    for ax in (0, 1):
        im = np.moveaxis(im, ax, 0)
        n = len(im) - k
        w = np.linspace(0, 1, k)[(...,) + (None,) * (im.ndim - 1)]
        w = w * w * (3 - 2 * w)
        head = im[:k] * w + im[n:] * (1 - w)
        im = np.moveaxis(np.concatenate([head, im[k:n]]), 0, ax)
    return im


def best_cut(im, k):
    """Where to end the picture so that its rows of stones meet its first rows."""
    g = im.mean(2) - cv2.GaussianBlur(im.mean(2), (0, 0), 25)
    ends = []
    for ax in (0, 1):
        a = np.moveaxis(g, ax, 0)
        n = len(a)
        score = [(a[:k] * a[e - k:e]).mean() for e in range(int(n * .72), n + 1)]
        ends.append(int(n * .72) + int(np.argmax(score)))
    return im[:ends[0], :ends[1]]


def make(id):
    im = np.asarray(Image.open(os.path.join(ROOT, "art", "sources", id + ".webp")).convert("RGB")).astype(np.float32) / 255
    e = int(len(im) * .035)
    im = im[e:-e, e:-e]
    far = id.startswith("far")
    k = 160 if far else 56
    if not far:
        low = cv2.GaussianBlur(im, (0, 0), 90)
        im = im * (low.mean((0, 1)) / np.maximum(low, .02))
        im = best_cut(im, k)
    im = loop(im, k)
    im = np.clip(cv2.resize(im, (SIDE, SIDE), interpolation=cv2.INTER_AREA), 0, 1)
    os.makedirs(OUT, exist_ok=True)
    Image.fromarray((im * 255 + .5).astype(np.uint8)).save(os.path.join(OUT, id + ".webp"), quality=90, method=6)
    if far:
        return
    h = im.mean(2)
    pad = lambda a, s: cv2.GaussianBlur(np.pad(a, 64, mode="wrap"), (0, 0), s)[64:-64, 64:-64]
    h = .7 * (pad(h, 2.0) - pad(h, 24)) + .3 * (pad(h, .8) - pad(h, 6))
    h = np.clip(.5 + h / (4 * h.std()), 0, 1)
    d = lambda ax: (np.roll(h, -1, ax) - np.roll(h, 1, ax)) * 3.0
    out = np.stack([np.clip(.5 - d(1), 0, 1), np.clip(.5 + d(0), 0, 1), h], 2)
    Image.fromarray((out * 255 + .5).astype(np.uint8)).save(os.path.join(OUT, id + "_relief.webp"), quality=92, method=6)


for id in sys.argv[1:]:
    make(id)
    print(id)
