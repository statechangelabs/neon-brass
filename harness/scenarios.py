#!/usr/bin/env python3
"""Run one bot on the microscenarios (docs/scenarios.md, issue #58) headless and report per-scenario results.

    python3 harness/scenarios.py --list
    python3 harness/scenarios.py --p0 scripted                       # every scenario, seeds 1-5
    python3 harness/scenarios.py --p0 scenario:naive --scenarios focus_fire,retreat_wounded --seeds 1-20
    python3 harness/scenarios.py --p0 '{"type":"llm","backend":"llama_server","model":"m","base_url":"http://127.0.0.1:8080"}'
    python3 harness/scenarios.py --compare traces/scenarios/naive/results.json traces/scenarios/llm/results.json

Seat 0 is the bot under test (--p0: a controller shorthand as in runner/cli.gd, e.g. scripted:hard, scenario:naive,
scenario:idle, llm:ollama:qwen2.5:7b-instruct, profile:<name> (a bot profile, docs/profiles.md), or a JSON object). Seat 1 plays the scenario's own opponent script
unless --p1 is given. Each run is one `cli_main.gd -- --scenario=<name> --seed=<n>` process; its summary line carries
"scenario": {result: win | lose | timeout, reason, score 0-100, ticks, progress, preserved}.

Output (default traces/scenarios/<label>/): one trace and replay per run, results.json
({"controller", "label", "seeds", "scenarios": {name: {"runs": [...], "win", "lose", "timeout", "mean_score", ...}},
"mean_score"}), and a table on stdout. --verify re-runs every replay and checks its final hash. LLM controllers run one
game at a time (--parallel 1) unless told otherwise; remote_api seats cost money, so run them only when asked to.
Stdlib only.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from common import CLI_SCRIPT, GAME_DIR, TRACES_DIR, LLM_TYPES, controller_label, find_godot  # noqa: E402

SCENARIO_DIR = GAME_DIR / "data" / "scenarios"
RESULTS = ("win", "lose", "timeout")


def list_scenarios() -> list[str]:
    return sorted(p.stem for p in SCENARIO_DIR.glob("*.json") if not p.name.startswith("_"))


def scenario_info(name: str) -> dict:
    d = json.loads((SCENARIO_DIR / f"{name}.json").read_text())
    return {"name": d.get("name", name), "title": d.get("title", name), "skill": d.get("skill", ""),
            "goal": d.get("goal", {}).get("type", "destroy"), "tick_limit": d.get("tick_limit", 0)}


def parse_seeds(spec: str) -> list[int]:
    """"1-5" -> [1..5]; "3,7,9" -> [3, 7, 9]; "4" -> [4]."""
    out: list[int] = []
    for part in str(spec).split(","):
        part = part.strip()
        if not part:
            continue
        m = re.fullmatch(r"(\d+)-(\d+)", part)
        if m:
            a, b = int(m.group(1)), int(m.group(2))
            out.extend(range(a, b + 1) if a <= b else range(a, b - 1, -1))
        else:
            out.append(int(part))
    return out


def parse_controller(s: str) -> dict | None:
    """The controller dict when --p0 is JSON (or a known shorthand), else None (the game parses the shorthand)."""
    s = s.strip()
    if s.startswith("{"):
        return json.loads(s)
    head, _, rest = s.partition(":")
    if head == "scripted":
        return {"type": "scripted", "level": rest or "normal"}
    if head == "scenario":
        return {"type": "scenario", "policy": rest or "naive"}
    if head == "llm":
        backend, _, model = rest.partition(":")
        return {"type": "llm", "backend": backend or "ollama", "model": model or "qwen2.5:7b-instruct"}
    if head == "remote_api":
        return {"type": "remote_api", "model": rest}
    return None


def label_of(p0: str) -> str:
    c = parse_controller(p0)
    lab = controller_label(c) if c is not None else p0
    return re.sub(r"[^A-Za-z0-9_.:+-]+", "_", lab).replace(":", "-")


def run_one(godot: str, name: str, seed: int, p0: str, p1: str | None, out: Path, extra: list[str], timeout_s: int) -> dict:
    stem = f"{name}_s{seed}"
    trace = out / f"{stem}.jsonl"
    replay = out / "replays" / f"{stem}.replay.json"
    cmd = [godot, "--headless", "--path", str(GAME_DIR), "-s", CLI_SCRIPT, "--",
           f"--scenario={name}", f"--seed={seed}", f"--p0={p0}", f"--trace={trace}", f"--replay-out={replay}",
           f"--match-id={stem}"] + extra
    if p1:
        cmd.append(f"--p1={p1}")
    t0 = time.time()
    try:
        cp = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout_s)
    except subprocess.TimeoutExpired:
        return {"scenario": name, "seed": seed, "error": f"timeout after {timeout_s}s"}
    summary = None
    for line in reversed(cp.stdout.splitlines()):
        line = line.strip()
        if line.startswith("{"):
            try:
                summary = json.loads(line)
                break
            except json.JSONDecodeError:
                continue
    (out / "logs").mkdir(parents=True, exist_ok=True)
    (out / "logs" / f"{stem}.log").write_text(cp.stdout + "\n--- stderr ---\n" + cp.stderr)
    if not summary or "scenario" not in summary:
        err = (summary or {}).get("error") or f"no summary (exit {cp.returncode})"
        return {"scenario": name, "seed": seed, "error": err}
    sc = summary["scenario"]
    p = (summary.get("players") or [{}])[0]
    return {"scenario": name, "seed": seed, "result": sc.get("result", ""), "reason": sc.get("reason", ""),
            "score": int(sc.get("score", 0)), "ticks": int(sc.get("ticks", summary.get("ticks", 0))),
            "progress": int(sc.get("progress", 0)), "preserved": int(sc.get("preserved", 0)),
            "decisions": int(p.get("decisions", 0)), "rejected": int(p.get("rejected", 0)),
            "avg_latency_ms": float(p.get("avg_latency_ms", 0.0)), "final_hash_hex": summary.get("final_hash_hex", ""),
            "trace": str(trace), "replay": str(replay), "wall_s": round(time.time() - t0, 2)}


def verify_one(godot: str, replay: str, timeout_s: int) -> dict:
    cmd = [godot, "--headless", "--path", str(GAME_DIR), "-s", CLI_SCRIPT, "--", f"--verify-replay={replay}"]
    try:
        cp = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout_s)
    except subprocess.TimeoutExpired:
        return {"ok": False, "error": "timeout"}
    for line in reversed(cp.stdout.splitlines()):
        if line.strip().startswith("{"):
            try:
                return json.loads(line)
            except json.JSONDecodeError:
                pass
    return {"ok": False, "error": f"no output (exit {cp.returncode})"}


def aggregate(runs: list[dict], names: list[str]) -> dict:
    out = {}
    for n in names:
        rs = [r for r in runs if r["scenario"] == n and "error" not in r]
        errs = [r for r in runs if r["scenario"] == n and "error" in r]
        d = {"info": scenario_info(n), "runs": sorted(rs, key=lambda r: r["seed"]), "errors": len(errs)}
        for k in RESULTS:
            d[k] = sum(1 for r in rs if r["result"] == k)
        d["n"] = len(rs)
        d["mean_score"] = round(sum(r["score"] for r in rs) / len(rs), 1) if rs else None
        d["mean_ticks"] = round(sum(r["ticks"] for r in rs) / len(rs)) if rs else None
        d["win_rate"] = round(d["win"] / len(rs), 3) if rs else None
        out[n] = d
    return out


def table(agg: dict) -> str:
    lines = [f"{'scenario':<20} {'skill':<26} {'n':>3} {'win':>4} {'lose':>5} {'t/o':>4} {'score':>6} {'ticks':>6}"]
    for n, d in agg.items():
        sc = "-" if d["mean_score"] is None else f"{d['mean_score']:.1f}"
        tk = "-" if d["mean_ticks"] is None else str(d["mean_ticks"])
        lines.append(f"{n:<20} {d['info']['skill'][:26]:<26} {d['n']:>3} {d['win']:>4} {d['lose']:>5} {d['timeout']:>4} {sc:>6} {tk:>6}"
                     + (f"  ({d['errors']} errors)" if d["errors"] else ""))
    scores = [d["mean_score"] for d in agg.values() if d["mean_score"] is not None]
    if scores:
        lines.append(f"{'mean over scenarios':<20} {'':<26} {'':>3} {'':>4} {'':>5} {'':>4} {sum(scores) / len(scores):>6.1f}")
    return "\n".join(lines)


def compare(paths: list[str]) -> str:
    docs = [json.loads(Path(p).read_text()) for p in paths]
    names = sorted({n for d in docs for n in d.get("scenarios", {})})
    labs = [d.get("label", Path(p).parent.name) for d, p in zip(docs, paths)]
    w = max(14, *(len(x) for x in labs))
    lines = [f"{'scenario':<20} " + " ".join(f"{lab:>{w}}" for lab in labs), f"{'':<20} " + " ".join(f"{'score (wins/n)':>{w}}" for _ in labs)]
    for n in names:
        cells = []
        for d in docs:
            s = d.get("scenarios", {}).get(n)
            cells.append(f"{'-':>{w}}" if not s or s.get("mean_score") is None else f"{s['mean_score']:.1f} ({s['win']}/{s['n']})".rjust(w))
        lines.append(f"{n:<20} " + " ".join(cells))
    lines.append(f"{'mean over scenarios':<20} " + " ".join(
        f"{d['mean_score']:>{w}.1f}" if d.get("mean_score") is not None else f"{'-':>{w}}" for d in docs))
    return "\n".join(lines)


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0], formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--list", action="store_true", help="list the scenarios and exit")
    ap.add_argument("--compare", nargs="+", metavar="RESULTS_JSON", help="compare results.json files side by side and exit")
    ap.add_argument("--p0", default="scripted", help="seat 0 controller (the bot under test): shorthand or JSON (default scripted)")
    ap.add_argument("--p1", default=None, help="seat 1 controller (default: the scenario's opponent script)")
    ap.add_argument("--scenarios", default="all", help="comma-separated names, or all (default)")
    ap.add_argument("--seeds", default="1-5", help="seed list, e.g. 1-5 or 3,7 (default 1-5)")
    ap.add_argument("--out", default=None, help="output dir (default traces/scenarios/<controller label>)")
    ap.add_argument("--parallel", type=int, default=None, help="games at once (default cpu/2; 1 for LLM seats)")
    ap.add_argument("--time-mode", default=None, choices=["fast", "fixed", "realtime"], help="runner time mode (default fast)")
    ap.add_argument("--fixed-latency", type=int, default=None, help="think cost in ticks for --time-mode fixed")
    ap.add_argument("--timeout", type=int, default=1800, help="seconds per game (default 1800)")
    ap.add_argument("--verify", action="store_true", help="re-run every replay and check its final hash")
    ap.add_argument("--godot", default=None, help="Godot binary (default $GODOT, /opt/homebrew/bin/godot, PATH)")
    a = ap.parse_args(argv)

    if a.list:
        for n in list_scenarios():
            i = scenario_info(n)
            print(f"{n:<20} {i['skill']:<26} goal {i['goal']:<8} limit {i['tick_limit']} ticks  {i['title']}")
        return 0
    if a.compare:
        print(compare(a.compare))
        return 0

    godot = find_godot(a.godot)
    if not godot:
        print("scenarios: Godot not found (set $GODOT or --godot)", file=sys.stderr)
        return 2
    allnames = list_scenarios()
    names = allnames if a.scenarios == "all" else [n.strip() for n in a.scenarios.split(",") if n.strip()]
    unknown = [n for n in names if n not in allnames]
    if unknown:
        print(f"scenarios: unknown scenario(s) {', '.join(unknown)}; known: {', '.join(allnames)}", file=sys.stderr)
        return 2
    seeds = parse_seeds(a.seeds)
    ctl = parse_controller(a.p0)
    label = label_of(a.p0)
    out = Path(a.out) if a.out else TRACES_DIR / "scenarios" / label
    (out / "replays").mkdir(parents=True, exist_ok=True)
    # a bot profile always names a model, so it is a model seat too
    is_llm = ctl is not None and str(ctl.get("type", "")) in LLM_TYPES or a.p0.startswith(("llm", "remote", "profile"))
    par = a.parallel or (1 if is_llm else max(1, (os.cpu_count() or 2) // 2))
    extra: list[str] = []
    if a.time_mode:
        extra.append(f"--time-mode={a.time_mode}")
    if a.fixed_latency is not None:
        extra.append(f"--fixed-latency={a.fixed_latency}")

    jobs = [(n, s) for n in names for s in seeds]
    print(f"scenarios: {label} on {len(names)} scenario(s) x {len(seeds)} seed(s) = {len(jobs)} game(s), {par} at a time -> {out}")
    runs: list[dict] = []
    t0 = time.time()
    with ThreadPoolExecutor(max_workers=par) as ex:
        futs = {ex.submit(run_one, godot, n, s, a.p0, a.p1, out, extra, a.timeout): (n, s) for n, s in jobs}
        for f in as_completed(futs):
            r = f.result()
            runs.append(r)
            if "error" in r:
                print(f"  {r['scenario']:<20} seed {r['seed']:<5} ERROR {r['error']}")
            else:
                print(f"  {r['scenario']:<20} seed {r['seed']:<5} {r['result']:<8} score {r['score']:>3}  ticks {r['ticks']:>5}  {r['reason']}")
    if a.verify:
        bad = 0
        with ThreadPoolExecutor(max_workers=par if not is_llm else max(1, (os.cpu_count() or 2) // 2)) as ex:
            futs = {ex.submit(verify_one, godot, r["replay"], a.timeout): r for r in runs if "error" not in r}
            for f in as_completed(futs):
                r = futs[f]
                v = f.result()
                r["replay_ok"] = bool(v.get("ok", False))
                if not r["replay_ok"]:
                    bad += 1
                    print(f"  replay MISMATCH {r['scenario']} seed {r['seed']}: {v}")
        print(f"replays: {sum(1 for r in runs if r.get('replay_ok'))} verified, {bad} failed")
    agg = aggregate(runs, names)
    scores = [d["mean_score"] for d in agg.values() if d["mean_score"] is not None]
    doc = {"controller": ctl if ctl is not None else a.p0, "label": label, "p1": a.p1, "seeds": seeds,
           "time_mode": a.time_mode or "fast", "scenarios": agg,
           "mean_score": round(sum(scores) / len(scores), 1) if scores else None,
           "wall_s": round(time.time() - t0, 1)}
    (out / "results.json").write_text(json.dumps(doc, indent=1) + "\n")
    print(table(agg))
    print(f"results: {out / 'results.json'}")
    errors = sum(1 for r in runs if "error" in r)
    return 1 if errors or (a.verify and any(not r.get("replay_ok", True) for r in runs if "error" not in r)) else 0


if __name__ == "__main__":
    sys.exit(main())
