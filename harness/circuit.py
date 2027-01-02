#!/usr/bin/env python3
"""Neon Brass in The Circuit: one command that plays a match file (docs/circuit.md).

    python3 harness/circuit.py setup                                         # once per checkout, and after a pull
    python3 harness/circuit.py run    circuit/matches/bots.json <folder>     # no window, as fast as it will go
    python3 harness/circuit.py window circuit/matches/play.json <folder>     # on screen: watch, play or coach
    python3 harness/circuit.py verify circuit/matches/bots.json <folder>     # play it again from its replay and compare
    python3 harness/circuit.py replay circuit/matches/bots.json <folder>     # watch a finished match

The folder gets events.jsonl (written while the match runs), result.json (written last) and replay.json, and with them
trace.jsonl, game.log, game_config.json and profiles/, the game's own record. Model contestants become ordinary bot
profiles (docs/profiles.md) that the game itself checks, so a seat here gets exactly what any profile gets.

Exit code 0 means the match was played to its end (or verify agrees). Anything else says why on standard error.
A hosted model costs money for every decision, and a match file that seats one is the order to spend it.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import secrets
import signal
import subprocess
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import profiles  # noqa: E402
from common import CLOUD_KEY_ENVS, CLI_SCRIPT, GAME_DIR, NEON_BRASS_API_KEY_PREFIX, REPO_ROOT, TICK_MS, clean_env, find_godot, read_jsonl  # noqa: E402
from run_batch import ensure_imported, llama_servers, parse_summary  # noqa: E402

GAME = json.loads((REPO_ROOT / "circuit.json").read_text(encoding="utf-8"))
ROLES = tuple(r["id"] for r in GAME["roles"])
RULES = {k: r["default"] for k, r in GAME["rules"].items()}
HOSTED = {"anthropic": "anthropic", "openai": "openai", "google": "gemini", "openrouter": "openrouter"}
HERE = GAME["game"]
COACHING_LIMIT = GAME["coaching_limit"]   # AiOrders.ORDER_MAX_CHARS: a coach's order is one short line at the top of every turn
PROMPT_LIMIT = GAME["prompt_limit"]
WATCH_AFTER_S = 20     # how long a window nobody plays in stays on the result
LEFT = ("events.jsonl", "result.json", "replay.json", "replay.thinking.jsonl", "trace.jsonl")
# Runtime handoff: the game's match config never carries a server's URL or key env name. The environment of the
# child game carries them instead, keyed by seat (docs/circuit.md, docs/entrant-profiles.md).
RUNTIME_BASE_URL_ENV = "NEON_BRASS_RUNTIME_BASE_URL_%d"
RUNTIME_KEY_ENV_ENV = "NEON_BRASS_RUNTIME_KEY_ENV_%d"
CORE_SOUL_LABEL = "Core soul: "
ADDENDUM_LABEL = "Neon Brass addendum: "


class CircuitError(Exception):
    """Why a match could not be played, and which of the agreement's reasons for a stopped match that is."""

    def __init__(self, msg: str, because: str = "other"):
        super().__init__(msg)
        self.because = because


def need(ok, msg: str, because: str = "other") -> None:
    if not ok:
        raise CircuitError(msg, because)


# ----------------------------------------------------------------------------- the match file
def dice(seed: str, luck: str) -> int:
    """63 bits for one kind of luck, from the whole seed: what the sim's generator takes as its own seed."""
    return int.from_bytes(hashlib.sha256(f"{seed}:{luck}".encode()).digest()[:8], "big") >> 1


