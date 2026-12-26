"""Turns a raw 3D form and the picture it came from into a finished game model.

    python art/model.py <id>... [--raw=<folder>] [--check=<folder>]

For each id of art/set.json it reads <raw>/<id>.glb (a dense mesh with a color at every corner) and
art/sources/<id>.webp (with <id>_back.webp beside it if there is one), and writes into
game/assets/models/foundry/:

    <id>.glb         the form, cut down to what the game can afford, with a texture layout
    <id>_color.webp  its colors: the picture's own pixels wherever the picture shows the surface
    <id>_mask.webp   red = lit in the owner's color, green = glows warm, blue = metal

The picture is laid on by finding the camera it was seen from, so text, rivets and windows stay as
sharp as they were drawn. --check writes a sheet with the picture beside the finished model.
"""
import argparse
import json
import os
import sys
import time

import cv2
import fast_simplification
import numpy as np
import trimesh
import xatlas
from PIL import Image
from scipy.optimize import minimize
from scipy.spatial import ConvexHull, cKDTree
from trimesh.ray.ray_pyembree import RayMeshIntersector

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import person  # noqa: E402

cv2.setNumThreads(2)
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "game", "assets", "models", "foundry")
# triangles and texture side per kind of thing
BUDGET = {"building": (14000, 1024), "vehicle": (7000, 768), "character": (4500, 512), "prop": (3000, 512), "nature": (2500, 512)}
# where a picture of this kind was asked to be seen from: degrees up, degrees to the left
ASKED = {"building": (58, 0), "vehicle": (42, 40), "character": (12, 0), "prop": (42, 40), "nature": (45, 0)}


class Camera:
    """A pinhole camera: degrees up and around, distance in units of the model, pixels per unit, picture center."""

    def __init__(self, v):
        self.v = np.asarray(v, float)
        up, turn, self.d, self.s, self.cx, self.cy = self.v
        self.d = max(self.d, 1.2)
        e, a = np.radians(up), np.radians(turn)
        self.back = np.array([np.sin(a) * np.cos(e), np.sin(e), np.cos(a) * np.cos(e)])
        self.right = np.array([np.cos(a), 0, -np.sin(a)])
        self.up = np.cross(self.back, self.right)
        self.eye = self.back * self.d

    def project(self, p):
        q = p - self.eye
        z = -(q @ self.back)
        k = self.s * self.d / np.maximum(z, 1e-3)
        return np.stack([self.cx + (q @ self.right) * k, self.cy - (q @ self.up) * k], 1)

    def rays(self, w, h, step=1.0):
        x, y = np.meshgrid((np.arange(w) + .5) * step, (np.arange(h) + .5) * step)
        d = -self.back * self.d + self.right * ((x.ravel() - self.cx) / self.s)[:, None] + self.up * ((self.cy - y.ravel()) / self.s)[:, None]
        return np.broadcast_to(self.eye, d.shape), d / np.linalg.norm(d, axis=1, keepdims=True)


def read_glb(path):
    """Points, triangles and corner colors of the first mesh in a file."""
    b = open(path, "rb").read()
    n = int.from_bytes(b[12:16], "little")
    j, data = json.loads(b[20:20 + n]), b[28 + n:]

    def get(i):
        a = j["accessors"][i]
        v = j["bufferViews"][a["bufferView"]]
        kind = {5126: np.float32, 5125: np.uint32, 5123: np.uint16, 5121: np.uint8}[a["componentType"]]
        wide = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}[a["type"]]
        x = np.frombuffer(data, kind, a["count"] * wide, v.get("byteOffset", 0) + a.get("byteOffset", 0)).reshape(-1, wide)
        return x / np.iinfo(kind).max if a.get("normalized") else x
    q = j["meshes"][0]["primitives"][0]
    return get(q["attributes"]["POSITION"]).astype(float), get(q["indices"]).reshape(-1, 3).astype(np.int64), get(q["attributes"]["COLOR_0"])[:, :3].astype(float)


def load_raw(path):
    """Corner points (front = +Z, up = +Y), triangles, sRGB colors 0..1; the largest side is 1 long."""
    kept = path[:-4] + ".npz"       # the thinned form of an earlier run
    if os.path.exists(kept) and os.path.getmtime(kept) > os.path.getmtime(path):
        k = np.load(kept)
        return k["p"], k["t"], k["c"]
    p, t, c = read_glb(path)
    c = np.where(c <= .0031308, c * 12.92, 1.055 * np.maximum(c, 1e-9) ** (1 / 2.4) - .055)   # stored linear
    m = trimesh.Trimesh(p, t, process=False)
    m.merge_vertices(merge_tex=True, merge_norm=True)
    if len(m.vertices) != len(p):
        c = c[cKDTree(p).query(m.vertices)[1]]
    lab = trimesh.graph.connected_component_labels(m.edges_unique, node_count=len(m.vertices))
    n = np.bincount(lab[m.faces[:, 0]])
    keep = n[lab[m.faces[:, 0]]] > max(60, .01 * len(m.faces))     # crumbs that float beside the thing
    m = trimesh.Trimesh(m.vertices, m.faces[keep], process=False)
    used = np.unique(m.faces)
    back = np.full(len(m.vertices), -1)
    back[used] = np.arange(len(used))
    p, t, c = np.asarray(m.vertices)[used], back[m.faces], c[used]
    lo, hi = p.min(0), p.max(0)
    p = (p - (lo + hi) / 2) / (hi - lo).max()
    if len(t) > 700000:     # more than any later step can tell apart
        q, t = fast_simplification.simplify(p.astype(np.float32), t.astype(np.int32), 1 - 600000 / len(t), agg=8)
        c = c[cKDTree(p).query(q, workers=2)[1]]
        p = q.astype(float)
    t = outside(p, t.astype(np.int64))
    used = np.unique(t)
    back = np.full(len(p), -1)
    back[used] = np.arange(len(used))
    p, c, t = p[used], c[used], back[t]
    m = trimesh.Trimesh(p, t, process=False)
    trimesh.smoothing.filter_taubin(m, iterations=8)     # ripples of the raw form
    p = np.asarray(m.vertices)
    np.savez(kept, p=p, t=t, c=c)
    return p, t, c


