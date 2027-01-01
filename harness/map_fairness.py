#!/usr/bin/env python3
"""Does the fairness measure of generated maps predict who wins? (docs/generated-maps.md)

The maps come from game/sim/dev/make_maps.gd (one JSON line each, with the numbers of game/sim/mapgen.gd), the matches from
game/sim/dev/map_matches.gd (one JSON line each: which start won).

    python3 harness/map_fairness.py fit   maps.jsonl won.jsonl            # which numbers matter, and how much
    python3 harness/map_fairness.py check maps.jsonl won.jsonl            # does the measure name the winner?
    python3 harness/map_fairness.py copies won.jsonl                      # first of all: are these different matches?
    python3 harness/map_fairness.py pairs won.jsonl                       # does the ground decide, for one faction and for two?
    python3 harness/map_fairness.py contact maps.jsonl won.jsonl first.jsonl    # join --contact openings to their original outcomes
    python3 harness/map_fairness.py december-contacts ORIGINALS OPENINGS        # compare both groups of 40 old openings
    python3 harness/map_fairness.py sweeps won.jsonl fair=a.jsonl uneven=b.jsonl    # on how many maps did one start win every match?
    python3 harness/map_fairness.py groups won.jsonl fair=a.jsonl unfair=b.jsonl    # how lopsided is each group of maps?

`won.jsonl` may be split (won.jsonl.0, won.jsonl.1, ...). Every number is a difference between two sides, good for the
first when positive. Stdlib only.
"""
from __future__ import annotations

import argparse
import glob
import json
import math
import random
import sys
from collections import defaultdict
from pathlib import Path
from statistics import median

# What the measure looks at, per side: name -> (value of a seat's numbers, its unit). Larger is better for the seat.
def _mean(a):
    return sum(a) / len(a) if a else 0.0


TERMS = {
    "natural": lambda n: -n["natural"] / 10,                       # tiles to walk to the natural
    "thirds": lambda n: -_mean(n["thirds"]) / 10,
    "centre": lambda n: -_mean(n["centre"]) / 10,
    "risk natural": lambda n: n["risk"][0] / 10,                   # tiles the enemy walks to it
    "risk thirds": lambda n: _mean(n["risk"][1:1 + len(n["thirds"])]) / 10,
    "gates": lambda n: -float(min(24, n["gates"])),                # tiles to hold; more than 24 cannot be held as a line
    "open": lambda n: -_mean(n["open"]) / 10,                      # tenths of the ground round the thirds that are free
    "land": lambda n: n["land"] / 10,                              # percent of the map reached first
    "masts": lambda n: _mean([max(-300, min(300, x)) for x in n["mast_lead"]]) / 10,
}


# The first guess at how much each number is worth, in tiles of walking, written down before the first match was played
# (2026-12-23). `check` asks whether it names the winner.
GUESS = {"natural": 1.0, "thirds": 0.7, "centre": 0.2, "risk natural": 0.15, "risk thirds": 0.15, "gates": 0.6, "open": 0.0, "land": 0.1, "masts": 0.3}


def load_lines(path: str) -> list[dict]:
    out = []
    for p in sorted(glob.glob(path) + glob.glob(path + ".[0-9]*")):
        out += [json.loads(x) for x in Path(p).read_text().splitlines() if x.strip()]
    return out


