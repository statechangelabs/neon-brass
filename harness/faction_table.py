#!/usr/bin/env python3
"""Every side against every other: win rates of the same bot playing both, with the rule for stopping fixed beforehand.

A plan file is written once, before the first match, and never changed after it: which sides, maps and bot, how many
matches between two looks at the result, how many looks, and the bounds. Every pairing is played in pairs of matches on the
same map and seed with the sides exchanged. After each look the interval is drawn with that look's own bound (O'Brien and
Fleming: wide early, narrow at the end), so looking several times does not find differences that are not there. A pairing
is closed as "fine" when its interval lies inside the fair band, as "off" when it lies outside, and after the last look.

    python3 harness/faction_table.py plan harness/batches/table1.json --maps canal_cross,district_two --airships
    python3 harness/faction_table.py run harness/batches/table1.json --minutes 60       # goes on where it stopped
    python3 harness/faction_table.py show harness/batches/table1.json

Both bots of a match wait equally long between two decisions, and every seed has a wait of its own. At one wait for all, the
matches of a pairing on one map are one match until the first shots, whatever their seed, and count for less than they seem.

The table says how these bots play the sides, not how people or models would. Stdlib only."""
import argparse
import itertools
import json
import math
import os
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
FACTIONS = [f for f in json.loads((ROOT / "game/data/v2/factions.json").read_text()) if not f.startswith("_")]
# O'Brien-Fleming bounds for so many looks at equal steps: 5% in all, two-sided (tests/test_faction_table.py checks that by
# simulation).
BOUNDS = {1: [1.960], 2: [2.797, 1.977], 3: [3.471, 2.454, 2.004], 4: [4.048, 2.862, 2.337, 2.024]}
NOTE = "How these bots play the sides, not how people or models would."


def plan(a) -> dict:
    return {"about": "Written before the first match; do not change it afterwards (harness/faction_table.py).", "id": Path(a.file).stem,
            "sides": a.sides.split(","), "maps": a.maps.split(","), "bot": a.bot, "seeds_per_look": a.seeds, "looks": a.looks,
            "bounds": BOUNDS[a.looks], "band": [0.4, 0.6], "first_seed": a.first_seed, "max_ticks": a.max_ticks,
            "airships": a.airships, "waits": [int(x) for x in a.waits.split("..")], **({"only": a.only} if a.only else {}), **({"tune": json.loads(a.tune)} if a.tune else {})}


def wait(pl: dict, look: int, k: int) -> int:
    """The decision wait of the k-th seed of a look: every seed of the plan has another one, and every look goes over the whole range."""
    lo, hi = pl["waits"]
    return lo + round((k * pl["looks"] + look) * (hi - lo) / max(1, pl["seeds_per_look"] * pl["looks"] - 1))


def batch(pl: dict, a: str, b: str, look: int) -> dict:
    """The matches of one look at a against b: every map, its seeds, both ways round."""
    bot = {"type": "scripted", "level": pl["bot"], **({"tune": pl["tune"]} if pl.get("tune") else {})}
    s0 = pl["first_seed"] + look * pl["seeds_per_look"]
    base = {"ruleset": "v2", "time_mode": "fast", "max_ticks": pl["max_ticks"], "trace_lean": True, **({"airships": True} if pl["airships"] else {})}
    out = {"batch_id": f"{pl['id']}__{a}_{b}__{look + 1}", "base_config": base, "seeds": list(range(s0, s0 + pl["seeds_per_look"])),
           "pairings": [{"name": m, "p0": bot, "p1": bot, "config": {"map": m}, "factions": [[a, b], [b, a]]} for m in pl["maps"]]}
    if "waits" in pl:   # the plans of round 1 have none
        seats = [{**bot, "tune": {**bot.get("tune", {}), "every": wait(pl, look, k)}} for k in range(pl["seeds_per_look"])]
        out["pairings"] = [{**p, "p0": t, "p1": t, "seeds": [s0 + k]} for p in out["pairings"] for k, t in enumerate(seats)]
    return out


def points(rows: list, a: str) -> list:
    """a's score (win 1, draw 1/2) of each pair of exchanged matches, as their mean."""
    pair = {}
    for m in rows:
        s = m.get("summary") or {}
        if m.get("status", "ok") != "ok" or "winner" not in s:
            continue
        fac, w = m["factions"], int(s["winner"])
        pair.setdefault((m["pairing"], m["seed"]), []).append(0.5 if not 0 <= w < 2 else float(fac[w] == a))
    return [sum(v) / 2 for v in pair.values() if len(v) == 2]


def state(pts: list, looks_done: int, pl: dict) -> dict:
    """Win rate, half width of the interval at this look, and whether the pairing is closed."""
    n = len(pts)
    if n < 2:
        return {"n": 0, "p": 0.5, "se": 0.25, "half": 0.5, "closed": ""}
    p = sum(pts) / n
    sd = math.sqrt(sum((x - p) ** 2 for x in pts) / (n - 1))
    se = max(sd, 0.5 / math.sqrt(2 * n)) / math.sqrt(n)   # a clean sweep is not certainty
    half = pl["bounds"][looks_done - 1] * se
    lo, hi = p - half, p + half
    closed = "fine" if lo >= pl["band"][0] and hi <= pl["band"][1] else ("off" if hi < pl["band"][0] or lo > pl["band"][1] else "")
    return {"n": 2 * n, "p": p, "se": se, "half": half, "closed": closed or ("open" if looks_done >= pl["looks"] else "")}


