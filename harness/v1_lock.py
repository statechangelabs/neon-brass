#!/usr/bin/env python3
"""Ruleset v1 lock: proves that v2 work leaves v1 (sim + scripted bots) bit-for-bit unchanged.

    python3 harness/v1_lock.py record              # write harness/v1_lock.json from the current code
    python3 harness/v1_lock.py check               # rerun the same matches, compare final hashes, ticks, winners
    python3 harness/v1_lock.py check --replays traces/league_v2c/replays --n 40   # also re-verify recorded replays
    python3 harness/v1_lock.py check --set v2      # the same for two-player v2 matches (harness/v2_lock.json)

The match set mixes the easy/normal/hard levels and six tuned league variants (one per archetype, from
harness/batches/league_v2c.json), both faction orders, on fixed seeds. A config with no "ruleset" key is v1. Any
difference in a final state hash means the v1 sim or a v1 bot changed behaviour. Stdlib only.

--set v2 covers two-player v2 matches on every two-player map: levels, presets, friction and mechs. It also compares the whole
trace (every observation, order, result and reward; only times and paths are left out), so work that must leave
two-player v2 alone, such as matches of three and four seats, can show that it does. v2 is not frozen: a change meant to alter
two-player v2 records the set again in the same commit and says why.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
sys.path.insert(0, str(HERE))
from common import find_godot  # noqa: E402

LOCKS = {"v1": HERE / "v1_lock.json", "v2": HERE / "v2_lock.json"}
SEEDS = (11, 23, 47)
LEVEL_PAIRS = (("hard", "normal"), ("normal", "easy"), ("hard", "hard"), ("normal", "normal"))
VARIANT_BATCH = HERE / "batches" / "league_v2c.json"
VARIANT_ARCHETYPES = ("rush", "boom", "tank", "turtle", "raider", "allin")


def matches() -> list[dict]:
    out = []
    for a, b in LEVEL_PAIRS:
        for order in (("hackers", "suits"), ("suits", "hackers")):
            for s in SEEDS:
                out.append({"id": f"{a}-{b}-{order[0][0]}{order[1][0]}-{s}", "seed": s, "factions": list(order),
                            "p": [{"type": "scripted", "level": a}, {"type": "scripted", "level": b}]})
    batch = json.loads(VARIANT_BATCH.read_text())
    picked = {}
    for v in batch["variants"]:
        if v.get("archetype") in VARIANT_ARCHETYPES and v["archetype"] not in picked:
            picked[v["archetype"]] = v
    for i, arch in enumerate(VARIANT_ARCHETYPES):
        v = picked[arch]
        for order in (("hackers", "suits"), ("suits", "hackers")):
            s = SEEDS[i % len(SEEDS)]
            out.append({"id": f"{v['name']}-normal-{order[0][0]}{order[1][0]}-{s}", "seed": s, "factions": list(order),
                        "p": [{"type": "scripted", "level": "normal", "variant": v["name"], "tune": v["tune"]},
                              {"type": "scripted", "level": "normal"}]})
    return out


def matches_v2() -> list[dict]:
    hs, sh, hh, ss = ("hackers", "suits"), ("suits", "hackers"), ("hackers", "hackers"), ("suits", "suits")
    rows = [("district_two", 11, hs, "hard", "normal", {}), ("district_two", 23, sh, "outpost", "swarm", {}),
            ("district_two", 47, hs, "overclock", "fortress", {}), ("district_two", 11, ss, "drone_wing", "turtle", {}),
            ("canal_cross", 23, hs, "mast", "mast", {}), ("canal_cross", 47, sh, "rush", "boom", {}),
            ("canal_cross", 11, hh, "raiders", "harass", {}), ("canal_cross", 23, sh, "adaptive", "bulwark", {}),
            ("long_haul", 47, hs, "tycoon", "timing", {}), ("long_haul", 11, sh, "hard", "hard", {}),
            ("frontier", 23, hs, "outpost", "tycoon", {}), ("frontier", 47, sh, "bulwark", "raiders", {}),
            ("pool", 12, hs, "hard", "hard", {"friction": "high"}), ("pool", 13, sh, "easy", "normal", {"friction": "low"}),
            ("district_two", 23, hs, "mech", "hard", {"mechs": True})]

    def ctl(name: str) -> dict:
        if name in ("easy", "normal", "hard"):
            return {"type": "scripted", "level": name}
        if name == "mech":
            return {"type": "scripted", "level": "hard", "mech_loadout": [["lance", "plating"], ["gatling"]]}
        return {"type": "scripted", "level": "hard", "preset": name}

    return [{"id": f"{mp}-{a}-{b}-{f[0][0]}{f[1][0]}-{s}" + "".join(f"-{k}" for k in ex), "seed": s, "factions": list(f),
             "p": [ctl(a), ctl(b)], "config": {"ruleset": "v2", "map": mp, "trace_lean": False, **ex}}
            for mp, s, f, a, b, ex in rows]


def trace_digest(path: Path) -> str:
    """Everything a trace says about the match, without wall-clock times, paths and the commit."""
    drop = {"git_sha", "wall_ms", "latency_ms", "avg_latency_ms", "trace_path", "replay_path"}

    def clean(v):
        if isinstance(v, dict):
            return {k: clean(x) for k, x in v.items() if k not in drop}
        return [clean(x) for x in v] if isinstance(v, list) else v

    h = hashlib.sha256()
    with path.open() as f:
        for line in f:
            h.update(json.dumps(clean(json.loads(line)), sort_keys=True).encode())
    return h.hexdigest()[:16]


def run_one(godot: str, m: dict, tmp: Path) -> dict:
    cfg = {"seed": m["seed"], "map": "res://data/maps/district_one.json", "max_ticks": 36000, "time_mode": "fast",
           "headless": True, "trace_lean": True,
           "players": [{"faction": f, "controller": c} for f, c in zip(m["factions"], m["p"])], **m.get("config", {})}
    cp = tmp / f"{m['id']}.json"
    cp.write_text(json.dumps(cfg))
    r = subprocess.run([godot, "--headless", "--path", str(ROOT / "game"), "-s", "res://runner/cli_main.gd", "--",
                        f"--match={cp}", f"--trace={tmp / (m['id'] + '.jsonl')}", f"--match-id={m['id']}"],
                       capture_output=True, text=True, timeout=3600)
    for line in reversed(r.stdout.splitlines()):
        if line.startswith("{") and "final_hash_hex" in line:
            s = json.loads(line)
            out = {"hash": s["final_hash_hex"], "ticks": s["ticks"], "winner": s["winner"]}
            if "config" in m:
                tr = tmp / (m["id"] + ".jsonl")
                out["trace"] = trace_digest(tr)
                tr.unlink()
            return out
    return {"error": (r.stdout + r.stderr)[-400:]}


def run_all(godot: str, parallel: int, ms: list[dict]) -> dict:
    with tempfile.TemporaryDirectory() as d, ThreadPoolExecutor(parallel) as ex:
        res = list(ex.map(lambda m: run_one(godot, m, Path(d)), ms))
    return {m["id"]: r for m, r in zip(ms, res)}


def verify_replays(godot: str, rdir: Path, n: int, parallel: int) -> list[str]:
    files = sorted(rdir.glob("*.replay.json"))[:n]

    def one(f: Path) -> str | None:
        r = subprocess.run([godot, "--headless", "--path", str(ROOT / "game"), "-s", "res://runner/cli_main.gd", "--",
                            f"--verify-replay={f}"], capture_output=True, text=True, timeout=600)
        ok = r.returncode == 0 and '"ok":true' in r.stdout.replace(" ", "")
        return None if ok else f"{f.name}: {(r.stdout + r.stderr).strip()[-300:]}"

    with ThreadPoolExecutor(parallel) as ex:
        bad = [x for x in ex.map(one, files) if x]
    print(f"replays verified: {len(files) - len(bad)}/{len(files)}")
    return bad


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("cmd", choices=("record", "check"))
    ap.add_argument("--godot", default=None)
    ap.add_argument("--set", choices=tuple(LOCKS), default="v1", help="which matches: v1 (frozen) or two-player v2")
    ap.add_argument("--only", default="", help="check only the matches whose id contains this text")
    ap.add_argument("--parallel", type=int, default=int(os.environ.get("GAME_JOBS", 6)))
    ap.add_argument("--replays", default="", help="also verify *.replay.json files in this directory")
    ap.add_argument("--n", type=int, default=40, help="replays to verify")
    a = ap.parse_args(argv)
    godot = find_godot(a.godot)
    if not godot:
        raise SystemExit("godot not found")
    lock = LOCKS[a.set]
    ms = [m for m in (matches() if a.set == "v1" else matches_v2()) if a.only in m["id"]]
    got = run_all(godot, a.parallel, ms)
    errs = {k: v for k, v in got.items() if "error" in v}
    if errs:
        for k, v in errs.items():
            print(f"ERROR {k}: {v['error']}")
        return 2
    if a.cmd == "record":
        doc = "harness/v1_lock.py record; final state per v1 match" if a.set == "v1" else \
            "harness/v1_lock.py record --set v2; final state and trace digest per two-player v2 match"
        if a.only:
            raise SystemExit("--only is for check: a lock is recorded whole")
        lock.write_text(json.dumps({"_doc": doc, "matches": got}, indent=1, sort_keys=True) + "\n")
        print(f"recorded {len(got)} {a.set} matches -> {lock}")
        rc = 0
    else:
        want = {k: v for k, v in json.loads(lock.read_text())["matches"].items() if a.only in k}
        diff = [k for k in want if want[k] != got.get(k)]
        for k in diff:
            print(f"MISMATCH {k}: locked {want[k]} now {got.get(k)}")
        print(f"{a.set} lock: {len(want) - len(diff)}/{len(want)} matches identical")
        rc = 1 if diff else 0
    if a.replays:
        bad = verify_replays(godot, Path(a.replays), a.n, a.parallel)
        for b in bad:
            print("REPLAY FAIL", b)
        rc = rc or (1 if bad else 0)
    return rc


if __name__ == "__main__":
    raise SystemExit(main())
