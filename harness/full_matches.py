#!/usr/bin/env python3
"""Collect the fixed full-match study, one verified private shard at a time.

After Godot import: python3 harness/full_matches.py --out traces/full-study
The same invocation resumes. No model endpoints. The report and training files
are generated on the receiving machine, not on the space-limited collector.
"""
from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import zipfile

import dataset
import run_batch
from common import find_godot

# Each row fixes a hand-made map, two opposing styles and a separate fresh-map pair.
# The second hand-made match exchanges styles between factions. The fresh pair
# keeps players/factions fixed and exchanges starts. No stopping on a result.
BLOCKS = (
    ("district_two", "hard", "easy", "boom", "timing"),
    ("canal_cross", "timing", "boom", "easy", "hard"),
    ("district_two", "warlord", "normal", "mast", "turtle"),
    ("frontier", "mast", "turtle", "normal", "warlord"),
    ("canal_cross", "rush", "warlord", "timing", "boom"),
    ("frontier", "normal", "hard", "turtle", "mast"),
)
CAP = 72000
MILLION = 1000000
PACK_LIMIT = 190 * MILLION
# The fixed study was run against this game tree. Collector-only commits must
# keep using that provenance so the existing plan and shards still match.
GAME_SHA = "b9c80bf0f467d3293f8dd2e1e89fd40e0772a1d8"
FAILURE_TAIL_BYTES = 64 * 1024
MEASURED_TRACE_BYTES = 135_019_213
MEASURED_TRACE_TICKS = 51_476
FILE_LIMIT_BYTES = 400 * MILLION  # >2x the measured 72,000-tick projection (about 189 MB)


def bot(style):
    if style in ("easy", "normal", "hard", "warlord"):
        return {"type": "scripted", "level": style}
    return {"type": "scripted", "level": "hard", "preset": style}


def design(smoke=False):
    batch = {"batch_id": "matches", "base_config": {"ruleset": "v2", "max_ticks": 240 if smoke else CAP},
             "pairings": [], "factions": [["hackers", "suits"]], "purpose": "train"}
    for i, (name, a, b, c, d) in enumerate(BLOCKS, 1):
        for leg, roles in enumerate([(a, b), (b, a), (c, d)]):
            players = [dict(faction=f, controller=bot(style)) for f, style in zip(batch["factions"][0], roles)]
            spec = ({"fresh_maps": True, "matches": 2} if leg == 2 else {"map": name, "matches": 1})
            one, omitted = dataset.plan({"players": players, "series": [spec], "seed": 58100 + 10*i + leg}, set())
            if omitted:
                raise ValueError(f"reserved seed in block {i}")
            pair = one["pairings"][0]
            pair.update(name=f"b{i}_{leg}_{roles[0]}_{roles[1]}")
            batch["pairings"].append(pair)
            if smoke:
                return batch
    return batch


def play(job, godot, sha):
    cfg = job["config"]
    dataset.save(Path(job["config_path"]), cfg)
    cmd = lambda j: run_batch.godot_cmd(godot, [f"--match={j['config_path']}"])
    result, = run_batch.Scheduler(cmd, 1, timeout_s=7200).run([job], dict(os.environ, NB_GIT_SHA=sha))
    if result["status"] != "ok" or (result.get("summary") or {}).get("fake_sim"):
        summary = result.get("summary")
        why = (f"{result['status']}, exit_code={result.get('exit_code')}, "
               f"summary={'present' if summary else 'missing'}")
        raise RuntimeError(f"match failed: {job['match_id']} ({why})")
    trace, replay, _ = dataset.sources(job)
    if not dataset.recorded(job, sha):
        raise ValueError(f"incomplete recording for {job['match_id']} (exit_code={result['exit_code']}, summary=present)")
    checked = run_batch.verify_replay(godot, str(replay))
    end = result["summary"]
    if (not checked.get("ok") or checked["exit_code"] or checked.get("first_divergence") != -1
            or checked.get("winner") != end["winner"] or checked.get("ticks") != end["ticks"]
            or checked["got"] != end["final_hash_hex"] or checked["winner"] < 0):
        raise ValueError(f"verification failed for {job['match_id']}: {checked}")
    # The receiving machine can reconstruct every world row from these two
    # sources, without creating a second uncompressed world on the collector.
    return {"id": job["match_id"], "git_sha": sha, "map": end["map"], "winner": end["winner"],
            "hash": checked["got"], "ticks": end["ticks"], "reason": end["end_reason"],
            "map_seed": job.get("map_seed"), "starts": job.get("starts"), "verified": True}


def keep_failure_tail(out: Path, job: dict, error: Exception) -> dict:
    """Preserve the final game output before the per-match scratch directory is removed."""
    result = {"id": job["match_id"], "error": f"{type(error).__name__}: {error}", "output_tail": None}
    source = Path(job["log_path"])
    if not source.is_file():
        return result
    size = source.stat().st_size
    with source.open("rb") as stream:
        stream.seek(max(0, size - FAILURE_TAIL_BYTES))
        tail = stream.read(FAILURE_TAIL_BYTES)
    relative = Path("failures") / f"{job['match_id']}.log"
    target = out / relative
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_bytes(tail)
    result.update(output_tail=str(relative), output_tail_bytes=len(tail), output_truncated=size > len(tail))
    return result


def file_limit_failure(scratch: Path, limit: int) -> RuntimeError | None:
    for path in sorted(Path(scratch).rglob("*")):
        if path.is_file() and path.stat().st_size >= limit:
            return RuntimeError(f"match file reached RLIMIT_FSIZE limit of {limit} bytes: {path.name}")
    return None