def load(pl: dict, out: Path, a: str, b: str) -> tuple:
    rows, done = [], 0
    for k in range(pl["looks"]):
        f = out / f"{pl['id']}__{a}_{b}__{k + 1}" / "manifest.json"
        played = json.loads(f.read_text())["matches"] if f.exists() else []
        if len(played) < 2 * len(pl["maps"]) * pl["seeds_per_look"]:
            break     # not begun, or cut off in the middle: the manifest is written after every match
        rows += played
        done += 1
    return rows, done


def pairs(pl: dict) -> list:
    return [ab for ab in itertools.combinations(pl["sides"], 2) if pl.get("only", ab[0]) in ab]


def run(pl: dict, out: Path, minutes: float) -> None:
    t0 = time.time()
    while True:
        todo = []
        for a, b in pairs(pl):
            rows, done = load(pl, out, a, b)
            if done < pl["looks"] and (done == 0 or not state(points(rows, a), done, pl)["closed"]):
                todo.append((done, a, b))
        if not todo or time.time() - t0 > minutes * 60:
            break
        done, a, b = min(todo)
        bt = batch(pl, a, b, done)
        f = out / f"{bt['batch_id']}.batch.json"
        out.mkdir(parents=True, exist_ok=True)
        f.write_text(json.dumps(bt, indent=1))
        r = subprocess.run([sys.executable, str(HERE / "run_batch.py"), str(f), "--out", str(out), "--parallel", os.environ.get("GAME_JOBS", "2"),
                            "--no-import", "--resume"], capture_output=True, text=True)
        rows, now = load(pl, out, a, b)
        if now <= done:
            sys.exit(f"{bt['batch_id']} did not finish:\n{(r.stdout + r.stderr)[-1500:]}")
        s = state(points(rows, a), now, pl)
        print(f"{a} against {b}, look {now}: {100 * s['p']:.0f}% ± {100 * s['half']:.0f} in {s['n']} matches {s['closed']}", flush=True)
    show(pl, out)


def show(pl: dict, out: Path) -> None:
    sides = pl["sides"]
    st = {}
    for a, b in pairs(pl):
        rows, done = load(pl, out, a, b)
        s = state(points(rows, a), max(1, done), pl)
        st[a, b] = s
        st[b, a] = {**s, "p": 1 - s["p"]}
    print(f"\nWin rate of the side on the left, in percent. {NOTE}\n")
    print("| |" + "".join(f" {b} |" for b in sides) + " all |\n|---|" + "---|" * (len(sides) + 1))
    for a in sides:
        cells, ps, vs = [], [], []
        for b in sides:
            s = st.get((a, b))
            if s is None:
                cells.append("·")
                continue
            cells.append(f"{100 * s['p']:.0f} ± {100 * s['half']:.0f} ({s['n']}{', ' + s['closed'] if s['closed'] else ''})" if s["n"] else "not played")
            if s["n"]:
                ps.append(s["p"])
                vs.append(s["se"] ** 2)
        k = len(ps)
        cells.append(f"**{100 * sum(ps) / k:.0f} ± {196 * math.sqrt(sum(vs)) / k:.0f}**" if k else "")
        print(f"| {a} | " + " | ".join(cells) + " |")
    lo, hi = pl["band"]
    print(f"\nfine: the interval lies between {100 * lo:.0f} and {100 * hi:.0f}. off: it lies outside. open: all matches played, still undecided."
          f" The intervals count the {pl['looks']} looks at the result.")


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("plan")
    p.add_argument("file")
    p.add_argument("--sides", default=",".join(FACTIONS))
    p.add_argument("--maps", default="canal_cross,district_two,long_haul,frontier,roundhouse")
    p.add_argument("--bot", default="hard")
    p.add_argument("--seeds", type=int, default=5, help="per map and look; a look has 2 x maps x seeds matches")
    p.add_argument("--looks", type=int, default=4, choices=sorted(BOUNDS))
    p.add_argument("--first-seed", type=int, default=5000)
    p.add_argument("--max-ticks", type=int, default=24000)
    p.add_argument("--airships", action="store_true")
    p.add_argument("--waits", default="12..31", help="ticks between two decisions, the same for both bots, spread over the seeds")
    p.add_argument("--only", default="", help="only the pairings of this side")
    p.add_argument("--tune", default="", help='bot settings to try, for both seats: \'{"suits": {"airships": 1}}\' (docs/ai.md)')
    for name in ("run", "show"):
        q = sub.add_parser(name)
        q.add_argument("file")
        q.add_argument("--out", default=str(ROOT / "traces"))
        if name == "run":
            q.add_argument("--minutes", type=float, default=60)
    a = ap.parse_args(argv)
    f = Path(a.file)
    if a.cmd == "plan":
        if f.exists():
            sys.exit(f"{f} exists: a plan is not changed once it is written")
        f.write_text(json.dumps(plan(a), indent=1) + "\n")
        print(f"{f}: {len(pairs(json.loads(f.read_text())))} pairings, at most {2 * a.seeds * len(a.maps.split(',')) * a.looks} matches each")
        return 0
    pl = json.loads(f.read_text())
    run(pl, Path(a.out), a.minutes) if a.cmd == "run" else show(pl, Path(a.out))
    return 0


if __name__ == "__main__":
    sys.exit(main())
