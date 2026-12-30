#!/usr/bin/env python3
"""From an order to what came of it: the record beside a match's trace (docs/training-record.md).

    python3 harness/training_record.py traces/x.jsonl --replay recordings/x.replay.json

plays the finished match again (game/runner/world_record.gd) and writes two files beside the trace, which stays as it is:

    x.world.ndjson    what was true: events, fights, and the whole map at every decision of a model
    x.orders.ndjson   one line per command: its id, what the model wrote, and what came of it, as facts with ids and times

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
    """A decision somebody can learn from: a model's, or a scripted teacher's that recorded the prompt."""
    return d.get("controller") in LLM_TYPES or "system_prompt" in (d.get("prompt_meta") or {})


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


def talk(trace: str | Path, decs: list[dict]) -> list[dict]:
    """What was said: [{id, tick, from, to, heard_by, kind, text, first_seen: {decision, tick, apply_tick} | None}].

    From the talk file when the match wrote one. Else from the words in the prompts ("source": "prompts"): then an order
    that was replaced before any decision saw it is missing. prompt_meta.order is not used, because before December 30,
    2026 it could name an order the model had not seen (#177)."""
    f = beside(trace, "talk")
    if f.exists():
        out = {}
        for r in read_jsonl(f):
            if r["type"] == "say":
                out[r["id"]] = {k: r[k] for k in ("id", "tick", "from", "to", "heard_by", "kind", "text")} | {"first_seen": None}
            elif r["type"] == "seen":
                out[r["say"]]["first_seen"] = {k: r[k] for k in ("decision", "tick", "apply_tick")}
        return list(out.values())
    said: list[dict] = []
    known: dict[int, tuple] = {}
    for d in decs:
        r, p = d["rec"], d["seat"]
        m = SAID.search(str((r.get("prompt_meta") or {}).get("user_prompt") or ""))
        words = (int(m[1]), m[2]) if m else None
        if words and words != known.get(p):
            known[p] = words
            said.append({"id": f"t{len(said)}", "tick": words[0], "from": f"coach:{p}", "to": [p], "heard_by": [p], "kind": "order",
                         "text": words[1], "source": "prompts",
                         "first_seen": {"decision": d["id"], "tick": r["tick"], "apply_tick": r["apply_tick"]}})
    return said


# ------------------------------------------------------------------ what is Neon Brass's own
def key(tick: int, seat: int, cmd: dict) -> tuple:
    """The same command in trace and replay: one writes 28.0 where the other writes 28."""
    whole = {k: int(v) if isinstance(v, float) and v.is_integer() else v for k, v in cmd.items()}
    return tick, seat, json.dumps(whole, sort_keys=True)


def units_of(cmd: dict) -> list[int]:
    if "units" in cmd:
        return [int(u) for u in cmd["units"]]
    return [int(cmd["unit"])] if cmd["tool"] in ("build", "use_ability") and "unit" in cmd else []


def commands(decs: list[dict]) -> list[dict]:
    """One entry per command of every decision, still without facts."""
    out = []
    for d in decs:
        r = d["rec"]
        raw = r.get("raw") if isinstance(r.get("raw"), dict) else {}
        for i, (c, res) in enumerate(zip(r["commands"], r["results"])):
            o = {"type": "order", "scope": "world", "id": f"{d['id']}.c{i}", "decision": d["id"], "seat": d["seat"], "decided_tick": r["tick"],
                 "tick": r.get("applied_tick", r["apply_tick"]), "cmd": c, "ok": bool(res.get("ok")), "facts": []}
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
        if o["cmd"]["tool"] not in ("wait", "note"):
            waiting[key(o["tick"], o["seat"], o["cmd"])].append(o)
    strangers = 0
    for w in world:
        if w["type"] == "action":
            q = waiting.get(key(w["tick"], w["seat"], w["cmd"]))
            if q:
                q.pop(0)["n"] = w["n"]
            else:
                strangers += 1
    if strangers:
        raise SystemExit(f"{strangers} commands of the replay are not in the trace: do these two belong together?")

    by_tick = defaultdict(list)
    for o in sorted((o for o in out if o["ok"] and "n" in o), key=lambda o: o["n"]):
        by_tick[o["tick"]].append(o)
    standing: dict[int, dict] = {}             # unit -> the last order it was given
    made: dict[int, list] = defaultdict(list)  # entity -> the orders that brought it into being
    queues: dict[int, list] = defaultdict(list)
    tech: dict = {}
    mast: dict[int, list] = {}                 # mast -> the orders under which it was taken
    done_ticks: set = set()

    def fact(o, tick, what, link, **kw):
        o["facts"].append({"tick": tick, "what": what, "link": link, **kw})

    def hand_over(tick):
        for o in by_tick.get(tick, []):
            c = o["cmd"]
            for u in units_of(c):
                old = standing.get(u)
                if old is not None and old is not o:
                    fact(old, tick, "replaced", "id", unit=u, by_order=o["id"])
                standing[u] = o
            if c["tool"] == "train":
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
            o = next((o for o in by_tick.get(t, []) if o["cmd"]["tool"] == "build" and int(o["cmd"]["unit"]) == a), None)
            if o:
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
                fact(standing[b], t, "fell", "while", entity=b, entity_type=w["unit_type"], **by)
            for u in by["by_units"]:
                part = dict(unit=u, entity=b, entity_type=w["unit_type"], of_seat=w["owner"], shared_by=len(by["by_units"]))
                if u in standing:
                    fact(standing[u], t, "destroyed", "while", **part)
                for o in made.get(u, []):
                    fact(o, t, "destroyed", "id", **part)
        elif e in ("ability", "jam", "sweep") and a in standing:
            fact(standing[a], t, e, "while", unit=a, target=b)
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
    if not out.exists() or p.returncode not in (0, 3):
        raise SystemExit(f"the match could not be played again:\n{p.stdout[-800:]}{p.stderr[-800:]}")
    return list(read_jsonl(out))


def make(trace: Path, replay: Path | None, game: Path = GAME_DIR, godot: str | None = None) -> dict:
    rows = list(read_jsonl(trace))
    decs = decisions(rows)
    out = beside(trace, "world")
    if replay is None and not out.exists():
        raise SystemExit("--replay is needed: there is no world file beside this trace yet")
    if replay is not None:
        ticks = [d["rec"][k] for d in decs if recorded(d["rec"]) for k in ("tick", "apply_tick")]
        world = play_again(Path(replay), out, ticks, game, godot or find_godot() or "godot")
    else:
        world = list(read_jsonl(out))
    check(world)
    found = orders(decs, world)
    with open(beside(trace, "orders"), "w") as f:
        head = {"type": "orders_start", "scope": "world", "orders_v": VERSION, "match_id": rows[0]["match_id"], "watched_until": world[-1]["tick"]}
        for row in [head, *found]:
            f.write(json.dumps(row, separators=(",", ":"), ensure_ascii=False) + "\n")
    return {"trace": rows, "world": world, "decisions": decs, "orders": found, "talk": talk(trace, decs)}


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
