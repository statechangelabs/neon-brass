"""Gives a weapon drawn from its side a body: round where it is thin, flat where it is broad, the same drawing on both sides.

    python art/gun.py <id>... [--check=<folder>]

Reads art/sources/<id>.webp (muzzle to the left) and writes <id>.glb, <id>_color.webp and <id>_mask.webp like art/model.py.
An entry of art/set.json of kind "gun" may set "thick", its greatest width as a share of its length (0.10), and
"saw": [x, y, r], a round blade that turns by itself: its middle and radius in the drawing, shares of its length.
"""
import argparse
import json
import os
import sys

import cv2
import fast_simplification
import numpy as np
import trimesh
from PIL import Image
from scipy.spatial import Delaunay

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import building as B  # noqa: E402
import model as M  # noqa: E402

LONG, COUNT = 640, 1300      # pixels along the weapon, triangles


def make(item, check):
    id = item["id"]
    rgb, a = M.picture(os.path.join(M.ROOT, "art", "sources", id + ".webp"))
    solid = (a > .6).astype(np.uint8)
    n, lab, st, _ = cv2.connectedComponentsWithStats(solid)
    solid = (lab == 1 + np.argmax(st[1:, 4])).astype(np.uint8)
    ys, xs = np.nonzero(solid)
    y0, y1, x0, x1 = ys.min(), ys.max() + 1, xs.min(), xs.max() + 1
    rgb, solid = M.spread(rgb, a > .95, 12)[y0:y1, x0:x1], solid[y0:y1, x0:x1]
    h = (int(round(LONG * rgb.shape[0] / rgb.shape[1])) + 3) // 4 * 4
    rgb = np.clip(cv2.resize(rgb, (LONG, h), interpolation=cv2.INTER_AREA), 0, 1)
    solid = np.pad(cv2.resize(solid, (LONG, h), interpolation=cv2.INTER_NEAREST), 2)
    deep = cv2.distanceTransform(solid, cv2.DIST_L2, 5)
    # corners: along the outline, holes too, and a net inside it that is finer where the weapon is thin
    edge = np.vstack([c[:, 0] for c in cv2.findContours(solid, cv2.RETR_CCOMP, cv2.CHAIN_APPROX_NONE)[0] if len(c) > 24])[::4]
    y, x = np.mgrid[0:solid.shape[0]:5, 0:solid.shape[1]:5]
    inner = np.stack([x.ravel(), y.ravel()], 1)
    inner = inner[deep[inner[:, 1], inner[:, 0]] > 3]
    pts = np.vstack([edge, inner])
    tri = Delaunay(pts).simplices
    mid = pts[tri].mean(1).astype(int)
    tri = tri[solid[mid[:, 1], mid[:, 0]] > 0]
    cap = item.get("thick", .10) * LONG / 2
    d = np.r_[np.zeros(len(edge)), deep[inner[:, 1], inner[:, 0]]]
    z = np.where(d < cap, np.sqrt(np.maximum(0, d * (2 * cap - d))), cap)
    z = np.minimum(z, 1.35 * d)
    P = np.stack([(pts[:, 0] - 2) / LONG - .5, (h / 2 - pts[:, 1] + 2) / LONG, z / LONG], 1)
    c = np.cross(P[tri[:, 1]] - P[tri[:, 0]], P[tri[:, 2]] - P[tri[:, 0]])[:, 2]
    tri = np.where(c[:, None] < 0, tri[:, ::-1], tri)
    q, f = fast_simplification.simplify(P.astype(np.float32), tri.astype(np.int32), max(0., 1 - COUNT / 2 / len(tri)), agg=3)
    q = q.astype(float)
    v, t = np.vstack([q, q * [1, 1, -1]]), np.vstack([f, f[:, ::-1] + len(q)])
    m = trimesh.Trimesh(v, t, process=False)
    N = np.asarray(m.vertex_normals).copy()
    rim = v[:, 2].__abs__() < 1e-4
    N[rim, 2] = 0                      # the rim is seen from above: its light comes from there
    N[np.linalg.norm(N, axis=1) < 1e-4] = [0, 1, 0]
    N /= np.linalg.norm(N, axis=1, keepdims=True)
    uv = np.stack([v[:, 0] + .5, .5 - v[:, 1] * LONG / h], 1)
    lift = v[:, 1].min()
    v = v - [0, lift, 0]
    os.makedirs(M.OUT, exist_ok=True)
    V, pivot = {"Body": [v, N, uv, np.ones(len(v)), t]}, {"Body": np.zeros(3)}
    if "saw" in item:       # the whole blade, on both sides; its wedges show the part of the drawing that no guard covers
        x, y, r = item["saw"]
        teeth, z = 24, cap / LONG + .004
        bv, bn, bu, bt = [], [], [], []
        for s in (1, -1):
            for j in range(teeth):
                a0, a1 = 2 * np.pi * j / teeth, 2 * np.pi * (j + 1) / teeth
                w0 = np.radians(25 + (j % 9) * 15)                 # where this wedge lies in the drawing, below the axle
                k = len(bv)
                for ang, src, rr in ((0, w0, 0), (a0, w0, r * .90), (a1, w0 + np.radians(15), r)):
                    bv.append([np.cos(ang) * rr, -np.sin(ang) * rr, s * z])
                    bn.append([0, 0, s])
                    bu.append([x + np.cos(src) * rr, (y + np.sin(src) * rr) * LONG / h])
                bt.append([k, k + 2, k + 1] if s > 0 else [k, k + 1, k + 2])
        V["Blade"] = [np.array(bv), np.array(bn, float), np.array(bu), np.ones(len(bv)), np.array(bt)]
        pivot["Blade"] = np.array([x - .5, h / 2 / LONG - y - lift, 0])
    B.write(os.path.join(M.OUT, id + ".glb"), V, pivot)
    mk = M.marks(rgb, least=4)
    b8 = lambda a: Image.fromarray((np.clip(a, 0, 1) * 255 + .5).astype(np.uint8))
    b8(rgb).save(os.path.join(M.OUT, id + "_color.webp"), quality=92, method=6)
    b8(mk).save(os.path.join(M.OUT, id + "_mask.webp"), quality=90, method=6)
    M.note(id, dict(size=np.round(np.ptp(v, axis=0), 4).tolist(), triangles=sum(len(q[4]) for q in V.values()), parts={"Blade": "saw"} if "saw" in item else {}))
    print(f"{id}: {len(t)} triangles, {np.round(np.ptp(v, axis=0), 3)}")
    if check:
        S = LONG
        C, K = np.zeros((S, S, 3), np.float32), np.zeros((S, S, 3), np.float32)
        C[:h], K[:h] = rgb, mk
        u = uv * [1, h / S]
        w = v - [0, np.ptp(v[:, 1]) / 2, 0]
        row = [M.draw(w, t, u, N, C, K, M.Camera([e, r, 6, 430, 240, 240]), 480) for e, r in ((2, 0), (60, 0), (60, 90), (60, 200))]
        os.makedirs(check, exist_ok=True)
        b8(np.hstack(row)).save(os.path.join(check, id + ".jpg"), quality=90)


if __name__ == "__main__":
    a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    a.add_argument("ids", nargs="+")
    a.add_argument("--check")
    a = a.parse_args()
    items = {i["id"]: i for i in json.load(open(os.path.join(M.ROOT, "art", "set.json")))["items"]}
    for id in a.ids:
        make(items[id], a.check)