def contacts(maps: list[dict], won: list[dict], first: list[dict]) -> list[dict]:
    """Rejoin an opening to a two-start game only if it reached the same first damage with the same history.
    Run separately for each set of maps. A loose and an accepted map can have the same name."""
    def key(row):
        return row["map"], row["k"], row["turn"]

    ground = {m["map"]["name"]: m["map"] for m in maps}
    games = {key(w): w for w in won}
    if len(ground) != len(maps) or len(games) != len(won) or len({key(c) for c in first}) != len(first):
        raise ValueError("repeated maps or games: keep each set separate")
    if not first:
        raise ValueError("no contact records")
    result = []
    for c in first:
        if key(c) not in games or c["map"] not in ground:
            raise ValueError(f"{key(c)}: unknown map or game")
        w = games[key(c)]
        if w["starts"] != 2 or any(c[k] != w[k] for k in ("faction", "preset", "met")):
            raise ValueError(f"{key(c)}: wrong game or first damage tick")
        minutes = w["met"] // 1200
        for field in ("made", "army"):
            history = [v[:minutes] if w["met"] >= 0 else v for v in w[field]]
            if len(history) != 2 or any(len(v) < minutes for v in history) or history != c[field]:
                raise ValueError(f"{key(c)}: different {field} before contact")
        f = c["first"]
        if not f:
            if w["met"] >= 0:
                raise ValueError(f"{key(c)}: missing first shot")
            continue
        shots = f["shots"]
        if not shots or any(s["start"] not in (0, 1) for s in shots) or f["tick"] < 0 or (0 <= w["met"] <= f["tick"]):
            raise ValueError(f"{key(c)}: invalid first volley")
        if len(f["arrived"]) != 2 or any(t != -1 and not (0 <= t <= f["tick"] and t % 10 == 0) for t in f["arrived"]):
            raise ValueError(f"{key(c)}: invalid arrival sample")
        # A simultaneous volley has no unique shooter. Describe its midpoint without picking an entity by id.
        fired = {s["start"] for s in shots}
        xy = [_mean([(s["from"][i] + s["to"][i]) / 2 for s in shots]) for i in (0, 1)]
        dist = [math.dist(xy, (h["x"], h["y"])) for h in ground[w["map"]]["starts"]]
        a, b = f["arrived"]
        result.append({"map": w["map"], "k": w["k"], "turn": w["turn"], "won": w["won"], "tick": f["tick"],
                       "xy": xy, "distance_to_hq": dist, "arrived": [a, b],
                       "first_arrival": None if min(a, b) < 0 or a == b else int(b < a),
                       "first_shooter": next(iter(fired)) if len(fired) == 1 else None})
    return result


