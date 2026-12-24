"""Matches of two to four seats (docs/seats.md): batches, statistics, trace checks, the balance report; with Godot (skipped
when NB_SKIP_GODOT=1) a real batch of four and of two against two, and the screen."""
import json
import os
import shutil
import subprocess
import tempfile
import unittest
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path

import helpers  # noqa: F401
import run_batch
import seats_balance as sb
from common import GAME_DIR, find_godot
from validate_traces import validate_replay, validate_trace

GODOT = None if os.environ.get("NB_SKIP_GODOT") else find_godot()
BOT = {"type": "scripted", "level": "easy"}


class BatchTest(unittest.TestCase):
    def test_jobs(self):
        b = {"batch_id": "x", "base_config": {"ruleset": "v2"}, "seeds": [1], "pairings": [
            {"name": "four", "players": [BOT] * 4, "factions": [["hackers", "suits", "suits", "hackers"]], "teams": ["a", "b", "a", "b"]},
            {"name": "two", "p0": BOT, "p1": BOT, "factions": [["hackers", "suits"]]}]}
        four, two = run_batch.expand_jobs(b, Path("/tmp/x"))
        self.assertEqual(four["match_id"], "four__hssh__s1")
        self.assertEqual([(p["faction"], p["team"]) for p in four["config"]["players"]], [("hackers", "a"), ("suits", "b"), ("suits", "a"), ("hackers", "b")])
        self.assertEqual([two["match_id"], [sorted(p) for p in two["config"]["players"]]], ["two__hs__s1", [["controller", "faction"]] * 2], "a match of two is written as before")
        b["pairings"][0]["factions"] = [["hackers", "suits"]]
        with self.assertRaisesRegex(ValueError, "4 players need"):
            run_batch.expand_jobs(b, Path("/tmp/x"))

    def test_statistics(self):
        r = lambda winner, winners, n=4, places=(): {"status": "ok", "pairing": "p", "labels": ["bot"] * n, "factions": ["hackers", "suits"] * (n // 2),
                                          "summary": {"winner": winner, "ticks": 1200, "wall_ms": 1, **({"winners": winners, "places": list(places)} if winners is not None else {})}}
        st = run_batch.aggregate([r(0, [0, 1]), r(3, [3]), r(4, [], places=(1, 4, 1, 3))])
        self.assertEqual([st["by_controller"]["bot"][k] for k in ("matches", "wins", "losses", "draws")], [12, 3, 7, 2])
        self.assertEqual([st["by_seat"][f"4 seats, seat {p}"]["wins"] for p in range(4)], [1, 1, 0, 1])
        self.assertEqual(st["draws"], 1)
        two = run_batch.aggregate([r(1, None, 2), r(2, None, 2)])
        self.assertEqual([two["by_pairing"]["p"][k] for k in ("p0_wins", "p1_wins", "draws")], [0, 1, 1])
        self.assertNotIn("by_seat", two)

    def test_every_faction_sits_everywhere_equally_often(self):
        for seats, teams in ((3, False), (4, False), (4, True)):
            b = sb.build("t", seats, teams, 1, 1, "hard", [], ["m"], sb.FACTIONS)
            count = {}
            for p in b["pairings"]:
                for i, f in enumerate(p["factions"][0]):
                    count[(f, i)] = count.get((f, i), 0) + 1
            for f in sb.FACTIONS:
                self.assertEqual(len({count.get((f, i), 0) for i in range(seats)}), 1, (seats, teams, f, count))


@unittest.skipUnless(GODOT, "godot not available")
class RealMatchTest(unittest.TestCase):
    def test_batch_traces_and_report(self):
        tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, tmp, ignore_errors=True)
        batch = {"batch_id": "seats", "base_config": {"ruleset": "v2", "max_ticks": 2500, "time_mode": "fast"}, "seeds": [3], "pairings": [
            {"name": "ffa", "players": [BOT] * 3, "factions": [["hackers", "suits", "hackers"]]},
            {"name": "teams", "players": [BOT] * 4, "factions": [["hackers", "suits", "suits", "hackers"]], "teams": ["a", "a", "b", "b"]}]}
        f = tmp / "b.json"
        f.write_text(json.dumps(batch))
        self.assertEqual(run_batch.main([str(f), "--out", str(tmp), "--parallel", "1", "--verify"]), 0)
        man = {m["pairing"]: m["summary"] for m in json.loads((tmp / "seats" / "manifest.json").read_text())["matches"]}
        self.assertEqual([man["ffa"]["map"], man["ffa"]["teams"]], ["tripod", [0, 1, 2]])
        self.assertEqual([man["teams"]["map"], man["teams"]["teams"]], ["both_banks", [0, 0, 2, 2]])
        for t in sorted((tmp / "seats").glob("*.jsonl")):
            errs, warns, _ = validate_trace(t)
            self.assertEqual((errs, warns), ([], []), t.name)
        for rp in (tmp / "seats" / "replays").glob("*.replay.json"):
            self.assertEqual(validate_replay(rp), [])
        out = StringIO()
        with redirect_stdout(out):
            sb.report(*sb.load([str(tmp / "seats")]))
        self.assertIn("4 seats, 2 sides · seat 4", out.getvalue())

    def test_the_screen(self):
        p = subprocess.run([GODOT, "--headless", "--path", str(GAME_DIR), "-s", "res://ui/dev/seats_ui_check.gd"], capture_output=True, text=True, timeout=600)
        got = run_batch.parse_summary(p.stdout) or {}
        self.assertTrue(got.get("ok"), json.dumps({k: v for k, v in got.get("checks", {}).items() if v is not True}) + (p.stdout + p.stderr)[-3000:])


if __name__ == "__main__":
    unittest.main()
