"""Builds an airship from its plan and its flank: hull, fins, cabin, and inside it the ribs and the gas that a fire lays bare.

    python art/airship.py <id>... [--check=<folder>]

Reads art/sources/<id>_top.webp and <id>_flank.webp (nose to the right) and the entry of art/set.json. All places are
shares of the ship's length; t runs from the tail (0) to the nose (1), v from the upper edge of a picture downward.

    "profile": [[t, radius]...]   the hull, a body of revolution      "axis": v of its axis in the plan
    "hoops": [[t0, t1, f0, f1]...]  a stretch of the plan and the stretch of the flank picture that belongs there
    "flank": [[t, v of its upper edge, v of its lower edge]...]       the hull in the flank picture
    "fins": {"level": [t0, t1], "upright": [t0, t1], "at": [x...]}    where the plan and the flank show fins, and where the upright ones stand
    "cabin": {"t": [t0, t1], "v": [v0, v1], "wide": half its width, "deck": v}
    "screws": [[t, v, x, radius]...]                                  on both sides, unless x is 0
    "lamps": [[t, p, v, radius, "warm" | "fire"]...]                  places that glow by themselves: eyes, a mouth; both sides unless on the axis
    "solids": [...]                   iron that stands out from the hull; it blackens in a fire and does not burn away. Places are read
                                      off the two pictures: p = across the plan, v = down the flank, each a share of the length
        {"loft": [[t, p0, p1, v0, v1]...], "cut": .3}         a body through these cross-sections, its corners cut by that share
        {"turret": [t, p, r], "v": [v0, v1], "top": .72, "barrels": [[p, t0, t1, v, radius]...]}    turns by itself
        {"pipe": [[t, p, v], [t, p, v]], "r": radius}         a barrel or a strut
        {"sheet": "plan" | "flank", "t": [t0, t1], "p": [p0, p1], "v": [v0, v1]}    a flat piece cut out of that picture: a fin, teeth;
                                      from the plan it runs from (p0, v0) to (p1, v1), from the flank from p0 at t0 to p1 at t1
        {"teeth": [[t, p, v], [t, p, v]], "n": 7, "long": .03, "way": [t, p, v], "from": [t, p]}    spikes in a row, all pointing the
                                      same way; their iron is taken from that place of the plan
        "grow": g                     a turret or a pipe that is drawn too slender is made that much larger about its foot
        "both": true                  the same on the other side     "shift": s    the flank shows it that much further to the bow
        "drop": d    and that much lower     "slide": d    its upper side borrows the plan's pixels from that much further in
        "lid": [t0, t1, p0, p1]     the plan does not show its upper side, which takes this patch      "open": true    a cage without ends

The model is 1 long, its nose looks toward +Z. Each piece comes twice, Fore and Aft, because a burning ship breaks in two.
"""
import argparse
import json
import os
import sys

import cv2
import numpy as np
from PIL import Image

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import building as B  # noqa: E402
import model as M  # noqa: E402

WIDE, ROUND = 1024, 28


def cropped(path):
    rgb, a = M.picture(path)
    ys, xs = np.nonzero(a > .5)
    rgb, a = rgb[ys.min():ys.max() + 1, xs.min():xs.max() + 1], a[ys.min():ys.max() + 1, xs.min():xs.max() + 1]
    h = int(round(WIDE * rgb.shape[0] / rgb.shape[1]))
    solid = M.spread(rgb, a > .95, 10)
    return cv2.resize(solid, (WIDE, h), interpolation=cv2.INTER_AREA), cv2.resize(a, (WIDE, h), interpolation=cv2.INTER_AREA)


class Pieces:
    def __init__(self):
        self.p = {}

    def add(self, name, v, n, uv, col, t):
        q = self.p.setdefault(name, [[], [], [], [], []])
        k = sum(map(len, q[0]))
        for i, x in enumerate((v, n, uv, col)):
            q[i].append(np.asarray(x, float))
        q[4].append(np.asarray(t, int) + k)

    def quad(self, name, P, uv, col, both=False):
        P = np.asarray(P, float)
        n = np.cross(P[1] - P[0], P[2] - P[0])
        n = n / np.linalg.norm(n)
        self.add(name, P, np.tile(n, (4, 1)), uv, np.tile(col, (4, 1)), [[0, 1, 2], [0, 2, 3]])


