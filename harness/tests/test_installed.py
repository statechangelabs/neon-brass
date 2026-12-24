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

    def test_refusals_say_the_same_thing(self):
        two = json.loads((MATCHES / "bots.json").read_text(encoding="utf-8"))["seats"]
        for change in ({"game": "chess"}, {"seed": "7"}, {"seats": two[:1]}, {"rules": {"wind": 3}}, {"rules": {"max_ticks": 0}},
                       {"seats": [{**two[0], "role": "mages"}, two[1]]}, {"seats": [{**s, "team": "a"} for s in two]},
                       {"rules": {"teams": "2v2"}}, {"seats": [{**two[0], "coach": "person"}, two[1]]}):
            with self.subTest(change=change):
                f = self.match("bots", **change)
                self.assertEqual(circuit.main(["run", str(f), str(self.dir / "a")]), 1)
                p = in_game("run", f, self.dir / "b")
                self.assertEqual(p.returncode, 1, p.stdout[-500:])
                self.assertIn("error: ", p.stderr)
                self.assertNotIn("SCRIPT ERROR", p.stderr)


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
