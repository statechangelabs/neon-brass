#!/usr/bin/env python3
"""Verify a full_matches archive locally and make its private records and training set."""
from __future__ import annotations

import argparse
import html
import io
import itertools
import json
import re
import shutil
import zipfile
from collections import Counter
from pathlib import Path
from statistics import median

import dataset
import full_matches
import run_batch
import training_record
from common import git_sha, read_jsonl

# Fixed before play. A proxy for a destination is never a claim about intent.
QUESTIONS = {
    "expand": ("Early expansion", "Placed a depot by a known non-home site before 3:00",
               "A worker banked brass there"),
    "mast": ("Mast approach", "Sent an attack-move within three tiles of a mast the side did not own",
             "That side took the mast within a minute"),
    "gun": ("Build guns", "Placed a turret or bastion", "That gun dealt damage"),
    "wait": ("Wait", "Only waited with an enemy in sight", "That side lost a unit within 30 seconds"),
}


def consequences(decisions, orders, world):
    """First qualifying order per kind and seat. All follow-up ends at match end."""
    turns = {d["id"]: d["rec"] for d in decisions}
    events = [w for w in world if w["type"] == "event"]
    damage = {a for w in world if w["type"] == "shots" for a, _, _, dmg in w["pairs"] if dmg > 0}
    # Exclude building deaths. A death on the order tick can
    # occur in the same step. Restrict this time-window question to later ticks.
    losses = [(e["owner"], e["tick"]) for e in events if e["event"] == "death" and e.get("kind") == "unit"]
    answers = {}
    for o in sorted(orders, key=lambda x: x["tick"]):
        if not o["ok"]:
            continue
        p, t, cmd = o["seat"], o["tick"], o["cmd"]
        turn = turns[o["decision"]]
        obs = turn["obs"]
        site = next((f["entity"] for f in o["facts"] if f["what"] == "site_placed"), None)
        if site is not None and cmd["building"] == "depot" and t < 3600:
            if any(s["kind"] != "home" and max(abs(s[k] - cmd[k]) for k in ("x", "y")) <= 2
                   for s in obs.get("available", {}).get("expansions", [])):
                answers.setdefault(("expand", p), any(f["what"] == "banked_here" and f["at"] == site
                                                        and f["brass"] > 0 for f in o["facts"]))
        elif site is not None and cmd["building"] in ("turret", "bastion"):
            answers.setdefault(("gun", p), site in damage)
        elif cmd["tool"] == "attack_move" and ("mast", p) not in answers:
            for mast in obs.get("masts", []):
                if mast["owner"] != "you" and sum((cmd[k] - mast[k])**2 for k in ("x", "y")) <= 9:
                    answers["mast", p] = any(e["event"] == "mast_capture" and e["to"] == mast["id"]
                                             and e["owner"] == p and t < e["tick"] <= t + 1200 for e in events)
                    break
        elif cmd["tool"] == "wait" and obs.get("visible_enemies") and len(turn["commands"]) == 1 and ("wait", p) not in answers:
            answers["wait", p] = any(owner == p and t < when <= t + 600 for owner, when in losses)
    return answers


def interval(blocks):
    """Central 95% of all whole-block bootstrap draws with an eligible seat."""
    populated = [(k, n) for k, n in blocks if n]
    if len({k / n for k, n in populated}) < 2:
        return None
    # Six blocks give 6**6 draws. Repeated blocks retain their multiplicity.
    rates = []
    for draw in itertools.product(blocks, repeat=len(blocks)):
        n = sum(b[1] for b in draw)
        if n:
            rates.append(sum(b[0] for b in draw) / n)
    rates.sort()
    edge = len(rates) // 40
    return [rates[edge], rates[-edge-1]]


def tally(games, block_ids=None, all_blocks=None):
    if block_ids is None:
        grouped = [games[i:i+4] for i in range(0, len(games), 4)]
    else:
        if len(block_ids) != len(games):
            raise ValueError("one block is required for each match")
        keys = list(all_blocks or dict.fromkeys(block_ids))
        grouped_by_block = {key: [] for key in keys}
        for game, block in zip(games, block_ids, strict=True):
            if block not in grouped_by_block:
                raise ValueError(f"unknown study block: {block}")
            grouped_by_block[block].append(game)
        grouped = list(grouped_by_block.values())
    result = {}
    for kind in QUESTIONS:
        blocks = []
        matches = 0
        for block in grouped:
            matches += sum(any(key == kind for key, _ in answers) for answers, _ in block)
            rows = [(followed, seat == winner) for answers, winner in block
                    for (key, seat), followed in answers.items() if key == kind]
            blocks.append((sum(r[0] for r in rows), sum(r[1] for r in rows), len(rows)))
        result[kind] = {"eligible": sum(b[2] for b in blocks), "matches": matches,
                        "blocks": sum(b[2] > 0 for b in blocks)}
        for j, field in enumerate(("followed", "won")):
            result[kind][field] = sum(b[j] for b in blocks)
            result[kind][field + "_range"] = interval([(b[j], b[2]) for b in blocks])
    return result


