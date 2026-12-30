#!/usr/bin/env python3
"""Why is one start of a made map better than the other? See docs/generated-maps.md, "What gives a start its edge".

    python3 harness/map_edge.py run  look  --out DIR --jobs 8     # 320 openings of four minutes
    python3 harness/map_edge.py run  parts --out DIR --jobs 8     # 320 matches of 15 minutes at most
    python3 harness/map_edge.py read look  --out DIR              # what came out, by the rules below
    python3 harness/map_edge.py run  mirror --out DIR --jobs 8    # 108 pairs on bare, symmetric ground
    python3 harness/map_edge.py run  hand   --out DIR --jobs 8    # the same 108 pairs on the originals
    python3 harness/map_edge.py run  aligned --out DIR --jobs 2  # equal first ticks, later schedule preserved
    python3 harness/map_edge.py read aligned --out DIR --mirror MIRROR_DIR

The first two use the 20 maps of the seeds 4200 to 4219 (normal size, two players), which no earlier test has seen, and scripted
bots only. A run that was stopped goes on where it was. The rules were written before the first match, on 2026-12-29.

look: does the lead in brass come from the search for the second field? The bot's worker looks at the ground round its home
spot by spot. On 10 of the 20 maps the two second fields lie on different sides as each home sees it (one along its own x,
one along its own y), on the other 10 on the same. Plans that expand early, both factions, four ways:
  as it is; along its own x first; along its own y first; and with the second field known from the start.
  Proven if, on the 10 maps, "x first" helps the start whose field lies along x more than "y first" does in at least 27 of
  the 40 cases (luck alone: 2 %). Refuted with 26 or fewer. The other 10 maps are the check: there it must not.
  It is the main cause of the lead if knowing the field makes the mean lead at minute four at most half as large, and a
  small one if it takes away less than a quarter.

parts: what makes the same start win when nobody expands early? Plans without an early second field (rush, timing), 40 pairs
of matches, starts taken in turn, on each of four versions of the same maps: whole; without the walls and the water round the
homes; without the city between them; without both. Of the pairs with two winners the same start won both in half by luck and
in 28 of 39 in the test of December 24.
  A part of the map carries the edge if the edge is there with it and gone without it. "There": at least 26 of 40 (luck: 4 %),
  or as unlikely a number when fewer pairs were decided. If it is not there on the whole maps, December's hint is refuted.
  If it is still there without both, neither set of walls and water is necessary. Starts, fields and masts remain.
"""
from __future__ import annotations

import argparse
import json
import math
import os
import subprocess
import sys
from collections import defaultdict
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from statistics import mean

ROOT = Path(__file__).resolve().parent.parent
GODOT = os.environ.get("GODOT", "godot")
SEEDS = "4200..4219"
MAPS = 20
LOOK = {"as it is": "", "x first": "look_first:1", "y first": "look_first:2", "known": "look_knows:1"}
PARTS = {"whole": "", "without homes' walls": "homes", "without the city": "city", "without both": "all"}
CONTROLS = ("mirror", "hand")
STUDIES = (*CONTROLS, "aligned")
LAYOUTS = ("district_two", "canal_cross", "long_haul")
ROUNDS = 36  # nine cycles of two factions by two plans per layout
SEED_BASE = 24000


def tail(k: int, n: int) -> float:
    """The chance of k or more of n by luck."""
    return sum(math.comb(n, i) for i in range(k, n + 1)) / 2 ** n


def interval(k: int, n: int) -> tuple[float, float]:
    """Equal-tail 95% Clopper-Pearson interval assuming independent pairs."""
    def lower(successes: int) -> float:
        if not successes:
            return 0.0
        lo, hi = 0.0, 1.0
        for _ in range(55):
            p = (lo + hi) / 2
            if sum(math.comb(n, j) * p**j * (1 - p)**(n - j) for j in range(successes, n + 1)) < .025:
                lo = p
            else:
                hi = p
        return hi

    return lower(k), 1 - lower(n - k)


def lines(path: Path) -> list[dict]:
    return [json.loads(l) for l in path.read_text().splitlines() if l.strip()] if path.exists() else []


