#!/usr/bin/env python3
"""From an order to what came of it: joins a match's trace with its world record (docs/training-record.md).

    python3 harness/training_record.py <trace.jsonl> <world.jsonl> --out <dir>

The world record comes from the replay (game/runner/world_record.gd). Written into <dir>, beside the trace, which stays
as it is:

    talk.jsonl      what was said to a seat: when, who could hear it, which decision saw it first
    orders.jsonl    one line per command: id, who changed it on its way, what came of it, as facts with ids and times
    hidden.jsonl    per decision: what stood on the map and the seat could not see. NEVER for a prompt.

Nothing here is a reward. Each fact says how it hangs together with the order:

    "link": "id"      the simulation's own chain of ids: this order placed this site, this unit fired that shot
    "link": "while"   done by a unit while this was its last order. The order let it happen; whether it wanted it is open.

What merely happened later is not listed under an order at all.
"""
from __future__ import annotations

import argparse
import json
import re
from collections import Counter, defaultdict
from pathlib import Path

from common import read_jsonl

VERSION = 1
MODEL_TYPES = ("llm", "remote_api")
UNIT_TOOLS = ("move", "attack_move", "attack", "gather", "stop", "build", "use_ability")
SAID = re.compile(r"^- Latest order \(given at tick (\d+)[^)]*\): (.*)$", re.M)


def units_of(cmd: dict) -> list[int]:
    if "units" in cmd:
        return [int(u) for u in cmd["units"]]
    return [int(cmd["unit"])] if cmd["tool"] in ("build", "use_ability") and "unit" in cmd else []


def key(tick: int, seat: int, cmd: dict) -> tuple:
    """The same command in trace and replay: one writes 28.0 where the other writes 28."""
    whole = {k: int(v) if isinstance(v, float) and v.is_integer() else v for k, v in cmd.items()}
    return tick, seat, json.dumps(whole, sort_keys=True)


def decisions(trace: list[dict]) -> list[dict]:
    """Every decision with an id: s<seat>.d<its number>."""
    count: Counter = Counter()
    out = []
    for r in trace:
        if r["type"] == "decision":
            p = r["player"]
            out.append({"id": f"s{p}.d{count[p]}", "seat": p, "rec": r})
            count[p] += 1
    return out


def talk(decs: list[dict]) -> list[dict]:
    """What a coach said, as far as a trace of today shows it: read from the words in the prompts themselves, because
    prompt_meta.order is stamped after the answer and can name an order the model had not seen. An order that was
    replaced before any decision saw it is lost here; only the running match could record it."""
    out: list[dict] = []
    known: dict[int, tuple] = {}
    for d in decs:
        r, p = d["rec"], d["seat"]
        prompt = str(r["prompt_meta"].get("user_prompt") or "")
        m = SAID.search(prompt)
        said = (int(m[1]), m[2]) if m else None
        if said and said != known.get(p):
            known[p] = said
            out.append({"v": VERSION, "id": f"t{len(out)}", "tick": said[0], "from": f"coach:{p}", "to": [p], "heard_by": [p],
                        "text": said[1], "first_seen_by": d["id"], "first_seen_tick": r["tick"], "first_acted_tick": r["apply_tick"]})
    return out


def asked(rec: dict) -> list[dict]:
    """The tool calls as the model wrote them."""
    raw = rec.get("raw") if isinstance(rec.get("raw"), dict) else {}
    return [{"tool": c.get("name"), **(c.get("arguments") or {})} for c in raw.get("tool_calls_raw") or []]


