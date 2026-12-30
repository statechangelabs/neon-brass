#!/usr/bin/env python3
"""From an order to what came of it: the record beside a match's trace (docs/training-record.md).

    python3 harness/training_record.py traces/x.jsonl --replay recordings/x.replay.json

plays the finished match again (game/runner/world_record.gd) and writes two files beside the trace, which stays as it is:

    x.world.ndjson    what was true: events, fights, and the whole map at every decision of a model
    x.orders.ndjson   one line per command, linked by decision id to the original answer in the trace

The third file, x.talk.ndjson, is written by the match itself (game/runner/talk_writer.gd). For older matches talk() reads
the conversation out of the prompts, as far as they show it.

The two files made here know the future and what the fog hid. Every line says "scope": "world", and none of it may go into
a prompt. They end in .ndjson because everything that collects traces takes every *.jsonl of a folder.

Nothing here is a reward. Each fact says how it hangs together with the order:

    "link": "id"      the simulation's own chain of ids: this order placed this site, this unit came out of it
    "link": "while"   done by, or to, a unit while this was its last order. Whether the order wanted it is open.

What merely happened later is not listed under an order at all.
"""
from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
import tempfile
from collections import Counter, defaultdict
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from common import GAME_DIR, LLM_TYPES, find_godot, read_jsonl  # noqa: E402

VERSION = 1
SAID = re.compile(r"^- Latest order \(given at tick (\d+)[^)]*\): (.*)$", re.M)


def beside(trace: str | Path, kind: str) -> Path:
    """x.jsonl or x.jsonl.gz -> x.<kind>.ndjson"""
    p = Path(trace)
    return p.with_name(re.sub(r"\.jsonl(\.gz)?$", "", p.name) + f".{kind}.ndjson")


def recorded(d: dict) -> bool:
    """All seats with observations, plus model and teacher prompts even in lean traces."""
    return bool(d.get("obs")) or d.get("controller") in LLM_TYPES or "system_prompt" in (d.get("prompt_meta") or {})


# ------------------------------------------------------------------ the general part: any game could fill this
def decisions(trace: list[dict]) -> list[dict]:
    """Every decision with an id: s<seat>.d<its number>. A command is <decision>.c<its place in the answer>."""
    count: Counter = Counter()
    out = []
    for r in trace:
        if r["type"] == "decision":
            p = r["player"]
            out.append({"id": f"s{p}.d{count[p]}", "seat": p, "rec": r})
            count[p] += 1
    return out


def talk(trace: str | Path, decs: list[dict], rows: list[dict] | None = None) -> list[dict]:
    """Keep each utterance, even if superseded. The old stamp could be newer than the prompt (#177)."""
    f = beside(trace, "talk")
    if not f.exists():
        return from_prompts(decs)
    events = list(read_jsonl(f))
    if (not events or events[0].get("type") != "talk_start" or events[0].get("talk_v") != VERSION
            or events[-1].get("type") != "talk_end"):
        raise SystemExit("incomplete or unsupported conversation")
    if rows and (events[0]["match_id"] != rows[0]["match_id"] or events[-1]["tick"] != rows[-1]["ticks"]
                 or events[-1].get("final_hash_hex") != rows[-1].get("final_hash_hex")):
        raise SystemExit("conversation belongs to a different match")
    index = {d["id"]: d for d in decs}
    out = {}
    for r in events[1:-1]:
        if r["type"] == "say":
            if r["id"] in out:
                raise SystemExit("duplicate conversation id")
            msg = {k: r[k] for k in ("id", "tick", "from", "to", "heard_by", "kind", "text")}
            out[r["id"]] = dict(msg, seen_by={})
        elif r["type"] == "seen":
            d = index.get(r["decision"])
            s = out.get(r["say"])
            if (not d or not s or r["seat"] not in s["heard_by"] or r["seat"] != d["seat"]
                    or r["tick"] < s["tick"] or r["tick"] != d["rec"]["tick"] or r["apply_tick"] != d["rec"]["apply_tick"]
                    or str(r["seat"]) in s["seen_by"]):
                raise SystemExit("inconsistent conversation receipt")
            s["seen_by"][str(r["seat"])] = {k: r[k] for k in ("decision", "tick", "apply_tick")}
        else:
            raise SystemExit("unrecognised conversation event")
    for m in out.values():
        m["first_seen"] = min(m["seen_by"].values(), key=lambda x: x["tick"], default=None)
    return list(out.values())


