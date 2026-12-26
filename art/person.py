"""Gives a finished figure a skeleton and moves. Used by art/model.py for everything of kind "character".

All source pictures show the same relaxed pose, so the joints sit at about the same places of each picture
(JOINTS, in hundredths of its width and height). The arms differ most: an entry of art/set.json sets its own with "joints".
The clips are worked out here and not recorded: the arms hold a rifle or swing a pick, the legs walk.
A figure looks toward +Z; its right hand is at -X.
"""
import json
import struct

import numpy as np

JOINTS = dict(Head=(50, 16), Chest=(50, 30), Hips=(50, 48), ShoulderR=(35, 26), ElbowR=(25, 40), WristR=(18, 51), TipR=(16, 61),
              ThighR=(42, 53), KneeR=(38, 72), AnkleR=(36, 89))
BONES = [("Hips", None), ("Chest", "Hips"), ("Head", "Chest")] + [(n + s, p + s if p in ("Upper", "Lower", "Thigh", "Shin") else p) for s in "RL"
         for n, p in (("Upper", "Chest"), ("Lower", "Upper"), ("Hand", "Lower"), ("Thigh", "Hips"), ("Shin", "Thigh"), ("Foot", "Shin"))] + [("Gun", "Chest")]
NAMES = [b[0] for b in BONES]
PARENT = [NAMES.index(b[1]) if b[1] else -1 for b in BONES]


def joints(cam, ray, side, own=None):
    """Joint places in space: half way between where a line of sight enters the figure and where it leaves it. An arm hangs free
    before the coat and the pack, so there only what lies within the thickness of an arm counts, and not what the line meets behind."""
    out = {}
    tall = abs(JOINTS["AnkleR"][1] - JOINTS["Head"][1]) * side / 100 / cam.s
    for k, (x, y) in {**JOINTS, **(own or {})}.items():
        d = -cam.back * cam.d + cam.right * (x * side / 100 - cam.cx) / cam.s + cam.up * (cam.cy - y * side / 100) / cam.s
        d /= np.linalg.norm(d)
        at = ray.intersects_location([cam.eye], [d], multiple_hits=True)[0]
        if len(at) == 0:
            raise SystemExit(f"{k} at {x}, {y} lies beside the figure: read its place off the picture and set it with \"joints\" in art/set.json")
        at = at[np.argsort(at @ d)]
        if k in ("ElbowR", "WristR", "TipR"):
            at = at[(at - at[0]) @ d < .17 * tall]
        out[k] = (at[0] + at[-1]) / 2
    z = (out["ShoulderR"][2] + out["AnkleR"][2]) / 2
    for k in ("Head", "Chest", "Hips"):
        out[k] = np.array([0, out[k][1], z])
    for k in list(out):
        if k.endswith("R"):
            out[k[:-1] + "L"] = out[k] * [-1, 1, 1]
    return out


def rest(J):
    """Where each bone begins."""
    at = dict(Hips=J["Hips"], Chest=J["Hips"] * .55 + J["Chest"] * .45, Head=J["Head"], Gun=J["Chest"])
    for s in "RL":
        at.update({"Upper" + s: J["Shoulder" + s], "Lower" + s: J["Elbow" + s], "Hand" + s: J["Wrist" + s], "Thigh" + s: J["Thigh" + s], "Shin" + s: J["Knee" + s], "Foot" + s: J["Ankle" + s]})
    return np.array([at[n] for n in NAMES])