def load_match(path: Path) -> dict:
    """The match file with its seed drawn, its rules filled in and its roles dealt."""
    try:
        m = json.loads(Path(path).read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as e:
        raise CircuitError(f"cannot read the match file {path}: {e}") from e
    need(isinstance(m, dict) and m.get("circuit") == 1, "the match file must say \"circuit\": 1")
    need(m.get("game") == GAME["game"], f"this match is for {m.get('game')!r}, not {GAME['game']}")
    need(m.get("id"), "the match needs an id")
    seed = m.get("seed", secrets.token_hex(16))
    need(isinstance(seed, str) and re.fullmatch(r"[0-9a-f]{32}", seed), "seed must be a text of 32 hexadecimal digits")
    rules = m.get("rules") or {}
    unknown = sorted(set(rules) - set(RULES))
    need(not unknown, f"unknown rules: {', '.join(unknown)} (known: {', '.join(RULES)})")
    for k, v in rules.items():
        allowed = GAME["rules"][k].get("values")
        need(v in allowed if allowed else type(v) is int and v > 0, f"rule {k} cannot be {v!r}" + (f" (values: {', '.join(allowed)})" if allowed else ""))
    rules = {**RULES, **rules}
    seats = [dict(s) for s in m.get("seats") or []]
    lo, hi = GAME["seats"]["min"], GAME["seats"]["max"]
    need(lo <= len(seats) <= hi and [s.get("seat") for s in seats] == list(range(len(seats))),
         f"Neon Brass takes {lo} to {hi} seats, numbered from 0")
    need(len(seats) == 2 or rules["ruleset"] == "v2", "Rush (v1) takes two seats")
    need(rules["airships"] == "off" or rules["ruleset"] == "v2", "Rush (v1) has no airships")
    for s in seats:
        c = s.get("contestant") or {}
        for k in ("id", "version", "name", "player"):
            need(c.get(k), f"seat {s['seat']}: the contestant needs {k}")
        need(s.get("role") in (None, *ROLES), f"seat {s['seat']}: there is no role {s.get('role')!r} (roles: {', '.join(ROLES)})")
    # A role named stays; the seed shuffles the factions and deals the others, each faction as seldom as it can be.
    for s in seats:
        if not s.get("role"):
            taken = [t["role"] for t in seats if t.get("role")]
            s["role"] = min(ROLES, key=lambda r: (taken.count(r), dice(seed, f"role:{r}")))
    set_teams(seats, rules)
    return {**m, "seed": seed, "rules": rules, "seats": seats}


def set_teams(seats: list[dict], rules: dict) -> None:
    """Who plays with whom: the seats' own "team", else the rule "teams". A match where the two contradict each other is
    refused, and so is one where everybody is on one side."""
    named = [s.get("team") for s in seats]
    for t in named:
        need(t is None or (isinstance(t, str) and 0 < len(t) <= 24), "a seat's team is a short text")
    pairs = sorted(named.count(t) for t in set(named) if t is not None)
    if rules["teams"] == "2v2":
        need(len(seats) == 4, "two against two needs four seats")
        if any(named):
            need(None not in named and pairs == [2, 2], "the rule says two against two, and the seats' teams say something else")
        else:
            for i, s in enumerate(seats):
                s["team"] = "ab"[i // 2]
    need(len({s.get("team") or i for i, s in enumerate(seats)}) > 1, "everybody is on the same team, so there is nobody to play against")
    need(rules["ruleset"] == "v2" or not any(pair > 1 for pair in pairs), "Rush (v1) has no allies")


# ----------------------------------------------------------------------------- contestant -> controller
def server_of(seat: dict) -> dict:
    """The seat's optional server handoff: {"base_url", "key_env"} (docs/contract.md §3)."""
    s = seat.get("server") if isinstance(seat.get("server"), dict) else {}
    base = s.get("base_url") or ""
    key_env = s.get("key_env") or ""
    if base:
        need(isinstance(base, str) and base.startswith(("http://", "https://")) and not re.search(r"[\r\n\"]", base),
             "seat server base_url must be an http(s) URL on one line")
    if key_env:
        need(isinstance(key_env, str) and re.fullmatch(r"[A-Z_][A-Z0-9_]*", key_env),
             "seat server key_env must be the NAME of an environment variable")
    return {"base_url": str(base), "key_env": str(key_env)}


def compose_strategy(prompt: str | None, addendum: str | None) -> str:
    """Compose the portable Core Soul and the optional Neon Brass addendum without merging their meaning.

    The result is the player's strategy text (never the rules-only system prompt). A generalist entrant with only a
    Core Soul keeps just that; with both, the two sections are labelled. If the labels would exceed the 600-character
    contract cap, they are dropped rather than rejecting a contestant the contract allows."""
    soul = str(prompt or "").strip()
    add = str(addendum or "").strip()
    if not soul:
        return add
    if not add:
        return soul
    labeled = f"{CORE_SOUL_LABEL}{soul}\n{ADDENDUM_LABEL}{add}"
    if len(" ".join(labeled.split())) <= PROMPT_LIMIT:
        return labeled
    if len(soul) + len(add) + 1 <= PROMPT_LIMIT:
        return soul + " " + add
    return soul + add


def profile_text(name: str, c: dict, server: dict | None = None, turn_seconds: float | None = None) -> str:
    """A model contestant as a bot profile file: its model, its settings, and its strategy (Core Soul + addendum).

    The seat's server (base_url, key_env) is deliberately NOT in the file: the game receives it through the child
    process environment, so no out/ file, trace or replay ever carries a URL or an environment-variable name."""
    server = server or {}
    pl = c["player"]
    service, model = pl.get("service"), str(pl.get("model") or "")
    need(service in GAME["services"], f"{c['name']}: Neon Brass cannot reach {service!r} (services: {', '.join(GAME['services'])})")
    need(model, f"{c['name']}: the player needs a model")
    head = {"name": name}
    if server.get("base_url"):
        # The Circuit local broker (or any seat server) speaks OpenAI-compatible /v1/chat/completions.
        head["model"] = f"openai_compat:{model}"
    elif service in HOSTED:
        head["model"] = f"remote:{HOSTED[service]}:{model}"
    elif service == "ollama":
        head["model"] = f"ollama:{model}"
    elif service == "llama_server":   # the game's own: a catalog id or a file it has
        head["model"] = f"local:{model}" if model.endswith(".gguf") else model
        if not model.endswith(".gguf"):
            head["backend"] = "llama_server"
    else:   # openai_compat / omlx / any other OpenAI-compatible local service (port 8000 by default)
        head["model"] = f"openai_compat:{model}"
    settings = c.get("settings") or {}
    if settings.get("temperature") is not None:
        head["temperature"] = settings["temperature"]
    if settings.get("max_tokens") is not None:
        head["max_tokens"] = settings["max_tokens"]
    if turn_seconds:
        head["max_think_ms"] = min(120000, max(1000, round(turn_seconds * 1000)))
    for k, v in head.items():
        need(not re.search(r"[\r\n\"]", str(v)), f"{c['name']}: {k} must be one plain line")
    game_cfg = (c.get("games") or {}).get(HERE) or {}
    strategy = compose_strategy(c.get("prompt"), game_cfg.get("strategy"))
    return "---\n" + "".join(f'{k}: "{v}"\n' for k, v in head.items()) + "---\n" + strategy + "\n"


def make_seat(seat: dict, out: Path, godot: str, turn_seconds: float | None = None) -> dict:
    """{"controller", "profile", "runtime"} for one seat: what the game's match config needs.

    Endpoint and key-variable details are returned in "runtime" (for the child process environment) and removed
    from the controller that is written into game_config.json, trace.jsonl and replay.json."""
    c = seat["contestant"]
    kind = c["player"].get("kind")
    coaching = " ".join(str(seat.get("coaching") or "").split())
    if kind == "person":
        return {"controller": {"type": "human"}}
    if kind == "script":
        need(c["player"].get("script") in GAME["scripts"], f"{c['name']}: there is no script {c['player'].get('script')!r} (scripts: {', '.join(GAME['scripts'])})")
        need(seat.get("coach") != "person", f"{c['name']} is a scripted player and takes no coach")
        return {"controller": {"type": "scripted", "level": c["player"]["script"]}}
    need(kind == "model", f"{c['name']}: Neon Brass does not seat a player of kind {kind!r}")
    need(len(coaching) <= COACHING_LIMIT, f"{c['name']}: the coaching is {len(coaching)} characters; the limit is {COACHING_LIMIT}")
    server = server_of(seat)
    if server.get("base_url") and server.get("key_env") and not broker_key_env_allowed(server["key_env"]):
        raise CircuitError(f"{c['name']}: a brokered seat cannot name cloud/provider key_env '{server['key_env']}'; "
                           "it must name its ephemeral broker token variable")
    name = f"seat-{seat['seat']}"
    f = out / "profiles" / f"{name}.md"
    f.parent.mkdir(parents=True, exist_ok=True)
    f.write_text(profile_text(name, c, server, turn_seconds), encoding="utf-8")
    r = profiles.check_file(godot, str(f), env=runtime_env([]))
    need(r.get("ok"), f"{c['name']}: {r.get('error')}")
    controller = r["profile"]["controller"]
    runtime = {"mode": "brokered" if server.get("base_url") else "direct"}
    base = server.get("base_url") or str(controller.get("base_url", ""))
    key_env = server.get("key_env") or str(controller.get("api_key_env", ""))
    if base:
        runtime["base_url"] = base
    if key_env:
        runtime["key_env"] = key_env
    # Never persist the endpoint or the key variable name. The game reads them from its own environment instead.
    for k in ("base_url", "api_key_env", "api_key", "headers", "token"):
        controller.pop(k, None)
    if str(controller.get("type", "")) in ("llm", "remote_api"):
        controller["circuit_runtime_env"] = True
    if coaching or seat.get("coach") == "person":
        controller["mode"] = "coached"
        controller["orders"] = [{"tick": 0, "text": coaching}] if coaching else []
    return {"name": c["name"], "controller": controller, "profile": r["profile"], "runtime": runtime}


def broker_key_env_allowed(key_env: str) -> bool:
    """A brokered seat may name only its own non-cloud broker token variable, never a provider/keychain key."""
    return bool(key_env) and key_env not in CLOUD_KEY_ENVS and not key_env.startswith(NEON_BRASS_API_KEY_PREFIX)


def runtime_env(seats: list[dict], base: dict | None = None) -> dict:
    """The child game's environment: runtime server handoff per seat, never written to disk.

    Two seat modes are kept separate (docs/entrant-profiles.md §4, docs/contract.md §3):
      - brokered: strip every cloud/provider key; allow only the seat's exact broker key_env (never a cloud key) and
        the contract's non-secret CIRCUIT_BROKER_URL / CIRCUIT_BROKER_MATCH_ID.
      - direct: allow only the exact key_env explicitly named by that seat (e.g. hosted.json's ANTHROPIC_API_KEY),
        while stripping every other cloud/provider key and unrelated secret-looking variable.
    No broad prefix survives: a synthetic CIRCUIT_BROKER_SECRET is removed unless it is literally a named key_env."""
    allowed: set[str] = set()
    for i, made in enumerate(seats):
        rt = made.get("runtime") or {}
        key_env = str(rt.get("key_env") or "")
        if not key_env:
            continue
        mode = str(rt.get("mode") or ("brokered" if rt.get("base_url") else "direct"))
        if mode == "brokered":
            if not broker_key_env_allowed(key_env):
                raise CircuitError(f"seat {i} ({made.get('name', 'model')}): a brokered seat cannot name "
                                   f"cloud/provider key_env '{key_env}'; it must name its ephemeral broker token variable")
        allowed.add(key_env)
    env = clean_env(base, allowed=allowed)
    for i, made in enumerate(seats):
        env.pop(RUNTIME_BASE_URL_ENV % i, None)
        env.pop(RUNTIME_KEY_ENV_ENV % i, None)
        rt = made.get("runtime") or {}
        if rt.get("base_url"):
            env[RUNTIME_BASE_URL_ENV % i] = str(rt["base_url"])
        if rt.get("key_env"):
            env[RUNTIME_KEY_ENV_ENV % i] = str(rt["key_env"])
    return env


def game_config(match: dict, seats: list[dict], out: Path, window: bool) -> dict:
    """The game's own match config (docs/spec.md §6)."""
    r = match["rules"]
    coach_seat = next((s["seat"] for s in match["seats"] if s.get("coach") == "person"), -1)
    # The battle's seed is text because a JSON number read by the game keeps only 53 bits; the sim reads it whole.
    cfg = {"match_id": str(match["id"]), "seed": str(dice(match["seed"], "battle")), "map": r["map"], "max_ticks": r["max_ticks"],
           "players": [{"faction": s["role"], "controller": made["controller"], **({"team": s["team"]} if s.get("team") else {})}
                       for s, made in zip(match["seats"], seats)],
           "time_mode": "realtime" if window else "fast", "speed": 1.0, "headless": not window,
           "trace_path": str(out / "trace.jsonl"), "replay_path": str(out / "replay.json"),
           "circuit": {"events": str(out / "events.jsonl"), "names": [s["contestant"]["name"] for s in match["seats"]],
                       "hold": coach_seat >= 0 or any(m["controller"]["type"] == "human" for m in seats), "coach_seat": coach_seat}}
    if r["ruleset"] != "v1":   # a v1 config carries no ruleset key; v1 has no pool, so it plays its one map
        cfg["ruleset"] = r["ruleset"]
    elif r["map"] == "pool" or r["map"].startswith("new"):      # nor can it make maps
        cfg["map"] = "res://data/maps/district_one.json"
    if r["friction"] != "off":
        cfg["friction"] = r["friction"]
    if r["airships"] == "on":
        cfg["airships"] = True
    if r.get("thinking_cost") == "tokens":   # #119: off leaves the config without the key
        cfg["thinking_cost"] = "tokens"
    return cfg


# ----------------------------------------------------------------------------- trace -> result
def missed(d: dict) -> bool:
    """A decision that brought no usable answer: the call failed, ran out of time, or held no order, not even to wait."""
    return bool(d.get("timed_out") or (d.get("raw") or {}).get("error") or not d.get("commands"))


def excused(d: dict) -> bool:
    """A missed turn that was not the player's fault: its model could not be reached or its service failed."""
    return bool(not d.get("timed_out") and (d.get("raw") or {}).get("error"))


def places_of(end: dict, n: int) -> list[int]:
    """Every seat's place from a match's last trace line or its replay. A match of two says only who won."""
    if end.get("places"):
        return [int(p) for p in end["places"]]
    return [1 if end["winner"] in (p, n, -1) else 2 for p in range(n)]


def score_of(p: int, places: list[int], seats: list[dict]) -> float:
    """The share of its rivals a seat finished ahead of, half for a rival it drew with: 1.0 for whoever wins."""
    team = seats[p].get("team")
    rivals = [q for i, q in enumerate(places) if i != p and not (team and seats[i].get("team") == team)]
    return round(sum(0.5 if q == places[p] else float(q > places[p]) for q in rivals) / len(rivals), 3)


def listed(names: list[str]) -> str:
    return names[0] if len(names) == 1 else ", ".join(names[:-1]) + " and " + names[-1]


def build_result(match: dict, rows: list[dict]) -> dict:
    end = rows[-1] if rows else {}
    if end.get("type") != "match_end" or not end.get("end_reason"):
        raise CircuitError("the match was stopped before it was decided", "told_to")
    n = len(match["seats"])
    winner, seats = end["winner"], []
    winners = end.get("winners", [winner] if winner < n else [])
    places = places_of(end, n)
    for p, s in enumerate(match["seats"]):
        c = s["contestant"]
        ds = [r for r in rows if r.get("type") == "decision" and r["player"] == p]
        model = c["player"]["kind"] == "model"
        st = end["stats"][str(p)]
        results = [r for d in ds for cmd, r in zip(d["commands"], d["results"]) if cmd.get("tool") not in ("wait", "note")]
        tok = [d.get("tokens") or {} for d in ds]
        measures = {k: st[k] for k in GAME["measures"] if k in st}
        measures["orders_given"] = len(results)
        measures["orders_refused"] = sum(1 for r in results if not r.get("ok"))
        told_during = any((d.get("prompt_meta") or {}).get("order_tick", 0) > 0 for d in ds)
        seats.append({
            "seat": p, "contestant": f"{c['id']}@{c['version']}", "role": s["role"], **({"team": s["team"]} if s.get("team") else {}),
            "place": places[p], "score": score_of(p, places, match["seats"]),
            "turns": len(ds), "missed": sum(map(missed, ds)) if model else 0,
            **({"excused": sum(map(excused, ds)), "coached": told_during} if model else {}), "measures": measures,
            "think_seconds": round(sum(d["latency_ms"] for d in ds) / 1000, 1) if model else None,
            "tokens": {"in": sum(int(t.get("prompt") or 0) for t in tok), "out": sum(int(t.get("completion") or 0) for t in tok),
                       "uncounted": sum(1 for t in tok if not t.get("prompt"))} if model else None,
        })
    names = [s["contestant"]["name"] for s in match["seats"]]
    clock = "%d:%02d" % divmod(end["ticks"] * TICK_MS // 1000, 60)
    many = n > 2 or len(winners) > 1
    how = {"hq": "destroyed the last enemy headquarters" if many else "destroyed the enemy headquarters",
           "elimination": "left the enemy nothing to fight with", "mast": "held the Neon Masts", "surrender": "saw the enemy give up",
           "tick_cap": "had the healthier headquarters when time ran out"}.get(end["end_reason"], end["end_reason"])
    top = [names[p] for p in (winners or [p for p in range(n) if places[p] == 1])]
    return {"circuit": 1, "match": match["id"], "game": GAME["game"], "game_version": GAME["version"], "state": "finished", "seed": match["seed"],
            "clock": "live" if rows[0].get("time_mode") == "realtime" else "charged",
            "headline": f"{listed(top)} {how} after {clock}." if winners else f"{listed(top)} drew after {clock}.",
            "seats": seats, "map": rows[0].get("map_name", ""), "ended_by": end["end_reason"], "hash": end["final_hash_hex"]}


# ----------------------------------------------------------------------------- the commands
def play(match: dict, out: Path, godot: str, *, window: bool = False, close_after: float | None = None, silent: bool = False) -> dict:
    out.mkdir(parents=True, exist_ok=True)
    for f in LEFT:   # an earlier match in this folder must never pass for this one
        (out / f).unlink(missing_ok=True)
    kinds = [s["contestant"]["player"].get("kind") for s in match["seats"]]
    coached = [s["seat"] for s in match["seats"] if s.get("coach") == "person"]
    need(window or not ("person" in kinds or coached), "a person plays or coaches in this match: use the window command")
    need(len(coached) + ("person" in kinds) <= 1, "one screen can show one side: coach one seat, and nobody plays another")
    seats = [make_seat(s, out, godot, match.get("turn_seconds")) for s in match["seats"]]
    servers = profiles.assign_servers(seats)
    for made in seats:
        ctl = made["controller"]
        if ctl.get("base_url"):   # a llama-server this harness starts for a local GGUF profile
            made.setdefault("runtime", {})["base_url"] = str(ctl.pop("base_url"))
    cfg = out / "game_config.json"
    cfg.write_text(json.dumps(game_config(match, seats, out, window), indent=1, ensure_ascii=False) + "\n", encoding="utf-8")
    cmd = [godot] + (["--audio-driver", "Dummy"] if silent else []) + ["--path", str(GAME_DIR)]
    if window:
        if close_after is None and "person" not in kinds:
            close_after = WATCH_AFTER_S
        cmd += ["--", f"--match={cfg}"] + ([f"--close-after={close_after}"] if close_after is not None else [])
    else:
        cmd += ["--headless", "-s", CLI_SCRIPT, "--", f"--match={cfg}"]
    log = out / "game.log"
    with llama_servers(servers, out), open(log, "w", encoding="utf-8") as f:
        subprocess.run(cmd, stdout=f, stderr=subprocess.STDOUT, cwd=str(REPO_ROOT), env=runtime_env(seats))
    trace = out / "trace.jsonl"
    said = parse_summary(log.read_text(encoding="utf-8", errors="replace")) or {}
    need(trace.exists() and (out / "replay.json").exists(), said.get("error") or f"the game stopped before the match was over; see {log}",
         "computer")   # the league may play it again
    return build_result(match, list(read_jsonl(trace)))


def write_result(out: Path, result: dict) -> None:
    out.mkdir(parents=True, exist_ok=True)
    (out / "result.json").write_text(json.dumps(result, indent=1, ensure_ascii=False) + "\n", encoding="utf-8")


def stopped(match: dict, why: str, because: str) -> dict:
    return {"circuit": 1, "match": match["id"], "game": HERE, "game_version": GAME["version"], "state": "stopped", "seed": match["seed"],
            "why": why, "because": because}


def verify(match: dict, out: Path, godot: str) -> dict:
    """Play the replay again, asking no model: the same final state, the same winner, the same happenings seen by the
    same seats. Every order in the replay must be one the events tell of."""
    result = json.loads((out / "result.json").read_text(encoding="utf-8"))
    events = list(read_jsonl(out / "events.jsonl"))
    replay = json.loads((out / "replay.json").read_text(encoding="utf-8"))
    world = out / "world.jsonl"
    p = subprocess.run([godot, "--headless", "--path", str(GAME_DIR), "-s", "res://runner/circuit_verify.gd", "--",
                        f"--replay={out / 'replay.json'}", f"--out={world}"], capture_output=True, text=True, cwd=str(REPO_ROOT),
                       env=runtime_env([]))
    got = parse_summary(p.stdout) or {"error": (p.stdout + p.stderr)[-2000:]}
    need(not got.get("error"), str(got.get("error")))
    again = list(read_jsonl(world))
    world.unlink()
    need(got["ok"] and got["got"] == result["hash"], f"the final state differs: {got['got']}, and the result says {result['hash']}")
    need(result["match"] == match["id"] and str(dice(result["seed"], "battle")) == replay["config"]["seed"], "the result belongs to another match")
    need([s["place"] for s in result["seats"]] == places_of(got, len(match["seats"])), "the places differ")
    told = [{k: v for k, v in e.items() if k != "n"} for e in events if e["type"] == "fact" and e["do"] not in ("over", "coach")]
    need(told == again, "what happened on the map differs from the events")
    ordered = [(e["seat"], e["data"]["command"]) for e in events if e["type"] == "action" and e.get("by") != "game"]
    need(ordered == [(a["player"], a["cmd"]) for a in replay["actions"]], "the orders differ from the events")
    return got


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("command", choices=["setup", "run", "window", "verify", "replay"])
    ap.add_argument("match", type=Path, nargs="?", help="the match file")
    ap.add_argument("out", type=Path, nargs="?", help="the match's folder")
    ap.add_argument("--close-after", type=float, metavar="S",
                    help=f"window: close S seconds after the end (default {WATCH_AFTER_S}; with a person playing, when they close it)")
    ap.add_argument("--silent", action="store_true", help="window: no sound")
    ap.add_argument("--godot", default=None)
    a = ap.parse_args(argv)
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))   # leaving through the exception stops the game too
    try:
        godot = find_godot(a.godot)
        need(godot, "godot not found (set --godot or $GODOT)")
        if a.command == "setup":
            ensure_imported(godot)
            need((GAME_DIR / ".godot" / "global_script_class_cache.cfg").exists(), "godot could not import the project")
            return 0
        need(a.match and a.out, "name the match file and the match's folder")
        out = a.out.resolve()
        if a.command == "replay":
            return subprocess.run([str(REPO_ROOT / "scripts" / "play.sh"), f"--replay={out / 'replay.json'}"]).returncode
        match = load_match(a.match)
        if a.command == "verify":
            got = verify(match, out, godot)
            print(f"the same match again: {got['ticks'] * TICK_MS / 1000:.0f} s, {got['actions']} orders, final state {got['got']}")
            return 0
        try:
            r = play(match, out, godot, window=a.command == "window", close_after=a.close_after, silent=a.silent)
        except SystemExit:
            write_result(out, stopped(match, "the match was told to stop", "told_to"))
            raise
        except (CircuitError, profiles.ProfileError, OSError, RuntimeError) as e:
            write_result(out, stopped(match, str(e), getattr(e, "because", "computer")))
            raise
        write_result(out, r)
    except (CircuitError, profiles.ProfileError, OSError, RuntimeError, ValueError, KeyError) as e:
        print(f"error: {e}" if not isinstance(e, KeyError) else f"error: {e} is missing", file=sys.stderr)
        return 1
    print(r["headline"])
    for s in r["seats"]:
        think = f", {s['missed']} missed, {s['think_seconds']} s thinking" if s["tokens"] else ""
        print(f"  seat {s['seat']} {s['role']:8s} {s['contestant']:24s} place {s['place']}  score {s['score']}  {s['turns']} turns{think}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
