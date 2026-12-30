"""The shared updater on disposable installations. Run with a desktop Godot editor."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from common import find_godot, GAME_DIR

GODOT = find_godot()
FIXTURES = Path(__file__).resolve().parent / "update"


@unittest.skipUnless(GODOT and not os.environ.get("NB_SKIP_GODOT"), "requires Godot")
class UpdateSession(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        self.home = self.root / "O’Neil"
        self.home.mkdir()
        self.install = self.root / "A player's game"
        self.install.mkdir()
        self.env = dict(os.environ, HOME=str(self.home), CFFIXED_USER_HOME=str(self.home),
                        APPDATA=str(self.home), LOCALAPPDATA=str(self.home), XDG_DATA_HOME=str(self.home),
                        NB_TEST_INSTALL=str(self.install))
        self.env.pop("NB_UPDATE_URL", None)

    def cmd(self, script):
        return [GODOT, "--headless", "--audio-driver", "Dummy", "--path", str(GAME_DIR),
                "--script", str(FIXTURES / (script + ".gd"))]

    def check(self, script, message, **env):
        result = subprocess.run(self.cmd(script), env=dict(self.env, **env), cwd=self.root, timeout=180,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        self.assertEqual(result.returncode, 0, result.stdout[-2000:])
        self.assertIn(message, result.stdout)
        self.assertNotIn("SCRIPT ERROR", result.stdout)

    def test_stop_and_resume(self):
        self.check("interruptions", ", 0 failed")

    def test_play_during_download(self):
        self.check("play", "Quick Battle running: true, cancelled and unchanged: true")

    def test_two_processes_and_a_stale_partial(self):
        with (self.root / "first.log").open("w") as log:
            holder = subprocess.Popen(self.cmd("owner"), env=dict(self.env, NB_TEST_ACTION="hold"),
                                      cwd=self.root, stdout=log, stderr=subprocess.STDOUT)
            try:
                deadline = time.monotonic() + 90
                while not list(self.home.rglob("archive.part")):
                    if holder.poll() is not None or time.monotonic() >= deadline:
                        self.fail((self.root / "first.log").read_text()[-2000:])
                    time.sleep(0.1)
                self.check("owner", "BUSY true", NB_TEST_ACTION="busy")
                self.assertIsNone(holder.poll())
                if sys.platform == "darwin":
                    # The launcher's wait may lag behind actual exit. Leave the
                    # status uncollected while a different game reclaims it.
                    holder.kill()
                    status = ["/bin/ps", "-p", str(holder.pid), "-o", "stat="]
                    until = time.monotonic() + 10
                    while not subprocess.run(status, capture_output=True, text=True).stdout.strip().startswith("Z"):
                        if time.monotonic() >= until:
                            self.fail("did not observe the exited test process")
                        time.sleep(0.05)
                    self.check("owner", "CLAIMED", NB_TEST_ACTION="retry")
                    self.assertFalse(list(self.home.rglob("archive.part")))
            finally:
                if holder.poll() is None:
                    holder.terminate()
                holder.wait(timeout=30)
        self.check("owner", "CLAIMED", NB_TEST_ACTION="retry")
        self.assertFalse(list(self.home.rglob("archive.part")))
        self.assertFalse(list(self.root.glob(".neon-brass-*.update")))


if __name__ == "__main__":
    unittest.main()
