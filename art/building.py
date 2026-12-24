"""Builds a building from its roof plan and its front wall, with true straight edges.

    python art/building.py <id>... [--check=<folder>]

Reads art/sources/<id>_roof.webp and <id>_front.webp and the entry of art/set.json, and writes the same
files as art/model.py, plus <id>_relief.webp (the slope of bricks, slates and pipes). The entry says what
stands up from the roof; places are shares of the roof plan, x from the left and y from the back, and
heights are shares of the building's width:

    "forms": [{"box": [x0, y0, x1, y1], "h": .1}            a block; "ridge": "x" | "y" | "point" and "rise" give it a roof,
              {"round": [x, y, r], "h": .1}                  "slope": "n" | "s" | "e" | "w" makes that side the high one
              {"round": [x, y, r], "h": .1, "spin": 2.4}]    a round top that turns, such as a fan
              {"box": [...], "h": .1, "wall": y}             the plan shows its front wall too, from the box down to y,
              {"box": [...], "h": .1, "vault": .09}          a round vault that runs from back to front,
              {"box": [...], "h": .3, "top": [x0, y0, x1, y1]}   leaning sides, such as a mansard roof
              {"house": [x0, y0, x1, y1], "h": 0, "rise": .2, "cover": [y0, y1], "gable": [y0, y1]}
                                                             a steep roof from back to front; the plan shows its slates in
                                                             "cover" and its front gable, lying flat, in "gable"
              {"mast": [x, y], "foot": .1, "tall": .8, "metal": [x, y], "lamp": [x, y]}
                                                             a lattice mast; its metal and its lamp take their color from there
              "on": .3                                       it stands on something that high
    "stack": [v0, v1, n]                                     the band of the front wall that comes n times, for more floors
    "front_cut": v                                           leave out what the front picture shows above v
    "clean": [x, y], "wipe": [[x0, y0, x1, y1]]              a bare piece of roof, and places to cover with it
    "parapet": [width, height]                               the rim around the roof
    "props": [{"id": "mast_hackers", "at": [x, y], "tall": .8, "turn": 0, "moves": "sweep .5"}]
    "smoke": [[x, y, h]]                                     mouths of chimneys
"""
import argparse
import json
import os
import struct
import sys

import cv2
import numpy as np
from PIL import Image

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import model as M  # noqa: E402

WIDE = 1024


def rectangle(path):
    """The picture cut to its outline, with whatever is see-through at the rim filled in."""
    rgb, a = M.picture(path)
    solid = (a > .5).astype(np.float32)
    # a gable or a sign that sticks out does not count: a row belongs to the rectangle when most of it is filled
    rows, cols = np.nonzero(solid.mean(1) > .7 * solid.mean(1).max())[0], np.nonzero(solid.mean(0) > .7 * solid.mean(0).max())[0]
    y0, y1, x0, x1 = rows[0] + 3, rows[-1] - 3, cols[0] + 3, cols[-1] - 3
    rgb, a = rgb[y0:y1, x0:x1], a[y0:y1, x0:x1]
    bad = (a < .9).astype(np.uint8)
    if bad.any():
        im = (np.clip(rgb, 0, 1) * 255).astype(np.uint8)
        rgb = cv2.inpaint(im, cv2.dilate(bad, np.ones((3, 3), np.uint8)), 5, cv2.INPAINT_TELEA).astype(np.float32) / 255
    return rgb


class Build:
    def __init__(self):
        self.parts = {"Body": [[], [], [], [], []]}
        self.pivot = {"Body": np.zeros(3)}

    def face(self, pts, uv, ao=None, part="Body"):
        """A flat face of three or more corners, counterclockwise from outside."""
        P = np.asarray(pts, float) - self.pivot[part]
        n = np.cross(P[1] - P[0], P[2] - P[0])
        if len(P) > 3 and np.linalg.norm(n) < 1e-9:
            n = np.cross(P[2] - P[0], P[3] - P[0])
        n /= max(np.linalg.norm(n), 1e-9)
        v, nn, u, c, t = self.parts[part]
        k = sum(len(x) for x in v)
        v.append(P); nn.append(np.tile(n, (len(P), 1))); u.append(np.asarray(uv, float))
        c.append(np.asarray(ao if ao is not None else [1] * len(P), float))
        t.append(np.array([[k, k + i, k + i + 1] for i in range(1, len(P) - 1)]))


