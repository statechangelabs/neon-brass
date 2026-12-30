#!/usr/bin/env python3
"""Sees to it that the films of the website's flight are there (docs/web.md, "The flight").

    scripts/web_films.py          # web/statechange/flight/*.mp4: fetches what is missing or old from the live site

They are too heavy for the repository, about 60 MB, and new whenever the game's look changes. Whoever takes the flight
again has them (scripts/web_flight.sh). Everybody else gets them from the site that is live, and web/statechange/flight/war.json
says by a checksum which ones belong to this page. Exit code 1: some could not be had; the page then shows still battles.
"""
import hashlib
import json
import pathlib
import sys
import urllib.request

HERE = pathlib.Path(__file__).resolve().parent.parent / "web/statechange/flight"
LIVE = "https://neonbrass.statechange.ai/flight/"


def right(path, want):
    return path.is_file() and hashlib.sha256(path.read_bytes()).hexdigest()[:16] == want


def main():
    missing = []
    for name, want in json.loads((HERE / "war.json").read_text()).get("sums", {}).items():
        path = HERE / name
        if right(path, want):
            continue
        try:
            request = urllib.request.Request(LIVE + name + "?v=" + want, headers={"User-Agent": "site-build"})
            path.write_bytes(urllib.request.urlopen(request, timeout=120).read())
        except OSError as e:
            print(f"web_films: {name}: {e}", file=sys.stderr)
        if not right(path, want):
            path.unlink(missing_ok=True)
            missing.append(name)
    if missing:
        print("web_films: not to be had: " + ", ".join(missing), file=sys.stderr)
    return 1 if missing else 0


if __name__ == "__main__":
    sys.exit(main())
