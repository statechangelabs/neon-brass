#!/usr/bin/env python3
"""Build or resume a local two-seat training dataset. See docs/training-record.md.

    python3 harness/dataset.py harness/batches/training-dozen.json --out export/first-dozen
"""
from __future__ import annotations

import argparse
import hashlib
import html
import json
import os
import sys
from contextlib import redirect_stdout
from pathlib import Path

import atif_export
import halo_export
import run_batch
import training_record
from common import (DEFAULT_ENDPOINTS, controller_label, find_godot, git_sha, hosted_answer,
                    is_eval_seed, is_held_out_map, read_jsonl)

PRIVATE = "private-not-for-prompts"
FORMATS = ("sft", "actions-sft", "neutral", "kto", "grpo")
VERSION = 1


def _integer(value, key, minimum=1):
    if type(value) is not int or value < minimum:
        raise ValueError(f"{key} must be an integer >= {minimum}")
    return value


def plan(recipe: dict, allowed: set[str]) -> tuple[dict, list[str]]:
    """Translate the small recipe into ordinary batch pairings. run_batch owns every start and seed."""
    unknown = recipe.keys() - {"players", "series", "seed", "max_ticks", "ruleset", "parallel"}
    if unknown:
        raise ValueError(f"unknown dataset options: {sorted(unknown)}")
    players = recipe["players"]
    if len(players) != 2:
        raise ValueError("supply two players: Halo exports two-seat matches")
    rules = recipe.get("ruleset", "v2")
    if rules not in ("v1", "v2"):
        raise ValueError("ruleset must be v1 or v2")
    factions, controllers = [], []
    for seat in players:
        ctl = dict(seat["controller"])
        kind = ctl["type"]
        if ctl.get("omniscient") or "api_key" in ctl:
            raise ValueError("use fogged players and api_key_env only")
        if kind == "scripted":
            ctl["record_prompt"] = {"rules": True, "advisor": False, "native_tools": True, "plan": True}
        elif kind == "llm":
            if (not ctl.get("model") or ctl.get("backend", "ollama") not in DEFAULT_ENDPOINTS
                    or hosted_answer({"controller": kind}, ctl) or ctl["model"].lower().endswith((":cloud", "-cloud"))):
                raise ValueError("llm needs a named local model on a loopback endpoint")
        elif kind == "remote_api":
            name = f"{ctl.get('provider', '')}/{ctl.get('model', '')}"
            if not ctl.get("model") or not ctl.get("provider") or name not in allowed:
                raise ValueError(f"hosted model requires an explicit --allow-hosted {name}")
        else:
            raise ValueError(f"unsupported dataset controller: {kind}")
        factions.append(seat["faction"])
        controllers.append(ctl)
    if not all(f in ("hackers", "suits") for f in factions):
        raise ValueError("use hackers or suits with the current Halo schemas")
    seed = _integer(recipe.get("seed", 1), "seed", 0)
    batch = {"batch_id": "games", "base_config": {"ruleset": rules,
             "max_ticks": _integer(recipe.get("max_ticks", 72000), "max_ticks")},
             "pairings": [], "factions": [factions], "purpose": "train"}
    omitted = []
    for i, series in enumerate(recipe["series"]):
        if set(series) not in ({"matches", "map"}, {"matches", "fresh_maps"}):
            raise ValueError("each series takes matches and exactly one of map or fresh_maps")
        n = _integer(series["matches"], "matches")
        pair = {"name": f"series{i+1}", "players": controllers}
        fresh = series.get("fresh_maps")
        if "fresh_maps" in series:
            if not fresh or rules != "v2" or n % 2:
                raise ValueError("fresh_maps requires Depth and an even match count")
            pair["fresh_maps"] = fresh
            n //= 2
        else:
            if not isinstance(series["map"], str) or not series["map"]:
                raise ValueError("map must be a map name")
            pair["config"] = {"map": series["map"]}
        seeds = list(range(seed, seed+n))
        for x in seeds:
            if is_eval_seed(x) or is_held_out_map(series.get("map"), x):
                omitted.append(f"Series {i+1}, seed {x} reserved for evaluation ({2 if fresh else 1} games)")
        pair["seeds"] = seeds
        batch["pairings"].append(pair)
        seed += n
    if not batch["pairings"]:
        raise ValueError("empty series")
    return batch, omitted


