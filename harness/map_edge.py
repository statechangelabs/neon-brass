#!/usr/bin/env python3
"""Why is one start of a made map better than the other? Two experiments (docs/generated-maps.md, "What gives a start its edge").

    python3 harness/map_edge.py run  look  --out DIR --jobs 8     # 320 openings of four minutes
    python3 harness/map_edge.py run  parts --out DIR --jobs 8     # 320 matches of 15 minutes at most
    python3 harness/map_edge.py read look  --out DIR              # what came out, by the rules below

Both use the 20 maps of the seeds 4200 to 4219 (normal size, two players), which no earlier test has seen, and scripted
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
  If it is still there without both, it does not come from the ground, but from the bot or the simulation.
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

ROOT = Path(__file__).resolve().parent.parent
GODOT = os.environ.get("GODOT", "godot")
SEEDS = "4200..4219"
MAPS = 20
LOOK = {"as it is": "", "x first": "look_first:1", "y first": "look_first:2", "known": "look_knows:1"}
PARTS = {"whole": "", "without homes' walls": "homes", "without the city": "city", "without both": "all"}


def tail(k: int, n: int) -> float:
    """The chance of k or more of n by luck."""
    return sum(math.comb(n, i) for i in range(k, n + 1)) / 2 ** n


def lines(path: Path) -> list[dict]:
    return [json.loads(l) for l in path.read_text().splitlines() if l.strip()] if path.exists() else []


def godot(script: str, *args: str) -> None:
    r = subprocess.run([GODOT, "--headless", "--path", str(ROOT / "game"), "-s", f"res://sim/dev/{script}.gd", "--", *args],
                       stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
    if r.returncode != 0:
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
        for arm, strip in PARTS.items():
            maps = make(out, strip)
            for i in range(8):       # each part takes up its own file where it stopped
                todo.append(("map_matches", f"--maps={maps}", f"--out={out / ('won-' + slug(arm))}", f"--part={i}/8", "--seeds=2", "--max=18000",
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
    lead = {}
    for arm in LOOK:
        for preset in ("boom", "plain"):
            for fac in ("hackers", "suits"):
                for d in lines(out / f"look-{slug(arm)}-{preset}-{fac}.jsonl"):
                    lead[arm, d["map"], preset, fac] = [a - b for a, b in zip(*d["made"])]
    text = []
    for name, want in (("different sides", True), ("the same side", False)):
        up = n = 0
        shift = []
        for (arm, m, preset, fac), v in lead.items():
            if arm != "x first" or ("y first", m, preset, fac) not in lead:
                continue
            a = [axis(maps[m], s) for s in (0, 1)]
            if (a[0] != a[1]) != want:
                continue
            sign = 1 if a[0] == "x" else -1        # on the check maps the sign means nothing
            d = sign * (v[-1] - lead["y first", m, preset, fac][-1])
            n += 1
            up += d > 0
            shift.append(d)
        if n:
            text.append(f"second fields on {name}: 'x first' instead of 'y first' moves the lead toward the start with its field along x in "
                        f"{up} of {n} cases (luck: {100 * tail(up, n):.1f}%), by {sum(shift) / n:+.0f} brass on average, by {sum(map(abs, shift)) / n:.0f} either way")
    for arm in LOOK:
        v = [x for k, x in lead.items() if k[0] == arm]
        if v:
            text.append(f"{arm}: mean lead of the better start " + ", ".join(f"{sum(abs(x[i]) for x in v) / len(v):.0f}" for i in range(1, len(v[0]), 2))
                        + f" brass at the end of minutes 1, 2, 3, 4 ({len(v)} openings)")
    return "\n".join(text)


def read_parts(out: Path) -> str:
    text = []
    for arm in PARTS:
        by = defaultdict(dict)
        for p in sorted(out.glob(f"won-{slug(arm)}.[0-9]*")):
            for w in lines(p):
                by[w["map"], w["k"]][w["turn"]] = w["won"]
        pairs = [v for v in by.values() if len(v) == 2 and min(v.values()) >= 0]
        same = sum(v[0] == v[1] for v in pairs)
        if by:
            text.append(f"{arm}: the same start won both in {same} of {len(pairs)} pairs (luck: {100 * tail(same, len(pairs)):.1f}%), "
                        f"{sum(len(v) == 2 for v in by.values()) - len(pairs)} pairs with an undecided match")
    return "\n".join(text)


def main() -> int:
    a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    a.add_argument("do", choices=["run", "read"])
    a.add_argument("what", choices=["look", "parts"])
    a.add_argument("--out", type=Path, required=True)
    a.add_argument("--jobs", type=int, default=2)
    o = a.parse_args()
    if o.do == "run":
        run(o.what, o.out.resolve(), o.jobs)
    print({"look": read_look, "parts": read_parts}[o.what](o.out.resolve()))
    return 0


if __name__ == "__main__":
    sys.exit(main())
