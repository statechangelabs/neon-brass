#!/usr/bin/env python3
"""Bot profiles from the harness: list them, validate one, and play them against each other by name.

A bot profile is one text file, its model plus its strategy prompt (docs/profiles.md, game/ai/profiles/*.md). The game
parses them (game/ai/bot_profiles.gd); this script asks it through res://ai/dev/profiles_tool.gd, so the harness and
the game always agree on what a profile means.

    python3 harness/profiles.py list                                   # every profile, and the files skipped and why
    python3 harness/profiles.py validate game/ai/profiles/my-bot.md     # exit 0 when the file is a valid profile
    python3 harness/profiles.py match qwen3-rusher qwen3-plain          # one pairing, both faction orders
    python3 harness/profiles.py league qwen3-plain qwen3-rusher scripted:easy --seeds 2 --ruleset v2

A seat is a profile name, or scripted / scripted:easy|normal|hard as a baseline. match and league write a run_batch
batch (round robin, both faction orders per seed, training seeds only) into <out>/<batch_id>/batch.json and run it
with harness/run_batch.py: traces, replays, manifest.json and stats.json land beside it. The results table labels
each seat profile:<name>.

Local models: a profile on llama-server whose GGUF is on disk (downloaded with the game's Get model, or a local: file)
gets its own llama-server on a free port from 18090 up for the run; a profile with a base_url uses that server as is.
A profile on Ollama needs the Ollama app running with the model pulled.

Remote (paid) models: a profile on a remote API costs money for every decision, so match and league refuse it
unless --allow-paid is given. Run one only when the person you work for asked for that run.

Options: --dir <folder> (repeatable) reads profiles from these folders instead of the game's (game/ai/profiles and
the game's user://profiles); --seeds N (default 1) seeds from --seed-start (default 1); --ruleset v1|v2;
--max-ticks (default 36000); --map (new, new-large, new-canals, ...: a map made from each seed, played from both sides);
--held-out (v2: on made maps that no training match may use, --seed-start counts from the first of them); --parallel; --out (default traces/); --batch-id; --dry-run (write the batch and
list its games); --no-import; --godot.
"""
from __future__ import annotations

import argparse
import copy
import itertools
import json
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from common import GAME_DIR, REPO_ROOT, TRACES_DIR, clean_env, find_godot, map_seed, open_map_set  # noqa: E402

TOOL = "res://ai/dev/profiles_tool.gd"
SCRIPTED_LEVELS = ("easy", "normal", "hard", "warlord")
FACTION_ORDERS = [["hackers", "suits"], ["suits", "hackers"]]
FIRST_PORT = 18090


class ProfileError(Exception):
    pass


# ----------------------------------------------------------------------------- the game's view of the profiles
def _tool(godot: str, args: list[str], env: dict | None = None) -> tuple[int, dict | None, str]:
    cmd = [godot, "--headless", "--path", str(GAME_DIR), "-s", TOOL, "--", *args]
    p = subprocess.run(cmd, capture_output=True, text=True, timeout=300, cwd=str(REPO_ROOT),
                       env=env if env is not None else clean_env())
    for line in reversed(p.stdout.splitlines()):
        line = line.strip()
        if line.startswith("{") and line.endswith("}"):
            try:
                return p.returncode, json.loads(line), p.stderr
            except json.JSONDecodeError:
                continue
    return p.returncode, None, (p.stdout[-2000:] + p.stderr[-2000:])


def _need_godot(godot: str | None) -> str:
    g = find_godot(godot)
    if not g:
        raise ProfileError("godot not found (set --godot or $GODOT)")
    return g


