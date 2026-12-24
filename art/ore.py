"""Builds the brass ore: a crown of six-sided crystals over broken basalt, wearing art/sources/brass_node.webp.

    python art/ore.py [--check=<folder>]
"""
import argparse
import os
import sys

import cv2
import numpy as np
from PIL import Image

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import building as B  # noqa: E402
import model as M  # noqa: E402

ID, SIDE = "brass_node", 512
# lean outward (degrees), direction (degrees, 0 = toward the camera), height, thickness
CROWN = [(3, 200, 1.0, .135), (24, 62, .82, .115), (27, 295, .84, .118), (44, 20, .56, .095), (47, 100, .66, .10), (50, 262, .60, .095),
         (52, 332, .48, .085), (38, 150, .62, .095), (40, 222, .58, .09), (62, 55, .36, .07), (64, 310, .34, .065), (60, 185, .40, .075)]


def make(check):
    rgb, a = M.picture(os.path.join(M.ROOT, "art", "sources", ID + ".webp"))
    H, W = a.shape
    cut = lambda x0, y0, x1, y1, w, h: cv2.resize(rgb[int(y0 * H):int(y1 * H), int(x0 * W):int(x1 * W)], (w, h), interpolation=cv2.INTER_AREA)
    C, Mk = np.zeros((SIDE, SIDE, 3), np.float32), np.zeros((SIDE, SIDE, 3), np.float32)
    # upper left: three long faces of the tallest crystal; upper right: its point; below: rock
    C[:352, :352] = cut(.392, .175, .595, .72, 352, 352)
    C[:352, 356:] = cut(.43, .045, .585, .165, 156, 352)
    C[356:] = cut(.23, .85, .75, .955, SIDE, 156)
    v = np.linspace(0, 1, 352)[:, None]
    Mk[:352, :352, 1] = .30 + .70 * v ** 2.2          # brightest at the root
    Mk[:352, 356:, 1] = .28
    b = B.Build()
    rng = np.random.default_rng(5)
    for lean, turn, high, r in CROWN:
        l, t = np.radians(lean), np.radians(turn)
        out = np.array([np.sin(t), 0, np.cos(t)])
        up = np.array([0, np.cos(l), 0]) + out * np.sin(l)
        x = np.cross(up, [np.cos(t), 0, -np.sin(t)])
        x /= np.linalg.norm(x)
        y = np.cross(up, x)
        foot, spin = out * .16 * min(1, lean / 25) - up * .08, rng.uniform(0, 1)
        body, tip = high * .74, high
        ring = [(np.cos(k * np.pi / 3 + spin), np.sin(k * np.pi / 3 + spin)) for k in range(6)]
        skew = np.array([rng.uniform(-.3, .3), rng.uniform(-.3, .3)]) * r
        top = foot + up * tip + x * skew[0] + y * skew[1]
        for k in range(6):
            (c0, s0), (c1, s1) = ring[k], ring[(k + 1) % 6]
            p = lambda c, s, h, w: foot + up * h + (x * c + y * s) * r * w
            j = (k + int(turn)) % 3
            u0, u1 = (j / 3 + .01) * 352 / SIDE, ((j + 1) / 3 - .01) * 352 / SIDE
            h0, h1 = body * (1 + .06 * np.sin(k * 2.1 + turn)), body * (1 + .06 * np.sin((k + 1) % 6 * 2.1 + turn))
            q = [p(c0, s0, h0, 1), p(c0, s0, 0, .8), p(c1, s1, 0, .8), p(c1, s1, h1, 1)]
            uv = [(u0, .004), (u0, .68), (u1, .68), (u1, .004)]
            face = np.cross(q[1] - q[0], q[2] - q[0]) @ ((x * c0 + y * s0) + (x * c1 + y * s1))
            tri = [q[0], q[3], top]
            tu = [(.70 + .28 * (k % 2), .66), (.98 - .28 * (k % 2), .66), (.84, .02)]
            b.face(q if face > 0 else q[::-1], uv if face > 0 else uv[::-1])
            b.face(tri if np.cross(tri[1] - tri[0], tri[2] - tri[0]) @ up > 0 else [tri[1], tri[0], tri[2]], tu)
    for i in range(16):                                 # broken basalt around its foot
        a = i / 16 * 2 * np.pi + rng.uniform(-.15, .15)
        c = np.array([np.sin(a), 0, np.cos(a)]) * rng.uniform(.30, .44)
        s = rng.uniform(.07, .125)
        pts = [c + np.array([np.cos(w) * s * rng.uniform(.8, 1.3), h, np.sin(w) * s * rng.uniform(.8, 1.3)]) for h in (0, s * rng.uniform(.6, 1.2)) for w in (np.arange(5) / 5 * 2 * np.pi + rng.uniform(0, 1))]
        u = rng.uniform(.02, .7)
        R = lambda k, h: (u + .25 * (k % 5) / 5, .72 + (0 if h else .2))
        for k in range(5):
            n = (k + 1) % 5
            q = [pts[5 + k], pts[5 + n], pts[n], pts[k]]
            b.face(q, [R(k, 1), R(k + 1, 1), R(k + 1, 0), R(k, 0)], [.9, .9, .45, .45])
        b.face([pts[5 + k] for k in range(4, -1, -1)], [(u + .1 + .08 * np.cos(k), .80 + .06 * np.sin(k)) for k in range(4, -1, -1)])
    save = lambda im, end, q: Image.fromarray((np.clip(im, 0, 1) * 255 + .5).astype(np.uint8)).save(os.path.join(M.OUT, ID + end), quality=q, method=6)
    save(C, "_color.webp", 92)
    save(Mk, "_mask.webp", 90)
    V = {k: [np.concatenate(x) for x in p] for k, p in b.parts.items()}
    B.write(os.path.join(M.OUT, ID + ".glb"), V, b.pivot)
    p, n, u, c, t = V["Body"]
    M.note(ID, dict(size=np.round([np.ptp(p[:, 0]), p[:, 1].max(), np.ptp(p[:, 2])], 4).tolist(), triangles=int(len(t)), parts={}))
    print(ID, len(t), "triangles")
    if check:
        k = (p.min(0) + p.max(0)) / 2
        row = [M.draw(p - k, t, u, n, C, Mk, M.Camera([e, a, 6, 260, 240, 240]), 480) for e, a in ((57, 0), (30, 40), (57, 200))]
        Image.fromarray((np.clip(np.hstack(row), 0, 1) * 255).astype(np.uint8)).save(os.path.join(check, ID + ".jpg"), quality=90)


if __name__ == "__main__":
    a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    a.add_argument("--check")
    make(a.parse_args().check)
