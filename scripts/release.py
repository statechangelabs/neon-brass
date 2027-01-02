#!/usr/bin/env python3
"""Make a player release from a Mac: build, sign, start on all three systems, publish (docs/release-command.md).

  scripts/release.py ready                      what is missing now; changes nothing
  scripts/release.py run --to=rehearsal         a whole release to a place no game asks; deleted again at the end
  scripts/release.py run --to=players           a release, if one is due and everything is there
  scripts/release.py hourly                     for a schedule: bring this checkout up to date, then the line above
  scripts/release.py back                       the version before is offered again at once, and goes out under a new number
  scripts/release.py attention [--peek]         exit 0 and say why, if somebody should look; else exit 1
  scripts/release.py status                     the last runs, and what is waited for, failed or held

run takes --commit=<sha> (default: the tip of main), --force (no hour of quiet, no change needed) and, for a rehearsal,
--skip=sign,notary,mac,linux,windows and --fail-at=<step>.

A run stops at the first step that fails, and players notice nothing before the step "publish". Exit 0: released, nothing
to do, or waiting; 1: failed; 2: not allowed. Where a release goes and what it is signed with is in <home>/settings.json,
never here; <home> is export/releases in this checkout, or $NB_RELEASE_HOME. scripts/release_settings.example.json shows
its form.
"""
import argparse
import concurrent.futures
import contextlib
import datetime
import fcntl
import hashlib
import http.server
import json
import os
import re
import shutil
import subprocess
import sys
import threading
import time
import traceback
import urllib.error
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "scripts"))
import release_check as rc  # noqa: E402
import release_machines as machines  # noqa: E402
from release_store import Changed, Store, StoreError  # noqa: E402
import update_offer  # noqa: E402

REPO = "statechangelabs/neon-brass"
SITE = "https://neonbrass.rakheja.xyz"
PLATFORMS = ("mac", "windows", "linux")
HOUR = 3600
TELL_AFTER, TELL_AGAIN, SILENT_AFTER = 6 * HOUR, 24 * HOUR, 3 * HOUR
TRIES = 3          # for one commit; then it waits for a new commit or a person, so nothing is built and rented all day
KEEP_RUNS = 3      # folders of past runs


class Failed(Exception):
    def __init__(self, step, why):
        super().__init__(why)
        self.step, self.why = step, why


class NotNow(Exception):
    """Something could not be asked at this moment: no network, GitHub or the site does not answer. It is waited for."""


def now():
    return time.time()