def outside(p, t, low=-15):
    """Keeps the triangles that somebody outside can see and turns them to face him. Raw forms have insides,
    doubled walls, and sometimes are inside out as a whole."""
    ray = RayMeshIntersector(trimesh.Trimesh(p, t, process=False))
    normal = np.cross(p[t[:, 1]] - p[t[:, 0]], p[t[:, 2]] - p[t[:, 0]])
    vote = np.zeros(len(t))
    for i in range(46):
        y = 1 - (i + .5) / 46 * (1 - np.sin(np.radians(low)))
        cam = Camera([np.degrees(np.arcsin(y)), np.degrees(i * 2.39996), 6, 330, 250, 250])
        o, d = cam.rays(500, 500)
        f = ray.intersects_first(o, d)
        z = f >= 0
        side = -np.sign((normal[f[z]] * d[z]).sum(1))
        np.add.at(vote, f[z], side + (side == 0) * 1e-3)
    for _ in range(2):      # neighbors of seen triangles stay, facing as they do, so that no pinholes open
        w = np.zeros(len(p))
        for k in range(3):
            np.add.at(w, t[:, k], np.sign(vote))
        near = w[t].sum(1)
        vote = np.where(vote != 0, vote, np.where((w[t] != 0).sum(1) >= 2, np.sign(near), 0))
    t = np.where(vote[:, None] < 0, t[:, ::-1], t)
    return t[vote != 0]


def picture(path):
    im = np.asarray(Image.open(path).convert("RGBA")).astype(np.float32) / 255
    return im[..., :3], im[..., 3]


def fit(p, t, c, rgb, a, asked, back=False, known=False, shape=None):
    """Finds the camera a picture was seen from, by outline and color."""
    H, W = a.shape
    fs = min(1.0, 30000 / len(t))
    q, f = fast_simplification.simplify(p.astype(np.float32), t.astype(np.int32), 1 - fs) if fs < 1 else (p, t)
    ray, col = RayMeshIntersector(trimesh.Trimesh(q, f, process=False)), c[cKDTree(p).query(q[f].mean(1))[1]]
    ys, xs = np.nonzero(a > .5)
    box = np.array([xs.min(), xs.max(), ys.min(), ys.max()], float)

    def level(n, by_color=.35):
        k = W / n
        A = cv2.resize(a, (n, n), interpolation=cv2.INTER_AREA) > .5
        R = cv2.resize(rgb * a[..., None], (n, n), interpolation=cv2.INTER_AREA)

        def loss(v):
            cam = Camera(v)
            i = ray.intersects_first(*cam.rays(n, n, k)).reshape(n, n)
            B = i >= 0
            both = A & B
            if both.sum() < 20:
                return 3.0
            x, y = col[i[both]], R[both]
            x, y = x - x.mean(0), y - y.mean(0)
            r = (x * y).sum() / np.sqrt((x * x).sum() * (y * y).sum() + 1e-9)
            return (.03 * max(0, abs(v[0] - asked[0]) - 9) if known else 0) + 1 - both.sum() / (A | B).sum() + by_color * (1 - r)
        return loss

    def start(up, turn, d):
        cam = Camera([up, turn, d, 1000, 0, 0])
        u = cam.project(p)
        s = 1000 * (box[1] - box[0]) / np.ptp(u[:, 0]) if np.ptp(u[:, 0]) > 0 else 1000
        cam = Camera([up, turn, d, s, 0, 0])
        u = cam.project(p)
        return [up, turn, d, s, (box[0] + box[1]) / 2 - (u[:, 0].min() + u[:, 0].max()) / 2, (box[2] + box[3]) / 2 - (u[:, 1].min() + u[:, 1].max()) / 2]

    size = np.array([6, 6, .8, .06 * W, .03 * W, .03 * W])

    def polish(f, v, k, n):
        x0 = np.asarray(v, float)
        sim = np.vstack([x0] + [x0 + size * k * e for e in np.eye(6)])
        r = minimize(f, x0, method="Nelder-Mead", options=dict(initial_simplex=sim, maxfev=n, xatol=.01, fatol=1e-5))
        return r.x, r.fun

    first = level(56)
    # a raw form may lie on any of four sides; the picture from behind is looked for where the front one leaves it
    turns = [asked[1] + 180] if back else ([asked[1]] if known else [asked[1] + q for q in (0, 90, 180, 270)])
    tries = [start(max(2, asked[0] + e), z + y, d) for e in (-14, 0, 9) for z in turns for y in (-14, 0, 14) for d in (2.2, 5)]
    if not known and not back:
        # A raw form may face any of four ways. People are wider than they are deep, vehicles longer than wide; among what
        # is left, the outline and the colors together decide, each heading at its best.
        judge, found = level(128, 1.0), []
        for q in (0, 90, 180, 270):
            wide, long_ = np.ptp(p[:, 0]), np.ptp(p[:, 2])
            if q % 180:
                wide, long_ = long_, wide
            if (shape == "wide" and wide < .87 * long_) or (shape == "long" and long_ < .87 * wide):
                continue
            here = sorted((v for v in tries if abs((v[1] - asked[1] - q + 180) % 360 - 180) < 45), key=first)[:2]
            v = min((polish(first, v, 1, 90) for v in here), key=lambda r: r[1])[0]
            found.append((judge(v), v))
        found.sort(key=lambda r: r[0])
        print("   headings " + ", ".join(f"{v[1]:.0f}: {e:.3f}" for e, v in found))
        tries = [found[0][1]]
    tries = sorted(tries, key=first)[:6 if known else 5]
    best = min((polish(first, v, 1, 160) for v in tries), key=lambda r: r[1])[0]
    best = polish(level(128), best, .35, 160)[0]
    best, err = polish(level(224), best, .12, 160)
    return Camera(best), err


