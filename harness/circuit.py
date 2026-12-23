#!/usr/bin/env python3
"""Play one Circuit match of Neon Brass: a match file in; events, result and replay out (docs/circuit.md).

    python3 harness/circuit.py circuit/matches/bots.json                    # headless, as fast as it will go
    python3 harness/circuit.py circuit/matches/coach.json --window          # on screen: watch, play or coach
    python3 harness/circuit.py circuit/matches/bots.json --out /tmp/m1      # default: traces/circuit/<match id>/

A match file names the seed, the rules and who sits where. A seat holds a contestant (a file, or the same object
inline) or a person. Contestants become ordinary bot profiles (docs/profiles.md), checked by the game itself, so a
Circuit seat gets exactly the prompt, model settings and limits any other profile gets.

The output folder holds
    result.json    places, scores, the game's measures, time and tokens per seat, and whether the match counts
    events.jsonl   thoughts, speech, actions and what happened on the map, each with who could see it
    replay.json    the exact match: scripts/play.sh --replay=<file> shows it, and it was re-run to the same hash
    match.json     the match as played, contestants written out; trace.jsonl, game.log and profiles/ are the raw record

Exit codes: 0 the match counts; 1 it could not be set up or run; 3 the replay did not reproduce the match; 4 it was
played but does not count (a seat never answered, or the match was stopped early): result.json says why.
Paid models are refused unless --allow-paid is given. A key is only ever the name of an environment variable.
"""
from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import profiles  # noqa: E402
from common import CLI_SCRIPT, GAME_DIR, REPO_ROOT, TICK_MS, TRACES_DIR, find_godot, git_sha, read_jsonl, write_jsonl  # noqa: E402
from run_batch import llama_servers, parse_summary  # noqa: E402

GAME = "neon-brass"
CONTRACT = "outline"   # the brief's outline: docs/contract.md was not published when this was written
SEATS = ("p1", "p2")
ROLES = ("hackers", "suits")
RULES = {"ruleset": "v2", "map": "pool", "max_ticks": 72000, "friction": "off"}
LOCAL = {"ollama": "ollama:", "openai_compat": "openai_compat:", "mlx": "mlx:", "catalog": "", "local": "local:"}
HOSTED = ("anthropic", "openai", "gemini", "google", "openrouter")
SETTINGS = ("base_url", "api_key_env", "backend", "decision_interval", "max_think_ms", "temperature")
AUDIENCE = "audience"


class CircuitError(Exception):
    pass


def need(ok, msg: str) -> None:
    if not ok:
        raise CircuitError(msg)


def slug(text: str) -> str:
    return re.sub(r"[^a-z0-9._]+", "-", text.lower()).strip("-._")[:48]


def read_json(path: Path, what: str) -> dict:
    try:
        d = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as e:
        raise CircuitError(f"cannot read {what} {path}: {e}") from e
    need(isinstance(d, dict), f"{what} {path} must hold one JSON object")
    return d


# ----------------------------------------------------------------------------- the match file
def load_match(path: Path) -> dict:
    """The match file with every contestant written out and every default filled in."""
    m = read_json(path, "match file")
    need(m.get("game", GAME) == GAME, f"this match is for {m.get('game')!r}, not {GAME}")
    need(isinstance(m.get("seed"), int) and not isinstance(m["seed"], bool), "the match file needs a whole-number seed")
    rules = m.get("rules") or {}
    unknown = sorted(set(rules) - set(RULES))
    need(not unknown, f"unknown rules: {', '.join(unknown)} (known: {', '.join(RULES)})")
    seats = m.get("seats") or {}
    need(set(seats) == set(SEATS), f"seats must be exactly {' and '.join(SEATS)}")
    out = {}
    for i, sid in enumerate(SEATS):
        s = dict(seats[sid])
        s.setdefault("role", ROLES[i])
        need(s["role"] in ROLES, f"{sid}: role {s['role']!r} is not one of {', '.join(ROLES)}")
        need(("person" in s) != ("contestant" in s), f"{sid}: name either a contestant or a person")
        if isinstance(s.get("contestant"), str):
            s["contestant"] = read_json((path.parent / s["contestant"]).resolve(), f"{sid}'s contestant")
        out[sid] = s
    mid = slug(str(m.get("id") or path.stem))
    need(mid, "the match id has no usable letters or digits")
    return {"game": GAME, "id": mid, "seed": m["seed"], "rules": {**RULES, **rules}, "seats": out}


