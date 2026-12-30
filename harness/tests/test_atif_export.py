"""Cross-row ATIF invariants and the seat/world boundary. No network or installed SDK needed."""
import json
import tempfile
import unittest
from pathlib import Path

from helpers import decision, make_trace, write_rows
import atif_export as atif
from common import read_jsonl
import training_record as tr


def fields(obj):
    return obj["extensions"][atif.NAMESPACE]


class AtifTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.trace = self.root / "m.jsonl"
        self.out = self.root / "m.atif.ndjson"
        self.post = self.root / "m.world.atif.ndjson"
        self.rows = make_trace()
        self.rows[-1]["final_hash_hex"] = "00000000feed1234"
        self.rows[0]["config"]["private"] = "DO NOT EXPORT CONFIG"
        for d in self.rows[1:4]:
            d["prompt_meta"].update(system_prompt="Commander", user_prompt="Only my map")
            d["raw"] = {"content": "My answer", "tool_calls_raw": [{"name": "train", "arguments": {"building": "hq"}}],
                        "repairs": ["hq to 1"], "repair_version": 2}

    def emit(self, **kw):
        write_rows(self.trace, self.rows)
        atif.export(self.trace, self.out, **kw)
        return list(read_jsonl(self.out))

    def check_document(self, doc):
        self.assertEqual(doc[0]["meta"]["schema_version"], "ATIF-v2.0")
        self.assertEqual(doc[0]["meta"]["document_type"], "trajectories")
        steps, sessions, actions = {}, set(), set()
        for row in doc[1:]:
            self.assertIn(row["type"], ("session", "trajectory", "step", "extension"))
            if row["type"] == "session":
                sessions.add(row["session_id"])
            self.assertIn(row["session_id"], sessions)
            tid = row.get("trajectory_id")
            if row["type"] == "trajectory":
                self.assertNotIn(tid, steps)
                steps[tid] = []
            if row["type"] == "step":
                st = row["step"]
                steps[tid].append(st["step_id"])
                self.assertEqual(st["step_id"], len(steps[tid]))
                self.assertEqual([p["action_id"] for p in st["content"] if p["type"] == "action"],
                                 [a["action_id"] for a in st.get("actions", [])])
                for a in st.get("actions", []):
                    self.assertNotIn((tid, a["action_id"]), actions)
                    actions.add((tid, a["action_id"]))
        for r in doc[0]["meta"].get("manifest", {}).get("trajectories", []):
            self.assertEqual(len(steps[r["trajectory_id"]]), r["trajectory"]["step_count"])

    def test_exact_words_commands_and_absent_data(self):
        self.rows[3].pop("raw")
        self.rows[3].update(timed_out=True, commands=[], results=[])
        self.rows[4].pop("obs")
        tr.beside(self.trace, "world").write_text("invalid world")
        doc = self.emit()
        self.check_document(doc)
        self.assertNotIn("DO NOT EXPORT CONFIG", self.out.read_text())
        self.assertEqual(doc[2]["trajectory"]["agent"]["system_instructions"], "Commander")
        steps = [r["step"] for r in doc if r["type"] == "step"]
        self.assertEqual(len(steps), 12)
        self.assertEqual(steps[0]["content"][0]["text"], "Only my map")
        self.assertEqual(steps[1]["content"][0]["text"], "My answer")
        self.assertEqual(fields(steps[1])["tool_calls_raw"][0]["arguments"]["building"], "hq")
        self.assertEqual(steps[1]["actions"][0]["arguments"]["building"], 1)
        self.assertEqual(steps[1]["actions"][0]["action_id"], "s0.d0.c0")
        self.assertEqual(steps[5]["stop_reason"], "timed_out")
        self.assertEqual(fields(steps[6])["input"], "unrecorded")
        self.assertEqual(steps[6]["content"], [])

    def test_multiple_seats_and_team_outcome_only_in_postmatch(self):
        for i in (2, 3):
            self.rows[0]["controllers"].append({"type": "scripted"})
            self.rows[0]["factions"].append("suits")
            self.rows.insert(-1, dict(decision(i, 1, controller="scripted"), match_id="m1"))
        self.rows[-1].update(winners=[0, 3], teams=[0, 1, 1, 0])
        world = [dict(type="world_start", tick=0, scope="world", world_v=1, match_id="m1", seed=7),
                 dict(type="state", tick=0, scope="world", entities=[{"id": 8, "type": "decoy_tank"}])]
        for i, o in enumerate(tr.commands(tr.decisions(self.rows))):
            if o["cmd"]["tool"] != "wait":
                world.append(dict(type="action", scope="world", tick=o["tick"], n=i, seat=o["seat"], cmd=o["cmd"], ok=True))
        world.append(dict(type="order", tick=34, scope="world", unit=5, to="idle"))
        world.append(dict(type="world_end", tick=35, ok=True, scope="world", final_hash_hex=self.rows[-1]["final_hash_hex"]))
        write_rows(tr.beside(self.trace, "world"), world)
        links = tr.commands(tr.decisions(self.rows))
        write_rows(tr.beside(self.trace, "orders"), [
            dict(type="orders_start", scope="world", orders_v=1, match_id="m1", watched_until=35,
                 final_hash_hex=self.rows[-1]["final_hash_hex"]), *links])
        say = dict(type="say", tick=0, kind="order", to=[0], heard_by=[0], **{"from": "coach:0"})
        write_rows(tr.beside(self.trace, "talk"), [dict(type="talk_start", talk_v=1, match_id="m1"),
                   dict(say, id="t0", text="superseded"), dict(say, id="t1", text="go"),
                   dict(type="seen", seat=0, say="t1", decision="s0.d0", tick=0, apply_tick=2),
                   dict(type="talk_end", tick=35, final_hash_hex=self.rows[-1]["final_hash_hex"])])
        seats = self.emit(world_out=self.post)
        self.check_document(seats)
        self.assertEqual(len([r for r in seats if r["type"] == "trajectory"]), 4)
        self.assertEqual(fields(seats[3]["step"])["received"], ["t1"])
        post = list(read_jsonl(self.post))
        self.check_document(post)
        self.assertFalse(any(r["type"] == "step" for r in post))
        data = [r["extension"]["data"] for r in post if r["type"] == "extension"]
        self.assertTrue(all(d["scope"] == "world" for d in data))
        self.assertEqual({d["id"] for d in data if d["type"] == "order"},
                         {a["action_id"] for r in seats for a in r.get("step", {}).get("actions", [])})
        self.assertEqual([d["unit"] for d in data if d["type"] == "unit_order"], [5])
        self.assertEqual(data[0]["winners"], [0, 3])
        for word in ("decoy_tank", "superseded", "winners", "reward"):
            self.assertNotIn(word, self.out.read_text())
            self.assertIn(word, self.post.read_text())
        self.assertIn("s0.d0.c0", self.post.read_text())

    def test_reject_mislabeled_omniscient_hosted_and_reserved_matches(self):
        self.rows[1]["controller"] = "remote_api"
        with self.assertRaisesRegex(SystemExit, "hosted"):
            self.emit()
        self.emit(include_hosted=True)
        self.rows[1]["controller"] = "llm"
        self.rows[1]["raw"] = {"level": "hard"}
        with self.assertRaisesRegex(SystemExit, "mislabeled"):
            self.emit(include_hosted=True)
        self.rows[0]["omniscient"] = [False, True]
        with self.assertRaisesRegex(SystemExit, "omniscient"):
            self.emit()
        from common import eval_seed_range
        self.rows[0]["seed"] = eval_seed_range()[0]
        with self.assertRaisesRegex(SystemExit, "evaluation"):
            self.emit()

    def test_output_collision_and_missing_world(self):
        for collision in (self.out, self.trace, tr.beside(self.trace, "world")):
            with self.assertRaisesRegex(SystemExit, "different files"):
                self.emit(world_out=collision)
        with self.assertRaisesRegex(SystemExit, "training_record"):
            self.emit(world_out=self.post)
        self.assertFalse(self.out.exists())

    def test_scripted_example(self):
        path = Path(__file__).resolve().parents[2] / "docs" / "examples" / "scripted.atif.ndjson"
        doc = list(read_jsonl(path))
        self.check_document(doc)
        agents = [r["step"] for r in doc if r.get("step", {}).get("source") == "agent"]
        self.assertEqual([fields(s)["decision"] for s in agents], ["s0.d0", "s1.d0"])
        self.assertTrue(all(fields(s)["controller"] == "scripted" and s["actions"] for s in agents))
        self.assertNotIn("trace_path", path.read_text())