def milestones(games, groups):
    """Read the exporter's exact prompt groups. Keep plan-only changes apart."""
    index = {g["id"]: i+1 for i, g in enumerate(games)}
    first = Counter()
    for group in groups:
        seen, actions, rewards = set(), set(), set()
        entries = zip(group["metadata"]["match_ids"], group["completions"], group["rewards"], strict=True)
        for i, (mid, completion, reward) in enumerate(sorted(entries, key=lambda x: index[x[0]]), 1):
            calls = [c["function"] for c in completion[-1].get("tool_calls", [])]
            actions.add(json.dumps(calls, sort_keys=True))
            rewards.add(round(reward, 8))
            conditions = {"repeated": i > 1, "different_actions": len(actions) > 1,
                          "different_returns": len(rewards) > 1,
                          "both": len(actions) > 1 and len(rewards) > 1}
            for label, yes in conditions.items():
                if yes and label not in seen:
                    first[index[mid], label] += 1
                    seen.add(label)
    rows = []
    wins, counts, returns = Counter(), Counter(), []
    for i, g in enumerate(games, 1):
        wins[g["winner"]] += 1
        returns.extend(g["returns"])
        for key in ("repeated", "different_actions", "different_returns", "both"):
            counts[key] += first[i, key]
        rows.append(dict(games=i, wins=[wins[0], wins[1]], draws=wins[2],
                         returns=[min(returns), median(returns), max(returns)], **counts))
    return rows


def inspect_game(trace, game):
    rows = list(read_jsonl(trace))
    game["returns"] = rows[-1]["returns"]
    if game["reason"] == "tick_cap":
        return {}, game["winner"]
    world = list(read_jsonl(training_record.beside(trace, "world")))
    orders = read_jsonl(training_record.beside(trace, "orders"))
    next(orders)  # orders_start
    return consequences(training_record.decisions(rows), orders, world), game["winner"]


MOBILE = """
@media(max-width:720px){
.study thead{position:absolute;clip-path:inset(50%);width:1px;height:1px;overflow:hidden}
.study tbody,.study{display:block}
.study tr{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:8px 16px;
          padding:16px 0;border-bottom:1px solid var(--line)}
.study th,.study td{padding:0;border:0}
.study th,.study.cases td:nth-child(2){grid-column:1/-1}
.study td::before{content:attr(data-label);display:block;font-size:13px;color:var(--sub)}
.study th small{font-weight:400;font-size:14px}
.study.cases td:last-child{grid-column:1/-1}
.study.cases td:last-child::before{display:inline;margin-right:8px}
}
"""


def table(caption, headings, rows, kind):
    head = "".join(f'<th scope="col">{label}</th>' for label in headings)
    body = []
    for title, *data in rows:
        cells = "".join(f'<td data-label="{label}">{value}</td>'
                        for label, value in zip(headings[1:], data, strict=True))
        body.append(f'<tr><th scope="row">{title}</th>{cells}</tr>')
    return (f'<div><table aria-label="{caption}" class="study {kind}"><thead><tr>{head}</tr></thead>'
            f'<tbody>{"".join(body)}</tbody></table></div>')


