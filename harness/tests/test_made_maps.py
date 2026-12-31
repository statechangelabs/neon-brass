"""Maps made from a seed on the harness side (docs/generated-maps.md): held-out seeds, both sides in a batch, the fit.

With Godot (skipped when NB_SKIP_GODOT=1): a match on "map": "new" is recorded whole, verified, and its map passes
check_maps.py, which reads the rules with code of its own.
"""
import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

import helpers  # noqa: F401  (puts harness/ on the path)
import common
import map_fairness
import map_sets
import profiles
import run_batch

GODOT = None if os.environ.get("NB_SKIP_GODOT") else common.find_godot()
VERSION = re.search(r"const VERSION := (\d+)", (common.GAME_DIR / "sim" / "mapgen.gd").read_text()).group(1)
CHECK = common.GAME_DIR / "data" / "maps" / "check_maps.py"


class HeldOut(unittest.TestCase):
    def test_map_seed(self):
        for map_, want in (("new", 7), ("new-large", 7), ("new-canals-900001", 900001), ("gen1-2v2-medium-canals-12", 12), ({"gen": {"seed": 3}}, 3),
                           ("district_two", None), ("pool", None), ({}, None), (None, None), ("newtown", None)):
            self.assertEqual(common.map_seed(map_, 7), want, map_)

    def test_training_never_plays_them(self):
        batch = {"base_config": {"ruleset": "v2"}, "seeds": [5], "factions": [["hackers", "suits"]], "pairings": [
            {"name": "a", "p0": {"type": "scripted"}, "p1": {"type": "scripted"}, "config": {"map": m}} for m in ("new", "new-canals-900001", "gen1-2-small-basin-909999")]}
        self.assertEqual([j["config"]["map"] for j in run_batch.expand_jobs(batch, Path("/tmp/x"))], ["new"])
        batch["seeds"] = [900001]
        self.assertEqual(run_batch.expand_jobs(batch, Path("/tmp/x")), [], "a match from a held-out seed makes a held-out map")
        batch["purpose"] = "eval"
        self.assertEqual(len(run_batch.expand_jobs(batch, Path("/tmp/x"))), 3)

    def test_profiles_play_both_sides(self):
        seats = [profiles.seat("scripted:hard", {}), profiles.seat("scripted:easy", {})]
        b = profiles.build_batch(seats, batch_id="x", seeds=2, ruleset="v2", held_out=True)
        jobs = run_batch.expand_jobs(b, Path("/tmp/x"))
        self.assertEqual(len(jobs), 8, "two seeds, two faction orders, two sides")
        self.assertEqual({tuple(p["start"] for p in j["config"]["players"]) for j in jobs}, {(0, 1), (1, 0)})
        self.assertTrue(all(common.is_held_out_map(j["config"]["map"], j["seed"]) for j in jobs))
        self.assertNotIn("starts", profiles.build_batch(seats, batch_id="x", ruleset="v2", map_="district_two"))
        with self.assertRaises(profiles.ProfileError):
            profiles.build_batch(seats, batch_id="x", ruleset="v2", map_="district_two", held_out=True)

    def test_a_new_set(self):
        keep = common.EVAL_SPLIT.read_text()
        with tempfile.TemporaryDirectory() as tmp:
            split = Path(tmp) / "split.json"
            split.write_text(keep)
            old = common.EVAL_SPLIT, map_sets.EVAL_SPLIT
            common.EVAL_SPLIT = map_sets.EVAL_SPLIT = split
            try:
                s = map_sets.open_new(100, Path(tmp) / "none")
                self.assertEqual((s["start"], s["end"]), (1000000, 1000099))
                self.assertEqual(common.open_map_set()["name"], s["name"])
                self.assertTrue(common.is_held_out_map("new", 900000) and common.is_held_out_map("new", 1000005), "a spent set stays out of training")
                (Path(tmp) / "t").mkdir()
                (Path(tmp) / "t" / "a.jsonl").write_text(json.dumps({"type": "match_start", "seed": 1, "config": {"map": "new-1000100"}}) + "\n")
                with self.assertRaises(SystemExit):
                    map_sets.open_new(100, Path(tmp) / "t")
            finally:
                common.EVAL_SPLIT, map_sets.EVAL_SPLIT = old
        self.assertEqual(common.EVAL_SPLIT.read_text(), keep)


