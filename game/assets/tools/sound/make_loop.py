#!/usr/bin/env python3
"""A bed that runs round and round (rain) from a recording that does not close: its end is laid over its beginning.

  uv run --with numpy --with scipy --with soundfile game/assets/tools/sound/make_loop.py <raw file> <out.ogg> [--lufs=-22] [--over=3]

The first and last tenth of a second, where a recording fades, are cut off. The last `over` seconds are blended into the first
ones with equal power, so the file gets that much shorter and has no seam. Slow swells are evened out, and the whole is
brought to `lufs` over its length (K-weighted). Prints what measure.py --loop would complain about.
"""
import json, os, sys
import numpy as np
import soundfile as sf
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import measure as m


def whole(x):
    """Loudness over the whole length."""
    return -0.691 + 10 * np.log10((m.k_weight(x) ** 2).sum(axis=1).mean())


def even(x, seconds=1.0):
    """Take out swells slower than `seconds`; what is faster, the drops, stays."""
    e = np.sqrt((x ** 2).mean(axis=1))
    n = int(m.SR * seconds)
    pad = np.concatenate([e[-n:], e, e[:n]])
    slow = np.sqrt(np.convolve(pad ** 2, np.hanning(n) / np.hanning(n).sum(), "same"))[n:-n]
    return x * (np.median(slow) / np.maximum(slow, 1e-6))[:, None]


def loop(x, over):
    cut, n = m.SR // 10, int(m.SR * over)
    x = x[cut:-cut]
    t = np.linspace(0, np.pi / 2, n)[:, None]
    return np.vstack([x[-n:] * np.cos(t) + x[:n] * np.sin(t), x[n:-n]])


if __name__ == "__main__":
    opt = dict(a[2:].split("=") for a in sys.argv[1:] if a.startswith("--"))
    raw, out = [a for a in sys.argv[1:] if not a.startswith("--")]
    y = even(loop(m.load(raw), float(opt.get("over", 3))))
    y *= 10 ** ((float(opt.get("lufs", -22)) - whole(y)) / 20)
    if np.abs(y).max() > 0.9:
        sys.exit("too loud: peak %.2f" % np.abs(y).max())
    sf.write(out, y, m.SR, format="OGG", subtype="VORBIS")
    z = m.load(out)
    step = np.abs(np.diff(np.vstack([z, z[:1]]), axis=0)).max(axis=1)
    e = np.array([whole(np.vstack([z, z])[i:i + m.SR // 2]) for i in range(0, len(z), m.SR // 4)])
    print(json.dumps({"file": out, "seconds": round(len(z) / m.SR, 2), "lufs": round(whole(z), 1), "peak_db": round(m.db(np.abs(z).max()), 1),
                      "seam_against_usual_step": round(float(step[-1] / np.percentile(step, 99)), 2), "loudest_minus_quietest_half_second_db": round(float(e.max() - e.min()), 1),
                      "bytes": os.path.getsize(out)}))