def weights(v, J):
    """How much each corner follows each bone: up to four bones, by distance to the limb it lies on."""
    H = J["Head"][1] - J["AnkleR"][1]
    seg = {"Hips": (J["Hips"], J["Hips"] * .55 + J["Chest"] * .45, .16), "Chest": (J["Hips"] * .4 + J["Chest"] * .6, J["Head"] - [0, .03 * H, 0], .19), "Head": (J["Head"] + [0, .04 * H, 0], J["Head"] + [0, .15 * H, 0], .11)}
    for s in "RL":
        seg.update({"Upper" + s: (J["Shoulder" + s], J["Elbow" + s], .075), "Lower" + s: (J["Elbow" + s], J["Wrist" + s], .065), "Hand" + s: (J["Wrist" + s], J["Tip" + s], .06),
                    "Thigh" + s: (J["Thigh" + s], J["Knee" + s], .10), "Shin" + s: (J["Knee" + s], J["Ankle" + s], .085), "Foot" + s: (J["Ankle" + s], J["Ankle" + s] + [0, -.06 * H, .09 * H], .08)})
    W = np.zeros((len(v), len(NAMES)))
    for n, (a, b, r) in seg.items():
        d = b - a
        t = np.clip(((v - a) @ d) / (d @ d), 0, 1)
        W[:, NAMES.index(n)] = (np.linalg.norm(v - a - t[:, None] * d, axis=1) / (r * H) + .05) ** -7.0
    x, y, z = v.T
    chest, hips = NAMES.index("Chest"), NAMES.index("Hips")
    arm = [NAMES.index(n + s) for n in ("Upper", "Lower", "Hand") for s in "RL"]
    behind = (z < J["Chest"][2] - .11 * H) & (y > J["Hips"][1]) & (np.abs(x) < abs(J["ElbowR"][0]))      # the pack sits firm on the back
    W[behind] = 0
    W[behind, chest] = 1
    W[np.ix_(np.nonzero(y < J["Hips"][1])[0][np.abs(x[y < J["Hips"][1]]) < abs(J["ThighR"][0]) * 1.9], arm)] = 0
    # a coat hangs from the hips and is only pushed by the legs
    W /= W.sum(1, keepdims=True)
    legs = [NAMES.index(n + s) for n in ("Thigh", "Shin") for s in "RL"]
    knee = J["KneeR"][1]
    for s in "RL":
        a, b = J["Thigh" + s], J["Ankle" + s]
        d = b - a
        t = np.clip(((v - a) @ d) / (d @ d), 0, 1)
        off = np.linalg.norm(v - a - t[:, None] * d, axis=1) / (.085 * H)
        cloth = np.clip((off - 1) / .5, 0, 1) * (y < J["Hips"][1]) * (y > knee - .10 * H) * (x * a[0] > 0)
        th, sh = NAMES.index("Thigh" + s), NAMES.index("Shin" + s)
        W[:, th] += W[:, sh] * cloth
        W[:, sh] *= 1 - cloth
        W[:, hips] += W[:, th] * cloth * .45
        W[:, th] *= 1 - cloth * .45
    top = np.argsort(-W, 1)[:, :4]
    w = np.take_along_axis(W, top, 1)
    return top.astype(np.uint8), (w / w.sum(1, keepdims=True)).astype(np.float32)


# --- moving -----------------------------------------------------------------------------------------
def rot(axis, deg):
    a = np.radians(deg)
    x = np.asarray(axis, float) / np.linalg.norm(axis)
    K = np.array([[0, -x[2], x[1]], [x[2], 0, -x[0]], [-x[1], x[0], 0]])
    return np.eye(3) + np.sin(a) * K + (1 - np.cos(a)) * K @ K


X, Y, Z = np.eye(3)


def turn(a, b):
    """The shortest turn that brings direction a to direction b."""
    a, b = a / np.linalg.norm(a), b / np.linalg.norm(b)
    v, c = np.cross(a, b), a @ b
    if np.linalg.norm(v) < 1e-6:
        return np.eye(3)
    return rot(v, np.degrees(np.arctan2(np.linalg.norm(v), c)))


def reach(s, t, l1, l2, pole):
    """Where the elbow goes when the hand reaches t."""
    d = t - s
    n = min(np.linalg.norm(d), (l1 + l2) * .995)
    d = d / np.linalg.norm(d)
    a = np.clip((l1 * l1 + n * n - l2 * l2) / (2 * l1 * n), -1, 1)
    p = pole - (pole @ d) * d
    p /= np.linalg.norm(p)
    return s + d * l1 * a + p * l1 * np.sqrt(1 - a * a), s + d * n


