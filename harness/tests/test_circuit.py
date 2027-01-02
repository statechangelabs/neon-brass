"""Neon Brass in The Circuit (harness/circuit.py, docs/circuit.md).

Without Godot: match files, contestants as bot profiles, results. With Godot (skipped when NB_SKIP_GODOT=1): matches run,
are told as events and verified: scripted bots, a coached model on a mock server, a person's seat, and tampering.
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import unittest
from unittest import mock
from http.server import ThreadingHTTPServer
from pathlib import Path

import helpers
import circuit
import profiles
from common import GAME_DIR, REPO_ROOT, find_godot, read_jsonl
from run_batch import ensure_imported, parse_summary
from test_profiles import MockModel

GODOT = None if os.environ.get("NB_SKIP_GODOT") else find_godot()
SEED = "9f2c41d07b3e8a65d1f0c27be4935a18"
MATCHES = sorted((REPO_ROOT / "circuit" / "matches").glob("*.json"))


def who(name, player, **more):
    return {"circuit": 1, "id": name.lower(), "version": 1, "name": name, "player": player, **more}


def script(name, level):
    return who(name, {"kind": "script", "script": level})


def model(name, service="ollama"):
    return who(name, {"kind": "model", "service": service, "model": "qwen3.5:4b"}, prompt="Be bold.", games={"neon-brass": {"strategy": "Rush."}, "chess": {"strategy": "e4"}})


class Tmp(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp, ignore_errors=True)
        self.out = self.tmp / "out"

    def match(self, a, b, sa=None, sb=None, **extra):
        f = self.tmp / "m.json"
        f.write_text(json.dumps({"circuit": 1, "id": "m", "game": "neon-brass", "seed": SEED, "rules": {}, "seats": [
            {"seat": 0, "contestant": a, **(sa or {})}, {"seat": 1, "contestant": b, **(sb or {})}], **extra}))
        return f


class MatchFileTest(Tmp):
    def test_roles_and_seed(self):
        roles = lambda *s, **k: [x["role"] for x in circuit.load_match(self.match(script("A", "hard"), script("B", "easy"), *s, **k))["seats"]]
        self.assertEqual(roles({"role": "suits"})[0], "suits", "a role named stays")
        self.assertNotIn("suits", roles({"role": "suits"})[1:], "and the other seat gets another one")
        dealt = {tuple(roles(seed=f"{s:032x}")) for s in range(60)}
        self.assertEqual(dealt, {(a, b) for a in circuit.ROLES for b in circuit.ROLES if a != b}, "the seed deals every pairing, either way round")
        self.assertEqual(roles({"role": "suits"}, {"role": "suits"}), ["suits", "suits"])
        f = self.match(script("A", "hard"), script("B", "easy"))
        m = json.loads(f.read_text())
        del m["seed"]
        f.write_text(json.dumps(m))
        self.assertRegex(circuit.load_match(f)["seed"], "^[0-9a-f]{32}$", "a missing seed is drawn")

    def test_refusals(self):
        a, b = script("A", "hard"), script("B", "easy")
        for kw, why in [({"game": "chess"}, "not neon-brass"), ({"seed": 7}, "seed must be"), ({"seed": "9F" * 16}, "seed must be"), ({"rules": {"fog": 1}}, "unknown rules: fog"),
                        ({"rules": {"map": "moon"}}, "rule map cannot be 'moon'"), ({"rules": {"thinking_cost": "fog"}}, "rule thinking_cost cannot be 'fog'"),
                        ({"rules": {"max_ticks": 0}}, "rule max_ticks"),
                        ({"seats": []}, "takes 2 to 4 seats"), ({"circuit": 2}, '"circuit": 1')]:
            with self.assertRaisesRegex(circuit.CircuitError, why):
                circuit.load_match(self.match(a, b, **kw))
        with self.assertRaisesRegex(circuit.CircuitError, "no role 'elves'"):
            circuit.load_match(self.match(a, b, {"role": "elves"}))
        with self.assertRaisesRegex(circuit.CircuitError, "use the window command"):
            circuit.play(circuit.load_match(self.match(a, who("Ada", {"kind": "person"}))), self.out, "unused")

    def test_shipped_matches_and_circuit_json(self):
        for f in MATCHES:
            circuit.load_match(f)
        self.assertEqual([circuit.GAME["seats"], circuit.GAME["teams"]], [{"min": 2, "max": 4}, True])
        maps = {p.stem for p in (GAME_DIR / "data" / "maps").glob("*.json")} | {"new", "new-small", "new-large", "new-huge"}   # made from the seed
        self.assertLessEqual(set(circuit.GAME["rules"]["map"]["values"]) - {"pool"}, maps)
        orders = (GAME_DIR / "ai" / "orders.gd").read_text()
        self.assertIn(f"const ORDER_MAX_CHARS := {circuit.COACHING_LIMIT}\n", orders)
        self.assertIn(f"const STRATEGY_MAX_CHARS := {circuit.GAME['prompt_limit']}\n", orders)
        self.assertLessEqual(set(circuit.GAME["short"]), set(circuit.RULES))
        self.assertTrue((REPO_ROOT / circuit.GAME["poster"]).exists())
        self.assertIn("openai_compat", circuit.GAME["services"])
        self.assertIn("replay.json", circuit.GAME["verify_from"])

    def four(self, *teams, n=4, **extra):
        seats = [{"seat": i, "contestant": script("ABCD"[i], "easy"), **({"team": t} if t else {})} for i, t in enumerate(teams or [None] * n)]
        return circuit.load_match(self.match(script("A", "easy"), script("B", "easy"), seats=seats, **extra))

    def test_seats_and_teams(self):
        self.assertEqual([len(self.four(n=n)["seats"]) for n in (2, 3, 4)], [2, 3, 4])
        roles = [s["role"] for s in self.four()["seats"]]
        self.assertEqual(max(map(roles.count, circuit.ROLES)) - min(map(roles.count, circuit.ROLES)) <= 1, True, "the factions are dealt evenly")
        teams = lambda m: [s.get("team") for s in m["seats"]]
        self.assertEqual(teams(self.four()), [None] * 4, "nobody named a team: everybody is alone")
        self.assertEqual(teams(self.four(rules={"teams": "2v2"})), ["a", "a", "b", "b"])
        self.assertEqual(teams(self.four("x", "y", "x", "y", rules={"teams": "2v2"})), ["x", "y", "x", "y"], "the seats say who is with whom")
        self.assertEqual(teams(self.four("x", "x", None, None)), ["x", "x", None, None], "two together against two alone")
        for args, kw, why in [(("x", "x", "x", "y"), {"rules": {"teams": "2v2"}}, "say something else"), ((), {"n": 3, "rules": {"teams": "2v2"}}, "needs four seats"),
                              (("x",) * 4, {}, "nobody to play against"), ((), {"rules": {"ruleset": "v1"}}, "v1.* takes two seats"), ((), {"n": 5}, "2 to 4 seats")]:
            with self.subTest(why), self.assertRaisesRegex(circuit.CircuitError, why):
                self.four(*args, **kw) if kw.get("n") != 5 else circuit.load_match(self.match(script("A", "easy"), script("B", "easy"), seats=[{"seat": i, "contestant": script("A", "easy")} for i in range(5)]))
        m = self.four("x", "x", "y", "y")
        c = circuit.game_config(m, [circuit.make_seat(s, self.out, "unused") for s in m["seats"]], self.out, window=False)
        self.assertEqual([p["team"] for p in c["players"]], ["x", "x", "y", "y"])

    def test_places_and_scores(self):
        seats = lambda *t: [{"team": x} if x else {} for x in t]
        self.assertEqual(circuit.places_of({"winner": 1}, 2), [2, 1])
        self.assertEqual(circuit.places_of({"winner": 2}, 2), [1, 1], "a draw")
        self.assertEqual([circuit.score_of(p, [1, 1, 3, 3], seats("a", "a", "b", "b")) for p in range(4)], [1, 1, 0, 0])
        self.assertEqual([circuit.score_of(p, [2, 1, 4, 3], seats(None, None, None, None)) for p in range(4)], [0.667, 1, 0, 0.333])
        self.assertEqual([circuit.score_of(p, [1, 1], seats(None, None)) for p in range(2)], [0.5, 0.5])

    def test_config(self):
        m = circuit.load_match(self.match(script("A", "hard"), who("Ada", {"kind": "person"}), {"role": "suits"}, {"role": "hackers"}))
        seats = [circuit.make_seat(s, self.out, "unused") for s in m["seats"]]
        c = circuit.game_config(m, seats, self.out, window=True)
        self.assertEqual([c["ruleset"], c["map"], c["time_mode"], c["headless"]], ["v2", "pool", "realtime", False])
        self.assertEqual([(p["faction"], p["controller"]["type"]) for p in c["players"]], [("suits", "scripted"), ("hackers", "human")])
        self.assertTrue(c["circuit"]["hold"], "a person could read the file, so it waits for the end")
        self.assertNotIn("friction", c)
        self.assertNotIn("airships", c)
        self.assertNotIn("thinking_cost", c)
        m["rules"]["airships"] = "on"
        self.assertIs(circuit.game_config(m, seats, Path("/tmp/x"), window=True)["airships"], True)
        m["rules"]["thinking_cost"] = "tokens"
        self.assertEqual(circuit.game_config(m, seats, Path("/tmp/x"), window=True)["thinking_cost"], "tokens")
        self.assertGreater(int(c["seed"]), 2**53, "all 63 bits, as text")
        m["rules"]["ruleset"] = "v1"
        c = circuit.game_config(m, seats, self.out, window=False)
        self.assertNotIn("ruleset", c, "a v1 config carries no ruleset key")
        self.assertEqual([c["map"], c["time_mode"]], ["res://data/maps/district_one.json", "fast"])


class ContestantTest(unittest.TestCase):
    def test_services(self):
        def parts(service="ollama", **server):
            text = circuit.profile_text("seat-0", model("A", service), server)
            head, body = text.split("\n---\n", 1)
            return head.splitlines()[1:], body.strip()
        head, body = parts()
        self.assertEqual(head, ['name: "seat-0"', 'model: "ollama:qwen3.5:4b"'])
        self.assertEqual(body, "Core soul: Be bold.\nNeon Brass addendum: Rush.", "soul and game addendum stay distinct")
        self.assertIn('model: "remote:gemini:qwen3.5:4b"', parts(service="google")[0])
        head, body = parts(service="anthropic", key_env="MY_KEY")
        self.assertEqual(head[1:], ['model: "remote:anthropic:qwen3.5:4b"'])
        self.assertNotIn("api_key_env", "\n".join(head), "no key variable name in the profile")
        head, body = parts(service="omlx", base_url="http://x/v1")
        self.assertEqual(head[1:], ['model: "openai_compat:qwen3.5:4b"'])
        self.assertNotIn("base_url", "\n".join(head), "no endpoint in the profile")
        head, body = parts(service="openai_compat", base_url="http://x/v1", key_env="K")
        self.assertEqual(head[1:], ['model: "openai_compat:qwen3.5:4b"'], "a seat server always plays through OpenAI-compatible chat")
        self.assertEqual("\n".join(head + body.splitlines()).count("http://x/v1"), 0)
        self.assertEqual(parts(service="llama_server")[0][1:], ['model: "qwen3.5:4b"', 'backend: "llama_server"'])
        self.assertIn('max_think_ms: "9000"', circuit.profile_text("seat-0", model("A"), None, 9))
        c = model("A")
        c["settings"] = {"temperature": 0.4, "max_tokens": 512}
        text = circuit.profile_text("seat-0", c, {})
        self.assertIn('temperature: "0.4"', text)
        self.assertIn('max_tokens: "512"', text)

    def test_compose_soul_and_addendum(self):
        self.assertEqual(circuit.compose_strategy("Be bold.", "Rush."), "Core soul: Be bold.\nNeon Brass addendum: Rush.")
        self.assertEqual(circuit.compose_strategy("Only soul.", None), "Only soul.")
        self.assertEqual(circuit.compose_strategy(None, "Only game."), "Only game.")
        self.assertEqual(circuit.compose_strategy("  ", "Rush."), "Rush.")
        both = circuit.compose_strategy("x" * 300, "y" * 300)
        self.assertEqual(len(" ".join(both.split())), 600, "a 600-character contract entry is not refused by labels")
        self.assertNotIn("Core soul:", both)

    def test_runtime_env_handoff_and_no_server_in_config(self):
        seat = {"seat": 0, "contestant": model("Ada", "openai_compat"), "server": {"base_url": "http://127.0.0.1:9/v1", "key_env": "MY_BROKER_TOKEN"}}
        # make_seat needs Godot's profile checker only for profile round-trip; use profile_text and controller fake here
        text = circuit.profile_text("seat-0", seat["contestant"], circuit.server_of(seat))
        self.assertNotIn("127.0.0.1", text)
        self.assertNotIn("MY_BROKER_TOKEN", text)
        made = {"runtime": {"mode": "brokered", "base_url": seat["server"]["base_url"], "key_env": seat["server"]["key_env"]}}
        base = {"PATH": "/bin", "OPENROUTER_API_KEY": "sk-or-parent", "OPENAI_API_KEY": "sk-openai-parent",
                "ANTHROPIC_API_KEY": "sk-ant-parent", "GEMINI_API_KEY": "gemini-parent", "GOOGLE_API_KEY": "google-parent",
                "NEON_BRASS_API_KEY_P1": "pasted-parent", "HF_TOKEN": "hf-parent", "MY_BROKER_TOKEN": "ephemeral-seat-token",
                "CIRCUIT_BROKER_TOKEN_SEAT_1": "other-ephemeral", "CIRCUIT_BROKER_SECRET": "synthetic-secret",
                "CIRCUIT_BROKER_URL": "http://127.0.0.1:54321/v1", "CIRCUIT_BROKER_MATCH_ID": "m1", "KEEP": "yes"}
        env = circuit.runtime_env([made], base=base)
        self.assertEqual(env, {"PATH": "/bin", "MY_BROKER_TOKEN": "ephemeral-seat-token",
                               "CIRCUIT_BROKER_URL": "http://127.0.0.1:54321/v1", "CIRCUIT_BROKER_MATCH_ID": "m1",
                               "KEEP": "yes", "NEON_BRASS_RUNTIME_BASE_URL_0": "http://127.0.0.1:9/v1",
                               "NEON_BRASS_RUNTIME_KEY_ENV_0": "MY_BROKER_TOKEN"},
                         "cloud/parent keys and unnamed broker vars stripped; only exact named token and contract vars survive")
        for bad in ("OPENROUTER_API_KEY", "OPENAI_API_KEY", "ANTHROPIC_API_KEY", "GEMINI_API_KEY", "GOOGLE_API_KEY",
                    "NEON_BRASS_API_KEY_P1", "HF_TOKEN", "CIRCUIT_BROKER_SECRET", "CIRCUIT_BROKER_TOKEN_SEAT_1"):
            self.assertNotIn(bad, env)

    def test_runtime_env_separates_brokered_and_direct_seats(self):
        clouds = {"OPENROUTER_API_KEY": "sk-or", "OPENAI_API_KEY": "sk-openai", "ANTHROPIC_API_KEY": "sk-ant",
                  "GEMINI_API_KEY": "gem", "GOOGLE_API_KEY": "goog", "NEON_BRASS_API_KEY_P1": "pasted",
                  "CIRCUIT_BROKER_SECRET": "broker-secret", "CIRCUIT_BROKER_URL": "http://127.0.0.1:54321/v1",
                  "CIRCUIT_BROKER_MATCH_ID": "m1", "PATH": "/bin", "KEEP": "yes"}
        # Brokered seat: only its exact broker token passes; cloud keys and synthetic CIRCUIT_BROKER_* secrets do not.
        brokered = {"runtime": {"mode": "brokered", "base_url": "http://127.0.0.1:54321/v1", "key_env": "CIRCUIT_BROKER_TOKEN_SEAT_0"}}
        env = circuit.runtime_env([brokered], base={**clouds, "CIRCUIT_BROKER_TOKEN_SEAT_0": "cbk-token"})
        self.assertEqual(env.get("CIRCUIT_BROKER_TOKEN_SEAT_0"), "cbk-token")
        self.assertEqual(env.get("CIRCUIT_BROKER_URL"), clouds["CIRCUIT_BROKER_URL"])
        self.assertEqual(env.get("CIRCUIT_BROKER_MATCH_ID"), "m1")
        for bad in ("OPENROUTER_API_KEY", "OPENAI_API_KEY", "ANTHROPIC_API_KEY", "GEMINI_API_KEY", "GOOGLE_API_KEY",
                    "NEON_BRASS_API_KEY_P1", "CIRCUIT_BROKER_SECRET"):
            self.assertNotIn(bad, env)
        # A brokered seat cannot smuggle a cloud key through key_env; reject loudly before launch.
        smuggled = {"runtime": {"mode": "brokered", "base_url": "http://127.0.0.1:54321/v1", "key_env": "ANTHROPIC_API_KEY"}}
        with self.assertRaisesRegex(circuit.CircuitError, "brokered seat cannot name cloud/provider key_env 'ANTHROPIC_API_KEY'"):
            circuit.runtime_env([smuggled], base=clouds)
        # Direct hosted.json seat: its explicitly named ANTHROPIC_API_KEY is kept; every other cloud/secret var is stripped.
        hosted = circuit.load_match(REPO_ROOT / "circuit/matches" / "hosted.json")
        server = circuit.server_of(hosted["seats"][0])
        self.assertEqual(server, {"base_url": "", "key_env": "ANTHROPIC_API_KEY"})
        direct = {"runtime": {"mode": "direct", "key_env": server["key_env"]}}
        env = circuit.runtime_env([direct], base=clouds)
        self.assertEqual(env.get("ANTHROPIC_API_KEY"), "sk-ant")
        self.assertEqual(env.get("CIRCUIT_BROKER_URL"), clouds["CIRCUIT_BROKER_URL"])
        self.assertEqual(env.get("CIRCUIT_BROKER_MATCH_ID"), "m1")
        for bad in ("OPENROUTER_API_KEY", "OPENAI_API_KEY", "GEMINI_API_KEY", "GOOGLE_API_KEY",
                    "NEON_BRASS_API_KEY_P1", "CIRCUIT_BROKER_SECRET"):
            self.assertNotIn(bad, env)

    def test_mixed_seats_reject_shared_cloud_key_broker_binding(self):
        # Direct seat names ANTHROPIC_API_KEY; a brokered seat trying to bind the same cloud key must be rejected
        # before launch rather than inheriting the direct seat's allowed key through the shared environment.
        direct = {"runtime": {"mode": "direct", "key_env": "ANTHROPIC_API_KEY"}}
        bad_broker = {"runtime": {"mode": "brokered", "base_url": "http://127.0.0.1:54321/v1",
                                  "key_env": "ANTHROPIC_API_KEY"}}
        base = {"PATH": "/bin", "ANTHROPIC_API_KEY": "sk-ant-direct", "OPENAI_API_KEY": "sk-openai",
                "CIRCUIT_BROKER_SECRET": "broker-secret"}
        with self.assertRaisesRegex(circuit.CircuitError, "brokered seat cannot name cloud/provider key_env 'ANTHROPIC_API_KEY'"):
            circuit.runtime_env([direct, bad_broker], base=base)
        # Valid mixed match: the direct seat keeps its named cloud key, and the brokered seat uses a distinct
        # non-cloud ephemeral token key_env; all unrelated secrets stay stripped and each seat gets its own binding.
        good_broker = {"runtime": {"mode": "brokered", "base_url": "http://127.0.0.1:54321/v1",
                                   "key_env": "CIRCUIT_BROKER_TOKEN_SEAT_1"}}
        env = circuit.runtime_env([direct, good_broker], base={**base, "CIRCUIT_BROKER_TOKEN_SEAT_1": "cbk-seat1"})
        self.assertEqual(env.get("ANTHROPIC_API_KEY"), "sk-ant-direct")
        self.assertEqual(env.get("CIRCUIT_BROKER_TOKEN_SEAT_1"), "cbk-seat1")
        self.assertEqual(env.get("NEON_BRASS_RUNTIME_KEY_ENV_0"), "ANTHROPIC_API_KEY")
        self.assertEqual(env.get("NEON_BRASS_RUNTIME_KEY_ENV_1"), "CIRCUIT_BROKER_TOKEN_SEAT_1")
        self.assertEqual(env.get("NEON_BRASS_RUNTIME_BASE_URL_1"), "http://127.0.0.1:54321/v1")
        self.assertNotIn("NEON_BRASS_RUNTIME_BASE_URL_0", env)
        for bad in ("OPENAI_API_KEY", "CIRCUIT_BROKER_SECRET"):
            self.assertNotIn(bad, env)

    def test_profile_validation_subprocess_gets_filtered_env(self):
        tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, tmp, ignore_errors=True)
        seen = {}

        class Done:
            returncode = 0
            stderr = ""
            stdout = json.dumps({"ok": True, "profile": {"controller": {"type": "llm", "backend": "openai_compat",
                                                                      "model": "m", "max_commands": 12, "plan": True,
                                                                      "advisor": False, "advisor_pick": False, "prompt": "rules"}}}) + "\n"

        def fake_run(cmd, **kw):
            seen["cmd"], seen["env"] = cmd, kw.get("env")
            return Done()

        base = {"PATH": "/bin", "OPENROUTER_API_KEY": "sk-or-parent", "OPENAI_API_KEY": "sk-openai-parent",
                "ANTHROPIC_API_KEY": "sk-ant-parent", "GEMINI_API_KEY": "gemini-parent", "GOOGLE_API_KEY": "google-parent",
                "NEON_BRASS_API_KEY_P1": "pasted-parent", "CIRCUIT_BROKER_SECRET": "broker-secret",
                "CIRCUIT_BROKER_TOKEN_SEAT_0": "cbk-token", "HF_TOKEN": "hf-parent",
                "CIRCUIT_BROKER_URL": "http://127.0.0.1:54321/v1", "CIRCUIT_BROKER_MATCH_ID": "m1", "KEEP": "yes"}
        bad_vars = ("OPENROUTER_API_KEY", "OPENAI_API_KEY", "ANTHROPIC_API_KEY", "GEMINI_API_KEY", "GOOGLE_API_KEY",
                    "NEON_BRASS_API_KEY_P1", "CIRCUIT_BROKER_SECRET", "CIRCUIT_BROKER_TOKEN_SEAT_0", "HF_TOKEN")
        with mock.patch.dict(os.environ, base, clear=True), mock.patch("profiles.subprocess.run", side_effect=fake_run):
            seat = {"seat": 0, "contestant": model("Ada", "openai_compat")}
            made = circuit.make_seat(seat, tmp, "/fake/godot")
        env = seen.get("env")
        self.assertIsNotNone(env, "profile validation ran without a filtered env")
        self.assertEqual(env.get("PATH"), "/bin")
        self.assertEqual(env.get("CIRCUIT_BROKER_URL"), "http://127.0.0.1:54321/v1")
        self.assertEqual(env.get("CIRCUIT_BROKER_MATCH_ID"), "m1")
        for bad in bad_vars:
            self.assertNotIn(bad, env, "parent %s leaked into profile validation" % bad)
        self.assertEqual(made["runtime"].get("mode"), "direct", "a seat without base_url is a direct seat")
        # profiles.check_file/load_profiles also filter by default, not only when circuit.py passes env.
        seen.clear()
        with mock.patch.dict(os.environ, base, clear=True), mock.patch("profiles.subprocess.run", side_effect=fake_run):
            profiles.check_file("/fake/godot", str(tmp / "profile.md"))
        env = seen.get("env")
        self.assertIsNotNone(env, "check_file launched without a filtered env")
        for bad in bad_vars:
            self.assertNotIn(bad, env, "parent %s leaked into profiles.check_file" % bad)

    def test_refusals(self):
        for c, server, why in [(model("A", service="acme"), {}, "cannot reach 'acme'"),
                               (model("A"), {"base_url": "http://x\nmode: y"}, "one line"),
                               (model("A"), {"key_env": "sk-not-an-env-name"}, "NAME of an environment variable")]:
            with self.assertRaisesRegex(circuit.CircuitError, why):
                circuit.profile_text("seat-0", c, circuit.server_of({"server": server}) if server else {})
        for s, why in [({"contestant": script("A", "brutal")}, "no script 'brutal'"),
                       ({"contestant": script("A", "easy"), "coach": "person"}, "takes no coach"),
                       ({"contestant": model("A"), "coaching": "x" * 201}, "the limit is 200"),
                       ({"contestant": who("A", {"kind": "agent", "agent": "codex"})}, "kind 'agent'")]:
            with self.assertRaisesRegex(circuit.CircuitError, why):
                circuit.make_seat({"seat": 0, **s}, Path("/unused"), "unused")


class ResultTest(unittest.TestCase):
    match = {"id": "m", "seed": SEED, "seats": [{"role": "hackers", "contestant": model("Ada")}, {"role": "suits", "contestant": script("Bo", "easy")}]}

    def rows(self, winner, reason="hq"):
        rows = helpers.make_trace(winner=winner)
        rows[-1].update(end_reason=reason, final_hash_hex="ab", stats={"0": {"kills": 3}, "1": {"kills": 1}})
        return rows

    def test_places_and_missed(self):
        rows = self.rows(1)
        rows[1]["raw"] = {"error": "http_500"}
        rows[2]["commands"] = []
        r = circuit.build_result(self.match, rows)
        self.assertEqual([(s["place"], s["score"], s["turns"], s["missed"]) for s in r["seats"]], [(2, 0.0, 3, 2), (1, 1.0, 3, 0)])
        self.assertEqual([r["state"], r["seats"][0]["excused"], r["clock"]], ["finished", 1, "charged"])
        self.assertEqual([r["seats"][0]["contestant"], r["headline"]], ["ada@1", "Bo destroyed the enemy headquarters after 0:01."])
        self.assertEqual([s["think_seconds"] for s in r["seats"]], [0.3, None])
        self.assertLessEqual(set(r["seats"][0]["measures"]), set(circuit.GAME["measures"]))
        r = circuit.build_result(self.match, self.rows(2, "tick_cap"))
        self.assertEqual([(s["place"], s["score"]) for s in r["seats"]], [(1, 0.5), (1, 0.5)])

    def test_a_match_stopped_early_has_no_result(self):
        with self.assertRaisesRegex(circuit.CircuitError, "stopped before it was decided"):
            circuit.build_result(self.match, self.rows(2, ""))
        with tempfile.TemporaryDirectory() as d:
            f = Path(d, "m.json")
            f.write_text(json.dumps({"circuit": 1, "id": "m", "game": "neon-brass", "seed": SEED, "seats": [
                {"seat": 0, "contestant": script("A", "nobody")}, {"seat": 1, "contestant": script("B", "easy")}]}))
            self.assertEqual(circuit.main(["run", str(f), d, "--godot", sys.executable]), 1)
            r = json.loads(Path(d, "result.json").read_text())
            self.assertEqual([r["state"], r["because"], "places" in r], ["stopped", "other", False])


@unittest.skipUnless(GODOT, "godot not available")
class GodotCircuitTest(Tmp):
    @classmethod
    def setUpClass(cls):
        ensure_imported(GODOT)

    def play(self, *a, **kw):
        m = circuit.load_match(self.match(*a, **kw))
        r = circuit.play(m, self.out, GODOT)
        circuit.write_result(self.out, r)
        return m, r, list(read_jsonl(self.out / "events.jsonl"))

    def test_shipped_contestants_are_valid_profiles(self):
        for f in MATCHES:
            for s in json.loads(f.read_text())["seats"]:
                circuit.make_seat(s, self.out, GODOT)
        with self.assertRaisesRegex(circuit.CircuitError, "the limit is 600"):
            circuit.make_seat({"seat": 0, "contestant": dict(model("A"), prompt="Rush. " * 200)}, self.out, GODOT)

    def test_bots_told_and_verified(self):
        m, r, ev = self.play(script("Ada", "hard"), script("Bo", "easy"))
        self.assertEqual([r["ended_by"], r["seats"][0]["place"], r["seats"][1]["place"]], ["hq", 1, 2])
        self.assertEqual([e["n"] for e in ev], list(range(len(ev))))
        self.assertEqual([e["t"] for e in ev], sorted(e["t"] for e in ev))
        for e in ev:
            if e["type"] == "thought":
                self.assertEqual(e["sees"], [e["seat"]], "nobody is ever shown another's thought")
            elif e["type"] == "action":
                self.assertEqual(e["sees"], [e["seat"]], "an order is private in the fog of war")
        early = [e for e in ev if e.get("do") == "train_done" and e["t"] < 60]
        self.assertTrue(early and all(e["sees"] == [e["data"]["owner"]] for e in early), "neither sees the other's first units")
        self.assertTrue(any(e.get("do") == "death" and e["sees"] == "all" for e in ev), "both see a fight")
        self.assertEqual(ev[-1]["text"], "Ada won.")
        circuit.verify(m, self.out, GODOT)
        i = next(i for i, e in enumerate(ev) if e.get("do") == "train_done")
        for change, why in [({"sees": "all"}, "on the map differs"), (None, "on the map differs")]:
            bad = [dict(e, **(change or {})) if j == i else e for j, e in enumerate(ev) if change or j != i]
            (self.out / "events.jsonl").write_text("".join(json.dumps(e) + "\n" for e in bad))
            with self.assertRaisesRegex(circuit.CircuitError, why):
                circuit.verify(m, self.out, GODOT)

    def test_coached_model(self):
        srv = ThreadingHTTPServer(("127.0.0.1", 0), MockModel)
        threading.Thread(target=srv.serve_forever, daemon=True).start()
        self.addCleanup(srv.server_close)
        self.addCleanup(srv.shutdown)
        MockModel.requests = []
        seat = {"coaching": "Attack now.", "server": {"base_url": f"http://127.0.0.1:{srv.server_address[1]}/v1"}}
        m, r, ev = self.play(model("Ada", "openai_compat"), script("Bo", "hard"), seat, rules={"max_ticks": 900})
        self.assertEqual([r["ended_by"], r["seats"][0]["missed"], r["seats"][0]["coached"]], ["tick_cap", 0, False], "coaching before is not coaching during")
        self.assertGreater(r["seats"][0]["tokens"]["in"], 0)
        self.assertTrue(all("- Strategy: Core soul: Be bold. Neon Brass addendum: Rush." in str(q) and "Attack now." in str(q) for q in MockModel.requests))
        self.assertEqual([(e["t"], e["sees"], e["text"], e["data"]) for e in ev if e.get("do") == "coach"],
                         [(0.0, [0], "Ada's coach says: Attack now.", {"note": "Attack now."})])
        circuit.verify(m, self.out, GODOT)

    def test_a_dead_server_is_missed_and_excused(self):
        m, r, ev = self.play(model("Ada", "openai_compat"), script("Bo", "hard"), {"server": {"base_url": "http://127.0.0.1:9/v1"}}, rules={"max_ticks": 600})
        s = r["seats"][0]
        self.assertGreater(s["turns"], 0)
        self.assertEqual([s["missed"], s["excused"], s["tokens"]["uncounted"]], [s["turns"]] * 3)
        self.assertEqual(len([e for e in ev if e.get("by") == "game" and e["seat"] == 0]), s["missed"])
        circuit.verify(m, self.out, GODOT)

    def test_a_coach_sees_one_side(self):
        """The real game screen on the headless display: what it shows somebody who coaches seat 1."""
        up = model("Bo", "openai_compat")
        m = circuit.load_match(self.match(model("Ada", "openai_compat"), up, {"coaching": "Boom."}, {"coach": "person", "coaching": "Scout."}))
        self.out.mkdir()
        for coach, want in [("person", {"cards": [1], "seats": [1], "vision": 1, "follow": False, "coached": [1]}),
                            (None, {"cards": [0, 1], "seats": [0, 1], "vision": -1, "follow": True, "coached": []})]:
            m["seats"][1]["coach"] = coach
            seats = [circuit.make_seat(s, self.out, GODOT) for s in m["seats"]]
            cfg = self.out / "game_config.json"
            cfg.write_text(json.dumps(circuit.game_config(m, seats, self.out, window=True)))
            p = subprocess.run([GODOT, "--headless", "--path", str(GAME_DIR), "-s", "res://ui/dev/circuit_view_check.gd", "--", f"--config={cfg}"],
                               capture_output=True, text=True, timeout=170)
            got = parse_summary(p.stdout)
            self.assertIsNotNone(got, p.stdout[-2000:] + p.stderr[-2000:])
            self.assertEqual({k: got[k] for k in want}, want)
            self.assertEqual("Scout." in got["order"], coach == "person")

    def test_broker_server_env_and_zero_leak(self):
        """The Circuit's per-match local broker: seat.server URL + key_env reach the game via its environment only."""
        import os
        srv = ThreadingHTTPServer(("127.0.0.1", 0), MockModel)
        threading.Thread(target=srv.serve_forever, daemon=True).start()
        self.addCleanup(srv.server_close)
        self.addCleanup(srv.shutdown)
        token = "cbk_" + "ab" * 32
        env_name = "NB_TEST_BROKER_TOKEN"
        old = os.environ.get(env_name)
        os.environ[env_name] = token
        if old is None:
            self.addCleanup(os.environ.pop, env_name, None)
        else:
            self.addCleanup(os.environ.__setitem__, env_name, old)
        MockModel.requests = []
        MockModel.headers = []
        MockModel.paths = []
        base_url = f"http://127.0.0.1:{srv.server_address[1]}/v1"
        seat = {"server": {"base_url": base_url, "key_env": env_name}}
        ada = model("Ada", "openai_compat")
        ada["settings"] = {"temperature": 0.17, "max_tokens": 321}
        m, r, ev = self.play(ada, script("Bo", "hard"), seat, rules={"max_ticks": 600})
        self.assertEqual(r["ended_by"], "tick_cap")
        self.assertGreater(len(MockModel.requests), 0)
        self.assertTrue(any(str(q.get("Authorization", "")).lower() == "bearer " + token for q in MockModel.headers),
                        "the child process authenticated with process.env[seat.server.key_env]")
        self.assertTrue(any(p.endswith("/chat/completions") for p in MockModel.paths), MockModel.paths[:3])
        self.assertEqual([MockModel.requests[0].get("temperature"), MockModel.requests[0].get("max_tokens")], [0.17, 321],
                         "seat settings still reach the model during the match")
        circuit.verify(m, self.out, GODOT)
        files = [p for p in self.out.rglob("*") if p.is_file()]
        self.assertTrue(files)
        forbidden = [base_url, env_name, token, '"base_url"', '"key_env"', '"api_key_env"']
        for f in files:
            text = f.read_text(encoding="utf-8", errors="replace")
            for secret in forbidden:
                self.assertNotIn(secret, text, "%s leaked into %s" % (secret, f.relative_to(self.out)))
        replay = json.loads((self.out / "replay.json").read_text())
        for pl in replay["config"]["players"]:
            c = pl.get("controller", {})
            self.assertNotIn("strategy", c, "verify_from replay carries no private prompt")
            self.assertNotIn("orders", c)
            self.assertNotIn("base_url", c)
            self.assertNotIn("api_key_env", c)
            for setting in ("temperature", "max_tokens", "effort", "settings"):
                self.assertNotIn(setting, c, "verify_from replay carries no private seat setting %s" % setting)

    def test_mixed_seats_reject_shared_cloud_key_before_launch(self):
        direct = model("Ada", "anthropic")
        direct["player"] = {"kind": "model", "service": "anthropic", "model": "claude-sonnet-5-5"}
        brokered = model("Bo", "openai_compat")
        bad = circuit.load_match(self.match(
            direct, brokered,
            {"server": {"key_env": "ANTHROPIC_API_KEY"}},
            {"server": {"base_url": "http://127.0.0.1:9/v1", "key_env": "ANTHROPIC_API_KEY"}}))
        with self.assertRaisesRegex(circuit.CircuitError, "brokered seat cannot name cloud/provider key_env 'ANTHROPIC_API_KEY'"):
            circuit.play(bad, self.out, GODOT)
        self.assertFalse((self.out / "game_config.json").exists(), "rejected before writing/launching the match")
        self.assertFalse((self.out / "game.log").exists(), "the game was never started")
        # Valid mixed match: direct seat keeps ANTHROPIC_API_KEY, broker uses its distinct ephemeral token key_env.
        good = circuit.load_match(self.match(
            direct, brokered,
            {"server": {"key_env": "ANTHROPIC_API_KEY"}},
            {"server": {"base_url": "http://127.0.0.1:9/v1", "key_env": "NB_TEST_BROKER_TOKEN"}}))
        seats = [circuit.make_seat(s, self.out, GODOT) for s in good["seats"]]
        self.assertEqual([s["runtime"].get("mode") for s in seats], ["direct", "brokered"])
        env = circuit.runtime_env(seats, base={"PATH": "/bin", "ANTHROPIC_API_KEY": "sk-ant-direct",
                                               "OPENAI_API_KEY": "sk-openai", "NB_TEST_BROKER_TOKEN": "cbk-mixed",
                                               "CIRCUIT_BROKER_SECRET": "broker-secret"})
        self.assertEqual(env.get("ANTHROPIC_API_KEY"), "sk-ant-direct")
        self.assertEqual(env.get("NB_TEST_BROKER_TOKEN"), "cbk-mixed")
        self.assertEqual([env.get("NEON_BRASS_RUNTIME_KEY_ENV_%d" % i) for i in range(2)],
                         ["ANTHROPIC_API_KEY", "NB_TEST_BROKER_TOKEN"])
        self.assertNotIn("OPENAI_API_KEY", env)
        self.assertNotIn("CIRCUIT_BROKER_SECRET", env)

    def test_hosted_direct_seat_uses_its_named_key_env(self):
        m = circuit.load_match(REPO_ROOT / "circuit" / "matches" / "hosted.json")
        seats = [circuit.make_seat(s, self.out, GODOT) for s in m["seats"]]
        self.assertEqual(seats[0]["runtime"].get("mode"), "direct")
        self.assertEqual(seats[0]["runtime"].get("key_env"), "ANTHROPIC_API_KEY")
        self.assertEqual(seats[0]["controller"].get("type"), "remote_api", "hosted anthropic stays on its native client")
        env = circuit.runtime_env(seats, base={"PATH": "/bin", "ANTHROPIC_API_KEY": "sk-ant-direct",
                                               "OPENAI_API_KEY": "sk-openai", "GEMINI_API_KEY": "gem",
                                               "OPENROUTER_API_KEY": "sk-or", "CIRCUIT_BROKER_SECRET": "broker-secret",
                                               "CIRCUIT_BROKER_URL": "http://127.0.0.1:54321/v1",
                                               "CIRCUIT_BROKER_MATCH_ID": "m1"})
        self.assertEqual(env.get("ANTHROPIC_API_KEY"), "sk-ant-direct", "direct seat keeps its exactly named key env")
        self.assertEqual(env.get("NEON_BRASS_RUNTIME_KEY_ENV_0"), "ANTHROPIC_API_KEY")
        for bad in ("OPENAI_API_KEY", "GEMINI_API_KEY", "OPENROUTER_API_KEY", "CIRCUIT_BROKER_SECRET"):
            self.assertNotIn(bad, env)

    def test_a_model_seat_has_no_endpoint_in_the_config(self):
        s = circuit.make_seat({"seat": 0, "contestant": model("Ada", "ollama")}, self.out, GODOT)
        self.assertNotIn("base_url", s["controller"])
        self.assertNotIn("api_key_env", s["controller"])
        self.assertTrue(s["controller"].get("circuit_runtime_env"))
        self.assertEqual(s["runtime"]["base_url"], "http://127.0.0.1:11434")

    def test_a_live_order_reaches_the_model_and_the_events(self):
        srv = ThreadingHTTPServer(("127.0.0.1", 0), MockModel)
        threading.Thread(target=srv.serve_forever, daemon=True).start()
        self.addCleanup(srv.server_close)
        self.addCleanup(srv.shutdown)
        MockModel.requests = []
        m = circuit.load_match(self.match(script("Ada", "easy"), model("Bo", "openai_compat"), None,
                                          {"coach": "person", "server": {"base_url": f"http://127.0.0.1:{srv.server_address[1]}/v1"}}))
        self.out.mkdir()
        seats = [circuit.make_seat(s, self.out, GODOT) for s in m["seats"]]
        cfg = self.out / "game_config.json"
        cfg.write_text(json.dumps(circuit.game_config(m, seats, self.out, window=True)))
        subprocess.run([GODOT, "--headless", "--path", str(GAME_DIR), "-s", "res://ui/dev/circuit_view_check.gd", "--", f"--config={cfg}",
                        "--order=Attack now."], capture_output=True, text=True, timeout=170, env=circuit.runtime_env(seats))
        told = [e for e in read_jsonl(self.out / "events.jsonl") if e.get("do") == "coach"]
        self.assertEqual([(e["type"], e["sees"], e["text"], e["data"]) for e in told], [("fact", [1], "Bo's coach says: Attack now.", {"note": "Attack now."})])
        self.assertGreaterEqual(told[0]["t"], 2)
        self.assertNotIn("Attack now.", str(MockModel.requests[0]))
        self.assertIn("Attack now.", str(MockModel.requests[-1]))
        rows = list(read_jsonl(self.out / "trace.jsonl"))
        rows[-1]["end_reason"] = "hq"   # as if it had been played to its end
        self.assertEqual([s.get("coached") for s in circuit.build_result(m, rows)["seats"]], [None, True])

    def test_person_plays_through_the_ui(self):
        """The window's own code on Godot's headless display: real input events, no window and no real pointer."""
        m = circuit.load_match(self.match(who("You", {"kind": "person"}), script("Bo", "easy"), {"role": "hackers"}))
        self.out.mkdir()
        seats = [circuit.make_seat(s, self.out, GODOT) for s in m["seats"]]
        cfg = self.out / "game_config.json"
        cfg.write_text(json.dumps(circuit.game_config(m, seats, self.out, window=True)))
        p = subprocess.run([GODOT, "--headless", "--path", str(GAME_DIR), "--", f"--match={cfg}", "--ui-selftest", "--ui-e2e"],
                           capture_output=True, text=True, timeout=900)
        self.assertIn('"ui_selftest":"pass"', p.stdout, p.stdout[-3000:])
        r = circuit.build_result(m, list(read_jsonl(self.out / "trace.jsonl")))
        circuit.write_result(self.out, r)
        self.assertGreater(r["seats"][0]["measures"]["orders_given"], 5)
        self.assertEqual([r["seats"][0]["think_seconds"], r["clock"]], [None, "live"])
        circuit.verify(m, self.out, GODOT)


if __name__ == "__main__":
    unittest.main()
