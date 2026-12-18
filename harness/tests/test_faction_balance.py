"""harness/faction_balance.py (issue #94): the batch plays every preset on both factions; the report's interval is Wilson."""
import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import faction_balance as fb  # noqa: E402


class FactionBalance(unittest.TestCase):
    def test_batch_has_both_factions_and_both_seats(self):
        b = fb.build("t", ["district_two", "frontier"], 1, 100)
        n_h, n_s = len(fb.FREE) + len(fb.HACK_ONLY), len(fb.FREE) + len(fb.SUIT_ONLY)
        self.assertEqual(len(b["pairings"]), n_h * n_s * 2 * 2)
        self.assertEqual(b["base_config"]["ruleset"], "v2")
        for p in b["pairings"]:
            fac = p["factions"][0]
            self.assertEqual(sorted(fac), ["hackers", "suits"])
            names = {v["name"]: v for v in b["variants"]}
            for seat, f in enumerate(fac):                       # doctrine presets only on their own faction
                pinned = names[p["v"][seat]].get("faction")
                self.assertTrue(pinned in (None, f), p["name"])
        orders = {tuple(p["factions"][0]) for p in b["pairings"]}
        self.assertEqual(orders, {("hackers", "suits"), ("suits", "hackers")})

    def test_orders_option(self):
        b = fb.build("t", ["frontier"], 1, 100, orders=(0,))
        self.assertTrue(all(p["factions"][0] == ["hackers", "suits"] for p in b["pairings"]))

    def test_wilson(self):
        lo, hi = fb.wilson(50, 100)
        self.assertAlmostEqual((lo + hi) / 2, 0.5, places=3)
        self.assertTrue(0.40 < lo < 0.41 and 0.59 < hi < 0.60)
        self.assertEqual(fb.wilson(0, 0), (0.0, 0.0))

    def test_load_and_share(self):
        b = fb.build("t", ["frontier"], 1, 100, presets={"rush", "boom"}, orders=(0, 1))
        man = {"matches": []}
        for i, p in enumerate(b["pairings"]):
            facs = p["factions"][0]
            win = facs.index("suits") if i % 2 == 0 else facs.index("hackers")
            man["matches"].append({"pairing": p["name"], "status": "ok", "factions": facs, "summary": {"winner": win, "ticks": 100}})
        with tempfile.TemporaryDirectory() as d:
            (Path(d) / "manifest.json").write_text(json.dumps(man))
            (Path(d) / "batch.json").write_text(json.dumps(b))
            games, bad = fb.load(str(Path(d) / "batch.json"), d)
        self.assertEqual((len(games), bad), (len(b["pairings"]), 0))
        s, n, p, lo, hi, draws = fb.share(games)
        self.assertEqual((s, n, draws), (len(games) // 2, len(games), 0))
        self.assertAlmostEqual(p, 0.5)


if __name__ == "__main__":
    unittest.main()
