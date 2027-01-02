"""Circuit adoption (docs/circuit.md): the bundled circuit.json and the Save to Circuit serializer."""
import importlib.util
import json
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

import helpers  # noqa: F401
from common import GAME_DIR, REPO_ROOT, find_godot

GODOT = None if os.environ.get("NB_SKIP_GODOT") else find_godot()
SCRIPTS = REPO_ROOT / "scripts"


def load_script(name: str):
    spec = importlib.util.spec_from_file_location(name, SCRIPTS / (name + ".py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


class BundleDescriptionTest(unittest.TestCase):
    def test_root_circuit_json_is_ready_for_a_bundle(self):
        game = json.loads((REPO_ROOT / "circuit.json").read_text(encoding="utf-8"))
        self.assertEqual(game["circuit"], 1)
        self.assertEqual(game["game"], "neon-brass")
        self.assertIn("openai_compat", game["services"])
        self.assertIn("replay.json", game["verify_from"])
        self.assertIn("max_tokens", game["takes"])

    def test_bundle_script_puts_circuit_json_in_the_mac_app(self):
        text = (SCRIPTS / "desktop_bundle.sh").read_text(encoding="utf-8")
        self.assertIn("Contents/Resources/circuit.json", text)
        self.assertIn("Neon Brass.app", text)
        self.assertIn("codesign --verify --deep --strict", text)

    def test_desktop_check_accepts_only_a_valid_bundled_circuit_json(self):
        desktop_check = load_script("desktop_check")
        root = json.loads((REPO_ROOT / "circuit.json").read_text(encoding="utf-8"))
        tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, tmp, ignore_errors=True)
        path = tmp / "circuit.json"
        path.write_text(json.dumps(root), encoding="utf-8")
        self.assertEqual(desktop_check.circuit_problem(str(path)), "")
        bad = dict(root, services=[s for s in root["services"] if s != "openai_compat"])
        path.write_text(json.dumps(bad), encoding="utf-8")
        self.assertIn("openai_compat", desktop_check.circuit_problem(str(path)))
        self.assertIn("circuit.json", desktop_check.circuit_problem(str(tmp / "missing.json")))


@unittest.skipUnless(GODOT, "godot not available")
class SaveToCircuitToolTest(unittest.TestCase):
    def test_serializer_cli_is_portable_and_secret_free(self):
        tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, tmp, ignore_errors=True)
        inp = tmp / "bot.json"
        inp.write_text(json.dumps({
            "name": "Velvet Bluff", "maker": "Ray", "story": "Born in a late-night match.",
            "controller": {"type": "remote_api", "provider": "openrouter", "model": "anthropic/claude-sonnet-4.5",
                           "api_key_env": "OPENROUTER_API_KEY", "base_url": "http://127.0.0.1:4321/v1",
                           "api_key": "sk-or-secret"},
            "soul": "Stay calm, quantify odds.", "addendum": "Raise aggressively.",
            "temperature": 0.5, "max_tokens": 800}), encoding="utf-8")
        p = subprocess.run([GODOT, "--headless", "--path", str(GAME_DIR), "-s", "res://ai/dev/save_to_circuit_tool.gd", "--",
                            f"--input={inp}"], capture_output=True, text=True, timeout=120, cwd=str(REPO_ROOT))
        self.assertEqual(p.returncode, 0, p.stdout + p.stderr)
        line = [l for l in p.stdout.splitlines() if l.strip().startswith("{")][-1]
        r = json.loads(line)
        self.assertTrue(r["ok"], r)
        payload = r["payload"]
        self.assertEqual([payload["schema"], payload["source_game"], payload["service"], payload["model"]],
                         ["circuit.save-to-circuit/v1", "neon-brass", "openrouter", "anthropic/claude-sonnet-4.5"])
        self.assertEqual(payload["soul"], "Stay calm, quantify odds.")
        self.assertEqual(payload["addendum"], "Raise aggressively.")
        self.assertEqual(payload["inference_params"], {"temperature": 0.5, "max_tokens": 800})
        text = json.dumps(payload)
        for banned in ["sk-or-secret", "127.0.0.1", "OPENROUTER_API_KEY", "base_url", "key_env", "api_key_env", "api_key", "headers"]:
            self.assertNotIn(banned, text)


if __name__ == "__main__":
    unittest.main()
