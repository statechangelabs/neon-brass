"""Dataset expansion, exclusion and failure recovery with no model server."""
import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from helpers import make_trace, write_rows
import dataset
import run_batch
from common import eval_seed_range, read_jsonl


def recipe():
    return {"players": [{"faction": "hackers", "controller": {"type": "scripted", "level": "hard"}},
                        {"faction": "suits", "controller": {"type": "scripted", "level": "normal"}}],
            "series": [{"map": "district_two", "matches": 2}], "max_ticks": 500, "seed": 17}


class DatasetTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name) / "games"
        self.plan = recipe()
        self.played, self.linked = [], []

    def test_batch_owns_pairing_and_seeds(self):
        self.plan["series"].append({"fresh_maps": True, "matches": 4})
        batch, _ = dataset.plan(self.plan, set())
        jobs = run_batch.expand_jobs(batch, self.root)
        self.assertEqual(len(jobs), 6)
        self.assertEqual([j.get("map_seed") for j in jobs], [None, None, 19, 19, 20, 20])
        self.assertEqual([j["starts"] for j in jobs[-2:]], [[0, 1], [1, 0]])
        self.assertTrue(all(jobs[0]["config"]["players"][i]["controller"]["record_prompt"] for i in range(2)))
        self.plan["series"][-1]["matches"] = 3
        with self.assertRaisesRegex(ValueError, "even"):
            dataset.plan(self.plan, set())

    def test_hosted_named_opt_in(self):
        ctl = self.plan["players"][0]["controller"]
        ctl.update(type="remote_api", provider="example", model="test")
        for names in [set(), {"example/wrong"}, {"*"}]:
            with self.assertRaisesRegex(ValueError, "allow-hosted"):
                dataset.plan(self.plan, names)
        dataset.plan(self.plan, {"example/test"})
        ctl.update(type="llm", backend="openai_compat", base_url="https://external.example/v1")
        with self.assertRaisesRegex(ValueError, "loopback"):
            dataset.plan(self.plan, set())
        ctl.update(base_url="http://127.0.0.1:8080/v1")
        dataset.plan(self.plan, set())
        ctl["omniscient"] = True
        with self.assertRaisesRegex(ValueError, "fogged"):
            dataset.plan(self.plan, set())

    def test_held_out(self):
        self.plan["seed"] = eval_seed_range()[0]-1
        batch, excluded = dataset.plan(self.plan, set())
        self.assertEqual(len(excluded), 1)
        self.assertEqual(len(run_batch.expand_jobs(batch, self.root)), 1)

    def _play(self, argv, *, resume_if):
        batch = json.loads(Path(argv[0]).read_text())
        for job in run_batch.expand_jobs(batch, self.root / dataset.PRIVATE / "games"):
            if resume_if(job):
                continue
            self.played.append(job["match_id"])
            trace, replay, _ = dataset.sources(job)
            rows = make_trace(match_id=job["match_id"])
            rows[0].update(git_sha="test", seed=job["seed"], ruleset="v2", config=job["config"],
                           controllers=[p["controller"] for p in job["config"]["players"]])
            for d in rows[1:-1]:
                d["controller"] = "scripted"
            rows[1].update(commands=[{"tool": "wait", "ticks": 10}], results=[{"ok": True}])
            rows[-1].update(final_hash_hex="abc", end_reason="hq")
            write_rows(trace, rows)
            dataset.save(replay, {"config": job["config"], "final_hash_hex": "abc"})
        return 0

    def _world(self, replay, out, *args):
        self.linked.append(replay.name)
        cfg = json.loads(replay.read_text())["config"]
        rows = list(read_jsonl(cfg["trace_path"]))
        events = [dict(type="world_start", tick=0, world_v=1, seed=cfg["seed"], match_id=cfg["match_id"])]
        for d in rows[1:-1]:
            events.append(dict(type="state", tick=d["tick"], entities=[]))
            for cmd in d["commands"]:
                if cmd["tool"] not in ("note", "wait"):
                    events.append(dict(type="action", tick=d["apply_tick"], n=len(events), ok=True, seat=d["player"], cmd=cmd))
        events.append(dict(type="world_end", tick=rows[-1]["ticks"], final_hash_hex="abc", ok=True, first_divergence=-1))
        return [dict(e, scope="world") for e in events]

    def _build(self):
        with patch.object(dataset, "git_sha", return_value="test"), patch.object(dataset, "find_godot", return_value="fake"), \
                patch.object(run_batch, "main", side_effect=self._play), \
                patch.object(dataset.training_record, "play_again", side_effect=self._world), \
                patch.object(dataset.training_record, "orders",
                             side_effect=lambda decs, _world, _godot=None: dataset.training_record.commands(decs)):
            return dataset.build(self.plan, self.root)

    def test_resume_and_output_boundaries(self):
        original = dataset.record
        calls = []
        def interrupted(*args):
            calls.append(1)
            if len(calls) == 2:
                raise KeyboardInterrupt
            return original(*args)
        with patch.object(dataset, "record", side_effect=interrupted), self.assertRaises(KeyboardInterrupt):
            self._build()
        self.assertIn("in progress", (self.root / "index.html").read_text())
        summary = self._build()
        self.assertEqual((summary["verified"], summary["decisions"], summary["wins"]), (2, 12, [2, 0]))
        self.assertEqual(self._build(), summary)
        self.assertEqual((len(self.played), len(self.linked)), (2, 2))
        outputs = self.root / "training"
        for fmt in dataset.FORMATS:
            self.assertTrue((outputs / f"{fmt}.jsonl").exists())
        for f in (outputs / "atif").glob("*"):
            self.assertNotIn('"scope":"world"', f.read_text())
        self.assertEqual(len(list((self.root / dataset.PRIVATE / "outcomes").glob("*"))), 2)
        (outputs / "sft.jsonl").write_text("partial")
        self._build()
        self.assertEqual(len(list(read_jsonl(outputs / "sft.jsonl"))), 12)
        self.assertEqual(len(list(read_jsonl(outputs / "actions-sft.jsonl"))), 10)
        self.assertEqual(summary["formats"]["grpo"]["distinct_returns"], 0)
        self.assertEqual((len(self.played), len(self.linked)), (2, 2))
        self.plan["max_ticks"] += 1
        with self.assertRaisesRegex(ValueError, "changed"):
            self._build()

    def test_missing_replay_and_changed_source(self):
        self._build()
        job = run_batch.expand_jobs(dataset.plan(self.plan, set())[0], self.root / dataset.PRIVATE / "games")[0]
        trace, replay, _ = dataset.sources(job)
        replay.write_text('{"config":')
        self.assertFalse(dataset.recorded(job, "test"))
        with self.assertRaisesRegex(ValueError, "changed"):
            self._build()
