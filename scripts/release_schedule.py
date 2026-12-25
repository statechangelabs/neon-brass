#!/usr/bin/env python3
"""The hourly release run on this Mac: put in with one command, taken out with one (docs/own-releases.md).

  scripts/release_schedule.py on --checkout=<folder> [--settings=<settings.json>] [--dry-run]
  scripts/release_schedule.py checkout --checkout=<folder> [--settings=...]    only the first part, to release from it by hand
  scripts/release_schedule.py off [--checkout-too] [--dry-run]
  scripts/release_schedule.py show

`on` puts in three things, and does nothing twice:
  1. a checkout of main for releases alone, with our settings (readable by us only); `hourly` keeps it up to date, so
     nobody works in it
  2. a launchd job, 40 minutes past every hour, also after sleep
  3. an Orca automation that asks `release.py attention` every hour, a plain check, and wakes an agent with the text of
     scripts/release_watch.md only when somebody should look. Whom it wakes is in the settings ("watch").
`off` takes out 2 and 3. The checkout holds the logs and what the runs remember, so it goes only with --checkout-too.
"""
import argparse
import json
import os
import plistlib
import shutil
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LABEL = "xyz.neonbrass.release"
PLIST = os.path.expanduser("~/Library/LaunchAgents/%s.plist" % LABEL)
NAME = "Neon Brass release: somebody should look"
PATH = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
WHERE = "gui/%d" % os.getuid()


class No(Exception):
    pass


def home(checkout):
    return os.path.join(checkout, "export", "releases")


def job(checkout, python):
    log = os.path.join(home(checkout), "schedule.log")
    return {"Label": LABEL, "ProgramArguments": [python, os.path.join(checkout, "scripts", "release.py"), "hourly"],
            "EnvironmentVariables": {"PATH": PATH}, "StartCalendarInterval": {"Minute": 40}, "StandardOutPath": log, "StandardErrorPath": log}


def automation(checkout, python, watch):
    with open(os.path.join(checkout, "scripts", "release_watch.md")) as f:
        text = f.read().replace("{checkout}", checkout).strip()
    args = ["orca", "automations", "create", "--name", NAME, "--trigger", "20 * * * *", "--bot", watch["bot"], "--runs-in", watch["runs_in"],
            "--precheck", "'%s' '%s' attention" % (python, os.path.join(checkout, "scripts", "release.py")), "--prompt", text]
    return args + (["--item", str(watch["item"])] if watch.get("item") else []) + ["--json"]


