"""The Circuit's commands inside the game (game/runner/circuit.gd), which an installed copy uses, against
harness/circuit.py: the same match files must give the same matches. Needs Godot, and an imported project."""
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import circuit  # noqa: E402
from common import GAME_DIR, REPO_ROOT, find_godot, read_jsonl  # noqa: E402

GODOT = find_godot(None)
MATCHES = REPO_ROOT / "circuit" / "matches"
SHORT = 1200   # ticks: a minute of the game


def in_game(command, match, out):
    return subprocess.run([GODOT, "--headless", "--path", str(GAME_DIR), "--", "circuit", command, str(match), str(out)],
                          capture_output=True, text=True, timeout=300)


@unittest.skipUnless(GODOT, "needs Godot")
class Installed(unittest.TestCase):
    def setUp(self):
        t = tempfile.TemporaryDirectory()
        self.addCleanup(t.cleanup)
        self.dir = Path(t.name).resolve()   # macOS has two names for its temporary folder

    def match(self, name, **change):
        m = json.loads((MATCHES / f"{name}.json").read_text(encoding="utf-8"))
        m["rules"] = {**(m.get("rules") or {}), "max_ticks": SHORT}
        m.setdefault("seed", "9f2c41d07b3e8a65d1f0c27be4935a18")
        m.update(change)
        f = self.dir / f"{name}.json"
        f.write_text(json.dumps(m), encoding="utf-8")
        return f

    def same(self, name, **change):
        f = self.match(name, **change)
        a, b = self.dir / "harness", self.dir / "game"
        self.assertEqual(circuit.main(["run", str(f), str(a)]), 0)
        p = in_game("run", f, b)
        self.assertEqual(p.returncode, 0, p.stderr[-2000:])
        result = [json.loads((d / "result.json").read_text(encoding="utf-8")) for d in (a, b)]
        self.assertEqual(*result)
        self.assertEqual(*[list(read_jsonl(d / "events.jsonl")) for d in (a, b)])
        # Each finds the other's match in order.
        self.assertEqual(circuit.main(["verify", str(f), str(b)]), 0)
        p = in_game("verify", f, a)
        self.assertEqual(p.returncode, 0, p.stderr[-2000:])
        return result[0], f, b

    def test_two_bots_and_a_changed_replay_is_noticed(self):
        _, f, out = self.same("bots")
        replay = json.loads((out / "replay.json").read_text(encoding="utf-8"))
        replay["actions"] = replay["actions"][:-1]
        (out / "replay.json").write_text(json.dumps(replay), encoding="utf-8")
        self.assertNotEqual(in_game("verify", f, out).returncode, 0)

    def test_four_alone(self):
        self.assertEqual(len(self.same("melee", rules={"max_ticks": SHORT // 2})[0]["seats"]), 4)

    def test_two_against_two(self):
        self.assertEqual(len({s["team"] for s in self.same("teams", rules={**json.loads((MATCHES / "teams.json").read_text(encoding="utf-8")).get("rules", {}), "max_ticks": SHORT // 2})[0]["seats"]}), 2)

    def test_dealt_roles(self):
        m = json.loads((MATCHES / "melee.json").read_text(encoding="utf-8"))
        for s in m["seats"]:
            s.pop("role", None)
        self.same("melee", seats=m["seats"], rules={"max_ticks": SHORT // 4})

    def test_profiles_and_config_of_models(self):
        """No model is asked: the match is only prepared, by a config that both must write alike."""
        m = json.loads((MATCHES / "local-models.json").read_text(encoding="utf-8"))
        for s in m["seats"]:   # nobody listens there, so the match is over at once or full of missed turns
            s["server"] = {"base_url": "http://127.0.0.1:9"}
        f = self.match("local-models", seats=m["seats"], rules={"max_ticks": 100})
        out = {}
        for d, run in (("harness", lambda o: circuit.main(["run", str(f), str(o)])), ("game", lambda o: in_game("run", f, o).returncode)):
            run(self.dir / d)
            cfg = json.loads((self.dir / d / "game_config.json").read_text(encoding="utf-8").replace(str(self.dir / d), "OUT"))
            out[d] = (cfg, [p.read_text(encoding="utf-8") for p in sorted((self.dir / d / "profiles").iterdir())])
        self.maxDiff = None
        for seat in range(2):
            self.assertEqual(*[out[d][0]["players"][seat] for d in ("harness", "game")])
        self.assertEqual(out["harness"], out["game"])

    def test_every_way_to_end_gives_the_same_result(self):
        """From finished traces, because a short match is never decided."""
        def decision(player, commands, results, **more):
            return {"type": "decision", "player": player, "commands": commands, "results": results, "latency_ms": 100, **more}
        four = {"winners": [2], "winner": 2, "places": [3, 2, 1, 3]}
        ends = {
            "hq": ("bots", {}, {"winner": 1}),
            "mast": ("bots", {}, {"winner": 0}),
            "surrender": ("bots", {}, {"winner": 0}),
            "elimination": ("melee", {}, four),   # seats 0 and 3 went out together
            "hq of a team": ("teams", {}, {"winners": [0, 1], "winner": 0, "places": [1, 1, 3, 3]}),
            "tick_cap": ("bots", {}, {"winner": 2}),   # a draw
        }
        folders = {}
        for name, (file, change, end) in ends.items():
            folders[name] = self.dir / name.replace(" ", "-")
            folders[name].mkdir()
            f = self.match(file, **change)
            n = len(json.loads(f.read_text(encoding="utf-8"))["seats"])
            f.rename(folders[name] / "match.json")
            rows = [{"type": "match_start", "map_name": "the map", "time_mode": "charged"},
                    decision(0, [{"tool": "wait"}, {"tool": "train"}, {"tool": "move"}], [{"ok": True}, {"ok": True}, {"ok": False}]),
                    decision(1, [], []),
                    {"type": "match_end", "end_reason": name.split()[0], "ticks": 24680, "final_hash_hex": "ab12",
                     "stats": {str(p): {k: p + 1 for k in circuit.GAME["measures"]} for p in range(n)}, **end}]
            (folders[name] / "trace.jsonl").write_text("".join(json.dumps(r) + "\n" for r in rows), encoding="utf-8")
        p = subprocess.run([GODOT, "--headless", "--path", str(GAME_DIR), "-s", str(Path(__file__).with_name("build_result.gd")), "--",
                            *map(str, folders.values())], capture_output=True, text=True, timeout=120)
        self.assertNotIn("SCRIPT ERROR", p.stderr)
        self.maxDiff = None
        for name, d in folders.items():
            with self.subTest(end=name):
                there = circuit.build_result(circuit.load_match(d / "match.json"), list(read_jsonl(d / "trace.jsonl")))
                self.assertEqual(there, json.loads((d / "built.json").read_text(encoding="utf-8")))
                self.assertEqual(name != "tick_cap", " drew " not in there["headline"])

    def test_refusals_say_the_same_thing(self):
        two = json.loads((MATCHES / "bots.json").read_text(encoding="utf-8"))["seats"]
        for change in ({"game": "chess"}, {"seed": "7"}, {"seats": two[:1]}, {"rules": {"wind": 3}}, {"rules": {"max_ticks": 0}},
                       {"seats": [{**two[0], "role": "mages"}, two[1]]}, {"seats": [{**s, "team": "a"} for s in two]},
                       {"rules": {"teams": "2v2"}}, {"seats": [{**two[0], "coach": "person"}, two[1]]},
                       *({"seats": [{**two[0], "contestant": {k: v for k, v in two[0]["contestant"].items() if k != gone}}, two[1]]} for gone in ("id", "version", "name", "player"))):
            with self.subTest(change=change):
                f = self.match("bots", **change)
                self.assertEqual(circuit.main(["run", str(f), str(self.dir / "a")]), 1)
                p = in_game("run", f, self.dir / "b")
                self.assertEqual(p.returncode, 1, p.stdout[-500:])
                self.assertIn("error: ", p.stderr)
                self.assertNotIn("SCRIPT ERROR", p.stderr)
                self.assertFalse((self.dir / "b" / "trace.jsonl").exists(), "it was played all the same")


class Description(unittest.TestCase):
    def test_it_starts_the_app_and_nothing_else(self):
        sys.path.insert(0, str(REPO_ROOT / "scripts"))
        import circuit_installed
        game = json.loads((REPO_ROOT / "circuit.json").read_text(encoding="utf-8"))
        there = circuit_installed.installed(game, "Neon Brass")
        self.assertEqual(sorted(there["commands"]), ["replay", "run", "verify", "window"])
        for command in there["commands"].values():
            self.assertEqual(command[0], "../MacOS/Neon Brass")
        self.assertEqual({**there, "commands": 0}, {**{k: v for k, v in game.items() if k != "poster"}, "commands": 0})


if __name__ == "__main__":
    unittest.main()
