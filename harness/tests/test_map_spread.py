"""harness/map_spread.py: the advantage of a start beyond luck, what a start has, and the test of a number on other maps."""
import math
import os
import random
import shutil
import tempfile
import unittest
from pathlib import Path

import helpers  # noqa: F401
import map_spread as ms
from common import is_held_out_map


def mirrored(w: int = 60, h: int = 40) -> dict:
    """A half-turned map: everything one start has the other has too."""
    rows = [["." for _ in range(w)] for _ in range(h)]
    for y in range(12, 18):
        rows[y][25] = rows[h - 1 - y][w - 1 - 25] = "#"

    def both(x, y, n=1, **k):
        return [dict(k, x=x, y=y), dict(k, x=w - n - x, y=h - n - y)]

    numbers = [{"natural": 150, "thirds": [250, 350], "centre": [500], "risk": [600, 500, 550], "gates": 9, "ways": 2, "land": 480, "open": [70, 80], "mast_lead": [200, -200], "masts": [250, 450]}] * 2
    return {"report": {"numbers": numbers}, "map": {"name": "m", "width": w, "height": h, "tiles": ["".join(r) for r in rows], "starts": both(10, 10, 0),
            "resources": both(5, 5) + both(8, 4) + both(4, 9), "masts": both(20, 12), "sites": both(7, 6, 3, kind="home") + both(12, 26, 3, kind="natural"), "frames": [[0, 0, 0], [0, 1, 1]]}}