def from_prompts(decs: list[dict]) -> list[dict]:
    """An old trace may only retain words that reached a prompt. A missing order need not mean a withdrawal."""
    said = {}
    for d in sorted(decs, key=lambda d: d["rec"]["tick"]):
        r, p = d["rec"], d["seat"]
        pm = r.get("prompt_meta") or {}
        block = pm.get("orders_block") or pm.get("user_prompt") or ""
        strategy = re.search(r"^- Strategy: (.*)$", block, re.M)
        order = SAID.search(block)
        for kind, tick, text in (("strategy", 0, strategy[1] if strategy else ""),
                                 ("order", int(order[1]) if order else 0, order[2] if order else "")):
            key = (p, kind, tick, text)
            if not text or key in said:
                continue
            seen = {"decision": d["id"], "tick": r["tick"], "apply_tick": r["apply_tick"]}
            said[key] = {"id": f"t{len(said)}", "tick": tick, "from": f"coach:{p}", "to": [p], "heard_by": [p],
                         "kind": kind, "text": text, "source": "prompts", "first_seen": seen, "seen_by": {str(p): seen}}
    return sorted(said.values(), key=lambda s: s["tick"])


# ------------------------------------------------------------------ what is Neon Brass's own
def key(tick: int, seat: int, cmd: dict) -> tuple:
    """The same command in trace and replay: one writes 28.0 where the other writes 28."""
    def whole(v):
        if isinstance(v, dict):
            return {k: whole(x) for k, x in v.items()}
        if isinstance(v, list):
            return [whole(x) for x in v]
        return int(v) if isinstance(v, float) and v.is_integer() else v

    return tick, seat, json.dumps(whole(cmd), sort_keys=True)


def units_of(cmd: dict) -> list[int]:
    if cmd["tool"] in ("move", "attack", "attack_move", "stop", "gather") and "units" in cmd:
        return [int(u) for u in cmd["units"]]
    return [int(cmd["unit"])] if cmd["tool"] in ("build", "use_ability") and "unit" in cmd else []


def commands(decs: list[dict]) -> list[dict]:
    """One entry per command of every decision, still without facts."""
    out = []
    for d in decs:
        r = d["rec"]
        raw = r.get("raw") if isinstance(r.get("raw"), dict) else {}
        for i, (c, res) in enumerate(zip(r["commands"], r["results"], strict=True)):
            o = {"type": "order", "scope": "world", "id": f"{d['id']}.c{i}", "decision": d["id"], "seat": d["seat"], "decided_tick": r["tick"],
                 "tick": r.get("applied_tick", r["apply_tick"]), "cmd": c, "ok": bool(res.get("ok")), "facts": []}
            if res.get("skipped"):
                o["skipped"] = res["skipped"]
            if not o["ok"]:
                o["error"] = res.get("error", "")
            if i == 0 and raw.get("repairs"):
                o["repairs_of_this_answer"] = raw["repairs"]
            out.append(o)
    return out