def require_fixed_game_tree() -> None:
    root = Path(__file__).resolve().parent.parent
    same = subprocess.run(["git", "diff", "--quiet", GAME_SHA, "--", "game"], cwd=root).returncode == 0
    if not same:
        raise ValueError(f"the fixed study requires game/ from {GAME_SHA}")


def collect(out: Path, smoke=False, godot=None):
    import resource  # Unix collector only
    require_fixed_game_tree()
    sha = GAME_SHA
    out = out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    spec = design(smoke)
    jobs = run_batch.expand_jobs(spec, out / "work")
    expected = 1 if smoke else 24
    if len(jobs) != expected:
        raise ValueError("incomplete schedule")
    identity = {"git_sha": sha, "batch": spec}
    ledger = out / "plan.json"
    if ledger.exists() and json.loads(ledger.read_text()) != identity:
        raise ValueError("different revision or plan: resume the original job")
    if not ledger.exists():
        if any(p.name != "plan.json.part" for p in out.iterdir()):
            raise ValueError("select an empty directory")
        dataset.save(ledger, identity)
    godot = find_godot(godot)
    if not godot:
        raise ValueError("Godot not found")
    shards = []
    failures = []
    # Cap each of trace, replay, thinking and log at 400 MB. A shard is
    # separately bounded; no job is allowed to start with stale scratch.
    soft, hard = resource.getrlimit(resource.RLIMIT_FSIZE)
    cap = FILE_LIMIT_BYTES
    if soft != resource.RLIM_INFINITY:
        cap = min(cap, soft)

    def note_failure(job, scratch, error, number):
        failure = keep_failure_tail(out, job, file_limit_failure(scratch, cap) or error)
        failures.append(failure)
        tail = failure.get("output_tail") or "no game log was written"
        print(f"Game {number}/{expected} FAILED {job['match_id']}: {failure['error']} (last output: {tail})", flush=True)

    for i, job in enumerate(jobs):
        path = out / (job["match_id"] + ".zip")
        if not path.exists():
            if shutil.disk_usage(out).free < 15000 * MILLION:
                raise ValueError("less than 15 GB free")
            if sum(p.stat().st_size for p in out.rglob("*") if p.is_file()) > PACK_LIMIT + 100000:
                raise ValueError("collector budget reached, preserve completed shards")
            print(f"Game {i+1}/{expected} {job['match_id']}", flush=True)
            with tempfile.TemporaryDirectory(dir=out) as scratch:
                tmp = Path(scratch)
                live = run_batch.expand_jobs(spec, tmp)[i]
                part = tmp / "part.zip"
                try:
                    resource.setrlimit(resource.RLIMIT_FSIZE, (cap, hard))
                    try:
                        receipt = play(live, godot, sha)
                    except Exception as exc:
                        note_failure(live, tmp, exc, i+1)
                        continue
                    limit_error = file_limit_failure(tmp, cap)
                    if limit_error:
                        note_failure(live, tmp, limit_error, i+1)
                        continue
                    resource.setrlimit(resource.RLIMIT_FSIZE, (min(cap, 48*MILLION), hard))
                    with zipfile.ZipFile(part, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=5) as z:
                        z.writestr("receipt.json", json.dumps(receipt))
                        trace, replay, _ = dataset.sources(live)
                        z.write(trace, "trace.jsonl")
                        z.write(replay, "replay.json")
                finally:
                    resource.setrlimit(resource.RLIMIT_FSIZE, (soft, hard))
                if part.stat().st_size + sum(x.stat().st_size for x in shards) > PACK_LIMIT:
                    raise ValueError("archive limit reached; keep completed shards")
                part.replace(path)
        with zipfile.ZipFile(path) as z:
            receipt = json.loads(z.read("receipt.json"))
            if (receipt["git_sha"] != sha or receipt["id"] != job["match_id"] or not receipt["verified"] or z.testzip()):
                raise ValueError(f"bad receipt: {path}")
        shards.append(path)
    bundle = out / "full-matches.zip"
    report = {"expected": expected, "verified": len(shards), "failed": failures, "revision": sha}
    result_path = out / "result.json"
    dataset.save(result_path, report)
    entries = [(ledger, ledger.name)] + [(path, path.name) for path in shards]
    if failures:
        entries.append((result_path, "failures.json"))
        entries.extend((out / failure["output_tail"], failure["output_tail"])
                       for failure in failures if failure.get("output_tail"))
    expected_names = [name for _, name in entries]
    needs_pack = bool(failures) or not bundle.exists()
    if bundle.exists() and not needs_pack:
        with zipfile.ZipFile(bundle) as z:
            needs_pack = z.testzip() is not None or sorted(z.namelist()) != sorted(expected_names)
    if needs_pack:
        part = out / "packing.part"
        with zipfile.ZipFile(part, "w") as z:
            for path, name in entries:
                z.write(path, name)
        part.replace(bundle)
    with zipfile.ZipFile(bundle) as z:
        if z.testzip() or sorted(z.namelist()) != sorted(expected_names):
            raise ValueError("invalid bundle")
    report.update(file=str(bundle), bytes=bundle.stat().st_size, sha256=dataset.digest(bundle))
    dataset.save(result_path, report)
    if failures:
        why = "; ".join(f"{f['id']}: {f['error']} (last output: {f.get('output_tail') or 'unavailable'})" for f in failures)
        print(f"result: {len(shards)} of {expected}; {len(failures)} failed: {why}", flush=True)
    print(json.dumps(report), flush=True)
    return report


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--out", type=Path, required=True)
    ap.add_argument("--godot")
    ap.add_argument("--smoke", action="store_true", help="one 240-tick test, separate destination")
    args = ap.parse_args()
    # Let the active temporary directory unwind on a supervisor stop.
    import signal
    signal.signal(signal.SIGTERM, signal.default_int_handler)
    collect(args.out, args.smoke, args.godot)
