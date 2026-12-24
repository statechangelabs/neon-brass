#!/usr/bin/env python3
"""The held-out maps: seeds that are never used in training (docs/generated-maps.md).

    python3 harness/map_sets.py list
    python3 harness/map_sets.py new [--size 10000]          # opens the next set; the one before it is then "spent"
    python3 harness/profiles.py match qwen3-rusher scripted:hard --ruleset v2 --held-out --seeds 5      # play on it

A set is a block of map seeds in harness/eval_split.json. run_batch.py skips matches on its maps unless the batch says
"purpose": "eval", and halo_export.py drops them. A set is spent once results on it have steered a choice (a checkpoint, a
prompt, a bot): it stays out of training, and claims about new ground need the next one. `new` takes the first free block
above all others and refuses when a trace on this machine already has a match there. Stdlib only.
"""
from __future__ import annotations

import argparse
import datetime
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from common import EVAL_SPLIT, TRACES_DIR, map_seed, map_sets  # noqa: E402

FIRST_FREE = 1_000_000


def used_seeds(folder: Path) -> set[int]:
    """Map seeds of the traces below a folder, read from each trace's first line."""
    out = set()
    for f in folder.rglob("*.jsonl"):
        with open(f, encoding="utf-8", errors="replace") as fh:
            line = fh.readline()
        if '"match_start"' in line:
            start = json.loads(line)
            seed = map_seed((start.get("config") or {}).get("map"), int(start.get("seed", 0)))
            if seed is not None:
                out.add(seed)
    return out


def open_new(size: int, traces: Path) -> dict:
    split = json.loads(EVAL_SPLIT.read_text())
    sets = split["map_sets"]
    start = max([FIRST_FREE] + [int(s["end"]) + 1 for s in sets])
    end = start + size - 1
    seen = sorted(s for s in used_seeds(traces) if start <= s <= end) if traces.exists() else []
    if seen:
        raise SystemExit(f"map_sets: {len(seen)} matches in {traces} already used seeds from {start} to {end}, e.g. {seen[:3]}")
    for s in sets:
        s["state"] = "spent"
    sets.append({"name": f"held-out-{len(sets) + 1}", "start": start, "end": end, "since": datetime.date.today().isoformat(), "state": "held out"})
    EVAL_SPLIT.write_text(json.dumps(split, indent=1) + "\n")
    return sets[-1]


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    sub.add_parser("list")
    n = sub.add_parser("new")
    n.add_argument("--size", type=int, default=10000)
    a = ap.parse_args(argv)
    if a.cmd == "list":
        for s in map_sets():
            print(f"{s['name']}: seeds {s['start']} to {s['end']}, {s['state']}, since {s['since']}")
    else:
        s = open_new(a.size, TRACES_DIR)
        print(f"{s['name']}: seeds {s['start']} to {s['end']}. Commit harness/eval_split.json.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