class MapSpreadTest(unittest.TestCase):
    def test_the_advantage_is_found_and_luck_is_not_taken_for_one(self):
        r = random.Random(5)
        for edge in (0.0, 0.25):
            got = []
            for _ in range(40):
                per = []
                for _ in range(48):
                    p = .5 + r.choice((1, -1)) * edge
                    per.append((sum(r.random() < p for _ in range(10)), 10))
                got.append(ms.advantage(per))
            self.assertAlmostEqual(sum(got) / len(got), edge ** 2, delta=0.004)

    def test_even_ground_has_no_difference(self):
        a, b = ms.has(mirrored())
        for k in a:
            self.assertAlmostEqual(a[k], b[k], delta=1.01 if k.startswith(("way_", "gather_")) else 0.01, msg=k)   # the way itself is found tile by tile

    def test_a_number_that_decides_is_found_whichever_start_is_called_0(self):
        r, rows = random.Random(6), []
        for i in range(48):
            x, z = r.uniform(-5, 5), r.uniform(-5, 5)
            rows.append([f"m{i}", "plain", max(-.5, min(.5, .08 * x + r.uniform(-.1, .1))), 10, {"decides": x, "idle": z}])
        self.assertGreater(ms.goes_with(rows, "decides"), 0.8)
        self.assertLess(abs(ms.goes_with(rows, "idle")), 0.4)
        turned = [[m, p, -y, n, {k: -v for k, v in f.items()}] for m, p, y, n, f in rows]
        self.assertAlmostEqual(ms.goes_with(rows, "decides"), ms.goes_with(turned, "decides"))

    @unittest.skipIf(os.environ.get("NB_SKIP_GODOT") or not shutil.which(ms.GODOT), "needs Godot")
    def test_the_maker_gives_both_starts_what_was_found_to_decide(self):
        """Up to version 4 one start had more masts on its side, a safer place for its workers, or brass near enough to be dug from
        home (docs/generated-maps.md, "Series B"); in version 5 its third fields lay elsewhere ("Series C")."""
        with tempfile.TemporaryDirectory() as t:
            f = Path(t) / "maps.jsonl"
            ms.godot("make_maps", "--seeds=1..9", "--size=small,medium", f"--out={f}")
            made = ms.lines(f)
        self.assertEqual(len(made), 9)
        for m in made:
            a, b = ms.has(m)
            mp, name = m["map"], m["map"]["name"]
            self.assertEqual(a["own_masts"], b["own_masts"], f"{name}: masts on its own side in a straight line")
            self.assertAlmostEqual(a["way_past_diggers"], b["way_past_diggers"], delta=1.3, msg=f"{name}: how far the enemy's way in stays from the workers")
            near, far = [], []
            for p, h in enumerate(mp["starts"]):
                yard = [s for k, s in enumerate(mp["sites"]) if k % 2 == p and s["kind"] in ("home", "natural")]
                seen = {(r["x"] + .5 - h["x"], r["y"] + .5 - h["y"]): any(max(abs(r["x"] - s["x"] - 1), abs(r["y"] - s["y"] - 1)) < 7 for s in yard)
                        or max(abs(r["x"] + .5 - h["x"]), abs(r["y"] + .5 - h["y"])) < 8 for r in mp["resources"]}
                near.append({q for q, own in seen.items() if own})
                far += [math.hypot(*q) for q, own in seen.items() if not own]
            self.assertEqual(len(near[0]), 9, name)
            self.assertEqual(near[0], {(-x, -y) for x, y in near[1]}, f"{name}: the brass of home and natural, turned by half")
            self.assertGreaterEqual(min(far), 22, f"{name}: no other brass within reach of a depot at home")
            thirds = [[(s["x"] + 1.5 - h["x"], s["y"] + 1.5 - h["y"]) for k, s in enumerate(mp["sites"]) if k % 2 == p and s["kind"] == "third"] for p, h in enumerate(mp["starts"])]
            self.assertEqual(thirds[0], [(-x, -y) for x, y in thirds[1]], f"{name}: the thirds, turned by half")
            mast = {(q["x"], q["y"]) for q in mp["masts"]}
            mx, my = (sum(h[c] for h in mp["starts"]) - 1 for c in "xy")
            self.assertGreaterEqual(sum((mx - x, my - y) in mast for x, y in mast), len(mast) - 1, f"{name}: every mast but the middle one has its opposite")
            for k in ("risk_natural", "risk_thirds", "land"):
                self.assertAlmostEqual(a[k], b[k], delta={"risk_natural": 4.05, "risk_thirds": 1.55, "land": 7.05}[k], msg=f"{name}: {k}")

    def test_every_series_has_maps_and_seeds_of_its_own(self):
        seen, games = set(), set()
        for name, (seeds, base) in ms.SERIES.items():
            a, b = map(int, seeds.split(".."))
            if name in ms.AGAIN:
                self.assertEqual(seeds, ms.SERIES["A"][0], "the maps of A once more")
            else:
                self.assertFalse(seen & set(range(a, b + 1)))
            self.assertEqual(name in ms.PROOF, all(is_held_out_map(f"gen5-2-medium-square-{x}", 1) for x in (a, b)), "only the proof has held-out maps")
            seen |= set(range(a, b + 1))
            mine = {base + 1000 * c + k for c in range(8) for k in range(2 * ms.rounds(name) * ((b - a + 1) // (1 if name in ms.WIDE else 2 if name in ms.PROOF else 8)))}
            self.assertFalse(games & mine)
            games |= mine
        self.assertTrue(max(games) < 900000, "and no match seed is one of those kept for evaluation")

    def test_a_better_start_comes_again_and_a_copied_game_does_not(self):
        r = random.Random(7)

        def series(edges):
            return {m: [sum(r.random() < .5 + e for _ in range(10)), 10] for m, e in edges.items()}

        def draw():
            return {m: r.choice((.35, -.35)) for m in range(48)}

        real, copied = [], []
        for _ in range(12):
            edges = draw()
            real.append(ms.returns(series(edges), series(edges))["share"])
            copied.append(ms.returns(series(edges), series(draw()))["share"])
        self.assertAlmostEqual(sum(real) / 12, 1.0, delta=0.12)
        self.assertAlmostEqual(sum(copied) / 12, 0.0, delta=0.15)

    def test_no_two_games_of_a_map_have_one_wait_and_no_seating_gets_the_short_ones(self):
        self.assertEqual([ms.waits(s, 0) for s in "AV"], ["--every=60", "--vary=40..76"])
        for s in ms.WIDE:
            self.assertEqual([ms.waits(s, c) for c in (0, 1, 7)], ["--vary=40..76", "--vary=72..44", "--vary=68..48"])

    def test_a_start_that_suits_one_plan_is_not_taken_for_a_better_start(self):
        r, rows = random.Random(8), []
        for m in range(300):
            suits = {p: r.choice((.3, -.3)) for p in ms.PLANS}
            rows += [{"map": m, "faction": f, "preset": p, "won": 0 if r.random() < .5 + suits[p] else 1} for p in ms.PLANS for f in ("hackers", "suits") for _ in range(2)]
        self.assertAlmostEqual(ms.shared(rows, True, True)["rms"], .3, delta=.04)
        self.assertAlmostEqual(ms.shared(rows, True, False)["rms"], .3, delta=.04)
        self.assertLess(abs(ms.shared(rows, False, True)["rms"]), .1)

    @staticmethod
    def played(edge: float, seat: float = 0.0, seed: int = 3) -> list:
        """400 maps, four plans, two games: a start that suits a plan wins .5 + edge, a seat .5 + seat; every fifth game has no winner."""
        r, rows = random.Random(seed), []
        for m in range(400):
            for c, p in enumerate(("", "boom", "rush", "timing")):
                e = r.choice((edge, -edge))
                for turn in (0, 1):
                    w = 0 if r.random() < .5 + e + (seat if turn == 0 else -seat) else 1
                    rows.append({"map": m, "faction": ("hackers", "suits")[m % 2], "preset": p, "turn": turn, "won": -1 if r.random() < .2 else w, "hash": len(rows), "seed": len(rows), "every": 40 + turn, "first_ready": [0, 0]})
        return rows

    def test_the_proof_lets_even_maps_pass_and_no_others(self):
        self.assertEqual([ms.most_repeats(n) for n in (400, 304)], [199, 149])      # 199 of 400: docs/generated-maps.md
        self.assertGreaterEqual(sum(ms.proof(self.played(0, seed=s), tries=80)["ok"] for s in range(10)), 7)
        self.assertEqual(sum(ms.proof(self.played(.21, seed=s), tries=80)["ok"] for s in range(5)), 0)
        self.assertEqual([ms.proof(self.played(0, seat=.12), tries=80)["checks"][k] for k in (1, 2)], [True, False])

    def test_the_proof_stays_open_when_a_game_is_missing_or_played_twice(self):
        rows = self.played(0)
        self.assertIsNone(ms.proof(rows[1:], tries=80)["ok"])
        self.assertIsNone(ms.proof(rows[8:], tries=80)["ok"])
        self.assertIsNone(ms.proof([{**r, "every": 60} for r in rows], tries=80)["ok"])
        self.assertIsNone(ms.proof([{**rows[0], "first_ready": [0, 9]}, *rows[1:]], tries=80)["ok"])

    def test_the_rows_of_a_map_are_renamed_together(self):
        rows = [[m, p, .5, 1, {}] for m in range(40) for p in ms.PLANS]
        got = ms.flipped(rows, random.Random(9))
        self.assertTrue(all(len({y for m, _, y, *_ in got if m == k}) == 1 for k in range(40)))
        self.assertEqual({y for _, _, y, *_ in got}, {.5, -.5})


if __name__ == "__main__":
    unittest.main()
