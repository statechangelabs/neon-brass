"""Builds the iron of the Neon Mast from the sheet of its parts: four ribs, the pedestal, the cap, a ring. The glass between them
and what burns in it are drawn by the game (game/render/foundry/tube.gdshader), because they show who holds the mast.

    python art/mast.py [--check=<folder>]

Reads art/sources/mast.webp and writes game/assets/models/foundry/mast.glb with _color and _mask. All sizes are tiles.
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

HIGH = 2.62                     # to the top of the ribs
TUBE = (0.165, 0.46, 2.02)      # radius, foot and head of the glass
# the parts in the drawing: left, top, right, bottom, in pixels of the sheet
RIB, CAP, RING, BASE = (27, 9, 557, 1245), (584, 108, 1126, 579), (613, 653, 1092, 708), (499, 791, 1220, 1225)


def main(check):
    path = os.path.join(M.ROOT, "art", "sources", "mast.webp")
    rgb, a = M.picture(path)
    n = rgb.shape[0]
    rgb = M.spread(rgb, a > .95, 24)
    b = B.Build()
    uv = lambda q: [(x / n, y / n) for x, y in q]

    # a rib: its outline is cut out of two flat faces, and the way round is iron too
    x0, y0, x1, y1 = RIB
    wide, thick = .60, .085
    R = lambda x: .13 + (x1 - x) / (x1 - x0) * wide          # how far from the axis
    Y = lambda y: (y1 - y) / (y1 - y0) * HIGH
    solid = np.zeros((n, n), np.uint8)
    solid[y0:y1, x0:x1] = (a[y0:y1, x0:x1] > .5) * 255
    way = max(cv2.findContours(solid, cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_NONE)[0], key=len)
    way = cv2.approxPolyDP(way, 5.0, True)[:, 0].astype(float)
    if cv2.contourArea(way.astype(np.float32), True) < 0:
        way = way[::-1]
    mid = way.mean(0)
    for k in range(4):
        w = np.pi / 4 + k * np.pi / 2
        out, side = np.array([np.sin(w), 0, np.cos(w)]), np.array([np.cos(w), 0, -np.sin(w)])
        P = lambda x, y, s: out * R(x) + side * s * thick / 2 + np.array([0, Y(y), 0])
        for s in (1, -1):
            q = [(x0, y0), (x0, y1), (x1, y1), (x1, y0)]
            F = [P(*c, s) for c in q]
            flat = np.cross(F[1] - F[0], F[2] - F[0]) @ (side * s) > 0
            b.face(F if flat else F[::-1], uv(q if flat else q[::-1]))
        for i in range(len(way)):
            p, z = way[i], way[(i + 1) % len(way)]
            F = [P(*p, 1), P(*p, -1), P(*z, -1), P(*z, 1)]
            c = (F[0] + F[2]) / 2 - (out * R(mid[0]) + np.array([0, Y(mid[1]), 0]))
            d = z - p
            outward = np.array([d[1], -d[0]])                # to the left of the way round in the picture
            nn = out * -outward[0] / (x1 - x0) * wide + np.array([0, -outward[1] / (y1 - y0) * HIGH, 0])
            if cv2.pointPolygonTest(way.astype(np.float32), tuple(((p + z) / 2 + outward / max(np.linalg.norm(outward), 1e-6) * 3).tolist()), False) > 0:
                nn = -nn
            # its pixels are the ones beside the edge, a strip of the girder's face
            inn = lambda q_, s_: q_ + (mid * 0 + -nn_px * (6 + 26 * s_))
            nn_px = outward / max(np.linalg.norm(outward), 1e-6)
            if cv2.pointPolygonTest(way.astype(np.float32), tuple(((p + z) / 2 + nn_px * 3).tolist()), False) > 0:
                nn_px = -nn_px
            T = [inn(p, 0), inn(p, 1), inn(z, 1), inn(z, 0)]
            if np.cross(F[1] - F[0], F[2] - F[0]) @ nn < 0:
                F, T = F[::-1], T[::-1]
            b.face(F, uv(T), [.9] * 4)
            del c

    def lathe(box, cx, profile, scale, foot, cap_top=True, cut=20, twist=0.0):
        """A round part: `profile` is a list of (y in the sheet, half width in the sheet); its front shows the drawing, its back the same."""
        ang = np.linspace(0, 2 * np.pi, cut + 1) + twist
        at = lambda y, r, w: np.array([np.sin(w) * r * scale, foot + (box[3] - y) * scale, np.cos(w) * r * scale])
        tx = lambda y, r, w: (cx + np.sin(w) * r * .97, y)
        for (ya, ra), (yb, rb) in zip(profile[:-1], profile[1:]):          # from above downward
            for w0, w1 in zip(ang[:-1], ang[1:]):
                F = [at(ya, ra, w0), at(yb, rb, w0), at(yb, rb, w1), at(ya, ra, w1)]
                T = [tx(ya, ra, w0), tx(yb, rb, w0), tx(yb, rb, w1), tx(ya, ra, w1)]
                if abs(yb - ya) < 6:                          # a flat step: a narrow band of the wall under it
                    T = [tx(yb + 3, rb, w0), tx(yb + 12, rb, w0), tx(yb + 12, rb, w1), tx(yb + 3, rb, w1)]
                b.face(F, uv(T))
        if cap_top:
            y, r = profile[0]
            for w0, w1 in zip(ang[:-1], ang[1:]):
                b.face([at(y, r, w0), at(y, r, w1), at(y, 0, 0)][::1], uv([tx(y + 6, r, w0), tx(y + 6, r, w1), (cx, y + 14)]))

    s = .50 / 355
    lathe(BASE, 859, [(836, 158), (838, 188), (890, 192), (892, 210), (918, 212), (922, 182), (985, 184), (1000, 176), (1080, 180), (1104, 206), (1160, 212), (1168, 300), (1174, 340), (1216, 345)], s, 0.0)
    c = .235 / 165
    top = TUBE[2] - (579 - 577) * c
    lathe(CAP, 855, [(238, 24), (262, 44), (316, 56), (330, 44), (376, 58), (420, 124), (424, 134), (486, 140), (490, 158), (514, 158), (520, 100), (545, 96), (550, 78), (577, 76)], c, top)
    for w in range(4):                                        # insulators round the cap
        k = w * np.pi / 2
        ang = np.linspace(0, 2 * np.pi, 9)
        prof = [(152, 7), (182, 9), (186, 17), (204, 17), (208, 30), (280, 30), (284, 38), (306, 38), (384, 34)]
        o = np.array([np.sin(k) * 108 * c, top, np.cos(k) * 108 * c])
        at = lambda y, r, q: o + np.array([np.sin(q) * r * c, (579 - y) * c, np.cos(q) * r * c])
        for (ya, ra), (yb, rb) in zip(prof[:-1], prof[1:]):
            for q0, q1 in zip(ang[:-1], ang[1:]):
                b.face([at(ya, ra, q0), at(yb, rb, q0), at(yb, rb, q1), at(ya, ra, q1)], uv([(748 + np.sin(q) * r * .95, y) for y, r, q in ((ya, ra, q0), (yb, rb, q0), (yb, rb, q1), (ya, ra, q1))]))
    # the ring round the middle of the glass
    r, h, ang = TUBE[0] + .022, .052, np.linspace(0, 2 * np.pi, 21)
    m = (TUBE[1] + TUBE[2]) / 2
    for w0, w1 in zip(ang[:-1], ang[1:]):
        p = lambda w, y, rr=r: np.array([np.sin(w) * rr, m + y, np.cos(w) * rr])
        u = lambda w: 852 + np.sin(w) * 225
        b.face([p(w0, h / 2), p(w0, -h / 2), p(w1, -h / 2), p(w1, h / 2)], uv([(u(w0), 674), (u(w0), 700), (u(w1), 700), (u(w1), 674)]))
        b.face([p(w0, h / 2, r - .03), p(w0, h / 2), p(w1, h / 2), p(w1, h / 2, r - .03)], uv([(u(w0), 676), (u(w0), 682), (u(w1), 682), (u(w1), 676)]))

    V = {k: [np.concatenate(q) for q in p] for k, p in b.parts.items()}
    v, nn, u, c_, t = V["Body"]
    size = 1024
    C = cv2.resize(rgb, (size, size), interpolation=cv2.INTER_AREA)
    A = cv2.resize(a, (size, size), interpolation=cv2.INTER_AREA)
    Mk = M.marks(C, warm=False)
    Mk[..., :2] = 0                                           # nothing on it belongs to a side and nothing glows
    b8 = lambda im: (np.clip(im, 0, 1) * 255 + .5).astype(np.uint8)
    Image.fromarray(b8(np.dstack([C, A]))).save(os.path.join(M.OUT, "mast_color.webp"), quality=90, method=6)
    Image.fromarray(b8(M.half(Mk))).save(os.path.join(M.OUT, "mast_mask.webp"), quality=90, method=6)
    B.write(os.path.join(M.OUT, "mast.glb"), V, b.pivot)
    span = np.ptp(v, axis=0)
    M.note("mast", dict(size=np.round(span, 4).tolist(), triangles=int(len(t)), cut=True, tube=list(TUBE), parts={}))
    print("mast:", len(t), "triangles,", np.round(span, 2))
    if check:
        k = (v.min(0) + v.max(0)) / 2
        Image.fromarray(b8(np.hstack([M.draw(v - k, t, u, nn, C, Mk, M.Camera([e, turn, 6, 600 * .36, 300, 300]), 600, A=A) for e, turn in ((60, 0), (30, 20), (5, 45))]))).save(os.path.join(check, "mast.jpg"), quality=90)


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--check")
    main(p.parse_args().check)
