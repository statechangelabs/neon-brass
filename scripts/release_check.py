#!/usr/bin/env python3
"""The deterministic decisions of the desktop release (#104, docs/downloads.md). Plain Python, no
network, no model: the workflows gather the facts (tags, the files changed since the last release,
when main last moved) and this script answers from them, so every answer can be reproduced with
fixed inputs (harness/tests/test_release_check.py).

  release_check.py decide --tags tags.txt --changed changed.txt --last-push <iso|epoch> [--now <iso|epoch>]
                          [--min-age 3600] [--force]
        JSON: {"release": bool, "reason": "release|no-changes|quiet|forced", "detail": ..., "last_tag": ..., "version": ...}
        A release is due when a game-changing path changed since the last release tag and main has
        been quiet for --min-age seconds, so a burst of merges becomes one release.
  release_check.py next-version --tags tags.txt     the next patch after the highest v<x.y.z> tag
  release_check.py last-tag --tags tags.txt         that highest tag (v<x.y.z>)
  release_check.py compare <a> <b>                  prints -1, 0 or 1 (x.y.z; anything else ranks below every x.y.z)
  release_check.py notes --commits commits.json     release notes from PR titles (a JSON list, or JSON lines, of commits with a "message"; oldest first)

Exit 0 on an answer, 2 on bad input.
"""
import argparse
import datetime
import json
import re
import sys

TAG_RE = re.compile(r"^v(\d+)\.(\d+)\.(\d+)$")
VERSION_RE = re.compile(r"^(\d+)\.(\d+)\.(\d+)$")

# What counts as changing the game: the game itself (which holds the export presets) and the
# scripts that build and publish the desktop packages. Docs, the site, the harness and the
# workflows do not.
GAME_PATHS = ("game/", "scripts/desktop_bundle.sh", "scripts/desktop_deploy.sh")

MIN_AGE_DEFAULT = 3600


def parse_tags(text):
    """The v<x.y.z> tags in `text` (one per line, other lines ignored), as sorted (tuple, name) pairs."""
    out = []
    for line in text.splitlines():
        m = TAG_RE.match(line.strip())
        if m:
            out.append((tuple(int(g) for g in m.groups()), line.strip()))
    return sorted(set(out))


def parse_time(value):
    """Epoch seconds from an epoch number or an ISO 8601 timestamp (a trailing Z is UTC)."""
    s = str(value).strip()
    if re.fullmatch(r"\d+(\.\d+)?", s):
        return float(s)
    dt = datetime.datetime.fromisoformat(s.replace("Z", "+00:00"))
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=datetime.timezone.utc)
    return dt.timestamp()


def is_game_path(path):
    return any(path == p or (p.endswith("/") and path.startswith(p)) for p in GAME_PATHS)


def next_version(tags):
    if not tags:
        raise ValueError("there is no v<x.y.z> tag to count from; tag the first release by hand")
    major, minor, patch = tags[-1][0]
    return "%d.%d.%d" % (major, minor, patch + 1)


def compare(a, b):
    """-1, 0, 1. Only x.y.z versions have an order; anything else (a date label, a preview) is below all of them."""
    ka = tuple(int(g) for g in VERSION_RE.match(a).groups()) if VERSION_RE.match(a) else None
    kb = tuple(int(g) for g in VERSION_RE.match(b).groups()) if VERSION_RE.match(b) else None
    if ka is None and kb is None:
        return 0
    if ka is None:
        return -1
    if kb is None:
        return 1
    return (ka > kb) - (ka < kb)


def decide(tags, changed, last_push, now, min_age=MIN_AGE_DEFAULT, force=False):
    last = tags[-1][1] if tags else ""
    version = next_version(tags)
    game = [p for p in changed if is_game_path(p)]
    age = now - last_push
    out = {"release": False, "reason": "", "detail": "", "last_tag": last, "version": version,
           "game_files": len(game), "minutes_since_push": int(age // 60)}
    if force:
        out.update(release=True, reason="forced", detail="forced by hand; the checks below were skipped")
    elif not game:
        out.update(reason="no-changes", detail="no game changes since %s (%d other files changed)" % (last, len(changed)))
    elif age < min_age:
        out.update(reason="quiet", detail="main moved %d min ago; waiting for %d min of quiet" % (age // 60, min_age // 60))
    else:
        out.update(release=True, reason="release", detail="%d game files changed since %s; main quiet for %d min" % (len(game), last, age // 60))
    return out


PR_MERGE_RE = re.compile(r"^Merge pull request #(\d+) from \S+")
PR_SQUASH_RE = re.compile(r"\(#(\d+)\)\s*$")


def notes(messages, limit=40):
    """Markdown bullet list of merged PR titles from commit messages (oldest first)."""
    items = []
    for msg in messages:
        lines = msg.strip().splitlines()
        if not lines:
            continue
        m = PR_MERGE_RE.match(lines[0])
        if m:  # GitHub's merge commit: the PR title is the first line of its body
            body = [l.strip() for l in lines[1:] if l.strip()]
            title = body[0] if body else lines[0]
            title = re.sub(r"\s*\(#\d+\)\s*$", "", title)
            items.append("%s (#%s)" % (title, m.group(1)))
        elif PR_SQUASH_RE.search(lines[0]):
            items.append(lines[0].strip())
    seen, uniq = set(), []
    for it in items:
        if it not in seen:
            seen.add(it)
            uniq.append(it)
    if not uniq:
        return "Maintenance release.\n"
    shown = uniq[-limit:][::-1]  # newest first
    text = "".join("- %s\n" % it for it in shown)
    if len(uniq) > limit:
        text += "- and %d earlier changes\n" % (len(uniq) - limit)
    return text


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    d = sub.add_parser("decide")
    d.add_argument("--tags", required=True)
    d.add_argument("--changed", required=True)
    d.add_argument("--last-push", required=True)
    d.add_argument("--now")
    d.add_argument("--min-age", type=int, default=MIN_AGE_DEFAULT)
    d.add_argument("--force", action="store_true")
    n = sub.add_parser("next-version")
    n.add_argument("--tags", required=True)
    lt = sub.add_parser("last-tag")
    lt.add_argument("--tags", required=True)
    c = sub.add_parser("compare")
    c.add_argument("a")
    c.add_argument("b")
    nt = sub.add_parser("notes")
    nt.add_argument("--commits", required=True)
    a = ap.parse_args(argv)
    try:
        if a.cmd == "decide":
            tags = parse_tags(open(a.tags).read())
            changed = [l.strip() for l in open(a.changed).read().splitlines() if l.strip()]
            now = parse_time(a.now) if a.now else datetime.datetime.now(datetime.timezone.utc).timestamp()
            print(json.dumps(decide(tags, changed, parse_time(a.last_push), now, a.min_age, a.force)))
        elif a.cmd == "next-version":
            print(next_version(parse_tags(open(a.tags).read())))
        elif a.cmd == "last-tag":
            tags = parse_tags(open(a.tags).read())
            if not tags:
                raise ValueError("there is no v<x.y.z> tag")
            print(tags[-1][1])
        elif a.cmd == "compare":
            print(compare(a.a, a.b))
        elif a.cmd == "notes":
            text = open(a.commits).read()
            try:
                data = json.loads(text)
            except json.JSONDecodeError:  # JSON lines: one {"message": ...} per line, as `gh api --jq` prints them
                data = [json.loads(l) for l in text.splitlines() if l.strip()]
            print(notes([c["message"] if isinstance(c, dict) else str(c) for c in data]), end="")
    except (ValueError, OSError, KeyError, json.JSONDecodeError) as e:
        print("release_check: %s" % e, file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