def settle(ray, tri_color, cam, rgb, a):
    """The form is never exactly the picture. Finds the small shifts that make the paint land where it belongs."""
    H, W = a.shape
    n = 512
    i = ray.intersects_first(*cam.rays(n, n, W / n)).reshape(n, n)
    R = np.where(i[..., None] >= 0, tri_color[np.maximum(i, 0)], 0).astype(np.float32)
    P = cv2.resize(rgb * a[..., None], (n, n), interpolation=cv2.INTER_AREA)
    g = lambda x: cv2.createCLAHE(3, (8, 8)).apply((cv2.cvtColor(x, cv2.COLOR_RGB2GRAY) * 255).clip(0, 255).astype(np.uint8))
    dis = cv2.DISOpticalFlow_create(cv2.DISOPTICAL_FLOW_PRESET_MEDIUM)
    flow = dis.calc(g(R), g(P.astype(np.float32)), None)
    flow = np.stack([cv2.GaussianBlur(cv2.medianBlur(flow[..., k], 5), (0, 0), 7) for k in (0, 1)], 2)
    far = np.linalg.norm(flow, axis=2, keepdims=True)
    return flow * np.minimum(1, 14 / np.maximum(far, 1e-6)) * (W / n), W / n


def smooth(lo, hi, x):
    x = np.clip((x - lo) / (hi - lo), 0, 1)
    return x * x * (3 - 2 * x)


def marks(rgb, warm=True, least=0, paint=False):
    """From colors alone: what is lit in the owner's color, what glows warm, what is bare metal.
    With `paint`, worn and dirty paint in that color counts too, however dark it is."""
    hsv = cv2.cvtColor(rgb.astype(np.float32), cv2.COLOR_RGB2HSV)
    h, s, v = hsv[..., 0], hsv[..., 1], hsv[..., 2]
    team = smooth(155, 168, h) * (1 - smooth(196, 212, h)) * smooth(.38, .6, s) * smooth(.3, .6, v)
    if paint:
        team = smooth(152, 164, h) * (1 - smooth(204, 214, h)) * (smooth(.30, .45, s) * smooth(.20, .32, v) if paint == "guess" else smooth(.24, .42, s) * smooth(.07, .20, v))
    glow = smooth(16, 24, h) * (1 - smooth(46, 56, h)) * smooth(.80, .93, v) * smooth(.30, .5, s) if warm else 0 * v
    if least:   # a window is an area, a glint on brass is a dot
        k = cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (least, least))
        core = cv2.dilate(cv2.morphologyEx((glow > .4).astype(np.uint8), cv2.MORPH_OPEN, k), cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (least * 2 + 1,) * 2))
        glow = glow * core
    metal = smooth(20, 27, h) * (1 - smooth(50, 62, h)) * smooth(.28, .42, s) * smooth(.22, .5, v) * (1 - glow)
    return np.stack([team, glow, metal], -1).astype(np.float32)


def layout(p, t, side):
    """Lays the surface out flat. Returns points, triangles, texture places, and for each source corner its number."""
    at = xatlas.Atlas()
    at.add_mesh(p.astype(np.float32), t.astype(np.uint32))
    c, k = xatlas.ChartOptions(), xatlas.PackOptions()
    c.max_iterations, c.normal_deviation_weight = 2, 1.2
    k.resolution, k.padding, k.bilinear, k.create_image = side, 3, True, False
    at.generate(c, k)
    vm, idx, uv = at[0]
    return p[vm], idx.astype(np.int64), uv.astype(float), vm