def orders(decs: list[dict], world: list[dict]) -> list[dict]:
    """One line per command, with the facts that hang on it."""
    out = commands(decs)
    waiting: dict = defaultdict(list)
    for o in out:
        if o["cmd"]["tool"] not in ("wait", "note") and o.get("error") not in ("not_applied", "dropped_over_limit", "pending"):
            waiting[key(o["tick"], o["seat"], o["cmd"])].append(o)
    strangers = 0
    for w in world:
        if w["type"] == "action":
            q = waiting.get(key(w["tick"], w["seat"], w["cmd"]))
            if q:
                o = q.pop(0)
                if (o["ok"] != w["ok"] or o.get("error") != w.get("error")
                        or ("skipped" in w and o.get("skipped") != w["skipped"])):
                    raise SystemExit(f"{o['id']}: command result differs between replay and trace")
                o["n"] = w["n"]
            else:
                strangers += 1
    missing = sum(map(len, waiting.values()))
    if strangers or missing:
        raise SystemExit(f"unmatched commands ({strangers} replay only, {missing} trace only): do these two belong together?")

    by_tick = defaultdict(list)
    for o in sorted((o for o in out if o["ok"] and "n" in o), key=lambda o: o["n"]):
        by_tick[o["tick"]].append(o)
    standing: dict[int, dict] = {}             # unit -> the last order it was given
    made: dict[int, list] = defaultdict(list)  # entity -> the orders that brought it into being
    queues: dict[int, list] = defaultdict(list)
    tech: dict = {}
    mast: dict[int, list] = {}                 # mast -> the orders under which it was taken
    done_ticks: set = set()
    builds: dict = defaultdict(list)

    def fact(o, tick, what, link, **kw):
        o["facts"].append({"tick": tick, "what": what, "link": link, **kw})

    def hand_over(tick):
        for o in by_tick.get(tick, []):
            c = o["cmd"]
            for u in dict.fromkeys(units_of(c)):
                if u in o.get("skipped", []):
                    continue
                old = standing.get(u)
                if old is not None and old is not o:
                    fact(old, tick, "replaced", "id", unit=u, by_order=o["id"])
                standing[u] = o
            if c["tool"] == "build":
                builds[tick, o["seat"], int(c["unit"]), c["building"]].append(o)
            elif c["tool"] == "train":
                queues[int(c["building"])] += [o] * int(c.get("count", 1))
            elif c["tool"] == "cancel":
                q, i = queues[int(c["building"])], int(c.get("index", 0))
                if 0 <= i < len(q):
                    fact(q.pop(i), tick, "cancelled", "id", by_order=o["id"])
            elif c["tool"] == "research":
                tech[(o["seat"], c["tech"])] = o

    for w in world:
        t = w["tick"]
        if w["type"] in ("action", "event", "order", "shots") and t not in done_ticks:
            done_ticks.add(t)
            hand_over(t)
        if w["type"] == "order" and w["to"] == "idle" and w["unit"] in standing:
            fact(standing[w["unit"]], t, "unit_idle", "while", unit=w["unit"])
        elif w["type"] == "shots":
            for a, b, hits, dmg in w["pairs"]:
                if a in standing:
                    fact(standing[a], t, "damage", "while", unit=a, target=b, hits=hits, damage=dmg)
        if w["type"] != "event":
            continue
        e, a, b = w["event"], w.get("from"), w.get("to")
        if e == "build_start":
            pending = builds[t, w["owner"], a, w["unit_type"]]
            if pending:
                o = pending.pop(0)
                fact(o, t, "resumed" if w.get("resume") else "site_placed", "id", entity=b, entity_type=w["unit_type"])
                made[b].append(o)
        elif e == "build_done":
            for o in made[b]:
                fact(o, t, "finished", "id", entity=b, entity_type=w["unit_type"])
        elif e in ("train_done", "train_failed"):
            i = next((i for i, o in enumerate(queues[a]) if o["cmd"]["unit"] == w["unit_type"]), None)
            if i is not None:
                o = queues[a].pop(i)
                fact(o, t, "trained" if e == "train_done" else "failed", "id", entity=b, entity_type=w["unit_type"])
                if e == "train_done":
                    made[b].append(o)
            if e == "train_done":
                for o in made.get(a, []):
                    fact(o, t, "trained_here", "id", entity=b, at=a, entity_type=w["unit_type"])
        elif e == "build_failed":
            for o in made.get(b, []):
                fact(o, t, "failed", "id", entity=b, entity_type=w["unit_type"])
        elif e == "research_done" and (w["owner"], w["tech"]) in tech:
            fact(tech[(w["owner"], w["tech"])], t, "researched", "id", tech=w["tech"])
        elif e == "deposit":
            if a in standing:
                fact(standing[a], t, "earned", "while", unit=a, at=b, brass=w["damage"])
            for o in made.get(b, []):
                fact(o, t, "banked_here", "id", unit=a, at=b, brass=w["damage"])
        elif e == "mast_capture":
            for o in mast.pop(b, []):
                fact(o, t, "mast_lost", "id", mast=b, to_seat=w["owner"])
            takers = {standing[u]["id"]: standing[u] for u in w.get("by_units", []) if u in standing}
            mast[b] = list(takers.values())
            for o in mast[b]:
                fact(o, t, "mast_taken", "while", mast=b, units=[u for u in w["by_units"] if standing.get(u) is o])
        elif e in ("death", "scuttled"):
            by = {"by_units": w.get("by_units", []), "by_seat": w.get("by")}
            for o in made.get(b, []):
                fact(o, t, "fell", "id", entity=b, entity_type=w["unit_type"], **by)
            if b in standing:
                fact(standing.pop(b), t, "fell", "while", entity=b, entity_type=w["unit_type"], **by)
            for u in by["by_units"]:
                part = dict(unit=u, entity=b, entity_type=w["unit_type"], of_seat=w["owner"], shared_by=len(by["by_units"]))
                if u in standing:
                    fact(standing[u], t, "hit_on_death", "while", **part)
                for o in made.get(u, []):
                    fact(o, t, "hit_on_death", "id", **part)
        elif e in ("ability", "jam", "sweep") and a in standing:
            fact(standing[a], t, e, "while", unit=a, target=b)
    for m in next((w.get("masts", []) for w in reversed(world) if w["type"] == "state"), []):
        for o in mast.get(m["id"], []):
            if m["seat"] == o["seat"]:
                fact(o, world[-1]["tick"], "mast_held", "id", mast=m["id"])
    for o in out:
        o["facts"].sort(key=lambda f: f["tick"])
    return out