def make(item, check):
    id = item["id"]
    src = os.path.join(M.ROOT, "art", "sources", id)
    roof, front = rectangle(src + "_roof.webp"), rectangle(src + "_front.webp")
    if "front_cut" in item:
        front = front[int(item["front_cut"] * len(front)):]
    if "stack" in item:         # more floors: a band of the front wall, from v0 to v1, comes n times
        v0, v1, n = item["stack"]
        a, z = int(v0 * len(front)), int(v1 * len(front))
        front = np.vstack([front[:a]] + [front[a:z]] * int(n) + [front[z:]])
    D = item.get("deep", roof.shape[0] / roof.shape[1])
    H = item.get("high", front.shape[0] / front.shape[1])
    rh, fh = int(round(WIDE * min(D, 1.0))), int(round(WIDE * H))
    walls = [f for f in item.get("forms", []) if "wall" in f]
    xh = max([int((f["wall"] - f["box"][3]) * rh) + 2 for f in walls] or [0])      # a strip for the small front walls
    tall = (rh + fh + 8 + (xh + 8 if xh else 0) + 3) // 4 * 4
    C = np.zeros((tall, WIDE, 3), np.float32)
    roof = cv2.resize(roof, (WIDE, rh), interpolation=cv2.INTER_AREA)
    front = cv2.resize(front, (WIDE, fh), interpolation=cv2.INTER_AREA)
    Mk = np.zeros_like(C)
    mr, mf = M.marks(roof, least=9), M.marks(front, least=7)
    at, y0 = 0, rh + fh + 16
    for f in walls:
        a, z = (int(f["box"][0] * WIDE), int(f["box"][3] * rh)), (int(f["box"][2] * WIDE), int(f["wall"] * rh))
        w, h = z[0] - a[0], z[1] - a[1]
        C[y0:y0 + h, at:at + w], Mk[y0:y0 + h, at:at + w] = roof[a[1]:z[1], a[0]:z[0]], mr[a[1]:z[1], a[0]:z[0]]
        f["_uv"] = [at / WIDE, y0 / tall, (at + w) / WIDE, (y0 + h) / tall]
        at += w + 6
    bare = item.get("clean")
    for x0, y0, x1, y1 in item.get("wipe", []) + [[f["box"][0] - .008, f["box"][3], f["box"][2] + .008, f["wall"] + .012] for f in walls]:
        x0, x1, y0, y1 = int(x0 * WIDE), int(x1 * WIDE), int(y0 * rh), int(y1 * rh)
        cx, cy, n = int(bare[0] * WIDE), int(bare[1] * rh), int(item.get("clean_size", .09) * WIDE)
        tile = roof[cy:cy + n, cx:cx + n]
        tile = np.vstack([np.hstack([tile, tile[:, ::-1]]), np.hstack([tile[::-1], tile[::-1, ::-1]])])
        roof[y0:y1, x0:x1] = np.tile(tile, ((y1 - y0) // len(tile) + 1, (x1 - x0) // len(tile) + 1, 1))[:y1 - y0, :x1 - x0]
        mr[y0:y1, x0:x1] = 0
    # the roof is darker where something stands on it or beside it
    shadow = np.ones((rh, WIDE), np.float32)
    px = lambda x, y: (int(round(x * WIDE)), int(round(y * rh)))
    for f in item.get("forms", []):
        z = np.zeros((rh, WIDE), np.float32)
        if "house" in f or "mast" in f:
            continue
        if "box" in f:
            cv2.rectangle(z, px(*f["box"][:2]), px(*f["box"][2:]), 1, -1)
        else:
            cv2.circle(z, px(*f["round"][:2]), int(f["round"][2] * WIDE), 1, -1)
        reach = max(6, f["h"] * WIDE * .45)
        near = cv2.GaussianBlur(cv2.warpAffine(z, np.float32([[1, 0, -reach * .4], [0, 1, reach * .25]]), (WIDE, rh)), (0, 0), reach * .5)
        shadow *= 1 - .62 * near * (1 - z)
    pw, ph = item.get("parapet", [.022, .035])
    k = int(pw * WIDE)
    z = np.zeros((rh, WIDE), np.float32)
    z[:k], z[-k:], z[:, :k], z[:, -k:] = 1, 1, 1, 1
    shadow *= 1 - .5 * np.clip(cv2.GaussianBlur(z, (0, 0), max(4, ph * WIDE * .5)) * 1.5, 0, 1) * (1 - z)
    roof = roof * (shadow[..., None] * (1 - mr[..., :2].max(2, keepdims=True)) + mr[..., :2].max(2, keepdims=True))
    y = np.linspace(0, 1, fh)[:, None, None]
    front = front * (1 - .45 * M.smooth(.72, 1.0, y) * (1 - mf[..., :2].max(2, keepdims=True)))
    C[:rh], C[rh + 8:rh + 8 + fh] = roof, front
    C[rh:rh + 8] = roof[-1:]
    Mk[:rh], Mk[rh + 8:rh + 8 + fh] = mr, mf
    if item.get("team") is False:
        z = Mk[..., :1].copy()
        Mk[..., 1:2] = np.maximum(Mk[..., 1:2], z)
        C = C * (1 - z) + C.max(2, keepdims=True) * np.float32([1, .68, .30]) * z
        Mk[..., 0] = 0
    if "warm" in item:
        Mk[..., 1] *= item["warm"]

    R = lambda x, y: ((x * WIDE) / WIDE, (y * (rh - 1) + .5) / tall)                       # place in the roof plan
    F = lambda x, y: ((.5 + x * (WIDE - 1)) / WIDE, (rh + 8 + .5 + y * (fh - 1)) / tall)   # place in the front wall, y from the top
    P = lambda x, y, h: np.array([x - .5, h, (y - .5) * D])
    b = Build()
    top = H + ph
    f = lambda a, c: [F(a, 0), F(c, 0), F(c, 1), F(a, 1)]
    q = lambda a, c, d, e: [a, d, e, c]
    # walls, seen from outside: front, right, back, left. The front picture carries the parapet too.
    b.face([P(0, 1, top), P(0, 1, 0), P(1, 1, 0), P(1, 1, top)], [F(0, 0), F(0, 1), F(1, 1), F(1, 0)])
    s = min(1.0, D)
    b.face([P(1, 1, top), P(1, 1, 0), P(1, 0, 0), P(1, 0, top)], [F(1 - s * .5, 0), F(1 - s * .5, 1), F(1, 1), F(1, 0)] if s < .9 else [F(1, 0), F(1, 1), F(0, 1), F(0, 0)], [.85] * 4)
    b.face([P(1, 0, top), P(1, 0, 0), P(0, 0, 0), P(0, 0, top)], [F(1, 0), F(1, 1), F(0, 1), F(0, 0)], [.8] * 4)
    b.face([P(0, 0, top), P(0, 0, 0), P(0, 1, 0), P(0, 1, top)], [F(0, 0), F(0, 1), F(s * .5, 1), F(s * .5, 0)] if s < .9 else [F(1, 0), F(1, 1), F(0, 1), F(0, 0)], [.85] * 4)
    # roof and rim
    py = pw / D
    b.face([P(pw, py, H), P(pw, 1 - py, H), P(1 - pw, 1 - py, H), P(1 - pw, py, H)], [R(pw, py), R(pw, 1 - py), R(1 - pw, 1 - py), R(1 - pw, py)])
    rim = [((0, 0), (pw, py), (1 - pw, py), (1, 0)), ((1, 0), (1 - pw, py), (1 - pw, 1 - py), (1, 1)), ((1, 1), (1 - pw, 1 - py), (pw, 1 - py), (0, 1)), ((0, 1), (pw, 1 - py), (pw, py), (0, 0))]
    for o0, i0, i1, o1 in rim:
        b.face([P(*o0, top), P(*i0, top), P(*i1, top), P(*o1, top)], [R(*o0), R(*i0), R(*i1), R(*o1)])
        b.face([P(*i0, top), P(*i0, H), P(*i1, H), P(*i1, top)], [R(*i0), R(*i0), R(*i1), R(*i1)], [.8, .45, .45, .8])
    n = 0
    for g in item.get("forms", []):
        h, base = g.get("h", 0), H + g.get("on", 0)
        if "house" in g:
            x0, y0, x1, y1 = g["house"]
            (c0, c1), (g0, g1), xm = g["cover"], g["gable"], (x0 + x1) / 2
            eave, peak = base + h, base + h + g["rise"]
            b.face([P(x0, y0, eave), P(x0, y1, eave), P(xm, y1, peak), P(xm, y0, peak)], [R(x0, c0), R(x0, c1), R(xm, c1), R(xm, c0)], [.7, .7, 1, 1])
            b.face([P(xm, y0, peak), P(xm, y1, peak), P(x1, y1, eave), P(x1, y0, eave)], [R(xm, c0), R(xm, c1), R(x1, c1), R(x1, c0)], [1, 1, .7, .7])
            b.face([P(x0, y1, eave), P(x1, y1, eave), P(xm, y1, peak)], [R(x0, g1), R(x1, g1), R(xm, g0)])
            b.face([P(x1, y0, eave), P(x0, y0, eave), P(xm, y0, peak)], [R(x1, c0), R(x0, c0), R(xm, c0 + .03)], [.6, .6, .8])
            continue
        if "mast" in g:
            x, y = g["mast"]
            foot, up, m, lamp = g["foot"] / 2, g["tall"], g["metal"], g["lamp"]
            O = P(x, y, base)

            def beam(a, z, w, at=m, ao=1.0):
                a, z = O + a, O + z
                d = (z - a) / np.linalg.norm(z - a)
                u = np.cross(d, [0, 1, 0] if abs(d[1]) < .9 else [1, 0, 0])
                u /= np.linalg.norm(u)
                v = np.cross(d, u)
                k = [(u + v) * w, (u - v) * w, (-u - v) * w, (-u + v) * w]
                for i in range(4):
                    j = (i + 1) % 4
                    Q = [a + k[i], a + k[j], z + k[j], z + k[i]]
                    if np.cross(Q[1] - Q[0], Q[2] - Q[0]) @ (k[i] + k[j]) < 0:
                        Q = Q[::-1]
                    e = .008
                    b.face(Q, [R(at[0] - e, at[1] - e), R(at[0] + e, at[1] - e), R(at[0] + e, at[1] + e), R(at[0] - e, at[1] + e)], [ao] * 4)
            half = lambda t: foot * (1 - .80 * t)
            corner = lambda i, t: np.array([(1, 1, -1, -1)[i % 4] * half(t), t * up, (1, -1, -1, 1)[i % 4] * half(t)])
            floors = [0, .27, .50, .70, .87, 1]
            for i in range(4):
                beam(corner(i, 0), corner(i, 1), .0085)
                for t0, t1 in zip(floors[:-1], floors[1:]):
                    beam(corner(i, t1), corner(i + 1, t1), .0055)
                    beam(corner(i, t0), corner(i + 1, t1), .0042, ao=.8)
                    beam(corner(i + 1, t0), corner(i, t1), .0042, ao=.8)
            beam(np.array([0, up, 0]), np.array([0, up * 1.13, 0]), .020, lamp)
            beam(np.array([0, up * 1.13, 0]), np.array([0, up * 1.16, 0]), .026)
            beam(np.array([0, up * 1.16, 0]), np.array([0, up * 1.38, 0]), .004)
            for t, w in ((1.22, .055), (1.29, .035)):
                beam(np.array([-w, up * t, 0]), np.array([w, up * t, 0]), .0035)
            continue
        if "box" in g:
            x0, y0, x1, y1 = g["box"]
            c = [(x0, y0), (x0, y1), (x1, y1), (x1, y0)]       # back left, front left, front right, back right
            up = [h] * 4
            if "slope" in g:                                    # only one side is high
                hi = {"n": (0, 3), "s": (1, 2), "w": (0, 1), "e": (2, 3)}[g["slope"]]
                up = [h if i in hi else g.get("low", .01) for i in range(4)]
            if "top" in g:
                a0, b0, a1, b1 = g["top"]
                e = [(a0, b0), (a0, b1), (a1, b1), (a1, b0)]
                for i in range(4):
                    j = (i + 1) % 4
                    b.face([P(*e[i], base + h), P(*c[i], base), P(*c[j], base), P(*e[j], base + h)], [R(*e[i]), R(*c[i]), R(*c[j]), R(*e[j])], [1, .8, .8, 1])
                b.face([P(*p, base + h) for p in e], [R(*p) for p in e])
                continue
            m = lambda i, j: ((c[i][0] + c[j][0]) / 2, (c[i][1] + c[j][1]) / 2)
            Q = [P(*c[i], base + up[i]) for i in range(4)]
            inner = ((x0 + x1) / 2, (y0 + y1) / 2)
            for i in range(4):
                j = (i + 1) % 4
                pull = lambda p: (p[0] + (inner[0] - p[0]) * .06, p[1] + (inner[1] - p[1]) * .06)
                if i == 1 and "_uv" in g:
                    u0, v0, u1, v1 = g["_uv"]
                    b.face([Q[i], P(*c[i], base), P(*c[j], base), Q[j]], [(u0, v0), (u0, v1), (u1, v1), (u1, v0)], [1, .8, .8, 1])
                    continue
                b.face([Q[i], P(*c[i], base), P(*c[j], base), Q[j]], [R(*pull(c[i])), R(*c[i]), R(*c[j]), R(*pull(c[j]))], [.85, .4, .4, .85])
            rise = g.get("rise", 0)
            if "vault" in g:
                n8 = 8
                arc = [(x0 + (x1 - x0) * i / n8, base + h + g["vault"] * np.sin(np.pi * i / n8)) for i in range(n8 + 1)]
                for (xa, ha), (xb, hb) in zip(arc[:-1], arc[1:]):
                    b.face([P(xa, y0, ha), P(xa, y1, ha), P(xb, y1, hb), P(xb, y0, hb)], [R(xa, y0), R(xa, y1), R(xb, y1), R(xb, y0)])
                for y, order in ((y1, 1), (y0, -1)):
                    pts = [P(xx, y, hh) for xx, hh in arc][::-1 * order]
                    b.face(pts, [R(xx, y + (-.02 if y == y1 else .02)) for xx, hh in arc][::-1 * order], [.7] * len(pts))
            elif g.get("ridge") in ("x", "y"):
                e = g.get("hip", 0.0)                           # how far the ridge stops before the ends
                a, z = (m(0, 1), m(2, 3)) if g["ridge"] == "x" else (m(0, 3), m(1, 2))
                a, z = (a[0] + (z[0] - a[0]) * e, a[1] + (z[1] - a[1]) * e), (z[0] + (a[0] - z[0]) * e, z[1] + (a[1] - z[1]) * e)
                A, Z = P(*a, base + h + rise), P(*z, base + h + rise)
                sides = [([1, 2], Z, A, z, a), ([3, 0], A, Z, a, z)] if g["ridge"] == "x" else [([0, 1], Z, A, z, a), ([2, 3], A, Z, a, z)]
                for (i, j), r1, r0, u1, u0 in sides:
                    b.face([Q[i], Q[j], r1, r0], [R(*c[i]), R(*c[j]), R(*u1), R(*u0)])
                ends = [([0, 1], A, a), ([2, 3], Z, z)] if g["ridge"] == "x" else [([3, 0], A, a), ([1, 2], Z, z)]
                for (i, j), r0, u0 in ends:
                    b.face([Q[i], Q[j], r0], [R(*c[i]), R(*c[j]), R(*u0)], [.8, .8, .9])
            elif g.get("ridge") == "point":
                T = P(*inner, base + h + rise)
                for i in range(4):
                    j = (i + 1) % 4
                    b.face([Q[i], Q[j], T], [R(*c[i]), R(*c[j]), R(*inner)])
            else:
                b.face(Q, [R(*p) for p in c])
        else:
            x, y, r = g["round"]
            a = -np.linspace(0, 2 * np.pi, 29)[:-1]
            c = [(x + np.cos(t) * r, y + np.sin(t) * r / D) for t in a]
            q = [(x + np.cos(t) * r * .92, y + np.sin(t) * r * .92 / D) for t in a]
            for i in range(28):
                j = (i + 1) % 28
                b.face([P(*c[i], base + h), P(*c[i], base), P(*c[j], base), P(*c[j], base + h)], [R(*q[i]), R(*c[i]), R(*c[j]), R(*q[j])], [.85, .4, .4, .85])
            rise = g.get("rise", 0)
            for i in range(28):
                j = (i + 1) % 28
                b.face([P(*c[i], base + h), P(*c[j], base + h), P(x, y, base + h + rise)], [R(*c[i]), R(*c[j]), R(x, y)])
            if "spin" in g:
                n += 1
                name, w = f"Spin{n}", g.get("blades", .8)
                b.parts[name], b.pivot[name] = [[], [], [], [], []], P(x, y, base + h + .003)
                for i in range(28):
                    j = (i + 1) % 28
                    e = lambda p: (x + (p[0] - x) * w, y + (p[1] - y) * w)
                    b.face([P(*e(c[i]), base + h + .003), P(*e(c[j]), base + h + .003), P(x, y, base + h + .003)], [R(*e(c[i])), R(*e(c[j])), R(x, y)], part=name)
    lum = C.mean(2)
    g = lambda s: cv2.GaussianBlur(lum, (0, 0), s)
    hgt = .6 * (g(1.6) - g(18)) + .4 * (g(.8) - g(5))
    hgt = np.clip(hgt / (5 * hgt.std()), -.5, .5) * (1 - Mk[..., :2].max(2))
    dx, dy = np.roll(hgt, -1, 1) - np.roll(hgt, 1, 1), np.roll(hgt, -1, 0) - np.roll(hgt, 1, 0)
    Rl = np.stack([.5 - dx * 1.6, .5 + dy * 1.6, .5 + hgt], 2)
    save = lambda a, end, q: Image.fromarray((np.clip(a, 0, 1) * 255 + .5).astype(np.uint8)).save(os.path.join(M.OUT, id + end), quality=q, method=6)
    os.makedirs(M.OUT, exist_ok=True)
    save(C, "_color.webp", 92); save(M.half(Mk), "_mask.webp", 90); save(M.half(Rl), "_relief.webp", 88)
    V = {k: [np.concatenate(x) if i != 4 else np.concatenate(x) for i, x in enumerate(p)] for k, p in b.parts.items()}
    write(os.path.join(M.OUT, id + ".glb"), V, b.pivot)
    size = [1.0, float(max((v[0] + b.pivot[k])[:, 1].max() for k, v in V.items())), float(D)]
    facts = dict(size=np.round(size, 4).tolist(), triangles=int(sum(len(v[4]) for v in V.values())), relief=True,
                 parts={f"Spin{i + 1}": f"spin {g['spin']}" for i, g in enumerate([g for g in item.get("forms", []) if "spin" in g])})
    if item.get("props"):
        facts["props"] = [dict(q, at=np.round(P(*q["at"], H + q.get("on", 0)), 4).tolist()) for q in item["props"]]
    if item.get("smoke"):
        facts["smoke"] = [np.round(P(x, y, H + h), 4).tolist() for x, y, h in item["smoke"]]
    M.note(id, facts)
    print(f"{id}: {facts['triangles']} triangles, {D:.2f} deep, {H:.2f} high")
    if check:
        v = np.vstack([x[0] + b.pivot[k] for k, x in V.items()]); nn = np.vstack([x[1] for x in V.values()]); u = np.vstack([x[2] for x in V.values()])
        t, o = [], 0
        for x in V.values():
            t.append(x[4] + o); o += len(x[0])
        t = np.vstack(t)
        c = (v.min(0) + v.max(0)) / 2
        r = np.linalg.norm(np.ptp(v, axis=0)) / 2
        u2 = u * [1, tall / WIDE]           # draw() expects a square texture
        pad = np.zeros((max(tall, WIDE), max(tall, WIDE), 3), np.float32)
        Cq, Mq = pad.copy(), pad.copy()
        Cq[:tall, :WIDE], Mq[:tall, :WIDE] = C, Mk
        u2 = u * [WIDE / len(pad), tall / len(pad)]
        row = [M.draw(v - c, t, u2, nn, Cq, Mq, M.Camera([up, turn, 6, 480 * .47 / r, 240, 240]), 480) for up, turn in ((62, 0), (62, 12), (40, 25))]
        plan = cv2.resize(C, (int(480 * WIDE / tall), 480), interpolation=cv2.INTER_AREA)
        os.makedirs(check, exist_ok=True)
        Image.fromarray((np.clip(np.hstack([plan] + row), 0, 1) * 255).astype(np.uint8)).save(os.path.join(check, id + ".jpg"), quality=90)


def write(path, V, pivot):
    blob, views, acc = bytearray(), [], []

    def put(x, kind, target):
        while len(blob) % 4:
            blob.append(0)
        views.append(dict(buffer=0, byteOffset=len(blob), byteLength=x.nbytes, target=target))
        blob.extend(np.ascontiguousarray(x).tobytes())
        a = dict(bufferView=len(views) - 1, componentType={"f": 5126, "I": 5125}[x.dtype.char], count=len(x), type=kind)
        if kind == "VEC3":
            a.update(min=x.min(0).tolist(), max=x.max(0).tolist())
        acc.append(a)
        return len(acc) - 1
    f = lambda x: np.asarray(x, np.float32)
    meshes, nodes = [], []
    for k, (v, n, u, c, t) in V.items():
        col = np.stack([c, c, c, np.ones_like(c)], 1) if c.ndim == 1 else c
        meshes.append(dict(name=k, primitives=[dict(attributes=dict(POSITION=put(f(v), "VEC3", 34962), NORMAL=put(f(n), "VEC3", 34962), TEXCOORD_0=put(f(u), "VEC2", 34962), COLOR_0=put(f(col), "VEC4", 34962)),
                                                    indices=put(t.astype(np.uint32).ravel(), "SCALAR", 34963), material=0)]))
        nodes.append(dict(name=k, mesh=len(meshes) - 1, translation=pivot[k].tolist()))
    while len(blob) % 4:
        blob.append(0)
    j = dict(asset=dict(version="2.0", generator="art/building.py"), scene=0, scenes=[dict(nodes=[len(nodes)])], nodes=nodes + [dict(name="Building", children=list(range(len(nodes))))], meshes=meshes,
             materials=[dict(name="foundry", pbrMetallicRoughness=dict(metallicFactor=0))], accessors=acc, bufferViews=views, buffers=[dict(byteLength=len(blob))])
    head = json.dumps(j, separators=(",", ":")).encode()
    head += b" " * (-len(head) % 4)
    with open(path, "wb") as o:
        o.write(struct.pack("<4sII", b"glTF", 2, 28 + len(head) + len(blob)) + struct.pack("<I4s", len(head), b"JSON") + head + struct.pack("<I4s", len(blob), b"BIN\0") + bytes(blob))


if __name__ == "__main__":
    a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    a.add_argument("ids", nargs="+")
    a.add_argument("--check")
    a = a.parse_args()
    items = {i["id"]: i for i in json.load(open(os.path.join(M.ROOT, "art", "set.json")))["items"]}
    for id in a.ids:
        make(items[id], a.check)
