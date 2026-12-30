"""Builds the landmarks of the city, which stand on maps made from a seed (docs/generated-maps.md, "Places"): each has an outline
of its own, so that one knows it at a glance and can say where something happened.

    python art/landmark.py [<id>...] [--check=<folder>]

The forms are written here, in tiles, front toward +Z. Their surfaces are cut from drawings the city already has
(art/sources/city_*), and what is not on them (dials, plates of steel, a fan window) is drawn here too. Writes the same files as
art/building.py: <id>.glb with _color, _mask and _relief, and the entry in models.json.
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

SIDE = 1024
CELL = 256                 # the sheet is a grid of 4 x 4 patches
GAP = 3                    # a patch is read this far inside its edge, so that none shows its neighbour


# ------------------------------------------------------------------ surfaces
def cut(name, box):
    """A piece of a drawing, places as shares of the picture: left, top, right, bottom."""
    rgb, a = M.picture(os.path.join(M.ROOT, "art", "sources", name + ".webp"))
    rgb = M.spread(rgb, a > .95, 24)
    h, w = rgb.shape[:2]
    x0, y0, x1, y1 = (int(round(v * s)) for v, s in zip(box, (w, h, w, h)))
    return cv2.resize(rgb[y0:y1, x0:x1], (CELL, CELL), interpolation=cv2.INTER_AREA)


def rough(seed, size, n=CELL):
    r = np.random.default_rng(seed)
    out = np.zeros((n, n), np.float32)
    for k in (1, 2, 4, 8):
        out += cv2.resize(r.random((max(2, size * k), max(2, size * k))).astype(np.float32), (n, n), interpolation=cv2.INTER_CUBIC) / k
    return (out - out.min()) / np.ptp(out)


def steel(seed, tone, rows=2, cols=2, rust=.5):
    """Riveted plates, streaked by rain."""
    n, y, x = CELL, *np.mgrid[0:CELL, 0:CELL].astype(np.float32)
    im = np.ones((n, n, 3), np.float32) * np.float32(tone) * (.72 + .5 * rough(seed, 3))[..., None]
    streak = cv2.GaussianBlur(cv2.resize(np.random.default_rng(seed + 9).random((1, 64)).astype(np.float32), (n, n), interpolation=cv2.INTER_LINEAR), (0, 0), 1)
    im = im * (1 - rust * .35 * streak[..., None]) + np.float32([.24, .11, .05]) * (rust * M.smooth(.58, .95, rough(seed + 3, 4) * .6 + streak * .5))[..., None]
    for i in range(rows + 1):
        c = min(n - 1, int(i * n / rows))
        im[max(0, c - 2):c + 1] *= .35
        im[c + 1:c + 3] *= 1.5
    for i in range(cols + 1):
        c = min(n - 1, int(i * n / cols))
        im[:, max(0, c - 2):c + 1] *= .35
        im[:, c + 1:c + 3] *= 1.4
    for i in range(rows):
        for j in range(cols * 6):
            for e in (9, n // rows - 9):
                p = (int((j + .5) * n / cols / 6), int(i * n / rows + e))
                cv2.circle(im, (p[0] + 1, p[1] + 2), 3, tuple(float(v) * .35 for v in tone), -1, cv2.LINE_AA)
                cv2.circle(im, p, 3, tuple(min(1., float(v) * 2.0) for v in tone), -1, cv2.LINE_AA)
    return np.clip(im, 0, 1)


def dial():
    """The face of a clock, lit from behind. It shows ten past ten."""
    k = 4
    n = CELL * k
    im = np.full((n, n, 3), (.10, .085, .07), np.float32)
    c = (n // 2, n // 2)
    ring = lambda r, col, w=-1: cv2.circle(im, c, int(r * n / 2), col, w if w < 0 else int(w * n / 2), cv2.LINE_AA)
    ring(.97, (.46, .33, .13)); ring(.90, (.17, .12, .06)); ring(.86, (1.0, .80, .42))
    d = np.hypot(*(np.mgrid[0:n, 0:n] - n / 2)) / (n / 2)
    im[d < .86] *= (1.02 - .30 * (d[d < .86] / .86) ** 2)[:, None]
    ring(.60, (.42, .28, .10), .014)
    line = lambda w, r0, r1, t, col=(.10, .06, .03): cv2.line(im, *(tuple(int(n / 2 + f * r * n / 2) for f in (np.sin(w), -np.cos(w))) for r in (r0, r1)), col, int(t * n / 2), cv2.LINE_AA)
    for i in range(60):
        line(i * np.pi / 30, .80 if i % 5 else .66, .84, .012 if i % 5 else .050)
    line(-np.pi / 3 + .09, -.10, .48, .075); line(np.pi / 3, -.14, .74, .050)
    ring(.075, (.42, .29, .11))
    return cv2.resize(im, (CELL, CELL), interpolation=cv2.INTER_AREA)


def fan():
    """The round end of a hall of glass: panes between iron rays, light behind them. The middle of the arc lies at the lower edge."""
    k, n = 4, CELL * 4
    y, x = np.mgrid[0:n, 0:n].astype(np.float32)
    im = np.zeros((n, n, 3), np.float32) + np.float32([1.0, .66, .24]) * (.70 + .36 * rough(5, 5, n))[..., None]
    c, dark = (n // 2, n), (.085, .075, .07)
    for i in range(17):
        w = np.pi * i / 16
        cv2.line(im, c, (int(c[0] + np.cos(w) * n * 1.2), int(c[1] - np.sin(w) * n * 1.2)), dark, 14 if i % 4 else 30, cv2.LINE_AA)
    for r in (.25, .5, .75):
        cv2.circle(im, c, int(r * n), dark, 14 if r != .5 else 26, cv2.LINE_AA)
    cv2.circle(im, c, int(.13 * n), (.30, .21, .09), -1, cv2.LINE_AA)
    return cv2.resize(im, (CELL, CELL), interpolation=cv2.INTER_AREA)


PATCH = ["arch", "bay", "brick", "stone", "slate", "tar", "glass", "gate", "iron", "steel", "drum", "brass", "dial", "fan", "wood", "lamp"]


def sheet():
    p = {
        "arch": cut("city_b_front", (.105, .055, .235, .275)),             # a tall window in brick
        "bay": cut("city_b_front", (.335, .30, .665, .535)),               # a broad window with panes
        "brick": cut("city_d_front", (.203, .585, .240, .632)),
        "stone": cut("city_b_front", (.056, .622, .092, .656)),
        "slate": cut("city_b_roof", (.44, .80, .56, .92)),
        "tar": cut("city_e_roof", (.42, .12, .52, .22)),
        "glass": cut("city_d_roof", (.375, .105, .635, .265)),             # a vault of glass that glows
        "gate": cut("city_c_front", (.395, .425, .605, .575)),
        "iron": steel(3, (.115, .125, .145), 1, 1, .25),
        "steel": steel(11, (.17, .19, .215), 2, 2, .5),
        "drum": steel(21, (.21, .105, .07), 3, 2, .8),                     # red lead, weathered
        "brass": cut("brass_plate", (.2, .2, .8, .8)),
        "dial": dial(), "fan": fan(),
        "wood": cut("city_e_front", (.425, .40, .575, .55)),
        "lamp": np.full((CELL, CELL, 3), (1.0, .78, .36), np.float32),
    }
    im = np.zeros((SIDE, SIDE, 3), np.float32)
    for i, k in enumerate(PATCH):
        y, x = divmod(i, 4)
        im[y * CELL:(y + 1) * CELL, x * CELL:(x + 1) * CELL] = p[k]
    return im


# ------------------------------------------------------------------ forms
class Form:
    def __init__(self, wide, deep):
        self.b, self.wide, self.deep, self.smoke, self.lights = B.Build(), wide, deep, [], []

    def uv(self, patch, u, v):
        y, x = divmod(PATCH.index(patch), 4)
        f = lambda t: (GAP + np.clip(t, 0, 1) * (CELL - 2 * GAP)) / SIDE
        return (x * CELL / SIDE + f(u), y * CELL / SIDE + f(v))

    def quad(self, q, patch, across=1, down=1, ao=(1, 1, 1, 1), piece=(0, 0, 1, 1)):
        """Upper left, lower left, lower right, upper right as seen from outside; the patch comes across x down times, every second one mirrored."""
        q = [np.asarray(p, float) for p in q]
        at = lambda s, t: (q[0] * (1 - t) + q[1] * t) * (1 - s) + (q[3] * (1 - t) + q[2] * t) * s
        sh = lambda s, t: (ao[0] * (1 - t) + ao[1] * t) * (1 - s) + (ao[3] * (1 - t) + ao[2] * t) * s
        u0, v0, u1, v1 = piece
        for i in range(across):
            for j in range(down):
                s0, s1, t0, t1 = i / across, (i + 1) / across, j / down, (j + 1) / down
                a, c = (u0, u1) if i % 2 == 0 else (u1, u0)
                c4 = [(s0, t0), (s0, t1), (s1, t1), (s1, t0)]
                self.b.face([at(*p) for p in c4], [self.uv(patch, *p) for p in ((a, v0), (a, v1), (c, v1), (c, v0))], [sh(*p) for p in c4])

    def box(self, x, z, w, d, y0, y1, side, top=None, across=1, down=1, foot=.62, taper=0.0, bottom=False):
        """A block on the ground at x, z; `taper`: its upper end is so much smaller on every side."""
        X, Z, x1, z1 = w / 2, d / 2, w / 2 - taper, d / 2 - taper
        lo, hi = [(-X, Z), (X, Z), (X, -Z), (-X, -Z)], [(-x1, z1), (x1, z1), (x1, -z1), (-x1, -z1)]
        for i in range(4):
            j = (i + 1) % 4
            n = across if i % 2 == 0 else max(1, int(round(across * d / w)))
            P = lambda c, y: (x + c[0], y, z + c[1])
            self.quad([P(hi[i], y1), P(lo[i], y0), P(lo[j], y0), P(hi[j], y1)], side, n, down, (1, foot, foot, 1))
        if top:
            self.quad([(x + hi[3][0], y1, z + hi[3][1]), (x + hi[0][0], y1, z + hi[0][1]), (x + hi[1][0], y1, z + hi[1][1]), (x + hi[2][0], y1, z + hi[2][1])], top, max(1, int(round(w / 2))), max(1, int(round(d / 2))))
        if bottom:
            self.quad([(x + lo[0][0], y0, z + lo[0][1]), (x + lo[3][0], y0, z + lo[3][1]), (x + lo[2][0], y0, z + lo[2][1]), (x + lo[1][0], y0, z + lo[1][1])], side, 1, 1, (.4,) * 4)

    def spire(self, x, z, w, y0, y1, patch, down=2):
        """A roof of four sides that meet in a point."""
        c = [(-w / 2, w / 2), (w / 2, w / 2), (w / 2, -w / 2), (-w / 2, -w / 2)]
        for i in range(4):
            a, e = c[i], c[(i + 1) % 4]
            for k in range(down):
                t0, t1 = k / down, (k + 1) / down
                P = lambda p, t: (x + p[0] * t, y1 + (y0 - y1) * t, z + p[1] * t)
                self.b.face([P(a, t0), P(a, t1), P(e, t1), P(e, t0)] if k else [P(a, 0), P(a, t1), P(e, t1)],
                            [self.uv(patch, *p) for p in ([(.5 - t0 / 2, 0), (.5 - t1 / 2, 1), (.5 + t1 / 2, 1), (.5 + t0 / 2, 0)] if k else [(.5, 0), (.5 - t1 / 2, 1), (.5 + t1 / 2, 1)])],
                            [1] * (4 if k else 3))

    def drum(self, x, z, r, y0, y1, patch, round_=24, times=8, down=1, r1=None, foot=.6):
        r1 = r if r1 is None else r1
        for i in range(round_):
            w = [2 * np.pi * (i + k) / round_ for k in (0, 1)]
            P = lambda a, y, q: (x + np.sin(a) * q, y, z + np.cos(a) * q)
            u = [(i % (round_ // times) + k) / (round_ // times) for k in (0, 1)]
            for j in range(down):
                t = [j / down, (j + 1) / down]
                y, q = [y1 + (y0 - y1) * v for v in t], [r1 + (r - r1) * v for v in t]
                self.b.face([P(w[0], y[0], q[0]), P(w[0], y[1], q[1]), P(w[1], y[1], q[1]), P(w[1], y[0], q[0])],
                            [self.uv(patch, *p) for p in ((u[0], 0), (u[0], 1), (u[1], 1), (u[1], 0))], [1 - (1 - foot) * t[0], 1 - (1 - foot) * t[1], 1 - (1 - foot) * t[1], 1 - (1 - foot) * t[0]])

    def dome(self, x, z, r, y, rise, patch, round_=24, times=8, rings=4):
        for k in range(rings):
            a, e = k / rings, (k + 1) / rings
            self.drum(x, z, r * e, y + rise * (1 - e * e), y + rise * (1 - a * a), patch, round_, times, 1, r * a if k else .001, 1)

    def beam(self, a, z, w, patch="iron", ao=1.0):
        a, z = np.asarray(a, float), np.asarray(z, float)
        d = (z - a) / np.linalg.norm(z - a)
        u = np.cross(d, [0, 1, 0] if abs(d[1]) < .9 else [1, 0, 0]); u /= np.linalg.norm(u)
        v = np.cross(d, u)
        k = [(u + v) * w, (u - v) * w, (-u - v) * w, (-u + v) * w]
        long = min(1.0, np.linalg.norm(z - a) / 3)
        for i in range(4):
            j = (i + 1) % 4
            Q = [a + k[i], z + k[i], z + k[j], a + k[j]]
            if np.cross(Q[1] - Q[0], Q[2] - Q[0]) @ (k[i] + k[j]) < 0:
                Q = [Q[3], Q[2], Q[1], Q[0]]
            self.b.face(Q, [self.uv(patch, *p) for p in ((.42, 0), (.42, long), (.58, long), (.58, 0))], [ao] * 4)

    def lamp(self, x, y, z, r=.09):
        """A lamp that burns: an eight-sided drop."""
        for i in range(4):
            w = [np.pi / 4 + np.pi / 2 * (i + k) for k in (0, 1)]
            a, e = [(x + np.sin(t) * r, y, z + np.cos(t) * r) for t in w]
            for tip, q in (((x, y + r * 1.3, z), (a, e)), ((x, y - r * 1.3, z), (e, a))):
                self.b.face([tip, q[0], q[1]], [self.uv("lamp", .5, .5)] * 3)
        self.lights.append([x, y, z])


def clock():
    """A tower on a house of brick. Its dials lean back, so that the game's camera, which looks down steeply, can read them. 4 x 4 tiles."""
    f = Form(4, 4)
    f.box(0, 0, 3.96, 3.96, 0, .2, "stone", "stone", 6)
    f.box(0, 0, 3.4, 3.4, .2, 1.45, "bay", None, 2, 1)
    f.box(0, 0, 3.6, 3.6, 1.45, 1.62, "brass", "slate", 6)
    for x in (-1.45, 1.45):
        for z in (-1.45, 1.45):
            f.box(x, z, .5, .5, 1.62, 2.0, "stone"); f.spire(x, z, .56, 2.0, 2.65, "slate", 1)
    f.box(0, 0, 2.5, 2.5, 1.62, 2.0, "slate", None, 2, 1, .8, .26)
    f.box(0, 0, 1.96, 1.96, 2.0, 3.3, "arch", None, 2, 1, .8)
    for x in (-.98, .98):
        for z in (-.98, .98):
            f.box(x, z, .26, .26, 1.62, 3.3, "stone", None, 1, 3, .8)
    lo, hi, y0, y1 = 1.36, .52, 3.46, 4.98                      # the head: four leaning sides, each with a dial
    f.box(0, 0, lo * 2 + .16, lo * 2 + .16, 3.3, y0, "brass", "slate", 4, 1, .8, 0, True)
    f.box(0, 0, lo * 2, lo * 2, y0, y1, "slate", None, 2, 2, .85, lo - hi)
    for i in range(4):
        s, c = [(0, 1), (1, 0), (0, -1), (-1, 0)][i]
        out, side = np.array([s, 0, c]), np.array([c, 0, -s])
        up = np.array([-s * (lo - hi), y1 - y0, -c * (lo - hi)]); up /= np.linalg.norm(up)
        n = np.cross(side, up)
        n *= np.sign(n @ out)
        t = .46
        o = out * (lo + (hi - lo) * t) + np.array([0, y0 + (y1 - y0) * t, 0]) + n * .10
        r, k = .86, 28
        P = lambda a, q=r, d=0.0: o + (side * np.sin(a) + up * np.cos(a)) * q - n * d
        for e in range(k):
            a, z = 2 * np.pi * e / k, 2 * np.pi * (e + 1) / k
            w = [a, z] if np.cross(P(a) - o, P(z) - o) @ n > 0 else [z, a]
            f.b.face([o, P(w[0]), P(w[1])], [f.uv("dial", .5, .5)] + [f.uv("dial", .5 + .49 * np.sin(q), .5 - .49 * np.cos(q)) for q in w])
            f.quad([P(w[1]), P(w[1], r, .22), P(w[0], r, .22), P(w[0])], "brass", 1, 1, (1, .6, .6, 1), (.4, .4, .6, .6))
    f.box(0, 0, 1.3, 1.3, y1, y1 + .12, "brass", "slate", 2, 1, .8, 0, True)
    f.spire(0, 0, 1.12, y1 + .12, 6.0, "slate", 1)
    f.beam((0, 5.9, 0), (0, 6.5, 0), .035, "brass")
    f.lamp(0, 6.55, 0, .11)
    return f


