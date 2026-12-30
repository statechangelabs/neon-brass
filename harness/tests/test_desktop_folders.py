"""scripts/desktop_check.py and scripts/desktop_update_test.py unpack copies of the game, 0.3 GB each. However a run
ends, none may stay in the temporary folder, and no game may go on running. The scripts are the real ones; the game
is a few lines of shell in a package of its own."""
import io
import json
import os
import signal
import subprocess
import sys
import tarfile
import tempfile
import time
import unittest
from pathlib import Path

SCRIPTS = Path(__file__).resolve().parents[2] / "scripts"
GAME = """#!/bin/sh
echo $$ >> "$FAKE/pids"
if [ -e "$FAKE/hang" ]; then exec sleep 300; fi
case "$*" in
  *--version*) if [ -f "$FAKE/extra" ]; then echo '{"version":"0.0.1","install_folder_ok":false}'; else echo '{"version":"0.0.1","install_folder_ok":true}'; fi;;
  *--update-now*) exit 3;;
  *--match*) echo "{\\"final_hash_hex\\": \\"aa\\", \\"trace\\": \\"$FAKE/trace\\", \\"replay\\": \\"$FAKE/trace\\"}";;
esac
"""


@unittest.skipIf(sys.platform == "win32", "the stand-in for the game is a shell script")
class Folders(unittest.TestCase):
    def setUp(self):
        d = tempfile.TemporaryDirectory()
        self.addCleanup(d.cleanup)
        self.top = Path(d.name)
        self.tmp = self.top / "tmp"
        self.tmp.mkdir()
        (self.top / "trace").write_text('{"git_sha": ""}\n')
        self.package = self.top / "game.tar.gz"
        with tarfile.open(self.package, "w:gz") as t:
            info = tarfile.TarInfo("neon-brass/neon-brass.x86_64")
            info.mode, info.size = 0o755, len(GAME)
            t.addfile(info, io.BytesIO(GAME.encode()))

    def start(self, script, *more):
        args = {"check": ["--package=%s" % self.package],
                "update_test": ["--old=%s" % self.package, "--new=%s" % self.package, "--new-version=0.0.2", "--scenarios=current"]}[script]
        p = subprocess.Popen([sys.executable, str(SCRIPTS / ("desktop_%s.py" % script)), "--platform=linux", *args, *more],
                             env=dict(os.environ, TMPDIR=str(self.tmp), FAKE=str(self.top)), stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        self.addCleanup(p.stdout.close)
        self.addCleanup(p.wait)
        self.addCleanup(p.kill)
        return p

    def folders(self):
        return sorted(p.name for p in self.tmp.iterdir() if p.name.startswith("nb-"))

    def hanging(self, script):
        """A run whose game does not end, and the game's process."""
        (self.top / "hang").touch()
        (self.top / "pids").unlink(missing_ok=True)
        p = self.start(script)
        for _ in range(600):
            if (self.top / "pids").exists() and (self.top / "pids").read_text().endswith("\n"):
                break
            time.sleep(0.05)
        (self.top / "hang").unlink()
        game = int((self.top / "pids").read_text())
        self.addCleanup(lambda: self.alive(game) and os.kill(game, signal.SIGKILL))
        self.assertTrue(self.alive(game))
        return p, game

    def alive(self, pid):
        try:
            os.kill(pid, 0)
        except ProcessLookupError:
            return False
        return True

    def test_passed(self):
        for script in ("check", "update_test"):
            p = self.start(script)
            self.assertEqual((p.wait(60), self.folders()), (0, []), p.stdout.read())

    def test_a_fresh_package_its_own_updater_refuses_fails_the_release_check(self):
        (self.top / "extra").touch()
        p = self.start("check")
        self.assertEqual(p.wait(60), 1)
        self.assertIn("did not accept its own fresh installation", p.stdout.read())

    def test_failed(self):
        for script, how in (("check", "--expect-hash=bb"), ("update_test", "--scenarios=ok")):
            self.assertEqual((self.start(script, how).wait(60), self.folders()), (1, []))

    def test_broke_down(self):
        for script, how in (("check", "--manifest=/none"), ("update_test", "--new=/none")):
            self.assertEqual((self.start(script, how).wait(60), self.folders()), (1, []))

    def test_stopped(self):
        for script in ("check", "update_test"):
            for s in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
                with self.subTest(script=script, signal=s.name):
                    p, game = self.hanging(script)
                    self.assertEqual(len(self.folders()), 1)
                    p.send_signal(s)
                    self.assertNotEqual(p.wait(60), 0)
                    self.assertEqual(self.folders(), [])
                    self.assertFalse(self.alive(game))

    def test_the_next_run_clears_up_after_a_killed_one(self):
        for script in ("check", "update_test"):
            p, game = self.hanging(script)
            p.kill()
            p.wait(60)
            self.assertEqual(len(self.folders()), 1)
            self.assertEqual((self.start(script).wait(60), self.folders()), (0, []))

    def test_a_run_leaves_the_folders_of_others(self):
        for script in ("check", "update_test"):
            p, game = self.hanging(script)
            running = self.folders()
            unknown = self.tmp / (running[0][:-8] + "unknown")  # no lock file: nothing says that its run is over
            unknown.mkdir()
            self.assertEqual(self.start(script).wait(60), 0)
            self.assertEqual(self.folders(), sorted(running + [unknown.name]))
            p.terminate()
            p.wait(60)
            self.assertEqual(self.folders(), [unknown.name])
            unknown.rmdir()

    def test_a_named_folder_stays(self):
        for script, inside in (("check", "unpacked"), ("update_test", "install-current")):
            work = self.top / ("work-" + script)
            self.assertEqual(self.start(script, "--workdir=%s" % work).wait(60), 0)
            self.assertTrue((work / inside / "neon-brass" / "neon-brass.x86_64").is_file())
            self.assertEqual(self.folders(), [])


if __name__ == "__main__":
    unittest.main()
