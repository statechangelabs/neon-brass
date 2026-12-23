"""One Circuit match from a match file (harness/circuit.py, docs/circuit.md).

Without Godot: match files, contestants as bot profiles, who can see which event, and when a match counts.
With Godot (skipped when NB_SKIP_GODOT=1): the shipped contestants load, and full matches run end to end: two scripted
bots, a coached model on a mock server, and a model whose server is down.
"""
import json
import os
import shutil
import tempfile
import threading
import unittest
from http.server import ThreadingHTTPServer
from pathlib import Path

import helpers
import circuit
import profiles
import run_batch
from common import REPO_ROOT, find_godot, read_jsonl
from test_profiles import MockModel

GODOT = None if os.environ.get("NB_SKIP_GODOT") else find_godot()
CIRCUIT = REPO_ROOT / "circuit"
BOT = {"name": "Bot", "version": "1", "model": {"vendor": "neon-brass", "name": "scripted:hard"}}
MODEL = {"name": "My Bot!", "version": "2.1", "model": {"vendor": "ollama", "name": "qwen3.5:4b"}, "prompt": "Rush."}


class Tmp(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp, ignore_errors=True)

    def match(self, p1, p2, **extra):
        f = self.tmp / "m.json"
        f.write_text(json.dumps({"game": "neon-brass", "seed": 7, "seats": {"p1": p1, "p2": p2}, **extra}))
        return f


class MatchFileTest(Tmp):
    def test_defaults_and_files(self):
        (self.tmp / "bot.json").write_text(json.dumps(BOT))
        m = circuit.load_match(self.match({"contestant": "bot.json"}, {"person": "Ada"}))
        self.assertEqual(m["seats"]["p1"], {"contestant": BOT, "role": "hackers"}, "a contestant file is written out")
        self.assertEqual(m["seats"]["p2"]["role"], "suits")
        self.assertEqual(m["rules"], circuit.RULES)

    def test_refusals(self):
        seat = {"contestant": BOT}
        for kw, why in [({"game": "chess"}, "not neon-brass"), ({"seed": "7"}, "whole-number seed"), ({"rules": {"fog": 1}}, "unknown rules: fog")]:
            with self.assertRaisesRegex(circuit.CircuitError, why):
                circuit.load_match(self.match(seat, seat, **kw))
        with self.assertRaisesRegex(circuit.CircuitError, "either a contestant or a person"):
            circuit.load_match(self.match(seat, {"contestant": BOT, "person": "Ada"}))
        with self.assertRaisesRegex(circuit.CircuitError, "role 'elves'"):
            circuit.load_match(self.match(seat, {"contestant": BOT, "role": "elves"}))

    def test_a_person_needs_a_window(self):
        with self.assertRaisesRegex(circuit.CircuitError, "add --window"):
            circuit.play(self.match({"contestant": BOT}, {"person": "Ada"}), self.tmp / "out", godot="unused")

    def test_config(self):
        m = circuit.load_match(self.match({"contestant": BOT, "role": "suits"}, {"contestant": BOT}))
        seats = [circuit.make_seat(m["seats"][s], self.tmp, "unused") for s in circuit.SEATS]
        c = circuit.game_config(m, seats, self.tmp, window=False)
        self.assertEqual([c["ruleset"], c["map"], c["time_mode"], c["headless"]], ["v2", "pool", "fast", True])
        self.assertEqual([p["faction"] for p in c["players"]], ["suits", "suits"], "either role in either seat")
        self.assertEqual(c["players"][0]["controller"], {"type": "scripted", "level": "hard"})
        self.assertNotIn("friction", c)
        m["rules"]["ruleset"] = "v1"
        c = circuit.game_config(m, seats, self.tmp, window=True)
        self.assertNotIn("ruleset", c, "a v1 config carries no ruleset key")
        self.assertEqual([c["map"], c["time_mode"], c["headless"]], ["res://data/maps/district_one.json", "realtime", False])


