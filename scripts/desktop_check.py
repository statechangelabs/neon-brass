#!/usr/bin/env python3
"""Check a desktop download (#67): fetch it from the site the way a player does (or take a
local package), check its size and SHA-256 against the manifest, unpack it, and launch it:

  1. a headless match from the packaged game, which must print the same final hash as the
     reference (--expect-hash, e.g. from the Godot editor on the same commit), so the export
     carries the whole game and the simulation stays deterministic on that platform; its
     trace must land at an absolute path (the user data folder) and record the built commit;
  2. the main menu, headless, for a few hundred frames, which must log no script errors;
  3. with --screenshot=<png> (needs a display), the rendered main menu saved to that file, with no shader
     errors. On a Mac the window stays behind all others; nowhere does it make a sound.

  python3 scripts/desktop_check.py --site=https://neon-brass.pages.dev --channel=latest --platform=mac
  python3 scripts/desktop_check.py --package=export/desktop/neon-brass-<v>-linux-x86_64.tar.gz --platform=linux

Exit 0 when every step passed. Standard library only, so it runs on any runner. docs/downloads.md.
"""
import argparse
import contextlib
import hashlib
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import tarfile
import tempfile
import time
import urllib.request
import zipfile

try:
    import fcntl
except ImportError:  # Windows
    fcntl = None

MATCH_ARGS = ["--match=default", "--seed=7", "--max-ticks=3000"]
ERROR_RE = re.compile(r"SCRIPT ERROR|SHADER ERROR|Parse Error|Compile Error|Failed to load|Can't open|FATAL|Segmentation")
EXECUTABLES = {
    "mac": os.path.join("Neon Brass.app", "Contents", "MacOS", "Neon Brass"),
    # The console twin prints to the terminal; the plain .exe is a GUI program and does not.
    "windows": os.path.join("Neon Brass", "Neon Brass.console.exe"),
    "linux": os.path.join("neon-brass", "neon-brass.x86_64"),
}


def log(msg):
    print("desktop_check: " + msg, flush=True)


def fetch(url, dest=None):
    req = urllib.request.Request(url, headers={"User-Agent": "neon-brass-desktop-check"})
    with urllib.request.urlopen(req, timeout=600) as r:
        if dest is None:
            return r.geturl(), r.read()
        with open(dest, "wb") as f:
            shutil.copyfileobj(r, f, 1 << 20)
        return r.geturl(), None


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def signature_problem(app, which=None, run=None):
    """Why a Mac bundle's signature cannot be trusted ("" when codesign verifies it).

    A bundle edited after signing (for example to add circuit.json) has a stale seal. A host without codesign
    cannot verify or renew it, so it must not pass the package off as valid."""
    which = which or shutil.which
    run = run or subprocess.run
    codesign = which("codesign")
    if not codesign:
        return "cannot verify the macOS app signature: codesign is unavailable on this host (refusing to pass a possibly stale bundle)"
    r = run([codesign, "--verify", "--deep", "--strict", app], capture_output=True, text=True)
    if r.returncode != 0:
        detail = ((r.stderr or "") + (r.stdout or "")).strip().splitlines()
        why = detail[0] if detail else "codesign --verify failed"
        return "the macOS app signature is missing or stale: %s" % why
    return ""


def circuit_problem(path):
    """What is wrong with a Mac bundle's Contents/Resources/circuit.json ("" when it is there and valid)."""
    if not os.path.isfile(path):
        return "the Mac app has no Contents/Resources/circuit.json for The Circuit"
    try:
        with open(path, encoding="utf-8") as f:
            game = json.load(f)
    except (OSError, ValueError) as e:
        return "Contents/Resources/circuit.json cannot be read: %s" % e
    if not isinstance(game, dict):
        return "Contents/Resources/circuit.json is not a JSON object"
    if game.get("circuit") != 1:
        return "circuit.json must say \"circuit\": 1"
    if game.get("game") != "neon-brass":
        return "circuit.json names game %r, not 'neon-brass'" % (game.get("game"),)
    services = game.get("services")
    if not isinstance(services, list) or "openai_compat" not in services:
        return "circuit.json must declare openai_compat under services (got %r)" % (services,)
    commands = game.get("commands")
    if not isinstance(commands, dict) or not commands.get("run") or not commands.get("verify"):
        return "circuit.json needs run and verify commands"
    return ""