# ----------------------------------------------------------------------------- contestant -> controller
def profile_text(c: dict, coached: bool) -> str:
    """A contestant as a bot profile file (docs/profiles.md): its model, settings and prompt, nothing else."""
    model = c["model"]
    vendor, name = str(model.get("vendor", "")), str(model.get("name", ""))
    if vendor in LOCAL:
        ref = LOCAL[vendor] + name
    else:
        need(vendor in HOSTED, f"{c['name']}: vendor {vendor!r} is not one of neon-brass, {', '.join([*LOCAL, *HOSTED])}")
        ref = f"remote:{'gemini' if vendor == 'google' else vendor}:{name}"
    settings = c.get("settings") or {}
    unknown = sorted(set(settings) - set(SETTINGS))
    need(not unknown, f"{c['name']}: unknown settings: {', '.join(unknown)} (known: {', '.join(SETTINGS)})")
    head = {"name": profile_name(c), "model": ref, **settings}
    if coached:
        head["mode"] = "coached"
    for k, v in head.items():
        need(not re.search(r"[\r\n\"]", str(v)), f"{c['name']}: {k} must be one plain line")
    return "---\n" + "".join(f'{k}: "{v}"\n' for k, v in head.items()) + "---\n" + str(c.get("prompt", "")) + "\n"


def profile_name(c: dict) -> str:
    return slug(f"{c['name']}-{c['version']}")


def make_seat(seat: dict, out: Path, godot: str) -> dict:
    """{"controller", "profile"?} for one seat: what the game's match config needs."""
    if "person" in seat:
        need("coach" not in seat, "a person's seat takes no coach")
        return {"name": str(seat["person"]), "controller": {"type": "human"}}
    c, coach = seat["contestant"], seat.get("coach")
    for k in ("name", "version", "model"):
        need(c.get(k), f"a contestant needs a {k}")
    need(isinstance(c["model"], dict), f"{c['name']}: model must be an object with vendor and name")
    if c["model"].get("vendor") == GAME:   # the game's own players: scripted:<level> or profile:<name>
        need(coach is None and not c.get("prompt"), f"{c['name']}: the game's own players take no prompt and no coach")
        kind, _, rest = str(c["model"].get("name", "")).partition(":")
        need(kind in ("scripted", "profile"), f"{c['name']}: model name must be scripted:<level> or profile:<name>")
        return profiles.seat(rest if kind == "profile" else f"scripted:{rest or 'normal'}",
                             profiles.load_profiles(godot) if kind == "profile" else {})
    name = profile_name(c)
    f = out / "profiles" / f"{name}.md"
    f.parent.mkdir(parents=True, exist_ok=True)
    f.write_text(profile_text(c, coach is not None), encoding="utf-8")
    r = profiles.check_file(godot, str(f))
    need(r.get("ok"), f"{c['name']}: {r.get('error')}")
    controller = r["profile"]["controller"]
    if isinstance(coach, dict) and coach.get("orders"):   # orders written before the match, given at their second
        controller["orders"] = [{"tick": round(float(o["at"]) * 1000 / TICK_MS), "text": str(o["text"])} for o in coach["orders"]]
    return {"name": name, "controller": controller, "profile": r["profile"]}


