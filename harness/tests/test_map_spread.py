"""harness/map_spread.py: the advantage of a start beyond luck, what a start has, and the test of a number on other maps."""
import random
import unittest

import helpers  # noqa: F401
import map_spread as ms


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
            rows.append([f"m{i}", max(-.5, min(.5, .08 * x + r.uniform(-.1, .1))), 10, "suits", "plain", {"decides": x, "idle": z}])
        self.assertGreater(ms.goes_with(rows, "decides"), 0.8)
        self.assertLess(abs(ms.goes_with(rows, "idle")), 0.4)
        turned = [[m, -y, n, s, p, {k: -v for k, v in f.items()}] for m, y, n, s, p, f in rows]
        self.assertAlmostEqual(ms.goes_with(rows, "decides"), ms.goes_with(turned, "decides"))

    def test_every_series_has_maps_and_seeds_of_its_own(self):
        seen, games = set(), set()
        for seeds, base in ms.SERIES.values():
            a, b = map(int, seeds.split(".."))
            self.assertFalse(seen & set(range(a, b + 1)))
            seen |= set(range(a, b + 1))
            mine = {base + 1000 * c + k for c in range(8) for k in range(2 * ms.ROUNDS * ((b - a + 1) // 8))}
            self.assertFalse(games & mine)
            games |= mine
        self.assertTrue(max(games) < 900000 and max(seen) < 900000, "nothing held out is touched")


if __name__ == "__main__":
    unittest.main()
