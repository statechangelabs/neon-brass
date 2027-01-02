"""Bot profiles from the harness (harness/profiles.py, docs/profiles.md, #57).

Without Godot: seats by name, round-robin batches, the paid guard, llama-server assignment and result labels.
With Godot (skipped when NB_SKIP_GODOT=1): the game lists the shipped profiles, rejects a bad file with its reason, and
plays a profile against a scripted bot end to end, against a mock OpenAI-compatible server that records what the model
was sent: the profile's prompt arrives in the ORDERS block of the user message, never in the system prompt.
"""
import json
import os
import shutil
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import helpers  # noqa: F401  (sets sys.path)
import profiles
import run_batch
from common import GAME_DIR, controller_label, find_godot

GODOT = None if os.environ.get("NB_SKIP_GODOT") else find_godot()
SHIPPED = GAME_DIR / "ai" / "profiles"


def fake_profile(name, controller, **extra):
    c = dict(controller, profile=name)
    return dict({"name": name, "controller": c, "model": c.get("model", "?"), "prompt": "", "custom_url": False}, **extra)


LOADED = {"profiles": [
    fake_profile("local-a", {"type": "llm", "backend": "ollama", "model": "qwen3:1.7b", "base_url": "http://127.0.0.1:11434"}),
    fake_profile("local-b", {"type": "llm", "backend": "ollama", "model": "qwen3:1.7b", "base_url": "http://127.0.0.1:11434",
                             "mode": "strategy", "strategy": "Rush."}),
    fake_profile("cloud", {"type": "remote_api", "provider": "anthropic", "model": "claude-sonnet-5-5", "api_key_env": "ANTHROPIC_API_KEY"}),
], "errors": [{"file": "/x/broken.md", "error": "the file must start with a '---' line"}]}


class SeatTest(unittest.TestCase):
    def test_profile_and_scripted_seats(self):
        s = profiles.seat("local-b", LOADED)
        self.assertEqual(s["controller"]["strategy"], "Rush.")
        s["controller"]["strategy"] = "changed"
        self.assertEqual(LOADED["profiles"][1]["controller"]["strategy"], "Rush.", "a seat gets its own copy")
        self.assertEqual(profiles.seat("scripted", LOADED)["controller"], {"type": "scripted", "level": "normal"})
        self.assertEqual(profiles.seat("scripted:hard", LOADED)["name"], "scripted:hard")
        with self.assertRaisesRegex(profiles.ProfileError, "scripted levels"):
            profiles.seat("scripted:brutal", LOADED)
        with self.assertRaisesRegex(profiles.ProfileError, "invalid: the file must start"):
            profiles.seat("broken", LOADED)
        with self.assertRaisesRegex(profiles.ProfileError, "no bot profile named 'nobody' .*local-a, local-b, cloud"):
            profiles.seat("nobody", LOADED)

    def test_labels(self):
        self.assertEqual(controller_label(LOADED["profiles"][0]["controller"]), "profile:local-a")
        self.assertEqual(controller_label({"type": "llm", "backend": "ollama", "model": "m"}), "llm:ollama:m", "unchanged without a profile")


class BatchTest(unittest.TestCase):
    def seats(self, *names):
        return [profiles.seat(n, LOADED) for n in names]

    def test_round_robin(self):
        b = profiles.build_batch(self.seats("local-a", "local-b", "scripted:easy"), batch_id="t", seeds=2, seed_start=40)
        self.assertEqual([p["name"] for p in b["pairings"]],
                         ["local-a_vs_local-b", "local-a_vs_scripted-easy", "local-b_vs_scripted-easy"])
        self.assertEqual(b["factions"], [["hackers", "suits"], ["suits", "hackers"]])
        self.assertEqual(b["seeds"], {"start": 40, "count": 2})
        self.assertEqual(b["base_config"], {"max_ticks": 36000, "time_mode": "fast"}, "v1: no ruleset key")
        jobs = run_batch.expand_jobs(b, Path("/tmp/x"))
        self.assertEqual(len(jobs), 3 * 2 * 2)
        self.assertEqual(jobs[0]["labels"], ["profile:local-a", "profile:local-b"])
        self.assertEqual(jobs[0]["config"]["players"][1]["controller"]["strategy"], "Rush.")

    def test_options_and_guards(self):
        b = profiles.build_batch(self.seats("local-a", "local-b"), batch_id="t", ruleset="v2", max_ticks=6000, map_="pool")
        self.assertEqual(b["base_config"], {"max_ticks": 6000, "time_mode": "fast", "ruleset": "v2", "map": "pool"})
        with self.assertRaisesRegex(profiles.ProfileError, "paid per decision"):
            profiles.build_batch(self.seats("local-a", "cloud"), batch_id="t")
        self.assertEqual(len(profiles.build_batch(self.seats("local-a", "cloud"), batch_id="t", allow_paid=True)["pairings"]), 1)
        with self.assertRaisesRegex(profiles.ProfileError, "named twice"):
            profiles.build_batch(self.seats("local-a", "local-a"), batch_id="t")
        with self.assertRaisesRegex(profiles.ProfileError, "at least two"):
            profiles.build_batch(self.seats("local-a"), batch_id="t")

    def test_llama_servers(self):
        tmp = Path(tempfile.mkdtemp())
        gguf = tmp / "m.gguf"
        gguf.write_bytes(b"GGUF")
        ls = {"type": "llm", "backend": "llama_server", "model": "m", "base_url": "http://127.0.0.1:8080"}
        loaded = {"profiles": [fake_profile("p1", ls, gguf=str(gguf)), fake_profile("p2", ls, gguf=str(gguf)),
                               fake_profile("own", dict(ls, base_url="http://10.0.0.5:8080"), custom_url=True),
                               fake_profile("gone", ls, gguf=str(tmp / "missing.gguf"))], "errors": []}
        seats = [profiles.seat(n, loaded) for n in ("p1", "p2", "own")]
        b = profiles.build_batch(seats, batch_id="t")
        self.assertEqual(b["llama_servers"], [{"gguf": str(gguf), "port": 18090, "ctx": 8192},
                                              {"gguf": str(gguf), "port": 18091, "ctx": 8192}], "one server per profile")
        p0 = b["pairings"][0]
        self.assertEqual([p0["p0"]["base_url"], p0["p1"]["base_url"]], ["http://127.0.0.1:18090", "http://127.0.0.1:18091"])
        self.assertEqual(b["pairings"][1]["p1"]["base_url"], "http://10.0.0.5:8080", "a profile's own server is used as is")
        self.assertEqual(seats[0]["controller"]["base_url"], "http://127.0.0.1:8080", "the seats themselves are not changed")
        with self.assertRaisesRegex(profiles.ProfileError, "not on disk"):
            profiles.build_batch([profiles.seat("gone", loaded), profiles.seat("p1", loaded)], batch_id="t")
        shutil.rmtree(tmp)