def game_config(match: dict, seats: list[dict], out: Path, window: bool) -> dict:
    """The game's own match config (docs/spec.md §6)."""
    r = match["rules"]
    cfg = {"match_id": match["id"], "seed": match["seed"], "map": r["map"], "max_ticks": r["max_ticks"],
           "players": [{"faction": match["seats"][sid]["role"], "controller": s["controller"]} for sid, s in zip(SEATS, seats)],
           "time_mode": "realtime" if window else "fast", "speed": 1.0, "headless": not window,
           "trace_path": str(out / "trace.jsonl"), "replay_path": str(out / "replay.json")}
    if r["ruleset"] != "v1":   # a v1 config carries no ruleset key; v1 has no pool, so it plays its one map
        cfg["ruleset"] = r["ruleset"]
    elif r["map"] == "pool":
        cfg["map"] = "res://data/maps/district_one.json"
    if r["friction"] != "off":
        cfg["friction"] = r["friction"]
    return cfg


# ----------------------------------------------------------------------------- trace -> events
def seconds(tick: int) -> float:
    return round(tick * TICK_MS / 1000, 2)


def build_events(rows: list[dict], world: list[dict]) -> list[dict]:
    """Every thought, coach's order, action and map event in order, each with who could see it. The game has no talk
    between the players, so the only speech is a coach's."""
    out, last_order = [], {}
    for d in rows:
        if d.get("type") != "decision":
            continue
        sid = SEATS[d["player"]]
        pm = d.get("prompt_meta") or {}
        order = (pm.get("order_tick"), pm.get("order"))
        if pm.get("order") and last_order.get(sid) != order:
            last_order[sid] = order
            out.append({"tick": order[0], "kind": "speech", "seat": sid, "from": "coach", "to": [sid], "text": order[1],
                        "seen_by": [sid, AUDIENCE]})
        notes = [c.get("text", "") for c in d["commands"] if c.get("tool") == "note"]
        text = "\n".join(t for t in [d.get("thinking", ""), *notes] if t)
        if text:
            out.append({"tick": d["tick"], "kind": "thought", "seat": sid, "text": text, "took_ms": d["latency_ms"],
                        "seen_by": [AUDIENCE]})
        for cmd, res in zip(d["commands"], d["results"]):
            if cmd.get("tool") in ("wait", "note"):
                continue
            e = {"tick": d.get("applied_tick", d["apply_tick"]), "kind": "action", "seat": sid, "action": cmd, "ok": bool(res.get("ok")),
                 "seen_by": [sid, AUDIENCE]}
            if not e["ok"]:
                e["error"] = res.get("error", "")
            out.append(e)
    for w in world:
        w = dict(w)
        owner = w.pop("owner", -1)
        e = {"tick": w.pop("tick"), "kind": "world", "what": w.pop("type"),
             "seen_by": [SEATS[p] for p in w.pop("seen_by")] + [AUDIENCE], "detail": w}
        if owner in (0, 1):
            e["seat"] = SEATS[owner]
        out.append(e)
    out.sort(key=lambda e: e["tick"])   # stable: a thought stays ahead of the actions it led to
    return [{"n": i, "at": seconds(e["tick"]), **e} for i, e in enumerate(out)]