def stamp(t=None):
    return datetime.datetime.fromtimestamp(now() if t is None else t, datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def number(version):
    m = rc.VERSION_RE.match(version or "")
    return tuple(int(g) for g in m.groups()) if m else (0, 0, 0)


def after(*versions):
    """The next version: the highest of these with its last number plus one. A number that players could once see is
    never used for something else, so what was published counts and not only what was tagged."""
    a, b, c = max(number(v) for v in versions)
    return "%d.%d.%d" % (a, b, c + 1)


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def one_thread(project):
    """Let Godot import on one thread in this copy of the project. On several, 4.7.2 crashed in 3 of 7 clean imports on a Mac,
    each time at a font it handles on a side thread; on one thread it did not (godotengine/godot#114121 names the same way
    round it). It costs some ten seconds. The result differs no more than two imports on several threads do from each
    other. To be taken out when Godot has mended it."""
    with open(project) as f:
        text = f.read()
    line = "import/use_multiple_threads=false\n"
    text, found = re.subn(r"(?m)^\[editor\]\n+", lambda m: "[editor]\n\n" + line, text, count=1)
    with open(project, "w") as f:
        f.write(text if found else text.rstrip("\n") + "\n\n[editor]\n\n" + line)


def get(url, path=None, timeout=60):
    """What a player's download gets: the bytes, or with a path the file. Returns (final address, bytes or None)."""
    req = urllib.request.Request(url, headers={"User-Agent": "neon-brass-desktop-check", "Cache-Control": "no-cache"})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        if path is None:
            return r.geturl(), r.read()
        with open(path, "wb") as f:
            shutil.copyfileobj(r, f, 1 << 20)
        return r.geturl(), None


class State:
    """What one run leaves for the next: state.json, and a line per run in log.jsonl."""

    def __init__(self, home):
        self.path, self.log = os.path.join(home, "state.json"), os.path.join(home, "log.jsonl")
        self.load()

    def load(self):
        self.d = {}
        if os.path.isfile(self.path):
            with open(self.path) as f:
                self.d = json.load(f)

    def save(self):
        tmp = self.path + ".new"
        with open(tmp, "w") as f:
            json.dump(self.d, f, indent=2)
        os.replace(tmp, self.path)

    def set(self, **kw):
        self.load()  # `back` and `attention` may have written while a run was going
        for k, v in kw.items():
            if v is None:
                self.d.pop(k, None)
            else:
                self.d[k] = v
        self.save()

    def note(self, target, result, detail, version=""):
        line = {"time": stamp(), "to": target, "result": result, "version": version, "detail": detail}
        with open(self.log, "a") as f:
            f.write(json.dumps(line) + "\n")
        if target == "players":
            self.set(last=dict(line, at=now()))
        print("release: %s%s: %s" % (result, " " + version if version else "", detail), flush=True)


class Tools:
    """Everything that reaches outside this process, in one place, so that the tests can stand in for it."""

    def __init__(self, home, settings):
        self.home, self.settings = home, settings

    def run(self, args, log=None, env=None, cwd=ROOT, timeout=3600, heavy=False):
        if heavy:  # the build is the one long piece of work, so where turns have a limit it can have another kind of turn
            turn = self.settings.get("heavy", [])
            args = list(self.settings.get("heavy_build", turn) if heavy == "build" else turn) + list(args)
        process_env = os.environ.copy()
        for key, value in (env or {}).items():
            if value is None:
                process_env.pop(key, None)
            else:
                process_env[key] = value
        if log is None:
            return subprocess.run(args, capture_output=True, text=True, env=process_env, cwd=cwd, timeout=timeout, stdin=subprocess.DEVNULL)
        with open(log, "a") as f:
            f.write("\n$ %s\n" % " ".join(args))
            f.flush()
            return subprocess.run(args, stdout=f, stderr=subprocess.STDOUT, env=process_env, cwd=cwd, timeout=timeout, stdin=subprocess.DEVNULL)

    def out(self, *args, cwd=ROOT):
        p = self.run(args, cwd=cwd, timeout=300)
        if p.returncode:
            raise NotNow("%s: %s" % (" ".join(args[:3]), (p.stderr or p.stdout).strip()[-300:]))
        return p.stdout.strip()

    # --- what is so now -----------------------------------------------------------------------------------------

    def facts(self, commit=None):
        self.out("git", "fetch", "-q", "--tags", "origin", "main")
        tags = self.out("git", "tag", "-l", "v*")
        last = rc.parse_tags(tags)[-1][1]
        main = self.out("git", "rev-parse", "origin/main")
        commit = self.out("git", "rev-parse", commit + "^{commit}") if commit else main
        if self.run(["git", "merge-base", "--is-ancestor", commit, main]).returncode:
            raise Failed("facts", "%s is not on main; players get only what is on main" % commit[:7])
        return {"tags": tags, "last_tag": last, "main": main, "commit": commit,
                "main_time": rc.parse_time(self.out("git", "log", "-1", "--format=%cI", main)),
                "changed": self.out("git", "diff", "--name-only", "%s...%s" % (last, main)).splitlines(),
                "messages": self.out("git", "log", "--reverse", "--format=%B%x00", "%s..%s" % (last, commit)).split("\0"),
                "published": self.published()}

    def changed_since(self, commit):
        return self.out("git", "diff", "--name-only", commit, "origin/main").splitlines()

    def published(self):
        """The manifest players get now."""
        try:
            return json.loads(get(SITE + "/download/latest.json")[1])
        except (OSError, ValueError) as e:
            raise NotNow("the site does not say which version players have: %s" % e)

    def github_releases(self):
        """Why GitHub could release at the same time, or None. A tag pushed from here also starts desktop.yml as long
        as it is on, and it would build the same version again and put it over this one."""
        flows = json.loads(self.out("gh", "api", "repos/%s/actions/workflows" % REPO))["workflows"]
        ours = [w for w in flows if os.path.basename(w["path"]) in ("release.yml", "desktop.yml")]
        on = [w["name"] for w in ours if w["state"] == "active"]
        if on:
            return "still switched on at GitHub: " + ", ".join(on)
        for w in ours:
            for state in ("in_progress", "queued"):
                if json.loads(self.out("gh", "api", "repos/%s/actions/workflows/%s/runs?status=%s" % (REPO, w["id"], state)))["total_count"]:
                    return "a run of '%s' is still going at GitHub" % w["name"]
        return None

    def sweep(self):
        """Every run ends what an earlier one left rented, whether a release is due or not."""
        with contextlib.suppress(machines.MachineError):  # said by `missing` when it matters
            machines.sweep()

    def missing(self, target, skip=()):
        """What a run needs and does not have at this moment, in words for people. Seconds, before anything is built."""
        s, out = self.settings, []
        for tool in ["git", "zip", "aws", s.get("godot", "godot")] + ([] if "linux" in skip else ["doctl"]) + (["gh"] if target == "players" else []):
            if not shutil.which(tool):
                out.append("the program %s is missing" % tool)
        if shutil.disk_usage(self.home).free < s.get("free_gb", 20) * 1e9:
            out.append("there is too little free space")
        if "sign" not in skip:
            ids = self.run(["security", "find-identity", "-v", "-p", "codesigning"], timeout=30).stdout
            if '"%s"' % s["apple"]["identity"] not in ids:
                out.append("the certificate for the Mac version cannot be used")
            if "notary" not in skip and self.run(["xcrun", "notarytool", "history", *s["apple"]["notary_login"]], timeout=60).returncode:
                out.append("the login for Apple's check cannot be used now")
        for name in ["store", "copy"]:
            if s.get(target, {}).get(name):
                try:
                    Store(s[target][name], self.home).reachable()
                except StoreError as e:
                    out.append("the storage cannot be used: %s" % e)
        if target not in s:
            out.append("the settings do not say where a release for %s goes" % target)
        if "linux" not in skip:
            try:
                machines.ours()
            except machines.MachineError as e:
                out.append("no Linux machine can be rented now: %s" % e)
        if "windows" not in skip:
            why = machines.Windows(s["windows"], self.home).there()
            if why:
                out.append(why)
        return out

    # --- the steps ----------------------------------------------------------------------------------------------

    def must(self, step, args, log, **kw):
        try:
            p = self.run(args, log=log, **kw)
        except subprocess.TimeoutExpired:
            raise Failed(step, "%s did not end in time (%s)" % (os.path.basename(args[0]), log))
        if p.returncode:
            with open(log, errors="replace") as f:
                tail = [l for l in f.read().splitlines() if l.strip()][-4:]
            raise Failed(step, "%s: %s" % (" ".join(os.path.basename(a) for a in args[:2]), " / ".join(tail)[-600:]))

    def build(self, run):
        """Export all three in a copy of the commit of its own. Sets run.hash, the reference match's result."""
        src, log, godot = os.path.join(run.folder, "src"), run.log("build"), self.settings.get("godot", "godot")
        self.must("build", ["git", "clone", "-q", "--shared", "--no-checkout", self.out("git", "rev-parse", "--path-format=absolute", "--git-common-dir"), src], log)
        self.must("build", ["git", "-C", src, "checkout", "-q", "--detach", run.commit], log)
        presets = os.path.join(src, "game", "export_presets.cfg")
        with open(presets) as f:
            text = f.read()
        with open(presets, "w") as f:
            f.write(re.sub(r"(?m)^(application/(?:short_version|version|file_version|product_version))=.*$", r'\1="%s"' % run.version, text))
        one_thread(os.path.join(src, "game", "project.godot"))
        # Pack and manifest schema come from this checkout, also for an older commit (`back`).
        shutil.copy(os.path.join(ROOT, "scripts", "desktop_bundle.sh"), os.path.join(src, "scripts"))
        shutil.copy(os.path.join(ROOT, "scripts", "desktop_manifest.py"), os.path.join(src, "scripts"))
        # Both in one go: where heavy work takes turns (settings, "heavy"), each turn is a wait.
        self.must("build", ["bash", "-c", 'scripts/desktop_bundle.sh --version="$0" && '
                            '"$GODOT" --headless --path game -s res://runner/cli_main.gd -- --match=default --seed=7 --max-ticks=3000', run.version],
                  log, cwd=src, heavy="build", env={"GODOT": godot}, timeout=3 * 3600)  # the wait for a turn counts too
        with open(log, errors="replace") as f:
            lines = [l for l in f if l.startswith("{") and "final_hash_hex" in l]
        if not lines:
            raise Failed("build", "the reference match gave no result")
        run.hash = json.loads(lines[-1])["final_hash_hex"]
        os.rename(os.path.join(src, "export", "desktop"), run.packages)
        shutil.rmtree(src)

    def sign(self, run, notary=True):
        apple, manifest = self.settings["apple"], run.manifest()
        team = re.search(r"\(([A-Z0-9]{10})\)$", str(apple.get("identity", "")))
        if not team:
            raise Failed("sign", "Apple signing settings must include the 10-character Team ID in the identity")
        self.must("sign", ["scripts/desktop_sign_mac.sh", "--zip=" + os.path.join(run.packages, manifest["files"]["mac"]["name"])] + ([] if notary else ["--no-notary"]),
                  run.log("sign"), env={"APPLE_SIGNING_IDENTITY": apple["identity"], "APPLE_TEAM_ID": team.group(1),
                                        "NOTARY_LOGIN": " ".join(apple["notary_login"])})
        # The place for a signature of the Windows package (scripts/desktop_repack_windows.py unpacks and packs around it).
        self.must("sign", [sys.executable, "scripts/desktop_manifest_refresh.py", run.packages, "--signed=mac"], run.log("sign"))

    def sign_offer(self, manifest):
        """Sign the complete platform offer only when the private release checkout supplies its key command."""
        config = self.settings.get("updates", {})
        command = config.get("signing_key", []) if isinstance(config, dict) else []
        pinned = config.get("public_keys", {}) if isinstance(config, dict) else {}
        if not command:
            if isinstance(pinned, dict) and any(str(value).strip() for value in pinned.values()):
                raise Failed("sign", "update public keys are pinned but the release signing key command is missing")
            return manifest  # transition releases keep working before the production keys are prepared
        if not isinstance(command, list) or not all(isinstance(part, str) and part for part in command):
            raise Failed("sign", "update signing_key must be a nonempty argument list")
        key_id = config.get("key", "release")
        lifetime = config.get("lifetime_seconds", 365 * 24 * 3600)
        if type(lifetime) is not int or lifetime <= 0:
            raise Failed("sign", "update signing lifetime must be a positive number of seconds")
        if not isinstance(pinned, dict) or not pinned.get(key_id):
            raise Failed("sign", "the signing key has no matching pinned public key")
        result = self.run(command, timeout=120)
        if result.returncode != 0 or not result.stdout:
            raise Failed("sign", "the configured update signing key could not be read")
        try:
            signed = update_offer.sign_offer(manifest, key_id, int(now()) + lifetime, result.stdout)
            checked = update_offer.verify_offer(signed, pinned, int(now()))
            if not checked["ok"]:
                raise Failed("sign", "the update signing key does not match its pinned public key")
            return signed
        except update_offer.OfferSignatureError as error:
            raise Failed("sign", str(error)) from None

    def verify_offer(self, manifest):
        config = self.settings.get("updates", {})
        public_keys = config.get("public_keys", {}) if isinstance(config, dict) else {}
        checked = update_offer.verify_offer(manifest, public_keys, int(now()))
        if not checked["ok"]:
            raise Failed("back", "the current or rollback offer signature is invalid or expired")
        return True

    def start(self, run, platform):
        """Start the new version on one system and update the version players have to it. Returns what went wrong."""
        out = os.path.join(run.folder, platform)
        manifest, old = run.manifest(), run.published["files"][platform]
        os.makedirs(out, exist_ok=True)
        current_manifest_path = os.path.join(out, "current-manifest.json")
        with open(current_manifest_path, "w") as f:
            json.dump(run.published, f, indent=2)
        package = os.path.join(run.packages, manifest["files"][platform]["name"])
        same = ["--old=" + SITE + old["url"], "--old-sha256=" + old["sha256"], "--expect-hash=" + run.hash]
        there = ["--package=" + os.path.basename(package), "--manifest=manifest.json", "--current-manifest=current-manifest.json"] + same
        files = [package, os.path.join(run.packages, "manifest.json"), current_manifest_path]
        try:
            if platform == "linux":
                with machines.Rented(self.settings.get("linux", {})) as m:
                    return m.test(there, files, out)["failures"]
            if platform == "windows":
                return machines.Windows(self.settings["windows"], self.home).test(there, files, out)["failures"]
            failures = []
            for part in ("start", "update"):  # two goes, since each may have a limit
                p = self.run([sys.executable, "scripts/desktop_start_test.py", "--platform=mac", "--package=" + package, "--out=" + out, "--parts=" + part,
                              "--manifest=" + os.path.join(run.packages, "manifest.json"), "--current-manifest=" + current_manifest_path] + same,
                             log=run.log("mac"), heavy=True)
                try:
                    with open(os.path.join(out, "result-%s.json" % part)) as f:
                        failures += json.load(f)["failures"]
                except OSError:
                    failures.append("%s: no result (exit %s)" % (part, p.returncode))
            return failures
        except (machines.MachineError, OSError, ValueError, subprocess.SubprocessError) as e:
            return ["%s: %s" % (type(e).__name__, e)]

    def update_as_a_player(self, run, rehearsal=False):
        """Check the built-in update address, or explicitly use a local rehearsal server.

        A rehearsal launch is the only launch that receives NB_UPDATE_URL. The follow-up normal launch
        must use the address compiled into the older player, as it does outside a rehearsal.
        """
        import desktop_check
        old, log = run.published["files"]["mac"], run.log("player")
        folder = os.path.join(run.folder, "player")
        os.makedirs(folder)
        server = None
        try:
            address = None
            if run.target == "rehearsal" and rehearsal:
                server = RehearsalOfferServer(self.store("rehearsal"), run.name + "/rehearsal.json")
                address = server.url
            package = os.path.join(folder, old["name"])
            get(SITE + old["url"], package, 600)
            if sha256(package) != old["sha256"]:
                raise Failed("check", "the version players had is not what its manifest says")
            desktop_check.unpack(package, folder)
            exe = os.path.join(folder, desktop_check.EXECUTABLES["mac"])
            self.run(["bash", "-c", '"$0" --headless -- --update-now; "$0" --headless -- --version', exe], log=log,
                     env={"NB_UPDATE_URL": address, "NB_UPDATE_TEST_PUBLIC_KEY": None}, heavy=True)
            with open(log, errors="replace") as f:
                said = [json.loads(l) for l in f if l.startswith("{")]
            return {"version": [o["version"] for o in said if "step" not in o][-1], "error": " ".join(o.get("error", "") for o in said).strip()}
        finally:
            if server is not None:
                server.close()
            shutil.rmtree(folder)

    def gh(self, *args):
        return self.run(["gh", *args], timeout=300)

    def draft(self, run, notes):
        path = os.path.join(run.folder, "notes.md")
        with open(path, "w") as f:
            f.write(notes)
        tag = "v" + run.version
        self.gh("release", "delete", tag, "--repo", REPO, "--yes")  # a draft left by a run that failed; it has no tag
        p = self.gh("release", "create", tag, "--repo", REPO, "--draft", "--target", run.commit, "--title", "Neon Brass " + run.version, "--notes-file", path)
        if p.returncode:
            raise Failed("notes", "GitHub did not take the notes: %s" % p.stderr.strip()[-300:])

    def register(self, version, commit, notes):
        """Publish the draft, which makes the tag; without a draft, both at once. True when the tag is there."""
        for wait in (5, 30, 0):
            p = self.gh("release", "edit", "v" + version, "--repo", REPO, "--draft=false", "--latest")
            if p.returncode:
                p = self.gh("release", "create", "v" + version, "--repo", REPO, "--target", commit, "--title", "Neon Brass " + version, "--notes", notes, "--latest")
            if p.returncode == 0 and self.gh("api", "repos/%s/git/ref/tags/v%s" % (REPO, version)).returncode == 0:
                return True
            time.sleep(wait)
        return False

    def drop_draft(self, version):
        self.gh("release", "delete", "v" + version, "--repo", REPO, "--yes")

    def report(self, how, version="", failed=""):
        """The issue `release-failed`: opened, added to, or closed."""
        p = self.run(["scripts/release_report.sh", how], timeout=300, env={
            "GITHUB_REPOSITORY": REPO, "GITHUB_RUN_ID": "0", "RUN_URL": "scripts/release.py, %s" % stamp(), "REF": "main", "CHANNEL": "latest",
            "VERSION": version or "?", "FAILED": failed})
        if p.returncode:
            print("release: the issue could not be written: %s" % p.stderr.strip()[-300:], file=sys.stderr)

    def store(self, target, name="store"):
        s = self.settings.get(target, {}).get(name)
        return Store(s, self.home) if s else None


class Run:
    """One release on its way: which commit, which version, where its files are."""

    def __init__(self, home, target, commit, version, published):
        self.target, self.commit, self.version, self.published = target, commit, version, published
        self.name = "%s-%s-%s" % (time.strftime("%Y%m%d-%H%M%S", time.localtime(now())), target, version)
        self.folder = os.path.join(home, "runs", self.name)
        self.packages = os.path.join(self.folder, "packages")
        self.hash = ""
        os.makedirs(self.folder)

    def log(self, name):
        return os.path.join(self.folder, name + ".log")

    def manifest(self):
        with open(os.path.join(self.packages, "manifest.json")) as f:
            return json.load(f)


def place(target, settings, run_name):
    """Where a release for this target lies: (pointer's key, key of a package, its public address, its `url`)."""
    if target == "players":
        key = lambda v, n: "desktop/%s/%s" % (v, n)
        url = lambda v, n: "/download/files/%s/%s" % (v, n)
        return "desktop/latest.json", key, (lambda v, n: SITE + url(v, n)), url
    # A rehearsal keeps its object keys under its own run prefix. Its manifest uses the legacy canonical
    # download path; RehearsalOfferServer maps that exact request path back to the prefixed object.
    key = lambda v, n: "%s/%s/%s" % (run_name, v, n)
    read = settings["rehearsal"]["read"].rstrip("/")
    url = lambda v, n: "/download/files/%s/%s" % (v, n)
    return run_name + "/rehearsal.json", key, (lambda v, n: "%s/%s" % (read, key(v, n))), url


def rehearsal_object_key(manifest, request_path):
    """Map the legacy updater's canonical request path to this isolated rehearsal's stored object."""
    if not isinstance(manifest, dict) or manifest.get("channel") != "rehearsal":
        return None
    version = str(manifest.get("version", ""))
    for file in manifest.get("files", {}).values():
        if not isinstance(file, dict):
            continue
        name, key, url = str(file.get("name", "")), str(file.get("key", "")), str(file.get("url", ""))
        expected_url = "/download/files/%s/%s" % (version, name)
        key_parts = key.split("/")
        if url == expected_url and request_path == expected_url and len(key_parts) == 3 and key_parts[1:] == [version, name]:
            return key
    return None


class RehearsalOfferServer:
    """Local compatibility endpoint for a rehearsal's legacy `/download/files/<v>/<name>` requests."""

    def __init__(self, store, pointer):
        raw, _ = store.read(pointer)
        if not raw:
            raise Failed("check", "the rehearsal offer is missing")
        manifest = json.loads(raw)
        store_ref = store

        class Handler(http.server.BaseHTTPRequestHandler):
            def log_message(self, *_):
                pass

            def do_GET(self):
                if self.path == "/download/latest.json":
                    body, content_type = raw, "application/json"
                else:
                    key = rehearsal_object_key(manifest, self.path)
                    if key is None:
                        self.send_error(404)
                        return
                    body, _ = store_ref.read(key)
                    if body is None:
                        self.send_error(404)
                        return
                    content_type = "application/octet-stream"
                self.send_response(200)
                self.send_header("Content-Type", content_type)
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

        self.server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        self.url = "http://127.0.0.1:%d/download/latest.json" % self.server.server_address[1]

    def close(self):
        self.server.shutdown()
        self.thread.join(timeout=5)
        self.server.server_close()

    def __enter__(self):
        return self

    def __exit__(self, *_):
        self.close()


class Release:
    def __init__(self, home, settings, tools=None):
        self.home, self.settings = home, settings
        self.t = tools or Tools(home, settings)
        self.state = State(home)

    # --- is one due? --------------------------------------------------------------------------------------------

    def decide(self, facts, force=False):
        """(due, reason, detail, commit). The rule is release_check.decide; what is added here is what only a machine
        with a memory knows: a way back that is under way, a version taken back, a commit that keeps failing."""
        d = self.state.d
        wanted, hold, failed = d.get("wanted"), d.get("hold"), d.get("failed", {})
        commit = wanted["commit"] if wanted else facts["commit"]
        if not force and failed.get("commit") == commit and failed.get("count", 0) >= TRIES:
            return False, "given-up", "%s failed %d times (%s); waiting for a new commit or --force" % (commit[:7], failed["count"], failed["step"]), commit
        if wanted:
            return True, "back", "%s goes out again" % commit[:7], commit
        r = rc.decide(rc.parse_tags(facts["tags"]), facts["changed"], facts["main_time"], now(), force=force)
        if r["release"] and hold and not force and not any(rc.is_game_path(p) for p in self.t.changed_since(hold["commit"])):
            return False, "held", "%s was taken back, and nothing for players has changed since" % hold["version"], commit
        return r["release"], r["reason"], r["detail"], commit

    # --- a run --------------------------------------------------------------------------------------------------

    def run(self, target, commit=None, force=False, skip=(), fail_at=None):
        if target == "players" and (skip or fail_at):
            print("release: --skip and --fail-at are for a rehearsal; players get only what passed everything", file=sys.stderr)
            return 2
        players = target == "players"
        self.step, version = "facts", ""
        try:
            self.t.sweep()
            if players:
                why = self.t.github_releases()
                if why:
                    self.state.note(target, "refused", why)
                    return 2
                self.settle()
            facts = self.t.facts(commit)
            due, reason, detail, commit = self.decide(facts, force) if players else (True, "rehearsal", "", facts["commit"])
            if not due:
                self.state.set(waiting=None)
                self.state.note(target, "nothing", detail)
                if reason == "no-changes":  # this proves that the path works, a quiet hour does not
                    self.state.set(failed=None)
                    self.t.report("ok")
                return 0
            version = after(facts["published"]["version"], facts["last_tag"][1:], self.state.d.get("highest", "0.0.0"))
            missing = self.t.missing(target, skip)
            if missing:
                return self.wait(target, version, missing)
            if players:
                self.state.set(waiting=None)
            run, began = Run(self.home, target, commit, version, facts["published"]), now()
            print("release: %s from %s for %s (%s)" % (version, commit[:7], target, run.folder), flush=True)
            self.go(run, facts, reason, skip, fail_at)
        except NotNow as e:
            return self.wait(target, version, [str(e)])
        except Failed as e:
            return self.fail(target, version, e.step, e.why, commit)
        except Exception as e:  # whatever it is, somebody has to hear of it
            traceback.print_exc()
            return self.fail(target, version, self.step, "%s: %s" % (type(e).__name__, e), commit)
        self.state.note(target, "released" if players else "rehearsed", "%s in %d min%s" % (commit[:7], round((now() - began) / 60), ", without " + ", ".join(skip) if skip else ""), version)
        return 0

    def go(self, run, facts, reason, skip, fail_at):
        players = run.target == "players"
        store, copy = self.t.store(run.target), self.t.store(run.target, "copy")
        pointer, key, address, url = place(run.target, self.settings, run.name)

        drafted = published = False

        def begin(step):
            self.step = step
            print("release: %s %s" % (stamp(), step), flush=True)
            if fail_at == step:
                raise Failed(step, "failed on purpose (--fail-at)")

        try:
            if players:
                before, etag = store.read(pointer)
                if before and json.loads(before)["version"] != run.published["version"]:
                    raise Failed("storage", "it says %s and the site %s: not the storage the site reads" % (json.loads(before)["version"], run.published["version"]))
            else:  # as if the version players have now had been published here
                self.clear(store)  # what a rehearsal that was cut off left
                before = json.dumps(run.published).encode()
                etag = store.replace(pointer, before, None)
            begin("build")
            self.t.build(run)
            begin("sign")
            if "sign" not in skip:
                self.t.sign(run, notary="notary" not in skip)
            begin("offer")
            manifest = run.manifest()
            for name, f in manifest["files"].items():
                f.update(key=key(run.version, f["name"]), url=url(run.version, f["name"]), download="/download/" + name if players else "")
            manifest.update(channel="latest" if players else "rehearsal", published_at=stamp(), previous=run.published["version"])
            manifest = self.t.sign_offer(manifest)
            with open(os.path.join(run.packages, "manifest.json"), "w") as f:
                json.dump(manifest, f, indent=2)
                f.write("\n")
            begin("start")
            wanted = [p for p in PLATFORMS if p not in skip]
            with concurrent.futures.ThreadPoolExecutor(len(PLATFORMS)) as pool:
                found = dict(zip(wanted, pool.map(lambda p: self.t.start(run, p), wanted)))
            bad = ["%s: %s" % (p, f.splitlines()[0][:300]) for p in wanted for f in found[p]]
            if bad:
                raise Failed("start", "; ".join(bad))
            begin("upload")
            data = (json.dumps(manifest, indent=2) + "\n").encode()
            for place_ in [s for s in (store, copy) if s]:
                self.upload(place_, run, manifest, key, data)
            for f in manifest["files"].values():
                self.compare(run, f, address(run.version, f["name"]))
            if players:
                begin("notes")
                drafted, notes = True, self.notes(run, facts, reason)
                self.t.draft(run, notes)
            begin("publish")
            if players and self.t.github_releases():
                raise Failed("publish", "releases at GitHub were switched on again meanwhile")
            if number(run.version) <= number(json.loads(before)["version"] if before else ""):
                raise Failed("publish", "players already have %s" % json.loads(before)["version"])
            if players:
                # Written before the step, so that a run cut off after it is finished by the next one (settle).
                self.state.set(highest=run.version, owed={"version": run.version, "commit": run.commit, "notes": notes})
            mine = store.replace(pointer, data, etag)
            try:
                begin("check")
                self.check(run, manifest, address, pointer)
            except Exception:
                if players and before:
                    try:
                        self.t.verify_offer(manifest)
                        self.t.verify_offer(json.loads(before))
                    except Failed:
                        self.state.set(owed=None)
                        raise Failed("back", "automatic restore blocked: the current or rollback offer is not verified") from None
                self.put_back(store, pointer, before, mine)
                self.state.set(owed=None)
                raise
            published = True
            if players:
                begin("register")
                self.state.set(failed=None, hold=None if reason != "back" else self.state.d.get("hold"), wanted=None)
                self.register()
                begin("tidy")
                self.tidy(copy or store, run.version)
                self.t.report("ok")
            else:
                begin("back")
                self.put_back(store, pointer, before, mine)
                if json.loads(store.read(pointer)[0])["version"] != run.published["version"]:
                    raise Failed("back", "the version before did not come back")
        except Changed as e:
            raise Failed(self.step, "%s; another release was faster" % e)
        finally:
            if drafted and not published:
                self.t.drop_draft(run.version)
            if not players:
                self.clear(store)
            self.old_runs()

    def upload(self, store, run, manifest, key, data):
        for f in manifest["files"].values():
            kind = "application/gzip" if f["name"].endswith(".tar.gz") else "application/zip"
            for wait in (5, 30, 0):
                try:
                    store.upload(key(run.version, f["name"]), os.path.join(run.packages, f["name"]), kind)
                    break
                except StoreError:
                    if not wait:
                        raise
                    time.sleep(wait)
        name = key(run.version, "manifest.json")
        store.replace(name, data, store.etag(name))

    def compare(self, run, f, address):
        path = os.path.join(run.folder, "read-back")
        try:
            get(address, path, 900)
            if os.path.getsize(path) != f["size"] or sha256(path) != f["sha256"]:
                raise Failed("upload", "%s is not what was uploaded" % address)
        except urllib.error.URLError as e:
            raise Failed("upload", "%s cannot be downloaded: %s" % (address, e))
        finally:
            if os.path.exists(path):
                os.remove(path)

    def check(self, run, manifest, address, pointer):
        """As a player: the page's addresses lead to the new files, and the version from before finds and installs them."""
        if run.target != "players":
            read = self.settings["rehearsal"]["read"].rstrip("/") + "/" + pointer
            if json.loads(get(read)[1])["version"] != run.version:
                raise Failed("check", "the rehearsal's pointer does not name the new version")
            said = self.t.update_as_a_player(run, rehearsal=True)
            if said["version"] != run.version or said["error"]:
                raise Failed("check", "the earlier updater did not accept the canonical rehearsal path: %s" % said)
            normal = self.t.update_as_a_player(run)
            if normal["version"] != run.published["version"] or normal["error"]:
                raise Failed("check", "the normal player address changed during rehearsal: %s" % normal)
            return
        for _ in range(12):  # the site may answer with the old one for a moment
            with contextlib.suppress(NotNow):
                if self.t.published()["version"] == run.version:
                    break
            time.sleep(5)
        else:
            raise Failed("check", "the site still names another version")
        for name, f in manifest["files"].items():
            where = SITE + "/download/" + name
            req = urllib.request.Request(where, method="HEAD", headers={"User-Agent": "neon-brass-desktop-check"})
            with urllib.request.urlopen(req, timeout=60) as r:
                if r.geturl() != address(run.version, f["name"]) or int(r.headers["Content-Length"]) != f["size"]:
                    raise Failed("check", "%s leads to %s" % (where, r.geturl()))
        said = self.t.update_as_a_player(run)
        if said["version"] != run.version:
            raise Failed("check", "%s did not update itself from the site: %s" % (run.published["version"], said))

    def put_back(self, store, pointer, before, etag):
        if before:
            store.replace(pointer, before, etag)
        else:
            store.delete(pointer)

    def register(self):
        """Players have the version by now, so a tag GitHub does not take is owed and no reason to take it back."""
        owed = self.state.d["owed"]
        if not self.t.register(owed["version"], owed["commit"], owed["notes"]):
            raise Failed("register", "%s is out, but GitHub did not take its tag; the next run tries again" % owed["version"])
        self.state.set(owed=None)

    def settle(self):
        """Finish what an earlier run left open after publishing. If players have the version, it lacks its tag. If they do
        not, the run was cut off before the pointer moved, and only the draft of its notes is left."""
        owed = self.state.d.get("owed")
        if not owed:
            return
        if self.t.published()["version"] == owed["version"]:
            self.step = "register"
            self.register()
            self.state.set(failed=None, wanted=None)
        else:
            self.t.drop_draft(owed["version"])  # from a run that was cut off; there is no tag, so nothing public goes
            self.state.set(owed=None)

    def notes(self, run, facts, reason):
        text = rc.notes(facts["messages"]) if reason != "back" else "Goes back to an earlier state of the game, because of a fault in the version before.\n"
        return text + "\nDownload: %s/#download\n" % SITE

    # --- keeping order ------------------------------------------------------------------------------------------

    def clear(self, store):
        if not store.folder:
            raise Failed(self.step, "the settings give the rehearsal no folder of its own, so nothing is emptied")
        for name in store.names():
            store.delete(name)

    def tidy(self, store, version):
        """The newest `keep` releases stay where the settings say `keep`, and always the one players have and the one before it."""
        keep = store.keep
        if not keep:
            return
        names = store.names("desktop/")
        have = {n.split("/")[1] for n in names if n.count("/") == 2 and rc.VERSION_RE.match(n.split("/")[1])}
        for old in sorted(have, key=number)[:-keep]:
            if number(old) < number(version):
                for n in [n for n in names if n.startswith("desktop/%s/" % old)]:
                    store.delete(n)

    def old_runs(self):
        runs = os.path.join(self.home, "runs")
        for name in sorted(os.listdir(runs))[:-KEEP_RUNS]:
            shutil.rmtree(os.path.join(runs, name))

    # --- when it does not work ----------------------------------------------------------------------------------

    def wait(self, target, version, missing):
        if target == "players":
            w = self.state.d.get("waiting") or {"since": now()}
            self.state.set(waiting=dict(w, version=version, **{"for": missing}))
        self.state.note(target, "waiting", "; ".join(missing), version)
        return 0

    def fail(self, target, version, step, why, commit=""):
        if target == "players":
            f = self.state.d.get("failed", {})
            count = f.get("count", 0) + 1 if commit and f.get("commit") == commit else 1
            self.state.set(failed={"commit": commit, "count": count, "step": step, "why": why, "version": version, "at": now()})
            # The issue is public: it names the step, and the reason stays in the log on this machine.
            self.t.report("fail", version, "- step: %s" % step + ("\n\nThis commit failed %d times and is not tried again." % count if count >= TRIES else ""))
        self.state.note(target, "failed", "%s: %s" % (step, why), version)
        return 1

    def back(self):
        """Offer the version before again, at once; then send its commit out under the next number, since a game that has
        updated already never goes down in number."""
        why = self.t.github_releases()
        if why:
            print("release: %s" % why, file=sys.stderr)
            return 2
        store = self.t.store("players")
        data, etag = store.read("desktop/latest.json")
        bad = json.loads(data)
        old = store.read("desktop/%s/manifest.json" % bad.get("previous", ""))[0] if bad.get("previous") else None
        if not old:
            print("release: %s does not say which version was before it, or that version is gone" % bad["version"], file=sys.stderr)
            return 1
        good = json.loads(old)
        if good.get("version") != bad.get("previous") or number(good.get("version")) >= number(bad.get("version")):
            print("release: rollback offer does not match the current offer's previous version", file=sys.stderr)
            return 1
        try:
            self.t.verify_offer(bad)
            self.t.verify_offer(good)
        except Failed as error:
            print("release: cannot restore an unverified offer: %s" % error.why, file=sys.stderr)
            return 1
        store.replace("desktop/latest.json", old, etag)
        self.state.set(hold={"commit": bad["commit"], "version": bad["version"]}, wanted={"commit": good["commit"]}, owed=None, failed=None,
                       highest=max(bad["version"], self.state.d.get("highest", "0.0.0"), key=number))
        self.state.note("players", "back", "%s is offered again instead of %s" % (good["version"], bad["version"]), good["version"])
        return 0

    def attention(self, peek=False):
        """Why somebody should look now, or None. Says each thing once, and a wait again after a day."""
        d, told = self.state.d, dict(self.state.d.get("told", {}))
        last = d.get("last")
        said = None
        if not last or now() - last["at"] > SILENT_AFTER:
            if now() - told.get("silent", 0) >= TELL_AGAIN:
                said, told["silent"] = "No release run was heard of %s." % ("since " + last["time"] if last else "yet"), now()
        elif d.get("failed") and told.get("failed") != d["failed"]["at"]:
            f = d["failed"]
            said, told["failed"] = "The release %s failed at the step '%s': %s" % (f["version"], f["step"], f["why"]), f["at"]
        elif last["result"] == "refused" and now() - told.get("refused", 0) >= TELL_AGAIN:
            said, told["refused"] = "The release run is not allowed to go: " + last["detail"], now()
        elif d.get("waiting") and now() - d["waiting"]["since"] >= TELL_AFTER and now() - told.get("waiting", 0) >= TELL_AGAIN:
            w = d["waiting"]
            said, told["waiting"] = "The release %s has been waiting for %d hours: %s. Players keep the version they have." % (
                w["version"], (now() - w["since"]) // HOUR, "; ".join(w["for"])), now()
        if not d.get("waiting"):
            told.pop("waiting", None)
        if said:
            told["text"] = "%s %s" % (stamp(), said)
        if not peek:
            self.state.set(told=told)
        return said


    def status(self):
        d, lines = self.state.d, []
        if os.path.isfile(self.state.log):
            with open(self.state.log) as f:
                lines = ["%(time)s  %(to)s  %(result)s  %(version)s  %(detail)s" % json.loads(l) for l in f][-8:]
        for name in ("waiting", "failed", "owed", "wanted", "hold"):
            if d.get(name):
                lines.append("%s: %s" % (name, json.dumps({k: v for k, v in d[name].items() if k != "notes"})))
        if d.get("told", {}).get("text"):
            lines.append("last told: " + d["told"]["text"])
        return lines or ["no run yet"]


@contextlib.contextmanager
def only_one(home):
    with open(os.path.join(home, "lock"), "w") as f:
        try:
            fcntl.flock(f, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            yield False
        else:
            yield True


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    r = sub.add_parser("ready")
    r.add_argument("--to", default="players", choices=["players", "rehearsal"])
    r = sub.add_parser("run")
    r.add_argument("--to", required=True, choices=["players", "rehearsal"])
    r.add_argument("--commit")
    r.add_argument("--force", action="store_true")
    r.add_argument("--skip", default="")
    r.add_argument("--fail-at", choices=["build", "sign", "offer", "start", "upload", "publish", "check", "back"])
    sub.add_parser("hourly")
    sub.add_parser("back")
    sub.add_parser("status")
    r = sub.add_parser("attention")
    r.add_argument("--peek", action="store_true")
    a = ap.parse_args(argv)

    home = os.path.abspath(os.environ.get("NB_RELEASE_HOME") or os.path.join(ROOT, "export", "releases"))
    os.makedirs(os.path.join(home, "runs"), exist_ok=True)
    settings_path = os.path.join(home, "settings.json")
    if not os.path.isfile(settings_path):
        print("release: no settings at %s (scripts/release_settings.example.json shows them)" % settings_path, file=sys.stderr)
        return 2
    with open(settings_path) as f:
        settings = json.load(f)
    release = Release(home, settings)
    if a.cmd == "attention":
        why = release.attention(a.peek)
        if why:
            print(why)
        return 0 if why else 1
    if a.cmd == "status":
        print("\n".join(release.status()))
        return 0
    if a.cmd == "ready":
        missing = release.t.missing(a.to)
        github = release.t.github_releases() if a.to == "players" else None
        for m in missing + ([github] if github else []):
            print("lacks: " + m)
        print("ready for %s" % a.to if not missing and not github else "not ready for %s" % a.to)
        return 1 if missing or github else 0
    if a.cmd == "back":  # at once, also while a run is going: that one then finds the pointer changed and stops
        code = release.back()
        if code:
            return code
    with only_one(home) as mine:
        if not mine:
            print("release: another run is going" + ("; the next one sends the older version out under a new number" if a.cmd == "back" else ""))
            return 0
        if a.cmd == "back":
            return release.run("players")
        if a.cmd == "run":
            return release.run(a.to, a.commit, a.force, tuple(s for s in a.skip.split(",") if s), a.fail_at)
        for args in (["git", "fetch", "-q", "origin", "main"], ["git", "merge", "-q", "--ff-only", "origin/main"]):
            p = subprocess.run(args, cwd=ROOT, capture_output=True, text=True)
            if p.returncode:
                return release.wait("players", "", ["this checkout cannot follow main: %s" % p.stderr.strip()[-300:]])
    # A new process, so that the run goes by the scripts just fetched; the lock is free again by now.
    return subprocess.call([sys.executable, os.path.join(ROOT, "scripts", "release.py"), "run", "--to=players"])


if __name__ == "__main__":
    sys.exit(main())
