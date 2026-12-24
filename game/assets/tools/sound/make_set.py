#!/usr/bin/env python3
"""Cut the generated recordings into takes and bring them to one loudness (docs/sound.md).

  uv run --with numpy --with scipy --with soundfile game/assets/tools/sound/make_set.py <folder with the raw WAVs> [name ...]

Each raw file holds several takes of one event with silence between them (PROMPTS.md). recipe.json says, per sound, how long a
take may last, whether it stays stereo, and which takes of which recordings to use (all of the one with its name, if not said). Every take starts 2 ms before its attack, ends in a fade, and has
the same loudness (loudest 0.2 s, K-weighted) as every other file of the set, so that the levels in ui/sound_set.json mean
something. "under" lays the low end of a second recording under the first. Only cutting, layering, fades, filters, level and a peak limiter:
nothing is synthesised.
"""
import json, os, sys
from pathlib import Path
import numpy as np
import soundfile as sf
from scipy.ndimage import maximum_filter1d, uniform_filter1d
from scipy.signal import butter, sosfilt

HERE = Path(__file__).parent
sys.path.insert(0, str(HERE))
import measure as m

OUT = Path(os.environ.get("SOUND_OUT", HERE.parents[1] / "audio/sfx/neon_brass_generated"))
SR = m.SR
LOUD = -16.0
CEIL = 10 ** (-1.5 / 20)


def takes(x, gap_s):
    """(start, end) of each take: runs of sound above -45 dB of the file's peak, with at least gap_s of quiet between them."""
    env = maximum_filter1d(np.abs(x).max(axis=1), int(0.005 * SR))
    on = np.nonzero(env > env.max() * 10 ** (-45 / 20))[0]
    cuts = np.nonzero(np.diff(on) > gap_s * SR)[0]
    return [(int(a), int(b)) for a, b in zip(np.r_[on[0], on[cuts + 1]], np.r_[on[cuts], on[-1]])]


def attack(x):
    """Where the hit itself begins: the first sample within 26 dB of the take's peak."""
    env = np.abs(x).max(axis=1)
    return int(np.nonzero(env > env.max() * 10 ** (-26 / 20))[0][0])


def limit(x):
    """Look-ahead peak limiter, 3 ms."""
    n = int(0.003 * SR) | 1
    need = np.minimum(1.0, CEIL / np.maximum(maximum_filter1d(np.abs(x).max(axis=1), 2 * n), 1e-9))
    return x * uniform_filter1d(need, n)[:, None], -m.db(need.min())


def layer(x, raw, u, i):
    """Lay the low end of another recording's take under this one, both attacks together."""
    y = m.load(str(next(raw.rglob(u["raw"] + ".wav"))))
    a, b = takes(y, 0.25)[u["use"][i % len(u["use"])]]
    y = sosfilt(butter(3, u["high_cut_hz"], "lp", fs=SR, output="sos"), y[max(0, a - 480):b + 480], axis=0)
    y *= 10 ** ((m.loudness(x) + u["db"] - m.loudness(y)) / 20)
    a = attack(x)
    y = y[attack(y):]
    out = np.zeros((max(len(x), a + len(y)), 2))
    out[:len(x)] += x
    out[a:a + len(y)] += y
    return out


def close_loop(x, r):
    """A bed that runs round: the last `cross_s` seconds are blended into the first, so that the end leads into the start."""
    x = sosfilt(butter(2, r.get("low_cut_hz", 35), "hp", fs=SR, output="sos"), x, axis=0)[int(0.25 * SR):-int(0.1 * SR)]
    if "high_cut_hz" in r:
        x = sosfilt(butter(2, r["high_cut_hz"], "lp", fs=SR, output="sos"), x, axis=0)
    n = int(r.get("cross_s", 0.8) * SR)
    t = np.linspace(0, np.pi / 2, n)[:, None]
    y = x[:-n].copy()
    y[:n] = x[:n] * np.sin(t) + x[-n:] * np.cos(t)
    for _ in range(3):
        y, cut = limit(y * 10 ** ((LOUD - m.loudness(y)) / 20))
    return y, cut


def one(x, r):
    x = sosfilt(butter(2, r.get("low_cut_hz", 35), "hp", fs=SR, output="sos"), x, axis=0)
    a = max(0, attack(x) - int(0.002 * SR))
    x = x[a:a + int(r["max_s"] * SR)]
    if not r.get("stereo"):
        x = np.repeat(x.mean(axis=1, keepdims=True), 2, axis=1)
    if "high_cut_hz" in r:
        x = sosfilt(butter(2, r["high_cut_hz"], "lp", fs=SR, output="sos"), x, axis=0)
    if "speed" in r:
        pos = np.arange(0, len(x) - 1, r["speed"])
        x = np.stack([np.interp(pos, np.arange(len(x)), x[:, c]) for c in (0, 1)], axis=1)
    if "rise_s" in r:
        n = int(r["rise_s"] * SR)
        x[:n] *= (0.5 - 0.5 * np.cos(np.linspace(0, np.pi, n)))[:, None]
    f = min(int(r.get("fade_s", 0.12) * SR), len(x) // 2)
    x[-f:] *= (np.cos(np.linspace(0, np.pi, f)) * 0.5 + 0.5)[:, None]
    x[:48] *= np.linspace(0, 1, 48)[:, None]
    for _ in range(3):      # the limiter takes a little loudness away: give it back
        x = x * 10 ** ((LOUD - m.loudness(x)) / 20)
        x, cut = limit(x)
    return x, cut


if __name__ == "__main__":
    raw = Path(sys.argv[1])
    recipe = json.loads(Path(os.environ.get("SOUND_RECIPE", HERE / "recipe.json")).read_text())
    OUT.mkdir(parents=True, exist_ok=True)
    for name, r in recipe.items():
        if len(sys.argv) > 2 and name not in sys.argv[2:]:
            continue
        n = 0
        for src in r.get("from", [{"raw": name}]):
            path = next(raw.rglob(src["raw"] + ".wav"), None)
            if path is None:
                print(json.dumps({"name": name, "error": f"no {src['raw']}.wav"}))
                continue
            x = m.load(str(path))
            if r.get("loop"):
                y, cut = close_loop(x, r)
                sf.write(OUT / f"{name}.ogg", y if r.get("stereo") else y.mean(axis=1), SR, format="OGG", subtype="VORBIS", compression_level=0.4)
                print(json.dumps({"name": name, "loop_s": round(len(y) / SR, 2), "loudness": round(m.loudness(y), 1), "limited_db": round(cut, 1)}))
                continue
            found = [t for t in takes(x, r.get("gap_s", 0.25)) if t[1] - t[0] > 0.1 * SR]
            if "slices" in src:     # pieces of a steady recording, in seconds
                found = [(int(a * SR), int(b * SR)) for a, b in src["slices"]]
            done = []
            for k in src.get("use", range(len(found))):
                a, b = found[k]
                y = x[max(0, a - 480):b + 480].copy()
                under = src.get("under", r.get("under"))
                if under and not src.get("plain"):
                    y = layer(y, raw, under, n)
                y, cut = one(y, r)
                n += 1
                sf.write(OUT / f"{name}_{n}.ogg", y if r.get("stereo") else y[:, :1], SR, format="OGG", subtype="VORBIS", compression_level=0.4)
                done.append([round(len(y) / SR, 2), round(m.loudness(y), 1), round(m.db(np.abs(y).max()), 1), round(cut, 1)])
            print(json.dumps({"name": name, "raw": src["raw"], "found": [[round(a / SR, 2), round(b / SR, 2)] for a, b in found],
                              "seconds_loudness_peak_limited": done}))