class FreshMaps(unittest.TestCase):
    BATCH = {"base_config": {"ruleset": "v2"}, "fresh_maps": True, "seeds": [5, 6, 900001], "factions": [["hackers", "suits"], ["suits", "hackers"]],
             "pairings": [{"name": "ab", "p0": {"type": "scripted"}, "p1": {"type": "scripted", "level": "easy"}}]}

    def test_every_map_from_every_start(self):
        jobs = run_batch.expand_jobs(self.BATCH, Path("/tmp/x"))
        self.assertEqual(len(jobs), 2 * 2 * 2, "two maps (one of the three is held out), both factions, both starts")
        self.assertEqual(len({j["match_id"] for j in jobs}), 8)
        one = [j["config"] for j in jobs if j["map_seed"] == 5 and j["factions"] == ["hackers", "suits"]]
        self.assertEqual([c["map"] for c in one], ["new-5", "new-5"], "the same map")
        self.assertNotEqual(one[0]["seed"], one[1]["seed"], "but not the same match")
        self.assertEqual([[p["start"] for p in c["players"]] for c in one], [[0, 1], [1, 0]])
        self.assertEqual(len({j["seed"] for j in jobs}), len(jobs))
        for where in run_batch.turns(4, ["a", "b", "a", "b"]):
            self.assertEqual(where[0] // 2, where[2] // 2, "allies stay side by side")
        for teams in (["a", "b", "a", "b"], ["a", "b", "c", "d"], [None] * 4):
            for starts in zip(*run_batch.turns(4, teams)):
                self.assertEqual(sorted(starts), list(range(4)))
        self.assertEqual(sorted(map(tuple, run_batch.turns(3, [None] * 3))), [(0, 1, 2), (1, 2, 0), (2, 0, 1)])

    def test_one_switch_gives_one_pair(self):
        batch = {"base_config": {"ruleset": "v2"}, "fresh_maps": True, "seeds": [7]}
        jobs = run_batch.expand_jobs(batch, Path("/tmp/x"))
        self.assertEqual([j["starts"] for j in jobs], [[0, 1], [1, 0]])
        self.assertEqual(jobs[0]["factions"], jobs[1]["factions"])
        self.assertEqual(len(run_batch.expand_jobs({**batch, "fresh_maps": False}, Path("/tmp/x"))), 4)

    def test_incomplete_first_map_is_not_a_result(self):
        j = run_batch.expand_jobs(self.BATCH, Path("/tmp/x"))[0]
        d = run_batch.by_pair([{**j, "status": "ok", "summary": {"winner": 0}}])["ab"]
        self.assertEqual((d["maps"], d["matches_per_map"], d["maps_left_out"]), (0, 4, 1))
        self.assertIsNone(d["first_player_score"])

    def test_eval_match_seeds_stay_reserved(self):
        batch = {**self.BATCH, "seeds": [900001], "purpose": "eval", "repeats": 2}
        jobs = run_batch.expand_jobs(batch, Path("/tmp/x"))
        self.assertEqual(len({j["seed"] for j in jobs}), 8)
        self.assertTrue(all(common.is_eval_seed(j["seed"]) and j["config"]["map"] == "new-900001" for j in jobs))

    def test_eval_pairings_can_supply_all_their_own_seeds(self):
        batch = {**self.BATCH, "purpose": "eval", "pairings": [{**self.BATCH["pairings"][0], "seeds": [900003]}]}
        del batch["seeds"]
        self.assertEqual({j["map_seed"] for j in run_batch.expand_jobs(batch, Path("/tmp/x"))}, {900003})
        with self.assertRaises(ValueError):
            run_batch.expand_jobs({**batch, "pairings": batch["pairings"] + self.BATCH["pairings"]}, Path("/tmp/x"))

    def test_refusals(self):
        for bad in ({"fresh_maps": "district_two"}, {"fresh_maps": "new-canals-7"}, {"base_config": {}}, {"starts": [[0, 1]]}):
            with self.assertRaises(ValueError, msg=str(bad)):
                run_batch.expand_jobs({**self.BATCH, **bad}, Path("/tmp/x"))

    def test_counted_by_map(self):
        """Start 0 wins every match: nobody is better, and the number says so without any doubt."""
        results = [{**j, "status": "ok", "summary": {"winner": j["starts"].index(0), "ticks": 1200}} for j in run_batch.expand_jobs(self.BATCH, Path("/tmp/x"))]
        d = run_batch.by_pair(results)["ab"]
        self.assertEqual((d["maps"], d["matches_per_map"], d["first_player_score"], d["plus_minus"]), (2, 4, 0.5, 0.0))
        self.assertEqual((d["same_start_won_both"], d["decided_pairs"]), (4, 4))
        results[0]["status"] = "failed"
        self.assertEqual(run_batch.by_pair(results)["ab"]["maps_left_out"], 1)
        self.assertIn("fresh maps, ab: first player 50.0%", run_batch.format_stats(run_batch.aggregate(results)))


class Fit(unittest.TestCase):
    def test_pairs(self):
        """Hackers always win from start 0 and suits from start 1: the ground decides with one faction, never across two."""
        won = [{"map": m, "k": k, "turn": t, "faction": f, "teams": False, "starts": 2, "won": k, "made": [[0] * 3 + [9 - k], [0] * 3 + [8 + k]]}
               for m in ("a", "b") for k, f in enumerate(("hackers", "suits")) for t in (0, 1)]
        won.append({**won[0], "turn": 2, "won": -1})
        first = map_fairness.pairs(won).split("\n")[0]
        self.assertEqual(first, "won by: the same start in 4 of 4 pairs with one faction, 0 of 8 with two")

    def test_finds_what_was_put_in(self):
        """Made-up results in which only the walk to the natural counts: the fit gives it the weight and nothing else."""
        import random
        rnd = random.Random(1)
        num = lambda: {"natural": rnd.randint(90, 200), "thirds": [rnd.randint(200, 300)] * 2, "centre": [400], "risk": [900, 700, 700, 500], "gates": 9, "open": [80, 80],
                       "land": rnd.randint(300, 700), "mast_lead": [100, -100]}
        maps = {str(i): {"map": {"name": str(i), "gen": {}}, "report": {"numbers": [num(), num()]}} for i in range(150)}
        won = []
        for k, m in maps.items():
            a, b = map_fairness.sides(m)
            for _ in range(6):
                won.append({"map": k, "won": int(rnd.random() > 1 / (1 + 2.718 ** -(0.4 * (a["natural"] - b["natural"])))), "teams": False})
        terms = list(map_fairness.TERMS)
        w, se = map_fairness.logit(map_fairness.rows(maps, won, terms))
        self.assertAlmostEqual(w[terms.index("natural")], 0.4, delta=0.12)
        self.assertLess(abs(w[terms.index("land")]), 3 * se[terms.index("land")] + 0.01)


@unittest.skipUnless(GODOT, "Godot not found or NB_SKIP_GODOT=1")
class InTheGame(unittest.TestCase):
    def test_fresh_pair_and_replays(self):
        with tempfile.TemporaryDirectory() as tmp:
            batch = Path(tmp) / "fresh.json"
            batch.write_text(json.dumps({"base_config": {"ruleset": "v2", "max_ticks": 300}, "seeds": [12]}))
            self.assertEqual(run_batch.main([str(batch), "--fresh-maps", "--out", tmp, "--verify", "--parallel", "1"]), 0)
            out = Path(tmp) / "fresh"
            records = [next(iter(common.read_jsonl(p)))["config"] for p in sorted(out.glob("*.jsonl"))]
            self.assertEqual([[p["start"] for p in c["players"]] for c in records], [[0, 1], [1, 0]])
            self.assertNotEqual(records[0]["seed"], records[1]["seed"])
            self.assertEqual(records[0]["map"]["gen"]["seed"], 12)
            self.assertEqual(records[0]["map"], records[1]["map"])
            stats = json.loads((out / "stats.json").read_text())
            self.assertEqual(stats["verify"]["passed"], 2)
            self.assertEqual(stats["by_pair"]["scripted_vs_scripted"]["maps"], 1)

    def test_match_and_record(self):
        run_batch.ensure_imported(GODOT)
        with tempfile.TemporaryDirectory() as tmp:
            trace, replay = Path(tmp) / "t.jsonl", Path(tmp) / "t.replay.json"
            run = lambda *a: run_batch.parse_summary(subprocess.run([GODOT, "--headless", "--path", str(common.GAME_DIR), "-s", "res://runner/cli_main.gd", "--", *a],
                                                                    capture_output=True, text=True, timeout=600).stdout)
            s = run("--match=default", "--ruleset=v2", "--map=new-small-basin", "--seed=12", "--max-ticks=600", f"--trace={trace}", f"--replay-out={replay}")
            self.assertEqual(s["map"], f"gen{VERSION}-2-small-basin-12")
            start = next(iter(common.read_jsonl(trace)))
            self.assertEqual((start["map"], start["config"]["map"]["gen"]["seed"]), (s["map"], 12))
            self.assertTrue(run(f"--verify-replay={replay}")["ok"])
            made = Path(tmp) / "map.json"
            made.write_text(json.dumps(start["config"]["map"]))
            r = subprocess.run([sys.executable, str(CHECK), str(made)], capture_output=True, text=True)
            self.assertEqual(r.returncode, 0, r.stdout[-1500:])


if __name__ == "__main__":
    unittest.main()
