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
    Mk[:th], Mk[th + 8:th + 8 + sh] = M.marks(top, least=7), M.marks(side, least=5)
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
    ribs = np.r_[np.linspace(prof[0, 0] + .045, .5, 7), np.linspace(.5, .955, 7)[1:]]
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
    t0, t1 = f["level"]
    h = th / WIDE
    out.quad("SkinAft", [[axis, 0, t0 - .5], [axis, 0, t1 - .5], [axis - h, 0, t1 - .5], [axis - h, 0, t0 - .5]], [T(t0, 0), T(t1, 0), T(t1, h), T(t0, h)], white(1, 1))
    t0, t1 = f["upright"]
    mid = np.interp(t1, flank[:, 0], (flank[:, 1] + flank[:, 2]) / 2)
    grow = item.get("fin_scale", rad(.5) * 2 / (low(.5) - up(.5)))
    v1 = f.get("until", .232)
    for x in f["at"]:
        lean = x * 1.6
        Y = lambda v: (mid - v) * grow
        out.quad("SkinAft", [[x + lean * Y(0), Y(0), t0 - .5], [x + lean * Y(v1), Y(v1), t0 - .5], [x + lean * Y(v1), Y(v1), t1 - .5], [x + lean * Y(0), Y(0), t1 - .5]], [S(t0, 0), S(t0, v1), S(t1, v1), S(t1, 0)], white(1, 1))
    # the cabin hangs below: two cut-out sides with a dark body between them
    q = item["cabin"]
    (t0, t1), (v0, v1), w = q["t"], q["v"], q["wide"]
    hang = q.get("hang", low(.5))
    Y = lambda v: -rad(.5) + (hang - v) * q.get("scale", 1.0)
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
    B.write(os.path.join(M.OUT, id + ".glb"), V, {k: np.zeros(3) for k in V})
    rng = np.random.default_rng(3)
    t, a = rng.uniform(.06, .95, 260), rng.uniform(-2.2, 2.2, 260)
    pts = np.stack([np.sin(a) * rad(t), np.cos(a) * rad(t), t - .5], 1)
    screws = [[sx * x, float(Y(v)), t - .5, r] for t, v, x, r in item.get("screws", []) for sx in ((1, -1) if x else (1,))]
    n = sum(len(v[4]) for v in V.values())
    M.note(id, dict(size=[round(float(rad(.5) * 2), 4), round(float(np.ptp(V["SkinAft"][0][:, 1])), 4), 1.0], triangles=int(n), points=np.round(pts, 3).tolist(), screws=np.round(screws, 4).tolist()))
    print(f"{id}: {n} triangles; " + ", ".join(f"{k} {len(v[4])}" for k, v in V.items()))
    if check:
        side_px = max(tall, WIDE)
        Cq, Mq = np.zeros((side_px, side_px, 3), np.float32), np.zeros((side_px, side_px, 3), np.float32)
        Cq[:tall, :WIDE], Mq[:tall, :WIDE] = C * (A[..., None] > .5) + .16 * (A[..., None] <= .5), Mk
        row = []
        for names, views in ((("SkinFore", "SkinAft"), ((62, 90), (62, 35), (30, 120))), (("FrameFore", "FrameAft"), ((50, 60),))):
            v, nn, u = (np.vstack([V[k][i] for k in names]) for i in (0, 1, 2))
            t = np.vstack([V[names[0]][4], V[names[1]][4] + len(V[names[0]][0])])
            for e, turn in views:
                row.append(M.draw(v, np.vstack([t, t[:, ::-1]]), u * [WIDE / side_px, tall / side_px], nn, Cq + (.4 if names[0][0] == "F" else 0), Mq, M.Camera([e, turn, 5, 470, 240, 240]), 480))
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
