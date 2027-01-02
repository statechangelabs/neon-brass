#!/usr/bin/env python3
"""Test the desktop game's updater (#104) against real packages, on this platform:

  python3 scripts/desktop_update_test.py --platform=mac --old=<old package> --new=<new package>
      --new-manifest=<complete offer.json> --current-manifest=<current offer.json>

The legacy --new-version caller is still supported and creates a complete three-platform local offer. Unsigned
numeric or supported preview fixtures get an ephemeral loopback-only test pin; supplied signed offers keep their
original signatures and use the old package's real pins. A current offer is signed only when the `current` scenario
is requested, so unused free-text current labels do not affect the update scenarios.

It unpacks the OLD package like a player would, serves a `latest.json` and the NEW package from a local
HTTP server (the game is pointed at it with NB_UPDATE_URL, which only tests set), and runs the old
game's headless `--update-now` flow, which is the menu's Update button without the menu:

  ok         the new package installs: the old game's folder now reports the new version, the new
             game runs a headless match, and (macOS) the .app still passes `codesign --verify --deep --strict`;
             Linux keeps the executable bit; the update request carried no cookie or identifier
  corrupt    the package differs from the manifest by one byte: rejected by its SHA-256, install untouched
  truncated  the package is shorter than the manifest says: rejected by its size, install untouched
  offsite    the manifest points at another host: rejected before any download
  current    the manifest names the installed version: nothing to do (exit 3)
  gui        (macOS, needs a display; --gui) the real menu: the notice shows, a screenshot is saved, the
             Update button is pressed by NB_UPDATE_AUTOPILOT, the app swaps itself and relaunches

With --same-package the NEW package may be the same file as the OLD one (the workflow check jobs have only one
package): the manifest then claims a bumped version, so the flow runs end to end and the replaced folder is
proved by a metadata marker file that the swap removes. Exit 0 when every scenario passed. The Windows workflow
installs `cryptography` for in-memory fixture signing; macOS and Linux use OpenSSL with an anonymous key pipe.
"""
import argparse
import copy
import hashlib
import http.server
import json
import os
import shutil
import subprocess
import sys
import threading
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import desktop_check as dc  # noqa: E402
import update_offer  # noqa: E402

FAKE_HASH = "0" * 64
TEST_UPDATE_VERSION = "999999999.999999999.999999999"


def log(msg):
    print("desktop_update_test: " + msg, flush=True)


class Site:
    """A tiny stand-in for the site: /download/latest.json and /download/files/<v>/<name>."""

    def __init__(self, port=0):
        self.manifest = {}
        self.files = {}      # url path -> bytes
        self.requests = []   # (path, headers dict)
        site = self

        class H(http.server.BaseHTTPRequestHandler):
            def log_message(self, *a):
                pass

            def do_GET(self):
                site.requests.append((self.path, {k.lower(): v for k, v in self.headers.items()}))
                if self.path == "/download/latest.json":
                    body, ctype = json.dumps(site.manifest).encode(), "application/json"
                elif self.path in site.files:
                    body, ctype = site.files[self.path], "application/octet-stream"
                else:
                    self.send_response(404)
                    self.end_headers()
                    return
                self.send_response(200)
                self.send_header("Content-Type", ctype)
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

        self.httpd = http.server.ThreadingHTTPServer(("127.0.0.1", port), H)
        self.port = self.httpd.server_address[1]
        self.url = "http://127.0.0.1:%d/download/latest.json" % self.port
        threading.Thread(target=self.httpd.serve_forever, daemon=True).start()

    def close(self):
        self.httpd.shutdown()


def serve(site, manifest, platform=None, data=None):
    """Serve the complete offer unchanged; optional package bytes only override the HTTP body."""
    site.manifest = copy.deepcopy(manifest)
    site.files = {}
    if platform is not None and data is not None:
        file = site.manifest["files"][platform]
        site.files[file["url"]] = data


def synthetic_offer(version, platform, package_name="", package_data=b""):
    """Compatibility fixture for old CLI callers; keep all platform rows explicit."""
    suffixes = {"mac": "mac.zip", "windows": "windows-x86_64.zip", "linux": "linux-x86_64.tar.gz"}
    files = {}
    for plat, suffix in suffixes.items():
        name = package_name if plat == platform and update_offer.NAME_RE.fullmatch(package_name or "") else "neon-brass-%s-%s" % (version, suffix)
        data = package_data if plat == platform and package_name else b"fixture"
        files[plat] = {"name": name, "size": len(data), "sha256": hashlib.sha256(data).hexdigest(),
                       "url": "/download/files/%s/%s" % (version, name)}
    return {"version": version, "channel": "latest", "files": files}


