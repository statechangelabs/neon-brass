"""Online matches end to end (docs/online.md, #74): two headless game clients play through a local copy of the match
server (the real Worker under `wrangler dev`) and must agree on everything.

Scenarios, run at the same time in setUpClass:
  code        a match code, scripted hard vs easy, played to the end at 20x; the joiner drops its connection once and
              reconnects. Both clients: same winner, tick and final state hash; the server confirms they agree; both
              replays verify to that hash with identical actions; each trace records both seats; no secret from the
              creator's controller config appears in anything it sent.
  forfeit     quick match; one player leaves at tick 400; the other wins by forfeit.
  disconnect  a match code; the joiner drops and stays offline past the reconnect window (4 s here); the creator wins
              by disconnect, the dropped client ends too, nobody hangs.
  bad_code    joining a code nobody made is refused with a message.
  model       a model seat (a mock OpenAI-compatible server that takes 2 s per turn) against a scripted bot: the
              model's turns never hold up the other player's game, and both clients still agree to the end.

Needs Godot and npx (wrangler@4 is fetched on first use). NB_SKIP_GODOT=1 or NB_SKIP_ONLINE=1 skips it.
NB_ONLINE_RUNTIME=node uses the local Node host and also exercises four seats and real process restarts.
"""
import json
import os
import shutil
import socket
import subprocess
import tempfile
import threading
import time
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import helpers  # noqa: F401
import run_batch
from common import find_godot

REPO = Path(__file__).resolve().parents[2]
GAME = REPO / "game"
SERVER_DIR = REPO / "web" / "online"
GODOT = None if (os.environ.get("NB_SKIP_GODOT") or os.environ.get("NB_SKIP_ONLINE")) else find_godot()
NPX = shutil.which("npx")
NODE = os.environ.get("NB_ONLINE_RUNTIME", "worker") == "node"
CANARY = "sk-canary-0f9e8d7c6b5a"
GRACE_MS = 4000
MODEL_SECS = 2.0


class SlowModel(BaseHTTPRequestHandler):
    """OpenAI-compatible /v1 endpoint that thinks for MODEL_SECS, then says 'PLAN: holding.' and calls wait(40)."""
    calls = 0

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
        self.rfile.read(int(self.headers.get("Content-Length", 0)))
        SlowModel.calls += 1
        time.sleep(MODEL_SECS)
        ev = [{"choices": [{"delta": {"content": "PLAN: holding."}}]},
              {"choices": [{"delta": {"tool_calls": [{"index": 0, "id": "w", "function": {"name": "wait", "arguments": "{\"ticks\": 40}"}}]}}]},
              {"choices": [], "usage": {"prompt_tokens": 900, "completion_tokens": 20}}]
        self._send(("".join(f"data: {json.dumps(e)}\n\n" for e in ev) + "data: [DONE]\n\n").encode(), "text/event-stream")


def free_port() -> int:
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def client_cmd(*args) -> list[str]:
    return [GODOT, "--headless", "--audio-driver", "Dummy", "--path", str(GAME), "-s", "res://runner/online_cli.gd", "--", *args]


def events(path: Path) -> list[dict]:
    out = []
    for line in path.read_text(errors="replace").splitlines():
        line = line.strip()
        if line.startswith("{") and '"event"' in line:
            try:
                out.append(json.loads(line))
            except json.JSONDecodeError:
                pass
    return out


def result(path: Path) -> dict:
    ev = [e for e in events(path) if e.get("event") in ("result", "error")]
    return ev[-1] if ev else {"event": "missing", "log": path.read_text(errors="replace")[-3000:]}