def gasholder():
    """A bell of red lead that floats in a cage of iron. 6 x 6 tiles."""
    f = Form(6, 6)
    f.drum(0, 0, 2.94, 0, .42, "brick", 32, 16, 1, None, .6)
    f.dome(0, 0, 2.94, .42, .0, "stone", 32, 16, 1)
    f.drum(0, 0, 2.42, .42, 3.35, "drum", 32, 8, 2)
    f.drum(0, 0, 2.47, 1.80, 1.95, "steel", 32, 8)
    f.drum(0, 0, 2.47, 3.25, 3.42, "steel", 32, 8)
    f.dome(0, 0, 2.47, 3.42, .52, "drum", 32, 8, 4)
    f.drum(0, 0, .22, 3.9, 4.12, "brass", 8, 4); f.dome(0, 0, .22, 4.12, .1, "brass", 8, 4, 1)
    n, r = 12, 2.80
    P = lambda i, y, q=r: (np.sin(2 * np.pi * (i + .5) / n) * q, y, np.cos(2 * np.pi * (i + .5) / n) * q)
    for i in range(n):
        f.beam(P(i, .3), P(i, 5.0), .085)
        f.beam(P(i, .3, r + .12), P(i, 1.2, r + .02), .06)
        for y, w in ((2.55, .05), (2.75, .03), (4.70, .05), (4.95, .06)):
            f.beam(P(i, y), P(i + 1, y), w)
        for y0, y1 in ((2.55, 2.75), (4.70, 4.95)):              # the lattice of the rings
            f.beam(P(i, y0), P(i + .5, y1), .022); f.beam(P(i + .5, y1), P(i + 1, y0), .022)
        f.beam(P(i, .5), P(i + 1, 2.5), .018, ao=.8); f.beam(P(i + 1, .5), P(i, 2.5), .018, ao=.8)
        f.beam(P(i, 2.8), P(i + 1, 4.65), .018, ao=.9); f.beam(P(i + 1, 2.8), P(i, 4.65), .018, ao=.9)
        f.beam(P(i, 5.0), P(i, 5.22), .03, "brass"); f.lamp(*[P(i, 5.32)[k] for k in range(3)], .085)
    return f