def unpack(package, dest):
    if package.endswith(".tar.gz"):
        with tarfile.open(package) as t:
            if hasattr(tarfile, "data_filter"):
                t.extractall(dest, filter="data")
            else:
                t.extractall(dest)
    elif sys.platform == "darwin" and shutil.which("ditto"):
        # What Archive Utility does: keeps permissions and the app's signature intact.
        subprocess.run(["ditto", "-x", "-k", package, dest], check=True)
    else:
        with zipfile.ZipFile(package) as z:
            for info in z.infolist():
                path = z.extract(info, dest)
                mode = (info.external_attr >> 16) & 0o777
                if mode:
                    os.chmod(path, mode)


IN_USE = ".in-use"  # a run holds a lock on this file in its work folder; the system lets go of it however the run ends


def mark_in_use(work):
    f = open(os.path.join(work, IN_USE + ".new"), "w")
    fcntl.flock(f, fcntl.LOCK_EX)
    os.rename(f.name, os.path.join(work, IN_USE))  # locked before it has its name, so no other run ever finds it free
    return f


def clear_abandoned(prefix):
    """Delete the work folders of runs that were killed."""
    top = tempfile.gettempdir()
    for name in os.listdir(top):
        if name.startswith(prefix):
            with contextlib.suppress(OSError):  # a run that goes on holds the lock, or there is none: not ours to judge
                with open(os.path.join(top, name, IN_USE)) as f:
                    fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
                    shutil.rmtree(os.path.join(top, name), ignore_errors=True)


@contextlib.contextmanager
def work_folder(given, prefix):
    """Where a test unpacks its copies of the game, 0.3 GB each. A folder the caller names stays, to look into it.
    Otherwise it is a new temporary one, which goes when the test ends: passed, failed or stopped (Ctrl-C, SIGTERM,
    SIGHUP). `kill -9` leaves no time for that, so on a Mac and on Linux the next run clears up after it."""
    if given:
        os.makedirs(given, exist_ok=True)
        yield os.path.abspath(given)
        return
    if fcntl:
        clear_abandoned(prefix)
    signals = [getattr(signal, n) for n in ("SIGTERM", "SIGHUP") if hasattr(signal, n)]
    for s in signals:
        signal.signal(s, lambda number, frame: sys.exit(128 + number))
    work = tempfile.mkdtemp(prefix=prefix)
    try:
        with mark_in_use(work) if fcntl else contextlib.nullcontext():
            yield work
    finally:
        for s in signals + [signal.SIGINT]:  # a second Ctrl-C does not leave half of it behind
            signal.signal(s, signal.SIG_IGN)
        shutil.rmtree(work, ignore_errors=True)


def run(cmd, timeout, env=None, cwd=None):
    """(returncode or None on timeout, combined output)."""
    start = time.time()
    with tempfile.TemporaryFile() as out:
        p = subprocess.Popen(cmd, stdout=out, stderr=subprocess.STDOUT, env=env, cwd=cwd)
        try:
            code = p.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            p.kill()
            p.wait()
            code = None
        except BaseException:  # this test was stopped: the game goes with it
            p.kill()
            p.wait()
            raise
        out.seek(0)
        text = out.read().decode("utf-8", "replace")
    log("ran %s in %.1f s, exit %s" % (os.path.basename(cmd[0]), time.time() - start, code))
    return code, text


