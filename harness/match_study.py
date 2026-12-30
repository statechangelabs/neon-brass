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


def tally(games):
    result = {}
    for kind in QUESTIONS:
        blocks = []
        for i in range(0, len(games), 4):
            rows = [(followed, seat == winner) for answers, winner in games[i:i+4]
                    for (key, seat), followed in answers.items() if key == kind]
            blocks.append((sum(r[0] for r in rows), sum(r[1] for r in rows), len(rows)))
        result[kind] = {"eligible": sum(b[2] for b in blocks), "blocks": sum(b[2] > 0 for b in blocks)}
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


def render(study):
    def cell(row, field):
        if not row["eligible"]:
            return "No cases"
        span = row[field+"_range"]
        margin = f"{span[0]:.0%}–{span[1]:.0%}" if span else "Range unavailable"
        return f'{row[field]} of {row["eligible"]}<br><small>{margin}</small>'

    rows = []
    for kind, (name, description, result) in QUESTIONS.items():
        row = study["outcomes"][kind]
        rows.append((f"{name}<br><small>{description}</small>", result, cell(row, "followed"),
                     cell(row, "won"), row["blocks"]))
    events = table("Order follow-up", ["Order", "Later event", "Event seen", "Side won", "Blocks"], rows, "cases")
    progress = []
    steps = study["progress"]
    for s in steps:
        if s["games"] % 4 and s is not steps[-1]:
            continue
        spread = " / ".join(f"{x:.3f}" for x in s["returns"])
        progress.append((f'{s["games"]} games' if s["games"] > 1 else "1 game",
                         f'{s["wins"][0]} / {s["wins"][1]}', spread, s["repeated"],
                         s["different_actions"], s["different_returns"], s["both"]))
    checkpoints = table("Cumulative counts", ["Through", "Wins, Hackers / Suits", "Returns, low / median / high",
                        "Repeated prompts", "Commands differ", "Returns differ", "Both"], progress, "progress")
    both = next((s["games"] for s in steps if all(s["wins"])), None)
    signal = next((s["games"] for s in steps if s["both"]), None)
    win_text = f"Both sides had won by game {both}." if both else "At least one side has no win."
    rank_text = (f"Game {signal} gave the first repeated prompt with different commands and different returns."
                 if signal else "No repeated prompt has both different commands and different returns.")
    styles = []
    for name, a in sorted(study["styles"].items()):
        styles.append(f'<tr><th>{html.escape(name)}</th><td>{a[0]} of {a[1]}</td><td>{a[2]} of {a[3]}</td></tr>')
    return f"""<h2>What followed an order?</h2>
<p>Each side counts once per game for its first accepted order of each kind. The event and win counts use the same cases.
A side can win whether or not the event happened.</p>
{events}
<p>An early depot must be within two tiles on each axis of a known expansion site. Resuming construction does not count.
We stop looking at match end. Time-limit games stay in the exports and totals and are excluded from this table.</p>
<p>Ranges show the middle 95% after resampling whole four-game blocks with replacement, keeping both starts together.
We omit samples with no cases. Without two different block rates there is no useful range. Few blocks and repeated
maps make these ranges rough descriptions of this set.</p>
<aside>The bots, maps and situations differ, so these counts cannot tell us whether an order changed who won.</aside>
<h2>When did the games start to differ?</h2>
<p>{win_text} {rank_text} The order of games was fixed in advance.</p>
{checkpoints}
<p>Seat returns cover the whole game, including the economy and the finish. The last four columns count offline GRPO
groups. A changed plan with the same commands does not count as another action. Returns from that turn onward
are compared to eight decimal places. A different result after the same answer cannot rank two actions.</p>
<p>To compare choices from one position, restore its snapshot, change one answer and let the same bots play on.
Keep those branches apart from the played matches.</p>
<details><summary>Wins and games by scripted style</summary><div><table><thead><tr><th>Style</th><th>Hackers</th>
<th>Suits</th></tr></thead><tbody>{"".join(styles)}</tbody></table></div></details>
"""


def check_names(z, expected):
    if sorted(z.namelist()) != sorted(expected):
        raise ValueError("unexpected, missing or duplicate archive member")


class Study:
    """Import only the fixed scripted plan, with local paths from expand_jobs."""

    def __init__(self, bundle, sha, smoke):
        self.bundle = bundle
        self.sha = sha
        self.smoke = smoke

    def restore(self, job):
        trace, replay, _ = dataset.sources(job)
        with zipfile.ZipFile(io.BytesIO(self.bundle.read(job["match_id"] + ".zip"))) as z:
            check_names(z, ("receipt.json", "trace.jsonl", "replay.json"))
            if any(m.file_size > 105 * full_matches.MILLION for m in z.infolist()):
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
                or any(config.get(k) != v for k, v in job["config"].items() if k not in ("trace_path", "replay_path"))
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
        study = dict(styles=styles, progress=milestones(games, groups), outcomes=tally(observations))
        summary["study"] = study
        version = html.escape(git_sha())
        mode = " --smoke" if self.smoke else ""
        reproduce = (f'At the game revision above, run <code>python3 harness/full_matches.py{mode} --out traces/packed</code>. '
                     f'At analysis revision <code>{version}</code>, run <code>python3 harness/match_study.py{mode} '
                     'traces/packed/full-matches.zip --sha256 DIGEST --out export/study</code> with the printed digest. '
                     'Both commands resume. The <a href="recipe.json">plan</a> gives the match order and both revisions.')
        intro = ("<aside>Collector check only. This short game is outside the full study.</aside>" if self.smoke else
                 "<p>Six blocks were fixed before play. Each exchanges two strategies between factions on a hand-made "
                 "map, then keeps a second pairing fixed while exchanging starts on a new map.</p>")
        names = ["Scripted mix"] * 2
        if self.smoke:
            names = [p["controller"]["level"] for p in jobs[0]["config"]["players"]]
        return dict(study_html=intro + render(study), study_css=MOBILE, reproduce=reproduce, player_labels=names)


def build(bundle: Path, sha256: str, out: Path, godot=None, smoke=False):
    if not re.fullmatch("[0-9a-f]{64}", sha256) or dataset.digest(bundle) != sha256:
        raise ValueError("archive checksum mismatch")
    with zipfile.ZipFile(bundle) as z:
        spec = full_matches.design(smoke)
        jobs = run_batch.expand_jobs(spec, out / dataset.PRIVATE / "games")
        check_names(z, ["plan.json"] + [j["match_id"] + ".zip" for j in jobs])
        if any(i.file_size > 48 * full_matches.MILLION for i in z.infolist()):
            raise ValueError("unexpected archive member size")
        ledger = json.loads(z.read("plan.json"))
        sha = ledger["git_sha"]
        if ledger["batch"] != spec or not re.fullmatch("[0-9a-f]{40}", sha):
            raise ValueError("archive does not match the fixed study")
        recipe = dict(players=[{"faction": f} for f in spec["factions"][0]], **spec["base_config"],
                      archive_sha256=sha256, plan=ledger, analysis_revision=git_sha())
        return dataset.build_plan(recipe, out, spec, [], sha, godot, False, study=Study(z, sha, smoke))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bundle", type=Path)
    parser.add_argument("--sha256", required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--godot")
    parser.add_argument("--smoke", action="store_true", help="only for the separate collector test")
    report = build(**vars(parser.parse_args()))
    print(json.dumps(report["study"]["progress"][-1]))