def make(item, check):
    id = item["id"]
    src = os.path.join(M.ROOT, "art", "sources", id)
    (top, ta), (side, sa) = cropped(src + "_top.webp"), cropped(src + "_flank.webp")
    th, sh = len(top), len(side)
    tall = (th + sh + 8 + 3) // 4 * 4
    C, A = np.zeros((tall, WIDE, 3), np.float32), np.zeros((tall, WIDE), np.float32)
    C[:th], C[th + 8:th + 8 + sh], A[:th], A[th + 8:th + 8 + sh] = top, side, ta, sa
    Mk = np.zeros_like(C)
    Mk[:th], Mk[th + 8:th + 8 + sh] = M.marks(top, least=7, paint=True), M.marks(side, least=5, paint=True)
    T = lambda t, v: (t, v * WIDE / tall)                    # place in the plan
    S = lambda t, v: (t, (v * WIDE + th + 8) / tall)         # place in the flank
    prof, flank = np.array(item["profile"]), np.array(item["flank"])
    rad = lambda t: np.interp(t, prof[:, 0], prof[:, 1])
    up, low = (lambda t: np.interp(t, flank[:, 0], flank[:, 1])), (lambda t: np.interp(t, flank[:, 0], flank[:, 2]))
    axis, out = item["axis"], Pieces()
    white = lambda ao, cloth: [ao, cloth, 1, 1]

    def lathe(name, scale, stations, skin):
        """A closed body of revolution between stations of t; the skin takes its upper third from the plan and its sides from the flank."""
        ang = np.linspace(0, 2 * np.pi, ROUND + 1)           # 0 = up, then toward +X (the left side)
        for i in range(ROUND):
            mid = (ang[i] + ang[i + 1]) / 2
            from_top = np.cos(mid) > .60
            v, n, uv, col, tri = [], [], [], [], []
            for t0, t1 in zip(stations[:-1], stations[1:]):
                g = next((g for g in item.get("hoops", []) if g[0] <= (t0 + t1) / 2 < g[1]), None)
                for t in (t0, t1):
                    # the hoops of the flank picture are moved to where the plan has them
                    f = t if g is None else g[2] + (t - g[0]) / (g[1] - g[0]) * (g[3] - g[2])
                    r, dr = rad(t) * scale, (rad(t + .01) - rad(t - .01)) / .02
                    for a in (ang[i], ang[i + 1]):
                        x, y = np.sin(a), np.cos(a)
                        v.append([x * r, y * r, t - .5])
                        m = np.array([x, y, -dr])
                        n.append(m / np.linalg.norm(m))
                        uv.append(T(t, axis - x * rad(t)) if from_top else S(f, up(f) + (low(f) - up(f)) * (1 - y) / 2))
                        col.append(white(1.0 if y > -.2 else .55, 0 if t >= item.get("metal_from", 2) else 1))
                k = len(v) - 4
                tri += [[k, k + 2, k + 1], [k + 1, k + 2, k + 3]]
            out.add(name, v, n, uv, col, tri)
    ts = np.unique(np.round(np.r_[prof[:, 0], np.linspace(prof[0, 0], prof[-1, 0], 22), [x for g in item.get("hoops", []) for x in g[:2]], .5], 4))
    fore, aft = ts[ts >= .5], ts[ts <= .5]
    for end, st in (("Fore", fore), ("Aft", aft)):
        lathe("Skin" + end, 1.0, st, True)
        lathe("Gas" + end, .86, st[::2] if (st[::2][-1] == st[-1]) else np.r_[st[::2], st[-1]], False)

    def beam(name, a, b, w):
        a, b = np.asarray(a, float), np.asarray(b, float)
        d = (b - a) / np.linalg.norm(b - a)
        x = np.cross(d, [0, 1, 0] if abs(d[1]) < .9 else [1, 0, 0])
        x /= np.linalg.norm(x)
        y = np.cross(d, x)
        c = [(x + y) * w, (x - y) * w, (-x - y) * w, (-x + y) * w]
        for i in range(4):
            j = (i + 1) % 4
            out.quad(name, [a + c[i], a + c[j], b + c[j], b + c[i]], [(0, 0)] * 4, white(1, 0))
    ribs = np.r_[np.linspace(prof[0, 0] + .045, .5, 7), np.linspace(.5, min(.955, prof[-1, 0] - .03), 7)[1:]]
    spokes = [2 * np.pi * i / 10 for i in range(10)]
    at = lambda t, a: [np.sin(a) * rad(t) * .965, np.cos(a) * rad(t) * .965, t - .5]
    for t in ribs:
        for i in range(14):
            beam("Frame" + ("Fore" if t > .5 else "Aft"), at(t, 2 * np.pi * i / 14), at(t, 2 * np.pi * (i + 1) / 14), .0032)
    for t0, t1 in zip(ribs[:-1], ribs[1:]):
        for a in spokes:
            beam("Frame" + ("Fore" if t0 >= .5 else "Aft"), at(t0, a), at(t1, a), .0024)
    # fins are cut out of the pictures
    f = item["fins"]
    t0, t1 = f.get("level", [0, 0])
    h = th / WIDE
    if t1 > t0:
        out.quad("SkinAft", [[axis, 0, t0 - .5], [axis, 0, t1 - .5], [axis - h, 0, t1 - .5], [axis - h, 0, t0 - .5]], [T(t0, 0), T(t1, 0), T(t1, h), T(t0, h)], white(1, 1))
    t0, t1 = f["upright"]
    mid = np.interp(t1, flank[:, 0], (flank[:, 1] + flank[:, 2]) / 2)
    grow = item.get("fin_scale", rad(.5) * 2 / (low(.5) - up(.5)))
    v1 = f.get("until", .232)
    for x in f["at"]:
        lean = x * 1.6
        Y = lambda v: (mid - v) * grow
        out.quad("SkinAft", [[x + lean * Y(0), Y(0), t0 - .5], [x + lean * Y(v1), Y(v1), t0 - .5], [x + lean * Y(v1), Y(v1), t1 - .5], [x + lean * Y(0), Y(0), t1 - .5]], [S(t0, 0), S(t0, v1), S(t1, v1), S(t1, 0)], white(1, 1))
    vc = item.get("flank_axis", (up(.5) + low(.5)) / 2)
    pivots = {}

    def iron(name, P, shift=0.0, ao=1.0, pivot=np.zeros(3), drop=0.0, grow=1.0, fixed=None, slide=0.0):
        """One flat face that takes its pixels from the picture that sees it best."""
        P = np.asarray(P, float)
        nn = np.cross(P[1] - P[0], P[2] - P[0])
        if np.linalg.norm(nn) < 1e-12:
            nn = np.cross(P[2] - P[0], P[-1] - P[0])
        nn = nn / max(np.linalg.norm(nn), 1e-12)
        if nn[1] > .5:
            uv = [T(min(p[2] + .5 + (shift if slide else 0), .985), axis - p[0] + slide) for p in P]
        elif abs(nn[0]) > abs(nn[2]):
            uv = [S(p[2] + .5 + shift, vc - p[1] + drop) for p in P]
        else:                       # faces to the bow or stern: the pixels just behind the edge, seen from the side
            wide = max(np.ptp(P[:, 0]), 1e-6)
            uv = [S(p[2] + .5 + shift - np.sign(nn[2]) * (.004 + .5 * (p[0] - P[:, 0].min()) / wide * min(wide, .05)), vc - p[1] + drop) for p in P]
        if fixed is not None:
            uv = [T(fixed[0] + .004 * (i % 2), fixed[1] + .004 * (i // 2)) for i in range(len(P))]
        ao = ao * (.62 if nn[1] < -.5 else 1.0)
        out.add(name, (P - pivot) * grow, np.tile(nn, (len(P), 1)), uv, np.tile(white(ao, 0), (len(P), 1)), [[0, i, i + 1] for i in range(1, len(P) - 1)])

    def ring(p0, p1, v0, v1, cut):
        """The eight corners of a cross-section, counterclockwise as seen from the bow."""
        x0, x1, y0, y1 = sorted((axis - p0, axis - p1)) + sorted((vc - v0, vc - v1))
        cx, cy = (x1 - x0) * cut, (y1 - y0) * cut
        return [(x1, y0 + cy), (x1, y1 - cy), (x1 - cx, y1), (x0 + cx, y1), (x0, y1 - cy), (x0, y0 + cy), (x0 + cx, y0), (x1 - cx, y0)]

    def tube(name, a, b, r, shift=0.0, pivot=np.zeros(3), sides=6, grow=1.0, fixed=None, drop=0.0):
        a, b = np.asarray(a, float), np.asarray(b, float)
        d = (b - a) / np.linalg.norm(b - a)
        x = np.cross([0, 1, 0] if abs(d[1]) < .9 else [1, 0, 0], d)
        x /= np.linalg.norm(x)
        y = np.cross(d, x)
        c = [x * np.cos(k) * r + y * np.sin(k) * r for k in np.linspace(0, 2 * np.pi, sides + 1)[:-1] + np.pi / sides]
        for i in range(sides):
            j = (i + 1) % sides
            iron(name, [a + c[i], a + c[j], b + c[j], b + c[i]], shift, pivot=pivot, grow=grow, fixed=fixed, drop=drop)
        iron(name, [b + k for k in c], shift, .3 if fixed is None else 1.0, pivot, grow=grow, fixed=fixed, drop=drop)

    for g in item.get("solids", []):
        s = g.get("shift", 0.0)
        for side_ in ((1, -1) if g.get("both") else (1,)):
            flip = lambda p: p if side_ > 0 else 2 * axis - p
            if "loft" in g:
                L = [(q[0], ring(flip(q[1]), flip(q[2]), q[3], q[4], g.get("cut", .2))) for q in g["loft"]]
                for (ta_, A_), (tb_, B_) in zip(L[:-1], L[1:]):
                    n_ = g.get("part") or ("SkinFore" if (ta_ + tb_) / 2 >= .5 else "SkinAft")
                    for i in range(8):
                        j = (i + 1) % 8
                        F = [[*A_[i], ta_ - .5], [*A_[j], ta_ - .5], [*B_[j], tb_ - .5], [*B_[i], tb_ - .5]]
                        if "lid" in g and i in (1, 2, 3):
                            l_, n4 = g["lid"], int(np.ceil((tb_ - ta_) / (g["lid"][1] - g["lid"][0])))
                            for m_ in range(n4):                 # as often as it fits, every other one turned round, so that the seams meet
                                k0, k1 = m_ / n4, (m_ + 1) / n4
                                G = [np.add(F[0], np.subtract(F[3], F[0]) * k0), np.add(F[1], np.subtract(F[2], F[1]) * k0), np.add(F[1], np.subtract(F[2], F[1]) * k1), np.add(F[0], np.subtract(F[3], F[0]) * k1)]
                                q0, q1 = l_[:2] if m_ % 2 == 0 else l_[1::-1]
                                w_ = lambda x: l_[2] + (l_[3] - l_[2]) * min(max((axis - x - min(g["loft"][0][1], *[h[1] for h in g["loft"]])) / (max(h[2] for h in g["loft"]) - min(h[1] for h in g["loft"])), 0), 1)
                                out.add(n_, G, np.tile([0, 1, 0], (4, 1)), [T(q0, w_(G[0][0])), T(q0, w_(G[1][0])), T(q1, w_(G[2][0])), T(q1, w_(G[3][0]))], np.tile(white(.8, 0), (4, 1)), [[0, 1, 2], [0, 2, 3]])
                            continue
                        iron(n_, F, s, drop=g.get("drop", 0.0), slide=g.get("slide", 0.0) * side_)
                for (te, E), o_ in ((L[0], 1), (L[-1], -1)) if not g.get("open") else ():
                    iron("SkinFore" if te >= .5 else "SkinAft", [[*e, te - .5] for e in E][::-o_], s, drop=g.get("drop", 0.0))
            elif "pipe" in g:
                a_, b_ = [[axis - flip(q[1]), vc - q[2], q[0] - .5] for q in g["pipe"]]
                tube("SkinFore" if g["pipe"][0][0] >= .5 else "SkinAft", a_, b_, g["r"], s, sides=g.get("sides", 6), fixed=g.get("from"), drop=g.get("drop", 0.0))
            elif "teeth" in g:
                X_ = lambda q: np.array([axis - flip(q[1]), vc - q[2], q[0] - .5])
                a_, b_ = X_(g["teeth"][0]), X_(g["teeth"][1])
                w_ = np.array([-g["way"][1] * side_, -g["way"][2], g["way"][0]], float)
                w_ = w_ / np.linalg.norm(w_) * g["long"]
                e_ = (b_ - a_) / g["n"]
                f_ = np.cross(e_, w_)
                f_ = f_ / np.linalg.norm(f_) * np.linalg.norm(e_) * .30
                for i in range(g["n"]):
                    m_ = a_ + e_ * (i + .5)
                    c_ = [m_ - e_ * .48 - f_, m_ + e_ * .48 - f_, m_ + e_ * .48 + f_, m_ - e_ * .48 + f_]
                    for j in range(4):
                        F = [c_[j], c_[(j + 1) % 4], m_ + w_]
                        if np.cross(F[1] - F[0], F[2] - F[0]) @ (sum(F) / 3 - m_ - w_ * .3) < 0:
                            F = F[::-1]
                        iron("SkinFore" if g["teeth"][0][0] >= .5 else "SkinAft", F, s, fixed=g["from"])
            elif "sheet" in g:
                (a0, a1), (p0, p1), (v0_, v1_) = g["t"], g["p"], g["v"]
                X = lambda p: axis - flip(p)
                if g["sheet"] == "plan":
                    P_ = [[X(p0), vc - v0_, a0 - .5], [X(p0), vc - v0_, a1 - .5], [X(p1), vc - v1_, a1 - .5], [X(p1), vc - v1_, a0 - .5]]
                    u_ = [T(a0, flip(p0)), T(a1, flip(p0)), T(a1, flip(p1)), T(a0, flip(p1))]
                else:
                    P_ = [[X(p0), vc - v0_, a0 - .5], [X(p1), vc - v0_, a1 - .5], [X(p1), vc - v1_, a1 - .5], [X(p0), vc - v1_, a0 - .5]]
                    u_ = [S(a0 + s, v0_ + g.get("drop", 0.0)), S(a1 + s, v0_ + g.get("drop", 0.0)), S(a1 + s, v1_ + g.get("drop", 0.0)), S(a0 + s, v1_ + g.get("drop", 0.0))]
                out.quad("SkinFore" if a0 >= .5 else "SkinAft", P_, u_, white(1, 0))
            elif "turret" in g:
                (t_, p_, r_), (v0_, v1_) = g["turret"], g["v"]
                k_ = f"Turret{len(pivots) + 1}"
                o_ = np.array([axis - flip(p_), vc - v1_, t_ - .5])
                pivots[k_] = o_
                n8 = 8
                ang_ = np.linspace(0, 2 * np.pi, n8 + 1)[:-1] + np.pi / n8
                up_, w_, wt = v1_ - v0_, r_ / np.cos(np.pi / n8), g.get("top", .72)
                lo_ = [o_ + [np.sin(k) * w_, 0, np.cos(k) * w_] for k in ang_]
                hi_ = [o_ + [np.sin(k) * w_ * wt, up_, np.cos(k) * w_ * wt] for k in ang_]
                for i in range(n8):
                    j = (i + 1) % n8
                    iron(k_, [lo_[i], lo_[j], hi_[j], hi_[i]], s, pivot=o_, grow=g.get("grow", 1.0), drop=g.get("drop", 0.0))
                iron(k_, hi_, s, pivot=o_, grow=g.get("grow", 1.0), drop=g.get("drop", 0.0))
                for pb, t0_, t1_, vb, rb in g.get("barrels", []):
                    tube(k_, [axis - flip(pb), vc - vb, t0_ - .5], [axis - flip(pb), vc - vb, t1_ - .5], rb, s, o_, 6, g.get("grow", 1.0), drop=g.get("drop", 0.0))

    # the cabin hangs below: two cut-out sides with a dark body between them
    q = item.get("cabin")
    if q is None:
        q = dict(t=[.5, .5], v=[0, 0], wide=0, deck=0)
    (t0, t1), (v0, v1), w = q["t"], q["v"], q["wide"]
    hang = q.get("hang", low(.5))
    Y = (lambda v: -rad(.5) + (hang - v) * q.get("scale", 1.0)) if item.get("cabin") else (lambda v: vc - v)
    for lo, hi, end in ((t0, .5, "Aft"), (.5, t1, "Fore")):
        if lo >= hi:
            continue
        for x in (w, -w):
            P = [[x, Y(v0), lo - .5], [x, Y(v1), lo - .5], [x, Y(v1), hi - .5], [x, Y(v0), hi - .5]]
            uv = [S(lo, v0), S(lo, v1), S(hi, v1), S(hi, v0)]
            out.quad("Skin" + end, P if x > 0 else P[::-1], uv if x > 0 else uv[::-1], white(1, 0))
        d, e = q["deck"], v1 - .012
        body = q.get("body", [t0 + .02, t1 - .03])
        a, b = max(lo, body[0]) - .5, min(hi, body[1]) - .5
        dark = [S((t0 + t1) / 2, d + .004)] * 4
        out.quad("Skin" + end, [[-w, Y(d), a], [-w, Y(d), b], [w, Y(d), b], [w, Y(d), a]], dark, white(.8, 0))
        out.quad("Skin" + end, [[w, Y(e), a], [w, Y(e), b], [-w, Y(e), b], [-w, Y(e), a]], dark, white(.4, 0))
        for z, s in ((a, -1), (b, 1)):
            P = [[-w, Y(d), z], [w, Y(d), z], [w, Y(e), z], [-w, Y(e), z]]
            out.quad("Skin" + end, P if s > 0 else P[::-1], dark, white(.5, 0))
    save = lambda im, end, k: im.save(os.path.join(M.OUT, id + end), quality=k, method=6)
    b8 = lambda a: (np.clip(a, 0, 1) * 255 + .5).astype(np.uint8)
    os.makedirs(M.OUT, exist_ok=True)
    save(Image.fromarray(np.dstack([b8(C), b8(A)])), "_color.webp", 92)
    save(Image.fromarray(b8(Mk)), "_mask.webp", 90)
    V = {k: [np.concatenate(x) for x in p] for k, p in out.p.items()}
    B.write(os.path.join(M.OUT, id + ".glb"), V, {k: pivots.get(k, np.zeros(3)) for k in V})
    rng = np.random.default_rng(3)
    t, a = rng.uniform(.06, .95, 260), rng.uniform(-2.2, 2.2, 260)
    pts = np.stack([np.sin(a) * rad(t), np.cos(a) * rad(t), t - .5], 1)
    screws = [[sx * x, float(Y(v)), t - .5, r] for t, v, x, r in item.get("screws", []) for sx in ((1, -1) if x else (1,))]
    n = sum(len(v[4]) for v in V.values())
    M.note(id, dict(size=[round(float(rad(.5) * 2), 4), round(float(np.ptp(V["SkinAft"][0][:, 1])), 4), 1.0], triangles=int(n), turrets=len(pivots), lamps=[[round(float(s_ * (axis - q[1])), 4), round(float(vc - q[2]), 4), round(q[0] - .5, 4), q[3], q[4]] for q in item.get("lamps", []) for s_ in ((1, -1) if abs(q[1] - axis) > .004 else (1,))], points=np.round(pts, 3).tolist(), screws=np.round(screws, 4).tolist()))
    print(f"{id}: {n} triangles; " + ", ".join(f"{k} {len(v[4])}" for k, v in V.items()))
    if check:
        side_px = max(tall, WIDE)
        Cq, Mq = np.zeros((side_px, side_px, 3), np.float32), np.zeros((side_px, side_px, 3), np.float32)
        Aq = np.zeros((side_px, side_px), np.float32)
        Cq[:tall, :WIDE], Mq[:tall, :WIDE], Aq[:tall, :WIDE] = C, Mk, A
        row = []
        for names, views in ((("SkinFore", "SkinAft"), ((62, 90), (62, 35), (35, 60))), (("FrameFore", "FrameAft"), ((50, 60),))):
            names = names + tuple(pivots) if names[0] == "SkinFore" else names
            v, nn, u = (np.vstack([V[k][i] + (pivots.get(k, 0) if i == 0 else 0) for k in names]) for i in (0, 1, 2))
            t, z = [], 0
            for k in names:
                t.append(V[k][4] + z)
                z += len(V[k][0])
            t = np.vstack(t)
            for e, turn in views:
                row.append(M.draw(v, np.vstack([t, t[:, ::-1]]), u * [WIDE / side_px, tall / side_px], nn, Cq + (.4 if names[0][0] == "F" else 0), Mq, M.Camera([e, turn, 5, 700, 360, 360]), 720, A=Aq if names[0][0] != "F" else None))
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