class Pose:
    """One moment: turns of the trunk and head, the feet's angles, and what the hands hold."""

    def __init__(self, J, R0):
        self.J, self.R0 = J, R0
        self.G = {n: np.eye(3) for n in NAMES}
        self.lift = np.zeros(3)
        self.at = {}

    def build(self, hips=np.eye(3), chest=np.eye(3), head=np.eye(3), legs=((0, 0), (0, 0)), lift=0.0, spread=0.0):
        r = dict(zip(NAMES, self.R0))
        G, at = self.G, self.at
        G["Hips"], G["Chest"], G["Head"] = hips, hips @ chest, hips @ chest @ head
        at["Hips"] = r["Hips"] + [0, lift, 0]
        at["Chest"] = at["Hips"] + G["Hips"] @ (r["Chest"] - r["Hips"])
        at["Head"] = at["Chest"] + G["Chest"] @ (r["Head"] - r["Chest"])
        for s, (thigh, knee) in zip("RL", legs):
            side = -1 if s == "R" else 1
            straight = turn(r["Shin" + s] - r["Thigh" + s], np.array([side * .10, -1, 0]))      # from the wide stance to feet under the body
            G["Thigh" + s] = rot(Y, hips_yaw(hips)) @ rot(Z, side * spread) @ rot(X, -thigh) @ straight
            G["Shin" + s] = rot(Y, hips_yaw(hips)) @ rot(X, -thigh + knee) @ straight
            G["Foot" + s] = rot(Y, hips_yaw(hips)) @ rot(X, np.clip(-thigh + knee, -20, 40) * .5)
            at["Upper" + s] = at["Chest"] + G["Chest"] @ (r["Upper" + s] - r["Chest"])
        self.lift = np.array([0, lift, 0])
        return self

    def hold(self, right, left, poles=((-.5, -1, -.2), (.6, -1, .1))):
        """Puts both hands where they are wanted, in space."""
        r = dict(zip(NAMES, self.R0))
        for s, t, pole in zip("RL", (right, left), poles):
            a, b, c = r["Upper" + s], r["Lower" + s], r["Hand" + s]
            e, w = reach(self.at["Upper" + s], np.asarray(t, float), np.linalg.norm(b - a), np.linalg.norm(c - b), np.asarray(pole, float))
            self.G["Upper" + s] = turn(b - a, e - self.at["Upper" + s])
            self.G["Lower" + s] = turn(c - b, w - e)
            self.G["Hand" + s] = self.G["Lower" + s]
        return self

    def local(self):
        out = []
        for i, n in enumerate(NAMES):
            g = self.G[n]
            out.append(g if PARENT[i] < 0 else self.G[NAMES[PARENT[i]]].T @ g)
        return out


def hips_yaw(R):
    return np.degrees(np.arctan2(R[0, 2], R[2, 2]))


