"""Builds a building from the one picture that shows it the way the game does: from the front, sixty degrees above.

    python art/stage.py <id>... [--check=<folder>]

The game's camera never turns, so the picture itself is laid over simple forms from the place it was drawn from, and every
pixel lands where the artist put it. Side walls, which the picture cannot show, take the front wall beside their corner.
Reads art/sources/<id>.webp and the entry of art/set.json and writes the same files as art/building.py. All places are read
off the picture, cut to its outline, in hundredths of its width (x) and of its height (y):

    "stage": {"foot": [x0, x1, y],      the lower edge of the front wall
              "wall": [x0, x1, y],      its upper edge
              "back": [x0, x1, y]}      the upper edge of the back wall
    "deck": [w, d]                      the roof lies d (shares of the width) below the top of the walls, which are w thick
    "forms": [{"id": "a", "top": [x0, y0, x1, y1], "foot": y2}     a block: back and front edge of its top, foot of its front
              ... "ridge": [x, y]                                  the front end of a ridge that runs from back to front
              ... "narrow": .8                                     its top is that much smaller than its foot
              {"id": "a", "hip": [x0, x1, y], "top": [x0, y0, x1, y1]}     a steep roof: the lower edge of its front, and its flat top
              {"round": [x, y, rx], "foot": y2}                    a round one: middle and half width of its top
              ... "dome": y  or  "cone": y                         where its peak is seen
              {"card": [x0, y0, x1, y1], "foot": y}                an upright cut-out with the picture's own outline: a flag, a dish
              {"mast": [x, y], "foot": w, "tall": h, "metal": [x, y], "lamp": [x, y]}     a lattice mast, w and h in shares of the width
              "on": "a"                                            it stands on that form, or on a height; else on the roof
              "in": d]                                             its foot is hidden: its front is d behind the front wall
    "smoke": [[x, y]...]                mouths of chimneys          "guns": [[x, y, "a"]...]   where turrets may stand
"""
import argparse
import json
import os
import sys

import cv2
import numpy as np
from PIL import Image
from scipy.optimize import least_squares

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import building as B  # noqa: E402
import model as M  # noqa: E402

WIDE = 1024