def make_loopback_test_key():
    """Return an ephemeral private PEM in memory and its public PEM for the local-only updater test pin."""
    private = subprocess.run(["openssl", "genpkey", "-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:2048"],
                             check=True, capture_output=True).stdout
    public = subprocess.run(["openssl", "pkey", "-pubout"], input=private, check=True, capture_output=True).stdout.decode("ascii")
    return private, public


def sign_test_offer(manifest, private_key):
    if not update_offer.VERSION_RE.fullmatch(str(manifest.get("version", ""))):
        raise ValueError("test signatures need a numeric release or supported preview version")
    return update_offer.sign_offer(manifest, "release", int(time.time()) + 86400, private_key)


def prepare_local_offers(new_offer, current_offer=None, include_current=True):
    """Sign the offers used by this run; only require a signable current offer for the current scenario."""
    if not isinstance(new_offer, dict) or (include_current and not isinstance(current_offer, dict)):
        raise ValueError("a complete new offer and any requested current offer are required")
    offers = [new_offer] + ([current_offer] if include_current else [])
    if any(offer.get("signature") for offer in offers):
        return new_offer, current_offer if include_current else None, ""
    versions = [str(offer.get("version", "")) for offer in offers]
    if not all(update_offer.VERSION_RE.fullmatch(version) for version in versions):
        raise ValueError("a pinned updater fixture needs supported versions on every offer used")
    private_key, public_key = make_loopback_test_key()
    signed_new = sign_test_offer(new_offer, private_key)
    signed_current = sign_test_offer(current_offer, private_key) if include_current else None
    return signed_new, signed_current, public_key


def update_test_environment(update_url="", test_public_key="", inherited=None):
    """Drop ambient updater overrides, then add only values owned by this local test."""
    source = os.environ if inherited is None else inherited
    env = {k: v for k, v in source.items() if k not in ("NB_UPDATE_URL", "NB_UPDATE_TEST_PUBLIC_KEY")}
    if update_url:
        env["NB_UPDATE_URL"] = update_url
    if test_public_key:
        env["NB_UPDATE_TEST_PUBLIC_KEY"] = test_public_key
    return env


def tree_digest(root):
    """A digest of every file path, mode and content under `root`: equal before and after means untouched."""
    h = hashlib.sha256()
    for dirpath, dirs, files in os.walk(root):
        dirs.sort()
        for f in sorted(files):
            p = os.path.join(dirpath, f)
            h.update(os.path.relpath(p, root).encode())
            if os.path.islink(p):
                h.update(os.readlink(p).encode())
                continue
            h.update(oct(os.stat(p).st_mode & 0o777).encode())
            with open(p, "rb") as fh:
                for chunk in iter(lambda: fh.read(1 << 20), b""):
                    h.update(chunk)
    return h.hexdigest()


def json_lines(text):
    out = []
    for l in text.splitlines():
        if l.startswith("{"):
            try:
                out.append(json.loads(l))
            except ValueError:
                pass
    return out


def game_version(exe, env, cwd):
    code, text = dc.run([exe, "--headless", "--", "--version"], 120, env, cwd)
    for o in json_lines(text):
        if "version" in o:
            return o["version"]
    return None


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--platform", required=True, choices=sorted(dc.EXECUTABLES))
    ap.add_argument("--old", required=True, help="the installed (old) package")
    ap.add_argument("--new", required=True, help="the package the site offers")
    ap.add_argument("--new-manifest", help="the complete offer manifest for the new package")
    ap.add_argument("--current-manifest", help="the complete current offer for the no-update scenario")
    ap.add_argument("--new-version", help="synthetic fixture version; prefer a complete manifest")
    ap.add_argument("--same-package", action="store_true", help="the new package is the old one, announced as a newer version")
    ap.add_argument("--scenarios", default="corrupt,truncated,offsite,current,ok")
    ap.add_argument("--gui", action="store_true", help="macOS: also drive the real menu (needs a display)")
    ap.add_argument("--screenshot", help="with --gui: save the menu with the update notice here")
    ap.add_argument("--workdir", help="where to unpack the games; emptied first, and it stays (default: a temporary folder, deleted at the end)")
    ap.add_argument("--json-out")
    a = ap.parse_args()
    if not a.new_manifest and not a.new_version:
        ap.error("give --new-manifest or --new-version")
    if a.workdir:
        shutil.rmtree(a.workdir, ignore_errors=True)
    with dc.work_folder(a.workdir, "nb-update-test-") as work:
        return test(a, work)