def texels(p, n, t, uv, side):
    """For every texel of the layout: does it carry surface, where in space, facing where."""
    tri = np.full((side, side), -1, np.int32)
    q = uv[t] * side
    for i, x in enumerate(q):
        cv2.fillConvexPoly(tri, np.round((x - .5) * 256).astype(np.int32), i, shift=8)
    y, x = np.nonzero(tri >= 0)
    i = tri[y, x]
    a, b, c = q[i, 0], q[i, 1], q[i, 2]
    w = np.stack([x + .5, y + .5], 1)
    v0, v1, v2 = b - a, c - a, w - a
    den = v0[:, 0] * v1[:, 1] - v1[:, 0] * v0[:, 1]
    den = np.where(np.abs(den) < 1e-9, 1e-9, den)
    B = (v2[:, 0] * v1[:, 1] - v1[:, 0] * v2[:, 1]) / den
    C = (v0[:, 0] * v2[:, 1] - v2[:, 0] * v0[:, 1]) / den
    bar = np.clip(np.stack([1 - B - C, B, C], 1), 0, 1)
    bar /= bar.sum(1, keepdims=True)
    P = (p[t[i]] * bar[..., None]).sum(1)
    N = (n[t[i]] * bar[..., None]).sum(1)
    return (y, x), P, N / np.maximum(np.linalg.norm(N, axis=1, keepdims=True), 1e-9)


def look(im, xy):
    """Reads a picture at any places, softly."""
    n, w = len(xy), 4096
    q = np.pad(xy - .5, ((0, -n % w), (0, 0)), mode="edge").astype(np.float32).reshape(-1, w, 2)
    out = cv2.remap(im, q[..., 0], q[..., 1], cv2.INTER_LINEAR, borderMode=cv2.BORDER_REPLICATE)
    return out.reshape((-1,) + im.shape[2:])[:n]


def spread(im, have, rounds=12):
    """Bleeds colors over the gaps of the layout, so that small sizes show no seams."""
    im, w = im.copy(), have.astype(np.float32)
    for _ in range(rounds):
        s = cv2.blur(im * w[..., None], (3, 3))
        k = cv2.blur(w, (3, 3))
        new = (w < .5) & (k > 1e-3)
        im[new] = s[new] / k[new][:, None]
        w[new] = 1
    im[w < .5] = im[have].mean(0)
    return im


def shade(ray, P, N, n=40, reach=.25):
    """How open the sky is above each point, 0 to 1."""
    rng = np.random.default_rng(1)
    got = np.zeros(len(P))
    t = np.cross(N, np.where(np.abs(N[:, :1]) > .8, [[0, 1, 0]], [[1, 0, 0]]))
    t /= np.linalg.norm(t, axis=1, keepdims=True)
    b = np.cross(N, t)
    for _ in range(n):
        u, a = rng.random(len(P)), rng.random(len(P)) * 2 * np.pi
        r = np.sqrt(u)
        d = t * (r * np.cos(a))[:, None] + b * (r * np.sin(a))[:, None] + N * np.sqrt(1 - u)[:, None]
        got += ~ray.intersects_any(P + N * .004, d * 1.0) if reach is None else 1 - near(ray, P + N * .004, d, reach)
    return got / n


def near(ray, o, d, reach):
    # two offset casts would cost double: a hit counts by how close it is
    f, r, x = ray.intersects_id(o, d, multiple_hits=False, return_locations=True)
    out = np.zeros(len(o))
    out[r] = np.clip(1 - np.linalg.norm(x - o[r], axis=1) / reach, 0, 1)
    return out


def hit(ray, cam, at):
    """The place in space that a picture point shows."""
    x, y = np.asarray(at, float)
    d = -cam.back * cam.d + cam.right * (x - cam.cx) / cam.s + cam.up * (cam.cy - y) / cam.s
    q = ray.intersects_location([cam.eye], [d / np.linalg.norm(d)], multiple_hits=False)[0]
    return q[0] if len(q) else cam.eye + d


