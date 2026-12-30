#!/usr/bin/env python3
"""Exercise real Godot exits under load (#186), alternating quit and the window-close signal."""
import argparse
import os
from pathlib import Path
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--count", type=int, default=100)
    parser.add_argument("--godot", default=os.environ.get("GODOT", "godot"))
    args = parser.parse_args()
    if args.count < 1:
        parser.error("--count must be positive")
    cmd = [args.godot, "--headless", "--audio-driver", "Dummy", "--path", str(ROOT / "game"),
           "-s", "res://ui/dev/quit_check.gd", "--"]
    start = time.monotonic()
    for i in range(args.count):
        route = "window" if i % 2 else "quit"
        try:
            # Watchdog for the disposable process under test. A timeout always fails the suite.
            run = subprocess.run(cmd + (["--close"] if i % 2 else []), capture_output=True, text=True, timeout=15)
        except subprocess.TimeoutExpired as exc:
            print(f"FAIL {i+1}/{args.count} {route} did not exit\n{exc.stdout!r}\n{exc.stderr!r}", file=sys.stderr)
            return 1
        if (run.returncode or f"EXIT_ROUTE {route} " not in run.stdout or "outstanding=true" not in run.stdout
                or "ERROR:" in run.stderr or "Low-priority work still queued" in run.stderr):
            print(f"FAIL {i+1}/{args.count} {route} rc={run.returncode}\n{run.stdout}\n{run.stderr}", file=sys.stderr)
            return 1
        if (i + 1) % 10 == 0 or i + 1 == args.count:
            print(f"{i+1}/{args.count} clean exits under load ({time.monotonic() - start:.1f}s)", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