# ----------------------------------------------------------------------------- trace -> result
def build_result(match: dict, seats: list[dict], rows: list[dict], check: dict, cfg: dict) -> dict:
    end = rows[-1] if rows and rows[-1].get("type") == "match_end" else {}
    reason = end.get("end_reason", "")
    winner = end.get("winner", 2)
    void = []
    if not end or (winner == 2 and not reason):
        void.append("the match was stopped before it was decided")
    if not check.get("ok"):
        void.append("the replay did not reproduce the match")
    out = {}
    for p, (sid, made) in enumerate(zip(SEATS, seats)):
        seat = match["seats"][sid]
        ds = [r for r in rows if r.get("type") == "decision" and r["player"] == p]
        c = seat.get("contestant")
        tok = {k: sum(int((d.get("tokens") or {}).get(k) or 0) for d in ds) for k in ("prompt", "completion", "reasoning")}
        failed = sum(1 for d in ds if (d.get("raw") or {}).get("error") or d.get("timed_out"))
        if made["controller"]["type"] in ("llm", "remote_api") and failed == len(ds):
            why = next((d["raw"]["error"] for d in ds if (d.get("raw") or {}).get("error")), "no decision was made")
            void.append(f"{sid} never answered: {why}")
        st = (end.get("stats") or {}).get(str(p), {})
        cmds = [r for d in ds for c_, r in zip(d["commands"], d["results"]) if c_.get("tool") not in ("wait", "note")]
        out[sid] = {
            "role": seat["role"],
            "player": {"contestant": c["name"], "version": c["version"]} if c else {"person": made["name"]},
            "coached": "coach" in seat,
            "measures": {**{k: st.get(k) for k in ("resources_gathered", "brass_spent", "units_built", "units_lost", "kills",
                                                 "buildings_built", "buildings_lost", "value_destroyed", "value_lost", "mast_income",
                                                 "hq_hp", "hq_max_hp") if k in st},
                         "orders_given": len(cmds), "orders_refused": sum(1 for r in cmds if not r.get("ok"))},
            "time": {"decisions": len(ds), "thinking_ms": sum(d["latency_ms"] for d in ds),
                     "failed_or_timed_out": failed},
            "tokens": tok,
        }
    counts = not void
    for p, sid in enumerate(SEATS):
        out[sid]["place"] = None if not counts else 1 if winner in (p, 2) else 2
        out[sid]["score"] = None if not counts else 0.5 if winner == 2 else float(winner == p)
    return {"contract": CONTRACT, "game": GAME, "match": match["id"], "seed": match["seed"], "rules": match["rules"],
            "map": check.get("map_name", ""), "counts": counts, "why_not": void, "ended_by": reason,
            "length_s": seconds(end.get("ticks", 0)), "clock": cfg["time_mode"], "seats": out,
            "replay": {"file": "replay.json", "verified": bool(check.get("ok")), "hash": check.get("got", "")},
            "commit": git_sha()}


# ----------------------------------------------------------------------------- running it
def run_game(godot: str, cfg_path: Path, window: bool, close_after: float | None, silent: bool, log: Path) -> dict | None:
    cmd = [godot] + (["--audio-driver", "Dummy"] if silent else []) + ([] if window else ["--headless"]) + ["--path", str(GAME_DIR)]
    cmd += ([] if window else ["-s", CLI_SCRIPT]) + ["--", f"--match={cfg_path}"]
    if window and close_after is not None:
        cmd.append(f"--close-after={close_after}")
    with open(log, "w", encoding="utf-8") as f:
        subprocess.run(cmd, stdout=f, stderr=subprocess.STDOUT, cwd=str(REPO_ROOT))
    return parse_summary(log.read_text(encoding="utf-8", errors="replace"))


def replay_check(godot: str, out: Path) -> dict:
    """Re-run the replay to its hash and write the map's events (runner/circuit_replay.gd)."""
    p = subprocess.run([godot, "--headless", "--path", str(GAME_DIR), "-s", "res://runner/circuit_replay.gd", "--",
                        f"--replay={out / 'replay.json'}", f"--out={out / 'world.jsonl'}"], capture_output=True, text=True, cwd=str(REPO_ROOT))
    return parse_summary(p.stdout) or {"ok": False, "error": (p.stdout + p.stderr)[-2000:]}


