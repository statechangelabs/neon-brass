#!/usr/bin/env python3
"""How unequal are the two starts of made maps, and what goes with winning? docs/generated-maps.md, "Many games to a map".

Two games to a map say little about one map. In series A and V every map is played ten times by two equal bots, five times from each
seating, and eight ways of playing (two sides, four plans) take the maps in turn. In M, B, C and D every map is played in all eight
ways, twice each: a start can be the better one for one plan and the worse one for another. Every game has a seed of its own, and both
bots decide from tick 0.

    python3 harness/map_spread.py play A --out DIR            # makes the maps, plays 480 games; goes on where it stopped
    python3 harness/map_spread.py read A --out DIR            # how far the starts are from even, beyond luck
    python3 harness/map_spread.py fit  A --out DIR            # which difference between the starts goes with winning
    python3 harness/map_spread.py check B --out DIR --by=+room@plain+boom,-natural@rush   # do they name the winner on other maps?
    python3 harness/map_spread.py proof P --out DIR           # the three checks on 400 held-out maps; play P only once
    python3 harness/map_spread.py again V --out DIR           # do A's better starts win again when no two games are alike?

GAME_JOBS says how many games run side by side (default 2), GODOT where the engine is. Stdlib only."""
from __future__ import annotations

import argparse
import heapq
import itertools
import json
import math
import os
import random
import subprocess
import sys
import time
from collections import defaultdict
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
GODOT = os.environ.get("GODOT", "godot")
CELLS = [(f, p) for p in ("", "boom", "rush", "timing") for f in ("hackers", "suits")]
ROUNDS = 5                                    # each is two games, the seats exchanged
PLANS = ("plain", "boom", "rush", "timing")
PARTS = 5                                     # pieces a cell is cut into, so that games run side by side
# series: map seeds, first game seed. A finds, B, C and D are for testing what was found, or what was changed after it.
SERIES = {"A": ("6000..6047", 700000), "B": ("6100..6195", 710000), "C": ("6200..6295", 720000), "D": ("6300..6395", 730000)}
# The maps of A once more. V: the same bots on the same maps, but every game of a map with a decision wait of its own (the same for
# both bots). M: every map with all eight ways of playing, two games each, waits varied as well.
AGAIN = {"V": ("6000..6047", 740000), "M": ("6000..6047", 750000)}
SERIES.update(AGAIN)
WIDE = "MBCD"                                 # every map in all eight ways, two games each
# The proof on held-out maps (harness/eval_split.json), to be played once: every map with all four plans, Hackers and Suits by turns.
PROOF = {"P": ("905000..905399", 760000)}
SERIES.update(PROOF)


def waits(name: str, c: int) -> str:
    """The decision waits of cell c: one for all in A, spread over a map's ten games in V, another pair for each cell in the wide series."""
    if name in WIDE or name in PROOF:
        ends = (40 + 4 * (c % 5), 76 - 4 * (c % 5))
        return "--vary=%d..%d" % (ends if c % 2 == 0 else ends[::-1])
    return "--every=60" if name == "A" else "--vary=40..76"


def rounds(name: str) -> int:
    return 1 if name in WIDE or name in PROOF else ROUNDS


def lines(p: Path) -> list:
    return [json.loads(x) for x in p.read_text().splitlines() if x.strip()] if p.exists() else []


