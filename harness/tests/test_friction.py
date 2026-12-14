"""Friction in the harness (issue #59, docs/friction.md): batches at each level, win rates per level, export tags."""
import json
import tempfile
import unittest
from pathlib import Path

from helpers import make_trace, write_rows

import halo_export
import run_batch

PAIRING = {"name": "hn", "p0": {"type": "scripted", "level": "hard"}, "p1": {"type": "scripted"}}


def batch(**kw):
    b = {"pairings": [PAIRING], "seeds": [1, 2], "factions": [["hackers", "suits"]], "base_config": {"ruleset": "v2"}}
    b.update(kw)
    return b


def result(mid, level, winner, ticks=1200, in_summary=True, job_level=True):
    s = {"winner": winner, "ticks": ticks, "players": [{}, {}]}
    if in_summary and level != "off":
        s["friction"] = level
    r = {"match_id": mid, "pairing": "hn", "factions": ["hackers", "suits"], "labels": ["scripted:hard", "scripted:normal"],
         "status": "ok", "summary": s}
    if job_level:
        r["friction"] = level
    return r


class FrictionBatchTest(unittest.TestCase):
    def test_levels_expand_every_pairing(self):
        jobs = run_batch.expand_jobs(batch(friction_levels=["off", "low", "medium", "high"]), Path("/tmp/x"))
        self.assertEqual(len(jobs), 4 * 2)
        self.assertEqual(len({j["match_id"] for j in jobs}), len(jobs))
        by = {}
        for j in jobs:
            by.setdefault(j["friction"], []).append(j)
            self.assertIn(f"__{j['friction']}__", j["match_id"])
        self.assertEqual(sorted(by), ["high", "low", "medium", "off"])
        self.assertNotIn("friction", by["off"][0]["config"])          # off = no key, exactly as a plain config
        self.assertEqual(by["high"][0]["config"]["friction"], "high")
        self.assertEqual(by["high"][0]["config"]["ruleset"], "v2")
        self.assertEqual([j["seed"] for j in by["low"]], [1, 2])

    def test_without_levels_jobs_are_unchanged(self):
        jobs = run_batch.expand_jobs(batch(), Path("/tmp/x"))
        self.assertEqual([j["match_id"] for j in jobs], ["hn__hs__s1", "hn__hs__s2"])
        self.assertTrue(all("friction" not in j and "friction" not in j["config"] for j in jobs))

    def test_custom_level(self):
        custom = {"level": "low", "order_latency": {"chance_pct": 90}}
        self.assertEqual(run_batch.friction_label(custom), "custom")
        self.assertEqual(run_batch.friction_label({"level": "medium"}), "medium")
        jobs = run_batch.expand_jobs(batch(friction_levels=[custom]), Path("/tmp/x"))
        self.assertEqual(jobs[0]["friction"], "custom")
        self.assertEqual(jobs[0]["config"]["friction"], custom)

    def test_win_rates_per_level(self):
        res = [result("a", "off", 0), result("b", "off", 0), result("c", "high", 1), result("d", "high", 2, ticks=2400),
               result("e", "high", 0), dict(result("f", "low", 0), status="failed")]
        st = run_batch.aggregate(res)
        bf = st["by_friction"]
        self.assertEqual(list(bf), ["off", "high"])                    # level order; failed matches left out
        self.assertEqual(bf["off"]["matches"], 2)
        self.assertEqual(bf["off"]["by_controller"]["scripted:hard"]["win_rate"], 1.0)
        h = bf["high"]
        self.assertEqual((h["matches"], h["draws"], h["p0_wins"]), (3, 1, 1))
        self.assertAlmostEqual(h["p0_win_rate"], 0.3333)
        self.assertEqual(h["by_controller"]["scripted:normal"], {"matches": 3, "wins": 1, "losses": 1, "draws": 1, "win_rate": 0.3333})
        self.assertAlmostEqual(h["avg_minutes"], round((1200 + 2400 + 1200) / 3 / 1200, 2))
        txt = run_batch.format_stats(st)
        self.assertIn("friction high", txt)
        self.assertIn("scripted:hard 33.3%", txt)

    def test_level_from_summary_only(self):
        # a batch without friction_levels whose base_config sets friction: the runner's summary names the level
        st = run_batch.aggregate([result("a", "medium", 0, job_level=False), result("b", "medium", 1, job_level=False)])
        self.assertEqual(list(st["by_friction"]), ["medium"])

    def test_no_friction_keeps_stats_shape(self):
        res = [result("a", "off", 0, job_level=False), result("b", "off", 1, job_level=False)]
        self.assertNotIn("by_friction", run_batch.aggregate(res))

    def test_cli_flag(self):
        tmp = Path(tempfile.mkdtemp())
        bf = tmp / "b.json"
        bf.write_text(json.dumps(batch(batch_id="fr")))
        self.assertEqual(run_batch.main([str(bf), "--out", str(tmp), "--dry-run", "--friction-levels", "off,high"]), 0)
        cfgs = sorted((tmp / "fr" / "configs").glob("*.json"))
        self.assertEqual(len(cfgs), 4)
        self.assertEqual(sorted(json.loads(c.read_text()).get("friction", "off") for c in cfgs), ["high", "high", "off", "off"])

    def test_batch_file(self):
        b = json.loads((Path(run_batch.__file__).parent / "batches" / "friction_v2.json").read_text())
        self.assertEqual(b["friction_levels"], ["off", "low", "medium", "high"])
        self.assertEqual(b["base_config"]["ruleset"], "v2")
        jobs = run_batch.expand_jobs(b, Path("/tmp/x"))
        self.assertEqual({j["friction"] for j in jobs}, {"off", "low", "medium", "high"})


