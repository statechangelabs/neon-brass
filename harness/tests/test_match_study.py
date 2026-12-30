"""Study boundaries, clustered uncertainty, grouping and import checks without running the game."""
import io
import json
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest.mock import patch

from helpers import make_trace
import dataset
import full_matches
import halo_smoke
import match_study as study
import run_batch


class StudyTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.turns, self.orders, self.world = [], [], []

    def order(self, tick, cmd, obs, facts=(), seat=0, ok=True, others=()):
        d = str(len(self.orders))
        self.turns.append(dict(id=d, rec=dict(commands=[cmd, *others], obs=obs)))
        self.orders.append(dict(decision=d, tick=tick, seat=seat, cmd=cmd, ok=ok, facts=facts))

    def observations(self):
        return study.consequences(self.turns, self.orders, self.world)

    def test_schedule(self):
        jobs = run_batch.expand_jobs(full_matches.design(), self.root)
        self.assertEqual(len(jobs), 24)
        self.assertEqual(len({j["match_id"] for j in jobs}), 24)
        self.assertEqual(len({j["map_seed"] for j in jobs if "map_seed" in j}), 6)
        for i in range(0, 24, 4):
            a, b, c, d = jobs[i:i+4]
            self.assertEqual(a["config"]["map"], b["config"]["map"])
            self.assertEqual(a["config"]["players"][0]["controller"], b["config"]["players"][1]["controller"])
            self.assertEqual(c["map_seed"], d["map_seed"])
            self.assertEqual((c["starts"], d["starts"]), ([0, 1], [1, 0]))
            for j in (a, b, c, d):
                self.assertEqual(j["config"]["max_ticks"], 72000)
                for p in j["config"]["players"]:
                    self.assertEqual(p["controller"]["type"], "scripted")
                    self.assertTrue(p["controller"]["record_prompt"]["native_tools"])

    def test_only_new_nonhome_depot_and_its_deposits(self):
        cmd = dict(tool="build", building="depot", x=5, y=7)
        obs = dict(available=dict(expansions=[dict(x=7, y=5, kind="natural")]))
        facts = [dict(what="site_placed", entity=4), dict(what="banked_here", at=4, brass=3)]
        self.order(100, cmd, obs, facts, ok=False)
        self.order(200, cmd, obs, [dict(what="resumed", entity=4)])
        self.order(300, cmd, dict(available=dict(expansions=[dict(x=5, y=7, kind="home")])), facts)
        self.order(3600, cmd, obs, facts)
        self.assertEqual(self.observations(), {})
        self.order(3599, cmd, obs, facts)
        self.order(3580, cmd, obs, [facts[0], dict(what="banked_here", at=9, brass=3)], seat=1)
        self.assertEqual(self.observations(), {("expand", 0): True, ("expand", 1): False})

    def test_mast_followup_needs_same_mast_and_side(self):
        cmd = dict(tool="attack_move", x=2, y=3)
        obs = dict(masts=[dict(owner="enemy", x=2, y=6, id=50)])
        self.order(10, cmd, obs)
        self.order(20, cmd, obs)
        for when, mast, owner in [(10, 50, 0), (20, 51, 0), (20, 50, 1), (1211, 50, 0)]:
            self.world.append(dict(type="event", event="mast_capture", to=mast, tick=when, owner=owner))
        self.assertFalse(self.observations()["mast", 0])
        self.world.append(dict(type="event", event="mast_capture", to=50, tick=1210, owner=0))
        self.assertTrue(self.observations()["mast", 0])

    def test_gun_identity_and_wait_only(self):
        self.order(1, dict(tool="build", building="turret"), {}, [dict(what="site_placed", entity=5)])
        self.world.append(dict(type="shots", tick=4, pairs=[[5, 8, 1, 0], [6, 8, 1, 20]]))
        wait = dict(tool="wait")
        obs = dict(visible_enemies=[{"id": 3}])
        self.order(2, wait, obs, others=[dict(tool="train")])
        self.order(3, wait, {})
        self.assertEqual(self.observations(), {("gun", 0): False})
        self.order(5, wait, obs)
        self.world.append(dict(type="shots", tick=8, pairs=[[5, 8, 1, 40]]))
        self.world.append(dict(type="event", event="death", kind="building", owner=0, tick=6))
        self.assertEqual(self.observations(), {("gun", 0): True, ("wait", 0): False})
        self.world.append(dict(type="event", event="death", kind="unit", owner=0, tick=605))
        self.assertTrue(self.observations()["wait", 0])

    def test_block_resampling_and_missing_denominators(self):
        self.assertIsNone(study.interval([(0, 0)] * 6))
        self.assertIsNone(study.interval([(1, 1), (2, 2)]))
        self.assertEqual(study.interval([(0, 1), (8, 8)]), [0, 1])
        rows = [({("gun", 0): True}, 1)] * 4 + [({("gun", 0): False}, 0)] * 4
        combined = study.tally(rows)
        self.assertEqual(combined["gun"]["eligible"], 8)
        self.assertEqual(combined["gun"]["followed_range"], [0, 1])
        self.assertEqual(combined["mast"]["eligible"], 0)

    def test_ranking_requires_different_actions_and_returns(self):
        def reply(plan, tool):
            return [dict(content=plan, tool_calls=[dict(function=dict(name=tool, arguments={}))])]
        games = [dict(id=i, winner=i%2, returns=[i, -i]) for i in range(4)]
        g = dict(metadata=dict(match_ids=[0, 1, 2, 3]), rewards=[1, 1, 0, 1],
                 completions=[reply("a", "wait"), reply("b", "wait"), reply("b", "wait"), reply("a", "move")])
        rows = study.milestones(games, [g])
        self.assertEqual([r["repeated"] for r in rows], [0, 1, 1, 1])
        self.assertEqual([r["different_returns"] for r in rows], [0, 0, 1, 1])
        self.assertEqual([r["both"] for r in rows], [0, 0, 0, 1])

    def test_archive_rejects_wrong_digest_and_does_not_run_games(self):
        path = self.root / "bundle.zip"
        with zipfile.ZipFile(path, "w") as z:
            z.writestr("plan.json", "{}")
        with patch.object(run_batch, "main") as play:
            with self.assertRaisesRegex(ValueError, "checksum"):
                study.build(path, "0"*64, self.root / "set")
            with self.assertRaisesRegex(ValueError, "archive member"):
                study.build(path, dataset.digest(path), self.root / "set")
            play.assert_not_called()

    def test_shard_must_match_plan(self):
        job, = run_batch.expand_jobs(full_matches.design(True), self.root)
        sha = "a" * 40
        rows = make_trace(match_id=job["match_id"])
        rows[0].update(git_sha=sha, config=job["config"])
        rows[-1].update(final_hash_hex="abc", end_reason="hq")
        replay = dict(config=job["config"], ticks=rows[-1]["ticks"], final_hash_hex="abc")
        receipt = dict(id=job["match_id"], git_sha=sha, winner=rows[-1]["winner"], ticks=rows[-1]["ticks"],
                       hash="abc", reason="hq", verified=True)
        def restore():
            data = io.BytesIO()
            with zipfile.ZipFile(data, "w") as z:
                z.writestr("receipt.json", json.dumps(receipt))
                z.writestr("trace.jsonl", "\n".join(map(json.dumps, rows)))
                z.writestr("replay.json", json.dumps(replay))
            bundle = unittest.mock.Mock()
            bundle.read.return_value = data.getvalue()
            study.Study(bundle, sha, True).restore(job)
        receipt["verified"] = False
        with self.assertRaisesRegex(ValueError, "mismatch"):
            restore()
        self.assertFalse(dataset.sources(job)[0].exists())
        receipt["verified"] = True
        restore()
        self.assertTrue(dataset.sources(job)[0].exists())

    def test_qwen_config_keeps_the_literal_newline_in_yaml(self):
        snippet = halo_smoke.snippet(self.root / "a: b.jsonl", 8192)
        self.assertIn('assistant_message_template: "<|im_start|>assistant\\n"', snippet)
        self.assertIn("max_length: 8192", snippet)


if __name__ == "__main__":
    unittest.main()
