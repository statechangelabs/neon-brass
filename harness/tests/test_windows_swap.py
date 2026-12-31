"""The command with which the game on Windows swaps itself for a new version (game/runner/updater.gd, windows_swap), run on
small made-up folders. No game is started.

On a Mac it needs Godot and PowerShell (`pwsh`, or NB_PWSH=<its path>), and is skipped without them. A Mac lets go of files in use,
so what matters most shows only on Windows itself, where this file runs alone, with Python and no Godot:

    python3 harness/tests/test_windows_swap.py --write=swap.txt        on any machine with Godot: writes the command
    set NB_SWAP_COMMAND=swap.txt && python test_windows_swap.py -v     on Windows, with TEMP on the drive to try it on
"""
import base64
import os
import shutil
import stat
import subprocess
import sys
import tempfile
import threading
import time
import unittest

WINDOWS, MAC = os.name == "nt", sys.platform == "darwin"
SHELL = "powershell.exe" if WINDOWS else os.environ.get("NB_PWSH") or shutil.which("pwsh")
GIVEN = os.environ.get("NB_SWAP_COMMAND")
CONSOLE = "Neon Brass.console.exe"
PID = "424242"
PRINT = """extends SceneTree
func _init() -> void:
	print("SWAP " + load("res://runner/updater.gd").windows_swap("@GAME@", "@NEW@", "@STAGE@", "", "@LOG@", %s, "@NOTICE@"))
	quit()
""" % PID


def godot():
    if os.environ.get("NB_SKIP_GODOT"):
        return None
    sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    from common import find_godot
    return find_godot()


def command():
    """The command with marks in the place of the paths."""
    if GIVEN:
        with open(GIVEN) as f:
            return f.read().strip()
    game = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), "game")
    with tempfile.TemporaryDirectory() as d:
        write(os.path.join(d, "print.gd"), PRINT)
        p = subprocess.run([godot(), "--headless", "--quit-after", "2", "--path", game, "-s", os.path.join(d, "print.gd")], capture_output=True, text=True, timeout=300)
    return next((l[5:] for l in p.stdout.splitlines() if l.startswith("SWAP ")), None) or sys.exit("no command: " + p.stderr[-2000:])


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(text)


