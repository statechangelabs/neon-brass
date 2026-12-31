"""Study boundaries, clustered uncertainty, grouping and import checks without running the game."""
import io
import json
from contextlib import redirect_stdout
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

    def test_collect_keeps_failed_game_tail_and_runs_later_matches(self):
        out = self.root / "collect"
        failed_id = "b3_2_mast_turtle__hs__s58132_at10"
        attempted = []

        def fake_play(job, _godot, sha):
            attempted.append(job["match_id"])
            if job["match_id"] == failed_id:
                log = Path(job["log_path"])
                log.parent.mkdir(parents=True, exist_ok=True)
                log.write_bytes(b"EARLY OUTPUT\n" + b"x" * full_matches.FAILURE_TAIL_BYTES + b"\nLAST GAME OUTPUT")
                raise RuntimeError(f"match failed: {job['match_id']} (failed)")
            trace, replay, _ = dataset.sources(job)
            trace.parent.mkdir(parents=True, exist_ok=True)
            replay.parent.mkdir(parents=True, exist_ok=True)
            trace.write_text('{"match_end":true}\n', encoding="utf-8")
            replay.write_text("{}\n", encoding="utf-8")
            return {"id": job["match_id"], "git_sha": sha, "verified": True}

        output = io.StringIO()
        with (patch.object(full_matches, "require_fixed_game_tree"),
              patch.object(full_matches, "find_godot", return_value="godot"),
              patch.object(full_matches, "play", side_effect=fake_play),
              patch.object(dataset, "recorded", return_value=True),
              redirect_stdout(output)):
            report = full_matches.collect(out, godot="godot")

        self.assertEqual(len(attempted), 24)
        self.assertEqual(report["expected"], 24)
        self.assertEqual(report["verified"], 23)
        self.assertEqual([f["id"] for f in report["failed"]], [failed_id])
        self.assertIn("RuntimeError: match failed", report["failed"][0]["error"])
        self.assertIn("23 of 24", output.getvalue())
        self.assertIn(failed_id, output.getvalue())
        self.assertTrue((out / "full-matches.zip").is_file())
        saved_plan = json.loads((out / "plan.json").read_text())
        self.assertEqual(saved_plan, {"git_sha": full_matches.GAME_SHA, "batch": full_matches.design()})
        self.assertEqual(saved_plan["git_sha"], "b9c80bf0f467d3293f8dd2e1e89fd40e0772a1d8")
        tail = (out / report["failed"][0]["output_tail"]).read_bytes()
        self.assertEqual(len(tail), full_matches.FAILURE_TAIL_BYTES)
        self.assertTrue(tail.endswith(b"LAST GAME OUTPUT"))
        self.assertNotIn(b"EARLY OUTPUT", tail)
        self.assertEqual(json.loads((out / "result.json").read_text()), report)
        with zipfile.ZipFile(out / "full-matches.zip") as bundle:
            names = set(bundle.namelist())
            self.assertIn("failures.json", names)
            self.assertIn(report["failed"][0]["output_tail"], names)
            self.assertNotIn(failed_id + ".zip", names)
            self.assertEqual(json.loads(bundle.read("failures.json"))["failed"], report["failed"])
            self.assertEqual(len([name for name in names if name.endswith(".zip")]), 23)
            self.assertIsNone(bundle.testzip())

    def test_complete_bundle_keeps_the_original_member_set(self):
        out = self.root / "complete-collect"

        def fake_play(job, _godot, sha):
            trace, replay, _ = dataset.sources(job)
            trace.parent.mkdir(parents=True, exist_ok=True)
            replay.parent.mkdir(parents=True, exist_ok=True)
            trace.write_text('{"match_end":true}\n', encoding="utf-8")
            replay.write_text("{}\n", encoding="utf-8")
            return {"id": job["match_id"], "git_sha": sha, "verified": True}

        with (patch.object(full_matches, "require_fixed_game_tree"),
              patch.object(full_matches, "find_godot", return_value="godot"),
              patch.object(full_matches, "play", side_effect=fake_play),
              patch.object(dataset, "recorded", return_value=True)):
            report = full_matches.collect(out, godot="godot")

        self.assertEqual((report["expected"], report["verified"], report["failed"]), (24, 24, []))
        with zipfile.ZipFile(out / "full-matches.zip") as bundle:
            self.assertEqual(set(bundle.namelist()), {"plan.json", *[j["match_id"] + ".zip"
                                                                    for j in run_batch.expand_jobs(full_matches.design(), out)]})
            self.assertIsNone(bundle.testzip())

    def test_file_limit_has_double_72000_tick_room_and_exact_reason(self):
        projected = ((full_matches.MEASURED_TRACE_BYTES * full_matches.CAP)
                     + full_matches.MEASURED_TRACE_TICKS - 1) // full_matches.MEASURED_TRACE_TICKS
        self.assertGreaterEqual(full_matches.FILE_LIMIT_BYTES, 2 * projected)
        scratch = self.root / "limit"
        scratch.mkdir()
        trace = scratch / "trace.jsonl"
        trace.write_bytes(b"x" * 8)
        failure = full_matches.file_limit_failure(scratch, 8)
        self.assertEqual(str(failure), "match file reached RLIMIT_FSIZE limit of 8 bytes: trace.jsonl")

    def test_collect_reports_a_file_that_reaches_the_limit(self):
        out = self.root / "limit-collect"
        limited_id = "b1_0_hard_easy__hs__s58110"

        def fake_play(job, _godot, sha):
            trace, replay, _ = dataset.sources(job)
            trace.parent.mkdir(parents=True, exist_ok=True)
            replay.parent.mkdir(parents=True, exist_ok=True)
            if job["match_id"] == limited_id:
                with trace.open("wb") as stream:
                    stream.truncate(full_matches.FILE_LIMIT_BYTES)
                raise ValueError("incomplete recording")
            trace.write_text('{"match_end":true}\n', encoding="utf-8")
            replay.write_text("{}\n", encoding="utf-8")
            return {"id": job["match_id"], "git_sha": sha, "verified": True}

        with (patch.object(full_matches, "require_fixed_game_tree"),
              patch.object(full_matches, "find_godot", return_value="godot"),
              patch.object(full_matches, "play", side_effect=fake_play),
              patch.object(dataset, "recorded", return_value=True)):
            report = full_matches.collect(out, godot="godot")

        self.assertEqual(report["verified"], 23)
        self.assertEqual(report["failed"][0]["id"], limited_id)
        self.assertEqual(report["failed"][0]["error"],
                         f"RuntimeError: match file reached RLIMIT_FSIZE limit of {full_matches.FILE_LIMIT_BYTES} bytes: {limited_id}.jsonl")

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

    def test_partial_counts_keep_the_original_four_match_groups(self):
        rows = [({("gun", 0): True}, 0), ({("gun", 0): False}, 1), ({("gun", 0): True}, 0)]
        counts = study.tally(rows, ["b1", "b1", "b2"], ["b1", "b2", "b3"])["gun"]
        self.assertEqual((counts["eligible"], counts["matches"], counts["blocks"]), (3, 3, 2))
        self.assertEqual((counts["followed"], counts["won"]), (2, 2))
        self.assertEqual(counts["followed_range"], [0.5, 1.0])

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
            with self.assertRaisesRegex(ValueError, "fixed study"):
                study.build(path, dataset.digest(path), self.root / "set")
            play.assert_not_called()

    def test_partial_bundle_builds_a_23_of_24_page(self):
        out = self.root / "partial-page"
        bundle_path = self.root / "partial.zip"
        spec = full_matches.design()
        jobs = run_batch.expand_jobs(spec, self.root / "jobs")
        failed_id = jobs[11]["match_id"]
        failure = {"id": failed_id,
                   "error": "RuntimeError: match file reached RLIMIT_FSIZE limit of 400000000 bytes: trace.jsonl",
                   "output_tail": f"failures/{failed_id}.log", "output_tail_bytes": 12,
                   "output_truncated": True}
        manifest = {"expected": 24, "verified": 23, "failed": [failure], "revision": full_matches.GAME_SHA}
        with zipfile.ZipFile(bundle_path, "w") as bundle:
            bundle.writestr("plan.json", json.dumps({"git_sha": full_matches.GAME_SHA, "batch": spec}))
            for job in jobs:
                if job["match_id"] != failed_id:
                    bundle.writestr(job["match_id"] + ".zip", b"verified shard")
            bundle.writestr("failures.json", json.dumps(manifest))
            bundle.writestr(failure["output_tail"], b"final output")

        recorded_ids = []

        def fake_record(_root, job, *_args):
            recorded_ids.append(job["match_id"])
            return {"id": job["match_id"], "map": job["config"]["map"], "winner": 0, "ticks": 1200,
                    "reason": "hq", "map_seed": job.get("map_seed"), "starts": job.get("starts"),
                    "hash": "abc", "decisions": 2, "orders": 2, "by_seat": [1, 1], "failed": 0,
                    "repair": None, "returns": [1.0, -1.0], "sources": {}, "products": {}}

        with (patch.object(dataset, "find_godot", return_value="godot"),
              patch.object(dataset, "recorded", return_value=True),
              patch.object(dataset, "record", side_effect=fake_record),
              patch.object(dataset, "export_formats", return_value={}),
              patch.object(study, "inspect_game", side_effect=lambda _trace, g: ({}, g["winner"])),
              patch.object(study, "read_jsonl", return_value=[])):
            report = study.build(bundle_path, dataset.digest(bundle_path), out)

        self.assertEqual(len(recorded_ids), 23)
        self.assertNotIn(failed_id, recorded_ids)
        page = (out / "index.html").read_text()
        self.assertIn("23 of 24 planned matches", page)
        self.assertIn("scripted bots that pay nothing for thinking", page)
        self.assertIn("a match output file reached its size limit", page)
        self.assertIn(failed_id, page)
        self.assertEqual(report["verified"], 23)
        self.assertEqual(report["expected_matches"], 24)

    def test_shard_must_match_plan(self):
        jobs = run_batch.expand_jobs(full_matches.design(), self.root)
        job = next(j for j in jobs if j["match_id"] == "b1_2_boom_timing__hs__s58112_at01")
        sha = "a" * 40
        rows = make_trace(match_id=job["match_id"])
        config = json.loads(json.dumps(job["config"]))
        config["map"] = {"name": "gen4-2-medium-basin-58112",
                         "gen": {"version": 4, "seed": job["map_seed"], "size": "medium", "character": "basin"}}
        rows[0].update(git_sha=sha, config=config)
        rows[-1].update(final_hash_hex="abc", end_reason="hq")
        replay = dict(config=config, ticks=rows[-1]["ticks"], final_hash_hex="abc")
        receipt = dict(id=job["match_id"], git_sha=sha, winner=rows[-1]["winner"], ticks=rows[-1]["ticks"],
                       hash="abc", reason="hq", map_seed=job.get("map_seed"), starts=job.get("starts"), verified=True)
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