def run_drawn(exe, shot, env=None, cwd=None):
    """run(), for a start that draws the menu into the file `shot`: silent, and on a Mac in a window behind all others,
    which macOS would slow down after half a minute without NSAppSleepDisabled. Elsewhere the machine may have no
    graphics card, and a driver in software needs seconds for a frame, so the picture is smaller and taken after fewer."""
    args, quiet, timeout = ["--screenshot=" + shot, "--shot-after=6"], ["--audio-driver", "Dummy", "--resolution", "1600x900"], 120
    if sys.platform != "darwin":
        args[1], quiet[-1], timeout = "--shot-after=2", "960x540", 420
        if sys.platform == "win32":  # beside the screen: somebody may sit at it
            quiet += ["--position", "-4000,-4000"]
        return run([exe] + quiet + ["--"] + args, timeout, env, cwd)
    app = os.path.dirname(os.path.dirname(os.path.dirname(exe)))
    with tempfile.TemporaryDirectory() as d:
        logs = [os.path.join(d, n) for n in ("out", "err")]
        for path in logs:
            open(path, "w").close()
        code = None
        try:
            code, text = run(["open", "-g", "-n", "-W", "-a", app, "--stdout", logs[0], "--stderr", logs[1], "--args"] + quiet
                             + ["-NSAppSleepDisabled", "YES", "--"] + args, timeout, env, cwd)
        finally:
            if code is None:  # `open` was stopped, not the game it had opened
                subprocess.run(["pkill", "-f", exe], capture_output=True)
        return code, text + "".join(open(path, errors="replace").read() for path in logs)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--platform", required=True, choices=sorted(EXECUTABLES))
    ap.add_argument("--site", help="download from this site, e.g. https://neon-brass.pages.dev")
    ap.add_argument("--channel", default="latest", choices=["latest", "preview"])
    ap.add_argument("--package", help="check this local package instead of downloading one")
    ap.add_argument("--manifest", help="with --package: the manifest.json to check it against")
    ap.add_argument("--expect-hash", default="", help="final_hash_hex the headless match must print")
    ap.add_argument("--expect-commit", default="", help="commit the match's trace must record (default: the manifest's)")
    ap.add_argument("--screenshot", help="also save the rendered main menu to this PNG (needs a display)")
    ap.add_argument("--workdir", help="where to download and unpack; it stays (default: a temporary folder, deleted at the end)")
    ap.add_argument("--json-out", help="write the results to this JSON file")
    a = ap.parse_args()
    if bool(a.site) == bool(a.package):
        ap.error("give exactly one of --site and --package")
    with work_folder(a.workdir, "nb-desktop-check-") as work:
        return check(a, work)


def accepts_own_folder(exe, env, work):
    """Ask this build's updater. A layout change must not strand its new installations."""
    code, text = run([exe, "--headless", "--audio-driver", "Dummy", "--", "--version"], 120, env, cwd=work)
    for line in text.splitlines():
        if line.startswith("{"):
            try:
                info = json.loads(line)
            except ValueError:
                continue
            if isinstance(info, dict) and "version" in info:
                return code == 0 and info.get("install_folder_ok") is True
    return False


