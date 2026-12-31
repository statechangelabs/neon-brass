#!/usr/bin/env python3
"""Export one completed Neon Brass trace as ATIF 2.0 trajectories, one per seat.

    python3 harness/atif_export.py traces/x.jsonl --out export/x.atif.ndjson
    # Optional separate post-match analysis, after training_record.py:
    python3 harness/atif_export.py traces/x.jsonl --out export/x.atif.ndjson --world-out export/x.world.atif.ndjson

A decision is an independent call. Read its user step with that trajectory's system
instructions, never concatenate prior prompts or other seats. See docs/training-record.md.
"""
from __future__ import annotations

import argparse
import json
import tempfile
from contextlib import ExitStack
from pathlib import Path

import training_record as tr
from common import (TICK_MS, has_omniscient_seat, hosted_answer, is_eval_seed, is_held_out_map,
                    read_jsonl, trace_ruleset, under_a_models_name)
from halo_export import repair_version

NAMESPACE = "com.github.statechangelabs.neon-brass"
SCHEMA = "ATIF-v2.0"


def extra(**fields) -> dict:
    return {"extensions": {NAMESPACE: fields}}


def extension(session: str, data: dict, trajectory: str | None = None) -> dict:
    record = {"type": "extension", "session_id": session, "extension": {"namespace": NAMESPACE, "data": data}}
    if trajectory:
        record["trajectory_id"] = trajectory
    return record


def header(scope: str, **options) -> dict:
    return {"type": "meta", "meta": {"schema_version": SCHEMA, "document_type": "trajectories",
                                    **extra(scope=scope, record_v=tr.VERSION), **options}}


def eligible(start, decs, include_hosted, include_human):
    seed = int(start["seed"])
    if is_eval_seed(seed) or is_held_out_map(start.get("config", {}).get("map"), seed):
        raise SystemExit("reserved evaluation match")
    if has_omniscient_seat(start) or any(d["rec"].get("omniscient") for d in decs):
        raise SystemExit("omniscient seat")
    for d in decs:
        rec, ctl = d["rec"], start["controllers"][d["seat"]]
        if under_a_models_name(rec):
            raise SystemExit("mislabeled controller in this match")
        if not include_hosted and hosted_answer(rec, ctl):
            raise SystemExit("hosted or external seat requires --include-hosted")
        if not include_human and rec.get("controller", ctl.get("type")) == "human":
            raise SystemExit("human seat requires --include-human")


def action(order_id: str, cmd: dict, result: dict) -> dict:
    """Give the applied command its own id. Raw model calls stay on the agent step."""
    return {"action_id": order_id, "type": "tool", "name": cmd["tool"],
            "arguments": {k: v for k, v in cmd.items() if k != "tool"},
            "output": [{"type": "data", "data": result}], "errored": not result["ok"]}


def steps(d: dict, start: dict, system: str | None, received: list[str]):
    r = d["rec"]
    pm, raw = r.get("prompt_meta") or {}, r.get("raw") or {}
    turn = {"decision": d["id"], "tick": r["tick"]}
    user = dict(turn, received=received)
    if pm.get("system_prompt") and not system:
        user["system_prompt"] = pm["system_prompt"]
    if pm.get("messages"):
        content = [{"type": "data", "data": {"messages": pm["messages"]}}]
        user["input"] = "messages"
    elif "user_prompt" in pm:
        content = [{"type": "text", "text": pm["user_prompt"]}]
        user["input"] = "teacher_prompt" if pm.get("teacher") else "prompt"
    elif r.get("obs"):
        content = [{"type": "data", "data": r["obs"]}]
        user["input"] = "observation"
    else:
        content = []
        user["input"] = "unrecorded"
    yield {"source": "user", "content": content, **extra(**user)}

    agent = dict(turn, controller=r["controller"], apply_tick=r["apply_tick"], latency_ms=r.get("latency_ms", 0))
    if pm.get("model"):
        agent["model"] = pm["model"]
    if "applied_tick" in r:
        agent["applied_tick"] = r["applied_tick"]
    rv = repair_version(r, start)
    if rv is not None:
        agent["repair_version"] = rv
    for k in ("tool_calls_raw", "repairs", "rejected", "dropped", "plan"):
        if raw.get(k):
            agent[k] = raw[k]
    content = [{"type": "text", "text": raw["content"]}] if raw.get("content") else []
    actions = [action(f"{d['id']}.c{i}", c, result)
               for i, (c, result) in enumerate(zip(r["commands"], r["results"], strict=True))]
    content.extend({"type": "action", "action_id": a["action_id"]} for a in actions)
    step = {"source": "agent", "content": content, "actions": actions, **extra(**agent)}
    if r.get("timed_out"):
        step["stop_reason"] = "timed_out"
    elif raw.get("error"):
        step["stop_reason"] = "errored"
    if pm.get("model") and r["controller"] in ("llm", "remote_api", "webmcp"):
        step["model"] = {"name": pm["model"], "provider": pm.get("backend", "")}
    yield step