def station():
    """A hall of glass over the platforms, with light in it, and a low house along the street. 8 x 5 tiles."""
    f = Form(8, 5)
    f.box(0, 0, 7.96, 4.96, 0, .16, "stone", "stone", 8)
    z0, z1, long, eave = -2.2, 1.25, 3.55, 1.45                  # the hall runs from left to right
    mid, half = (z0 + z1) / 2, (z1 - z0) / 2
    f.quad([(long, eave, z0), (long, .16, z0), (-long, .16, z0), (-long, eave, z0)], "bay", 6, 1, (1, .6, .6, 1))
    n, high = 10, 1.75
    arc = [(mid + np.cos(np.pi * i / n) * half, eave + np.sin(np.pi * i / n) * high) for i in range(n + 1)]
    for (za, ya), (zb, yb), i in zip(arc[:-1], arc[1:], range(n)):       # from the front eave over the ridge to the back
        lit = 1 <= i < n - 1
        f.quad([(-long, yb, zb), (-long, ya, za), (long, ya, za), (long, yb, zb)], "glass" if lit else "slate", 5, 1, (1,) * 4, (.0, (i % 2) * .5, 1, (i % 2) * .5 + .5) if lit else (0, 0, 1, 1))
    for k in range(6):                                            # iron ribs over the glass
        x = -long + 2 * long * k / 5
        for (za, ya), (zb, yb) in zip(arc[:-1], arc[1:]):
            s = 1.012
            f.beam((x, eave + (ya - eave) * s, mid + (za - mid) * s), (x, eave + (yb - eave) * s, mid + (zb - mid) * s), .055)
    f.beam((-long - .05, eave + high + .04, mid), (long + .05, eave + high + .04, mid), .07, "brass")
    for s in (-1, 1):                                             # its ends: a wall below, a fan of panes above
        x = s * long
        q = [(x, eave, z1 if s < 0 else z0)[:3], None, None, None]
        a, e = (z0, z1) if s < 0 else (z1, z0)
        f.quad([(x, eave, a), (x, .16, a), (x, .16, e), (x, eave, e)], "gate", 2, 1, (1, .6, .6, 1))
        for i in range(n):
            p0, p1 = arc[i], arc[i + 1]
            u = lambda p: f.uv("fan", .5 + (p[0] - mid) / half * .5 * -s, 1 - (p[1] - eave) / high)
            tri = [(x, eave, mid), (x, p0[1], p0[0]), (x, p1[1], p1[0])]
            t = [f.uv("fan", .5, 1), u(p0), u(p1)]
            f.b.face(tri if s < 0 else [tri[0], tri[2], tri[1]], t if s < 0 else [t[0], t[2], t[1]])
        del q
    f.box(0, 1.83, 5.2, 1.16, .16, 1.55, "bay", None, 5, 1)       # the house along the street
    f.box(0, 1.83, 5.36, 1.30, 1.55, 1.68, "brass", "tar", 8)
    for x in (-3.15, 3.15):                                       # two towers
        f.box(x, 1.62, 1.5, 1.5, .16, 2.7, "arch", None, 2, 1)
        f.box(x, 1.62, 1.64, 1.64, 2.7, 2.84, "brass", None, 3, 1, .8, 0, True)
        f.spire(x, 1.62, 1.6, 2.84, 3.95, "slate", 2)
        f.lamp(x, 4.02, 1.62, .08)
    f.box(0, 2.0, 1.3, .9, 1.68, 2.62, "brick", None, 2, 2)       # the middle, with a clock
    f.spire(0, 2.0, 1.42, 2.62, 3.2, "slate", 1)
    o, r = np.array([0, 2.14, 2.462]), .40
    for k in range(20):
        t = [2 * np.pi * (k + e) / 20 for e in (0, 1)]
        P = lambda a: o + np.array([np.sin(a) * r, np.cos(a) * r, 0])
        f.b.face([o, P(t[1]), P(t[0])], [f.uv("dial", .5 + .49 * np.sin(e), .5 - .49 * np.cos(e)) if j else f.uv("dial", .5, .5) for j, e in enumerate((0, t[1], t[0]))])
    f.quad([(-2.7, 1.06, 2.41), (-2.7, .92, 2.48), (2.7, .92, 2.48), (2.7, 1.06, 2.41)], "brass", 8)      # an awning
    for x in (-2.4, -1.2, 0, 1.2, 2.4):
        f.lamp(x, .82, 2.46, .06)
    return f