def godot(script: str, *args: str) -> None:
    r = subprocess.run([GODOT, "--headless", "--audio-driver", "Dummy", "--path", str(ROOT / "game"), "-s", f"res://sim/dev/{script}.gd", "--", *args],
                       stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
    if r.returncode != 0 or "SCRIPT ERROR" in r.stderr:
        raise SystemExit(f"{script} {' '.join(args)}: exit {r.returncode}\n{r.stderr[-800:]}")


def slug(name: str) -> str:
    return "".join(c if c.isalnum() else "-" for c in name)


def make(out: Path, strip: str) -> Path:
    p = out / f"maps-{strip or 'whole'}.jsonl"
    if len(lines(p)) < MAPS:
        godot("make_maps", f"--seeds={SEEDS}", "--size=medium", f"--out={p}", *([f"--strip={strip}"] if strip else []))
    if len(lines(p)) != MAPS:
        raise SystemExit(f"{p} has {len(lines(p))} maps instead of {MAPS}")
    return p


def check_mirror(m: dict) -> None:
    """A half turn exchanges every playable item, including node amounts and yields."""
    w, h = m["width"], m["height"]
    rows = m["tiles"]
    if len(rows) != h or any(len(row) != w or row != rows[-1-i][::-1] for i, row in enumerate(rows)):
        raise ValueError(f"{m['name']}: asymmetric tiles")
    if len(m["starts"]) != 2 or m.get("frames", [[0, 0, 0], [0, 1, 1]]) != [[0, 0, 0], [0, 1, 1]]:
        raise ValueError(f"{m['name']}: wrong starts or frames")
    for field, size in (("starts", 0), ("resources", 1), ("masts", 1), ("sites", 3)):
        points = m[field]
        if not points or len(points) % 2 or any(
                dict(a, x=w - size - a["x"], y=h - size - a["y"]) != b
                for a, b in zip(points[::2], points[1::2])):
            raise ValueError(f"{m['name']}: asymmetric {field}")


def control_maps(arm: str) -> list[dict]:
    """Diagnostic layouts. The gen marker selects normal made-map discovery and pathfinding."""
    maps = []
    for i, name in enumerate(LAYOUTS):
        m = json.loads((ROOT / "game/data/maps" / f"{name}.json").read_text())
        check_mirror(m)
        if arm in ("mirror", "aligned"):
            m.update(name="mirror-" + name, tiles=["." * m["width"]] * m["height"],
                     frames=[[0, 0, 0], [0, 1, 1]], base="open", exits=[[], []],
                     gen={"control": name, "seed": i, "seats": 2, "teams": False})
            check_mirror(m)
        maps.append(m)
    return maps


def prepare_control(out: Path, arm: str) -> Path:
    path = out / f"maps-{arm}.jsonl"
    maps = control_maps(arm)
    if path.exists():
        if lines(path) != maps:
            raise ValueError(f"{path}: changed control layouts, use a new directory")
    else:
        path.write_text("".join(json.dumps(m) + "\n" for m in maps))
    return path


def run(what: str, out: Path, jobs: int) -> None:
    out.mkdir(parents=True, exist_ok=True)
    todo = []
    if what == "look":
        maps = make(out, "")
        for arm, tune in LOOK.items():
            for preset in ("boom", ""):
                for fac in ("hackers", "suits"):
                    p = out / f"look-{slug(arm)}-{preset or 'plain'}-{fac}.jsonl"
                    if len(lines(p)) < MAPS:
                        todo.append(("openings", f"--maps={maps}", "--way=both", "--minutes=4", "--every=60", f"--factions={fac}",
                                     f"--preset={preset}", f"--tune={tune}", f"--out={p}"))
    else:
        arms = [what] if what in STUDIES else list(PARTS)
        for arm in arms:
            control = arm in STUDIES
            maps = prepare_control(out, arm) if control else make(out, PARTS[arm])
            seeds = [f"--seeds={ROUNDS}", f"--seed-base={SEED_BASE}"] if control else ["--seeds=2"]
            if arm == "aligned":
                seeds.append("--align-first")
            for i in range(8):       # each part takes up its own file where it stopped
                todo.append(("map_matches", f"--maps={maps}", f"--out={out / ('won-' + slug(arm))}", f"--part={i}/8", *seeds, "--max=18000",
                             "--every=60", "--stagger=60", "--presets=rush,timing"))
    with ThreadPoolExecutor(jobs) as pool:
        for n, _ in enumerate(pool.map(lambda t: godot(*t), todo), 1):
            print(f"{n} of {len(todo)}", flush=True)
    short = [t[-1] for t in todo if t[0] == "openings" and len(lines(Path(t[-1].removeprefix("--out=")))) != MAPS]
    if what == "parts":
        short = [arm for arm in PARTS if sum(len(lines(p)) for p in out.glob(f"won-{slug(arm)}.[0-9]*")) != 4 * MAPS]
    if short:
        raise SystemExit(f"not all matches were played: {short}. Start it again, it goes on where it stopped.")


def axis(m: dict, s: int) -> str:
    """Along which of its own axes start s has its second field."""
    h, q = m["starts"][s], [q for q in m["sites"] if q["kind"] == "natural"][s]
    return "x" if (abs(q["x"] + 1.5 - h["x"]) > abs(q["y"] + 1.5 - h["y"])) != bool(m["frames"][s][0]) else "y"


def read_look(out: Path) -> str:
    maps = {d["map"]["name"]: d["map"] for d in lines(out / "maps-whole.jsonl")}
    if len(maps) != MAPS:
        raise ValueError(f"need {MAPS} whole maps, got {len(maps)}")
    lead = {}
    for arm in LOOK:
        for preset in ("boom", "plain"):
            for fac in ("hackers", "suits"):
                path = out / f"look-{slug(arm)}-{preset}-{fac}.jsonl"
                rows = lines(path)
                if len(rows) != MAPS or {d["map"] for d in rows} != set(maps):
                    raise ValueError(f"{path}: need one opening per map")
                for d in rows:
                    if (d["preset"] or "plain", d["faction"], d["tune"]) != (preset, fac, LOOK[arm]):
                        raise ValueError(f"{path}: wrong plan, faction or search order on {d['map']}")
                    if [len(row) for row in d["made"]] != [8, 8]:
                        raise ValueError(f"{path}: incomplete four-minute opening on {d['map']}")
                    lead[arm, d["map"], preset, fac] = [a - b for a, b in zip(*d["made"])]
    text = []
    for name, want in (("different sides", True), ("the same side", False)):
        up = n = 0
        shift = []
        by_map = defaultdict(int)
        for (arm, m, preset, fac), v in lead.items():
            if arm != "x first":
                continue
            a = [axis(maps[m], s) for s in (0, 1)]
            if (a[0] != a[1]) != want:
                continue
            sign = 1 if a[0] == "x" else -1        # on the check maps the sign means nothing
            d = sign * (v[-1] - lead["y first", m, preset, fac][-1])
            n += 1
            up += d > 0
            shift.append(d)
            by_map[m] += d
        if n:
            target = "the start with its field along x" if want else "start 0 for two x fields or start 1 for two y fields (control)"
            text.append(f"second fields on {name}: 'x first' instead of 'y first' moves the lead toward {target} in "
                        f"{up} of {n} cases ({shift.count(0)} ties), by {sum(shift) / n:+.0f} brass on average, by {sum(map(abs, shift)) / n:.0f} either way")
            # Four cases share a map. Keep the original count above, and check its direction once per map.
            positive = sum(x > 0 for x in by_map.values())
            nonzero = sum(x != 0 for x in by_map.values())
            text.append(f"  pooling the four cases on each map: {positive} of {nonzero} non-tied maps "
                        f"({len(by_map) - nonzero} ties, one-sided sign test {100 * tail(positive, nonzero):.1f}%)")
    gaps = {}
    for arm in LOOK:
        v = [x for k, x in lead.items() if k[0] == arm]
        if v:
            gaps[arm] = sum(abs(x[-1]) for x in v)
            text.append(f"{arm}: mean lead of the better start " + ", ".join(f"{sum(abs(x[i]) for x in v) / len(v):.0f}" for i in range(1, len(v[0]), 2))
                        + f" brass at the end of minutes 1, 2, 3, 4 ({len(v)} openings)")
    if gaps["as it is"]:
        text.append(f"knowing the second field reduces the mean absolute minute-four gap by {100 * (1 - gaps['known'] / gaps['as it is']):+.1f}%")
    return "\n".join(text)


def read_parts(out: Path) -> str:
    text = []
    whole = {}
    original = {}
    for arm, strip in PARTS.items():
        by = defaultdict(dict)
        suffix = "-without-" + strip if strip else ""
        for p in sorted(out.glob(f"won-{slug(arm)}.[0-9]*")):
            for w in lines(p):
                if not w["map"].endswith(suffix) or w["turn"] not in (0, 1) or w["won"] not in (-1, 0, 1):
                    raise ValueError(f"{p}: wrong map variant, turn or winner")
                key = w["map"].removesuffix(suffix), w["k"], w["preset"], w["faction"]
                if w["turn"] in by[key]:
                    raise ValueError(f"{p}: repeated turn for {key}")
                by[key][w["turn"]] = w["won"]
        if len(by) != 2 * MAPS or any(len(v) != 2 for v in by.values()) or (strip and by.keys() != whole.keys()):
            raise ValueError(f"{arm}: need the same {2 * MAPS} complete pairs in each arm")
        pairs = {key: v[0] == v[1] if min(v.values()) >= 0 else None for key, v in by.items()}
        same, decided = sum(x is True for x in pairs.values()), sum(x is not None for x in pairs.values())
        text.append(f"{arm}: the same start won both in {same} of {decided} pairs (one-sided {100 * tail(same, decided):.1f}%), "
                    f"pairs without two winners: {len(pairs) - decided}")
        text.append(pair_counts(by))
        if not strip:
            whole = pairs
            original = by
            continue
        # Losing significance in one arm alone need not mean a difference between the arms.
        common = [(whole[k], x) for k, x in pairs.items() if x is not None and whole[k] is not None]
        lost, gained = common.count((True, False)), common.count((False, True))
        text.append(f"  of {len(common)} pairs decided in both versions, {lost} went from same to split and {gained} from split to same "
                    f"(paired one-sided {100 * tail(lost, lost + gained):.1f}%)")
        games = [(original[k][t], w) for k, v in by.items() for t, w in v.items() if min(original[k][t], w) >= 0]
        flipped = sum(bool(whole[k] and pairs[k] and original[k][0] != v[0]) for k, v in by.items())
        text.append(f"  winner changed in {sum(a != b for a, b in games)} of {len(games)} comparable games, "
                    f"opposite start swept both in {flipped} pairs")
    return "\n".join(text)


def pair_counts(by: dict) -> str:
    """Each row is indexed by turn. The seat winning a two-seat game is start XOR turn."""
    winners = [(turn, w) for pair in by.values() for turn, w in pair.items() if w >= 0]
    complete = [(v[0], v[1]) for v in by.values() if min(v.values()) >= 0]
    n = len(complete)
    k = sum(a == b for a, b in complete)
    lo, hi = interval(k, n)
    return (f"  start 0 won {sum(w == 0 for _, w in winners)}/{len(winners)}, "
            f"seat 0 won {sum(t == w for t, w in winners)}/{len(winners)}. "
            f"Both wins by start 0/1: {complete.count((0, 0))}/{complete.count((1, 1))}, "
            f"by seat 0/1: {complete.count((0, 1))}/{complete.count((1, 0))}. "
            f"Repeat rate, exact 95% interval assuming independent pairs: {lo:.1%} to {hi:.1%}")


def control_rows(out: Path, arm: str) -> list[dict]:
    maps = control_maps(arm)
    if lines(out / f"maps-{arm}.jsonl") != maps:
        raise ValueError(f"{arm}: missing or changed control layouts")
    expected = {}
    for k in range(ROUNDS):
        for i, m in enumerate(maps):
            for turn in range(2):
                expected[m["name"], k, turn] = (SEED_BASE + 2 * (k * len(maps) + i) + turn,
                                                ("rush", "timing")[(i + k // 2) % 2],
                                                ("hackers", "suits")[(k + i // 2) % 2])
    rows = []
    for path in sorted(out.glob(f"won-{arm}.[0-9]*")):
        for w in lines(path):
            key = w["map"], w["k"], w["turn"]
            if expected.pop(key, None) != (w["seed"], w["preset"], w["faction"]):
                raise ValueError(f"{path}: duplicate or unexpected control game {key}")
            won, ready = w["won"], w["first_ready"]
            if ((w["level"], w["every"], w["stagger"], w["cap"]) != ("hard", 60, 60, 18000)
                    or w["starts"] != 2 or w["teams"] or won not in (-1, 0, 1) or len(ready) != 2
                    or not all(0 <= t < 60 for t in ready) or not 0 < w["ticks"] <= 18000
                    or (w["reason"] == "tick_cap" and w["ticks"] != 18000)):
                raise ValueError(f"{path}: invalid control result {key}")
            if arm == "aligned":
                drawn = w["drawn"]
                if (len(drawn) != 2 or not all(0 <= t < 60 for t in drawn) or ready != [min(drawn)] * 2
                        or w["second_ready"] != [t + 61 for t in drawn]):
                    raise ValueError(f"{path}: changed later schedule {key}")
            elif "drawn" in w:
                raise ValueError(f"{path}: unexpected aligned game {key}")
            rows.append(w)
    if expected:
        raise ValueError(f"{arm}: missing {len(expected)} games")
    return sorted(rows, key=lambda w: w["seed"])


def timing_report(rows: list[dict]) -> str:
    """Earlier bot wins by opening gap. Order of first_ready is seat, made and army are physical start."""
    games = []
    for w in rows:
        a, b = w["first_ready"]
        if w["won"] < 0 or a == b:
            continue
        seat = int(b < a)
        s = seat ^ w["turn"]
        game = dict(w, gap=abs(b - a), early_seat=seat, early_start=s, early_win=int(w["won"] == s))
        for field in ("made", "army"):
            if w.get(field) and all(w[field]):
                game[field + "_lead"] = w[field][s][0] - w[field][1 - s][0]
        games.append(game)
    if not games:
        return "  No decided games with unequal opening ticks."

    def wins(group):
        return f"{sum(w['early_win'] for w in group)}/{len(group)}"

    n = len(games)
    k = sum(w["early_win"] for w in games)
    lo, hi = interval(k, n)
    text = [f"  Earlier wins {k}/{n}, exact 95% interval {lo:.1%} to {hi:.1%}, one-sided p={tail(k, n):.6f}."]
    for low, high in ((1, 10), (11, 20), (21, 30), (31, 59)):
        group = [w for w in games if low <= w["gap"] <= high]
        if not group:
            continue
        line = f"  {low}-{high} ticks: {wins(group)}"
        if all("made_lead" in w for w in group):
            line += f", mean brass lead at minute one {mean(w['made_lead'] for w in group):+.2f}"
        text.append(line)
    # Positive linear trend in the raw gaps. Standardise the covariance under
    # random assignment of the observed total number of wins to these gaps.
    centre = mean(w["gap"] for w in games)
    ss = sum((w["gap"] - centre)**2 for w in games)
    if ss and 0 < k < n:
        cross = sum((w["gap"] - centre) * w["early_win"] for w in games)
        z = cross / math.sqrt(ss * k * (n - k) / (n * (n - 1)))
        text.append(f"  Slope {1000 * cross / ss:+.2f} percentage points per 10 ticks, "
                    f"positive trend p≈{.5 * math.erfc(z / math.sqrt(2)):.3f}.")
    for field in ("early_seat", "early_start", "faction", "preset", "map"):
        by = defaultdict(list)
        for w in games:
            by[w[field]].append(w)
        text.append(f"  {field}: " + ", ".join(f"{v} {wins(g)}" for v, g in sorted(by.items())))
    for field in ("made", "army"):
        groups = defaultdict(list)
        for w in games:
            d = w.get(field + "_lead")
            if d is not None:
                groups["level" if not d else "ahead" if d > 0 else "behind"].append(w)
        if groups:
            text.append(f"  Earlier bot at minute one ({field}): " + ", ".join(
                f"{v} {wins(g)}" for v, g in sorted(groups.items())))
    return "\n".join(text)


def compare_timing(baseline: list[dict], rows: list[dict]) -> str:
    """Track wins by the original early seat on matched game seeds, even after alignment."""
    old = {w["seed"]: w for w in baseline}
    if len(old) != len(baseline) or sorted(old) != sorted(w["seed"] for w in rows):
        raise ValueError("expected the same unique seeds in both arms")
    lost = gained = retained = neither = ties = draws = 0
    for w in rows:
        base = old[w["seed"]]
        if (any(base[f] != w[f] for f in ("turn", "k", "faction", "preset"))
                or base["map"] != "mirror-" + w["map"].removeprefix("mirror-")
                or w.get("drawn", w["first_ready"]) != base["first_ready"]):
            raise ValueError(f"unmatched games on seed {w['seed']}")
        a, b = base["first_ready"]
        if a == b:
            if "drawn" in w and base["hash"] != w["hash"]:
                raise ValueError(f"tied opening changed hash on seed {w['seed']}")
            ties += 1
        elif min(base["won"], w["won"]) < 0:
            draws += 1
        else:
            s = int(b < a) ^ w["turn"]
            before, after = base["won"] == s, w["won"] == s
            lost += before and not after
            gained += after and not before
            retained += before and after
            neither += not before and not after
    return (f"  Original early side on {lost + gained + retained + neither} comparable seeds: "
            f"won both {retained}, lost both {neither}, lost a win {lost}, gained a win {gained}. "
            f"One-sided paired p for fewer wins={tail(lost, lost + gained):.5f}. "
            f"Excluded {ties} equal openings and {draws} other seeds with draws.")


def read_control(out: Path, arm: str, mirror: Path | None = None) -> str:
    rows = control_rows(out, arm)
    pairs = defaultdict(dict)
    early_starts = defaultdict(list)
    first_wins = first_games = simultaneous = draws = 0
    for w in rows:
        key = w["map"], w["k"]
        won, ready = w["won"], w["first_ready"]
        pairs[key][w["turn"]] = won
        if ready[0] != ready[1]:
            early_starts[key].append(w["turn"] ^ int(ready[1] < ready[0]))
        if won < 0:
            draws += 1
        elif ready[0] == ready[1]:
            simultaneous += 1
        else:
            first_games += 1
            first_wins += (won ^ w["turn"]) == int(ready[1] < ready[0])
    if arm == "aligned":
        report = f"aligned: {simultaneous} decided games, {draws} draws.\n" + pair_counts(pairs)
        if mirror is None:
            return report + "\n  Supply --mirror DIR to compare the same seeds."
        return report + "\n" + compare_timing(control_rows(mirror, "mirror"), rows)
    complete = [p for p in pairs.values() if min(p.values()) >= 0]
    n = len(complete)
    k = sum(p[0] == p[1] for p in complete)
    p = min(1., 2 * tail(max(k, n - k), n))
    same_early = sum(a[0] == a[1] for a in early_starts.values() if len(a) == 2)
    staggered = sum(len(a) == 2 for a in early_starts.values())
    cutoff = next((j for j in range(n + 1) if 2 * tail(j, n) <= .05), None)
    limits = f"at most {n - cutoff} or at least {cutoff}" if cutoff else "too few pairs"
    extra = [timing_report(rows)]
    for same in (True, False):
        group = [pairs[key] for key, a in early_starts.items()
                 if len(a) == 2 and (a[0] == a[1]) == same and min(pairs[key].values()) >= 0]
        extra.append(f"  First decision {'at the same start' if same else 'at opposite starts'}: "
                     f"{sum(p[0] == p[1] for p in group)}/{len(group)} repeated the winning start.")
    if arm == "hand" and mirror is not None:
        extra.append(compare_timing(control_rows(mirror, "mirror"), rows))
    return "\n".join([f"{arm}: {k} of {n} complete pairs repeated the start ({draws} drawn games in {len(pairs)} pairs). "
                      f"Two-sided p={p:.5f}, 5% cutoffs: {limits}.",
                      pair_counts(pairs),
                      f"  Earlier seat won {first_wins}/{first_games} decided games with a head start, "
                      f"{simultaneous} simultaneous starts in decided games.",
                      f"  Same start got the first decision twice in {same_early}/{staggered} pairs with no tied opening tick.",
                      *extra])


def main() -> int:
    a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    a.add_argument("do", choices=["run", "read"])
    a.add_argument("what", choices=["look", "parts", *STUDIES])
    a.add_argument("--out", type=Path, required=True)
    a.add_argument("--mirror", type=Path, help="original mirror result directory for matched comparisons")
    a.add_argument("--jobs", type=int, default=2)
    o = a.parse_args()
    if o.do == "run":
        run(o.what, o.out.resolve(), o.jobs)
    if o.what in STUDIES:
        print(read_control(o.out, o.what, o.mirror))
    else:
        print({"look": read_look, "parts": read_parts}[o.what](o.out))
    return 0


if __name__ == "__main__":
    sys.exit(main())