@unittest.skipUnless(GODOT and (NODE or NPX), "Godot or the test server is not available")
class OnlineMatchTest(unittest.TestCase):
    @classmethod
    def _start_server(cls, label):
        cls.server_log = cls.tmp / f"{label}.log"
        cls._server_out = open(cls.server_log, "w")
        state = str(cls.tmp / "state")
        if NODE:
            cmd = ["node", str(REPO / "online-server/server.js"), "--port", str(cls.port), "--state", state]
        else:
            cmd = [NPX, "--yes", "wrangler@4", "dev", "--port", str(cls.port), "--ip", "127.0.0.1",
                   "--var", f"NB_GRACE_MS:{GRACE_MS}", "--persist-to", state]
        cls.server = subprocess.Popen(cmd, cwd=SERVER_DIR, stdout=cls._server_out, stderr=subprocess.STDOUT,
                                      env=dict(os.environ, NB_GRACE_MS=str(GRACE_MS)), stdin=subprocess.DEVNULL)
        deadline = time.time() + 120
        while time.time() < deadline and "Ready on" not in cls.server_log.read_text(errors="replace"):
            if cls.server.poll() is not None:
                break
            time.sleep(0.5)
        if "Ready on" not in cls.server_log.read_text(errors="replace"):
            cls._stop_server()
            if NODE:
                raise RuntimeError(cls.server_log.read_text(errors="replace")[-1000:])
            raise unittest.SkipTest("wrangler dev did not start (offline?): " + cls.server_log.read_text(errors="replace")[-500:])

    @classmethod
    def setUpClass(cls):
        run_batch.ensure_imported(GODOT)
        cls.tmp = Path(tempfile.mkdtemp(prefix="nb_online_"))
        cls.port = free_port()
        cls._start_server("server")
        cls.addClassCleanup(cls._stop_server)
        url = f"ws://127.0.0.1:{cls.port}"
        t = cls.tmp
        cls.model_srv = ThreadingHTTPServer(("127.0.0.1", 0), SlowModel)
        threading.Thread(target=cls.model_srv.serve_forever, daemon=True).start()
        model_seat = json.dumps({"type": "llm", "backend": "openai_compat", "model": "mock", "max_think_ms": 8000,
                                 "base_url": f"http://127.0.0.1:{cls.model_srv.server_address[1]}/v1"})
        secret_seat = json.dumps({"type": "scripted", "level": "hard", "api_key": CANARY, "api_key_env": "NB_CANARY_ENV",
                                  "base_url": "http://10.9.8.7:1234/v1"})
        os.environ["NB_CANARY_ENV"] = CANARY
        runs = {
            "code_a": client_cmd(f"--server={url}", "--create", f"--p={secret_seat}", "--faction=hackers", "--seed=7",
                                 "--speed=20", "--input-delay=20", f"--code-file={t / 'code.txt'}", f"--out={t / 'code'}",
                                 f"--frames={t / 'code_a.frames'}", "--timeout=240"),
            "code_b": client_cmd(f"--server={url}", f"--join-file={t / 'code.txt'}", "--p=scripted:easy", "--faction=suits",
                                 f"--out={t / 'code'}", f"--frames={t / 'code_b.frames'}", "--drop-at=1500",
                                 "--offline-secs=1", "--timeout=240"),
            "quick_a": client_cmd(f"--server={url}", "--quick", "--p=scripted:normal", f"--out={t / 'quick'}", "--timeout=120"),
            "quick_b": client_cmd(f"--server={url}", "--quick", "--p=scripted:normal", "--faction=suits",
                                  f"--out={t / 'quick'}", "--leave-at=400", "--timeout=120"),
            "drop_a": client_cmd(f"--server={url}", "--create", "--p=scripted:normal", "--speed=4",
                                 f"--code-file={t / 'drop_code.txt'}", f"--out={t / 'drop'}", "--timeout=120"),
            "drop_b": client_cmd(f"--server={url}", f"--join-file={t / 'drop_code.txt'}", "--p=scripted:normal",
                                 f"--out={t / 'drop'}", "--drop-at=300", "--offline-secs=30", "--timeout=120"),
            "model_a": client_cmd(f"--server={url}", "--create", f"--p={model_seat}", "--speed=4", "--max-ticks=1200",
                                  f"--code-file={t / 'model_code.txt'}", f"--out={t / 'model'}", "--timeout=120"),
            "model_b": client_cmd(f"--server={url}", f"--join-file={t / 'model_code.txt'}", "--p=scripted:easy",
                                  "--faction=suits", f"--out={t / 'model'}", "--timeout=120"),
            "bad": client_cmd(f"--server={url}", "--join=ZZZZZZ", "--p=scripted:easy", "--timeout=60"),
        }
        cls.logs, cls.elapsed = {}, {}
        if NODE:
            # Keep the local run to one match at a time, including on a busy development machine.
            for scenario in ("code", "quick", "drop", "model", "bad"):
                cls._play({name: cmd for name, cmd in runs.items() if name.split("_")[0] == scenario})
        else:
            cls._play(runs)
        # A match of three (docs/online.md): the third player leaves, the other two play on. After the others, so that
        # fewer copies of the game run at once.
        three = [f"--out={t / 'three'}", "--timeout=200"]
        cls._play({
            "three_a": client_cmd(f"--server={url}", "--create", "--p=scripted:normal", "--seats=3", "--speed=10", "--input-delay=20", "--max-ticks=1500",
                                  f"--code-file={t / 'three_code.txt'}", *three),
            "three_b": client_cmd(f"--server={url}", f"--join-file={t / 'three_code.txt'}", "--p=scripted:easy", "--faction=suits", "--drop-at=300",
                                  "--offline-secs=1", *three),
            "three_c": client_cmd(f"--server={url}", f"--join-file={t / 'three_code.txt'}", "--p=scripted:easy", "--leave-at=700", *three),
        })
        if NODE:
            cls._seats(url, "four", 4)
            for count in (2, 3, 4):
                cls._seats(url, f"restart{count}", count, restart=True)
        cls.res = {name: result(path) for name, path in cls.logs.items()}

    @classmethod
    def _seats(cls, url, label, count, restart=False):
        code = cls.tmp / f"{label}.txt"
        players = {}
        for i in range(count):
            args = (["--create", f"--code-file={code}", f"--seats={count}", "--seed=7", "--speed=6",
                     "--max-ticks=1800", "--input-delay=20"] if i == 0 else [f"--join-file={code}"])
            if i == count - 1:
                args += ["--drop-at=200", "--offline-secs=1"]
            players[f"{label}_{i}"] = client_cmd(f"--server={url}", f"--out={cls.tmp / label}", "--p=scripted:normal",
                                                  "--debug", "--timeout=120", *args)
        cls._play(players, restart=label if restart else None)

    @classmethod
    def _play(cls, runs: dict, restart=None) -> None:
        t = cls.tmp
        procs, outs = {}, []
        for name, cmd in runs.items():
            cls.logs[name] = t / f"{name}.log"
            outs.append(open(cls.logs[name], "w"))
            procs[name] = subprocess.Popen(cmd, stdout=outs[-1], stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL)
            if name == "quick_a":
                time.sleep(1.0)   # quick_a waits in the queue first, so it gets seat 0
        t0 = time.time()
        if restart:
            # Wait for progress *after* the reconnect. Reuse both port and saved room metadata.
            while time.time() - t0 < 100 and all(p.poll() is None for p in procs.values()):
                if all(any(e.get("tick", 0) >= 500 for e in events(cls.logs[name])) for name in runs):
                    cls._stop_server()
                    cls._start_server(restart)
                    break
                time.sleep(0.1)
        for name, p in procs.items():
            try:
                p.wait(timeout=max(1, 300 - (time.time() - t0)))
            except subprocess.TimeoutExpired:
                p.kill()
            cls.elapsed[name] = time.time() - t0
        for f in outs:
            f.close()

    @classmethod
    def _stop_server(cls):
        if cls.server.poll() is None:
            cls.server.terminate()
            try:
                cls.server.wait(timeout=10)
            except subprocess.TimeoutExpired:
                cls.server.kill()
        cls._server_out.close()

    @classmethod
    def tearDownClass(cls):
        cls.model_srv.shutdown()
        cls.model_srv.server_close()
        os.environ.pop("NB_CANARY_ENV", None)

    def _result(self, name: str) -> dict:
        r = self.res[name]
        self.assertEqual(r.get("event"), "result", f"{name}: {json.dumps(r)[:3000]}")
        return r

    def test_code_match_both_clients_agree_to_the_end(self):
        a, b = self._result("code_a"), self._result("code_b")
        self.assertEqual((a["seat"], b["seat"]), (0, 1))
        self.assertFalse(a["off_board"] or b["off_board"], (a, b))
        self.assertIn(a["winner"], (0, 1, 2))
        for k in ("winner", "reason", "ticks", "final_hash_hex"):
            self.assertEqual(a[k], b[k], k)
        self.assertGreater(a["ticks"], 1000)
        for r in (a, b):
            self.assertEqual(r["server_end"].get("reason"), "finished", r["server_end"])
            self.assertTrue(r["server_end"].get("agree"), r["server_end"])
        self.assertEqual(b["drops"], 1)
        # Both replays re-simulate to the same final state, from the same actions.
        reps = []
        for r in (a, b):
            p = subprocess.run(run_batch.godot_cmd(GODOT, [f"--verify-replay={r['replay']}"]), capture_output=True,
                               text=True, timeout=300)
            v = run_batch.parse_summary(p.stdout)
            self.assertTrue(v and v.get("ok"), p.stdout[-2000:])
            self.assertEqual(v["got"], a["final_hash_hex"])
            reps.append(json.loads(Path(r["replay"]).read_text()))
        self.assertEqual(reps[0]["actions"], reps[1]["actions"])
        self.assertEqual(reps[0]["config"]["online"]["code"], reps[1]["config"]["online"]["code"])
        # Each trace records both seats: its own decisions and the other seat's commands (controller "online").
        for r, me in ((a, 0), (b, 1)):
            seats = {}
            for line in Path(r["trace"]).read_text().splitlines():
                d = json.loads(line)
                if d["type"] == "decision":
                    seats.setdefault(d["player"], set()).add(d["controller"])
            self.assertEqual(seats.get(me), {"scripted"}, seats)
            self.assertEqual(seats.get(1 - me), {"online"}, seats)
        # Nothing secret from the creator's controller left its machine.
        for name in ("code_a", "code_b"):
            sent = (self.tmp / f"{name}.frames").read_text()
            self.assertGreater(len(sent), 1000)
            for secret in (CANARY, "NB_CANARY_ENV", "10.9.8.7", "api_key"):
                self.assertNotIn(secret, sent, name)

    def test_quick_match_and_forfeit(self):
        a, b = self._result("quick_a"), self._result("quick_b")
        self.assertEqual(a["code"], b["code"])
        self.assertEqual({a["seat"], b["seat"]}, {0, 1})
        self.assertEqual(a["reason"], "forfeit")
        self.assertEqual(a["winner"], a["seat"])
        self.assertEqual(b["reason"], "forfeit")
        self.assertEqual(b["winner"], a["seat"])
        self.assertEqual(a["server_end"].get("reason"), "forfeit")

    def test_disconnect_past_the_window_ends_the_match(self):
        a, b = self._result("drop_a"), self._result("drop_b")
        self.assertEqual(a["reason"], "disconnect")
        self.assertEqual(a["winner"], 0)
        self.assertEqual(a["server_end"].get("reason"), "disconnect")
        self.assertEqual(b["reason"], "disconnect")
        self.assertEqual(b["winner"], 0)
        self.assertLess(self.elapsed["drop_b"], 120)

    def test_model_turns_do_not_stall_the_other_player(self):
        a, b = self._result("model_a"), self._result("model_b")
        for k in ("winner", "reason", "ticks", "final_hash_hex"):
            self.assertEqual(a[k], b[k], k)
        self.assertEqual(a["ticks"], 1200)
        self.assertTrue(a["server_end"].get("agree"), a["server_end"])
        decisions = [json.loads(line) for line in Path(a["trace"]).read_text().splitlines()]
        llm = [d for d in decisions if d["type"] == "decision" and d["player"] == 0 and d["controller"] == "llm"]
        self.assertGreaterEqual(len(llm), 2, "the model seat played")
        self.assertGreaterEqual(SlowModel.calls, 2)
        # A model turn takes MODEL_SECS; neither game ever waited anywhere near that long for the other.
        for r in (a, b):
            self.assertLess(r["max_wait_secs"], MODEL_SECS / 2, r)

    def test_three_players_one_leaves_and_the_others_play_on(self):
        a, b, c = (self._result(f"three_{x}") for x in "abc")
        self.assertEqual({a["seat"], b["seat"], c["seat"]}, {0, 1, 2})
        self.assertEqual(c["reason"], "forfeit")
        for k in ("winner", "reason", "ticks", "final_hash_hex"):
            self.assertEqual(a[k], b[k], k)
        self.assertEqual([a["ticks"], a["reason"], b["drops"]], [1500, "tick_cap", 1])
        self.assertTrue(a["server_end"].get("agree"), a["server_end"])
        rep = json.loads(Path(a["replay"]).read_text())
        gone = [x for x in rep["actions"] if x["cmd"]["tool"] == "surrender"]
        self.assertEqual([x["player"] for x in gone], [c["seat"]], "the server took the leaver out")
        self.assertEqual(rep["places"][c["seat"]], 3)

    def test_unknown_code_is_refused(self):
        r = self.res["bad"]
        self.assertEqual(r.get("event"), "error", r)
        self.assertEqual(r.get("error"), "no_such_code", r)
        self.assertIn("code", r.get("message", ""))

    @unittest.skipUnless(NODE, "local Node integration")
    def test_four_seats_catch_up_and_agree(self):
        players = [self._result(f"four_{i}") for i in range(4)]
        self.assertEqual({p["seat"] for p in players}, set(range(4)))
        self.assertEqual(players[-1]["drops"], 1)
        self.assertEqual({p["ticks"] for p in players}, {1800})
        self.assertEqual(len({p["final_hash_hex"] for p in players}), 1)
        self.assertTrue(all(p["server_end"].get("agree") for p in players), players)
        self.assertTrue(any(e.get("connection") == "ok" for e in events(self.logs["four_3"])))

    @unittest.skipUnless(NODE, "requires control of the local Node process")
    def test_restart_after_catch_up_has_no_winner(self):
        for count in (2, 3, 4):
            with self.subTest(seats=count):
                names = [f"restart{count}_{i}" for i in range(count)]
                players = [self._result(name) for name in names]
                self.assertEqual({p["seat"] for p in players}, set(range(count)))
                self.assertEqual(players[-1]["drops"], 1)
                self.assertTrue(any(e.get("connection") == "ok" for e in events(self.logs[names[-1]])))
                for p in players:
                    self.assertGreaterEqual(p["ticks"], 500)
                    self.assertEqual(p["reason"], "server restarted", p)
                    self.assertTrue(p["off_board"])
                    self.assertEqual(p["server_end"].get("winner"), -1)


if __name__ == "__main__":
    unittest.main()
