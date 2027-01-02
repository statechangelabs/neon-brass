"""Synthetic, reversible effects on the same ground. No games or held-out seeds."""
import json
import tempfile
import unittest
from collections import Counter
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
        for change in ({"shots": []}, {"tick": 1720}, {"arrived": [1500, 1800]}, {"arrived": [-2, 1600]}):
            with self.assertRaises(ValueError):
                map_fairness.contacts(maps, [game], [dict(opening, first={**opening["first"], **change})])
        # Matching an equally truncated history in the original must not pass.
        with self.assertRaisesRegex(ValueError, "different made"):
            map_fairness.contacts(maps, [dict(game, made=[[], []])], [dict(opening, made=[[], []])])
        with self.assertRaises(ValueError):
            map_fairness.contacts(maps + maps, [game], [opening])

    def test_december_contacts_keep_groups_distinct_and_swap_seats(self):
        source = self.out / "original"
        source.mkdir()
        for group in ("even", "loose"):
            # Same names in both groups, different ground and opposite winners.
            maps = [{"map": {"name": str(i), "starts": [{"x": 0, "y": 0}, {"x": 40, "y": 0}],
                             "base": group}} for i in range(20)]
            for path in (source, self.out):
                write(path / f"{group}.jsonl", maps)
            games, openings = [], []
            for i in [2, 3, 6, 7, 10, 11, 14, 15, 18, 19]:
                for k in range(2):
                    for turn in range(2):
                        row = dict(map=str(i), k=k, turn=turn, starts=2, preset="timing" if i % 2 == 0 else "rush",
                                   faction=("hackers", "suits")[(k + i // 4) % 2], met=1750, made=[[5], [5]], army=[[1], [1]])
                        games.append(dict(row, won=k if group == "even" else 1 - k))
                        times = [1500, 1510] if k == 0 else [1510, 1500]
                        shot = {"start": k, "from": [10, 0], "to": [14, 0]}
                        openings.append(dict(row, first=dict(tick=1749, arrived=times, shots=[shot])))
            if group == "loose":
                openings[0]["first"]["arrived"] = [-1, 1500]
                openings[1]["first"]["arrived"] = [1500, 1500]
                games[0]["won"] = -1
            write(source / f"won_{group}", games)
            write(self.out / f"contact-{group}.4", openings[::-1])
        rows = map_fairness.december_contacts(source, self.out)
        self.assertEqual(len(rows), 80)
        self.assertTrue(all(r["first_decision"] == r["k"] for r in rows))
        report = map_fairness.contact_summary(rows)
        self.assertIn("78 clear leads, 1 tied, 1 one side only", report)
        self.assertIn("first_decision 40/79, first_arrival 40/78, only_arrival 0/0", report)
        self.assertIn("first_arrival in 39 sweeps: winner first twice 20, loser first twice 19", report)
        write(self.out / "contact-loose.4", openings[:-1])
        with self.assertRaisesRegex(ValueError, "40 reproduced"):
            map_fairness.december_contacts(source, self.out)
        write(self.out / "loose.jsonl", map_fairness.load_lines(str(source / "even.jsonl")))
        with self.assertRaisesRegex(ValueError, "maps differ"):
            map_fairness.december_contacts(source, self.out)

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

    def test_terrain_threshold_and_interval(self):
        self.assertGreater(edge.tail(25, 39), .05)
        self.assertLess(edge.tail(26, 39), .05)
        self.assertLess(edge.tail(25, 38), .05)
        lo, hi = edge.interval(25, 39)
        self.assertAlmostEqual(lo, .471795, places=6)
        self.assertAlmostEqual(hi, .787963, places=6)
        self.assertEqual(edge.interval(0, 0), (0, 1))
        self.assertEqual(edge.interval(0, 5)[0], 0)
        self.assertEqual(edge.interval(5, 5)[1], 1)

    def test_mirror_keeps_every_pair_and_rejects_a_changed_yield(self):
        for m, hand in zip(edge.control_maps("mirror"), edge.control_maps("hand")):
            self.assertEqual(m["tiles"], ["." * hand["width"]] * hand["height"])
            self.assertNotIn("gen", hand)
            self.assertEqual(m["gen"]["control"], hand["name"])
            for key in ("starts", "sites", "resources", "masts"):
                self.assertEqual(m[key], hand[key])
                change = dict(m[key][0], x=m[key][0]["x"] + 1)
                with self.assertRaisesRegex(ValueError, key):
                    edge.check_mirror({**m, key: [change] + m[key][1:]})
            m["resources"][1]["yield_pct"] = 1
            with self.assertRaisesRegex(ValueError, "resources"):
                edge.check_mirror(m)

    def test_timing_uses_seat_for_ticks_and_start_for_wins_and_brass(self):
        base = dict(map="mirror-district_two", k=0, preset="rush", faction="suits",
                    turn=1, made=[[25], [10]], army=[[20], [20]])
        games = [dict(base, seed=i, first_ready=[gap, 0], won=int(i < 2))
                 for i, gap in enumerate([10, 20, 30, 31])]
        games += [dict(base, seed=4, first_ready=[3, 3], won=1, hash="same"),
                  dict(base, seed=5, first_ready=[1, 2], won=-1)]
        text = edge.timing_report(games)
        self.assertIn("Earlier wins 2/4", text)
        self.assertIn("1-10 ticks: 0/1, mean brass lead at minute one +15.00", text)
        self.assertIn("31-59 ticks: 1/1", text)
        self.assertIn("early_seat: 1 2/4", text)
        self.assertIn("early_start: 0 2/4", text)
        aligned = [dict(g, drawn=g["first_ready"], first_ready=[min(g["first_ready"])] * 2) for g in games]
        aligned[2]["won"] = 1
        report = edge.compare_timing(games, aligned[::-1])
        self.assertIn("lost a win 1, gained a win 0", report)
        self.assertIn("Excluded 1 equal openings and 1 other seeds with draws", report)
        with self.assertRaisesRegex(ValueError, "unique seeds"):
            edge.compare_timing(games, aligned[:-1])
        aligned[4]["hash"] = "changed"
        with self.assertRaisesRegex(ValueError, "changed hash"):
            edge.compare_timing(games, aligned)

    @patch.object(edge, "ROUNDS", 1)
    def test_aligned_restores_the_original_second_decision_and_checks_draws(self):
        for arm in ("mirror", "aligned"):
            maps = edge.lines(edge.prepare_control(self.out, arm))
            games = []
            for i, m in enumerate(maps):
                for turn in (0, 1):
                    row = dict(map=m["name"], k=0, turn=turn, seed=24000 + len(games),
                               preset=("rush", "timing")[i % 2], faction=("hackers", "suits")[i // 2],
                               level="hard", every=60, stagger=60, cap=18000, first_ready=[8, 16],
                               starts=2, teams=False, ticks=1700, reason="hq", won=turn)
                    if arm == "aligned":
                        row.update(drawn=[8, 16], first_ready=[8, 8], second_ready=[69, 77], won=1-turn)
                    games.append(row)
            path = self.out / f"won-{arm}.0"
            write(path, games)
        self.assertIn("lost a win 6, gained a win 0", edge.read_control(self.out, "aligned", self.out))
        for change in (dict(first_ready=[8, 16]), dict(second_ready=[69, 69])):
            write(path, [dict(games[0], **change), *games[1:]])
            with self.assertRaisesRegex(ValueError, "changed later schedule"):
                edge.read_control(self.out, "aligned", self.out)
        write(path, [dict(games[0], drawn=[16, 8], second_ready=[77, 69]), *games[1:]])
        with self.assertRaisesRegex(ValueError, "unmatched games"):
            edge.read_control(self.out, "aligned", self.out)

    def test_control_plan_and_both_directions(self):
        for arm in edge.CONTROLS:
            maps = edge.lines(edge.prepare_control(self.out, arm))
            results = []
            for k in range(36):
                for i, m in enumerate(maps):
                    for turn in (0, 1):
                        results.append(dict(map=m["name"], k=k, turn=turn, seed=24000 + len(results),
                                            preset=("rush", "timing")[(i + k // 2) % 2],
                                            faction=("hackers", "suits")[(k + i // 2) % 2],
                                            level="hard", every=60, stagger=60, cap=18000,
                                            first_ready=[0, 8], starts=2, teams=False, ticks=5100, reason="hq",
                                            won=0 if len(results) < 130 else turn))
            self.assertEqual(set(Counter((r["map"], r["preset"], r["faction"]) for r in results).values()), {18})
            path = self.out / f"won-{arm}.0"
            write(path, results)
            report = edge.read_control(self.out, arm)
            self.assertIn("65 of 108", report)
            self.assertIn("at most 43 or at least 65", report)
            self.assertIn("seat 0 won 151/216", report)
            self.assertIn("Earlier seat won 151/216", report)
            for r in results:
                r["won"] ^= r["turn"]
            write(path, results)
            self.assertIn("43 of 108", edge.read_control(self.out, arm))
            results[0]["won"] = -1
            write(path, results)
            self.assertIn("43 of 107", edge.read_control(self.out, arm))
            for last in ([], [results[0]], [dict(results[-1], seed=24000)], [dict(results[-1], cap=300)]):
                write(path, results[:-1] + last)
                with self.assertRaises(ValueError):
                    edge.read_control(self.out, arm)
            write(self.out / f"maps-{arm}.jsonl", maps[::-1])
            with self.assertRaisesRegex(ValueError, "changed control"):
                edge.prepare_control(self.out, arm)