class ContestantTest(unittest.TestCase):
    def test_profile_text(self):
        t = circuit.profile_text(MODEL, coached=True)
        self.assertEqual(t, '---\nname: "my-bot-2.1"\nmodel: "ollama:qwen3.5:4b"\nmode: "coached"\n---\nRush.\n')
        t = circuit.profile_text(dict(MODEL, model={"vendor": "google", "name": "gemini-4-hydrogen"}), False)
        self.assertIn('model: "remote:gemini:gemini-4-hydrogen"', t)

    def test_refusals(self):
        with self.assertRaisesRegex(circuit.CircuitError, "vendor 'acme'"):
            circuit.profile_text(dict(MODEL, model={"vendor": "acme", "name": "x"}), False)
        with self.assertRaisesRegex(circuit.CircuitError, "unknown settings: api_key"):
            circuit.profile_text(dict(MODEL, settings={"api_key": "x"}), False)
        with self.assertRaisesRegex(circuit.CircuitError, "one plain line"):
            circuit.profile_text(dict(MODEL, model={"vendor": "ollama", "name": "x\nbase_url: y"}), False)
        with self.assertRaisesRegex(circuit.CircuitError, "no prompt and no coach"):
            circuit.make_seat({"contestant": BOT, "coach": "person"}, Path("/unused"), "unused")


class EventsTest(unittest.TestCase):
    def test_kinds_and_who_saw_them(self):
        d = helpers.decision(0, 100, cost=20, thinking="rush now", cmds=[
            {"tool": "train", "building": 1, "unit": "worker"}, {"tool": "note", "text": "scout"}, {"tool": "wait", "ticks": 9}],
            results=[{"ok": False, "error": "cant_afford"}, {"ok": True}, {"ok": True}])
        d["prompt_meta"].update(order="Attack!", order_tick=90)
        again = dict(d, tick=200, apply_tick=220, thinking="", commands=[], results=[])
        world = [{"tick": 110, "type": "death", "owner": 1, "seen_by": [1], "x": 3.0, "y": 4.0}]
        ev = circuit.build_events([d, again], world)
        self.assertEqual([(e["n"], e["tick"], e["kind"]) for e in ev], [(0, 90, "speech"), (1, 100, "thought"), (2, 110, "world"), (3, 120, "action")],
                         "one line per coach's order, however many decisions it stands for")
        speech, thought, happened, action = ev
        self.assertEqual([speech["from"], speech["to"], speech["seen_by"]], ["coach", ["p1"], ["p1", "audience"]])
        self.assertEqual([thought["text"], thought["seen_by"], thought["at"]], ["rush now\nscout", ["audience"], 5.0])
        self.assertEqual([happened["seat"], happened["seen_by"]], ["p2", ["p2", "audience"]])
        self.assertEqual([action["ok"], action["error"], action["seen_by"]], [False, "cant_afford", ["p1", "audience"]])


class ResultTest(unittest.TestCase):
    def result(self, rows, verified=True, kinds=("scripted", "scripted")):
        match = {"id": "m", "seed": 7, "rules": circuit.RULES, "seats": {
            "p1": {"role": "hackers", "contestant": BOT}, "p2": {"role": "suits", "contestant": MODEL}}}
        seats = [{"name": "x", "controller": {"type": k}} for k in kinds]
        return circuit.build_result(match, seats, rows, {"ok": verified, "got": "ab"}, {"time_mode": "fast"})

    def rows(self, winner, reason="hq"):
        rows = helpers.make_trace(winner=winner)
        rows[-1]["end_reason"] = reason
        return rows

    def test_places(self):
        r = self.result(self.rows(1))
        self.assertTrue(r["counts"])
        self.assertEqual([(s["place"], s["score"]) for s in r["seats"].values()], [(2, 0.0), (1, 1.0)])
        self.assertEqual(r["seats"]["p2"]["player"], {"contestant": "My Bot!", "version": "2.1"})
        r = self.result(self.rows(2, "tick_cap"))
        self.assertEqual([(s["place"], s["score"]) for s in r["seats"].values()], [(1, 0.5), (1, 0.5)], "a draw at the time limit")

    def test_what_does_not_count(self):
        for r, why in [(self.result(self.rows(2, "")), "stopped before"), (self.result(self.rows(0), verified=False), "did not reproduce")]:
            self.assertFalse(r["counts"])
            self.assertIn(why, r["why_not"][0])
            self.assertEqual([s["place"] for s in r["seats"].values()], [None, None])
        rows = self.rows(0)
        for d in rows:
            if d.get("player") == 1:
                d["raw"] = {"error": "connection_failed"}
        self.assertEqual(self.result(rows, kinds=("scripted", "llm"))["why_not"], ["p2 never answered: connection_failed"])