def trajectories(session, start, decs, messages):
    """Only inputs and actions recorded by the runner. No replay or world data."""
    manifest, groups = [], []
    for seat, ctl in enumerate(start["controllers"]):
        tid = f"{session}.s{seat}"
        group = [d for d in decs if d["seat"] == seat]
        systems = {(d["rec"].get("prompt_meta") or {}).get("system_prompt") for d in group}
        system = next(iter(systems)) if len(systems) == 1 else None
        agent = {"name": f"seat {seat}", "role": start["factions"][seat]}
        body = {"agent": agent, "trajectory_depth": 0, "ancestor_trajectory_ids": [],
                "first_step_id": 1, "step_count": 2 * len(group), "status": "completed",
                **extra(seat=seat, initial_controller=ctl.get("type", "scripted"))}
        manifest.append({"type": "trajectory", "session_id": session, "trajectory_id": tid, "trajectory": body})
        groups.append((group, system))
    match = {"type": "session", "session_id": session, "session": extra(
        match_id=start["match_id"], ruleset=trace_ruleset(start), tick_ms=start.get("tick_ms", TICK_MS))}
    yield header("seats", manifest={"sessions": [match], "trajectories": manifest})
    yield match
    for desc, (group, system) in zip(manifest, groups):
        tid, body = desc["trajectory_id"], desc["trajectory"]
        if system:
            body = dict(body, agent=dict(body["agent"], system_instructions=system))
        yield dict(desc, trajectory=body)
        step_id = 0
        for d in group:
            received = [m["id"] for m in messages
                        if m["seen_by"].get(str(d["seat"]), {}).get("decision") == d["id"]]
            for step in steps(d, start, system, received):
                step_id += 1
                yield {"type": "step", "session_id": session, "trajectory_id": tid, "step": dict(step, step_id=step_id)}
    # Audience metadata is scoped to the recipient. Replaced/unheard words stay in post-match analysis.
    for m in messages:
        for seat, seen in m["seen_by"].items():
            data = {k: m[k] for k in ("id", "kind", "tick", "from", "to", "heard_by", "text")}
            yield extension(session, dict(data, type="received", first_seen=seen, source=m.get("source", "talk")),
                            f"{session}.s{seat}")


def outcomes(trace, session, rows, decs, messages):
    """A separate replay observer with zero prompt steps and only post-match extensions."""
    path = tr.beside(trace, "world")
    if not path.is_file():
        raise SystemExit("run training_record.py with --replay before exporting outcomes")
    world = list(read_jsonl(path))
    tr.check_pair(rows, world)
    orders = tr.read_orders(trace, rows, decs)
    end = rows[-1]
    yield header("world")
    yield {"type": "session", "session_id": session, "session": extra(scope="world", match_id=rows[0]["match_id"])}
    yield {"type": "trajectory", "session_id": session, "trajectory_id": f"{session}.world",
           "trajectory": {"agent": {"name": "replay observer"}, "step_count": 0, "first_step_id": 1,
                          "ancestor_trajectory_ids": [], "trajectory_depth": 0, **extra(scope="world")}}
    summary = {k: end[k] for k in ("ticks", "winner", "winners", "teams", "places", "end_reason", "returns", "final_hash_hex")
               if k in end}
    yield extension(session, dict(summary, type="outcome", scope="world"))
    for d in decs:
        yield extension(session, dict(type="reward", scope="world", decision=d["id"], reward=d["rec"].get("reward", {})))
    for m in messages:
        yield extension(session, dict(m, type="say", scope="world"))
    for row in orders:
        yield extension(session, row)
    for row in world:
        # A unit's standing order can change without a new command (e.g. arrival).
        # The two source files both use "order", but share one namespace here.
        yield extension(session, dict(row, type="unit_order") if row["type"] == "order" else row)


def export(trace: Path, out: Path, world_out: Path | None = None, *, include_hosted=False, include_human=False):
    inputs = {trace.resolve(), *(tr.beside(trace, k).resolve() for k in ("talk", "world", "orders"))}
    targets = [out] if world_out is None else [out, world_out]
    if len({p.resolve() for p in targets} - inputs) != len(targets):
        raise SystemExit("trace, record and ATIF outputs must be different files")
    rows = list(read_jsonl(trace))
    tr.complete(rows)
    decs = tr.decisions(rows)
    eligible(rows[0], decs, include_hosted, include_human)
    messages = tr.talk(trace, decs, rows)
    session = f"{rows[0]['match_id']}-{rows[-1]['final_hash_hex']}"
    streams = [trajectories(session, rows[0], decs, messages)]
    if world_out is not None:
        streams.append(outcomes(trace, session, rows, decs, messages))
    with ExitStack() as stack:
        files = []
        for p, stream in zip(targets, streams):
            p.parent.mkdir(parents=True, exist_ok=True)
            tmp = Path(stack.enter_context(tempfile.TemporaryDirectory(dir=p.parent))) / p.name
            tr.write_rows(tmp, stream)
            files.append((tmp, p))
        for tmp, p in files:
            tmp.replace(p)
    return {"trajectories": len(rows[0]["controllers"]), "decisions": len(decs), "steps": len(decs) * 2,
            "files": [str(p) for p in targets]}


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("trace", type=Path)
    ap.add_argument("--out", type=Path, required=True)
    ap.add_argument("--world-out", type=Path, help="separate post-match analysis document including hidden state")
    ap.add_argument("--include-hosted", action="store_true")
    ap.add_argument("--include-human", action="store_true")
    print(json.dumps(export(**vars(ap.parse_args()))))


if __name__ == "__main__":
    main()