def clips(J, R0, armed):
    """{name: (seconds, [Pose])}. The gun is a bone of its own that the hands follow."""
    H = J["Head"][1] - J["AnkleR"][1]
    r = dict(zip(NAMES, R0))
    out = {}

    def gun(p, at, aim, up=Y):
        """Lays the gun (its grip at `at`, muzzle along `aim`) and closes the hands around it."""
        z = aim / np.linalg.norm(aim)
        x = np.cross(up, z)
        x /= np.linalg.norm(x)
        R = np.stack([x, np.cross(z, x), z], 1)
        p.G["Gun"], p.at["Gun"] = R, at
        return p.hold(at + z * .0 * H - R[:, 1] * .02 * H, at + z * .26 * H - R[:, 1] * .015 * H)

    def carried(p, sway=0.0, dip=0.0):      # across the body, muzzle low to the left
        c = p.at["Chest"] + p.G["Chest"] @ np.array([-.13 * H, .06 * H + dip, .17 * H])
        return gun(p, c, p.G["Chest"] @ np.array([.42 + sway, -.30, .85]))

    def aimed(p, kick=0.0):
        c = p.at["Chest"] + p.G["Chest"] @ np.array([-.12 * H, .20 * H + kick * .02 * H, (.13 - kick * .05) * H])
        return gun(p, c, np.array([0, .02 + kick * .10, 1.0]))

    def free(p, swing):                      # empty hands beside the body
        a = p.at
        return p.hold(a["UpperR"] + np.array([-.07, -.36, .06 + swing]) * H, a["UpperL"] + np.array([.07, -.36, .06 - swing]) * H, ((-.3, 0, -1), (.3, 0, -1)))
    n = 24
    out["idle"] = (2.4, [])
    for i in range(n):
        a = 2 * np.pi * i / n
        p = Pose(J, R0).build(chest=rot(X, 4 + 1.8 * np.sin(a)), head=rot(Y, 9 * np.sin(a)) @ rot(X, -3), legs=((6, 6), (-6, 4)), lift=-.012 * H + .006 * H * np.sin(a), spread=5)
        out["idle"][1].append(carried(p, dip=.006 * H * np.sin(a)) if armed else free(p, .01 * np.sin(a)))
    out["walk"] = (.8, [])
    A = 27
    for i in range(n):
        a = 2 * np.pi * i / n
        leg = lambda f: (A * np.sin(f) + 4, 10 + 46 * max(0.0, np.cos(f + .35)) ** 1.5)
        p = Pose(J, R0).build(hips=rot(Y, 7 * np.sin(a)) @ rot(Z, 3 * np.cos(a)), chest=rot(Y, -13 * np.sin(a)) @ rot(X, 9), head=rot(Y, 6 * np.sin(a)) @ rot(X, -7),
                              legs=(leg(a + np.pi), leg(a)), lift=(-.045 + .028 * np.cos(2 * a)) * H)
        out["walk"][1].append(carried(p, .05 * np.sin(a), .012 * H * np.cos(2 * a)) if armed else free(p, .16 * np.sin(a)))
    if armed:
        out["shoot"] = (.42, [])
        for i in range(12):
            t = i / 11
            k = np.exp(-t * 6) * (1 - np.exp(-t * 60))
            p = Pose(J, R0).build(hips=rot(Y, -14), chest=rot(Y, 8) @ rot(X, 8 - 9 * k), head=rot(Y, 6) @ rot(X, -4), legs=((-16, 10), (20, 22)), lift=-.03 * H, spread=6)
            out["shoot"][1].append(aimed(p, k))
    else:
        out["work"] = (1.0, [])
        for i in range(n):
            t = i / n
            up = .5 - .5 * np.cos(2 * np.pi * min(1.0, t / .62)) if t < .31 else (1 - ((t - .31) / .17) ** 2 if t < .48 else 0)
            b = 34 - 42 * up
            p = Pose(J, R0).build(hips=rot(X, b * .35), chest=rot(X, b * .65), head=rot(X, -b * .4), legs=((14, 26), (-10, 16)), lift=(-.06 + .03 * up) * H, spread=7)
            f = p.at["Chest"] + np.array([0, (-.12 + .52 * up) * H, (.30 - .10 * up) * H])
            aim = np.array([.05, -.75 + 1.65 * up, .8])
            out["work"][1].append(gun(p, f + [-.05 * H, 0, 0], aim / np.linalg.norm(aim)))
    stride = 4 * (r["ThighR"][1] - r["FootR"][1]) * np.sin(np.radians(A)) * .92
    return out, float(stride)


def quat(R):
    m = R.T
    t = np.trace(m)
    if t > 0:
        s = np.sqrt(t + 1) * 2
        q = [(m[1, 2] - m[2, 1]) / s, (m[2, 0] - m[0, 2]) / s, (m[0, 1] - m[1, 0]) / s, s / 4]
    else:
        i = int(np.argmax(np.diag(m)))
        j, k = (i + 1) % 3, (i + 2) % 3
        s = np.sqrt(max(1e-12, 1 + m[i, i] - m[j, j] - m[k, k])) * 2
        q = [0, 0, 0, (m[j, k] - m[k, j]) / s]
        q[i], q[j], q[k] = s / 4, (m[i, j] + m[j, i]) / s, (m[i, k] + m[k, i]) / s
    q = np.array(q)
    return q / np.linalg.norm(q)


def pose_mesh(p, R0, v, n, idx, w):
    """Corner places and normals of one Pose, to look at it without a game engine."""
    out, on = np.zeros_like(v), np.zeros_like(n)
    at = places(p, R0)
    for k in range(4):
        for b in np.unique(idx[:, k]):
            z = idx[:, k] == b
            G = p.G[NAMES[b]]
            out[z] += w[z, k:k + 1] * ((v[z] - R0[b]) @ G.T + at[b])
            on[z] += w[z, k:k + 1] * (n[z] @ G.T)
    return out, on / np.maximum(np.linalg.norm(on, axis=1, keepdims=True), 1e-9)


def places(p, R0):
    at = []
    for i, name in enumerate(NAMES):
        if PARENT[i] < 0:
            at.append(R0[i] + p.lift)
        elif name == "Gun" and "Gun" in p.at:
            at.append(np.asarray(p.at["Gun"], float))
        else:
            j = PARENT[i]
            at.append(at[j] + p.G[NAMES[j]] @ (R0[i] - R0[j]))
    return np.array(at)


