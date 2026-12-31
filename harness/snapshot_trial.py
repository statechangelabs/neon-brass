#!/usr/bin/env python3
"""Compare a recorded answer with a pause at the same genuine decision, without model inference."""
import argparse
import json
from pathlib import Path

from common import read_jsonl
from grpo_env.branch_client import BranchClient


def probe(trace, replay, out, horizon=600):
    rows = list(read_jsonl(trace))
    if any(c["type"] != "scripted" for c in rows[0]["controllers"]):
        raise ValueError("a branch needs scripted seats")
    rep = json.loads(Path(replay).read_text())
    if (rep["config"]["match_id"], rep["final_hash_hex"]) != (rows[0]["match_id"], rows[-1]["final_hash_hex"]):
        raise ValueError("replay does not match trace")
    turns = [d for d in rows if d["type"] == "decision" and d["player"] == 0 and d.get("prompt_meta", {}).get("user_prompt")
             and any(c["tool"] not in ("wait", "note") for c in d["commands"]) and d["tick"] + 50 < rep["ticks"]]
    if not turns:
        raise ValueError("no recorded teacher decisions")
    client = BranchClient(timeout_s=600)
    results = []
    try:
        for i in sorted({0, len(turns)//2, len(turns)-1}):
            d = turns[i]
            req = dict(match=str(Path(replay).resolve()), player=d["player"], tick=d["tick"], latency_ticks=0,
                       takeover_ticks=100, k=1, salt=0, horizon=min(horizon, rep["ticks"]-d["tick"]))
            variants = {"recorded": d["commands"], "wait": [{"tool": "wait", "ticks": 100}]}
            evidence = {}
            for name, cmds in variants.items():
                calls = [{"name": c["tool"], "arguments": {k: v for k, v in c.items() if k != "tool"}} for c in cmds]
                response = client.request(dict(req, native_calls=calls, reply=""))
                if ("error" in response or response["forced_decision"] or response["rejected"]
                        or response["dropped"] or not response["parsed"] or response["n_calls"] != len(calls)
                        or response["accepted_frac"] != 1 or response["repairs"]
                        or (name == "wait" and response["restore"] != "cache_hit")):
                    raise ValueError(response)
                evidence[name] = {k: response[k] for k in
                                  ("end_tick", "winner", "restore", "verified_ticks", "accepted")}
                me = response["D_parts"]["me"]
                evidence[name]["seat_state"] = {k: me[k] for k in ("brass", "n_units", "hq_hp_pct", "masts")}
                evidence[name]["calls"] = calls
            results.append({"tick": d["tick"], "player": d["player"], "horizon": req["horizon"], "variants": evidence})
    finally:
        client.close()
    out.write_text(json.dumps(results, indent=2) + "\n")
    return results


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("trace", type=Path)
    ap.add_argument("replay", type=Path)
    ap.add_argument("--out", type=Path, required=True)
    args = ap.parse_args()
    for item in probe(**vars(args)):
        print(item["tick"], {k: (r["restore"], r["seat_state"]) for k, r in item["variants"].items()})