def load_profiles(godot: str, dirs: list[str] | None = None, env: dict | None = None) -> dict:
    """{"profiles": [...], "errors": [{"file", "error"}], "dirs": [...]} as the game loads them."""
    args = ["--list"] + [f"--dir={Path(d).resolve()}" for d in (dirs or [])]
    rc, out, log = _tool(godot, args, env)
    if out is None:   # a stale class cache after a pull: import once and retry
        subprocess.run([godot, "--headless", "--path", str(GAME_DIR), "--import"], capture_output=True, timeout=600,
                       env=env if env is not None else clean_env())
        rc, out, log = _tool(godot, args, env)
    if out is None:
        raise ProfileError("the game could not list profiles:\n" + log)
    return out


def check_file(godot: str, path: str, env: dict | None = None) -> dict:
    """{"ok": true, "profile"} or {"ok": false, "file", "error"} for one file."""
    rc, out, log = _tool(godot, [f"--check={Path(path).resolve()}"], env)
    if out is None:
        raise ProfileError("the game could not check %s:\n%s" % (path, log))
    return out


# ----------------------------------------------------------------------------- seats and batches
def seat(name: str, loaded: dict) -> dict:
    """A seat by name: {"name", "controller", "profile"?}. scripted[:level] is a scripted baseline."""
    if name == "scripted" or name.startswith("scripted:"):
        level = name.split(":", 1)[1] if ":" in name else "normal"
        if level not in SCRIPTED_LEVELS:
            raise ProfileError(f"{name}: the scripted levels are {', '.join(SCRIPTED_LEVELS)}")
        return {"name": f"scripted:{level}", "controller": {"type": "scripted", "level": level}}
    for p in loaded.get("profiles", []):
        if p["name"] == name:
            return {"name": name, "controller": copy.deepcopy(p["controller"]), "profile": p}
    for e in loaded.get("errors", []):
        if Path(e["file"]).stem == name:
            raise ProfileError(f"bot profile '{name}' is invalid: {e['error']} ({e['file']})")
    have = ", ".join(p["name"] for p in loaded.get("profiles", [])) or "none"
    raise ProfileError(f"no bot profile named '{name}' (have: {have}; or use scripted:easy|normal|hard)")


def assign_servers(seats: list[dict], first_port: int = FIRST_PORT) -> list[dict]:
    """llama-server profiles with a model file and no base_url get their own server (one per profile, so neither side
    waits on the other's requests). Rewrites their base_url; returns run_batch "llama_servers" entries."""
    servers, port = [], first_port
    for s in seats:
        p = s.get("profile") or {}
        c = s["controller"]
        if c.get("backend") != "llama_server" or not p.get("gguf") or p.get("custom_url"):
            continue
        gguf = Path(p["gguf"])
        if not gguf.exists():
            raise ProfileError(f"profile {s['name']} needs {gguf}, which is not on disk: pick the profile in match setup and "
                               f"press Get model, or set base_url to a server that already runs the model")
        c["base_url"] = f"http://127.0.0.1:{port}"
        servers.append({"gguf": str(gguf), "port": port, "ctx": 8192})
        port += 1
    return servers


