"""harness/faction_table.py: the bounds for several looks, how a pairing closes, and the table."""
import json
import math
import random
import tempfile
import unittest
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path

import helpers  # noqa: F401
import faction_table as ft


class FactionTableTest(unittest.TestCase):
    def plan(self, d: Path) -> dict:
        f = d / "t.json"
        with redirect_stdout(StringIO()):
            ft.main(["plan", str(f), "--sides", "hackers,suits,breakers", "--maps", "m1,m2", "--seeds", "5"])
        with self.assertRaises(SystemExit):   # a plan is not changed once it is written
            ft.main(["plan", str(f)])
        return json.loads(f.read_text())

    def test_looking_several_times_finds_no_more_false_differences_than_one_look(self):
        rng = random.Random(1)
        for looks, bounds in ft.BOUNDS.items():
            hits = 0
            for _ in range(20000):
                s = 0.0
                for k in range(looks):
                    s += rng.gauss(0, 1)
                    if abs(s) / math.sqrt(k + 1) > bounds[k]:
                        hits += 1
                        break
            self.assertAlmostEqual(hits / 20000, 0.05, delta=0.006, msg=f"{looks} looks")

    def test_a_look_plays_every_seed_both_ways_and_new_seeds_each_time(self):
        with tempfile.TemporaryDirectory() as d:
            pl = self.plan(Path(d))
            one, two = ft.batch(pl, "hackers", "suits", 0), ft.batch(pl, "hackers", "suits", 1)
            self.assertEqual(one["pairings"][0]["factions"], [["hackers", "suits"], ["suits", "hackers"]])
            self.assertEqual(set(one["seeds"]) & set(two["seeds"]), set())
            self.assertEqual(len(pl["bounds"]), pl["looks"])

    def test_a_plan_can_try_a_setting_on_the_pairings_of_one_side(self):
        with tempfile.TemporaryDirectory() as d:
            f = Path(d) / "try.json"
            with redirect_stdout(StringIO()):
                ft.main(["plan", str(f), "--sides", "hackers,suits,breakers", "--only", "suits", "--tune", '{"suits": {"airships": 1}}'])
            pl = json.loads(f.read_text())
            self.assertEqual(ft.pairs(pl), [("hackers", "suits"), ("suits", "breakers")])
            self.assertEqual(ft.batch(pl, "suits", "breakers", 0)["pairings"][0]["p1"], {"type": "scripted", "level": "hard", "tune": {"suits": {"airships": 1}}})
            self.assertEqual(ft.batch(self.plan(Path(d)), "hackers", "suits", 0)["pairings"][0]["p0"], {"type": "scripted", "level": "hard"})

    def test_closing(self):
        pl = {"bounds": ft.BOUNDS[4], "band": [0.4, 0.6], "looks": 4}
        self.assertEqual(ft.state([1.0] * 25, 1, pl)["closed"], "off")
        self.assertEqual(ft.state([0.5, 0.0, 1.0, 0.5, 0.5] * 5, 1, pl)["closed"], "", "25 pairs are too few to call it fine")
        self.assertEqual(ft.state([0.5, 0.0, 1.0, 0.5, 0.5] * 20, 4, pl)["closed"], "fine")
        self.assertEqual(ft.state([0.5, 0.5, 1.0, 0.5, 0.5] * 20, 4, pl)["closed"], "open")

    def test_table_from_finished_looks(self):
        with tempfile.TemporaryDirectory() as d:
            pl = self.plan(Path(d))
            rows = [{"match_id": f"{m}{s}{i}", "pairing": m, "seed": s, "factions": f, "status": "ok", "summary": {"winner": w}}
                    for m in ("m1", "m2") for s in range(5) for i, (f, w) in enumerate(((["hackers", "suits"], 0), (["suits", "hackers"], 1 if s else 2)))]
            out = Path(d) / f"{pl['id']}__hackers_suits__1"
            out.mkdir()
            (out / "manifest.json").write_text(json.dumps({"matches": rows}))
            got, done = ft.load(pl, Path(d), "hackers", "suits")
            self.assertEqual((done, sorted(set(ft.points(got, "hackers")))), (1, [0.75, 1.0]))
            text = StringIO()
            with redirect_stdout(text):
                ft.show(pl, Path(d))
            self.assertIn("| hackers | · | 95 ±", text.getvalue())
            self.assertIn("not played", text.getvalue())
            self.assertIn(ft.NOTE, text.getvalue())
            # a look that was cut off is not a look: it is finished first, and decides nothing until then
            (out / "manifest.json").write_text(json.dumps({"matches": rows[:-1]}))
            self.assertEqual(ft.load(pl, Path(d), "hackers", "suits"), ([], 0))


if __name__ == "__main__":
    unittest.main()
