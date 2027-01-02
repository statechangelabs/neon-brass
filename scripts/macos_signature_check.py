#!/usr/bin/env python3
"""Check a staged Neon Brass app's Developer ID identity and optional notarization without keychain access."""
import argparse
import os
import plistlib
import re
import shutil
import subprocess
import sys

EXPECTED_BUNDLE_ID = "com.statechangelabs.neonbrass"
TEAM_RE = re.compile(r"^[A-Z0-9]{10}$")


def _run(command, run):
    result = run(command, capture_output=True, text=True)
    output = ((result.stdout or "") + "\n" + (result.stderr or "")).strip()
    return result.returncode, output


def check(app, team_id, bundle_id=EXPECTED_BUNDLE_ID, expect_notarized=False, which=shutil.which, run=subprocess.run):
    """Return an empty string when checks pass, otherwise a concise reason. Commands can be stubbed in tests."""
    if not os.path.isdir(app):
        return "the staged Mac app is missing"
    if not TEAM_RE.fullmatch(team_id or ""):
        return "the expected Apple Team ID is invalid"
    info = os.path.join(app, "Contents", "Info.plist")
    try:
        with open(info, "rb") as source:
            actual_bundle_id = plistlib.load(source).get("CFBundleIdentifier", "")
    except (OSError, ValueError, plistlib.InvalidFileException):
        return "the staged Mac app has no readable Info.plist"
    if actual_bundle_id != bundle_id or bundle_id != EXPECTED_BUNDLE_ID:
        return "the staged Mac app has the wrong bundle identifier"

    codesign = which("codesign")
    if not codesign:
        return "codesign is unavailable"
    code, _ = _run([codesign, "--verify", "--deep", "--strict", app], run)
    if code:
        return "the staged Mac app's code signature does not verify"

    code, detail = _run([codesign, "--display", "-r", "-", app], run)
    if code:
        return "codesign could not read the designated requirement"
    # Apple documents the Developer ID requirement shape as anchor apple generic, app identifier,
    # and the Team ID in certificate leaf[subject.OU]. See TN3127.
    dr = detail.replace("\n", " ")
    if "designated =>" not in dr or "anchor apple generic" not in dr:
        return "the staged Mac app has no Developer ID designated requirement"
    if 'identifier "%s"' % bundle_id not in dr and 'identifier = "%s"' % bundle_id not in dr:
        return "the designated requirement names the wrong app"
    if "subject.OU" not in dr or team_id not in dr:
        return "the designated requirement names the wrong Team ID"
    if "1.2.840.113635.100.6.2.6" not in dr or "1.2.840.113635.100.6.1.13" not in dr:
        return "the designated requirement is not for a Developer ID Application certificate"

    requirement = ('=anchor apple generic and identifier = "%s" and '
                   'certificate 1[field.1.2.840.113635.100.6.2.6] exists and '
                   'certificate leaf[field.1.2.840.113635.100.6.1.13] exists and '
                   'certificate leaf[subject.OU] = %s' % (bundle_id, team_id))
    code, _ = _run([codesign, "--verify", "--deep", "--strict", "-R", requirement, app], run)
    if code:
        return "the staged Mac app does not satisfy its expected code requirement"

    if expect_notarized:
        spctl, xcrun = which("spctl"), which("xcrun")
        if not spctl or not xcrun:
            return "Gatekeeper or stapler validation is unavailable"
        code, detail = _run([spctl, "-a", "-t", "exec", "-vv", app], run)
        if code or "accepted" not in detail.lower() or "notarized developer id" not in detail.lower():
            return "Gatekeeper did not accept a notarized Developer ID app"
        code, _ = _run([xcrun, "stapler", "validate", app], run)
        if code:
            return "the staged Mac app has no valid notarization ticket"
    return ""


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", required=True)
    parser.add_argument("--team-id", required=True)
    parser.add_argument("--bundle-id", default=EXPECTED_BUNDLE_ID)
    parser.add_argument("--expect-notarized", action="store_true")
    args = parser.parse_args(argv)
    problem = check(args.app, args.team_id, args.bundle_id, args.expect_notarized)
    if problem:
        print("macos_signature_check: " + problem, file=sys.stderr)
        return 1
    print("macos_signature_check: Developer ID requirement verified" + ("; notarization accepted" if args.expect_notarized else ""))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
