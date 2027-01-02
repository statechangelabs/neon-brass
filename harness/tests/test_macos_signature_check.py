import os
import plistlib
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace

from scripts import macos_signature_check as maccheck


TEAM = "ABCDE12345"
BUNDLE = "com.statechangelabs.neonbrass"
DR = ('designated => anchor apple generic and identifier "%s" and '
      'certificate 1[field.1.2.840.113635.100.6.2.6] exists and '
      'certificate leaf[field.1.2.840.113635.100.6.1.13] exists and '
      'certificate leaf[subject.OU] = %s') % (BUNDLE, TEAM)


class MacSignatureCheck(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.app = Path(self.temp.name) / "Neon Brass.app"
        info = self.app / "Contents" / "Info.plist"
        info.parent.mkdir(parents=True)
        with info.open("wb") as f:
            plistlib.dump({"CFBundleIdentifier": BUNDLE}, f)

    def tearDown(self):
        self.temp.cleanup()

    def test_developer_id_designated_requirement_and_notarization_are_checked_with_read_only_tools(self):
        calls = []

        def run(args, **kwargs):
            calls.append(args)
            if args[0] == "codesign" and args[1:4] == ["--display", "-r", "-"]:
                return SimpleNamespace(returncode=0, stdout="", stderr=DR)
            if args[0] == "spctl":
                return SimpleNamespace(returncode=0, stdout="accepted\nsource=Notarized Developer ID\n", stderr="")
            return SimpleNamespace(returncode=0, stdout="", stderr="")

        problem = maccheck.check(str(self.app), TEAM, BUNDLE, True, which=lambda name: name, run=run)
        self.assertEqual(problem, "")
        self.assertEqual([c[0] for c in calls], ["codesign", "codesign", "codesign", "spctl", "xcrun"])
        requirement = calls[2][calls[2].index("-R") + 1]
        self.assertIn("subject.OU", requirement)
        self.assertIn(TEAM, requirement)
        self.assertNotIn("security", " ".join(" ".join(c) for c in calls).lower())

    def test_wrong_team_or_bundle_is_refused_before_apple_tools_run(self):
        calls = []
        run = lambda args, **kwargs: calls.append(args) or SimpleNamespace(returncode=0, stdout="", stderr="")
        self.assertIn("Team ID", maccheck.check(str(self.app), "NOT-A-TEAM", BUNDLE, False, which=lambda name: name, run=run))
        self.assertIn("bundle identifier", maccheck.check(str(self.app), TEAM, "other.app", False, which=lambda name: name, run=run))
        self.assertEqual(calls, [])

    def test_wrong_designated_requirement_and_missing_ticket_fail_closed(self):
        def bad_requirement(args, **kwargs):
            output = "designated => anchor apple generic and identifier \"other.app\" and certificate leaf[subject.OU] = " + TEAM
            return SimpleNamespace(returncode=0, stdout="", stderr=output)

        self.assertIn("wrong app", maccheck.check(str(self.app), TEAM, BUNDLE, False, which=lambda name: name, run=bad_requirement))

        def missing_ticket(args, **kwargs):
            if args[0] == "codesign" and args[1:4] == ["--display", "-r", "-"]:
                return SimpleNamespace(returncode=0, stdout="", stderr=DR)
            if args[0] == "spctl":
                return SimpleNamespace(returncode=0, stdout="accepted\nsource=Developer ID\n", stderr="")
            return SimpleNamespace(returncode=0, stdout="", stderr="")

        self.assertIn("notarized Developer ID", maccheck.check(str(self.app), TEAM, BUNDLE, True, which=lambda name: name, run=missing_ticket))


if __name__ == "__main__":
    unittest.main()
