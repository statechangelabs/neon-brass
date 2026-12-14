"""harness/scenarios.py (docs/scenarios.md, #58): argument parsing, aggregation, the table and comparison, and one
real headless drill through Godot (skipped with NB_SKIP_GODOT=1 or without Godot)."""
import json
import os
import tempfile
import unittest
from pathlib import Path

import helpers  # noqa: F401
import run_batch
import scenarios as sc
import validate_traces as vt
from common import find_godot

GODOT = None if os.environ.get("NB_SKIP_GODOT") else find_godot()
SHIPPED = ["focus_fire", "hold_the_choke", "mining_under_raid", "retreat_wounded"]


def run(name, seed, result, score, ticks=100):
    return {"scenario": name, "seed": seed, "result": result, "reason": "", "score": score, "ticks": ticks}


class Parsing(unittest.TestCase):
    def test_list_and_info(self):
        names = sc.list_scenarios()
        for n in SHIPPED:
            self.assertIn(n, names)
            i = sc.scenario_info(n)
            self.assertEqual(i["name"], n)
            self.assertTrue(i["skill"] and i["title"])
            self.assertIn(i["goal"], ("destroy", "survive", "hold", "gather"))
            self.assertGreater(i["tick_limit"], 0)

    def test_scenario_files_are_valid_json_with_docs(self):
        for n in SHIPPED:
            d = json.loads((sc.SCENARIO_DIR / f"{n}.json").read_text())
            self.assertEqual(d.get("format"), 1, n)
            self.assertEqual(len(d["sides"]), 2, n)
            self.assertTrue(d.get("brief"), n)

    def test_parse_seeds(self):
        self.assertEqual(sc.parse_seeds("1-5"), [1, 2, 3, 4, 5])
        self.assertEqual(sc.parse_seeds("3,7, 9"), [3, 7, 9])
        self.assertEqual(sc.parse_seeds("4"), [4])
        self.assertEqual(sc.parse_seeds("1-2,10"), [1, 2, 10])

    def test_controllers_and_labels(self):
        self.assertEqual(sc.parse_controller("scenario:idle"), {"type": "scenario", "policy": "idle"})
        self.assertEqual(sc.parse_controller("scenario"), {"type": "scenario", "policy": "naive"})
        self.assertEqual(sc.parse_controller("scripted"), {"type": "scripted", "level": "normal"})
        self.assertEqual(sc.parse_controller('{"type": "llm", "backend": "ollama", "model": "m"}')["model"], "m")
        self.assertEqual(sc.label_of("scenario:naive"), "scenario-naive")
        self.assertEqual(sc.label_of("scripted:hard"), "scripted-hard")
        self.assertNotIn("/", sc.label_of('{"type":"llm","backend":"ollama","model":"a/b"}'))


class Aggregation(unittest.TestCase):
    def test_aggregate_table_compare(self):
        runs = [run("focus_fire", 1, "win", 80), run("focus_fire", 2, "lose", 20), run("focus_fire", 3, "timeout", 0),
                run("retreat_wounded", 1, "win", 90), {"scenario": "retreat_wounded", "seed": 2, "error": "boom"}]
        agg = sc.aggregate(runs, ["focus_fire", "retreat_wounded"])
        ff, rw = agg["focus_fire"], agg["retreat_wounded"]
        self.assertEqual((ff["win"], ff["lose"], ff["timeout"], ff["n"]), (1, 1, 1, 3))
        self.assertEqual(ff["mean_score"], 33.3)
        self.assertEqual(ff["win_rate"], 0.333)
        self.assertEqual([r["seed"] for r in ff["runs"]], [1, 2, 3])
        self.assertEqual((rw["n"], rw["errors"], rw["mean_score"]), (1, 1, 90.0))
        t = sc.table(agg)
        self.assertIn("focus_fire", t)
        self.assertIn("(1 errors)", t)
        self.assertIn("61.6", t)   # mean of 33.3 and 90.0 (rounded per scenario first)
        with tempfile.TemporaryDirectory() as d:
            pa, pb = Path(d) / "a.json", Path(d) / "b.json"
            pa.write_text(json.dumps({"label": "bot-a", "scenarios": agg, "mean_score": 61.6}))
            pb.write_text(json.dumps({"label": "bot-b", "scenarios": {"focus_fire": agg["focus_fire"]}, "mean_score": 33.3}))
            c = sc.compare([str(pa), str(pb)])
            lines = c.splitlines()
            self.assertIn("bot-a", lines[0])
            self.assertIn("bot-b", lines[0])
            self.assertTrue(any(ln.startswith("focus_fire") and "33.3 (1/3)" in ln for ln in lines))
            self.assertTrue(any(ln.startswith("retreat_wounded") and ln.rstrip().endswith("-") for ln in lines))
            self.assertEqual(len({len(ln) for ln in lines[1:]}), 1, "columns line up")

    def test_unknown_scenario_is_an_error(self):
        if not GODOT:
            self.skipTest("needs Godot to get past the Godot check")
        self.assertEqual(sc.main(["--scenarios", "no_such_drill", "--seeds", "1"]), 2)


@unittest.skipUnless(GODOT, "godot not available")
class GodotScenarioRun(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        run_batch.ensure_imported(GODOT)

    def test_one_drill_end_to_end(self):
        with tempfile.TemporaryDirectory() as d:
            out = Path(d) / "idle"
            rc = sc.main(["--p0", "scenario:idle", "--scenarios", "retreat_wounded", "--seeds", "2", "--out", str(out),
                          "--verify", "--godot", GODOT])
            self.assertEqual(rc, 0)
            doc = json.loads((out / "results.json").read_text())
            self.assertEqual(doc["label"], "scenario-idle")
            rw = doc["scenarios"]["retreat_wounded"]
            self.assertEqual(rw["n"], 1)
            r = rw["runs"][0]
            self.assertIn(r["result"], ("win", "lose", "timeout"))
            self.assertEqual(r["result"], "lose")   # doing nothing loses this drill
            self.assertTrue(0 <= r["score"] <= 100)
            self.assertTrue(r["replay_ok"])
            errs, _warns, _info = vt.validate_trace(r["trace"])
            self.assertEqual(errs, [])
            rows = [json.loads(x) for x in Path(r["trace"]).read_text().splitlines() if x.strip()]
            start, end = rows[0], rows[-1]
            self.assertIsInstance(start["config"]["scenario"], dict, "the trace carries the whole spec")
            self.assertEqual(end.get("end_reason"), "scenario")
            self.assertEqual(end["scenario"]["result"], r["result"])


if __name__ == "__main__":
    unittest.main()