def crane():
    """A dock crane that has picked something up. 4 x 4 tiles; its arm reaches over the street."""
    f = Form(4, 4)
    f.box(0, 0, 3.96, 3.96, 0, .14, "stone", "stone", 4)
    L = 1.55
    for x in (-L, L):
        for z in (-L, L):
            f.box(x, z, .52, .52, .14, .5, "steel", "steel")
            f.beam((x, .4, z), (x * .72, 3.0, z * .72), .13, "steel")
    for a, e in (((-L, -L), (L, -L)), ((L, -L), (L, L)), ((L, L), (-L, L)), ((-L, L), (-L, -L))):
        k = lambda p, y: (p[0] * (1 - .28 * (y - .4) / 2.6), y, p[1] * (1 - .28 * (y - .4) / 2.6))
        f.beam(k(a, 1.6), k(e, 1.6), .06); f.beam(k(a, 1.6), k(e, 3.0), .04); f.beam(k(e, 1.6), k(a, 3.0), .04)
    f.box(0, 0, 2.7, 2.7, 3.0, 3.2, "steel", "tar", 2, 1, .8, 0, True)
    f.drum(0, 0, .78, 3.2, 3.42, "brass", 20, 10)
    turn = np.radians(38)                                          # the house and its arm stand at an angle to the street
    T = lambda x, y, z: (x * np.cos(turn) + z * np.sin(turn), y, -x * np.sin(turn) + z * np.cos(turn))
    w, d, y0, y1 = .78, 1.05, 3.42, 4.75                           # the house: arm toward its +x
    c = [(-d, w), (d, w), (d, -w), (-d, -w)]
    for i in range(4):
        a, e = c[i], c[(i + 1) % 4]
        f.quad([T(a[0], y1, a[1]), T(a[0], y0, a[1]), T(e[0], y0, e[1]), T(e[0], y1, e[1])], "bay" if i in (0, 1) else "drum", 1, 1, (1, .75, .75, 1))
    f.quad([T(-d - .1, y1 + .05, -w - .1), T(-d - .1, y1 + .05, 0), T(d + .1, y1 + .05, 0), T(d + .1, y1 + .05, -w - .1)][::1], "slate", 2)
    for s in (-1, 1):                                              # a low gable over it
        r = [T(-d - .1, y1 + .42, 0), T(-d - .1, y1, s * (w + .1)), T(d + .1, y1, s * (w + .1)), T(d + .1, y1 + .42, 0)]
        f.quad(r if s > 0 else r[::-1], "slate", 2)
        f.b.face([T(s * (d + .1), y1 + .42, 0)] + ([T(d + .1, y1, w + .1), T(d + .1, y1, -w - .1)] if s > 0 else [T(-d - .1, y1, -w - .1), T(-d - .1, y1, w + .1)]), [f.uv("drum", *p) for p in ((.5, 0), (0, 1), (1, 1))])
    f.box(*[T(-1.35, 0, 0)[k] for k in (0, 2)], .8, .8, 3.45, 4.15, "steel", "steel", 1, 1, .8, 0, True)     # the counterweight
    foot, tip = np.array([d, 3.75, 0]), np.array([2.75, 6.5, 0])
    n = 7
    R = lambda t, a, b: T(*(foot + (tip - foot) * t + np.array([-.55 * a, .28 * a, 0]) * (1 - .75 * t) + np.array([0, 0, .42 * b]) * (1 - .8 * t)))
    for a, b in ((0, -1), (0, 1), (1, -1), (1, 1)):
        f.beam(R(0, a, b), R(1, a, b), .045, "drum")
    for i in range(n):
        t0, t1 = i / n, (i + 1) / n
        for b in (-1, 1):
            f.beam(R(t0, 0, b), R(t1, 1, b), .022, "drum"); f.beam(R(t1, 0, b), R(t1, 1, b), .022, "drum")
        for a in (0, 1):
            f.beam(R(t0, a, -1), R(t1, a, 1), .020, "drum"); f.beam(R(t1, a, -1), R(t1, a, 1), .020, "drum")
    top = np.array(T(-.2, 5.6, 0))
    f.beam(T(.5, y1 + .3, 0), top, .06); f.beam(T(-.9, y1 + .3, 0), top, .05)
    end = np.array(T(*tip))
    f.beam(top, end, .018); f.beam(top, T(-1.35, 4.15, 0), .018)
    f.beam(end, (end[0], 3.0, end[2]), .016)
    f.box(end[0], end[2], .16, .16, 2.75, 3.02, "brass")
    f.box(end[0], end[2], .78, .62, 2.02, 2.58, "wood", "wood", 1, 1, .8, 0, True)
    for s in (-1, 1):
        f.beam((end[0], 2.8, end[2]), (end[0] + .36 * s, 2.58, end[2] + .28), .012); f.beam((end[0], 2.8, end[2]), (end[0] + .36 * s, 2.58, end[2] - .28), .012)
    f.lamp(*(end + [0, .14, 0]), .10)
    for x in (-1.3, 1.3):
        f.lamp(x, 2.88, 1.36, .07)
    return f