def make(item, check):
    id, st = item["id"], item["stage"]
    rgb, a = M.picture(os.path.join(M.ROOT, "art", "sources", id + ".webp"))
    ys, xs = np.nonzero(a > .5)
    rgb, a = rgb[ys.min():ys.max() + 1, xs.min():xs.max() + 1], a[ys.min():ys.max() + 1, xs.min():xs.max() + 1]
    tall = (int(round(WIDE * rgb.shape[0] / rgb.shape[1])) + 3) // 4 * 4
    rgb = np.clip(cv2.resize(M.spread(rgb, a > .95, 24), (WIDE, tall), interpolation=cv2.INTER_AREA), 0, 1)
    px = lambda x, y: np.array([x / 100 * WIDE, y / 100 * tall])

    # where the picture was seen from: the building is 1 wide, its front wall stands at z = deep / 2
    seen = np.array([px(st[k][i], st[k][2]) for k in ("foot", "wall", "back") for i in (0, 1)])

    def corners(q):
        H, D, k = q[5], q[6], q[7]
        x, z = .5 * k, D / 2 - .5 * (1 - k)        # walls that lean inward
        return np.array([[-.5, 0, D / 2], [.5, 0, D / 2], [-x, H, z], [x, H, z], [-x, H, -z], [x, H, -z]])
    cam = lambda q: M.Camera([q[0], 0, q[1], q[2], q[3], q[4]])
    r = least_squares(lambda q: np.r_[(cam(q).project(corners(q)) - seen).ravel(), .4 * (q[0] - 60), 4 * (q[1] - 4), 500 * (q[6] - item.get("deep", 1.0)), 300 * (q[7] - item.get("lean", 1.0))],
                      [60, 4, WIDE * .9, WIDE / 2, tall / 2, .3, 1.0, .97], bounds=([40, 1.3, 100, 0, 0, .05, .4, .7], [80, 12, 3000, WIDE, tall, 1.2, 1.6, 1.0001]))
    C, H, D, lean = cam(r.x), r.x[5], r.x[6], r.x[7]
    off = np.abs(C.project(corners(r.x)) - seen).max()
    ray = lambda p: (-C.back * C.d + C.right * (p[0] - C.cx) / C.s + C.up * (C.cy - p[1]) / C.s)

    def at_height(p, h):
        d = ray(p)
        return C.eye + d * (h - C.eye[1]) / d[1]

    def at_depth(p, z):
        d = ray(p)
        return C.eye + d * (z - C.eye[2]) / d[2]
    b = B.Build()
    uv = lambda P: [tuple(q / [WIDE, tall]) for q in C.project(np.asarray(P, float))]

    clean = item.get("clean", [30, 60, 40, 66])
    later = []                                  # faces whose place in the picture may be hidden by something else

    def unsure(P, other, ao):
        later.append((np.asarray(P, float), other, ao))

    def bare(i, j):
        """A cell of the clean patch, mirrored so that it can be laid out endlessly."""
        k = lambda q: abs((q / 4 + 1) % 2 - 1)
        a_, z_ = px(clean[0], clean[1]) / [WIDE, tall], px(clean[2], clean[3]) / [WIDE, tall]
        return tuple(a_ + (z_ - a_) * [k(i), k(j)])

    def quad(P, tex=None, ao=1.0):
        """A flat piece of four corners (counterclockwise from outside), cut small so that the picture lies on it without a bend."""
        P = np.asarray(P, float)
        T = np.asarray(tex if tex is not None else P, float)
        n = int(np.clip(np.ceil(np.linalg.norm(P[1] - P[0]) / .12), 1, 8))
        m = int(np.clip(np.ceil(np.linalg.norm(P[3] - P[0]) / .12), 1, 8))
        mix = lambda Q, u, v: (Q[0] * (1 - u) + Q[1] * u) * (1 - v) + (Q[3] * (1 - u) + Q[2] * u) * v
        for i in range(n):
            for j in range(m):
                c = [(i / n, j / m), ((i + 1) / n, j / m), ((i + 1) / n, (j + 1) / m), (i / n, (j + 1) / m)]
                b.face([mix(P, *k) for k in c], uv([mix(T, *k) for k in c]), [ao] * 4)

    def block(x0, x1, z0, z1, lo, hi, narrow=1.0, ridge=None, back=True):
        """x0..x1, z0 (back) .. z1 (front), lo..hi."""
        cx, cz = (x0 + x1) / 2, (z0 + z1) / 2
        f = lambda x, z: (cx + (x - cx) * narrow, cz + (z - cz) * narrow)
        (X0, Z0), (X1, Z1) = f(x0, z0), f(x1, z1)
        if narrow != 1.0:       # the measured edge is the upper one
            k = 1 / narrow
            X0, X1, Z0, Z1 = x0, x1, z0, z1
            x0, x1, z0, z1 = cx + (x0 - cx) * k, cx + (x1 - cx) * k, cz + (z0 - cz) * k, cz + (z1 - cz) * k
        front = [[X0, hi, Z1], [x0, lo, z1], [x1, lo, z1], [X1, hi, Z1]]
        quad(front)
        # the side walls: the front wall beside the corner, folded back
        dz = z1 - z0
        s = min(1.0, .9 * (x1 - x0) / max(dz, 1e-6))
        quad([[X1, hi, Z1], [x1, lo, z1], [x1, lo, z0], [X1, hi, Z0]], [[X1, hi, Z1], [x1, lo, z1], [x1 - dz * s, lo, z1], [X1 - dz * s, hi, Z1]], .82)
        quad([[X0, hi, Z0], [x0, lo, z0], [x0, lo, z1], [X0, hi, Z1]], [[X0 + dz * s, hi, Z1], [x0 + dz * s, lo, z1], [x0, lo, z1], [X0, hi, Z1]], .82)
        if back:
            quad([[X1, hi, Z0], [x1, lo, z0], [x0, lo, z0], [X0, hi, Z0]], [[X0, hi, Z1], [x0, lo, z1], [x1, lo, z1], [X1, hi, Z1]], .6)
        if ridge is None:
            return X0, X1, Z0, Z1
        rx, rh = ridge
        quad([[X0, hi, Z0], [X0, hi, Z1], [rx, rh, Z1], [rx, rh, Z0]])
        quad([[rx, rh, Z0], [rx, rh, Z1], [X1, hi, Z1], [X1, hi, Z0]])
        for z, o in ((Z1, 1), (Z0, -1)):
            P = [[X0, hi, z], [X1, hi, z], [rx, rh, z]][::o]
            b.face(P, uv([[p[0], p[1], Z1] for p in P]))
    # the walls, their rim and the roof between them
    w, sink = item.get("deck", [.03, .0])

    def floor(x0, x1, z0, z1, n=26):
        X, Z = np.linspace(x0, x1, n + 1), np.linspace(z0, z1, n + 1)
        for i in range(n):
            for j in range(n):
                unsure([[X[i], H - sink, Z[j]], [X[i], H - sink, Z[j + 1]], [X[i + 1], H - sink, Z[j + 1]], [X[i + 1], H - sink, Z[j]]],
                       [bare(i, j), bare(i, j + 1), bare(i + 1, j + 1), bare(i + 1, j)], 1.0)
    x, z = .5 * lean, D / 2 - .5 * (1 - lean)
    quad([[-x, H, z], [-.5, 0, D / 2], [.5, 0, D / 2], [x, H, z]])
    for s_ in (1, -1):
        P = [[s_ * x, H, z], [s_ * .5, 0, D / 2], [s_ * .5, 0, -D / 2], [s_ * x, H, -z]]
        T = [[s_ * x, H, z], [s_ * .5, 0, D / 2], [-s_ * .4, 0, D / 2], [-s_ * .4 * lean, H, z]]
        quad(P if s_ > 0 else P[::-1], T if s_ > 0 else T[::-1], .82)
    quad([[x, H, -z], [.5, 0, -D / 2], [-.5, 0, -D / 2], [-x, H, -z]], [[-x, H, z], [-.5, 0, D / 2], [.5, 0, D / 2], [x, H, z]], .6)
    top = H - sink
    if sink > 0:
        i, j = x - w, z - w
        for P in ([[-x, H, -z], [-i, H, -j], [i, H, -j], [x, H, -z]], [[x, H, -z], [i, H, -j], [i, H, j], [x, H, z]],
                  [[x, H, z], [i, H, j], [-i, H, j], [-x, H, z]], [[-x, H, z], [-i, H, j], [-i, H, -j], [-x, H, -z]]):
            quad(P)
        floor(-i, i, -j, j)
        quad([[-i, H, -j], [-i, top, -j], [i, top, -j], [i, H, -j]])
        quad([[-i, H, j], [-i, top, j], [-i, top, -j], [-i, H, -j]], ao=.7)
        quad([[i, H, -j], [i, top, -j], [i, top, j], [i, H, j]], ao=.7)
    else:
        floor(-x, x, -z, z)
    level = {}
    slope = {}                                  # steep roofs: how high the seen slope is under a point of the picture

    def ground(g):
        on = g.get("on", "")
        if on in slope:
            x_ = g["round"][0] if "round" in g else (g.get("card", g.get("top"))[0] + g.get("card", g.get("top"))[2]) / 2
            return slope[on](px(x_, g["foot"]))
        return level.get(on, top) if isinstance(on, str) else float(on)

    def rise(p_top, foot):
        """How high a point above a foot is, both on one upright line."""
        d = ray(p_top)
        k = (foot[2] - C.eye[2]) / d[2]
        return (C.eye + d * k)[1]
    def stands(g, x_, lo):
        return np.array([0, lo, z - g["in"]]) if "in" in g else at_height(px(x_, g["foot"]), lo)

    def beam(a_, z_, wd, tex, ao=1.0):
        d = (z_ - a_) / np.linalg.norm(z_ - a_)
        u = np.cross(d, [0, 1, 0] if abs(d[1]) < .9 else [1, 0, 0])
        u /= np.linalg.norm(u)
        q = np.cross(d, u)
        k = [(u + q) * wd, (u - q) * wd, (-u - q) * wd, (-u + q) * wd]
        c = px(*tex) / [WIDE, tall]
        for i in range(4):
            j = (i + 1) % 4
            Q = [a_ + k[i], a_ + k[j], z_ + k[j], z_ + k[i]]
            if np.cross(Q[1] - Q[0], Q[2] - Q[0]) @ (k[i] + k[j]) < 0:
                Q = Q[::-1]
            b.face(Q, [c + [-.004, -.004], c + [.004, -.004], c + [.004, .004], c + [-.004, .004]], [ao] * 4)
    cards = False
    for g in item.get("forms", []):
        lo = ground(g)
        if "card" in g:
            x0, y0, x1, y1 = g["card"]
            foot = stands(g, (x0 + x1) / 2, lo)
            P = [at_depth(px(*q), foot[2]) for q in ((x0, y0), (x0, y1), (x1, y1), (x1, y0))]
            b.face(P, uv(P))
            cards = True
            continue
        if "mast" in g:
            O, w_, up_ = at_height(px(*g["mast"]), lo), g["foot"] / 2, g["tall"]
            half = lambda q: w_ * (1 - .80 * q)
            post = lambda i, q: O + [(1, 1, -1, -1)[i % 4] * half(q), q * up_, (1, -1, -1, 1)[i % 4] * half(q)]
            floors = [0, .27, .50, .70, .87, 1]
            for i in range(4):
                beam(post(i, 0), post(i, 1), .0095, g["metal"])
                for q0, q1 in zip(floors[:-1], floors[1:]):
                    beam(post(i, q1), post(i + 1, q1), .0065, g["metal"])
                    beam(post(i, q0), post(i + 1, q1), .005, g["metal"], .8)
                    beam(post(i + 1, q0), post(i, q1), .005, g["metal"], .8)
            Y = lambda q: O + [0, up_ * q, 0]
            beam(Y(1), Y(1.13), .022, g["lamp"])
            beam(Y(1.13), Y(1.16), .028, g["metal"])
            beam(Y(1.16), Y(1.38), .0045, g["metal"])
            for q, w2 in ((1.22, .055), (1.29, .035)):
                beam(Y(q) - [w2, 0, 0], Y(q) + [w2, 0, 0], .004, g["metal"])
            continue
        if "hip" in g:
            x0, y0, x1, y1 = g["top"]
            F0, F1 = at_height(px(g["hip"][0], g["hip"][2]), lo), at_height(px(g["hip"][1], g["hip"][2]), lo)
            under, over = lo + .001, lo + 2.0
            for _ in range(40):                               # as high as puts the flat top over the middle of its foot
                hi = (under + over) / 2
                under, over = (hi, over) if at_height(px(x0, y0), hi)[2] + at_height(px(x0, y1), hi)[2] < 0 else (under, hi)
            L_, R_ = at_height(px(x0, y1), hi), at_height(px(x1, y1), hi)
            zf, zt = F0[2], L_[2]
            up = [[L_[0], hi, zt], [R_[0], hi, zt], [R_[0], hi, -zt], [L_[0], hi, -zt]]
            low = [[F0[0], lo, zf], [F1[0], lo, zf], [F1[0], lo, -zf], [F0[0], lo, -zf]]
            quad([up[0], low[0], low[1], up[1]])
            quad([up[1], low[1], low[2], up[2]])
            quad([up[3], low[3], low[0], up[0]])
            quad([up[2], low[2], low[3], up[3]], [up[0], low[0], low[1], up[1]], .8)
            quad([up[3], up[0], up[1], up[2]])
            level[g["id"]] = hi

            def under_it(p, sides=((up[0], low[0], low[1]), (up[1], low[1], low[2]), (up[3], low[3], low[0]))):
                best, d = None, ray(p)
                for A_, B_, C_ in np.asarray(sides, float):
                    m_ = np.cross(B_ - A_, C_ - A_)
                    if m_ @ d < 0:                            # of the slopes that are seen, the farthest crossing is the roof
                        k_ = m_ @ (A_ - C.eye) / (m_ @ d)
                        best = k_ if best is None else max(best, k_)
                return (C.eye + d * best)[1]
            slope[g["id"]] = under_it
            continue
        if "top" in g:
            x0, y0, x1, y1 = g["top"]
            foot = stands(g, (x0 + x1) / 2, lo)
            hi = rise(px((x0 + x1) / 2, y1), foot)
            a_, z_ = at_depth(px(x0, y1), foot[2]), at_depth(px(x1, y1), foot[2])
            back_ = at_height(px((x0 + x1) / 2, y0), hi)
            rg = None
            if "ridge" in g:
                q = at_depth(px(*g["ridge"]), foot[2])
                rg = (q[0], q[1])
                back_ = at_height(px(g["ridge"][0], y0), q[1])
            block(a_[0], z_[0], back_[2], foot[2], lo, hi, g.get("narrow", 1.0), rg)
            if rg is None:
                P = [[a_[0], hi, back_[2]], [a_[0], hi, foot[2]], [z_[0], hi, foot[2]], [z_[0], hi, back_[2]]]
                quad(P)
        else:
            cx, cy, rx = g["round"]
            foot = stands(g, cx, lo)                          # the nearest point of its foot
            k = 1 / g.get("narrow", 1.0)
            under, over = lo + .001, lo + 2.0
            for _ in range(40):                               # the height at which its nearest point stands above that foot
                hi = (under + over) / 2
                mid = at_height(px(cx, cy), hi)
                R = abs(at_depth(px(cx + rx, cy), mid[2])[0] - mid[0])
                under, over = (under, hi) if mid[2] + R * k > foot[2] else (hi, over)
            n = 24
            ang = np.linspace(0, 2 * np.pi, n + 1)
            ringp = lambda h, rr: [np.array([mid[0] + np.sin(t) * rr, h, mid[2] + np.cos(t) * rr]) for t in ang]
            low, up = ringp(lo, R * k), ringp(hi, R)
            half = ringp(hi, R)
            for i in range(n):
                f = lambda P: P * [1, 1, 1] if P[2] >= mid[2] else np.array([P[0], P[1], 2 * mid[2] - P[2]])     # its far side shows the near one
                P = [up[i], low[i], low[i + 1], up[i + 1]]
                unsure(P, uv([f(p) for p in P]), .9)
            peak = None
            if "dome" in g or "cone" in g:
                y_ = g.get("dome", g.get("cone"))
                peak = at_depth(px(cx, y_), mid[2])[1]
            if "dome" in g:
                rings = [half] + [ringp(hi + (peak - hi) * np.sin(e), R * np.cos(e)) for e in np.linspace(0, np.pi / 2, 7)[1:-1]]
                for A, Z in zip(rings[:-1], rings[1:]):
                    for i in range(n):
                        P = [A[i], A[i + 1], Z[i + 1], Z[i]]
                        unsure(P, uv([[p[0], p[1], 2 * mid[2] - p[2]] for p in P]), 1.0)
                last = rings[-1]
            else:
                last = half
            tip = np.array([mid[0], peak if peak is not None else hi, mid[2]])
            for i in range(n):
                P = [last[i], last[i + 1], tip]
                unsure(P, uv([[p[0], p[1], 2 * mid[2] - p[2]] for p in P]), 1.0)
        if "id" in g:
            level[g["id"]] = hi if "top" in g or peak is None else peak
    body = [np.concatenate(q) for q in b.parts["Body"]]
    n0, V0, T0 = len(body[0]), [body[0]], [body[4]]
    for P, _, _ in later:
        V0.append(P)
        T0.append(np.array([[n0, n0 + i, n0 + i + 1] for i in range(1, len(P) - 1)]))
        n0 += len(P)
    solid = M.RayMeshIntersector(M.trimesh.Trimesh(np.vstack(V0), np.vstack(T0), process=False))
    mids = np.array([P.mean(0) for P, _, _ in later])
    nn_ = np.array([np.cross(P[1] - P[0], P[2] - P[0]) for P, _, _ in later])
    nn_ /= np.maximum(np.linalg.norm(nn_, axis=1, keepdims=True), 1e-9)
    see = C.eye - mids
    see /= np.linalg.norm(see, axis=1, keepdims=True)
    A1 = cv2.resize(a, (WIDE, tall), interpolation=cv2.INTER_AREA)
    blocked = np.zeros(len(mids), bool)
    for s_ in (0, .02, -.02):                       # beside its middle too: an edge of the picture is soft
        blocked |= solid.intersects_any(mids + nn_ * .008 + np.array([s_, 0, 0]), see) & ((nn_[:, 1] > .98) | (s_ == 0))
    blocked |= (nn_ * see).sum(1) < .10
    for (P, other, ao), no in zip(later, blocked):
        q = C.project(P)
        ix = np.clip((q.mean(0) * .3 + q * .7).astype(int), 0, [WIDE - 1, tall - 1])
        gone = no or (A1[ix[:, 1], ix[:, 0]] < .5).any()
        b.face(P, other if gone else uv(P), [ao] * len(P))
    Mk = M.marks(rgb, least=7, paint=True)
    if item.get("team") is False:
        k = Mk[..., :1].copy()
        Mk[..., 1:2] = np.maximum(Mk[..., 1:2], k)
        rgb = rgb * (1 - k) + rgb.max(2, keepdims=True) * np.float32([1, .68, .30]) * k
        Mk[..., 0] = 0
    if "warm" in item:
        Mk[..., 1] *= item["warm"]
    lum = rgb.mean(2)
    g_ = lambda s: cv2.GaussianBlur(lum, (0, 0), s)
    hgt = .6 * (g_(1.6) - g_(18)) + .4 * (g_(.8) - g_(5))
    hgt = np.clip(hgt / (5 * hgt.std()), -.5, .5) * (1 - Mk[..., :2].max(2))
    dx, dy = np.roll(hgt, -1, 1) - np.roll(hgt, 1, 1), np.roll(hgt, -1, 0) - np.roll(hgt, 1, 0)
    Rl = np.stack([.5 - dx * 1.6, .5 + dy * 1.6, .5 + hgt], 2)
    save = lambda im, end, q: Image.fromarray((np.clip(im, 0, 1) * 255 + .5).astype(np.uint8)).save(os.path.join(M.OUT, id + end), quality=q, method=6)
    os.makedirs(M.OUT, exist_ok=True)
    if cards:
        A = cv2.resize(a, (WIDE, tall), interpolation=cv2.INTER_AREA)
        Image.fromarray((np.clip(M.fitted(np.dstack([rgb, A]), item), 0, 1) * 255 + .5).astype(np.uint8)).save(os.path.join(M.OUT, id + "_color.webp"), quality=92, method=6)
    else:
        save(M.fitted(rgb, item), "_color.webp", 92)
    save(M.half(Mk), "_mask.webp", 90); save(M.half(Rl), "_relief.webp", 88)
    V = {k: [np.concatenate(q) for q in p] for k, p in b.parts.items()}
    v, nn, u, c, t = V["Body"]
    sunk = min(0.0, float(v[:, 1].min()))            # what stands on legs is lifted until its feet touch the ground
    v[:, 1] -= sunk
    B.write(os.path.join(M.OUT, id + ".glb"), V, b.pivot)
    facts = dict(size=np.round([1.0, float(v[:, 1].max()), float(D)], 4).tolist(), triangles=int(len(t)), relief=True, cut=cards, parts={})
    where = lambda q: np.round(at_height(px(q[0], q[1]), level.get(q[2], top) if len(q) > 2 else top) - [0, sunk, 0], 4).tolist()
    for k in ("smoke", "guns"):
        if item.get(k):
            facts[k] = [where(q) for q in item[k]]
    M.note(id, facts)
    print(f"{id}: {len(t)} triangles, seen from {C.v[0]:.0f} degrees at {C.d:.1f}, {H:.2f} high, {D:.2f} deep, leaning {lean:.2f}, {off:.0f} pixels off; " + " ".join(f"{k} {h:.2f}" for k, h in level.items()))
    if check:
        side = max(tall, WIDE)
        Cq, Mq = np.zeros((side, side, 3), np.float32), np.zeros((side, side, 3), np.float32)
        Cq[:tall, :WIDE], Mq[:tall, :WIDE] = rgb, Mk
        Aq = None
        if cards:
            Aq = np.zeros((side, side), np.float32)
            Aq[:tall, :WIDE] = A
        m = (v.min(0) + v.max(0)) / 2
        row = [M.draw(v - m, t, u * [WIDE / side, tall / side], nn, Cq, Mq, M.Camera([e, turn, 6, 600 * .62, 300, 300]), 600, A=Aq) for e, turn in ((60, 0), (57, 18), (40, -30))]
        os.makedirs(check, exist_ok=True)
        Image.fromarray((np.clip(np.hstack(row), 0, 1) * 255).astype(np.uint8)).save(os.path.join(check, id + ".jpg"), quality=90)


if __name__ == "__main__":
    a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    a.add_argument("ids", nargs="+")
    a.add_argument("--check")
    a = a.parse_args()
    items = {i["id"]: i for i in json.load(open(os.path.join(M.ROOT, "art", "set.json")))["items"]}
    for id in a.ids:
        make(items[id], a.check)