def orders(decs: list[dict], world: list[dict], end: int) -> list[dict]:
    """One line per command, with the facts that hang on it."""
    # 1. every submitted command of the replay belongs to a command of a decision
    waiting: dict = defaultdict(list)
    out: list[dict] = []
    for d in decs:
        r = d["rec"]
        sites = {tuple(b["tile"]): b["id"] for b in (r["obs"].get("own") or {}).get("buildings", []) if not b.get("done", True)}
        wrote = [a for a in asked(r) if a["tool"] == "build"]
        builds = 0
        for i, (c, res) in enumerate(zip(r["commands"], r["results"])):
            o = {"v": VERSION, "id": f"{d['id']}.c{i}", "decision": d["id"], "seat": d["seat"], "decided_tick": r["tick"],
                 "tick": r.get("applied_tick", r["apply_tick"]), "cmd": c, "ok": bool(res.get("ok")), "facts": []}
            if not o["ok"]:
                o["error"] = res.get("error", "")
            if c["tool"] == "build":
                if builds < len(wrote):
                    a = wrote[builds]
                    at = (int(a.get("x", -1)), int(a.get("y", -1)))
                    if at != (int(c["x"]), int(c["y"])):
                        o["asked"] = a
                        if at in sites:
                            o["asked_own_site"] = sites[at]
                builds += 1
            out.append(o)
            if c["tool"] not in ("wait", "note"):
                waiting[key(o["tick"], d["seat"], c)].append(o)
    lost = 0
    for w in world:
        if w["type"] == "action":
            q = waiting.get(key(w["tick"], w["seat"], w["cmd"]))
            if q:
                q.pop(0)["n"] = w["n"]
            else:
                lost += 1
    if lost:
        raise SystemExit(f"{lost} commands of the replay are not in the trace: do these two belong together?")

    # 2. walk the world once. standing: a unit's last order. made: what an order brought into being.
    by_tick = defaultdict(list)
    for o in sorted((o for o in out if o["ok"] and "n" in o), key=lambda o: o["n"]):
        by_tick[o["tick"]].append(o)
    standing: dict[int, dict] = {}
    made: dict[int, dict] = {}
    queues: dict[int, list] = defaultdict(list)
    tech: dict = {}
    seen_ticks = set()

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
                q = queues[int(c["building"])]
                if 0 <= int(c.get("index", 0)) < len(q):
                    fact(q.pop(int(c.get("index", 0))), tick, "cancelled", "id", by_order=o["id"])
            elif c["tool"] == "research":
                tech[(o["seat"], c["tech"])] = o

    for w in world:
        t = w["tick"]
        if t not in seen_ticks:
            seen_ticks.add(t)
            hand_over(t)
        if w["type"] == "order":
            o = standing.get(w["unit"])
            if o is not None and w["to"] == "idle":
                fact(o, t, "unit_idle", "while", unit=w["unit"])
        if w["type"] == "shots":
            for a, b, hits, dmg in w["pairs"]:
                if a in standing:
                    fact(standing[a], t, "damage", "while", unit=a, target=b, hits=hits, damage=dmg)
        if w["type"] != "event":
            continue
        e, a, b = w["event"], w.get("from"), w.get("to")
        if e == "build_start":
            o = next((o for o in by_tick.get(t, []) if o["cmd"]["tool"] == "build" and int(o["cmd"]["unit"]) == a), None)
            if o:
                fact(o, t, "resumed" if w.get("resume") else "site_placed", "id", entity=b, type=w["unit_type"])
                if not w.get("resume"):
                    made[b] = o
        elif e == "build_done":
            for o in {id(x): x for x in (made.get(b), standing.get(a)) if x}.values():
                fact(o, t, "finished", "id", entity=b, type=w["unit_type"])
        elif e in ("train_done", "train_failed"):
            if a in made and e == "train_done":
                fact(made[a], t, "trained_here", "id", entity=b, type=w["unit_type"])
            if queues[a]:
                o = queues[a].pop(0)
                fact(o, t, "trained" if e == "train_done" else "failed", "id", entity=b, type=w["unit_type"])
                if e == "train_done":
                    made[b] = o
        elif e == "research_done" and (w["owner"], w["tech"]) in tech:
            fact(tech[(w["owner"], w["tech"])], t, "researched", "id", tech=w["tech"])
        elif e == "deposit":
            if a in standing:
                fact(standing[a], t, "earned", "while", unit=a, at=b, brass=w["damage"])
        elif e == "death":
            for o, how in ((made.get(b), "id"), (standing.get(b), "while")):
                if o:
                    fact(o, t, "fell", how, entity=b, type=w["unit_type"], by_units=w.get("by_units", []), by_seat=w.get("by"))
            for u in w.get("by_units", []):
                if u in standing:
                    fact(standing[u], t, "destroyed", "while", unit=u, entity=b, type=w["unit_type"], shared=len(w["by_units"]) > 1)
                if u in made:
                    fact(made[u], t, "destroyed", "id", unit=u, entity=b, type=w["unit_type"], shared=len(w["by_units"]) > 1)
        elif e in ("ability", "jam", "sweep", "mast_capture"):
            if a in standing:
                fact(standing[a], t, e, "while", unit=a, target=b)
    for o in out:
        o["facts"].sort(key=lambda f: f["tick"])
        o["watched_until"] = end
    return out


def hidden(decs: list[dict], world: list[dict]) -> list[dict]:
    """Per decision of a model: everything of other seats that stood on the map and that the seat could not see."""
    states = {w["tick"]: w for w in world if w["type"] == "state"}
    out = []
    for d in decs:
        w = states.get(d["rec"]["tick"])
        if d["rec"]["controller"] in MODEL_TYPES and w:
            out.append({"v": VERSION, "scope": "world", "decision": d["id"], "tick": w["tick"], "seats": w["seats"],
                        "unseen": [e for e in w["entities"] if e["seat"] != d["seat"] and d["seat"] not in e["seen_by"]]})
    return out


def build(trace: list[dict], world: list[dict]) -> dict:
    if not world or world[-1]["type"] != "world_end" or not world[-1]["ok"]:
        raise SystemExit("the replay did not come to its recorded hash, so nothing after the difference is true: play it with "
                         "the code of the commit in match_start.git_sha")
    decs = decisions(trace)
    return {"decisions": decs, "talk": talk(decs), "orders": orders(decs, world, world[-1]["tick"]), "hidden": hidden(decs, world)}


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("trace")
    ap.add_argument("world")
    ap.add_argument("--out", required=True)
    a = ap.parse_args()
    r = build(list(read_jsonl(a.trace)), list(read_jsonl(a.world)))
    out = Path(a.out)
    out.mkdir(parents=True, exist_ok=True)
    for k in ("talk", "orders", "hidden"):
        with open(out / f"{k}.jsonl", "w") as f:
            for row in r[k]:
                f.write(json.dumps(row, separators=(",", ":"), ensure_ascii=False) + "\n")
    print(json.dumps({k: len(v) for k, v in r.items()}))


if __name__ == "__main__":
    main()