def build_batch(seats: list[dict], *, batch_id: str, seeds: int = 1, seed_start: int = 1, ruleset: str = "v1",
                max_ticks: int = 36000, map_: str | None = None, allow_paid: bool = False, held_out: bool = False) -> dict:
    """A run_batch batch: every pair of seats (round robin), both faction orders, `seeds` seeds each. On maps made from
    the seed (docs/generated-maps.md) every game is played from both sides. held_out: on maps kept out of training."""
    if held_out:
        if map_ and map_seed(map_, 0) is None:
            raise ProfileError(f"--held-out plays on made maps (new, new-large, ...), not on {map_}")
        map_, first = map_ or "new", int(open_map_set()["start"])
        seed_start = first + (seed_start - 1 if seed_start < first else seed_start - first)
    if len(seats) < 2:
        raise ProfileError("name at least two seats")
    names = [s["name"] for s in seats]
    dup = sorted({n for n in names if names.count(n) > 1})
    if dup:
        raise ProfileError(f"a seat is named twice: {', '.join(dup)}")
    paid = [s["name"] for s in seats if s["controller"].get("type") == "remote_api"]
    if paid and not allow_paid:
        raise ProfileError(f"{', '.join(paid)} use{'s' if len(paid) == 1 else ''} a remote API, which is paid per decision: "
                           f"pass --allow-paid only when that run was asked for")
    seats = [dict(s, controller=copy.deepcopy(s["controller"])) for s in seats]
    servers = assign_servers(seats)
    base = {"max_ticks": int(max_ticks), "time_mode": "fast"}
    if ruleset not in ("v1", "v2"):
        raise ProfileError(f"ruleset {ruleset}: v1 or v2")
    if ruleset == "v2":
        base["ruleset"] = "v2"
    if map_:
        base["map"] = map_
    pairings = [{"name": f"{a['name']}_vs_{b['name']}".replace(":", "-"), "p0": a["controller"], "p1": b["controller"]}
                for a, b in itertools.combinations(seats, 2)]
    batch = {"batch_id": batch_id,
             "_doc": f"bot profiles (harness/profiles.py): {', '.join(names)}; round robin, both faction orders.",
             "base_config": base, "pairings": pairings, "seeds": {"start": int(seed_start), "count": int(seeds)},
             "factions": FACTION_ORDERS}
    if map_ and map_seed(map_, 0) is not None:
        batch["starts"] = [[0, 1], [1, 0]]
    if held_out:
        batch["purpose"] = "eval"
    if servers:
        batch["llama_servers"] = servers
    return batch


def head_to_head(stats: dict, batch: dict) -> str:
    """One line per pairing from run_batch's stats.json: wins of each side across both faction orders."""
    lines = []
    for pr in batch["pairings"]:
        d = (stats.get("by_pairing") or {}).get(pr["name"])
        if not d:
            continue
        a, b = pr["name"].split("_vs_", 1)
        lines.append(f"{a:>28s} {d['p0_wins']:3d} - {d['p1_wins']:<3d} {b:<28s} draws {d['draws']}, avg {d['avg_ticks']} ticks")
    return "\n".join(lines)


# ----------------------------------------------------------------------------- commands
def cmd_list(a) -> int:
    loaded = load_profiles(_need_godot(a.godot), a.dir)
    if a.json:
        print(json.dumps(loaded, indent=1))
        return 0
    print(f"{'name':24s} {'model':38s} {'backend':14s} {'kind':8s} {'mode':10s} prompt")
    for p in loaded["profiles"]:
        prompt = f"~{p['prompt_tokens']} tok" if p["prompt"] else "-"
        print(f"{p['name']:24s} {p['model'][:38]:38s} {p['backend']:14s} {p['kind'] + ('$' if p['paid'] else ''):8s} {p['mode']:10s} {prompt}")
    for e in loaded["errors"]:
        print(f"SKIPPED {e['file']}: {e['error']}")
    print(f"({len(loaded['profiles'])} profiles from {', '.join(loaded.get('dirs', []))}; $ = paid per decision)")
    return 0


def cmd_validate(a) -> int:
    godot = _need_godot(a.godot)
    bad = 0
    shipped = (GAME_DIR / "ai" / "profiles").resolve()
    for f in a.files:
        r = check_file(godot, f)
        if not r.get("ok"):
            bad += 1
            print(f"INVALID {f}: {r.get('error')}")
            continue
        p = r["profile"]
        print(f"ok {f}: {p['name']} plays {p['model']} on {p['backend']} ({p['kind']}{', paid' if p['paid'] else ''}), "
              f"mode {p['mode']}, " + (f"prompt ~{p['prompt_tokens']} tokens" if p["prompt"] else "no prompt"))
        print("   controller: " + json.dumps(p["controller"]))
        if Path(f).resolve().parent != shipped:
            print(f"   note: the game lists profiles from {shipped} (and its user://profiles); copy it there to pick it in match setup")
    return 1 if bad else 0


