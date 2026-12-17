#!/usr/bin/env python3
"""Win rate of every preset against the field from a preset round robin (harness/preset_round_robin.py).

    python3 harness/preset_report.py traces/rr_before [traces/rr_after ...] [--maps a,b] [--presets p,q] [--pairs]

A game counts for both presets in it (a draw is half a win). "vs field" is the mean over the opponents in the
selected set, each weighing the same, so the number does not depend on how many games each pair got. --pairs prints
each preset's best counter (the opponent it loses to most) and its worst matchup. Stdlib only.
"""
import argparse
import collections
import json
import os
import statistics


def load(dirs):
    games = []
    for d in dirs:
        with open(os.path.join(d, "manifest.json")) as f:
            m = json.load(f)
        for e in m.get("matches", []):
            s = e.get("summary") or {}
            if not s or "winner" not in s or len(e.get("labels", [])) != 2:
                continue
            a, b = (x.split("hard-")[-1] for x in e["labels"])
            games.append({"a": a, "b": b, "winner": s["winner"], "ticks": s.get("ticks", 0), "map": s.get("map", ""),
                          "end": s.get("end_reason", ""), "factions": e.get("factions", [])})
    return games


def report(games, maps, presets, pairs=False):
    if maps:
        games = [g for g in games if g["map"] in maps]
    if presets:
        games = [g for g in games if g["a"] in presets and g["b"] in presets]
    cell = collections.defaultdict(lambda: [0.0, 0])      # (x, y) -> [x's points, games]
    for g in games:
        pa = 1.0 if g["winner"] == 0 else 0.0 if g["winner"] == 1 else 0.5
        for x, y, p in ((g["a"], g["b"], pa), (g["b"], g["a"], 1.0 - pa)):
            c = cell[(x, y)]
            c[0] += p
            c[1] += 1
    names = sorted({k[0] for k in cell})
    rows = []
    for x in names:
        opp = [(y, cell[(x, y)]) for y in names if y != x and cell[(x, y)][1] > 0]
        if not opp:
            continue
        rate = statistics.mean(c[0] / c[1] for _, c in opp)
        n = sum(c[1] for _, c in opp)
        worst = min(opp, key=lambda t: t[1][0] / t[1][1])
        best = max(opp, key=lambda t: t[1][0] / t[1][1])
        rows.append((rate, x, n, worst[0], worst[1][0] / worst[1][1], best[0], best[1][0] / best[1][1]))
    rows.sort(reverse=True)
    print("games %d, maps %s" % (len(games), sorted({g["map"] for g in games})))
    ends = collections.Counter(g["end"] for g in games)
    mins = statistics.median(g["ticks"] for g in games) / 1200.0 if games else 0
    print("end reasons %s, median %.1f min" % (dict(ends), mins))
    print("%-12s %7s %6s   %-26s %-26s" % ("preset", "vs field", "games", "loses most to", "beats most"))
    for rate, x, n, w, wr, b, br in rows:
        print("%-12s %6.1f%% %6d   %-12s %5.0f%%        %-12s %5.0f%%" % (x, 100 * rate, n, w, 100 * wr, b, 100 * br))
    if pairs:
        print()
        for x in names:
            print(x, " ".join("%s:%.0f" % (y, 100 * cell[(x, y)][0] / cell[(x, y)][1]) for y in names if y != x and cell[(x, y)][1]))
    return rows


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("dirs", nargs="+")
    ap.add_argument("--maps", default="")
    ap.add_argument("--presets", default="")
    ap.add_argument("--pairs", action="store_true")
    a = ap.parse_args()
    report(load(a.dirs), set(filter(None, a.maps.split(","))), set(filter(None, a.presets.split(","))), a.pairs)


if __name__ == "__main__":
    main()
