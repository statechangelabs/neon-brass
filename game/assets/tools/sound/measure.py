#!/usr/bin/env python3
"""Measure sound files: loudness, peak, clicks at the ends, whether a loop closes, how alike variants are.

Nobody listens here, so these numbers only say what can be counted. Needs numpy, scipy and soundfile:
  uv run --with numpy --with scipy --with soundfile game/assets/tools/sound/measure.py [--loop] <files...>
"""
import json, sys
import numpy as np
import soundfile as sf
from scipy.signal import lfilter, resample_poly, stft

SR = 48000


def load(path):
    """Any audio file -> float array (samples, 2) at 48 kHz. Mono plays at full level on both sides, as it does in Godot."""
    x, sr = sf.read(path, always_2d=True)
    x = np.repeat(x, 2, axis=1) if x.shape[1] == 1 else x[:, :2]
    g = np.gcd(sr, SR)
    return x if sr == SR else resample_poly(x, SR // g, sr // g, axis=0)


def db(x):
    return 20 * np.log10(max(float(x), 1e-9))


def k_weight(x):
    """ITU-R BS.1770 K-weighting at 48 kHz."""
    x = lfilter([1.53512485958697, -2.69169618940638, 1.19839281085285], [1, -1.69065929318241, 0.73248077421585], x, axis=0)
    return lfilter([1, -2, 1], [1, -1.99004745483398, 0.99007225036621], x, axis=0)


def loudness(x, win=0.2):
    """Loudest `win` seconds in LUFS-like dB. Short effects end before the standard 0.4 s window does."""
    k = (k_weight(np.vstack([x, np.zeros((int(SR * win), 2))])) ** 2).sum(axis=1)
    c = np.concatenate([[0], np.cumsum(k)])
    n = int(SR * win)
    return -0.691 + 10 * np.log10(max((c[n:] - c[:-n]).max() / n, 1e-12))


def spectrum(x):
    """Share of the energy per third-octave band, and the brightness (centroid)."""
    m = x.mean(axis=1)
    p = np.abs(np.fft.rfft(m)) ** 2
    f = np.fft.rfftfreq(len(m), 1 / SR)
    edges = 40 * 2 ** (np.arange(0, 28) / 3)
    bands = np.array([p[(f >= a) & (f < b)].sum() for a, b in zip(edges[:-1], edges[1:])])
    return bands / max(bands.sum(), 1e-20), float((f * p).sum() / max(p.sum(), 1e-20))


def tonal(x):
    """0 = noise, 1 = pure tone: how much of each moment's energy sits in its three strongest bins."""
    m = x.mean(axis=1)
    if len(m) < 2048:
        m = np.pad(m, (0, 2048 - len(m)))
    _, _, z = stft(m, SR, nperseg=2048)
    p = np.abs(z) ** 2
    e = p.sum(axis=0)
    top = np.sort(p, axis=0)[-3:].sum(axis=0)
    return float((top[e > e.max() * 0.01] / e[e > e.max() * 0.01]).mean())


def alike(a, b):
    """1 = the same file. Highest normalised correlation of the waveforms over all shifts."""
    a, b = a.mean(axis=1), b.mean(axis=1)
    n = 1 << int(np.ceil(np.log2(len(a) + len(b))))
    c = np.fft.irfft(np.fft.rfft(a, n) * np.conj(np.fft.rfft(b, n)), n)
    return float(np.abs(c).max() / max(np.sqrt((a ** 2).sum() * (b ** 2).sum()), 1e-12))


def report(path, loop=False):
    x = load(path)
    pk = np.abs(x).max()
    env = np.abs(x).max(axis=1)
    above = np.nonzero(env > pk * 10 ** (-40 / 20))[0]
    bands, cen = spectrum(x)
    edges = 40 * 2 ** (np.arange(0, 28) / 3)
    r = {"file": path.split("/")[-1], "s": round(len(x) / SR, 2), "loud": round(loudness(x), 1), "peak": round(db(pk), 1),
         "onset_ms": round(above[0] / SR * 1000, 1), "heard_s": round((above[-1] - above[0]) / SR, 2),
         "first": round(db(env[:24].max()), 1), "last": round(db(env[-24:].max()), 1), "dc": round(float(np.abs(x.mean(axis=0)).max()), 4),
         "clipped": int((env > 0.999).sum()), "bright_hz": round(cen), "low_pct": round(100 * float(bands[edges[:-1] < 200].sum())),
         "tonal": round(tonal(x), 2), "mono_loss": round(db(np.sqrt((x.mean(axis=1) ** 2).mean()) / max(np.sqrt((x ** 2).mean()), 1e-9)), 1)}
    if loop:
        n = int(SR * 0.05)
        jump = np.abs(x[0] - x[-1]).max()
        usual = np.percentile(np.abs(np.diff(x, axis=0)).max(axis=1), 99)
        r["seam_jump_vs_p99_step"] = round(float(jump / max(usual, 1e-9)), 2)
        r["level_step_db"] = round(db(np.sqrt((x[:n * 10] ** 2).mean())) - db(np.sqrt((x[-n * 10:] ** 2).mean())), 1)
    return r, x


if __name__ == "__main__":
    files = [a for a in sys.argv[1:] if not a.startswith("--")]
    xs = []
    for f in files:
        r, x = report(f, "--loop" in sys.argv)
        xs.append(x)
        print(json.dumps(r))
    if len(xs) > 1 and "--loop" not in sys.argv:
        s = [alike(xs[i], xs[j]) for i in range(len(xs)) for j in range(i)]
        print(json.dumps({"alike_max": round(max(s), 2), "alike_mean": round(sum(s) / len(s), 2)}))