def states(world: list[dict]) -> dict[int, dict]:
    return {w["tick"]: w for w in world if w["type"] == "state"}


def unseen(state: dict, seat: int) -> list[dict]:
    """What stood on the map at that moment and the seat could not see. Never for a prompt."""
    return [e for e in state["entities"] if e["seat"] != seat and seat not in e["seen_by"]]


# ------------------------------------------------------------------ the files
def check(world: list[dict]) -> None:
    if not world or world[-1]["type"] != "world_end" or not world[-1]["ok"]:
        at = world[-1].get("first_divergence", "?") if world else "?"
        raise SystemExit(f"the replay did not come to its recorded end (first difference: tick {at}), so this would not be true. Play it "
                         "with the game of the commit in match_start.git_sha: --game <folder>")


def play_again(replay: Path, out: Path, ticks: list[int], game: Path, godot: str) -> list[dict]:
    """The world file, at the game's own pace after the match: some seconds."""
    with tempfile.NamedTemporaryFile("w", suffix=".json") as f:
        json.dump(sorted(set(ticks)), f)
        f.flush()
        p = subprocess.run([godot, "--headless", "--path", str(game), "-s", "res://runner/world_record.gd", "--",
                            f"--replay={Path(replay).resolve()}", f"--out={Path(out).resolve()}", f"--at={f.name}"], capture_output=True, text=True)
    if not out.exists() or p.returncode not in (0, 3) or "SCRIPT ERROR" in p.stderr:
        raise SystemExit(f"the match could not be played again:\n{p.stdout[-800:]}{p.stderr[-800:]}")
    return list(read_jsonl(out))


def compare_reports(obs: dict, state: dict) -> list[dict]:
    """Compare sightings and last-known reports by stable id, including reports of dead entities (#185)."""
    actual = {e["id"]: e for e in state["entities"]}
    result = []
    for field in ("visible_enemies", "known_enemy_buildings", "reports"):
        for seen in obs.get(field, []):
            entity = actual.get(seen["id"])
            if entity is None:
                status = "gone"
            elif entity["type"].startswith("decoy_") and entity["type"] != seen["type"]:
                status = "decoy"
            elif any(seen.get(k) != entity.get(k) for k in ("x", "y")):
                status = "moved"
            else:
                status = "as_told"
            result.append({"field": field, "id": seen["id"], "status": status})
    return result