class Here:
    def __init__(self, dry):
        self.dry = dry

    def do(self, args, **kw):
        if self.dry:
            print("would run: " + " ".join(a if len(a) < 90 else a[:60].replace("\n", " ") + "..." for a in args))
            return ""
        p = subprocess.run(args, capture_output=True, text=True, stdin=subprocess.DEVNULL, **kw)
        if p.returncode:
            raise No("%s: %s" % (" ".join(args[:3]), (p.stderr or p.stdout).strip()[-400:]))
        return p.stdout

    def checkout(self, folder, settings):
        if not os.path.isdir(folder):
            origin = subprocess.run(["git", "-C", ROOT, "remote", "get-url", "origin"], capture_output=True, text=True, check=True).stdout.strip()
            self.do(["git", "clone", "-q", "--branch", "main", origin, folder])
        elif not self.dry:
            if self.do(["git", "-C", folder, "rev-parse", "--abbrev-ref", "HEAD"]).strip() != "main" or self.do(["git", "-C", folder, "status", "--porcelain"]).strip():
                raise No("%s is not a clean checkout of main; it has to be one for releases alone" % folder)
        if not self.dry and not os.path.isfile(os.path.join(folder, "scripts", "release.py")):
            raise No("main does not have scripts/release.py yet")
        target = os.path.join(home(folder), "settings.json")
        if os.path.isfile(target):
            return
        if self.dry:
            print("would copy: %s -> %s" % (settings, target))
            return
        os.makedirs(home(folder), exist_ok=True)
        with open(os.open(target, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w") as f:
            json.dump(settings_of(settings), f, indent=2)

    def on(self, folder, settings):
        s = settings_of(settings)
        if "store" not in s.get("players", {}):
            raise No("the settings do not say yet where players' releases go")
        self.checkout(folder, settings)
        python = shutil.which("python3", path=PATH)
        if self.dry:
            print("would write: %s\n%s" % (PLIST, plistlib.dumps(job(folder, python)).decode()))
        else:
            with open(PLIST, "wb") as f:
                plistlib.dump(job(folder, python), f)
        subprocess.run(["launchctl", "bootout", WHERE + "/" + LABEL], capture_output=True) if not self.dry else None
        self.do(["launchctl", "bootstrap", WHERE, PLIST])
        if not s.get("watch"):
            print("nobody is woken: the settings name nobody (\"watch\")")
        elif not found():
            self.do(automation(folder if not self.dry or os.path.isdir(folder) else ROOT, python, s["watch"]))
        print("on" if not self.dry else "nothing was changed")

    def off(self, too):
        folder = installed()
        subprocess.run(["launchctl", "bootout", WHERE + "/" + LABEL], capture_output=True) if not self.dry else None
        for i in found():
            self.do(["orca", "automations", "remove", i])
        if os.path.exists(PLIST):
            print("would delete: " + PLIST) if self.dry else os.remove(PLIST)
        if folder and too:
            if subprocess.run(["git", "-C", folder, "status", "--porcelain"], capture_output=True, text=True).stdout.strip():
                raise No("%s has changes of somebody's, so it stays" % folder)
            print("would delete: " + folder) if self.dry else shutil.rmtree(folder)
        elif folder:
            print("the checkout stays, with its logs: " + folder)
        print("off" if not self.dry else "nothing was changed")


def settings_of(path):
    with open(path) as f:
        return json.load(f)


def installed():
    """The checkout the job runs from, or None."""
    if not os.path.isfile(PLIST):
        return None
    with open(PLIST, "rb") as f:
        return os.path.dirname(os.path.dirname(plistlib.load(f)["ProgramArguments"][1]))


def found():
    """The ids of our automation."""
    p = subprocess.run(["orca", "automations", "list", "--json"], capture_output=True, text=True, timeout=60)
    if p.returncode:
        raise No("Orca does not list its automations: " + p.stderr.strip()[-300:])
    r = json.loads(p.stdout)["result"]
    return [a["id"] for a in (r if isinstance(r, list) else r.get("automations", [])) if a["name"] == NAME]


def show():
    folder = installed()
    running = subprocess.run(["launchctl", "print", WHERE + "/" + LABEL], capture_output=True).returncode == 0
    print("the hourly job is %s%s" % ("on" if running else "OFF", ", from " + folder if folder else ""))
    print("somebody is woken when needed: %s" % ("yes" if found() else "NO"))
    if folder:
        subprocess.run([sys.executable, os.path.join(folder, "scripts", "release.py"), "status"])


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("what", choices=["on", "checkout", "off", "show"])
    ap.add_argument("--checkout")
    ap.add_argument("--settings", default=os.path.join(home(ROOT), "settings.json"))
    ap.add_argument("--checkout-too", action="store_true")
    ap.add_argument("--dry-run", action="store_true")
    a = ap.parse_args()
    folder = os.path.abspath(os.path.expanduser(a.checkout)) if a.checkout else installed()
    if a.what in ("on", "checkout") and not folder:
        ap.error("--checkout is needed")
    here = Here(a.dry_run)
    try:
        {"on": lambda: here.on(folder, a.settings), "checkout": lambda: here.checkout(folder, a.settings),
         "off": lambda: here.off(a.checkout_too), "show": show}[a.what]()
    except (No, OSError) as e:
        print("release_schedule: %s" % e, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
