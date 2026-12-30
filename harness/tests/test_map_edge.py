"""Synthetic, reversible effects on the same ground. No games or held-out seeds."""
import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import helpers  # noqa: F401
import map_edge as edge
import map_fairness


def write(path, rows):
    path.write_text("".join(json.dumps(row) + "\n" for row in rows))


class EdgeTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.out = Path(tmp.name)

    def test_contact_requires_reproduced_opening(self):
        maps = [{"map": {"name": "a", "starts": [{"x": 0, "y": 5}, {"x": 40, "y": 5}]}}]
        game = {"map": "a", "k": 0, "turn": 1, "starts": 2, "preset": "rush", "faction": "suits",
                "won": 0, "met": 1720, "army": [[10, 20], [10, 30]], "made": [[30, 72], [30, 69]]}
        shot = {"start": 0, "from": [10, 5], "to": [16, 5]}
        opening = {**game, "army": [[10], [10]], "made": [[30], [30]],
                   "first": {"tick": 1710, "shots": [shot, {**shot, "start": 1}], "arrived": [1650, 1600]}}
        first = map_fairness.contacts(maps, [game], [opening])[0]
        self.assertEqual((first["first_arrival"], first["first_shooter"], first["distance_to_hq"]), (1, None, [13, 27]))
        for change in ({"met": 1721}, {"made": [[30], [31]]}, {"army": [[10], [11]]}, {"first": {}}):
            with self.assertRaises(ValueError):
                map_fairness.contacts(maps, [game], [{**opening, **change}])
        with self.assertRaises(ValueError):
            map_fairness.contacts(maps + maps, [game], [opening])

    @patch.object(edge, "MAPS", 3)
    def test_search_order_and_control(self):
        maps = []
        for name, axes in (("a", "xy"), ("b", "yx"), ("c", "xx")):
            sites = [{"kind": "natural", "x": 15 if a == "x" else 0, "y": 15 if a == "y" else 0} for a in axes]
            maps.append({"map": {"name": name, "sites": sites, "starts": [{"x": 0, "y": 0}] * 2, "frames": [[0, 0, 0]] * 2}})
        write(self.out / "maps-whole.jsonl", maps)
        for arm, tune in edge.LOOK.items():
            for fac in ("hackers", "suits"):
                for preset in ("boom", "plain"):
                    path = self.out / f"look-{edge.slug(arm)}-{preset}-{fac}.jsonl"
                    delta = {"as it is": 10, "known": 3, "x first": 8, "y first": -8}[arm]
                    write(path, [{"map": m, "preset": "" if preset == "plain" else preset, "faction": fac, "tune": tune,
                                  "made": [[100 + sign * delta] * 8, [100] * 8]} for m, sign in zip("abc", [1, -1, 0])])
        result = edge.read_look(self.out)
        self.assertIn("8 of 8 cases", result)
        self.assertIn("2 of 2 non-tied maps", result)
        self.assertIn("0 of 4 cases (4 ties)", result)
        self.assertIn("+70.0%", result)
        write(path, edge.lines(path)[:-1])
        with self.assertRaisesRegex(ValueError, "one opening per map"):
            edge.read_look(self.out)

    @patch.object(edge, "MAPS", 2)
    def test_pair_comparison_uses_only_the_same_decided_pairs(self):
        for arm, strip in edge.PARTS.items():
            rows = []
            for m, k, before, after in [("a", 0, 0, 1), ("a", 1, 1, 0), ("b", 0, 0, -1), ("b", 1, -1, 1)]:
                for turn in (0, 1):
                    rows.append({"map": m + ("-without-" + strip if strip else ""), "k": k, "turn": turn,
                                 "faction": ["hackers", "suits"][k], "preset": "rush", "won": (after if strip else before) if turn else 0})
            path = self.out / f"won-{edge.slug(arm)}.0"
            write(path, rows)
        result = edge.read_parts(self.out)
        self.assertIn("whole: the same start won both in 2 of 3", result)
        self.assertIn("of 2 pairs decided in both versions, 1 went from same to split and 1 from split to same", result)
        write(path, rows[:-1] + [rows[0]])
        with self.assertRaisesRegex(ValueError, "repeated turn"):
            edge.read_parts(self.out)