def test(a, work):
    new_pkg = os.path.abspath(a.new)
    new_name = os.path.basename(new_pkg)
    new_data = open(new_pkg, "rb").read()
    new_offer = json.load(open(a.new_manifest)) if a.new_manifest else None
    new_version = new_offer["version"] if new_offer else a.new_version
    if new_offer is None:
        new_offer = synthetic_offer(new_version, a.platform, new_name, new_data)
        new_name = new_offer["files"][a.platform]["name"]
    elif new_offer.get("files", {}).get(a.platform, {}).get("name") != new_name:
        raise ValueError("new package name does not match the complete offer")
    scenarios = [scenario for scenario in a.scenarios.split(",") if scenario]
    needs_current_offer = "current" in scenarios
    current_offer = json.load(open(a.current_manifest)) if a.current_manifest else None
    if new_offer.get("signature") and needs_current_offer and current_offer is None:
        raise ValueError("a signed new offer requires --current-manifest for the no-update scenario")
    # The old caller signs only offers exercised by these scenarios.
    results, failures = {}, []

    def fail(msg):
        failures.append(msg)
        log("FAIL " + msg)

    base_env = {k: v for k, v in os.environ.items() if k not in (
        "NB_OUT_ROOT", "NB_GIT_SHA", "NB_UPDATE_AUTOPILOT", "NB_UPDATE_URL", "NB_UPDATE_TEST_PUBLIC_KEY")}
    site = Site()
    env = update_test_environment(site.url, inherited=base_env)

    def fresh_install(tag):
        root = os.path.join(work, "install-" + tag)
        shutil.rmtree(root, ignore_errors=True)
        dc.unpack(os.path.abspath(a.old), root)
        exe = os.path.join(root, dc.EXECUTABLES[a.platform])
        if not os.path.isfile(exe):
            fail("no %s in the old package" % dc.EXECUTABLES[a.platform])
        top = {"mac": "Neon Brass.app", "windows": "Neon Brass", "linux": "neon-brass"}[a.platform]
        return root, exe, os.path.join(root, top)

    def update_now(exe, root, extra=()):
        code, text = dc.run([exe, "--headless", "--", "--update-now"] + list(extra), 600, env, root)
        return code, json_lines(text), text

    old_root, old_exe, old_dir = fresh_install("probe")
    old_version = game_version(old_exe, env, old_root)
    log("old game reports version %s; the site will announce %s" % (old_version, new_version))
    if not old_version:
        fail("the old game printed no version (--version)")
    if old_version == new_version and not a.same_package:
        fail("old and new report the same version; they must differ")
    if needs_current_offer and current_offer is None:
        current_offer = synthetic_offer(old_version or "0.0.1", a.platform)
    elif not needs_current_offer:
        current_offer = None
    new_offer, current_offer, test_public_key = prepare_local_offers(new_offer, current_offer, include_current=needs_current_offer)
    env = update_test_environment(site.url, test_public_key, base_env)
    if current_offer is not None and current_offer.get("version") != old_version:
        fail("current offer does not name the version in the old package")

    for scenario in scenarios:
        root, exe, install_dir = fresh_install(scenario)
        marker = os.path.join(install_dir, "desktop.ini")
        if a.platform != "mac":  # a file inside a signed .app would break its signature
            open(marker, "w").write("old")
        before = tree_digest(install_dir)
        site.requests.clear()
        res = {"ok": False}
        if scenario == "corrupt":
            bad = bytearray(new_data)
            bad[len(bad) // 2] ^= 0xFF
            serve(site, new_offer, a.platform, bytes(bad))
        elif scenario == "truncated":
            serve(site, new_offer, a.platform, new_data[:-4096])
        elif scenario == "offsite":
            offsite_offer = copy.deepcopy(new_offer)
            offsite_offer["files"][a.platform]["url"] = "https://evil.example/download/files/%s/%s" % (new_version, new_name)
            serve(site, offsite_offer)
        elif scenario == "current":
            current = current_offer or synthetic_offer(old_version or "0.0.1", a.platform)
            serve(site, current)
        else:
            serve(site, new_offer, a.platform, new_data)
        code, steps, text = update_now(exe, root)
        last = steps[-1] if steps else {}
        if scenario in ("corrupt", "truncated"):
            good = code == 1 and last.get("step") == "install" and not last.get("ok")
            if good and scenario == "corrupt" and "checksum" not in last.get("error", ""):
                good = False
            if good and scenario == "truncated" and "size" not in last.get("error", ""):
                good = False
            res.update(ok=good, error=last.get("error"))
            if good and tree_digest(install_dir) != before:
                good = res["ok"] = False
                fail("%s: the install changed although the download was rejected" % scenario)
            if good and game_version(exe, env, root) != old_version:
                good = res["ok"] = False
                fail("%s: the old game no longer reports its version" % scenario)
            if good and os.path.isdir(os.path.join(os.path.dirname(install_dir), dc_stage())):
                good = res["ok"] = False
                fail("%s: a staging folder was left behind" % scenario)
            if not good and not failures:
                fail("%s: expected a rejected update, got exit %s %s" % (scenario, code, last))
        elif scenario == "offsite":
            good = code == 1 and last.get("step") == "check" and not last.get("ok") and not any(p.startswith("/download/files") for p, _ in site.requests)
            res.update(ok=good, error=last.get("error"))
            if not good:
                fail("offsite: expected the manifest to be refused before any download (exit %s, %s)" % (code, last))
        elif scenario == "current":
            good = code == 3
            res["ok"] = good
            if not good:
                fail("current: expected exit 3 (nothing newer), got %s" % code)
        elif scenario == "ok":
            good = code == 0 and last.get("step") == "install" and last.get("ok")
            if not good:
                fail("ok: the update did not install (exit %s)\n%s" % (code, text[-2000:]))
            else:
                # Windows finishes the swap after the old process exits; wait for it by looking at the folder
                # (not by running the game, which would hold the folder open and keep the swap waiting).
                parent = os.path.dirname(install_dir)
                stage = os.path.join(parent, dc_stage())
                deadline = time.time() + 120
                while time.time() < deadline and a.platform != "mac":
                    if not os.path.exists(marker) and not os.path.exists(install_dir + ".previous") and not os.path.exists(stage):
                        break
                    time.sleep(1)
                else:
                    if a.platform != "mac":
                        left = [os.path.relpath(os.path.join(d, n), parent) for top in (install_dir + ".previous", stage) for d, _, names in os.walk(top) for n in names]
                        log("the swap left behind after two minutes: %s" % ", ".join(left[:8] + (["and %d more" % (len(left) - 8)] if len(left) > 8 else [])))
                helper_log = os.path.join(parent, dc_stage() + ".log")
                if os.path.exists(helper_log):
                    log("the Windows swap helper's log:\n" + open(helper_log, errors="replace").read())
                got = game_version(exe, env, root) if os.path.isfile(exe) else None
                same_ok = a.same_package and not os.path.exists(marker)
                if got != new_version and not same_ok:
                    good = False
                    fail("ok: the installed game reports %r, wanted %s" % (got, new_version))
                if os.path.exists(marker):
                    good = False
                    fail("ok: the old folder was not replaced (marker still there)")
                if a.platform == "mac":
                    cs = subprocess.run(["codesign", "--verify", "--deep", "--strict", install_dir], capture_output=True, text=True)
                    res["codesign"] = cs.returncode == 0
                    if cs.returncode != 0:
                        good = False
                        fail("ok: the updated app fails codesign --verify: " + cs.stderr.strip())
                if a.platform == "linux" and not os.access(exe, os.X_OK):
                    good = False
                    fail("ok: the updated executable lost its executable bit")
                code2, text2 = dc.run([exe, "--headless", "--"] + dc.MATCH_ARGS, 300, env, root)
                line = next((l for l in reversed(text2.splitlines()) if l.startswith("{") and "final_hash_hex" in l), None)
                res["match_hash"] = json.loads(line).get("final_hash_hex") if line else None
                if code2 != 0 or not line:
                    good = False
                    fail("ok: the updated game could not play a headless match (exit %s)" % code2)
                left = [n for n in os.listdir(os.path.dirname(install_dir)) if n.startswith(".")]
                if left:
                    good = False
                    fail("ok: leftovers next to the install: %s" % left)
                res["version_after"] = got
                res["ok"] = good
        # What the update request told the server: no cookie, no identifier, no game version.
        hdrs = [h for p, h in site.requests if p == "/download/latest.json"]
        if hdrs:
            names = set().union(*[set(h) for h in hdrs])
            res["request_headers"] = sorted(names)
            extra = names - {"host", "user-agent", "accept", "connection", "accept-encoding"}
            if extra:
                fail("%s: the update request carried unexpected headers %s" % (scenario, sorted(extra)))
            if any(h.get("user-agent") != "NeonBrass" for h in hdrs):
                fail("%s: unexpected User-Agent %s" % (scenario, [h.get("user-agent") for h in hdrs]))
        results[scenario] = res
        log("%s: %s" % (scenario, "passed" if res["ok"] else "FAILED"))

    if a.gui and a.platform == "mac":
        try:
            results["gui"] = gui_scenario(a, work, site, base_env, test_public_key, new_version, new_name, new_data, new_offer, fail)
        finally:  # the game it started, or the one that game started
            subprocess.run(["pkill", "-f", os.path.join(work, "install-gui")], capture_output=True)

    site.close()
    out = {"platform": a.platform, "old": old_version, "new": new_version, "scenarios": results, "failures": failures,
           "ok": not failures and all(r.get("ok") for r in results.values())}
    if a.json_out:
        json.dump(out, open(a.json_out, "w"), indent=2)
    log("%s: %s" % (a.platform, "all scenarios passed" if out["ok"] else "FAILED"))
    return 0 if out["ok"] else 1


def dc_stage():
    return ".neon-brass-update"


def gui_scenario(a, work, site, base_env, test_public_key, new_version, new_name, new_data, new_offer, fail):
    """The real menu on macOS: notice, screenshot, Update through the autopilot, relaunch."""
    res = {"ok": False}
    root = os.path.join(work, "install-gui")
    dc.unpack(os.path.abspath(a.old), root)
    app = os.path.join(root, "Neon Brass.app")
    exe = os.path.join(app, "Contents", "MacOS", "Neon Brass")
    serve(site, new_offer, "mac", new_data)
    env = update_test_environment(site.url, test_public_key, base_env)
    # 1. the notice, as a screenshot
    shot = os.path.abspath(a.screenshot or os.path.join(work, "update-notice.png"))
    if os.path.exists(shot):
        os.remove(shot)
    code, text = dc.run([exe, "--", "--screenshot=" + shot, "--shot-after=15"], 120, env, root)
    res["screenshot"] = shot if os.path.isfile(shot) else None
    if not os.path.isfile(shot):
        fail("gui: no screenshot of the update notice (exit %s)\n%s" % (code, text[-1500:]))
        return res
    # 2. press Update through the autopilot; the app swaps itself and relaunches through `open -n`
    subprocess.run(["pkill", "-f", app], capture_output=True)
    env2 = dict(env, NB_UPDATE_AUTOPILOT="update")
    p = subprocess.Popen([exe], env=env2, cwd=root, stdout=subprocess.DEVNULL, stderr=subprocess.STDOUT)
    deadline = time.time() + 180
    relaunched = False
    while time.time() < deadline:
        time.sleep(2)
        ps = subprocess.run(["pgrep", "-f", os.path.join(app, "Contents/MacOS/Neon Brass")], capture_output=True, text=True).stdout.split()
        others = [x for x in ps if x != str(p.pid)]
        if p.poll() is not None and others:
            relaunched = True
            break
    res["relaunched"] = relaunched
    if not relaunched:
        fail("gui: the app did not quit and relaunch itself after Update")
    subprocess.run(["pkill", "-f", os.path.join(app, "Contents/MacOS/Neon Brass")], capture_output=True)
    time.sleep(1)
    got = game_version(exe, base_env, root)
    res["version_after"] = got
    cs = subprocess.run(["codesign", "--verify", "--deep", "--strict", app], capture_output=True, text=True)
    res["codesign"] = cs.returncode == 0
    if got != new_version:
        fail("gui: after the update the app reports %r, wanted %s" % (got, new_version))
    if cs.returncode != 0:
        fail("gui: the updated app fails codesign: " + cs.stderr.strip())
    # 3. the relaunched menu shows the new version
    shot2 = shot.replace(".png", "-after.png")
    dc.run([exe, "--", "--screenshot=" + shot2, "--shot-after=15"], 120, base_env, root)
    res["screenshot_after"] = shot2 if os.path.isfile(shot2) else None
    res["ok"] = relaunched and got == new_version and cs.returncode == 0
    return res


if __name__ == "__main__":
    sys.exit(main())