def check(a, work):
    results = {"platform": a.platform, "ok": False}
    failures = []

    if a.site:
        site = a.site.rstrip("/")
        prefix = "/download/" if a.channel == "latest" else "/download/%s/" % a.channel
        manifest_url = site + "/download/%s.json" % a.channel
        manifest = json.loads(fetch(manifest_url)[1])
        entry = manifest["files"][a.platform]
        package = os.path.join(work, entry["name"])
        final_url, _ = fetch(site + prefix + a.platform, package)
        log("downloaded %s%s%s -> %s" % (site, prefix, a.platform, final_url))
        results.update(version=manifest["version"], download=site + prefix + a.platform, file_url=final_url)
    else:
        package = os.path.abspath(a.package)
        entry = manifest = None
        if a.manifest:
            manifest = json.load(open(a.manifest))
            entry = manifest["files"][a.platform]
            results["version"] = manifest["version"]

    if not a.expect_commit and manifest is not None:
        a.expect_commit = manifest.get("commit", "")
    size, digest = os.path.getsize(package), sha256(package)
    results.update(file=os.path.basename(package), size=size, sha256=digest)
    if entry is not None:
        if size != entry["size"] or digest != entry["sha256"]:
            failures.append("size/SHA-256 differ from the manifest (%d %s, manifest %d %s)"
                            % (size, digest, entry["size"], entry["sha256"]))
        else:
            log("size %d and SHA-256 %s match the manifest" % (size, digest))

    unpacked = os.path.join(work, "unpacked")
    shutil.rmtree(unpacked, ignore_errors=True)
    unpack(package, unpacked)
    exe = os.path.join(unpacked, EXECUTABLES[a.platform])
    if not os.path.isfile(exe):
        failures.append("no %s in the package" % EXECUTABLES[a.platform])
    else:
        if a.platform == "mac":
            app = os.path.join(unpacked, "Neon Brass.app")
            why = signature_problem(app)
            results["signature"] = {"ok": not why}
            if why:
                failures.append(why)
            else:
                log("macOS app signature verifies with codesign --verify --deep --strict")
            cpath = os.path.join(app, "Contents", "Resources", "circuit.json")
            why = circuit_problem(cpath)
            results["circuit"] = {"path": "Contents/Resources/circuit.json", "ok": not why}
            if why:
                failures.append(why)
            else:
                log("Mac app carries Contents/Resources/circuit.json (openai_compat declared)")
        # As a player's game runs: no NB_OUT_ROOT, so traces go to the user data folder (RunnerUtil.repo_root).
        env = {k: v for k, v in os.environ.items() if k not in ("NB_OUT_ROOT", "NB_GIT_SHA")}
        results["install_folder_ok"] = accepts_own_folder(exe, env, work)
        if not results["install_folder_ok"]:
            failures.append("the packaged updater did not accept its own fresh installation")
        # 1. A headless match from the packaged game, started from another folder.
        code, text = run([exe, "--headless", "--"] + MATCH_ARGS, 300, env, cwd=work)
        line = next((l for l in reversed(text.splitlines()) if l.startswith("{") and "final_hash_hex" in l), None)
        summary = json.loads(line) if line else {}
        got = summary.get("final_hash_hex", "")
        results["match"] = {k: summary.get(k) for k in ("winner", "ticks", "final_hash_hex", "trace", "replay")}
        if code != 0 or not got:
            failures.append("headless match: exit %s, no summary line\n%s" % (code, text[-3000:]))
        elif a.expect_hash and got != a.expect_hash:
            failures.append("headless match hash %s, expected %s" % (got, a.expect_hash))
        else:
            log("headless match: %s ticks, hash %s%s" % (summary.get("ticks"), got,
                                                          " (as expected)" if a.expect_hash else ""))
        for k in ("trace", "replay"):
            p = summary.get(k) or ""
            if not os.path.isabs(p) or not os.path.isfile(p):
                failures.append("headless match: its %s '%s' is not a file at an absolute path" % (k, p))
        if summary.get("trace") and os.path.isfile(summary["trace"]):
            with open(summary["trace"], encoding="utf-8") as f:
                sha = json.loads(f.readline()).get("git_sha", "")
            results["match"]["git_sha"] = sha
            if a.expect_commit and sha != a.expect_commit:
                failures.append("headless match: trace records commit '%s', expected %s" % (sha, a.expect_commit))
            else:
                log("trace written to %s, commit %s" % (summary["trace"], sha))
        # 2. The main menu, headless.
        code, text = run([exe, "--headless", "--quit-after", "600"], 180, env, cwd=work)
        errors = [l for l in text.splitlines() if ERROR_RE.search(l)]
        results["menu"] = {"exit": code, "errors": errors[:20]}
        if code not in (0, None) or errors:
            failures.append("main menu: exit %s, %d error lines\n%s" % (code, len(errors), text[-3000:]))
        else:
            log("main menu ran 600 frames headless with no script errors")
        # 3. The rendered menu.
        if a.screenshot:
            shot = os.path.abspath(a.screenshot)
            if os.path.exists(shot):
                os.remove(shot)
            code, text = run_drawn(exe, shot, env, cwd=work)
            errors = [l for l in text.splitlines() if ERROR_RE.search(l)]
            results["screenshot"] = shot if os.path.isfile(shot) else None
            results["driver"] = next((l.strip() for l in text.splitlines() if "Using Device" in l), "")
            if not os.path.isfile(shot):
                failures.append("rendered menu: no screenshot (exit %s)\n%s" % (code, text[-3000:]))
            elif errors:
                failures.append("rendered menu: %d error lines\n%s" % (len(errors), "\n".join(errors[:10])))
            else:
                log("rendered main menu saved to " + shot)

    results["ok"] = not failures
    results["failures"] = failures
    if a.json_out:
        with open(a.json_out, "w") as f:
            json.dump(results, f, indent=2)
    for f in failures:
        log("FAIL " + f)
    log("%s: %s" % (a.platform, "all checks passed" if not failures else "%d check(s) failed" % len(failures)))
    return 0 if not failures else 1


if __name__ == "__main__":
    sys.exit(main())
