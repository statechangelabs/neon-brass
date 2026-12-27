"""The command with which the game on Windows swaps itself for a new version (game/runner/updater.gd, windows_swap), run on
real folders on a Mac. Needs Godot and PowerShell (`pwsh`, or NB_PWSH=<its path>); skipped otherwise. On Windows itself the
release run shows it (scripts/desktop_update_test.py).

A program that still runs cannot be deleted on Windows. An immutable file stands in for it: it cannot be deleted either."""
import os
import shutil
import stat
import subprocess
import sys
import tempfile
import threading
import time
import unittest

import helpers  # noqa: F401
from common import GAME_DIR, find_godot

GODOT = None if os.environ.get("NB_SKIP_GODOT") else find_godot()
SHELL = os.environ.get("NB_PWSH") or shutil.which("pwsh")
PRINT = """extends SceneTree
func _init() -> void:
	var a := OS.get_cmdline_user_args()
	print("SWAP " + load("res://runner/updater.gd").windows_swap(a[0], a[1], a[2], a[3], a[4], int(a[5])))
	quit()
"""


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(text)


@unittest.skipUnless(GODOT and SHELL and sys.platform == "darwin", "needs Godot and PowerShell on a Mac")
class Swap(unittest.TestCase):
    def setUp(self):
        self.parent = os.path.join(os.path.realpath(tempfile.mkdtemp(prefix="nb-swap-")), "A player's games")
        self.addCleanup(self.clean)
        self.game, self.stage = os.path.join(self.parent, "Neon Brass"), os.path.join(self.parent, ".neon-brass-update")
        self.log, self.console = self.stage + ".log", "Neon Brass.console.exe"
        for folder, version in ((self.game, "old"), (os.path.join(self.stage, "Neon Brass"), "new")):
            for name in ("Neon Brass.pck", self.console):
                write(os.path.join(folder, name), version)

    def clean(self):
        subprocess.run(["chflags", "-R", "nouchg", os.path.dirname(self.parent)])
        shutil.rmtree(os.path.dirname(self.parent))

    def swap(self):
        """Runs the command as the game does, after the game has ended."""
        ended = subprocess.Popen([sys.executable, "-c", "pass"])
        ended.wait()
        script = os.path.join(os.path.dirname(self.parent), "print.gd")
        write(script, PRINT)
        out = subprocess.run([GODOT, "--headless", "--quit-after", "2", "--path", str(GAME_DIR), "-s", script, "--", self.game,
                              os.path.join(self.stage, "Neon Brass"), self.stage, "", self.log, str(ended.pid)],
                             capture_output=True, text=True, timeout=300)
        command = next((l[5:] for l in out.stdout.splitlines() if l.startswith("SWAP ")), None)
        self.assertIsNotNone(command, out.stderr[-2000:])
        p = subprocess.run([SHELL, "-NoProfile", "-NonInteractive", "-Command", command], stdin=subprocess.DEVNULL,
                           capture_output=True, text=True, timeout=300)
        self.assertEqual(p.stderr, "")

    def there(self):
        """What lies in the player's folder, as {path: version}, without the helper's log."""
        found = {}
        for d, _, names in os.walk(self.parent):
            for path in (os.path.join(d, n) for n in names):
                if path != self.log:
                    with open(path) as f:
                        found[os.path.relpath(path, self.parent)] = f.read()
        return found

    NEW = {"Neon Brass/Neon Brass.pck": "new", "Neon Brass/Neon Brass.console.exe": "new"}
    OLD = {"Neon Brass/Neon Brass.pck": "old", "Neon Brass/Neon Brass.console.exe": "old"}

    def only_the_new_one(self):
        self.assertEqual(self.there(), self.NEW)
        self.assertEqual(os.listdir(self.parent), ["Neon Brass"])

    def test_the_new_version_takes_the_place_of_the_old_one(self):
        self.swap()
        self.only_the_new_one()

    def test_a_program_that_ends_after_the_move_leaves_nothing_behind(self):
        moved = os.path.join(self.game + ".previous", self.console)
        os.chflags(os.path.join(self.game, self.console), stat.UF_IMMUTABLE)
        held = []

        def end_later():
            while not os.path.exists(moved):
                time.sleep(0.02)
            time.sleep(3)
            held.append(os.path.exists(moved) and os.path.exists(os.path.join(self.game, self.console)))
            os.chflags(moved, 0)

        ends = threading.Thread(target=end_later, daemon=True)
        ends.start()
        self.swap()
        ends.join(5)
        self.assertEqual(held, [True], "the new version was in place while the old program still ran")
        self.only_the_new_one()

    def test_what_an_earlier_update_left_goes_too(self):
        write(os.path.join(self.game + ".previous", self.console), "older")
        self.swap()
        self.only_the_new_one()

    def test_a_leftover_that_cannot_be_deleted_stops_no_update(self):
        kept = os.path.join(self.game + ".previous", "kept.txt")
        write(kept, "older")
        os.chflags(kept, stat.UF_IMMUTABLE)
        self.swap()
        self.assertEqual(self.there(), dict(self.NEW, **{"Neon Brass.previous/kept.txt": "older"}))

    def test_a_game_that_cannot_be_moved_does_not_get_the_new_one_inside_it(self):
        write(os.path.join(self.game + ".previous", self.console), "older")
        write(self.log, "")
        os.chmod(self.parent, 0o555)  # nothing in it can be renamed, but the game's own folder still takes something in
        self.addCleanup(os.chmod, self.parent, 0o755)
        self.swap()
        self.assertEqual(self.there(), self.OLD)

    def test_the_old_version_comes_back_when_the_new_one_cannot_take_its_place(self):
        shutil.rmtree(os.path.join(self.stage, "Neon Brass"))
        self.swap()
        self.assertEqual(self.there(), self.OLD)


if __name__ == "__main__":
    unittest.main()