def december_contacts(originals: Path, openings: Path) -> list[dict]:
    """The old schedule only. Each group's map names overlap the other group's."""
    # First decision ticks by seat, from Godot 4.7.2, stagger 60, seeds 5000..5003.
    ready = ((0, 19), (30, 2), (41, 36), (23, 34))
    rows = []
    for group in ("even", "loose"):
        maps = load_lines(str(originals / f"{group}.jsonl"))
        if len(maps) != 20 or maps != load_lines(str(openings / f"{group}.jsonl")):
            raise ValueError(f"{group}: original and reconstructed maps differ")
        games = [w for w in load_lines(str(originals / f"won_{group}")) if w["preset"] in ("rush", "timing")]
        first = load_lines(str(openings / f"contact-{group}"))
        # Original command used --seeds=2 --presets=,boom,timing,rush.
        expected = {(m["map"]["name"], k, turn, ("timing", "rush")[i % 2], ("hackers", "suits")[(i // 4 + k) % 2])
                    for i, m in enumerate(maps) if i % 4 >= 2 for k in range(2) for turn in range(2)}
        if (any(w["won"] not in (-1, 0, 1) or w["met"] < 1 for w in games)
                or {(w["map"], w["k"], w["turn"], w["preset"], w["faction"]) for w in games} != expected):
            raise ValueError(f"{group}: expected 40 original rush and timing games")
        joined = contacts(maps, games, first)
        if len(joined) != len(expected):
            raise ValueError(f"{group}: expected 40 reproduced openings")
        for row, c in zip(joined, first):
            turn = row["turn"]
            a, b = ready[2 * row["k"] + turn]
            # Coordinate order in the record is by start, not by seat.
            row.update(group=group, preset=c["preset"], faction=c["faction"], first_decision=int(b < a) ^ turn)
            x, y = row["distance_to_hq"]
            row["nearer"] = int(y < x) if abs(x - y) >= 1 else None
            observed = [i for i, t in enumerate(row["arrived"]) if t >= 0]
            row["only_arrival"] = observed[0] if len(observed) == 1 else None
            rows.append(row)
    return rows


def contact_summary(rows: list[dict]) -> str:
    """Separate observed races, ties and one-sided contacts. Count sweeps once per pair."""
    def agree(group, a, b):
        known = [r for r in group if r[a] in (0, 1) and r[b] in (0, 1)]
        return f"{sum(r[a] == r[b] for r in known)}/{len(known)}"

    report = []
    for label in ("all", "rush", "timing", "even", "loose"):
        group = [r for r in rows if label in ("all", r["preset"], r["group"])]
        if not group:
            continue
        timed = [r for r in group if r["first_arrival"] is not None]
        tied = sum(a == b >= 0 for a, b in (r["arrived"] for r in group))
        single = sum(r["only_arrival"] is not None for r in group)
        missing = len(group) - len(timed) - tied - single
        gaps = [abs(r["arrived"][0] - r["arrived"][1]) / 20 for r in timed]
        report.append(f"{label}: {len(group)} games, {len(timed)} clear leads, {tied} tied, {single} one side only, "
                      f"{missing} neither. Median clear lead (s): {median(gaps) if gaps else 'n/a'}")
        report.append("  Wins: " + ", ".join(f"{name} {agree(group, name, 'won')}"
                      for name in ("first_decision", "first_arrival", "only_arrival", "first_shooter")))
        report.append("  First arrival also: " + ", ".join(f"{name} {agree(timed, 'first_arrival', name)}"
                      for name in ("first_decision", "nearer", "first_shooter")))
        for match in (True, False):
            subset = [r for r in timed if (r["first_decision"] == r["first_arrival"]) == match]
            report.append(f"  Decision and arrival {'agree' if match else 'differ'}: "
                          f"first arrival won {agree(subset, 'first_arrival', 'won')}")
    pairs = defaultdict(list)
    for r in rows:
        pairs[r["group"], r["map"], r["k"]].append(r)
    sweeps = [(a, b) for a, b in pairs.values() if a["won"] == b["won"] >= 0]
    for field in ("first_decision", "first_arrival"):
        known = [(a, b) for a, b in sweeps if None not in (a[field], b[field])]
        same = [a for a, b in known if a[field] == b[field]]
        report.append(f"{field} in {len(sweeps)} sweeps: winner first twice {sum(a[field] == a['won'] for a in same)}, "
                      f"loser first twice {sum(a[field] != a['won'] for a in same)}, "
                      f"switched {len(known) - len(same)}, unresolved {len(sweeps) - len(known)}")
    return "\n".join(report)


def sides(m: dict) -> list[dict]:
    """The numbers of each side of a map: a seat alone, or the mean of two allies."""
    num = m["report"]["numbers"]
    t = [{k: f(n) for k, f in TERMS.items()} for n in num]
    if m["map"]["gen"].get("teams"):
        return [{k: (t[a][k] + t[a + 1][k]) / 2 for k in TERMS} for a in (0, 2)]
    return t


def rows(maps: dict, won: list[dict], terms: list[str]) -> list[tuple]:
    """One row to a decided match of two sides: (name, differences, 1 if the first side won)."""
    out = []
    for w in won:
        m = maps.get(w["map"])
        if m is None or w["won"] < 0:
            continue
        s = sides(m)
        if len(s) == 2:
            out.append((w["map"], [s[0][k] - s[1][k] for k in terms], 1 if (w["won"] // 2 if w["teams"] else w["won"]) == 0 else 0))
    return out


def solve(a: list[list[float]], b: list[float]) -> list[float]:
    n = len(b)
    m = [r[:] + [b[i]] for i, r in enumerate(a)]
    for i in range(n):
        p = max(range(i, n), key=lambda r: abs(m[r][i]))
        m[i], m[p] = m[p], m[i]
        for r in range(n):
            if r != i and m[i][i]:
                f = m[r][i] / m[i][i]
                m[r] = [x - f * y for x, y in zip(m[r], m[i])]
    return [m[i][n] / m[i][i] if m[i][i] else 0.0 for i in range(n)]


def logit(data: list[tuple], ridge: float = 1.0) -> tuple[list[float], list[float]]:
    """Weights and their standard errors, no constant: swapping the sides must turn the answer round. The ridge is per
    standard deviation of each term."""
    k = len(data[0][1])
    sd = [math.sqrt(_mean([r[1][j] ** 2 for r in data])) or 1.0 for j in range(k)]
    w = [0.0] * k
    h = []
    for _ in range(30):
        g = [-ridge * x for x in w]
        h = [[ridge if i == j else 0.0 for j in range(k)] for i in range(k)]
        for _n, x, y in data:
            z = [v / s for v, s in zip(x, sd)]
            p = 1 / (1 + math.exp(-max(-30, min(30, sum(a * b for a, b in zip(w, z))))))
            for i in range(k):
                g[i] += (y - p) * z[i]
                for j in range(k):
                    h[i][j] += p * (1 - p) * z[i] * z[j]
        step = solve(h, g)
        w = [a + b for a, b in zip(w, step)]
        if max(map(abs, step)) < 1e-6:
            break
    se = [math.sqrt(max(0.0, solve(h, [1.0 if i == j else 0.0 for i in range(k)])[j])) for j in range(k)]
    return [a / s for a, s in zip(w, sd)], [a / s for a, s in zip(se, sd)]


def called(data: list[tuple], w: list[float]) -> tuple[float, float]:
    """(share of matches whose winner the weights name, mean log loss; a coin has 0.693)"""
    ok = loss = 0.0
    for _n, x, y in data:
        z = max(-30, min(30, sum(a * b for a, b in zip(w, x))))
        ok += 1.0 if (z > 0) == (y == 1) else 0.0
        loss += math.log(1 + math.exp(-z if y else z))
    return ok / len(data), loss / len(data)


def fit(maps: dict, won: list[dict], ridge: float) -> None:
    terms = list(TERMS)
    data = rows(maps, won, terms)
    names = sorted({r[0] for r in data})
    print(f"{len(data)} decided matches of two sides on {len(names)} maps")
    w, se = logit(data, ridge)
    print("\n| number (difference between the sides) | typical size | weight on the log odds | +- | a typical difference moves 50% to |\n|---|---|---|---|---|")
    for j, k in enumerate(terms):
        sd = math.sqrt(_mean([r[1][j] ** 2 for r in data]))
        print(f"| {k} | {sd:.1f} | {w[j]:+.3f} | {se[j]:.3f} | {100 / (1 + math.exp(-w[j] * sd)):.0f}% |")
    # one at a time, and all together on maps the weights have not seen (ten parts, whole maps)
    print("\nEach number alone, and all together, on maps left out of the fit:")
    rnd = random.Random(1)
    rnd.shuffle(names)
    folds = [set(names[i::10]) for i in range(10)]
    for label, js in [(k, [j]) for j, k in enumerate(terms)] + [("all", list(range(len(terms))))]:
        d = [(n, [x[j] for j in js], y) for n, x, y in data]
        ok = loss = cnt = 0.0
        for f in folds:
            tr, te = [r for r in d if r[0] not in f], [r for r in d if r[0] in f]
            if tr and te:
                a, b = called(te, logit(tr, ridge)[0])
                ok, loss, cnt = ok + a * len(te), loss + b * len(te), cnt + len(te)
        print(f"  {label:14s} calls {100 * ok / cnt:.1f}% of the winners, log loss {loss / cnt:.3f} (a coin: 50%, 0.693)")


def check(maps: dict, won: list[dict]) -> None:
    """Does GUESS name the better side? By matches, by maps, and by who has more brass after six minutes, which says more
    per match than the bare result."""
    every = []
    for w in won:
        m = maps.get(w["map"])
        if m is None:
            continue
        a, b = sides(m)
        lead = sum(GUESS[k] * (a[k] - b[k]) for k in TERMS)
        made = [x[min(5, len(x) - 1)] if x else 0 for x in w["made"]]
        every.append((w["map"], lead, {0: 1, 1: -1}.get(w["won"], 0), math.log(max(1, made[0]) / max(1, made[1]))))
    rows_ = [r for r in every if r[2]]
    n = len(rows_)
    if not n:
        print("no decided match yet")
        return
    ok = sum(1 for r in rows_ if r[1] * r[2] > 0)
    rich = sum(1 for r in every if r[1] * r[3] > 0)
    by = defaultdict(list)
    for r in every:
        by[r[0]].append(r)
    print(f"{len(every)} matches on {len(by)} maps, {len(every) - n} of them undecided. Of the {n} decided, the side the measure favours won {ok}; "
          f"it had gathered more brass after six minutes in {rich} of {len(every)}")
    tally = [sum(x[2] for x in v) * v[0][1] for v in by.values()]
    print(f"by map: the favoured start won more on {sum(t > 0 for t in tally)}, the other on {sum(t < 0 for t in tally)}, neither on {sum(t == 0 for t in tally)}")
    for name, v in sorted(by.items(), key=lambda kv: -abs(kv[1][0][1])):
        s = 1 if v[0][1] > 0 else -1
        print(f"  {name:32s} favoured by {abs(v[0][1]):4.1f} tiles: won {sum(1 for x in v if x[2] == s)} of {len(v)}, brass {100 * (math.exp(s * _mean([x[3] for x in v])) - 1):+.0f}%")


def lopsided(won: list[dict], names: set) -> dict:
    """How far the maps of a group are from even: the spread of win rates beyond what chance gives with so few matches."""
    by = defaultdict(list)
    for w in won:
        if w["map"] in names and w["won"] >= 0:
            by[w["map"]].append(1 if (w["won"] // 2 if w["teams"] else w["won"]) == 0 else 0)
    est = []
    for v in by.values():
        n = len(v)
        if n >= 2:
            p = _mean(v)
            est.append(((p - 0.5) ** 2 - p * (1 - p) / (n - 1)))      # unbiased for (true rate - 1/2)^2
    m = _mean(est)
    sd = math.sqrt(_mean([(x - m) ** 2 for x in est]) / max(1, len(est) - 1))
    return {"maps": len(est), "matches": sum(map(len, by.values())), "typical distance from 50%": round(100 * math.sqrt(max(0, m)), 1),
            "at most (95%)": round(100 * math.sqrt(max(0, m + 1.96 * sd)), 1), "won by one side only": sum(1 for v in by.values() if len(set(v)) == 1)}


def copies(won: list[dict]) -> None:
    """How long the matches of one map run exactly alike, start by start: brass gathered and army, minute by minute. Two
    matches that are alike to the end are one match, and statistics that count them as two are wrong."""
    by = defaultdict(list)
    for w in won:
        by[(w["map"], w["faction"], w["preset"])].append(w)
    pairs = []
    for (name, fac, preset), v in sorted(by.items()):
        for i, a in enumerate(v):
            for b in v[:i]:
                k, most = 0, min(len(a["made"][0]), len(b["made"][0]))
                while k < most and all(a[q][s][k] == b[q][s][k] for q in ("made", "army") for s in range(a["starts"])):
                    k += 1
                pairs.append(k / max(1, most))
                print(f"  {name} {fac} {preset or 'plain'}: match {b['k']}.{b['turn']} and {a['k']}.{a['turn']} alike for {k} of {most} minutes, won by {b['won']} and {a['won']}")
    if pairs:
        print(f"{len(pairs)} pairs, alike for {100 * _mean(pairs):.0f}% of the match on average; {sum(p >= 1 for p in pairs)} pairs alike to the end")


def pairs(won: list[dict]) -> str:
    """Does the ground decide? How often two matches on one map go to the same start, with one faction and with two, and
    how early the same start leads. Half of the pairs is luck. Give it the matches of one group of maps at a time."""
    side = lambda w, v: v if v < 0 or not w["teams"] else v // 2

    def lead(w: dict, what: str, m: int) -> int:
        n = w["starts"] // 2 if w["teams"] else 1
        if len(w[what][0]) < m or w["starts"] > 2 and not w["teams"]:
            return -1
        a, b = (sum(x[m - 1] for x in w[what][s * n:(s + 1) * n]) for s in (0, 1))
        return -1 if a == b else int(b > a)

    by = defaultdict(list)
    for w in won:
        by[w["map"]].append(w)
    rows = [("won by", lambda w: side(w, w["won"]))] + [(f"brass lead, minute {m}", lambda w, m=m: lead(w, "made", m)) for m in (3, 5, 8)]
    out = []
    for name, f in rows:
        n = {True: [0, 0], False: [0, 0]}
        for v in by.values():
            for i, a in enumerate(v):
                for b in v[:i]:
                    if f(a) >= 0 and f(b) >= 0:
                        t = n[a["faction"] == b["faction"]]
                        t[0] += f(a) == f(b)
                        t[1] += 1
        out.append(f"{name}: the same start in {n[True][0]} of {n[True][1]} pairs with one faction, {n[False][0]} of {n[False][1]} with two")
    return "\n".join(out)


def sweeps(won: list[dict], names: set) -> str:
    """On how many maps one start won every match, beside what fair maps give by luck."""
    by = defaultdict(list)
    for w in won:
        if w["map"] in names:
            by[w["map"]].append(w["won"] // 2 if w["teams"] and w["won"] >= 0 else w["won"])
    full = [v for v in by.values() if min(v) >= 0]
    n, k = len(full), sum(1 for v in full if len(set(v)) == 1)
    if not n:
        return "no map with every match decided"
    p = _mean([2 * 0.5 ** len(v) for v in full])
    luck = sum(math.comb(n, i) * p ** i * (1 - p) ** (n - i) for i in range(k, n + 1))
    return f"{k} of {n} maps ({len(by) - n} left out with an undecided match); fair maps: {n * p:.1f}, that many or more by luck {100 * luck:.1f}%"


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    s = sub.add_parser("contact")
    s.add_argument("maps")
    s.add_argument("won")
    s.add_argument("first")
    s = sub.add_parser("december-contacts")
    s.add_argument("originals", type=Path)
    s.add_argument("openings", type=Path)
    for c in ("fit", "check"):
        s = sub.add_parser(c)
        s.add_argument("maps")
        s.add_argument("won")
        s.add_argument("--ridge", type=float, default=3.0)
    for c in ("groups", "sweeps"):
        s = sub.add_parser(c)
        s.add_argument("won")
        s.add_argument("group", nargs="+", help="name=maps.jsonl")
    for c in ("copies", "pairs"):
        s = sub.add_parser(c)
        s.add_argument("won")
    a = ap.parse_args(argv)
    if a.cmd == "december-contacts":
        print(contact_summary(december_contacts(a.originals, a.openings)))
        return 0
    won = load_lines(a.won)
    if a.cmd == "contact":
        for row in contacts(load_lines(a.maps), won, load_lines(a.first)):
            print(json.dumps(row))
        return 0
    if a.cmd == "copies":
        copies(won)
        return 0
    if a.cmd == "pairs":
        print(pairs(won))
        return 0
    if a.cmd in ("groups", "sweeps"):
        for g in a.group:
            name, path = g.split("=", 1)
            names = {m["map"]["name"] for m in load_lines(path)}
            print(name, json.dumps(lopsided(won, names)) if a.cmd == "groups" else sweeps(won, names))
        return 0
    if a.cmd == "check":
        check({m["map"]["name"]: m for m in load_lines(a.maps)}, won)
        return 0
    fit({m["map"]["name"]: m for m in load_lines(a.maps)}, won, a.ridge)
    return 0


if __name__ == "__main__":
    sys.exit(main())
