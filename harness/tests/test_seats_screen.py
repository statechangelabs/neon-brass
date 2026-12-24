"""The screen of matches of two to four seats (docs/seats.md), without a window: game/ui/dev/seats_ui_check.gd. Skipped
when NB_SKIP_GODOT=1."""
import json
import os
import subprocess
import unittest

import helpers  # noqa: F401
import run_batch
from common import GAME_DIR, find_godot

GODOT = None if os.environ.get("NB_SKIP_GODOT") else find_godot()


@unittest.skipUnless(GODOT, "godot not available")
class ScreenTest(unittest.TestCase):
    def test_the_screen(self):
        p = subprocess.run([GODOT, "--headless", "--path", str(GAME_DIR), "-s", "res://ui/dev/seats_ui_check.gd"], capture_output=True, text=True, timeout=600)
        got = run_batch.parse_summary(p.stdout) or {}
        self.assertTrue(got.get("ok"), json.dumps({k: v for k, v in got.get("checks", {}).items() if v is not True}) + (p.stdout + p.stderr)[-3000:])


if __name__ == "__main__":
    unittest.main()