class GameFileTest(unittest.TestCase):
    def test_circuit_json_says_what_the_command_does(self):
        g = json.loads((REPO_ROOT / "circuit.json").read_text())
        self.assertEqual([s["id"] for s in g["seats"]], list(circuit.SEATS))
        self.assertEqual(tuple(g["seats"][0]["roles"]), circuit.ROLES)
        self.assertEqual({k: v["default"] for k, v in g["rules"].items()}, circuit.RULES)
        self.assertEqual(set(g["players"]["local"]), set(circuit.LOCAL))
        self.assertLess(set(g["players"]["hosted"]), set(circuit.HOSTED))
        for f in (CIRCUIT / "matches").glob("*.json"):
            circuit.load_match(f)


@unittest.skipUnless(GODOT, "godot not available")
class GodotCircuitTest(Tmp):
    @classmethod
    def setUpClass(cls):
        run_batch.ensure_imported(GODOT)

    def play(self, *a, **kw):
        code, r = circuit.play(self.match(*a, **kw), self.tmp / "out", godot=GODOT)
        return code, r, list(read_jsonl(self.tmp / "out" / "events.jsonl"))

    def test_shipped_contestants(self):
        for f in sorted((CIRCUIT / "contestants").glob("*.json")):
            s = circuit.make_seat({"contestant": json.loads(f.read_text())}, self.tmp, GODOT)
            self.assertIn(s["controller"]["type"], ("scripted", "llm", "remote_api"), f.name)

    def test_long_prompt_is_refused(self):
        with self.assertRaisesRegex(circuit.CircuitError, "the limit is 600"):
            circuit.make_seat({"contestant": dict(MODEL, prompt="Rush. " * 200)}, self.tmp, GODOT)

    def test_paid_models_are_refused(self):
        hosted = dict(MODEL, model={"vendor": "anthropic", "name": "claude-sonnet-5-5"})
        with self.assertRaisesRegex(circuit.CircuitError, "paid per decision"):
            self.play({"contestant": hosted}, {"contestant": BOT})

    def test_bots_full_match(self):
        easy = dict(BOT, name="Easy", model={"vendor": "neon-brass", "name": "scripted:easy"})
        code, r, ev = self.play({"contestant": BOT}, {"contestant": easy})
        self.assertEqual([code, r["counts"], r["replay"]["verified"], r["ended_by"]], [0, True, True, "hq"])
        self.assertEqual(r["seats"]["p1"]["place"], 1)
        self.assertEqual({e["kind"] for e in ev}, {"thought", "action", "world"})
        for e in ev:
            if e["kind"] == "thought":
                self.assertEqual(e["seen_by"], ["audience"], "no player ever sees a thought")
            elif e["kind"] == "action":
                self.assertEqual(e["seen_by"], [e["seat"], "audience"])
        trained = [e for e in ev if e.get("what") == "train_done" and e["at"] < 60]
        self.assertTrue(trained)
        self.assertTrue(all(e["seen_by"] == [e["seat"], "audience"] for e in trained), "the fog hides the other base's early units")

    def test_coached_model_and_dead_server(self):
        srv = ThreadingHTTPServer(("127.0.0.1", 0), MockModel)
        threading.Thread(target=srv.serve_forever, daemon=True).start()
        self.addCleanup(srv.server_close)
        self.addCleanup(srv.shutdown)
        MockModel.requests = []
        up = dict(MODEL, model={"vendor": "openai_compat", "name": "mock"}, settings={"base_url": f"http://127.0.0.1:{srv.server_address[1]}/v1"})
        coach = {"orders": [{"at": 10, "text": "Attack now."}]}
        code, r, ev = self.play({"contestant": BOT}, {"contestant": up, "coach": coach}, rules={"max_ticks": 900})
        self.assertEqual([code, r["ended_by"], r["seats"]["p2"]["coached"]], [0, "tick_cap", True])
        self.assertEqual([(e["at"], e["text"], e["to"]) for e in ev if e["kind"] == "speech"], [(10.0, "Attack now.", ["p2"])])
        self.assertGreater(r["seats"]["p2"]["tokens"]["prompt"], 0)
        self.assertTrue(any("- Strategy: Rush." in str(q["messages"][1]) and "Attack now." in str(q["messages"][1]) for q in MockModel.requests))
        down = dict(up, settings={"base_url": "http://127.0.0.1:9/v1"})
        code, r, _ = self.play({"contestant": BOT}, {"contestant": down}, rules={"max_ticks": 900})
        self.assertEqual([code, r["counts"]], [4, False])
        self.assertIn("p2 never answered", r["why_not"][0])


if __name__ == "__main__":
    unittest.main()
