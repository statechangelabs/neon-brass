#!/usr/bin/env python3
"""Export-level music check (#117): run a built game and read which music stream starts.

The game prints "[audio] music.<playlist> -> <path>" when it starts a track and --audio-log is
given. This launches the build (or the Godot editor on game/, --godot=...) once per way into a
match and once for the menu, and fails unless:

  - the main menu starts the vocal version of "Neon Brass";
  - Spectate AI vs AI, Quick Battle / Play (--play) under Depth and under Rush (--ruleset=v1)
    each start with the dark battle piece and nothing else first.

  python3 scripts/music_check.py --app="export/Neon Brass.app/Contents/MacOS/Neon Brass"
  python3 scripts/music_check.py --godot=godot      # same check from source

Prints one JSON line; exit 0 on pass. Standard library only. It opens a window for a few seconds
per case (add --headless to the game with --extra=--headless where there is no display).
"""
import argparse, json, os, re, subprocess, sys, tempfile, time

RD = "res://assets/audio/music/ray_deck/"
MENU = {RD + "neon_brass_b.ogg"}
OPENS = "res://assets/audio/music/neon_brass_generated/battle_brass.ogg"
LINE = re.compile(r"\[audio\] music\.(\w+) -> (\S+)")
# (case, extra game args, playlist, accepted first streams)
CASES = [
    ("menu", [], "menu", MENU),
    ("setup", ["--menu-page=setup"], "menu", MENU),
    ("play-depth", ["--play"], "battle", {OPENS}),
    ("play-rush", ["--play", "--ruleset=v1"], "battle", {OPENS}),
    ("spectate-depth", ["--spectate"], "battle", {OPENS}),
    ("spectate-rush", ["--spectate", "--ruleset=v1"], "battle", {OPENS}),
]


def first_stream(cmd, seconds, log):
    with open(log, "w") as f:
        p = subprocess.Popen(cmd, stdout=f, stderr=subprocess.STDOUT)
        end = time.time() + seconds
        got = None
        while time.time() < end and got is None:
            time.sleep(0.5)
            m = LINE.search(open(log, errors="replace").read())
            got = m.groups() if m else None
            if p.poll() is not None:
                break
        p.terminate()
        try:
            p.wait(10)
        except subprocess.TimeoutExpired:
            p.kill()
    return got


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--app", help="exported game executable")
    ap.add_argument("--godot", help="godot binary; runs --path game")
    ap.add_argument("--game", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "game"), help="project folder for --godot")
    ap.add_argument("--seconds", type=float, default=25)
    ap.add_argument("--extra", action="append", default=[], help="extra engine arg, e.g. --headless")
    ap.add_argument("--log-dir", default=tempfile.mkdtemp(prefix="music_check_"))
    a = ap.parse_args()
    if bool(a.app) == bool(a.godot):
        sys.exit("give exactly one of --app / --godot")
    base = [a.app] if a.app else [a.godot, "--path", a.game]
    base += a.extra
    os.makedirs(a.log_dir, exist_ok=True)
    rows, bad = {}, []
    for name, args, want_pl, ok in CASES:
        got = first_stream(base + ["--"] + args + ["--audio-log"], a.seconds, os.path.join(a.log_dir, name + ".log"))
        rows[name] = {"playlist": got[0] if got else None, "stream": got[1] if got else None}
        if got is None or got[0] != want_pl or got[1] not in ok:
            bad.append(f"{name}: first stream {got}, wanted {want_pl} in {sorted(ok)}")
    print(json.dumps({"music_check": "fail" if bad else "pass", "bad": bad, "rows": rows, "logs": a.log_dir}))
    sys.exit(1 if bad else 0)


main()