def write(path, v, n, uv, t, J, moves):
    """A figure with skeleton and clips as one .glb."""
    R0 = rest(J)
    idx, w = weights(v, J)
    blob, views, acc = bytearray(), [], []

    def put(x, kind, target=None):
        x = np.ascontiguousarray(x)
        while len(blob) % 4:
            blob.append(0)
        views.append(dict(buffer=0, byteOffset=len(blob), byteLength=x.nbytes, **({"target": target} if target else {})))
        blob.extend(x.tobytes())
        c = {"f": 5126, "I": 5125, "B": 5121}[x.dtype.char]
        a = dict(bufferView=len(views) - 1, componentType=c, count=len(x), type=kind)
        if kind in ("VEC3", "SCALAR") and c == 5126:
            y = x.reshape(len(x), -1)
            a.update(min=y.min(0).tolist(), max=y.max(0).tolist())
        acc.append(a)
        return len(acc) - 1
    f = lambda x: np.asarray(x, np.float32)
    prim = dict(attributes=dict(POSITION=put(f(v), "VEC3", 34962), NORMAL=put(f(n), "VEC3", 34962), TEXCOORD_0=put(f(uv), "VEC2", 34962),
                                JOINTS_0=put(idx, "VEC4", 34962), WEIGHTS_0=put(f(w), "VEC4", 34962)), indices=put(t.astype(np.uint32).ravel(), "SCALAR", 34963), material=0)
    bind = np.tile(np.eye(4), (len(NAMES), 1, 1))
    bind[:, :3, 3] = -R0
    nodes = [dict(name=b, translation=(R0[i] - (R0[PARENT[i]] if PARENT[i] >= 0 else 0)).tolist(), children=[j for j in range(len(NAMES)) if PARENT[j] == i]) for i, b in enumerate(NAMES)]
    for x in nodes:
        if not x["children"]:
            del x["children"]
    k = len(nodes)
    nodes += [dict(name="Body", mesh=0, skin=0), dict(name="Figure", children=[0, k])]
    anims = []
    for name, (secs, poses) in moves.items():
        loop = name != "shoot"
        P = poses + [poses[0]] if loop else poses
        times = put(f(np.linspace(0, secs, len(P))), "SCALAR")
        ch, sm = [], []
        for i in range(len(NAMES)):
            q = np.array([quat(p.local()[i]) for p in P])
            for a in range(1, len(q)):
                if q[a] @ q[a - 1] < 0:
                    q[a] = -q[a]
            sm.append(dict(input=times, output=put(f(q), "VEC4")))
            ch.append(dict(sampler=len(sm) - 1, target=dict(node=i, path="rotation")))
        g = NAMES.index("Gun")
        for i in (0, g):
            x = []
            for p in P:
                at = places(p, R0)
                x.append(at[0] if i == 0 else p.G["Chest"].T @ (at[g] - at[NAMES.index("Chest")]))
            sm.append(dict(input=times, output=put(f(x), "VEC3")))
            ch.append(dict(sampler=len(sm) - 1, target=dict(node=i, path="translation")))
        anims.append(dict(name=name, channels=ch, samplers=sm))
    j = dict(asset=dict(version="2.0", generator="art/person.py"), scene=0, scenes=[dict(nodes=[k + 1])], nodes=nodes, meshes=[dict(name="Body", primitives=[prim])],
             materials=[dict(name="foundry", pbrMetallicRoughness=dict(metallicFactor=0))], skins=[dict(joints=list(range(len(NAMES))), skeleton=0, inverseBindMatrices=put(f(bind.transpose(0, 2, 1)).reshape(-1, 16), "MAT4"))],
             animations=anims, accessors=acc, bufferViews=views, buffers=[dict(byteLength=len(blob))])
    while len(blob) % 4:
        blob.append(0)
    head = json.dumps(j, separators=(",", ":")).encode()
    head += b" " * (-len(head) % 4)
    with open(path, "wb") as o:
        o.write(struct.pack("<4sII", b"glTF", 2, 28 + len(head) + len(blob)) + struct.pack("<I4s", len(head), b"JSON") + head + struct.pack("<I4s", len(blob), b"BIN\0") + bytes(blob))