def render(study, games, failures, expected):
    def cell(row, field):
        if not row["eligible"]:
            return "Cannot be said"
        span = row[field+"_range"]
        margin = f"{span[0]:.0%}–{span[1]:.0%}" if span else "Cannot be said from these blocks"
        return f'{row[field]} of {row["eligible"]}<br><small>Range {margin}</small>'

    rows = []
    for kind, (name, description, result) in QUESTIONS.items():
        row = study["outcomes"][kind]
        rows.append((f"{name}<br><small>{description}</small>", row["eligible"], result, cell(row, "followed"),
                     cell(row, "won"), row["matches"], row["blocks"]))
    events = table("Order follow-up", ["Question", "Orders", "Event to look for", "Event seen", "Side won",
                                       "Matches", "Groups"], rows, "cases")
    outcome_rows = []
    for i, game in enumerate(games, 1):
        winner = ("Hackers", "Suits", "Draw")[game["winner"]]
        seconds = round(game["ticks"] / 20)
        outcome_rows.append((f"Game {i}", winner, f"{seconds // 60}:{seconds % 60:02d}"))
    outcomes = table("Match outcomes", ["Game", "Winner", "Length"], outcome_rows, "matches")
    if failures:
        why_counts = Counter(plain_failure(f.get("error", "")) for f in failures)
        reasons = "; ".join(f"{count} {reason}" for reason, count in sorted(why_counts.items()))
        missing = (f"<aside><strong>{len(games)} of {expected} planned matches were verified.</strong> "
                   f"<p>{len(failures)} did not produce verified data: {html.escape(reasons)}.</p></aside>")
        details = "<details><summary>Missing match records and exact reasons</summary><ul>" + "".join(
            f"<li><code>{html.escape(str(f.get('id', 'unknown')))}</code>: "
            f"<code>{html.escape(str(f.get('error', 'no reason recorded')))}</code></li>"
            for f in failures) + "</ul></details>"
    else:
        missing = f"<p>All {expected} planned matches were verified.</p>"
        details = ""
    return f"""{missing}
<h2>What the orders led to</h2>
<p>The four questions were fixed before play. Each side counts once for its first accepted order of each kind in a game.
“Orders” counts those sides.
“Matches” counts games with at least one such order; “groups” counts four-game groups with a case. Event and win counts
use the same orders.</p>
{events}
<p>The ranges resample the six fixed four-game groups, keeping exchanged starts together. They describe this small set,
not a general win rate. If a range cannot be estimated from different group results, the page says “Cannot be said.”</p>
<aside>These are observations after orders, not proof that an order caused an event or changed the winner. Twenty-four
matches are too few to claim a reliable difference between strategies.</aside>
<h2>How the matches ended</h2>
{outcomes}
{details}
"""


def plain_failure(error):
    if "RLIMIT_FSIZE" in error:
        return "a match output file reached its size limit"
    if "incomplete recording" in error:
        return "the game ended without a complete trace"
    if "summary=missing" in error:
        return "the game ended without a result summary"
    return "recording or replay verification failed"


def check_names(z, expected):
    if sorted(z.namelist()) != sorted(expected):
        raise ValueError("unexpected, missing or duplicate archive member")


def config_matches_plan(config, job):
    for key, planned in job["config"].items():
        if key in ("trace_path", "replay_path"):
            continue
        actual = config.get(key)
        if key == "map" and isinstance(planned, str) and planned.startswith("new-"):
            generated = actual.get("gen", {}) if isinstance(actual, dict) else {}
            if generated.get("seed") == job.get("map_seed"):
                continue
        if actual != planned:
            return False
    return True


class Study:
    """Import only the fixed scripted plan, with local paths from expand_jobs."""

    def __init__(self, bundle, sha, smoke, failures=(), expected=None, all_blocks=None):
        self.bundle = bundle
        self.sha = sha
        self.smoke = smoke
        self.failures = list(failures)
        self.expected = expected
        self.all_blocks = all_blocks

    def restore(self, job):
        trace, replay, _ = dataset.sources(job)
        with zipfile.ZipFile(io.BytesIO(self.bundle.read(job["match_id"] + ".zip"))) as z:
            check_names(z, ("receipt.json", "trace.jsonl", "replay.json"))
            if any(m.file_size > full_matches.FILE_LIMIT_BYTES for m in z.infolist()):
                raise ValueError("unexpected shard size")
            receipt = json.loads(z.read("receipt.json"))
            pair = [(name, dest, dest.with_suffix(dest.suffix + ".part"))
                    for name, dest in (("trace.jsonl", trace), ("replay.json", replay))]
            for name, destination, tmp in pair:
                destination.parent.mkdir(parents=True, exist_ok=True)
                with z.open(name) as src, tmp.open("wb") as dst:
                    shutil.copyfileobj(src, dst)
        # Check the two sources together before making them available for resume.
        rows = list(read_jsonl(pair[0][2]))
        training_record.complete(rows)
        start, end = rows[0], rows[-1]
        config = start["config"]
        expected = dict(id=job["match_id"], git_sha=self.sha, winner=end["winner"], ticks=end["ticks"],
                        hash=end["final_hash_hex"], reason=end["end_reason"], map_seed=job.get("map_seed"),
                        starts=job.get("starts"), verified=True)
        rep = json.loads(pair[1][2].read_text())
        if (any(receipt.get(k) != v for k, v in expected.items()) or start["git_sha"] != self.sha
                or not config_matches_plan(config, job)
                or start["match_id"] != job["match_id"] or rep["config"]["match_id"] != start["match_id"]
                or rep["final_hash_hex"] != end["final_hash_hex"] or rep["ticks"] != end["ticks"]):
            raise ValueError(f"receipt or source mismatch for {job['match_id']}")
        for _, destination, tmp in pair:
            tmp.replace(destination)

    def describe(self, root, jobs, summary):
        games = summary["games"]
        styles = {}
        observations = []
        for job, g in zip(jobs, games, strict=True):
            for seat, player in enumerate(job["config"]["players"]):
                bot = player["controller"]
                name = bot.get("preset", bot["level"])
                totals = styles.setdefault(name, [0, 0, 0, 0])
                totals[2*seat] += g["winner"] == seat
                totals[2*seat+1] += 1
            observations.append(inspect_game(dataset.sources(job)[0], g))
        groups = read_jsonl(root / "training" / "grpo.jsonl")
        block_ids = [job["pairing"].split("_", 1)[0] for job in jobs]
        study = dict(styles=styles, progress=milestones(games, groups),
                     outcomes=tally(observations, block_ids, self.all_blocks or block_ids),
                     failures=self.failures)
        summary["study"] = study
        summary["expected_matches"] = self.expected if self.expected is not None else len(games)
        summary["missing_matches"] = [failure["id"] for failure in self.failures]
        intro = ("<p>This short collector check is separate from the full study.</p>" if self.smoke else
                 "<p>The matches were planned in six groups. Each group changes the strategy between factions, then "
                 "plays a fresh map from both starts.</p>")
        return dict(study_html=intro + render(study, games, self.failures, summary["expected_matches"]),
                    study_css=MOBILE)