def cut(p, t, c, ray, cam, parts):
    """Cuts what moves out of the raw form. A part is a round piece around a picture point `at`, `r` picture points wide,
    from `low` (share of the height) upward; `reach` = [length, half width] adds what sticks out to the front, such as guns.
    `lid`: "outline" gives the cut a floor with the outline of the piece below it, for towers cut right through. Such a tower
    is better marked with `axis` = [x, z], the middle of its neck: everything above `low` turns around that line, and what hangs
    lower further than `hangs[0]` before it, down to `hangs[1]`. All in shares of the height, x and z from the middle of the form."""
    lo, hi = p.min(0), p.max(0)
    left, out = np.ones(len(t), bool), []
    mid = p[t].mean(1)
    for q in parts:
        if "half" in q:         # a leg: everything below `below` (share of the height) on the side of `half` (1 = its left)
            y0, H = lo[1] + q["below"] * (hi[1] - lo[1]), hi[1] - lo[1]
            inside = left & (mid[:, 1] < y0) & (mid[:, 0] * q["half"] > .02 * H)
            left &= ~inside
            top = mid[inside & (mid[:, 1] > y0 - .06 * H)]
            out.append(dict(q, pivot=np.array([top[:, 0].mean(), y0, top[:, 2].mean()]), tris=t[inside]))
            continue
        if "jaw" in q:          # a jaw: everything in front of `from` (share of the length) on the side of `jaw` (1 = its left), further out than `inner`
            z0 = lo[2] + q["from"] * (hi[2] - lo[2])
            inside = left & (mid[:, 2] > z0) & (mid[:, 0] * q["jaw"] > q.get("inner", 0))
            left &= ~inside
            root = mid[inside & (mid[:, 2] < z0 + .05 * (hi[2] - lo[2]))]
            out.append(dict(q, pivot=np.array([root[:, 0].mean(), root[:, 1].mean(), z0]), tris=t[inside]))
            continue
        if "axis" in q:
            H = hi[1] - lo[1]
            o = np.array([(lo[0] + hi[0]) / 2 + q["axis"][0] * H, lo[1] + q["low"] * H, (lo[2] + hi[2]) / 2 + q["axis"][1] * H])
        else:
            o = hit(ray, cam, q["at"])
        z = -((o - cam.eye) @ cam.back)
        r = q["r"] * z / (cam.s * cam.d) if "r" in q else np.inf
        y0 = lo[1] + q["low"] * (hi[1] - lo[1]) if "low" in q else o[1] - q.get("depth", .02)
        flat = np.hypot(mid[:, 0] - o[0], mid[:, 2] - o[2])
        inside = (flat < r) & (mid[:, 1] > y0)
        if "reach" in q:
            inside |= (mid[:, 2] > o[2]) & (mid[:, 2] < o[2] + q["reach"][0]) & (np.abs(mid[:, 0] - o[0]) < q["reach"][1]) & (mid[:, 1] > y0)
        if "hangs" in q:
            inside |= (mid[:, 2] - o[2] > q["hangs"][0] * H) & (mid[:, 1] > lo[1] + q["hangs"][1] * H)
        inside &= left
        left &= ~inside
        if q.get("lid") == "outline":               # the cut goes through everything: its floor has the outline of what is left below
            H = hi[1] - lo[1]
            rim = p[np.unique(t[left])]
            rim = rim[np.abs(rim[:, 1] - y0) < .04 * H][:, [0, 2]]
            rim = rim[ConvexHull(rim).vertices]
            rim = rim.mean(0) + (rim - rim.mean(0)) * .97
            ring = np.stack([rim[:, 0], np.full(len(rim), y0), rim[:, 1]], 1)
        else:
            a = np.linspace(0, 2 * np.pi, 33)[:-1]      # both sides of the cut get a floor
            ring = np.stack([o[0] + np.cos(a) * r * .97, np.full(32, y0), o[2] + np.sin(a) * r * .97], 1)
        k = len(ring)
        lid = np.vstack([ring, [[*ring.mean(0)]]])
        fan = np.array([[k, (i + 1) % k, i] for i in range(k)])
        dark = np.tile([[.05, .045, .04]] if k == 32 else [[.16, .14, .12]], (k + 1, 1))
        out.append(dict(q, pivot=np.array([o[0], y0, o[2]]), tris=t[inside]))
        base = len(p)
        p, c = np.vstack([p, lid]), np.vstack([c, dark])
        t, left, mid = np.vstack([t, fan + base]), np.r_[left, np.ones(k, bool)], np.vstack([mid, lid[fan].mean(1)])
    return p, t[left], c, out


