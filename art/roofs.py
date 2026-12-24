"""Measures how high each building stands at every place of its footprint, for the picture of its fall.

    python art/roofs.py [folder of models]

Writes "roof" into models.json: 14 by 14 places from the back left to the front right, one sign each, 0 to z for 0 to 1
of the model's height, and "eaves": the height, as a share, under which most of the building lies. The heap of rubble
inside a broken house (game/render/foundry/ruin.gdshader) stays below that roof wherever the roof still stands.
"""
import json
import struct
import sys

import numpy as np

SIGNS = "0123456789abcdefghijklmnopqrstuvwxyz"
N = 14
TYPES = {5120: np.int8, 5121: np.uint8, 5122: np.int16, 5123: np.uint16, 5125: np.uint32, 5126: np.float32}
WIDTH = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}


def triangles(path):
    """All triangles of a .glb in its own space, as an array of n by 3 by 3."""
    raw = open(path, "rb").read()
    size = struct.unpack("<I", raw[12:16])[0]
    doc = json.loads(raw[20:20 + size])
    data = raw[20 + size + 8:]

    def read(i):
        a = doc["accessors"][i]
        v = doc["bufferViews"][a["bufferView"]]
        kind, wide = TYPES[a["componentType"]], WIDTH[a["type"]]
        at = v.get("byteOffset", 0) + a.get("byteOffset", 0)
        step = v.get("byteStride", 0) or np.dtype(kind).itemsize * wide
        rows = np.lib.stride_tricks.as_strided(np.frombuffer(data, np.uint8, offset=at), (a["count"], np.dtype(kind).itemsize * wide), (step, 1))
        return np.ascontiguousarray(rows).view(kind).reshape(a["count"], wide)

    out = []

    def walk(i, above):
        n = doc["nodes"][i]
        m = np.eye(4)
        if "matrix" in n:
            m = np.array(n["matrix"], float).reshape(4, 4).T
        else:
            x, y, z, w = n.get("rotation", [0, 0, 0, 1])
            r = np.array([[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
                          [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
                          [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]])
            m[:3, :3] = r * np.array(n.get("scale", [1, 1, 1]))
            m[:3, 3] = n.get("translation", [0, 0, 0])
        m = above @ m
        if "mesh" in n:
            for p in doc["meshes"][n["mesh"]]["primitives"]:
                v = read(p["attributes"]["POSITION"]).astype(float)
                v = v @ m[:3, :3].T + m[:3, 3]
                k = read(p["indices"]).reshape(-1).astype(int) if "indices" in p else np.arange(len(v))
                out.append(v[k].reshape(-1, 3, 3))
        for c in n.get("children", []):
            walk(c, m)

    for i in doc["scenes"][doc.get("scene", 0)]["nodes"]:
        walk(i, np.eye(4))
    return np.concatenate(out)


def roof(path, size):
    """The highest point over each place, sampled finely inside every triangle."""
    t = triangles(path)
    k = np.linspace(0, 1, 14)
    a, b = [g.reshape(-1) for g in np.meshgrid(k, k)]
    keep = a + b <= 1.0001
    a, b = a[keep], b[keep]
    p = (t[:, None, 0] * (1 - a - b)[None, :, None] + t[:, None, 1] * a[None, :, None] + t[:, None, 2] * b[None, :, None]).reshape(-1, 3)
    x = np.clip(((p[:, 0] / size[0] + 0.5) * N).astype(int), 0, N - 1)
    z = np.clip(((p[:, 2] / size[2] + 0.5) * N).astype(int), 0, N - 1)
    h = np.zeros((N, N))
    np.maximum.at(h, (z, x), p[:, 1] / size[1])
    return np.clip(h, 0, 1)


def main():
    folder = sys.argv[1] if len(sys.argv) > 1 else "game/assets/models/foundry/"
    text = open(folder + "models.json").read()
    facts = json.loads(text)
    for name, f in facts.items():
        if not f.get("relief"):
            continue
        h = roof(folder + name + ".glb", f["size"])
        f["eaves"] = round(float(np.percentile(h, 70)), 3)
        # what lies inside must stay under the lowest of its neighbors
        low = np.min([np.roll(np.roll(np.pad(h, 1, mode="edge"), i, 0), j, 1)[1:-1, 1:-1] for i in (-1, 0, 1) for j in (-1, 0, 1)], axis=0)
        f["roof"] = "".join(SIGNS[int(v * 35)] for v in low.reshape(-1))
        print(name, f["size"], "eaves", f["eaves"], "lowest", round(float(low.min()), 2))
    with open(folder + "models.json", "w") as f:      # as art/model.py writes it
        f.write("{\n" + ",\n".join(f"  {json.dumps(k)}: {json.dumps(facts[k])}" for k in sorted(facts)) + "\n}\n")


if __name__ == "__main__":
    main()