def trace(level=None, match_id="m1", start_key=True):
    rows = make_trace(match_id=match_id)
    rows[0]["ruleset"] = "v2"
    rows[0]["config"]["ruleset"] = "v2"
    if level:
        rows[0]["config"]["friction"] = level
        if start_key:
            rows[0]["friction"] = {"level": level, "order_latency": {"chance_pct": 50, "min_ticks": 20, "max_ticks": 100}}
    return rows


class FrictionExportTest(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())

    def export(self, traces, extra=()):
        d = self.tmp / "tr"
        for i, rows in enumerate(traces):
            write_rows(d / f"m{i}.jsonl", rows)
        out = self.tmp / "out.jsonl"
        args = halo_export.make_parser().parse_args([str(d), "--out", str(out), "--format", "neutral"] + list(extra))
        info = halo_export.export([str(d)], args)
        return info, [json.loads(x) for x in out.read_text().splitlines()]

    def test_trace_friction(self):
        self.assertEqual(halo_export.trace_friction({}), "off")
        self.assertEqual(halo_export.trace_friction({"friction": {"level": "custom"}}), "custom")
        self.assertEqual(halo_export.trace_friction({"config": {"friction": "low"}}), "low")
        self.assertEqual(halo_export.trace_friction({"config": {"friction": {"level": "high"}}}), "high")

    def test_rows_tagged_only_with_friction(self):
        info, rows = self.export([trace("high")])
        self.assertTrue(rows and all(r["metadata"]["friction"] == "high" for r in rows))
        self.assertEqual(info["friction"], ["high"])
        info, rows = self.export([trace()])
        self.assertTrue(rows and all("friction" not in r["metadata"] for r in rows))
        self.assertNotIn("friction", info)
        info, rows = self.export([trace("low", start_key=False)])
        self.assertEqual({r["metadata"]["friction"] for r in rows}, {"low"})

    def test_never_mixes_levels_unknowingly(self):
        both = [trace("high", "a"), trace(None, "b")]
        with self.assertRaises(SystemExit):
            self.export(both)
        info, rows = self.export(both, ["--friction", "off"])
        self.assertEqual((info["matches"], info["other_friction_matches"]), (1, 1))
        self.assertTrue(all("friction" not in r["metadata"] for r in rows))
        info, rows = self.export(both, ["--friction", "high"])
        self.assertEqual({r["metadata"]["friction"] for r in rows}, {"high"})
        info, rows = self.export(both, ["--friction", "any"])
        self.assertEqual(info["matches"], 2)
        self.assertEqual(info["friction"], ["high", "off"])


if __name__ == "__main__":
    unittest.main()