def build(bundle: Path, sha256: str, out: Path, godot=None, smoke=False):
    if not re.fullmatch("[0-9a-f]{64}", sha256) or dataset.digest(bundle) != sha256:
        raise ValueError("archive checksum mismatch")
    with zipfile.ZipFile(bundle) as z:
        spec = full_matches.design(smoke)
        jobs = run_batch.expand_jobs(spec, out / dataset.PRIVATE / "games")
        try:
            ledger = json.loads(z.read("plan.json"))
            sha = ledger["git_sha"]
        except (json.JSONDecodeError, KeyError, TypeError) as exc:
            raise ValueError("archive does not match the fixed study") from exc
        if ledger["batch"] != spec or not re.fullmatch("[0-9a-f]{40}", sha):
            raise ValueError("archive does not match the fixed study")
        failed_ids = set()
        failures = []
        if "failures.json" in z.namelist():
            failure_report = json.loads(z.read("failures.json"))
            if not isinstance(failure_report, dict):
                raise ValueError("invalid failure manifest")
            failures = failure_report.get("failed")
            ids = {job["match_id"] for job in jobs}
            if (not isinstance(failures, list) or not failures
                    or failure_report.get("expected") != len(jobs)
                    or failure_report.get("verified") != len(jobs) - len(failures)
                    or failure_report.get("revision") != sha):
                raise ValueError("invalid failure manifest")
            for failure in failures:
                if not isinstance(failure, dict):
                    raise ValueError("invalid failed match entry")
                mid, error = failure.get("id"), failure.get("error")
                if not isinstance(mid, str) or mid not in ids or mid in failed_ids or not isinstance(error, str):
                    raise ValueError("invalid failed match entry")
                failed_ids.add(mid)
                tail = failure.get("output_tail")
                if tail is not None and tail != f"failures/{mid}.log":
                    raise ValueError("invalid failed match output path")
        selected = [job for job in jobs if job["match_id"] not in failed_ids]
        expected_members = ["plan.json"] + [job["match_id"] + ".zip" for job in selected]
        if failures:
            expected_members.append("failures.json")
            expected_members.extend(f["output_tail"] for f in failures if f.get("output_tail"))
        check_names(z, expected_members)
        if any(i.file_size > 48 * full_matches.MILLION for i in z.infolist()):
            raise ValueError("unexpected archive member size")
        recipe = dict(players=[{"faction": f} for f in spec["factions"][0]], **spec["base_config"],
                      archive_sha256=sha256, plan=ledger, analysis_revision=git_sha())
        blocks = list(dict.fromkeys(job["pairing"].split("_", 1)[0] for job in jobs))
        study = Study(z, sha, smoke, failures, len(jobs), blocks)
        return dataset.build_plan(recipe, out, spec, [], sha, godot, False, study=study,
                                  job_ids=[job["match_id"] for job in selected])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bundle", type=Path)
    parser.add_argument("--sha256", required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--godot")
    parser.add_argument("--smoke", action="store_true", help="only for the separate collector test")
    report = build(**vars(parser.parse_args()))
    print(json.dumps(report["study"]["progress"][-1]))