def digest(p: Path):
    if not p.is_file():
        return None
    with p.open("rb") as f:
        h = hashlib.sha256()
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
        return h.hexdigest()


def save(path: Path, data) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".part")
    tmp.write_text(data if isinstance(data, str) else json.dumps(data, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    tmp.replace(path)


def sources(job):
    cfg = job["config"]
    trace = Path(cfg["trace_path"])
    return trace, Path(cfg["replay_path"]), training_record.beside(trace, "talk")


def recorded(job: dict, sha: str) -> bool:
    """The trace closes before the replay. A process can stop between them."""
    trace, replay, talk = sources(job)
    if not run_batch.trace_complete(trace) or not replay.is_file():
        return False
    try:
        rep = json.loads(replay.read_text())
        start = next(read_jsonl(trace))
    except (ValueError, StopIteration):
        return False
    if start.get("git_sha") != sha or start.get("match_id") != job["match_id"] or start.get("seed") != job["seed"]:
        raise ValueError(f"{trace}: wrong game or job, use a new output folder")
    if any(c.get("mode") in ("coached", "strategy") for c in start["controllers"]) and not talk.exists():
        return False
    return bool(rep.get("final_hash_hex") and rep.get("config", {}).get("match_id") == job["match_id"])


def products(root: Path, job: dict):
    trace = sources(job)[0]
    filename = job["match_id"] + ".atif.ndjson"
    return (training_record.beside(trace, "world"), training_record.beside(trace, "orders"),
            root / "training" / "atif" / filename, root / PRIVATE / "outcomes" / filename)


def hashes(paths):
    return [digest(p) for p in paths]


def record(root: Path, job: dict, sha: str, godot: str, allow: bool) -> dict:
    trace, replay, _ = sources(job)
    if not recorded(job, sha):
        raise ValueError(f"incomplete game {job['match_id']}, rerun to resume")
    r = training_record.make(trace, replay, godot=godot)
    start, end = r["trace"][0], r["trace"][-1]
    if r["world"][-1]["first_divergence"] != -1:
        raise ValueError(f"divergent replay {job['match_id']}")
    _, _, seats, hidden = products(root, job)
    atif_export.export(trace, seats, hidden, include_hosted=allow)
    return {"id": job["match_id"], "map": start.get("map_name", start.get("map")), "seed": job["seed"],
            "map_seed": job.get("map_seed"), "starts": job.get("starts"), "ticks": end["ticks"],
            "winner": end["winner"], "reason": end.get("end_reason", ""), "hash": end["final_hash_hex"],
            "decisions": len(r["decisions"]), "orders": len(r["orders"]), "talk": len(r["talk"]),
            "by_seat": [sum(d["seat"] == p for d in r["decisions"]) for p in range(2)],
            "failed": sum(bool(d["rec"].get("timed_out") or (d["rec"].get("raw") or {}).get("error"))
                          for d in r["decisions"]),
            "repair": start.get("repair_version"), "sources": hashes(sources(job)), "products": hashes(products(root, job))}


def export_formats(root: Path, traces: list[Path], allow: bool) -> dict:
    counts = {}
    for fmt in FORMATS:
        out = root / "training" / f"{fmt}.jsonl"
        kind = "sft" if fmt == "actions-sft" else fmt
        opts = [str(p) for p in traces] + ["--out", str(out), "--format", kind]
        if fmt == "actions-sft":
            opts.append("--skip-wait-only")
        if allow:
            opts.append("--include-hosted")
        args = halo_export.make_parser().parse_args(opts)
        info = halo_export.export(traces, args)
        counts[fmt] = {k: v for k, v in info.items() if k not in ("out", "config_snippet")}
    groups = counts["grpo"]
    groups.update(distinct_choices=0, distinct_returns=0)
    for group in read_jsonl(root / "training" / "grpo.jsonl"):
        groups["distinct_choices"] += len({json.dumps(c, sort_keys=True) for c in group["completions"]}) > 1
        groups["distinct_returns"] += len(set(group["rewards"])) > 1
    return counts


def build(recipe: dict, root: Path, *, allowed=(), godot=None) -> dict:
    batch, excluded = plan(recipe, set(allowed))
    return build_plan(recipe, root, batch, excluded, git_sha(), godot, bool(allowed))


def build_plan(recipe, root, batch, excluded, sha, godot, allow, study=None, job_ids=None):
    """Share the record, resume ledger, exporters and page with an archived study."""
    root = root.resolve()
    private = root / PRIVATE
    jobs = run_batch.expand_jobs(batch, private / "games")
    if job_ids is not None:
        selected = set(job_ids)
        known = {job["match_id"] for job in jobs}
        if len(selected) != len(job_ids) or not selected <= known:
            raise ValueError("selected jobs do not match the fixed study")
        jobs = [job for job in jobs if job["match_id"] in selected]
    if not jobs:
        raise ValueError("no eligible games after excluding evaluation seeds and maps")
    identity = {"version": VERSION, "recipe": recipe, "git_sha": sha,
                "jobs": [j["match_id"] for j in jobs]}
    status = private / "progress.json"
    if status.exists():
        state = json.loads(status.read_text())
        if state["identity"] != identity:
            raise ValueError("recipe, game revision or eligible jobs changed. Choose another output folder.")
    else:
        if root.exists() and any(p != status.with_suffix(".json.part") for p in root.rglob("*") if not p.is_dir()):
            raise ValueError("use an empty output folder or resume with the same recipe")
        state = {"identity": identity, "games": {}}
        save(status, state)
        save(private / "README.txt", "POST-MATCH ONLY. These files may reveal hidden positions or future events. Keep them out of model input.\n")

    done = state["games"]
    ready = set()
    reusable = set()
    for job in jobs:
        mid = job["match_id"]
        saved = done.get(mid)
        if saved:
            if hashes(sources(job)) != saved["sources"]:
                raise ValueError(f"{mid}: source recording changed after verification. Restore it or choose a new folder.")
            if hashes(products(root, job)) == saved["products"]:
                ready.add(mid)
                reusable.add(mid)
                continue
        if recorded(job, sha):
            ready.add(mid)
    output_files = [root / "training" / f"{fmt}.jsonl" for fmt in FORMATS]
    output_files += [Path(str(p) + ".halo.yaml") for p in output_files if p.stem != "neutral"]
    output_files += [root / "index.html", root / "summary.json", root / "recipe.json"]
    if len(reusable) == len(jobs) and state.get("outputs") == hashes(output_files):
        return json.loads((root / "summary.json").read_text())

    save(root / "index.html", "<!doctype html><title>Building dataset</title><h1>Dataset in progress</h1>"
                             "<p>Rerun the same command to resume. Use the exports only when verification is complete.</p>")
    save(root / "recipe.json", recipe)
    state.pop("outputs", None)
    save(status, state)
    godot = find_godot(godot)
    if not godot:
        raise ValueError("Godot not found. Set GODOT or --godot to its executable.")
    if study is not None:
        for job in jobs:
            if job["match_id"] not in ready:
                study.restore(job)
    elif len(ready) < len(jobs):
        spec = private / "batch.json"
        save(spec, batch)
        parallel = min(_integer(recipe.get("parallel", 1), "parallel"), int(os.environ.get("GAME_JOBS", 4)))
        with redirect_stdout(sys.stderr):
            rc = run_batch.main([str(spec), "--out", str(private), "--godot", godot, "--resume", "--parallel", str(parallel)],
                                resume_if=lambda j: j["match_id"] in ready)
        if rc:
            raise ValueError("a batch job failed. See the private game logs and rerun to resume.")
    for job in jobs:
        mid = job["match_id"]
        if mid in reusable:
            continue
        print(f"Recording {mid}", file=sys.stderr, flush=True)
        done[mid] = record(root, job, sha, godot, allow)
        save(status, state)
    counts = export_formats(root, [sources(j)[0] for j in jobs], allow)
    games = [done[j["match_id"]] for j in jobs]
    summary = {"version": VERSION, "git_sha": sha, "ruleset": batch["base_config"]["ruleset"],
               "verified": len(games), "decisions": sum(g["decisions"] for g in games),
               "orders": sum(g["orders"] for g in games), "excluded": excluded,
               "wins": [sum(g["winner"] == p for g in games) for p in range(2)],
               "draws": sum(g["winner"] == 2 for g in games), "formats": counts,
               "games": [{k: v for k, v in g.items() if k not in ("sources", "products")} for g in games]}
    extra = study.describe(root, jobs, summary) if study else {}
    save(root / "summary.json", summary)
    save(root / "index.html", page(recipe, summary, **extra))
    state["outputs"] = hashes(output_files)
    save(status, state)
    return summary


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("recipe", type=Path)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--godot")
    parser.add_argument("--allow-hosted", action="append", default=[], metavar="PROVIDER/MODEL",
                        help="explicitly allow this named remote_api player and its export")
    args = parser.parse_args(argv)
    try:
        summary = build(json.loads(args.recipe.read_text()), args.out, allowed=args.allow_hosted, godot=args.godot)
    except (OSError, KeyError, TypeError, ValueError) as e:
        parser.error(str(e))
    print(json.dumps({"page": str(args.out.resolve() / "index.html"), "verified": summary["verified"],
                      "decisions": summary["decisions"], "wins": summary["wins"], "draws": summary["draws"]}))


def page(recipe, summary, *, study_html="", study_css="", reproduce=None, player_labels=None):
    """Standalone dataset card. Only summaries and links to seat-side files belong here."""
    esc = lambda v: html.escape(str(v))
    games, formats = summary["games"], summary["formats"]
    n = len(games)
    if study_html:
        expected = int(summary.get("expected_matches", n))
        heading = f"{n} of {expected} planned matches" if n != expected else f"{n} matches"
        return f"""<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Neon Brass · Match study</title>
<style>
:root{{color-scheme:light dark;--paper:#f8f8f4;--ink:#18272b;--sub:#425b60;--accent:#056659;--line:#c6d0cf;--wash:#e6f0ec}}
@media(prefers-color-scheme:dark){{:root{{--paper:#10191e;--ink:#eef3f1;--sub:#adbfbe;--accent:#74daca;--line:#3c5158;--wash:#192d31}}}}
*{{box-sizing:border-box}}body{{background:var(--paper);color:var(--ink);font:17px/1.55 system-ui,sans-serif;margin:0}}
main{{max-width:1020px;margin:auto;padding:56px 40px 88px}}header{{color:var(--accent);font-size:14px;letter-spacing:.12em;font-weight:650}}
h1{{font-size:clamp(32px,5vw,52px);line-height:1.15;margin:20px 0 14px;letter-spacing:-.035em}}h2{{margin:38px 0 8px;font-size:24px}}
p,li{{max-width:78ch}}p{{margin:8px 0 16px}}a{{color:var(--accent);text-underline-offset:3px}}
aside{{background:var(--wash);border-left:4px solid var(--accent);padding:14px 22px;margin:26px 0}}aside p{{margin:4px 0}}
table{{border-collapse:collapse;width:100%;font-variant-numeric:tabular-nums;font-size:15px}}
th,td{{padding:10px 12px 10px 0;text-align:left;border-bottom:1px solid var(--line);vertical-align:top}}
thead th,small{{color:var(--sub)}}div{{overflow:auto}}details{{margin:24px 0}}summary{{cursor:pointer;color:var(--accent);font-weight:600}}
@media(max-width:720px){{main{{padding:28px 18px 56px}}th,td{{min-width:84px}}}}
{study_css}</style><main>
<header>NEON BRASS &nbsp; / &nbsp; MATCH STUDY</header><h1>{heading}</h1>
<p>These matches were played by scripted bots that pay nothing for thinking. They show rules and how the ground plays, but nothing about how AI commanders use their time.</p>
{study_html}
<details><summary>Machine-readable counts and receipts</summary><p><a href="summary.json">Study counts, match seeds, and replay hashes</a></p></details>
</main></html>"""
    count = summary["decisions"]
    rows = formats["sft"]["rows"]
    actions = formats["actions-sft"]["rows"]
    groups = formats["grpo"]
    cap = recipe.get("max_ticks", 72000)
    capped = sum(g["reason"] == "tick_cap" for g in games)
    pairs = len({g["map_seed"] for g in games if g["map_seed"] is not None})
    held = summary["excluded"]
    players = []
    for p, seat in enumerate(recipe["players"]):
        name = player_labels[p] if player_labels else controller_label(seat["controller"])
        decisions = sum(g["by_seat"][p] for g in games)
        players.append(f'<tr><th>{esc(seat["faction"].capitalize())}</th><td>{esc(name)}</td>'
                       f'<td>{decisions:,}</td><td>{summary["wins"][p]}</td></tr>')
    series = []
    for g in games:
        start = "Default" if g["starts"] is None else " / ".join(str(x+1) for x in g["starts"])
        winner = "Draw" if g["winner"] == 2 else recipe["players"][g["winner"]]["faction"].capitalize()
        mid = esc(g["id"])
        series.append(f'<tr><th><a href="training/atif/{mid}.atif.ndjson">{mid}</a></th><td>{esc(g["map"])}</td>'
                      f'<td>{start}</td><td>{g["decisions"]:,}</td><td>{esc(winner)}</td><td>{esc(g["reason"])}</td></tr>')
    omissions = list(held)
    if formats["sft"].get("orders_decisions_skipped"):
        omissions.append(f'{formats["sft"]["orders_decisions_skipped"]} decisions with player instructions excluded from Halo.')
    failed = sum(g["failed"] for g in games)
    if failed:
        omissions.append(f"{failed} timeouts or failed responses recorded. Halo omits failed responses.")
    omissions.append(f"{count - rows:,} decisions omitted from SFT in all. Rejected commands are removed from kept answers.")
    omissions.append("GRPO requires at least two completions for the same prompt. Singletons cannot form a group.")
    omissions.append("Replay state, rewards by decision, unseen instructions and future events are kept separately in "
                     + PRIVATE + ". Do not pass this directory to a model.")
    if pairs:
        omissions.append(f"{pairs} fresh maps were played twice with the starts exchanged. Keep both games of a pair in the same split.")
    repair = sorted({g["repair"] for g in games if g["repair"] is not None})
    descriptions = {"sft": "Imitate all eligible answers, including when the player waited.",
                    "actions-sft": "Keep answers with at least one accepted command other than wait or note.",
                    "neutral": "Inspect the messages, step reward, return and player metadata.",
                    "kto": "Learn preferences. A positive return gives a positive label.",
                    "grpo": "Compare completions for an identical prompt. The count is groups."}
    links = "".join(f'<tr><th><a href="training/{fmt}.jsonl">{fmt}.jsonl</a></th><td>{formats[fmt]["rows"]:,}</td>'
                    f'<td>{text}</td></tr>' for fmt, text in descriptions.items())
    caution = (f"All {n} matches ended at the time limit. These rows show openings. They cannot establish which player wins a full match."
               if capped == n and cap <= 2400 else f"{capped} of {n} matches ended at the time limit.")
    if n == 1:
        caution = "The game ended at the time limit." if capped else "The game reached a decision."
    version = esc(summary["git_sha"])
    if reproduce is None:
        reproduce = ('From that checkout, use the <a href="recipe.json">recipe</a> with '
                     '<code>python3 harness/dataset.py recipe.json --out export/my-set</code>.\n'
                     'Run the same command again to resume. Model responses and latency can vary across runs.')
    return f"""<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Neon Brass · Training dataset</title>
<style>
:root{{color-scheme:light dark;--paper:#f8f8f4;--ink:#18272b;--sub:#425b60;--accent:#056659;--line:#c6d0cf;--wash:#e6f0ec}}
@media(prefers-color-scheme:dark){{:root{{--paper:#10191e;--ink:#eef3f1;--sub:#adbfbe;--accent:#74daca;--line:#3c5158;--wash:#192d31}}}}
*{{box-sizing:border-box}}body{{background:var(--paper);color:var(--ink);font:17px/1.55 system-ui,sans-serif;margin:0}}
main{{max-width:1040px;margin:auto;padding:64px 40px 90px}}header{{color:var(--accent);font-size:14px;letter-spacing:.12em;font-weight:650}}
h1{{font-size:clamp(32px,5vw,52px);line-height:1.15;margin:20px 0 14px;letter-spacing:-.035em}}h2{{margin:42px 0 8px;font-size:24px}}
p,li{{max-width:76ch}}p{{margin:8px 0 16px}}a{{color:var(--accent);text-underline-offset:3px}}
aside{{background:var(--wash);border-left:4px solid var(--accent);padding:14px 22px;margin:28px 0}}aside p{{margin:4px 0}}
table{{border-collapse:collapse;width:100%;font-variant-numeric:tabular-nums;font-size:15px}}
th,td{{padding:10px 12px 10px 0;text-align:left;border-bottom:1px solid var(--line);vertical-align:top}}
thead th,small{{color:var(--sub)}}div{{overflow:auto}}li{{margin:8px 0}}code{{overflow-wrap:anywhere}}ul{{padding-left:24px}}
@media(max-width:660px){{main{{padding:30px 18px}}th,td{{min-width:80px}}}}@media print{{main{{padding:0}}}}
{study_css}</style><main>
<header>NEON BRASS &nbsp; / &nbsp; TRAINING DATASET &nbsp; / &nbsp; {esc(summary["ruleset"].upper())}</header>
<h1>{n:,} {"match" if n == 1 else "matches"} · {count:,} decisions</h1>
<p>{"The replay reached the recorded final state and passed its checkpoints." if n == 1 else f"All {n} replays reached the recorded final state and passed their checkpoints."} The game linked {summary["orders"]:,} commands to their results.</p>
<aside><strong>Where should I start?</strong>
<p>For imitation, <a href="training/sft.jsonl">sft.jsonl</a> keeps all {rows:,} eligible decisions.
Only {actions:,} contain a game action. To study those first, open
<a href="training/actions-sft.jsonl">actions-sft.jsonl</a>. The other {rows-actions:,} have no accepted action beyond waiting or taking a note.</p>
<p>Each decision is a fresh call. Give the model the tools, system and user messages. Train on the assistant answer and tool calls. Keep rewards, returns and metadata out of the input.</p>
<p>For a sequence, choose one seat in an ATIF file below. Do not concatenate both players’ views or feed later answers into earlier turns.</p></aside>
<h2>What the games show</h2>
<p>{summary["draws"]} {"draw" if summary["draws"] == 1 else "draws"}. {caution}</p>
<div><table><thead><tr><th>Faction</th><th>Player</th><th>Decisions</th><th>Wins</th></tr></thead><tbody>{"".join(players)}</tbody></table></div>
{study_html}<h2>Which file fits the job?</h2>
<div><table><thead><tr><th>Halo export</th><th>Rows</th><th>Use</th></tr></thead><tbody>{links}</tbody></table></div>
<p>Of {groups["rows"]:,} GRPO groups, {groups["distinct_choices"]:,} have different completions
and {groups["distinct_returns"]:,} have different returns. A group with equal returns gives no ranking signal.</p>
<p>Scripted players act on their own observations. Their recorded prompts show what a model in that seat would receive.
Halo uses the commands after repair. ATIF also preserves recorded model calls and command results.</p>
<h2>What stayed out</h2><ul>{"".join(f"<li>{esc(line)}</li>" for line in omissions)}</ul>
<h2>Match log</h2><p>Each link opens a seat-only ATIF 2.0 document. Starts are listed in player order.</p>
<div><table><thead><tr><th>Match</th><th>Map</th><th>Starts</th><th>Decisions</th><th>Winner</th><th>End</th></tr></thead><tbody>{"".join(series)}</tbody></table></div>
<h2>How to reproduce it</h2><p>Neon Brass commit <code>{version}</code> · {esc(summary["ruleset"])} · {cap:,} ticks maximum
({cap/20:g} seconds of game time). {("Repair versions " + esc(repair)) if repair else "No model repair was used."}</p>
<p>{reproduce}</p>
<a href="summary.json">Machine-readable counts, seeds and replay hashes</a></main></html>"""


if __name__ == "__main__":
    main()