class MockModel(BaseHTTPRequestHandler):
    """OpenAI-compatible /v1 endpoint: every turn is 'PLAN: holding.' plus wait(200). Records each request body."""
    requests: list = []
    headers: list = []
    paths: list = []

    def log_message(self, *a):
        pass

    def _send(self, body: bytes, ctype: str) -> None:
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        self._send(json.dumps({"data": [{"id": "mock"}]}).encode(), "application/json")

    def do_POST(self):
        n = int(self.headers.get("Content-Length", 0))
        MockModel.requests.append(json.loads(self.rfile.read(n) or b"{}"))
        MockModel.headers.append(dict(self.headers))
        MockModel.paths.append(self.path)
        ev = [{"choices": [{"delta": {"content": "PLAN: holding."}}]},
              {"choices": [{"delta": {"tool_calls": [{"index": 0, "id": "w", "function": {"name": "wait", "arguments": "{\"ticks\": 200}"}}]}}]},
              {"choices": [], "usage": {"prompt_tokens": 900, "completion_tokens": 20}}]
        body = "".join(f"data: {json.dumps(e)}\n\n" for e in ev) + "data: [DONE]\n\n"
        self._send(body.encode(), "text/event-stream")


@unittest.skipUnless(GODOT, "godot not available")
class GodotProfilesTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        run_batch.ensure_imported(GODOT)
        cls.tmp = Path(tempfile.mkdtemp())

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp, ignore_errors=True)

    def test_shipped_profiles(self):
        got = profiles.load_profiles(GODOT, [str(SHIPPED)])
        self.assertEqual(got["errors"], [])
        by = {p["name"]: p for p in got["profiles"]}
        self.assertEqual(sorted(by), ["qwen3-plain", "qwen3-rusher", "sonnet-plain", "sonnet-rusher"])
        self.assertEqual(by["qwen3-plain"]["controller"]["model"], by["qwen3-rusher"]["controller"]["model"])
        self.assertEqual([by["qwen3-rusher"]["kind"], by["sonnet-rusher"]["kind"]], ["local", "network"])
        for p in by.values():
            c = p["controller"]
            self.assertEqual([c["prompt"], c["max_commands"], c["advisor"], c["profile"]], ["rules", 12, False, p["name"]])

    def test_bad_file(self):
        bad = self.tmp / "bad-bot.md"
        bad.write_text("---\nname: bad-bot\nmodel: qwen3-1.7b\nmode: benchmark\n---\nRush.\n")
        r = profiles.check_file(GODOT, str(bad))
        self.assertFalse(r["ok"])
        self.assertIn("ignores the prompt", r["error"])
        self.assertEqual(profiles.main(["validate", str(bad)]), 1)
        self.assertEqual(profiles.main(["validate", str(SHIPPED / "qwen3-rusher.md")]), 0)

    def test_match_end_to_end(self):
        srv = ThreadingHTTPServer(("127.0.0.1", 0), MockModel)
        threading.Thread(target=srv.serve_forever, daemon=True).start()
        MockModel.requests = []
        try:
            d = self.tmp / "profiles"
            d.mkdir()
            (d / "mock-holder.md").write_text(
                "---\nname: mock-holder\nmodel: openai_compat:mock\n"
                f"base_url: http://127.0.0.1:{srv.server_address[1]}/v1\n---\n"
                "<!-- not sent -->\nHold the line at your base.\n")
            rc = profiles.main(["match", "mock-holder", "scripted:easy", "--dir", str(d), "--max-ticks", "600",
                                "--out", str(self.tmp / "out"), "--batch-id", "e2e", "--parallel", "2", "--no-import"])
            self.assertEqual(rc, 0)
            stats = json.loads((self.tmp / "out" / "e2e" / "stats.json").read_text())
            self.assertEqual(stats["ok"], 2)
            self.assertEqual(stats["by_controller"]["profile:mock-holder"]["matches"], 2)
            self.assertGreater(stats["by_controller"]["profile:mock-holder"]["decisions"], 0)
            self.assertTrue(MockModel.requests, "the model was called")
            for req in MockModel.requests:
                system, user = req["messages"][0]["content"], req["messages"][1]["content"]
                self.assertNotIn("Hold the line", str(system), "the prompt never enters the system prompt")
                self.assertIn("ORDERS FROM YOUR PLAYER", str(user))
                self.assertIn("- Strategy: Hold the line at your base.", str(user))
                self.assertNotIn("not sent", str(user))
        finally:
            srv.shutdown()
            srv.server_close()


if __name__ == "__main__":
    unittest.main()