def half(a):
    """Masks and reliefs are kept at half the size of the colors: from the game's camera nobody sees the difference,
    and they are two thirds of what a building weighs."""
    return cv2.resize(np.asarray(a, np.float32), (a.shape[1] // 2, a.shape[0] // 2), interpolation=cv2.INTER_AREA)


def fitted(a, item):
    """The colors of a building by its size on the ground: 1,024 pixels for a headquarters of four tiles, 768 for three,
    512 for two. At the closest the camera goes, filling a screen of 3,456 pixels, a tile is about 315 pixels wide, so
    every building is then drawn at four fifths of its size on the screen; anywhere further out there is more than enough."""
    k = {3: .75, 2: .5}.get(item.get("tiles"), 1)
    return a if k == 1 else cv2.resize(np.asarray(a, np.float32), (int(a.shape[1] * k) // 4 * 4, int(a.shape[0] * k) // 4 * 4), interpolation=cv2.INTER_AREA)


def true_colors(c):
    """The form maker's colors are weak and mixed up: cyan comes out orange, brown pale blue. This mix of its three
    channels was measured against a picture at 33,000 places and brings blue and green from no likeness to 0.6."""
    L = np.log(np.clip(c, 1e-4, 1) / np.clip(1 - c, 1e-4, 1))
    W = np.array([[-.015, .167, .187], [.034, .235, .251], [.073, -.453, -.504]])
    return np.clip(L @ W + [.231, .217, .188], 0, 1)


def finish(item, raw, check):
    id, kind, t0 = item["id"], item["kind"], time.time()
    say = lambda s: print(f"{id}: {s} [{time.time() - t0:.0f} s]", flush=True)
    p, t, c = load_raw(os.path.join(raw, id + ".glb"))
    c = true_colors(c)
    say(f"{len(t)} triangles")
    pics, src = [], os.path.join(ROOT, "art", "sources", id)
    dense_tri_color = c[t].mean(1)
    dense = RayMeshIntersector(trimesh.Trimesh(p, t, process=False))
    for end, back in (("", False), ("_back", True), ("_high", False), ("_highback", True)):
        if os.path.exists(src + end + ".webp"):
            rgb, a = picture(src + end + ".webp")
            asked = item.get("seen", ASKED[kind])
            if "high" in end:       # as the game sees it
                asked = (58, item.get("high_turn", asked[1]))
            cam, err = fit(p, t, c, rgb, a, asked, back, bool(end),
                           item.get("shape", {"character": "wide", "vehicle": "long"}.get(kind)))
            if not end:
                q = 90 * round((cam.v[1] - asked[1]) / 90)
                if q % 360:         # turn the form so that its front looks toward +Z
                    r = np.radians(q)
                    p = p @ np.array([[np.cos(r), 0, np.sin(r)], [0, 1, 0], [-np.sin(r), 0, np.cos(r)]])
                    cam = Camera([cam.v[0], cam.v[1] - q, *cam.v[2:]])
                    dense = RayMeshIntersector(trimesh.Trimesh(p, t, process=False))
            say(f"{'back' if back else 'front'} picture seen from {cam.v[0]:.0f} degrees up, {cam.v[1]:.0f} around, distance {cam.d:.1f}, misfit {err:.3f}")
            flow, k = settle(dense, dense_tri_color, cam, rgb, a)
            pics.append((rgb, a, cam, flow, k, end))
    count, side = BUDGET[kind]
    count = item.get("triangles", count)
    spots = {k: [hit(dense, pics[0][2], q) for q in item.get(k, [])] for k in ("smoke",)} if pics else {}
    p, t, c, parts = cut(p, t, c, dense, pics[0][2], item.get("parts", [])) if pics else (p, t, c, [])
    pieces = [dict(name="Body", tris=t, pivot=np.zeros(3))] + parts
    whole, Q, F, W, NN0 = sum(len(q["tris"]) for q in pieces), [], [], [], []
    for i, piece in enumerate(pieces):
        f = piece["tris"]
        share = max(300, count * len(f) / whole)
        q = p
        for agg in (5, 7, 9):       # many loose pieces make it stop early
            q, f = fast_simplification.simplify(q.astype(np.float32), f.astype(np.int32), min(.999, max(0.0, 1 - share / len(f))), agg=agg)
            if len(f) < share * 1.15:
                break
        m = trimesh.Trimesh(q, f, process=True)
        m.update_faces(m.nondegenerate_faces())
        m.remove_unreferenced_vertices()
        F.append(np.asarray(m.faces) + sum(map(len, Q)))
        Q.append(np.asarray(m.vertices))
        NN0.append(np.asarray(m.vertex_normals))
        W.append(np.full(len(m.faces), i))
    q, f, n0 = np.vstack(Q), np.vstack(F), np.vstack(NN0)
    belongs = np.concatenate([np.full(len(x), i) for i, x in enumerate(Q)])
    v, f2, uv, vm = layout(q, f, side)
    n, belongs = n0[vm], belongs[vm]
    say(f"{len(f2)} triangles, {len(v)} corners laid out")
    (y, x), P, N = texels(v, n, f2, uv, side)
    own = RayMeshIntersector(trimesh.Trimesh(q, f, process=False))
    # what the raw form knows of its colors, everywhere
    dist, idx = cKDTree(p).query(P, k=24)
    w = 1 / np.maximum(dist, 3e-3)
    base = (c[idx] * w[..., None]).sum(1) / w.sum(1, keepdims=True)
    total, paint, mask = np.zeros(len(P)), np.zeros((len(P), 3)), np.zeros((len(P), 3))
    high = any("high" in q[5] for q in pics)
    for rgb, a, cam, flow, k, end in pics:
        inside = cv2.erode((a > .97).astype(np.uint8), np.ones((5, 5), np.uint8)).astype(np.float32)
        mk = marks(rgb, least=max(5, rgb.shape[1] // 160), paint="like" in item)
        for flip in ((1, 1, 1), (-1, 1, 1)) if item.get("mirror", kind in ("vehicle", "character")) else ((1, 1, 1),):
            S = np.array(flip, float)
            PP, NN = P * S, N * S
            see = cam.eye - PP
            see /= np.linalg.norm(see, axis=1, keepdims=True)
            face = (NN * see).sum(1)
            free = ~own.intersects_any(PP + NN * .006 + see * .006, see)
            xy = cam.project(PP)
            fx = look(flow, xy / k)
            xy = xy + fx
            ok = (xy > 2).all(1) & (xy < rgb.shape[1] - 3).all(1)
            g = smooth(.12, .5, face) * free * ok * look(inside, xy)
            # one picture wins each place: the first where both see it, a mirrored one only where nothing else does
            g = g ** 3 * (1 if flip[0] > 0 else .01) * (((.06 if "high" in end else 1) if kind == "vehicle" else (1 if "high" in end else .1)) if high else (1 if not end else .12))
            total += g
            paint += look(rgb, xy) * g[:, None]
            mask += look(mk, xy) * g[:, None]
    sure = smooth(0, .0006, total)[:, None]
    got = paint / np.maximum(total, 1e-9)[:, None]
    if total.max() > 0:     # unseen sides take the picture's brightness and contrast
        z = total > .3
        if z.sum() > 500:
            for ch in range(3):
                bm, bs, gm, gs = base[z, ch].mean(), base[z, ch].std(), got[z, ch].mean(), got[z, ch].std()
                base[:, ch] = (base[:, ch] - bm) * np.clip(gs / max(bs, 1e-3), .7, 1.6) + gm
    gray = base.mean(1, keepdims=True)
    base = np.clip(gray + (base - gray) * .55 + (np.median(base, 0) - np.median(gray)) * .45, 0, 1)
    if (total > .02).sum() > 2000:     # what no picture shows looks like the nearest place that is like it: color, side and direction
        like = np.c_[base * 1.2, np.abs(P[:, :1]), P[:, 1:], N * .12]
        shown = np.nonzero(total > .02)[0]
        shown = shown[::max(1, len(shown) // 60000)]
        gone = np.nonzero(total < .02)[0]
        near = cKDTree(like[shown]).query(like[gone], k=3)[1]
        base[gone] = got[shown][near].mean(1)
    color = base * (1 - sure) + got * sure
    rest = marks(base[None], warm=kind == "building", paint="like" in item and "guess")[0]
    if (total > .02).sum() > 2000:
        rest[gone] = (mask / np.maximum(total, 1e-9)[:, None])[shown][near].mean(1)
    mk = rest * (1 - sure) + mask / np.maximum(total, 1e-9)[:, None] * sure
    # a guess in the owner's color that is not an owner's place turns gray
    hsv = cv2.cvtColor(np.clip(color, 0, 1).astype(np.float32)[None], cv2.COLOR_RGB2HSV)[0]
    teal = smooth(140, 165, hsv[:, 0]) * (1 - smooth(215, 245, hsv[:, 0])) * smooth(.08, .25, hsv[:, 1]) * (1 - mk[:, 0])
    color = color * (1 - teal[:, None]) + color.min(1, keepdims=True) * [1.12, 1.0, .9] * teal[:, None]
    if item.get("team") is False:      # houses of the city belong to nobody
        mk[:, 1] = np.maximum(mk[:, 1], mk[:, 0])
        cy = mk[:, :1]
        color = color * (1 - cy) + (color.max(1, keepdims=True) * [1, .72, .32]) * cy
        mk[:, 0] = 0
    open_sky = shade(own, P, N)
    for q in parts:
        if q.get("lid") == "outline":       # the floor of the cut comes to light when the part above it turns: plain worn iron, not the dark under it
            floor = (np.abs(P[:, 1] - q["pivot"][1]) < .006 * np.ptp(p[:, 1])) & (N[:, 1] > .9)
            grain = np.random.default_rng(5).normal(0, .02, floor.sum())[:, None]
            color[floor], mk[floor], open_sky[floor] = np.clip([[.27, .235, .20]] + grain, 0, 1), 0, 1
    color = color * (1 - .55 * (1 - open_sky[:, None]) * (1 - mk[:, :2].max(1, keepdims=True)))
    have = np.zeros((side, side), bool)
    have[y, x] = True
    C, M = np.zeros((side, side, 3), np.float32), np.zeros((side, side, 3), np.float32)
    C[y, x], M[y, x] = color, mk
    C, M = spread(C, have), spread(M, have)
    # size: the base stands on y = 0 and the origin is its middle
    lo, hi = v.min(0), v.max(0)
    v0 = np.array([(lo[0] + hi[0]) / 2, lo[1], (lo[2] + hi[2]) / 2])
    v = v - v0
    os.makedirs(OUT, exist_ok=True)
    more, poses = {}, []
    if kind == "character":
        rgb, a, cam = pics[0][:3]
        J = {k: x - v0 for k, x in person.joints(cam, dense, rgb.shape[1], item.get("joints")).items()}
        moves, stride = person.clips(J, person.rest(J), item.get("armed", True))
        person.write(os.path.join(OUT, id + ".glb"), v, n, uv, f2, J, moves)
        more = dict(stride=round(stride, 4))
        idx, w = person.weights(v, J)
        last = "shoot" if "shoot" in moves else "work"
        poses = [person.pose_mesh(moves[m][1][i], person.rest(J), v, n, idx, w) for m, i in (("idle", 0), ("walk", 0), ("walk", 6), ("walk", 12), (last, 0), (last, 8))]
    else:
        write_glb(os.path.join(OUT, id + ".glb"), v, n, uv, f2, belongs, [(q["name"], q["pivot"] - (v0 if i else 0)) for i, q in enumerate(pieces)])
    note(id, dict(size=np.round(hi - lo, 4).tolist(), triangles=len(f2), parts={q["name"]: q.get("moves", "") for q in parts}, **({"turn": item["turn"]} if "turn" in item else {}), **more,
                  **{k: np.round(np.array(x) - v0, 4).tolist() for k, x in spots.items() if x}))
    im = lambda a: Image.fromarray((np.clip(a, 0, 1) * 255 + .5).astype(np.uint8))
    im(C).save(os.path.join(OUT, id + "_color.webp"), quality=92, method=6)
    im(half(M)).save(os.path.join(OUT, id + "_mask.webp"), quality=90, method=6)
    say(f"painted, {100 * (total > .02).mean():.0f}% from the picture")
    if check:
        sheet(os.path.join(check, id + ".jpg"), v, f2, uv, n, C, M, pics[0] if pics else None, kind)
        if poses:
            r = np.linalg.norm(hi - lo) / 2
            row = []
            for up, turn, size in ((20, 60, 300), (62, 30, 300), (62, 200, 120)):
                row.append(np.hstack([draw(q - (v.min(0) + v.max(0)) / 2, f2, uv, m, C, M, Camera([up, turn, 6, size * .5 / r, size / 2, size / 2]), size) for q, m in poses]))
            row[2] = np.pad(row[2], ((0, 0), (0, row[0].shape[1] - row[2].shape[1]), (0, 0)))
            Image.fromarray((np.clip(np.vstack(row), 0, 1) * 255).astype(np.uint8)).save(os.path.join(check, id + "_moves.jpg"), quality=88)
        say("check sheet")


def write_glb(path, v, n, uv, t, belongs, pieces):
    """One node per piece; a moving piece turns about its own origin."""
    s = trimesh.Scene()
    skin = trimesh.visual.material.PBRMaterial(name="foundry")
    for i, (name, pivot) in enumerate(pieces):
        mine = np.nonzero(belongs == i)[0]
        back = np.full(len(v), -1)
        back[mine] = np.arange(len(mine))
        f = back[t[belongs[t[:, 0]] == i]]
        m = trimesh.Trimesh(v[mine] - pivot, f, vertex_normals=n[mine], process=False, visual=trimesh.visual.TextureVisuals(uv=np.stack([uv[mine, 0], 1 - uv[mine, 1]], 1), material=skin))
        s.add_geometry(m, node_name=name, geom_name=name, transform=trimesh.transformations.translation_matrix(pivot))
    with open(path, "wb") as f:
        f.write(s.export(file_type="glb", include_normals=True))


def note(id, facts):
    """What the game needs to know of a model: its size, what moves and how, where it smokes."""
    path = os.path.join(OUT, "models.json")
    all = json.load(open(path)) if os.path.exists(path) else {}
    all[id] = facts
    with open(path, "w") as f:
        f.write("{\n" + ",\n".join(f"  {json.dumps(k)}: {json.dumps(all[k])}" for k in sorted(all)) + "\n}\n")


def draw(v, t, uv, n, C, M, cam, size, light=(-.4, .8, .5), team=(1, .22, .62), A=None):
    """A plain picture of a finished model, on the processor. A: the outline of the picture, where the model is cut out by it."""
    ray = RayMeshIntersector(trimesh.Trimesh(v, t, process=False))
    k = 2
    o, d = cam.rays(size * k, size * k, 1 / k)
    tri, r, x = ray.intersects_id(o, d, multiple_hits=False, return_locations=True)
    at = lambda tri, x: (uv[t[tri]] * trimesh.triangles.points_to_barycentric(v[t[tri]], x)[..., None]).sum(1) * C.shape[0]
    for _ in range(6 if A is not None else 0):      # through what is cut away, to what stands behind it
        gone = look(A[..., None], at(tri, x))[:, 0] < .5
        if not gone.any():
            break
        tri2, r2, x2 = ray.intersects_id(x[gone] + d[r[gone]] * 1e-4, d[r[gone]], multiple_hits=False, return_locations=True)
        tri, r, x = np.r_[tri[~gone], tri2], np.r_[r[~gone], r[gone][r2]], np.r_[x[~gone], x2]
    b = trimesh.triangles.points_to_barycentric(v[t[tri]], x)
    u = at(tri, x)
    N = (n[t[tri]] * b[..., None]).sum(1)
    N /= np.linalg.norm(N, axis=1, keepdims=True)
    col, mk = look(C, u), look(M, u)
    L = np.array(light) / np.linalg.norm(light)
    lit = .35 + .75 * np.clip(N @ L, 0, 1)
    h = L - d[r]
    h /= np.linalg.norm(h, axis=1, keepdims=True)
    out = col * lit[:, None] + mk[:, 2:] * col * 1.2 * (np.clip((N * h).sum(1), 0, 1) ** 24)[:, None]
    out = out * (1 - mk[:, :1]) + np.array(team) * col.max(1, keepdims=True) * 1.1 * mk[:, :1] + col * mk[:, 1:2] * .5
    im = np.full((size * k * size * k, 3), .16, np.float32)
    im[r] = out
    return cv2.resize(np.clip(im.reshape(size * k, size * k, 3), 0, 1), (size, size), interpolation=cv2.INTER_AREA)


def sheet(path, v, t, uv, n, C, M, pic, kind):
    """The picture, the model from the same place, from the game's camera, turned, from behind, and as small as it is played."""
    c = (v.min(0) + v.max(0)) / 2
    w, size = v - c, 480
    r = np.linalg.norm(np.ptp(w, axis=0)) / 2
    view = lambda up, turn, s=size: draw(w, t, uv, n, C, M, Camera([up, turn, 6, s * .48 / r, s / 2, s / 2]), s)
    rows = [cv2.resize(pic[0] * pic[1][..., None] + .16 * (1 - pic[1][..., None]), (size, size), interpolation=cv2.INTER_AREA)] if pic else []
    if pic:
        rows.append(view(pic[2].v[0], pic[2].v[1]))
    rows += [view(62, 0), view(62, 115), view(35, 200)]
    px = {"building": 210, "vehicle": 100, "character": 64, "prop": 70, "nature": 90}[kind]
    small = np.full((size, size, 3), .16, np.float32)
    for i, a in enumerate((0, 60, 130, 220)):
        s = view(62, a, px)
        yy, xx = 20 + (i // 2) * (px + 10), 20 + (i % 2) * (px + 10)
        small[yy:yy + px, xx:xx + px] = s
    rows.append(small)
    while len(rows) < 6:
        rows.append(np.zeros((size, size, 3), np.float32))
    im = np.vstack([np.hstack(rows[:3]), np.hstack(rows[3:6])])
    os.makedirs(os.path.dirname(path), exist_ok=True)
    Image.fromarray((np.clip(im, 0, 1) * 255).astype(np.uint8)).save(path, quality=88)


if __name__ == "__main__":
    a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    a.add_argument("ids", nargs="+")
    a.add_argument("--raw", default=os.path.join(ROOT, ".graveyard", "3d", "out"))
    a.add_argument("--check")
    a = a.parse_args()
    items = {i["id"]: i for i in json.load(open(os.path.join(ROOT, "art", "set.json")))["items"]}
    for id in a.ids:
        if id not in items:
            sys.exit(f"{id} is not in art/set.json")
        finish(items[id], a.raw, a.check)