def check_pair(rows: list[dict], world: list[dict]) -> None:
    check(world)
    if (world[0].get("world_v") != VERSION or world[0].get("type") != "world_start"
            or any(w.get("scope") != "world" for w in world)):
        raise SystemExit("bad world version or scope")
    start, end = rows[0], rows[-1]
    if (world[0].get("match_id") not in (None, "", start["match_id"]) or world[0]["seed"] != start["seed"]
            or world[-1]["tick"] != end["ticks"] or world[-1]["final_hash_hex"] != end["final_hash_hex"]):
        raise SystemExit("trace and world describe different matches")


def complete(rows: list[dict]) -> None:
    if (not rows or rows[0].get("type") != "match_start" or rows[-1].get("type") != "match_end"
            or any(r.get("match_id") != rows[0]["match_id"] for r in rows)):
        raise SystemExit("expected one complete match trace")


def write_rows(path: Path, rows) -> None:
    with path.open("w", encoding="utf-8") as f:
        for row in rows:
            f.write(json.dumps(row, separators=(",", ":"), ensure_ascii=False) + "\n")


def make(trace: Path, replay: Path | None, game: Path = GAME_DIR, godot: str | None = None) -> dict:
    rows = list(read_jsonl(trace))
    complete(rows)
    decs = decisions(rows)
    messages = talk(trace, decs, rows)
    out = beside(trace, "world")
    if replay is None and not out.exists():
        raise SystemExit("--replay is needed: there is no world file beside this trace yet")
    # Only replace the previous record after the replay and the links have both checked out.
    with tempfile.TemporaryDirectory(dir=out.parent) as tmp:
        tmp_world = Path(tmp) / out.name
        if replay is not None:
            ticks = [d["rec"][k] for d in decs if recorded(d["rec"]) for k in ("tick", "apply_tick")]
            world = play_again(Path(replay), tmp_world, ticks, game, godot or find_godot() or "godot")
        else:
            world = list(read_jsonl(out))
        check_pair(rows, world)
        snapshots = states(world)
        if replay is not None:
            for d in decs:
                r = d["rec"]
                if r.get("obs"):
                    w = snapshots[r["tick"]]
                    reports = compare_reports(r["obs"], w)
                    if reports:
                        w.setdefault("reports", {})[d["id"]] = reports
            write_rows(tmp_world, world)
        found = orders(decs, world)
        head = {"type": "orders_start", "scope": "world", "orders_v": VERSION, "match_id": rows[0]["match_id"],
                "watched_until": world[-1]["tick"], "final_hash_hex": world[-1]["final_hash_hex"]}
        tmp_orders = Path(tmp) / "orders.ndjson"
        write_rows(tmp_orders, [head, *found])
        if replay is not None:
            tmp_world.replace(out)
        tmp_orders.replace(beside(trace, "orders"))
    return {"trace": rows, "world": world, "decisions": decs, "orders": found, "talk": messages}


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("trace", type=Path)
    ap.add_argument("--replay", type=Path, help="the match's replay; without it the world file already there is used")
    ap.add_argument("--game", type=Path, default=GAME_DIR, help="the game folder to play it with (default: this checkout's)")
    ap.add_argument("--godot", default=None)
    a = ap.parse_args()
    r = make(a.trace, a.replay, a.game, a.godot)
    facts = Counter(f["what"] for o in r["orders"] for f in o["facts"])
    print(json.dumps({"decisions": len(r["decisions"]), "orders": len(r["orders"]), "said": len(r["talk"]), "facts": dict(facts.most_common()),
                      "world": str(beside(a.trace, "world")), "orders_file": str(beside(a.trace, "orders"))}))


if __name__ == "__main__":
    main()