def cmd_play(a) -> int:
    godot = _need_godot(a.godot)
    loaded = load_profiles(godot, a.dir)
    names = a.seats
    if a.cmd == "match" and len(names) != 2:
        raise ProfileError("match takes exactly two seats (use league for more)")
    seats = [seat(n, loaded) for n in names]
    batch_id = a.batch_id or ("profiles_" + time.strftime("%Y%m%d_%H%M%S"))
    batch = build_batch(seats, batch_id=batch_id, seeds=a.seeds, seed_start=a.seed_start, ruleset=a.ruleset,
                        max_ticks=a.max_ticks, map_=a.map, allow_paid=a.allow_paid, held_out=a.held_out)
    out_root = Path(a.out).resolve()
    out_dir = out_root / batch_id
    out_dir.mkdir(parents=True, exist_ok=True)
    path = out_dir / "batch.json"
    path.write_text(json.dumps(batch, indent=1))
    print(f"batch {path}: {len(batch['pairings'])} pairing(s) x {a.seeds} seed(s) x 2 faction orders" + (" x 2 sides" if "starts" in batch else ""), file=sys.stderr)
    import run_batch   # noqa: E402  (after sys.path is set; keeps `list` / `validate` light)
    argv = [str(path), "--out", str(out_root), "--godot", godot]
    if a.parallel:
        argv += ["--parallel", str(a.parallel)]
    if a.dry_run:
        argv.append("--dry-run")
    if a.no_import:
        argv.append("--no-import")
    rc = run_batch.main(argv)
    stats_path = out_dir / "stats.json"
    if not a.dry_run and stats_path.exists():
        print("\nhead to head (wins left - right, both faction orders):", file=sys.stderr)
        print(head_to_head(json.loads(stats_path.read_text()), batch), file=sys.stderr)
    return rc


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--godot", default=None)
    sub = ap.add_subparsers(dest="cmd", required=True)
    pl = sub.add_parser("list", help="every profile the game loads, and the files it skips")
    pl.add_argument("--dir", action="append", help="read profiles from this folder (repeatable)")
    pl.add_argument("--json", action="store_true")
    pv = sub.add_parser("validate", help="check profile files")
    pv.add_argument("files", nargs="+")
    for name in ("match", "league"):
        pp = sub.add_parser(name, help="play two seats against each other" if name == "match" else "round robin between seats")
        pp.add_argument("seats", nargs="+", help="profile names, or scripted[:easy|normal|hard]")
        pp.add_argument("--dir", action="append", help="read profiles from this folder (repeatable)")
        pp.add_argument("--seeds", type=int, default=1, help="seeds per pairing (each played in both faction orders)")
        pp.add_argument("--seed-start", type=int, default=1)
        pp.add_argument("--ruleset", default="v1", choices=["v1", "v2"])
        pp.add_argument("--max-ticks", type=int, default=36000)
        pp.add_argument("--map", default=None)
        pp.add_argument("--held-out", action="store_true", help="play on maps kept out of training (docs/generated-maps.md)")
        pp.add_argument("--parallel", type=int, default=None)
        pp.add_argument("--out", default=str(TRACES_DIR))
        pp.add_argument("--batch-id", default=None)
        pp.add_argument("--allow-paid", action="store_true", help="allow remote API seats (paid per decision)")
        pp.add_argument("--dry-run", action="store_true")
        pp.add_argument("--no-import", action="store_true", help="skip `godot --import` before the games")
    a = ap.parse_args(argv)
    if a.cmd != "validate" and getattr(a, "dir", None) is None:
        a.dir = []
    try:
        if a.cmd == "list":
            return cmd_list(a)
        if a.cmd == "validate":
            return cmd_validate(a)
        return cmd_play(a)
    except ProfileError as e:
        print(f"error: {e}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
