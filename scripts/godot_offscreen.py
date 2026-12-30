#!/usr/bin/env python3
"""Run Godot with real rendering and no window (macOS).

    scripts/godot_offscreen.py --path game -- --spectate --screenshot=/abs/out.png --shot-after=20
    GODOT=scripts/godot_offscreen.py scripts/make_video.sh --seed=7

Use it in place of `godot` for screenshots, Movie Maker and renders while someone is working on
the machine. `--headless` draws nothing; an ordinary run opens a window and takes the keyboard.
Godot's editor shows a running game inside itself through `--embedded`, which draws with Metal
into a surface of its own and never opens a window. That mode needs a debugger on the other end
and crashes without one, so this listens as one and throws away what it is told.

On other systems it runs Godot as it is. Env: GODOT_BIN (default "godot"). --resolution works,
also beyond the size of the display (3200x1800 gives the game's screen at twice its lettering).
Exit code: Godot's.
"""
import os
import signal
import socket
import subprocess
import sys
import threading


def drain(conn):
    try:
        while conn.recv(65536):
            pass
    except OSError:
        pass


def listen(server):
    while True:
        try:
            conn, _ = server.accept()
        except OSError:
            return
        threading.Thread(target=drain, args=(conn,), daemon=True).start()


def main():
    godot = os.environ.get("GODOT_BIN", "godot")
    args = sys.argv[1:]
    if sys.platform != "darwin" or "--headless" in args:
        os.execvp(godot, [godot] + args)
    server = socket.create_server(("127.0.0.1", 0))
    threading.Thread(target=listen, args=(server,), daemon=True).start()
    port = server.getsockname()[1]
    # --ignore-error-breaks: a script error is printed as usual instead of waiting for a debugger to answer.
    child = subprocess.Popen([godot, "--embedded", "--ignore-error-breaks",
                              "--remote-debug", f"tcp://127.0.0.1:{port}"] + args)
    for s in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
        signal.signal(s, lambda *_: child.terminate())
    code = child.wait()
    sys.exit(128 - code if code < 0 else code)


if __name__ == "__main__":
    main()