SOLID = {"clock": 4.4, "gasholder": 3.9, "station": 2.9, "crane": 3.4}      # up to here, in tiles, it throws a shadow and hides what is behind it
FORMS = {"clock": clock, "gasholder": gasholder, "station": station, "crane": crane}


def make(kind, C, Mk, check):
    f = FORMS[kind]()
    id = "landmark_" + kind
    v, n, u, c, t = [np.concatenate(p) for p in f.b.parts["Body"]]
    v = v / f.wide                                                # like a building: one unit wide
    lum = C.mean(2)
    g = lambda s: cv2.GaussianBlur(lum, (0, 0), s)
    h = .6 * (g(1.6) - g(18)) + .4 * (g(.8) - g(5))
    h = np.clip(h / (5 * h.std()), -.5, .5) * (1 - Mk[..., :2].max(2))
    dx, dy = np.roll(h, -1, 1) - np.roll(h, 1, 1), np.roll(h, -1, 0) - np.roll(h, 1, 0)
    Rl = np.stack([.5 - dx * 1.6, .5 + dy * 1.6, .5 + h], 2)
    save = lambda a, end, q: Image.fromarray((np.clip(a, 0, 1) * 255 + .5).astype(np.uint8)).save(os.path.join(M.OUT, end), quality=q, method=6)
    if kind == "clock":                                            # one sheet for all of them
        save(C, "landmark_color.webp", 90); save(M.half(Mk), "landmark_mask.webp", 90); save(M.half(Rl), "landmark_relief.webp", 86)
    B.write(os.path.join(M.OUT, id + ".glb"), {"Body": [v, n, u, c, t]}, f.b.pivot)
    size = [1.0, float(v[:, 1].max()), f.deep / f.wide]
    M.note(id, dict(size=np.round(size, 4).tolist(), triangles=int(len(t)), relief=True, sheet="landmark", tiles=[f.wide, f.deep], solid=SOLID[kind], parts={},
                    lights=[np.round(np.array(p) / f.wide, 4).tolist() for p in f.lights]))
    print(f"{id}: {len(t)} triangles, {v[:, 1].max() * f.wide:.1f} tiles high")
    if check:
        k = (v.min(0) + v.max(0)) / 2
        r = np.linalg.norm(np.ptp(v, axis=0)) / 2
        os.makedirs(check, exist_ok=True)
        Image.fromarray((np.clip(np.hstack([M.draw(v - k, t, u, n, C, Mk, M.Camera([up, turn, 6, 640 * .47 / r, 320, 320]), 640) for up, turn in ((62, 0), (35, 30))]), 0, 1) * 255).astype(np.uint8)).save(os.path.join(check, id + ".jpg"), quality=90)


if __name__ == "__main__":
    a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    a.add_argument("ids", nargs="*")
    a.add_argument("--check")
    a = a.parse_args()
    C = sheet()
    Mk = M.marks(C, least=7)
    Mk[..., 0] = 0                                                 # nothing on them belongs to a side
    for k, warm in (("dial", None), ("lamp", 1.0)):
        y, x = divmod(PATCH.index(k), 4)
        s = np.s_[y * CELL:(y + 1) * CELL, x * CELL:(x + 1) * CELL]
        Mk[s][..., 1] = warm if warm else M.smooth(.45, .75, C[s].max(2))
        Mk[s][..., 2] *= 1 - Mk[s][..., 1]
    if a.check:
        os.makedirs(a.check, exist_ok=True)
        Image.fromarray((np.clip(np.hstack([C, Mk]), 0, 1) * 255).astype(np.uint8)).save(os.path.join(a.check, "sheet.jpg"), quality=90)
    for k in a.ids or FORMS:
        make(k, C, Mk, a.check)