@unittest.skipUnless(SHELL and (WINDOWS and GIVEN or MAC and (GIVEN or godot())), "needs PowerShell, and Godot or NB_SWAP_COMMAND; on Windows or a Mac")
class Swap(unittest.TestCase):
    NEW = {"Neon Brass/Neon Brass.pck": "new", "Neon Brass/" + CONSOLE: "new"}
    OLD = {"Neon Brass/Neon Brass.pck": "old", "Neon Brass/" + CONSOLE: "old"}

    @classmethod
    def setUpClass(cls):
        cls.command = command()

    def setUp(self):
        self.top = os.path.realpath(tempfile.mkdtemp(prefix="nb-swap-"))
        self.addCleanup(self.clean)
        self.parent = os.path.join(self.top, "A player's ‘ ’ ‚ ‛ games")
        self.notice = os.path.join(self.top, "O’Neil", "kept.txt")
        os.makedirs(os.path.dirname(self.notice))
        self.game, self.stage = os.path.join(self.parent, "Neon Brass"), os.path.join(self.parent, ".neon-brass-update")
        self.new, self.prev, self.log = os.path.join(self.stage, "Neon Brass"), self.game + ".previous", self.stage + ".log"
        for folder, version in ((self.game, "old"), (self.new, "new")):
            for name in ("Neon Brass.pck", CONSOLE):
                write(os.path.join(folder, name), version)

    def clean(self):
        if MAC:
            subprocess.run(["chflags", "-R", "nouchg", self.top])
        shutil.rmtree(self.top)

    def swap_command(self, pid):
        cmd = self.command.replace(PID, str(pid))
        def encoded(value):
            return "'" + base64.b64encode(value.encode("utf-8")).decode("ascii") + "'"

        for mark, path in (("@GAME@", self.game), ("@NEW@", self.new), ("@STAGE@", self.stage),
                           ("@LOG@", self.log), ("@NOTICE@", self.notice)):
            self.assertIn(encoded(mark), cmd)
            cmd = cmd.replace(encoded(mark), encoded(path))
        return [SHELL, "-NoProfile", "-NonInteractive", "-Command", cmd]

    def swap(self):
        """The old game may already have exited before the helper starts."""
        ended = subprocess.Popen([sys.executable, "-c", "pass"])
        ended.wait()
        p = subprocess.run(self.swap_command(ended.pid), stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=300)
        self.assertEqual(p.stderr, "")
        self.assertEqual(p.returncode, 0)

    def there(self):
        """What lies in the player's folder, as {path: version}, without the helper's log."""
        found = {}
        for d, _, names in os.walk(self.parent):
            for path in (os.path.join(d, n) for n in names):
                if path != self.log:
                    with open(path, "rb") as f:
                        found[os.path.relpath(path, self.parent).replace(os.sep, "/")] = f.read(5).decode("latin-1")
        return found

    def only(self, version):
        log = ""
        if os.path.exists(self.log):
            with open(self.log, errors="replace") as f:
                log = f.read()[-600:]
        self.assertEqual(self.there(), version, log)
        self.assertEqual([n for n in os.listdir(self.parent) if n != os.path.basename(self.log)], ["Neon Brass"], log)

    def for_a_while(self, path, seconds):
        """Something reads this file, such as a virus scanner, for so long."""
        f = open(path)
        threading.Timer(seconds, f.close).start()

    def test_the_new_version_takes_the_place_of_the_old_one(self):
        self.swap()
        self.only(self.NEW)

    def test_window_gone_but_process_still_running(self):
        # The old process holds no files open: only the actual process wait can protect the install.
        game = subprocess.Popen([sys.executable, "-c", "import sys; sys.stdin.read()"], stdin=subprocess.PIPE)
        try:
            helper = subprocess.Popen(self.swap_command(game.pid), stdin=subprocess.DEVNULL,
                                      stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
            try:
                limit = time.monotonic() + 300
                while not os.path.isfile(self.log) and helper.poll() is None and time.monotonic() < limit:
                    time.sleep(0.02)
                self.assertTrue(os.path.isfile(self.log), "the helper did not start")
                with self.assertRaises(subprocess.TimeoutExpired):
                    helper.wait(timeout=0.5)
                self.assertFalse(os.path.exists(self.prev))
                self.assertTrue(os.path.isdir(self.new))
                with open(os.path.join(self.game, "Neon Brass.pck")) as f:
                    self.assertEqual(f.read(), "old")
                game.stdin.close()
                game.wait(timeout=30)
                _, errors = helper.communicate(timeout=300)
            finally:
                if helper.poll() is None:
                    helper.kill()
                    helper.communicate()
        finally:
            game.stdin.close()
            if game.poll() is None:
                game.kill()
                game.wait()
        self.assertEqual((helper.returncode, errors), (0, ""))
        self.only(self.NEW)

    def test_a_late_file_keeps_the_game_and_writes_the_notice_in_the_profile(self):
        write(os.path.join(self.game, "note.txt"), "hello")
        self.swap()
        self.only(dict(self.OLD, **{"Neon Brass/note.txt": "hello"}))
        with open(self.notice, encoding="utf-8-sig") as f:
            self.assertEqual(f.read(), "Previous game kept at " + self.game)

    def test_a_program_that_ends_later_leaves_nothing_behind(self):
        console, moved, held = os.path.join(self.game, CONSOLE), os.path.join(self.prev, CONSOLE), []
        if WINDOWS:  # one that really runs
            shutil.copy(os.path.join(os.environ["SystemRoot"], "System32", "PING.EXE"), console)
            program = subprocess.Popen([console, "-n", "90", "127.0.0.1"], cwd=self.top, stdout=subprocess.DEVNULL)
        else:  # nor can an immutable file be deleted
            os.chflags(console, stat.UF_IMMUTABLE)

        def end_later():
            started = time.time()
            while not os.path.exists(moved) and time.time() - started < (6 if WINDOWS else 280):
                time.sleep(0.02)
            time.sleep(3)
            held.append(os.path.exists(moved))
            if WINDOWS:
                program.kill()
                program.wait()
            else:
                os.chflags(moved, 0)

        ends = threading.Thread(target=end_later, daemon=True)
        ends.start()
        self.swap()
        ends.join(5)
        print("the program ran on after the move: %s" % held, file=sys.stderr)
        self.only(self.NEW)

    def test_what_an_earlier_update_left_goes_too(self):
        write(os.path.join(self.prev, CONSOLE), "older")
        self.swap()
        self.only(self.NEW)

    @unittest.skipUnless(MAC, "made with a file that cannot be deleted")
    def test_a_leftover_that_cannot_be_deleted_stops_no_update(self):
        kept = os.path.join(self.prev, "kept.txt")
        write(kept, "older")
        os.chflags(kept, stat.UF_IMMUTABLE)
        self.swap()
        self.assertEqual(self.there(), dict(self.NEW, **{"Neon Brass.previous/kept.txt": "older"}))

    @unittest.skipUnless(MAC, "made with a folder in which nothing can be renamed")
    def test_a_game_that_cannot_be_moved_does_not_get_the_new_one_inside_it(self):
        write(os.path.join(self.prev, CONSOLE), "older")
        write(self.log, "")
        os.chmod(self.parent, 0o555)  # the game's own folder still takes something in
        self.addCleanup(os.chmod, self.parent, 0o755)
        self.swap()
        self.assertEqual(self.there(), self.OLD)

    @unittest.skipUnless(WINDOWS, "only Windows keeps a folder with a file in use from being renamed")
    def test_a_game_in_use_stays_whole(self):
        for leftover in (False, True):
            with self.subTest(leftover=leftover), open(os.path.join(self.game, "Neon Brass.pck")):
                if leftover:
                    write(os.path.join(self.prev, CONSOLE), "older")
                    write(os.path.join(self.new, CONSOLE), "new")
                    write(os.path.join(self.new, "Neon Brass.pck"), "new")
                self.swap()
                self.only(self.OLD)

    def test_a_file_that_is_in_use_for_some_seconds_only_delays_it(self):
        self.for_a_while(os.path.join(self.game, "Neon Brass.pck"), 4)
        self.for_a_while(os.path.join(self.new, "Neon Brass.pck"), 7)
        self.swap()
        self.only(self.NEW)

    @unittest.skipUnless(WINDOWS, "only Windows keeps a folder with a file in use from being renamed")
    def test_a_new_version_that_stays_in_use_brings_the_old_one_back(self):
        with open(os.path.join(self.new, "Neon Brass.pck")):
            self.swap()
            got = {k: v for k, v in self.there().items() if not k.startswith(".")}
        self.assertEqual(got, self.OLD)

    def test_the_old_version_comes_back_when_the_new_one_is_gone(self):
        shutil.rmtree(self.new)
        self.swap()
        self.only(self.OLD)


if __name__ == "__main__":
    if len(sys.argv) == 2 and sys.argv[1].startswith("--write="):
        write(os.path.abspath(sys.argv[1][8:]), command() + "\n")
    else:
        unittest.main()
