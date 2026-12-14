"""Remote API providers (#75, docs/ai.md): whole matches with a seat on each of Anthropic, OpenAI, Google Gemini and
OpenRouter, played headless through the CLI against a mock of the four APIs (no key reaches a real API, nothing is
paid).

Each seat uses its provider's own key variable (ANTHROPIC_API_KEY, OPENAI_API_KEY, GEMINI_API_KEY, OPENROUTER_API_KEY),
set to a fake value for the Godot process only. The test checks that every seat decided through tool calls for the
whole match, that each request had its provider's shape and auth header, that the replay re-runs to the same hash,
and that no key appears in the trace, the replay, its thinking sidecar or the process output: they record only the
variables' names.

Skipped without Godot or with NB_SKIP_GODOT=1.
"""
import json
import os
import subprocess
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import helpers  # noqa: F401  (sets sys.path)
import run_batch
import validate_traces as vt
from common import find_godot, read_jsonl

GODOT = None if os.environ.get("NB_SKIP_GODOT") else find_godot()

KEYS = {"ANTHROPIC_API_KEY": "nbfake-anthropic-41c7", "OPENAI_API_KEY": "nbfake-openai-93d2",
        "GEMINI_API_KEY": "nbfake-gemini-5e08", "OPENROUTER_API_KEY": "nbfake-openrouter-b71f"}
PLAN = "PLAN: hold the base, then scout."


def sse(events):
    return "".join(f"data: {json.dumps(e)}\n\n" for e in events) + "data: [DONE]\n\n"


class MockApis(BaseHTTPRequestHandler):
    """The four APIs' endpoints, each answering every turn with its own wire format: PLAN line + note + wait(150)."""
    requests: list = []

    def log_message(self, *a):
        pass

    def _send(self, body: str, ctype: str = "application/json") -> None:
        b = body.encode()
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(b)))
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(b)

    def do_GET(self):   # the chat client's probe: GET <base>/models
        self._send(json.dumps({"data": [{"id": "mock"}]}))

    def do_POST(self):
        n = int(self.headers.get("Content-Length", 0))
        body = json.loads(self.rfile.read(n) or b"{}")
        MockApis.requests.append({"path": self.path, "headers": dict(self.headers), "body": body})
        note = {"text": "scout at 2:00"}
        wait = {"ticks": 150}
        if self.path == "/v1/messages":   # Anthropic Messages API
            self._send(json.dumps({"stop_reason": "tool_use", "content": [
                {"type": "text", "text": PLAN},
                {"type": "tool_use", "id": "t1", "name": "note", "input": note},
                {"type": "tool_use", "id": "t2", "name": "wait", "input": wait}],
                "usage": {"input_tokens": 1500, "output_tokens": 40}}))
        elif self.path == "/v1/responses":   # OpenAI Responses API
            self._send(json.dumps({"status": "completed", "output": [
                {"type": "reasoning", "summary": [{"type": "summary_text", "text": "Nothing to fight yet."}]},
                {"type": "message", "role": "assistant", "content": [{"type": "output_text", "text": PLAN}]},
                {"type": "function_call", "call_id": "c1", "name": "note", "arguments": json.dumps(note)},
                {"type": "function_call", "call_id": "c2", "name": "wait", "arguments": json.dumps(wait)}],
                "usage": {"input_tokens": 1500, "output_tokens": 40, "output_tokens_details": {"reasoning_tokens": 12}}}))
        elif self.path in ("/v1beta/openai/chat/completions", "/api/v1/chat/completions"):   # Gemini, OpenRouter
            self._send(sse([
                {"choices": [{"delta": {"content": PLAN}}]},
                {"choices": [{"delta": {"tool_calls": [{"index": 0, "id": "a", "function": {"name": "note", "arguments": json.dumps(note)}}]}}]},
                {"choices": [{"delta": {"tool_calls": [{"index": 1, "id": "b", "function": {"name": "wait", "arguments": json.dumps(wait)}}]}}]},
                {"choices": [], "usage": {"prompt_tokens": 1500, "completion_tokens": 40}}]), "text/event-stream")
        else:
            self.send_response(404)
            self.end_headers()


