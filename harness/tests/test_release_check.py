"""The hourly release decision (#104, docs/downloads.md): scripts/release_check.py answers from fixed
inputs, so each case below is reproducible: no new commits, docs-only commits, a push less than an
hour ago, and ready to release, plus version order and release notes."""
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[2] / "scripts" / "release_check.py"
sys.path.insert(0, str(SCRIPT.parent))
import release_check as rc  # noqa: E402

TAGS = "v0.1.0\nv0.1.1\nnot-a-tag\nv0.1.10\nv0.1.9\nv1.2\nfoo-v0.9.9\n"
NOW = rc.parse_time("2026-12-18T12:00:00Z")


def tags(text=TAGS):
    return rc.parse_tags(text)


class Decide(unittest.TestCase):
    def go(self, changed, minutes_ago, **kw):
        return rc.decide(tags(), changed, NOW - minutes_ago * 60, NOW, **kw)

    def test_no_new_commits(self):
        d = self.go([], 600)
        self.assertFalse(d["release"])
        self.assertEqual(d["reason"], "no-changes")

    def test_docs_only_commits(self):
        d = self.go(["docs/downloads.md", "README.md", "harness/batch.py", "web/site/index.html",
                     ".github/workflows/desktop.yml", "scripts/web_deploy.sh"], 600)
        self.assertFalse(d["release"])
        self.assertEqual(d["reason"], "no-changes")
        self.assertEqual(d["game_files"], 0)

    def test_push_less_than_an_hour_ago(self):
        d = self.go(["game/sim/sim.gd"], 59)
        self.assertFalse(d["release"])
        self.assertEqual(d["reason"], "quiet")

    def test_exactly_an_hour_is_ready(self):
        self.assertTrue(self.go(["game/sim/sim.gd"], 60)["release"])

    def test_ready_to_release(self):
        d = self.go(["docs/x.md", "game/ui/main_menu.gd"], 61)
        self.assertTrue(d["release"])
        self.assertEqual(d["reason"], "release")
        self.assertEqual(d["version"], "0.1.11")
        self.assertEqual(d["last_tag"], "v0.1.10")

    def test_each_game_path_counts(self):
        for p in ["game/export_presets.cfg", "game/data/units.json", "scripts/desktop_bundle.sh", "scripts/desktop_deploy.sh"]:
            self.assertTrue(self.go([p], 120)["release"], p)

    def test_lookalike_paths_do_not_count(self):
        for p in ["gamefoo/x", "scripts/desktop_bundle.sh.md", "docs/game/x.md", "scripts/desktop_check.py"]:
            self.assertFalse(self.go([p], 120)["release"], p)

    def test_force_overrides_both_gates(self):
        d = self.go([], 1, force=True)
        self.assertTrue(d["release"])
        self.assertEqual(d["reason"], "forced")

    def test_no_tag_is_an_error(self):
        with self.assertRaises(ValueError):
            rc.decide([], ["game/x"], 0, NOW)


class Versions(unittest.TestCase):
    def test_next_is_numeric_not_lexical(self):
        self.assertEqual(rc.next_version(tags()), "0.1.11")

    def test_highest_tag_wins_over_patch(self):
        self.assertEqual(rc.next_version(tags("v0.1.40\nv0.2.0\nv0.1.41")), "0.2.1")

    def test_compare(self):
        self.assertEqual(rc.compare("0.1.10", "0.1.9"), 1)
        self.assertEqual(rc.compare("0.1.9", "0.1.10"), -1)
        self.assertEqual(rc.compare("0.2.0", "0.2.0"), 0)
        self.assertEqual(rc.compare("0.1.1", "2026.12.14-abcdef0"), 1)
        self.assertEqual(rc.compare("0.1.2-preview.abc", "0.1.1"), -1)

    def test_time_formats(self):
        self.assertEqual(rc.parse_time("2026-12-18T12:00:00Z"), rc.parse_time("2026-12-18T07:00:00-05:00"))
        self.assertEqual(rc.parse_time("1700000000"), 1700000000.0)


class Notes(unittest.TestCase):
    def test_pr_titles_newest_first(self):
        msgs = [
            "Merge pull request #101 from org/a-branch\n\nFirst change",
            "docs: a direct commit",
            "Second change (#102)",
            "Merge pull request #101 from org/a-branch\n\nFirst change",
        ]
        text = rc.notes(msgs)
        self.assertEqual(text, "- Second change (#102)\n- First change (#101)\n")

    def test_no_prs(self):
        self.assertEqual(rc.notes(["a direct commit"]), "Maintenance release.\n")


class Cli(unittest.TestCase):
    def run_cli(self, *args):
        return subprocess.run([sys.executable, str(SCRIPT), *args], capture_output=True, text=True)

    def test_decide_end_to_end(self):
        with tempfile.TemporaryDirectory() as d:
            (Path(d) / "tags.txt").write_text(TAGS)
            (Path(d) / "changed.txt").write_text("game/main.gd\ndocs/a.md\n")
            r = self.run_cli("decide", "--tags", f"{d}/tags.txt", "--changed", f"{d}/changed.txt",
                             "--last-push", "2026-12-18T10:00:00Z", "--now", "2026-12-18T12:00:00Z")
            self.assertEqual(r.returncode, 0, r.stderr)
            out = json.loads(r.stdout)
            self.assertTrue(out["release"])
            self.assertEqual(out["version"], "0.1.11")
            r = self.run_cli("decide", "--tags", f"{d}/tags.txt", "--changed", f"{d}/changed.txt",
                             "--last-push", "2026-12-18T11:30:00Z", "--now", "2026-12-18T12:00:00Z")
            self.assertEqual(json.loads(r.stdout)["reason"], "quiet")

    def test_bad_input_exits_2(self):
        with tempfile.TemporaryDirectory() as d:
            (Path(d) / "tags.txt").write_text("nothing\n")
            (Path(d) / "changed.txt").write_text("")
            r = self.run_cli("decide", "--tags", f"{d}/tags.txt", "--changed", f"{d}/changed.txt", "--last-push", "0")
            self.assertEqual(r.returncode, 2)
            self.assertEqual(self.run_cli("decide", "--tags", "/nonexistent", "--changed", "/x", "--last-push", "0").returncode, 2)


if __name__ == "__main__":
    unittest.main()