def play(match_path: Path, out: Path | None, *, godot: str, window: bool = False, close_after: float | None = None,
         silent: bool = False, allow_paid: bool = False) -> tuple[int, dict]:
    match = load_match(match_path)
    out = (out or TRACES_DIR / "circuit" / match["id"]).resolve()
    out.mkdir(parents=True, exist_ok=True)
    for f in ("result.json", "events.jsonl", "replay.json", "trace.jsonl"):   # never report an earlier match as this one
        (out / f).unlink(missing_ok=True)
    people = [sid for sid in SEATS if "person" in match["seats"][sid] or match["seats"][sid].get("coach") == "person"]
    need(window or not people, f"{' and '.join(people)} needs a person at the screen: add --window")
    seats = [make_seat(match["seats"][sid], out, godot) for sid in SEATS]
    paid = [s["name"] for s in seats if s["controller"]["type"] == "remote_api"]
    need(allow_paid or not paid, f"{', '.join(paid)}: a hosted model, paid per decision. Add --allow-paid only when that run was asked for")
    servers = profiles.assign_servers(seats)
    (out / "match.json").write_text(json.dumps(match, indent=1, ensure_ascii=False) + "\n", encoding="utf-8")
    cfg = game_config(match, seats, out, window)
    cfg_path = out / "game_config.json"
    cfg_path.write_text(json.dumps(cfg, indent=1) + "\n", encoding="utf-8")
    with llama_servers(servers, out):
        said = run_game(godot, cfg_path, window, close_after, silent, out / "game.log")
    need((out / "trace.jsonl").exists() and (out / "replay.json").exists(),
         f"the game did not finish a match: {(said or {}).get('error') or 'see ' + str(out / 'game.log')}")
    check = replay_check(godot, out)
    rows = list(read_jsonl(out / "trace.jsonl"))
    world_file = out / "world.jsonl"
    write_jsonl(out / "events.jsonl", build_events(rows, list(read_jsonl(world_file)) if world_file.exists() else []))
    world_file.unlink(missing_ok=True)   # now part of events.jsonl
    result = build_result(match, seats, rows, check, cfg)
    (out / "result.json").write_text(json.dumps(result, indent=1, ensure_ascii=False) + "\n", encoding="utf-8")
    return (0 if result["counts"] else 3 if not check.get("ok") else 4), {**result, "out": str(out)}


def summary(r: dict) -> str:
    lines = [f"{r['match']}: {r['length_s']:.0f} s on {r['map']}, ended by {r['ended_by'] or 'nothing'}; replay "
             + ("verified" if r["replay"]["verified"] else "NOT verified")]
    for sid, s in r["seats"].items():
        who = s["player"].get("contestant") or s["player"].get("person")
        lines.append(f"  {sid} {s['role']:8s} {who:28s} place {s['place'] or '-'}  score {'-' if s['score'] is None else s['score']}  "
                     f"{s['time']['decisions']} decisions, {s['time']['thinking_ms'] / 1000:.0f} s thinking")
    lines += [f"  does not count: {w}" for w in r["why_not"]]
    return "\n".join(lines + [f"  {r['out']}"])


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("match", type=Path, help="the match file")
    ap.add_argument("--out", type=Path, default=None, help="output folder (default traces/circuit/<match id>)")
    ap.add_argument("--window", action="store_true", help="play on screen, in real time")
    ap.add_argument("--close-after", type=float, default=None, metavar="S", help="with --window: close S seconds after the end")
    ap.add_argument("--silent", action="store_true", help="with --window: no sound")
    ap.add_argument("--allow-paid", action="store_true", help="let hosted models play; they cost money")
    ap.add_argument("--godot", default=None)
    a = ap.parse_args(argv)
    try:
        godot = find_godot(a.godot)
        need(godot, "godot not found (set --godot or $GODOT)")
        code, r = play(a.match, a.out, godot=godot, window=a.window, close_after=a.close_after, silent=a.silent, allow_paid=a.allow_paid)
    except (CircuitError, profiles.ProfileError, OSError, RuntimeError) as e:
        print(f"error: {e}", file=sys.stderr)
        return 1
    print(summary(r))
    return code


if __name__ == "__main__":
    sys.exit(main())