@unittest.skipUnless(GODOT, "godot not available")
class RemoteProvidersMatchTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        run_batch.ensure_imported(GODOT)
        cls.tmp = Path(tempfile.mkdtemp())
        cls.srv = ThreadingHTTPServer(("127.0.0.1", 0), MockApis)
        threading.Thread(target=cls.srv.serve_forever, daemon=True).start()
        cls.url = f"http://127.0.0.1:{cls.srv.server_address[1]}"

    @classmethod
    def tearDownClass(cls):
        cls.srv.shutdown()
        cls.srv.server_close()

    def play(self, name: str, p0: str, p1: str) -> tuple[dict, Path, Path, str]:
        trace, replay = self.tmp / f"{name}.jsonl", self.tmp / f"{name}.replay.json"
        env = dict(os.environ, **KEYS)
        p = subprocess.run(run_batch.godot_cmd(GODOT, [
            "--match=default", "--seed=7", "--max-ticks=2400", "--time-mode=fast", f"--p0={p0}", f"--p1={p1}",
            f"--trace={trace}", f"--replay-out={replay}"]), capture_output=True, text=True, timeout=600, env=env)
        s = run_batch.parse_summary(p.stdout)
        self.assertTrue(p.returncode == 0 and s and "winner" in s, (p.returncode, p.stdout[-2000:], p.stderr[-2000:]))
        return s, trace, replay, p.stdout + p.stderr

    def check_match(self, s: dict, trace: Path, replay: Path, output: str, providers: list[str]) -> None:
        self.assertEqual(s["ticks"], 2400, "the match ran to its end")
        errs, _, _ = vt.validate_trace(trace)
        self.assertEqual(errs, [])
        decs = [d for d in read_jsonl(trace) if d.get("type") == "decision"]
        for player, prov in enumerate(providers):
            mine = [d for d in decs if d["player"] == player]
            self.assertGreaterEqual(len(mine), 5, f"{prov} seat decided all match long")
            for d in mine:
                self.assertTrue(d["raw"]["ok"], f"{prov}: {d['raw'].get('error')}")
                self.assertEqual([c["tool"] for c in d["commands"]], ["note", "wait"], f"{prov} commands from tool calls")
                self.assertEqual(d["raw"]["plan"], "hold the base, then scout.")
        v = run_batch.verify_replay(GODOT, str(replay))
        self.assertTrue(v["ok"], v)
        # Keys never land on disk or in logs; the variables' names do.
        sidecar = Path(str(replay).replace(".replay.json", ".thinking.jsonl"))
        written = trace.read_text() + replay.read_text() + (sidecar.read_text() if sidecar.exists() else "") + output
        for key in KEYS.values():
            self.assertNotIn(key, written)
        head = trace.read_text()
        for prov in providers:
            env = {"anthropic": "ANTHROPIC_API_KEY", "openai": "OPENAI_API_KEY", "gemini": "GEMINI_API_KEY",
                   "openrouter": "OPENROUTER_API_KEY"}[prov]
            self.assertIn(env, head, f"the trace names {prov}'s key variable")

    def test_anthropic_vs_openai(self):
        MockApis.requests = []
        openai = json.dumps({"type": "remote_api", "provider": "openai", "api": "responses", "model": "gpt-6.2-sol", "api_key_env": "OPENAI_API_KEY",
                             "base_url": self.url + "/v1"})
        s, trace, replay, out = self.play("an_vs_oa", f"llm:remote:anthropic:claude-sonnet-5-5@{self.url}", openai)
        self.check_match(s, trace, replay, out, ["anthropic", "openai"])
        an = [r for r in MockApis.requests if r["path"] == "/v1/messages"]
        oa = [r for r in MockApis.requests if r["path"] == "/v1/responses"]
        self.assertTrue(an and oa)
        self.assertEqual(an[0]["headers"].get("x-api-key"), KEYS["ANTHROPIC_API_KEY"])
        self.assertEqual(an[0]["body"]["model"], "claude-sonnet-5-5")
        self.assertEqual(oa[0]["headers"].get("Authorization"), "Bearer " + KEYS["OPENAI_API_KEY"])
        b = oa[0]["body"]
        self.assertEqual([b["model"], b["store"], b["reasoning"]["effort"], b["tool_choice"]], ["gpt-6.2-sol", False, "low", "auto"])
        self.assertTrue(all(t["type"] == "function" and "name" in t for t in b["tools"]))

    def test_gemini_vs_openrouter(self):
        MockApis.requests = []
        s, trace, replay, out = self.play(
            "ge_vs_or", f"llm:remote:gemini:gemini-4-hydrogen@{self.url}/v1beta/openai",
            f"llm:remote:openrouter:anthropic/claude-sonnet-5.5@{self.url}/api/v1")
        self.check_match(s, trace, replay, out, ["gemini", "openrouter"])
        ge = [r for r in MockApis.requests if r["path"] == "/v1beta/openai/chat/completions"]
        orr = [r for r in MockApis.requests if r["path"] == "/api/v1/chat/completions"]
        self.assertTrue(ge and orr)
        self.assertEqual(ge[0]["headers"].get("Authorization"), "Bearer " + KEYS["GEMINI_API_KEY"])
        g = ge[0]["body"]
        self.assertEqual([g["model"], g["reasoning_effort"], "temperature" in g, g["tool_choice"]], ["gemini-4-hydrogen", "low", False, "auto"])
        self.assertEqual(orr[0]["headers"].get("Authorization"), "Bearer " + KEYS["OPENROUTER_API_KEY"])
        self.assertEqual(orr[0]["body"]["model"], "anthropic/claude-sonnet-5.5")


if __name__ == "__main__":
    unittest.main()