def godot(script: str, *args: str) -> None:
    r = subprocess.run([GODOT, "--headless", "--audio-driver", "Dummy", "--path", str(ROOT / "game"), "-s", f"res://sim/dev/{script}.gd", "--", *args],
                       stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
    if r.returncode or "SCRIPT ERROR" in r.stderr:
        raise RuntimeError(f"{script} {' '.join(args)}: exit {r.returncode}\n{r.stderr[-800:]}")


def maps(d: Path, name: str) -> list:
    f = d / "maps.jsonl"
    a, b = map(int, SERIES[name][0].split(".."))
    if len(lines(f)) != b - a + 1:
        godot("make_maps", f"--seeds={SERIES[name][0]}", "--size=medium", f"--out={f.resolve()}")
    got = lines(f)
    if len(got) != b - a + 1:
        raise SystemExit(f"{f}: {len(got)} maps instead of {b - a + 1}")
    return got


def games(d: Path) -> list:
    return [r for f in sorted(d.glob("won-*.jsonl*")) for r in lines(f)]


def play(d: Path, name: str, minutes: float) -> None:
    ms, end, jobs = maps(d, name), time.time() + 60 * minutes, []
    for c, (side, plan) in enumerate(CELLS):
        f = d / f"maps-{c}.jsonl"
        f.write_text("".join(json.dumps(m) + "\n" for m in (ms if name in WIDE else ms[c % 2::2] if name in PROOF else ms[c::len(CELLS)])))
        jobs += [(k, c, side, plan, f) for k in range(PARTS)]

    def go(job):
        k, c, side, plan, f = job
        left = (end - time.time()) / 60
        if left > 0.5:
            godot("map_matches", f"--maps={f.resolve()}", f"--out={(d / f'won-{c}.jsonl').resolve()}", f"--seeds={rounds(name)}", f"--seed-base={SERIES[name][1] + 1000 * c}",
                  "--level=hard", f"--presets={plan}", f"--factions={side}", "--max=28800", waits(name, c), f"--part={k}/{PARTS}", f"--minutes={left:.1f}")

    with ThreadPoolExecutor(int(os.environ.get("GAME_JOBS", "2"))) as ex:
        list(ex.map(go, sorted(jobs, key=lambda j: j[:2])))


# ------------------------------------------------------------------ how unequal

def advantage(per: list) -> float:
    """Mean square of a map's advantage (win chance of start 0 less one half), luck taken off. per: [wins of start 0, games decided]."""
    per = [(w, n) for w, n in per if n >= 2]
    return sum((w / n - .5) ** 2 * n - .25 for w, n in per) / max(1, sum(n - 1 for w, n in per))


def root(v: float) -> float:
    return math.copysign(math.sqrt(abs(v)), v)


def spread(per: list, seed: int = 1) -> dict:
    r = random.Random(seed)
    boot = sorted(advantage([r.choice(per) for _ in per]) for _ in range(2000))
    luck = [advantage([(sum(r.random() < .5 for _ in range(n)), n) for _, n in per]) for _ in range(2000)]
    v = advantage(per)
    return {"rms": root(v), "lo": root(boot[50]), "hi": root(boot[1949]), "luck": sum(x >= v for x in luck) / len(luck)}


def tally(rows: list) -> dict:
    out = defaultdict(lambda: [0, 0, "", ""])
    for r in rows:
        t = out[r["map"]]
        t[2], t[3] = r["faction"], r["preset"] or "plain"
        if r["won"] >= 0:
            t[0] += r["won"] == 0
            t[1] += 1
    return out


def shared(rows: list, plan: bool, side: bool, seed: int = 1) -> dict:
    """What two different games on one map have in common: a start's advantage (root mean square; a draw counts nothing) and how often one
    start won both. plan, side: whether the two were played with the same plan and side, or with others. No luck to take off."""
    by = defaultdict(list)
    for r in rows:
        by[r["map"]].append((r["preset"], r["faction"], 0 if r["won"] < 0 else 1 if r["won"] == 0 else -1))
    per = [[a[2] * b[2] / 4 for a, b in itertools.combinations(v, 2) if (a[0] == b[0]) == plan and (a[1] == b[1]) == side] for v in by.values()]
    per = [(sum(x), len(x), sum(y > 0 for y in x), sum(y != 0 for y in x)) for x in per if x]
    rnd = random.Random(seed)

    def mean(q):
        return sum(x[0] for x in q) / sum(x[1] for x in q)

    boot = sorted(mean([rnd.choice(per) for _ in per]) for _ in range(2000))
    return {"rms": root(mean(per)), "lo": root(boot[50]), "hi": root(boot[1949]), "both": sum(x[2] for x in per), "of": sum(x[3] for x in per)}


def read(d: Path, name: str) -> None:
    rows, ms = games(d), maps(d, name)
    t = tally(rows)
    s = spread([(w, n) for w, n, *_ in t.values()])
    dec = [r for r in rows if r["won"] >= 0]
    print(f"{name}: {len(rows)} of {len(ms) * 2 * (len(CELLS) if name in WIDE else ROUNDS)} games on {len(t)} maps, {len(rows) - len(dec)} without a winner, {sum(r['ticks'] for r in rows) / 1200 / max(1, len(rows)):.1f} minutes on average")
    print(f"A start's advantage beyond luck: {100 * s['rms']:.0f} points root mean square, 95% interval {100 * s['lo']:.0f} to {100 * s['hi']:.0f}; even starts look like this in {100 * s['luck']:.1f}% of cases")
    print(f"Start 0 won {sum(r['won'] == 0 for r in dec)} and seat 0 {sum((r['won'] - r['turn']) % 2 == 0 for r in dec)} of {len(dec)}")
    if name in WIDE:
        print("Two games on one map:")
        for what, plan, side in (("same plan and side", True, True), ("same plan, other side", True, False), ("other plan, same side", False, True), ("other plan and side", False, False)):
            c = shared(rows, plan, side)
            print(f"  {what:<22} a start's advantage {100 * c['rms']:3.0f} points ({100 * c['lo']:.0f} to {100 * c['hi']:.0f}); one start won both {c['both']} of {c['of']} times ({100 * c['both'] / max(1, c['of']):.0f}%)")
        for p in PLANS:
            c = shared([r for r in rows if (r["preset"] or "plain") == p], True, True)
            print(f"  {p:<22} a start's advantage {100 * c['rms']:3.0f} points ({100 * c['lo']:.0f} to {100 * c['hi']:.0f}); one start won both {c['both']} of {c['of']} times")
    for side, plan in CELLS if name not in WIDE else []:
        v = [t[m["map"]["name"]] for m in ms if m["map"]["name"] in t and t[m["map"]["name"]][2:] == [side, plan or "plain"]]
        print(f"  {side:<8}{plan or 'plain':<7}" + " ".join(f"{w}/{n}" for w, n, *_ in v))


def most_repeats(n: int, limit: float = .55) -> int:
    """The most pairs out of n that one start may win twice while the exact two-sided 95% interval still ends below the limit."""
    k = -1
    while at_most(k + 1, n, limit) < .025:
        k += 1
    return k


def at_most(k: int, n: int, p: float) -> float:
    """The chance of k or fewer out of n."""
    return sum(math.exp(math.lgamma(n + 1) - math.lgamma(i + 1) - math.lgamma(n - i + 1) + i * math.log(p) + (n - i) * math.log(1 - p)) for i in range(k + 1))


def proof(rows: list, maps_wanted: int = 400, tries: int = 2000) -> dict:
    """The three checks of docs/generated-maps.md, "Before spending the 400 fresh pairs". ok is None while anything is missing or wrong."""
    pairs, start, seat = defaultdict(list), defaultdict(list), defaultdict(list)
    for r in rows:
        pairs[r["map"], r["faction"], r["preset"]].append(r)
        w = .5 if r["won"] < 0 else float(r["won"] == 0)
        start[r["map"]].append(w)
        seat[r["map"]].append(.5 if r["won"] < 0 else float((r["won"] - r["turn"]) % 2 == 0))
    wrong = [f"{len(start)} of {maps_wanted} maps"] if len(start) != maps_wanted else []
    odd = sum(len(v) != 2 or {r["turn"] for r in v} != {0, 1} for v in pairs.values()) + abs(len(pairs) - len(PLANS) * maps_wanted)
    wrong += [f"{odd} pairs are not two games with the starts exchanged"] if odd else []
    same = sum(len(v) == 2 and (v[0]["hash"] == v[1]["hash"] or v[0]["seed"] == v[1]["seed"] or v[0]["every"] == v[1]["every"]) for v in pairs.values())
    wrong += [f"{same} pairs are one game twice"] if same else []
    late = sum(r["first_ready"] != [0, 0] for r in rows)
    wrong += [f"in {late} games a bot did not decide at tick 0"] if late else []
    both = {k: [r["won"] for r in v] for k, v in pairs.items() if len(v) == 2 and min(r["won"] for r in v) >= 0}
    n, k = len(both), sum(a == b for a, b in both.values())

    def share(d):
        v = [sum(x) / len(x) for x in d.values()]
        m = sum(v) / len(v)
        e = 1.96 * math.sqrt(sum((x - m) ** 2 for x in v) / max(1, len(v) - 1) / len(v))
        return m, m - e, m + e

    by, rnd = defaultdict(list), random.Random(5)
    for (m, *_), (a, b) in both.items():
        by[m].append(a == b)
    vals = list(by.values())
    boot = sorted((lambda q: sum(map(sum, q)) / sum(map(len, q)))(rnd.choices(vals, k=len(vals))) for _ in range(tries if n else 0))
    s0, p0 = share(start), share(seat)
    inside = [.45 < lo and hi < .55 for _, lo, hi in (s0, p0)]
    checks = [bool(n) and k <= most_repeats(n) and boot[int(.975 * len(boot))] < .55, inside[0], inside[1] and bool(n) and at_most(k, n, .5) >= .025]
    return {"pairs": n, "repeats": k, "most": most_repeats(n) if n else 0, "by_map": boot[int(.975 * len(boot))] if boot else 1.0, "start": s0, "seat": p0, "few": at_most(k, n, .5) if n else 0.0,
            "checks": checks, "wrong": wrong, "ok": None if wrong else all(checks), "both": both}


def say_proof(d: Path, name: str) -> None:
    r = proof(games(d))
    print(f"1. One start won both games of {r['repeats']} of {r['pairs']} pairs with two winners ({100 * r['repeats'] / max(1, r['pairs']):.1f}%); at most {r['most']} are allowed, and counted by maps the upper end is {100 * r['by_map']:.1f}%: {'passed' if r['checks'][0] else 'NOT passed'}")
    print(f"2. Start 0 has {100 * r['start'][0]:.1f}% of the points ({100 * r['start'][1]:.1f} to {100 * r['start'][2]:.1f}): {'passed' if r['checks'][1] else 'NOT passed'}")
    print(f"3. Seat 0 has {100 * r['seat'][0]:.1f}% ({100 * r['seat'][1]:.1f} to {100 * r['seat'][2]:.1f}), and so few repeats come by luck in {100 * r['few']:.0f}% of cases: {'passed' if r['checks'][2] else 'NOT passed'}")
    for side, plan in CELLS:
        v = [a == b for (_, f, p), (a, b) in r["both"].items() if (f, p) == (side, plan)]
        print(f"   {side:<8}{plan or 'plain':<7}{sum(v)} of {len(v)}")
    print("UNRESOLVED: " + "; ".join(r["wrong"]) if r["wrong"] else "ALL THREE PASSED" if r["ok"] else "NOT PASSED")


def returns(old: dict, new: dict, seed: int = 2) -> dict:
    """How much of the advantage starts had in one series they have in another on the same maps: 1 all of it, 0 none.
    old, new: map -> [wins of start 0, games decided]. The product of the two is free of luck, for their games are different ones."""
    both = [(old[m], new[m]) for m in old if m in new and old[m][1] >= 2 and new[m][1] >= 2]

    def share(xs):
        base = advantage([a for a, _ in xs])
        return sum((a[0] / a[1] - .5) * (b[0] / b[1] - .5) for a, b in xs) / len(xs) / base if base > 1e-6 else 0.0

    r = random.Random(seed)
    boot = sorted(share([r.choice(both) for _ in both]) for _ in range(2000))
    same = [(a[0] / a[1] - .5) * (b[0] / b[1] - .5) for a, b in both]
    return {"maps": len(both), "share": share(both), "lo": boot[50], "hi": boot[1949], "same": sum(x > 0 for x in same), "of": sum(x != 0 for x in same)}


def again(d: Path, name: str) -> None:
    a, b = ({m: v[:2] for m, v in tally(games(x)).items()} for x in (d.parent / "spread-A", d))
    s = returns(a, b)
    print(f"Of the advantage starts had in A, {100 * s['share']:.0f}% came again in {name} (95% interval {100 * s['lo']:.0f} to {100 * s['hi']:.0f}, {s['maps']} maps);"
          f" the better start of A was the better one again on {s['same']} of {s['of']} maps")


# ------------------------------------------------------------------ what a start has, in the order in which a bot needs it

STEPS = ((1, 0, 1), (-1, 0, 1), (0, 1, 1), (0, -1, 1), (1, 1, 1.414), (1, -1, 1.414), (-1, 1, 1.414), (-1, -1, 1.414))


def walk(shut: list, w: int, h: int, src: list) -> list:
    dist, q = [1e9] * (w * h), []
    for x, y in src:
        if 0 <= x < w and 0 <= y < h and not shut[y * w + x]:
            dist[y * w + x] = 0
            q.append((0, y * w + x))
    heapq.heapify(q)
    while q:
        d, k = heapq.heappop(q)
        if d > dist[k]:
            continue
        x, y = k % w, k // w
        for dx, dy, c in STEPS:
            a, b = x + dx, y + dy
            if not (0 <= a < w and 0 <= b < h) or shut[b * w + a] or (dx and dy and (shut[y * w + a] or shut[b * w + x])):
                continue
            if d + c < dist[b * w + a] - 1e-9:
                dist[b * w + a] = d + c
                heapq.heappush(q, (d + c, b * w + a))
    return dist


def has(m: dict) -> list:
    """What each of the two starts has: walks, fields, masts, room to build, where the army gathers, where the enemy comes from."""
    mp, num = m["map"], m["report"]["numbers"]
    w, h = mp["width"], mp["height"]
    shut = [c in "#=" for row in mp["tiles"] for c in row]
    for r in mp["resources"] + mp["masts"]:
        shut[r["y"] * w + r["x"]] = True
    st = [(s["x"], s["y"]) for s in mp["starts"]]

    def door(x, y):          # the tiles round a headquarters: four by four, its middle on the corner (x, y)
        return [(x + i, y + j) for i in range(-3, 3) for j in range(-3, 3) if i in (-3, 2) or j in (-3, 2)]

    dist = [walk(shut, w, h, door(x, y)) for x, y in st]

    def near(d, x, y, r=4):  # the walk to the open tile that makes the way to (x, y) shortest
        return min((d[j * w + i] + math.hypot(i + .5 - x, j + .5 - y) for j in range(max(0, int(y) - r - 1), min(h, int(y) + r + 2)) for i in range(max(0, int(x) - r - 1), min(w, int(x) + r + 2))
                    if d[j * w + i] < 1e8 and abs(i + .5 - x) <= r + .5 and abs(j + .5 - y) <= r + .5), default=99.0)

    out = []
    for p in (0, 1):
        q, n, f = 1 - p, num[p], {}
        (hx, hy), (ex, ey) = st[p], st[q]
        way = math.hypot(ex - hx, ey - hy)
        f["natural"], f["third_near"], f["third_far"], f["centre"] = n["natural"] / 10, min(n["thirds"]) / 10, max(n["thirds"]) / 10, n["centre"][0] / 10
        f["risk_natural"], f["risk_thirds"], f["risk_third_worst"] = n["risk"][0] / 10, sum(n["risk"][1:3]) / 20, min(n["risk"][1:3]) / 10
        f["gates"], f["gate_count"], f["land"], f["open"] = min(24, n["gates"]), n["ways"], n["land"] / 10, sum(n["open"]) / 2
        lead = n["mast_lead"]
        f["mast_lead"], f["masts_first"], f["mast_1"], f["mast_2"] = sum(max(-300, min(300, x)) for x in lead) / len(lead) / 10, sum(x > 20 for x in lead), n["masts"][0] / 10, n["masts"][1] / 10
        nat = [s for k, s in enumerate(mp["sites"]) if k % 2 == p and s["kind"] == "natural"][0]
        nx, ny = nat["x"] + 1.5, nat["y"] + 1.5
        f["natural_off_the_way"] = f["natural"] + f["risk_natural"] - near(dist[p], ex, ey)
        f["natural_straight"] = math.hypot(nx - hx, ny - hy)
        f["natural_forward"] = ((nx - hx) * (ex - hx) + (ny - hy) * (ey - hy)) / way
        for tag, bx, by in (("home", hx, hy), ("natural", nx, ny)):        # the bot gathers seven tiles ahead of its foremost base
            d = math.hypot(ex - bx, ey - by)
            sx, sy = bx + 7 * (ex - bx) / d, by + 7 * (ey - by) / d
            f["gather_" + tag], f["gather_foe_" + tag] = near(dist[p], sx, sy), near(dist[q], sx, sy)
            f["gather_built_over_" + tag] = float(shut[int(sy) * w + int(sx)])
        own = sorted((math.hypot(x - hx, y - hy), x, y) for x, y in ((a["x"] + .5, a["y"] + .5) for a in mp["masts"]) if math.hypot(x - ex, y - ey) >= math.hypot(x - hx, y - hy) - 2)
        f["own_masts"] = len(own)
        f["own_mast_walk"] = near(dist[p], own[0][1], own[0][2], 2) if own else 99.0
        f["room"] = sum(1 for y in range(max(1, hy - 13), min(h - 3, hy + 11)) for x in range(max(1, hx - 13), min(w - 3, hx + 11))
                        if math.hypot(x + 1.5 - hx, y + 1.5 - hy) <= 12 and max(abs(x + 1.5 - hx), abs(y + 1.5 - hy)) >= 5 and not any(shut[(y + j) * w + x + i] for i in range(3) for j in range(3)))
        _, x, y = min((dist[q][j * w + i], i, j) for i, j in door(hx, hy) if 0 <= i < w and 0 <= j < h)
        path = [(x, y)]
        while dist[q][y * w + x] > 0.5 and len(path) < 500:                 # the enemy's shortest way, from our door backwards
            _, x, y = min((dist[q][b * w + a], a, b) for a in range(max(0, x - 1), min(w, x + 2)) for b in range(max(0, y - 1), min(h, y + 2)))
            path.append((x, y))
        dig = [(r["x"] + .5, r["y"] + .5) for r in mp["resources"] if math.hypot(r["x"] + .5 - hx, r["y"] + .5 - hy) < 11]
        cx, cy = sum(a for a, _ in dig) / len(dig), sum(b for _, b in dig) / len(dig)
        f["way_past_diggers"] = min(math.hypot(a + .5 - cx, b + .5 - cy) for a, b in path[:30])
        f["diggers_forward"] = ((cx - hx) * (ex - hx) + (cy - hy) * (ey - hy)) / way

        def wide(x, y):
            best = 99
            for dx, dy in ((1, 0), (0, 1), (1, 1), (1, -1)):
                c = 1
                for s in (1, -1):
                    a, b = x + s * dx, y + s * dy
                    while 0 <= a < w and 0 <= b < h and not shut[b * w + a] and c < 30:
                        c, a, b = c + 1, a + s * dx, b + s * dy
                best = min(best, c)
            return best

        ws = [wide(a, b) for a, b in path[3:35]]
        f["way_narrowest"], f["way_width"] = min(ws), sum(ws) / len(ws)
        fr = mp["frames"][p]
        f["home_faces_foe"] = ((1 - 2 * fr[1]) * (ex - hx) + (1 - 2 * fr[2]) * (ey - hy)) / way
        out.append(f)
    return out


def joined(d: Path, name: str, more: list = ()) -> list:
    """[map, plan, start 0's win rate less one half, weight, {number: start 0 less start 1}], a row for each map and plan. The weight is the
    number of games decided, and grows ever more slowly where some rows have two games and some twenty: maps differ, games of one map less."""
    t, out, wide = defaultdict(lambda: [0, 0]), [], any(x in WIDE for x in (name, *more))
    for r in games(d) + [r for x in more for r in games(d.parent / f"spread-{x}")]:
        if r["won"] >= 0:
            c = t[r["map"], r["preset"] or "plain"]
            c[0] += r["won"] == 0
            c[1] += 1
    for m in maps(d, name):
        mine = [(p, *t[m["map"]["name"], p]) for p in PLANS if t.get((m["map"]["name"], p), (0, 0))[1] >= (1 if wide else 4)]
        if mine:
            a, b = has(m)
            out += [[m["map"]["name"], p, w / n - .5, n / (1 + n / 5) if wide else n, {k: a[k] - b[k] for k in a}] for p, w, n in mine]
    return out


def goes_with(rows: list, k: str) -> float:
    """Weighted correlation through zero: which start is called 0 means nothing."""
    sxx, syy, sxy = 0.0, 0.0, 0.0
    for _, _, y, n, f in rows:
        sxx, syy, sxy = sxx + n * f[k] ** 2, syy + n * y * y, sxy + n * f[k] * y
    return sxy / math.sqrt(sxx * syy) if sxx > 1e-9 and syy > 1e-9 else 0.0


GROUPS = {"all plans": PLANS, "early second field": ("plain", "boom"), "none": ("rush", "timing"), **{p: (p,) for p in PLANS}}


def flipped(rows: list, rnd: random.Random) -> list:
    """The same games with the starts of each map renamed at random: all rows of a map together."""
    sign = {}
    return [[m, p, y * sign.setdefault(m, rnd.choice((1, -1))), *rest] for m, p, y, *rest in rows]


def fit(d: Path, name: str, more: list = (), tries: int = 2000) -> None:
    rows, rnd = joined(d, name, more), random.Random(3)
    for g, plans in GROUPS.items():
        s = [r for r in rows if r[1] in plans]
        if len({r[0] for r in s}) < 20:
            continue            # A and V have twelve maps to a plan
        c = {k: goes_with(s, k) for k in s[0][4]}
        top, best, null = max(abs(v) for v in c.values()), 0, defaultdict(int)
        for _ in range(tries):
            z = flipped(s, rnd)
            e = {k: abs(goes_with(z, k)) for k in c}
            best += max(e.values()) >= top
            for k in c:
                null[k] += e[k] >= abs(c[k]) - 1e-12
        print(f"{g}: {len({r[0] for r in s})} maps. The best of {len(c)} numbers looks this good by luck in {100 * best / tries:.0f}% of cases")
        print("   " + ", ".join(f"{k} {c[k]:+.2f} (p {null[k] / tries:.3f})" for k in sorted(c, key=lambda k: -abs(c[k]))[:7]))


def check(d: Path, name: str, by: list, tries: int = 10000) -> None:
    """by: numbers with their sign and plans, +room@plain+boom or -natural, fixed before the games. One-sided, 5% shared among them."""
    rows, rnd = joined(d, name), random.Random(4)
    for k in by:
        key, _, plans = k.partition("@")
        s, key = (-1 if key[0] == "-" else 1), key.lstrip("+-")
        mine = [r for r in rows if r[1] in (plans.split("+") if plans else PLANS)]
        c = s * goes_with(mine, key)
        p = sum(s * goes_with(flipped(mine, rnd), key) >= c for _ in range(tries)) / tries
        named = [(r[2] * r[4][key] * s > 0) for r in mine if r[2] * r[4][key]]
        print(f"{k} ({len({r[0] for r in mine})} maps): goes with winning {c:+.2f}, by luck in {100 * p:.2f}%, {'CONFIRMED' if p <= .05 / len(by) else 'not confirmed'} (at most {5 / len(by):.2f}%);"
              f" names the better start on {sum(named)} of {len(named)}")


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("cmd", choices=["play", "read", "again", "fit", "check", "proof"])
    ap.add_argument("series", choices=sorted(SERIES))
    ap.add_argument("--out", required=True)
    ap.add_argument("--minutes", type=float, default=600)
    ap.add_argument("--by", default="", help="check: numbers with their sign and the plans they are meant for, e.g. --by=-natural@rush,+room")
    ap.add_argument("--with", dest="more", default="", help="fit: other series on the same maps whose games count too, e.g. V")
    a = ap.parse_args(argv)
    d = Path(a.out) / f"spread-{a.series}"
    d.mkdir(parents=True, exist_ok=True)
    if a.cmd == "play":
        play(d, a.series, a.minutes)
        (say_proof if a.series in PROOF else read)(d, a.series)
    elif a.cmd == "proof":
        say_proof(d, a.series)
    elif a.cmd == "read":
        read(d, a.series)
    elif a.cmd == "again":
        again(d, a.series)
    elif a.cmd == "fit":
        fit(d, a.series, [x for x in a.more.split(",") if x])
    else:
        check(d, a.series, a.by.split(","))
    return 0


if __name__ == "__main__":
    sys.exit(main())
