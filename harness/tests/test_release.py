"""The release command (scripts/release.py, docs/release-command.md), with stand-ins for everything outside: which
releases are due, what players see when a step fails, how a wait, a way back and an unfinished tag go on, and when
somebody is told. The real parts are proved by the rehearsal (`release.py run --to=rehearsal`)."""
import contextlib
import ast
import hashlib
import io
import json
import os
import subprocess
import struct
import sys
import tempfile
import types
import unittest
import urllib.parse
import urllib.request
import zlib
from pathlib import Path
from unittest import mock

SCRIPTS = Path(__file__).resolve().parents[2] / "scripts"
sys.path.insert(0, str(SCRIPTS))
import desktop_start_test as start_test  # noqa: E402
import desktop_check  # noqa: E402
import release  # noqa: E402
import release_machines as machines  # noqa: E402
import release_store as store  # noqa: E402
from release_store import Changed  # noqa: E402

T0 = 1_800_000_000.0
FILES = {"mac": "neon-brass-%s-mac.zip", "windows": "neon-brass-%s-windows-x86_64.zip", "linux": "neon-brass-%s-linux-x86_64.tar.gz"}


class FakeStore:
    def __init__(self, folder="", keep=None):
        self.o, self.n, self.folder, self.keep, self.log = {}, 0, folder, keep, []

    def etag(self, name):
        return self.o[name][1] if name in self.o else None

    def read(self, name):
        return self.o.get(name, (None, None))

    def upload(self, name, path, content_type):
        self.log.append(name)
        self.n += 1
        self.o[name] = (Path(path).read_bytes(), "e%d" % self.n)

    def replace(self, name, data, etag):
        if self.etag(name) != etag:
            raise Changed(name + " was changed by somebody else")
        self.log.append(name)
        self.n += 1
        self.o[name] = (data, "e%d" % self.n)
        return "e%d" % self.n

    def names(self, prefix=""):
        return [n for n in self.o if n.startswith(prefix)]

    def delete(self, name):
        del self.o[name]


class FakeTools:
    """The world: a repository, a site that serves what is in the store, three systems, GitHub."""

    def __init__(self):
        self.stores = {"players": FakeStore(), "copy": FakeStore(keep=10), "rehearsal": FakeStore("rehearsal")}
        self.tags, self.main, self.changed, self.main_time = ["v0.1.8"], "c9", ["game/x.gd"], T0 - 7200
        self.lacks, self.github, self.bad, self.said, self.tag_works, self.offline = [], None, {}, [], True, False
        self.verified = []
        self.invalid_offers = set()
        self.rehearsal_reads = []
        self.rehearsal_manifest = None
        self.last_run = None
        self.update_launches = []
        self.since, self.done, self.player_refuses = [], [], False
        self.publish_first("0.1.8", "c8")

    def publish_first(self, v, commit):
        m = {"version": v, "commit": commit, "files": {p: {"name": n % v, "size": 1, "sha256": "0" * 64, "url": "/download/files/%s/%s" % (v, n % v)} for p, n in FILES.items()}}
        data = json.dumps(m).encode()
        for key in ("desktop/%s/manifest.json" % v, "desktop/latest.json"):
            self.stores["players"].replace(key, data, self.stores["players"].etag(key))

    def sweep(self):
        self.done.append("sweep")

    def github_releases(self):
        return self.github

    def facts(self, commit=None):
        if self.offline:
            raise release.NotNow("no network")
        return {"tags": "\n".join(self.tags), "last_tag": self.tags[-1], "main": self.main, "commit": commit or self.main, "main_time": self.main_time,
                "changed": self.changed, "messages": ["Merge pull request #7 from a/b\n\nNew sounds"], "published": self.published()}

    def changed_since(self, commit):
        return self.since

    def published(self):
        return json.loads(self.stores["players"].read("desktop/latest.json")[0])

    def missing(self, target, skip=()):
        return self.lacks

    def build(self, run):
        self.done.append("build " + run.version)
        os.makedirs(run.packages)
        files = {}
        for p, n in FILES.items():
            data = ("%s %s" % (p, run.version)).encode()
            Path(run.packages, n % run.version).write_bytes(data)
            files[p] = {"name": n % run.version, "size": len(data), "sha256": hashlib.sha256(data).hexdigest()}
        Path(run.packages, "manifest.json").write_text(json.dumps({"version": run.version, "commit": run.commit, "files": files}))
        run.hash = "h"

    def sign(self, run, notary=True):
        self.done.append("sign")

    def start(self, run, platform):
        self.last_run = run
        self.done.append("start " + platform)
        return self.bad.get(platform, [])

    def update_as_a_player(self, run, rehearsal=False):
        self.update_launches.append("loopback-rehearsal" if rehearsal else "built-in")
        if run.target == "rehearsal":
            if rehearsal:
                store = self.stores["rehearsal"]
                manifest = json.loads(store.read(run.name + "/rehearsal.json")[0])
                self.rehearsal_manifest = manifest
                for file in manifest["files"].values():
                    path = file["url"]
                    key = release.rehearsal_object_key(manifest, path)
                    if key is None:
                        return {"version": run.published["version"], "error": "the requested rehearsal URL has no stored object"}
                    content = store.read(key)[0]
                    expected = Path(run.packages, file["name"]).read_bytes()
                    self.rehearsal_reads.append((path, key, content, expected))
                    if content != expected:
                        return {"version": run.published["version"], "error": "the rehearsal URL returned different object bytes"}
                return {"version": run.version, "error": ""}
            return {"version": run.published["version"], "error": ""}
        if rehearsal:
            return {"version": run.published["version"], "error": "The update points somewhere other than the Neon Brass site."}
        return {"version": run.published["version"] if self.player_refuses else run.version, "error": ""}

    def draft(self, run, notes):
        self.done.append("draft")
        self.notes = notes

    def drop_draft(self, version):
        self.done.append("drop draft")

    def register(self, version, commit, notes):
        assert commit and notes
        if self.tag_works:
            self.tags.append("v" + version)
        return self.tag_works

    def report(self, how, version="", failed=""):
        self.said.append((how, failed))

    def store(self, target, name="store"):
        return self.stores["copy" if name == "copy" else target] if (target, name) != ("rehearsal", "copy") else None

    def sign_offer(self, manifest):
        manifest["invalid_signature"] = manifest["version"] in self.invalid_offers
        return manifest

    def verify_offer(self, manifest):
        self.verified.append(manifest["version"])
        if manifest.get("invalid_signature") or manifest.get("version") in self.invalid_offers:
            raise release.Failed("back", "signature invalid or expired")
        return True


class Case(unittest.TestCase):
    def setUp(self):
        d = tempfile.TemporaryDirectory()
        self.addCleanup(d.cleanup)
        self.home = d.name
        os.makedirs(os.path.join(self.home, "runs"))
        self.t, self.at = FakeTools(), T0
        for name, stand_in in (("release.now", lambda: self.at), ("release.get", self.get), ("release.time.sleep", lambda s: None),
                               ("release.urllib.request.urlopen", self.head)):
            p = mock.patch(name, stand_in)
            p.start()
            self.addCleanup(p.stop)

    def get(self, url, path=None, timeout=0):
        store, key = (self.t.stores["rehearsal"], url.split("/rehearsal/", 1)[1]) if "rehearsal.example" in url else (
            self.t.stores["players"], url.split("/download/files/")[1] and "desktop/" + url.split("/download/files/")[1])
        data = store.read(key)[0]
        if path:
            Path(path).write_bytes(data)
        return url, data

    def head(self, req, timeout=0):
        platform = req.full_url.rsplit("/", 1)[1]
        f = self.t.published()["files"][platform]
        r = mock.MagicMock()
        r.__enter__.return_value.geturl.return_value = release.SITE + f["url"]
        r.__enter__.return_value.headers = {"Content-Length": str(f["size"])}
        return r

    def release(self):
        return release.Release(self.home, {"rehearsal": {"read": "https://rehearsal.example/rehearsal"}}, self.t)

    def go(self, target="players", **kw):
        self.at += 1  # a run has a folder of its own, named by the second
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            return self.release().run(target, **kw)

    def last(self):
        return json.loads(Path(self.home, "log.jsonl").read_text().splitlines()[-1])

    def offered(self):
        return self.t.published()["version"]


class Due(Case):
    def test_released_whole(self):
        self.assertEqual(self.go(), 0)
        self.assertEqual((self.offered(), self.t.tags[-1], self.last()["result"]), ("0.1.9", "v0.1.9", "released"))
        self.assertEqual(self.t.published()["previous"], "0.1.8")
        self.assertIn("New sounds (#7)", self.t.notes)
        self.assertIn("/#download", self.t.notes)
        self.assertEqual(self.t.said, [("ok", "")])
        self.assertNotIn("drop draft", self.t.done)

    def test_the_pointer_is_written_last_and_after_every_start(self):
        self.go()
        log = self.t.stores["players"].log
        self.assertEqual(log[-1], "desktop/latest.json")
        self.assertEqual({d for d in self.t.done if d.startswith("start")}, {"start mac", "start windows", "start linux"})
        self.assertIn("desktop/0.1.9/manifest.json", self.t.stores["copy"].o)
        self.assertNotIn("desktop/latest.json", self.t.stores["copy"].o)

    def test_nothing_for_players(self):
        self.t.changed = ["docs/x.md"]
        self.assertEqual(self.go(), 0)
        self.assertEqual((self.last()["result"], self.offered()), ("nothing", "0.1.8"))
        self.assertNotIn("build 0.1.9", self.t.done)

    def test_an_hour_of_quiet(self):
        self.t.main_time = T0 - 3000
        self.go()
        self.assertEqual(self.last()["result"], "nothing")
        self.assertEqual(self.t.said, [])
        self.at += 700
        self.go()
        self.assertEqual(self.offered(), "0.1.9")

    def test_not_while_github_releases(self):
        self.t.github = "still switched on at GitHub: Release check"
        self.assertEqual(self.go(), 2)
        self.assertEqual((self.offered(), self.last()["result"]), ("0.1.8", "refused"))

    def test_players_get_nothing_that_was_skipped(self):
        self.assertEqual(self.go(skip=("windows",)), 2)
        self.assertEqual(self.t.done, [])

    def test_what_was_left_rented_goes_also_when_nothing_is_due(self):
        self.t.changed = []
        self.go()
        self.assertEqual(self.t.done, ["sweep"])


class Fails(Case):
    def test_each_step_leaves_players_alone(self):
        for platform in FILES:
            self.t.bad = {platform: ["start: no match"]}
            self.assertEqual(self.go(force=True), 1)
            self.assertEqual((self.offered(), self.t.tags), ("0.1.8", ["v0.1.8"]))
            self.assertIn(platform + ": start: no match", self.last()["detail"])

    def test_after_publishing_the_old_one_comes_back(self):
        self.t.player_refuses = True
        self.assertEqual(self.go(), 1)
        self.assertEqual((self.offered(), self.t.tags, self.t.done[-1]), ("0.1.8", ["v0.1.8"], "drop draft"))
        self.assertTrue(self.last()["detail"].startswith("check: "))

    def test_automatic_restore_does_not_copy_an_unverified_offer(self):
        self.t.player_refuses = True
        self.t.invalid_offers.add("0.1.9")
        self.assertEqual(self.go(), 1)
        self.assertEqual(self.offered(), "0.1.9")
        self.assertIn("automatic restore blocked", self.last()["detail"])

    def test_a_number_players_saw_is_not_used_again(self):
        self.t.player_refuses = True
        self.go()
        self.t.player_refuses = False
        self.go()
        self.assertEqual(self.offered(), "0.1.10")

    def test_three_times_and_no_more_until_something_changes(self):
        self.t.bad = {"mac": ["start: black"]}
        self.assertEqual([self.go() for _ in range(5)], [1, 1, 1, 0, 0])
        self.assertEqual(len([d for d in self.t.done if d.startswith("build")]), 3)
        self.assertIn("not tried again", self.t.said[-1][1])
        self.t.main = "c10"
        self.assertEqual(self.go(), 1)

    def test_somebody_else_was_faster(self):
        build = self.t.build

        def meanwhile(run):
            build(run)
            self.t.publish_first("0.1.20", "cX")
        self.t.build = meanwhile
        self.assertEqual(self.go(), 1)
        self.assertEqual(self.offered(), "0.1.20")

    def test_something_nobody_thought_of_is_reported_too(self):
        self.t.sign = lambda run, notary=True: {}["surprise"]
        self.assertEqual(self.go(), 1)
        self.assertEqual(self.last()["detail"], "sign: KeyError: 'surprise'")
        self.assertEqual(self.t.said[-1][0], "fail")

    def test_the_public_issue_names_the_step_and_not_the_reason(self):
        self.t.bad = {"linux": ["start: ssh: host-of-ours: /some/folder"]}
        self.go()
        self.assertIn("host-of-ours", self.last()["detail"])
        self.assertEqual(self.t.said[-1], ("fail", "- step: start"))

    def test_a_tag_github_does_not_take_is_owed(self):
        self.t.tag_works = False
        self.assertEqual(self.go(), 1)
        self.assertEqual((self.offered(), self.t.tags), ("0.1.9", ["v0.1.8"]))
        self.t.tag_works, self.t.changed = True, []
        self.assertEqual(self.go(), 0)
        self.assertEqual(self.t.tags, ["v0.1.8", "v0.1.9"])
        self.assertNotIn("build 0.1.10", self.t.done)


    def test_a_short_silence_of_the_site_is_no_reason_to_go_back(self):
        published, asked = self.t.published, []

        def stutters():
            asked.append(1)
            if self.t.stores["players"].log[-1] == "desktop/latest.json" and len(self.t.stores["players"].log) > 2 and len(asked) < 4:
                raise release.NotNow("no answer")
            return published()
        self.t.published = stutters
        self.assertEqual((self.go(), published()["version"]), (0, "0.1.9"))

    def test_cut_off_after_publishing_when_not_even_going_back_works(self):
        self.t.player_refuses = True
        with mock.patch.object(release.Release, "put_back", side_effect=release.StoreError("no network")):
            self.assertEqual(self.go(), 1)
        self.assertEqual((self.offered(), self.t.tags), ("0.1.9", ["v0.1.8"]))
        self.t.changed = []
        self.assertEqual(self.go(), 0)
        self.assertEqual(self.t.tags[-1], "v0.1.9")

    def test_not_the_storage_the_site_reads(self):
        self.t.published = lambda m=dict(self.t.published(), version="0.1.7"): m
        self.assertEqual(self.go(), 1)
        self.assertIn("not the storage the site reads", self.last()["detail"])
        self.assertNotIn("build 0.1.9", self.t.done)


class Waits(Case):
    def test_waits_and_goes_on(self):
        self.t.lacks = ["the Windows machine does not answer"]
        self.assertEqual(self.go(), 0)
        self.assertEqual((self.last()["result"], self.offered()), ("waiting", "0.1.8"))
        self.assertNotIn("build 0.1.9", self.t.done)
        self.t.lacks = []
        self.go()
        self.assertEqual(self.offered(), "0.1.9")
        self.assertNotIn("waiting", self.release().state.d)

    def test_told_after_six_hours_and_then_once_a_day(self):
        self.t.lacks = ["the Windows machine does not answer"]
        told = []
        for hour in range(60):
            self.go()
            if self.release().attention():
                told.append(hour)
            self.at += 3600
        self.assertEqual(told, [6, 30, 54])

    def test_no_network_is_a_wait_and_no_failure(self):
        self.t.offline = True
        self.assertEqual(self.go(), 0)
        self.assertEqual((self.last()["result"], self.t.said), ("waiting", []))


class Tells(Case):
    def test_silent_when_all_is_well(self):
        self.go()
        self.assertIsNone(self.release().attention())

    def test_a_failure_once(self):
        self.t.bad = {"linux": ["start: black"]}
        self.go()
        self.assertIn("linux: start: black", self.release().attention(peek=True))
        self.assertIn("linux: start: black", self.release().attention())
        self.assertIsNone(self.release().attention())

    def test_a_schedule_that_died(self):
        self.go()
        self.at += 4 * 3600
        self.assertIn("No release run was heard of since", self.release().attention())
        self.assertIsNone(self.release().attention())


class Back(Case):
    def back(self):
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            return self.release().back()

    def test_at_once_and_then_under_a_new_number(self):
        self.go()
        self.t.main, self.t.changed = "c9", ["game/x.gd"]
        self.assertEqual(self.back(), 0)
        self.assertEqual(self.t.verified[-2:], ["0.1.9", "0.1.8"])
        self.assertEqual(self.offered(), "0.1.8")
        self.go()
        self.assertEqual((self.offered(), self.t.published()["commit"]), ("0.1.10", "c8"))
        # The fault is still on main and must not go out again by itself.
        self.go()
        self.assertEqual((self.offered(), self.last()["result"]), ("0.1.10", "nothing"))
        self.t.main, self.t.since = "c11", ["game/x.gd"]
        self.go()
        self.assertEqual((self.offered(), self.t.published()["commit"]), ("0.1.11", "c11"))

    def test_during_a_run(self):
        self.go()
        self.t.main = "c10"
        build = self.t.build

        def meanwhile(run):
            build(run)
            self.back()
        self.t.build = meanwhile
        self.assertEqual(self.go(), 1)
        self.assertEqual(self.offered(), "0.1.8")
        self.assertEqual(self.release().state.d["wanted"], {"commit": "c8"})

    def test_invalid_current_offer_is_not_copied(self):
        self.go()
        current = self.t.published()
        current["invalid_signature"] = True
        pointer = "desktop/latest.json"
        store = self.t.stores["players"]
        store.replace(pointer, json.dumps(current).encode(), store.etag(pointer))
        before = store.read(pointer)[0]
        self.assertEqual(self.back(), 1)
        self.assertEqual(store.read(pointer)[0], before)

    def test_invalid_rollback_offer_is_not_copied(self):
        self.go()
        store = self.t.stores["players"]
        rollback_key = "desktop/0.1.8/manifest.json"
        rollback = json.loads(store.read(rollback_key)[0])
        rollback["invalid_signature"] = True
        store.replace(rollback_key, json.dumps(rollback).encode(), store.etag(rollback_key))
        before = store.read("desktop/latest.json")[0]
        self.assertEqual(self.back(), 1)
        self.assertEqual(store.read("desktop/latest.json")[0], before)


class Rehearsal(Case):
    def test_whole_and_nothing_stays(self):
        before = dict(self.t.stores["players"].o)
        self.assertEqual(self.go("rehearsal"), 0)
        self.assertEqual(self.last()["result"], "rehearsed")
        self.assertEqual(self.t.stores["players"].o, before)
        self.assertEqual((self.t.stores["rehearsal"].o, self.t.stores["copy"].o, self.t.tags, self.t.said), ({}, {}, ["v0.1.8"], []))
        self.assertEqual(len(self.t.update_launches), 2)
        self.assertEqual(self.t.update_launches[-2:], ["loopback-rehearsal", "built-in"])
        self.assertNotEqual(self.t.update_launches[-2], self.t.update_launches[-1])
        self.assertNotIn("draft", self.t.done)

    def test_requested_canonical_rehearsal_paths_return_the_uploaded_bytes(self):
        self.assertEqual(self.go("rehearsal"), 0)
        self.assertEqual(len(self.t.rehearsal_reads), 3)
        run = self.t.last_run
        for path, key, content, expected in self.t.rehearsal_reads:
            self.assertEqual(path, "/download/files/%s/%s" % (run.version, os.path.basename(key)))
            self.assertEqual(key, "%s/%s/%s" % (run.name, run.version, os.path.basename(key)))
            self.assertEqual(content, expected)

    def test_rehearsal_route_or_object_divergence_fails(self):
        self.assertEqual(self.go("rehearsal"), 0)
        store = FakeStore("rehearsal")
        for path, key, content, expected in self.t.rehearsal_reads:
            self.assertEqual(release.rehearsal_object_key(self.t.rehearsal_manifest, path), key)
            store.replace(key, content, None)
            self.assertEqual(store.read(key)[0], expected)
        _, key, _, expected = self.t.rehearsal_reads[0]
        version = self.t.rehearsal_manifest["version"]
        name = self.t.rehearsal_manifest["files"]["mac"]["name"]
        self.assertIsNone(release.rehearsal_object_key(self.t.rehearsal_manifest, "/rehearsal/rehearsal-run/%s/%s" % (version, name)))
        store.replace(key, b"diverged", store.etag(key))
        self.assertNotEqual(store.read(key)[0], expected)

    def test_no_name_a_game_asks_for(self):
        self.go("rehearsal")
        for name in self.t.stores["rehearsal"].log:
            self.assertNotIn("latest", name)
            self.assertNotIn("download/files", name)

    def test_nothing_stays_after_a_failure_either(self):
        for step in ("build", "start", "publish", "check", "back"):
            self.assertEqual(self.go("rehearsal", fail_at=step), 1, step)
            self.assertEqual(self.t.stores["rehearsal"].o, {}, step)


class PlayerLaunchContract(unittest.TestCase):
    def test_only_rehearsal_launch_uses_the_local_offer_server(self):
        scratch = SCRIPTS.parent / ".graveyard"
        scratch.mkdir(mode=0o700, exist_ok=True)
        with tempfile.TemporaryDirectory(dir=scratch) as home:
            old_bytes, new_bytes = b"old package bytes", b"candidate package bytes"
            old_name = "neon-brass-0.1.8-mac.zip"
            new_name = "neon-brass-0.1.9-mac.zip"
            run_name = "rehearsal-contract"
            new_url = "/download/files/0.1.9/" + new_name
            offer = {"channel": "rehearsal", "version": "0.1.9", "files": {"mac": {
                "name": new_name, "url": new_url, "key": "%s/0.1.9/%s" % (run_name, new_name)}}}

            class Store:
                def __init__(self):
                    self.objects = {
                        run_name + "/rehearsal.json": (json.dumps(offer).encode(), "offer-etag"),
                        run_name + "/0.1.9/" + new_name: (new_bytes, "package-etag"),
                    }

                def read(self, key):
                    return self.objects.get(key, (None, None))

            store = Store()
            run = types.SimpleNamespace(
                target="rehearsal", name=run_name, folder=home,
                published={"version": "0.1.8", "files": {"mac": {
                    "name": old_name, "url": "/download/files/0.1.8/" + old_name,
                    "sha256": hashlib.sha256(old_bytes).hexdigest()}}},
                log=lambda name: os.path.join(home, name + ".log"),
            )
            tools = release.Tools(home, {})
            tools.store = lambda _name: store
            launches, launch_pins, served_packages = [], [], []

            def run_player(_args, stdout=None, env=None, **_kwargs):
                override = (env or {}).get("NB_UPDATE_URL")
                launches.append(override)
                launch_pins.append((env or {}).get("NB_UPDATE_TEST_PUBLIC_KEY"))
                version = "0.1.8"
                if override:
                    with urllib.request.urlopen(override, timeout=5) as response:
                        manifest = json.load(response)
                    self.assertEqual(manifest["version"], "0.1.9")
                    package_url = urllib.parse.urljoin(override, manifest["files"]["mac"]["url"])
                    with urllib.request.urlopen(package_url, timeout=5) as response:
                        served_packages.append(response.read())
                    version = manifest["version"]
                stdout.write(json.dumps({"version": version}) + "\n")
                return types.SimpleNamespace(returncode=0, stdout="", stderr="")

            def get_old_package(_url, path, _timeout):
                Path(path).write_bytes(old_bytes)

            def unpack_old_package(_package, folder):
                executable = Path(folder) / desktop_check.EXECUTABLES["mac"]
                executable.parent.mkdir(parents=True)
                executable.write_bytes(b"stub executable")

            with mock.patch.dict(os.environ, {"NB_UPDATE_URL": "http://127.0.0.1:1/ambient", "NB_UPDATE_TEST_PUBLIC_KEY": "ambient"}), \
                    mock.patch.object(release, "get", side_effect=get_old_package), \
                    mock.patch.object(desktop_check, "unpack", side_effect=unpack_old_package), \
                    mock.patch.object(release.subprocess, "run", side_effect=run_player):
                rehearsal = tools.update_as_a_player(run, rehearsal=True)
                normal = tools.update_as_a_player(run)

        self.assertEqual(rehearsal["version"], "0.1.9")
        self.assertEqual(normal["version"], "0.1.8")
        self.assertEqual(len(launches), 2)
        self.assertRegex(launches[0] or "", r"^http://127\.0\.0\.1:\d+/download/latest\.json$")
        self.assertIsNone(launches[1])
        self.assertNotEqual(launches[0], launches[1])
        self.assertEqual(launch_pins, [None, None])
        self.assertEqual(served_packages, [new_bytes])


class Login(unittest.TestCase):
    def test_a_command_that_prints_two_words_or_three(self):
        say = lambda *words: [sys.executable, "-c", "print(%r)" % "\n".join(words)]
        self.assertEqual(store.login(say("id", "secret")), ("id", "secret", None))
        self.assertEqual(store.login(say("id", "secret", "https://s")), ("id", "secret", "https://s"))
        for bad in (say("only-one"), say("1", "2", "3", "4"), ["./not-there"], [sys.executable, "-c", "raise SystemExit('secret text')"]):
            with self.assertRaises(store.StoreError) as e:
                store.login(bad)
            self.assertNotIn("secret", str(e.exception))


    def test_the_address_comes_from_the_settings_or_the_login(self):
        say = lambda *words: [sys.executable, "-c", "print(%r)" % "\n".join(words)]

        def asked(**settings):
            with mock.patch.object(store.subprocess, "run", wraps=store.subprocess.run) as run:
                s = store.Store(dict(settings, bucket="b"))
                run.side_effect = lambda args, **kw: mock.DEFAULT if args[0] != "aws" else mock.Mock(returncode=0, stdout="", stderr="")
                s.reachable()
            return [c.args[0][2] for c in run.call_args_list if c.args[0][0] == "aws"]
        self.assertEqual(asked(endpoint="https://set", login=say("id", "secret")), ["https://set"])
        self.assertEqual(asked(login=say("id", "secret", "https://said")), ["https://said"])
        with self.assertRaises(store.StoreError):
            asked(login=say("id", "secret"))


class WindowsMachine(unittest.TestCase):
    """The settings name a command that reaches it; a stand-in for one is written beside them."""

    def machine(self, home, text):
        path = Path(home, "machines", "it")
        path.parent.mkdir()
        path.write_text("#!%s\nimport json, os, sys\n%s" % (sys.executable, text))
        path.chmod(0o755)
        return machines.Windows({"command": ["machines/it"]}, home)

    def test_there_or_why_not(self):
        with tempfile.TemporaryDirectory() as home:
            m = self.machine(home, "sys.exit(0 if sys.argv[1:] == ['there'] else 1)")
            self.assertIsNone(m.there())
        with tempfile.TemporaryDirectory() as home:
            self.assertEqual(self.machine(home, "print('it is off'); sys.exit(1)").there(), "it is off")
        self.assertTrue(machines.Windows({"command": ["./not-there"]}, "/nowhere").there())

    def test_gets_the_files_and_the_arguments_and_gives_the_result(self):
        with tempfile.TemporaryDirectory() as home:
            m = self.machine(home, "out, cut = sys.argv[2], sys.argv.index('--')\nos.makedirs(out)\n"
                                   "json.dump({'failures': [], 'files': sys.argv[3:cut], 'args': sys.argv[cut + 1:]}, open(os.path.join(out, 'result.json'), 'w'))")
            r = m.test(["--package=p.zip"], ["/x/p.zip"], os.path.join(home, "out"))
        self.assertEqual(r["args"], ["--package=p.zip"])
        self.assertEqual([os.path.basename(f) for f in r["files"]],
                         ["desktop_start_test.py", "desktop_check.py", "desktop_update_test.py", "update_offer.py", "p.zip"])

    def test_a_test_that_did_not_end_well_says_why(self):
        with tempfile.TemporaryDirectory() as home:
            with self.assertRaisesRegex(machines.MachineError, "no room"):
                self.machine(home, "print('no room'); sys.exit(1)").test([], [], os.path.join(home, "out"))


class ShippedMachineFiles(unittest.TestCase):
    def test_only_the_shipped_file_list_imports_and_smoke_runs_every_entry_point(self):
        scripts_dir = Path(machines.HERE)
        shipped = {Path(path).name for path in machines.SCRIPTS}
        local_modules = {path.stem for path in scripts_dir.glob("*.py")}
        for source in (scripts_dir / name for name in sorted(shipped)):
            tree = ast.parse(source.read_text(encoding="utf-8"), filename=str(source))
            local_imports = set()
            for node in ast.walk(tree):
                if isinstance(node, ast.Import):
                    local_imports.update(alias.name.split(".", 1)[0] for alias in node.names)
                elif isinstance(node, ast.ImportFrom) and node.module:
                    local_imports.add(node.module.split(".", 1)[0])
            missing = {name + ".py" for name in local_imports & local_modules} - shipped
            self.assertFalse(missing, "%s imports unshipped local modules %s" % (source.name, sorted(missing)))

        scratch = SCRIPTS.parent / ".graveyard"
        scratch.mkdir(mode=0o700, exist_ok=True)
        with tempfile.TemporaryDirectory(dir=scratch) as directory:
            shipped_dir = Path(directory)
            for source in machines.SCRIPTS:
                path = Path(source)
                (shipped_dir / path.name).write_bytes(path.read_bytes())
            self.assertEqual({p.name for p in shipped_dir.iterdir()}, shipped)

            imported = subprocess.run([sys.executable, "-c", "import desktop_update_test"], cwd=directory,
                                      capture_output=True, text=True)
            self.assertEqual(imported.returncode, 0, imported.stderr)
            for name in sorted(shipped):
                result = subprocess.run([sys.executable, str(shipped_dir / name), "--help"], cwd=directory,
                                        capture_output=True, text=True)
                self.assertEqual(result.returncode, 0, "%s: %s" % (name, result.stderr))


class Turns(unittest.TestCase):
    """Where heavy work takes turns, the settings name the command a turn is asked with."""

    def test_the_build_may_have_a_kind_of_turn_of_its_own(self):
        def ran(how, **settings):
            with mock.patch.object(release.subprocess, "run") as run:
                release.Tools("/nowhere", settings).run(["work"], heavy=how)
            return run.call_args.args[0]
        self.assertEqual(ran(False, heavy=["turn"]), ["work"])
        self.assertEqual(ran("build", heavy=["turn"]), ["turn", "work"])
        self.assertEqual(ran("build", heavy=["turn"], heavy_build=["long"]), ["long", "work"])
        self.assertEqual(ran(True, heavy=["turn"], heavy_build=["long"]), ["turn", "work"])


class OneThread(unittest.TestCase):
    def test_the_setting_is_written_into_a_section_that_is_there_or_a_new_one(self):
        for before in ("[application]\n\nconfig/name=\"x\"\n", "[application]\n\na=1\n\n[editor]\n\nb=2\n\n[input]\n\nc=3\n"):
            with tempfile.TemporaryDirectory() as d:
                path = Path(d, "project.godot")
                path.write_text(before)
                release.one_thread(str(path))
                text = path.read_text()
            self.assertEqual(text.count("[editor]"), 1)
            section = text.split("[editor]")[1].split("[input]")[0]
            self.assertIn("import/use_multiple_threads=false\n", section)
            for line in before.splitlines():
                self.assertIn(line, text)


class Tidy(Case):
    def test_the_newest_ten_stay(self):
        copy = self.t.stores["copy"]
        for v in ["0.1.%d" % i for i in range(1, 14)]:
            copy.replace("desktop/%s/manifest.json" % v, b"{}", None)
        copy.replace("something/else", b"x", None)
        self.release().tidy(copy, "0.1.13")
        self.assertEqual(sorted(n.split("/")[1] for n in copy.o), sorted(["0.1.%d" % i for i in range(4, 14)] + ["else"]))

    def test_the_bucket_behind_the_site_is_never_tidied(self):
        for v in range(20, 40):
            self.t.stores["players"].replace("desktop/0.0.%d/manifest.json" % v, b"{}", None)
        have = len(self.t.stores["players"].o)
        self.release().tidy(self.t.stores["players"], "0.1.9")
        self.assertEqual(len(self.t.stores["players"].o), have)


class Picture(unittest.TestCase):
    def png(self, pixel, how=0, w=64, h=64):
        raw, before = b"", bytes(w * 3)
        for y in range(h):
            line = b"".join(bytes(pixel(x, y)) for x in range(w))
            raw += bytes([how]) + (bytes((a - b) & 255 for a, b in zip(line, before)) if how == 2 else line)
            before = line
        chunk = lambda k, d: struct.pack(">I", len(d)) + k + d + struct.pack(">I", zlib.crc32(k + d))
        f = tempfile.NamedTemporaryFile(suffix=".png", delete=False)
        self.addCleanup(os.unlink, f.name)
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))
        f.close()
        return f.name

    def test_black_has_one_colour_and_a_picture_many(self):
        self.assertEqual(start_test.picture(self.png(lambda x, y: (0, 0, 0)))[2], 1)
        for how in (0, 2):
            self.assertEqual(start_test.picture(self.png(lambda x, y: (x * 4, y * 4, 0), how)), (64, 64, 64))


class SignedOffer(unittest.TestCase):
    def test_configured_key_command_is_captured_and_used_without_logging_material(self):
        tools = release.Tools(".", {"updates": {"signing_key": ["password-manager", "read", "release"],
                                                   "key": "release", "lifetime_seconds": 120,
                                                   "public_keys": {"release": "public PEM"}}})
        tools.run = mock.Mock(return_value=mock.Mock(returncode=0, stdout="PRIVATE KEY PEM", stderr=""))
        expected = {"version": "0.1.9", "signature": {"key": "release"}}
        with mock.patch.object(release.update_offer, "sign_offer", return_value=expected) as signer, \
                mock.patch.object(release.update_offer, "verify_offer", return_value={"ok": True}) as verifier, \
                mock.patch.object(release, "now", return_value=1800):
            actual = tools.sign_offer({"version": "0.1.9"})
        self.assertEqual(actual, expected)
        tools.run.assert_called_once_with(["password-manager", "read", "release"], timeout=120)
        args = signer.call_args.args
        self.assertEqual(args[1:3], ("release", 1920))
        self.assertEqual(args[3], "PRIVATE KEY PEM")
        verifier.assert_called_once_with(expected, {"release": "public PEM"}, 1800)

    def test_unconfigured_transition_keeps_manifest_unchanged_and_provider_failure_does_not_leak(self):
        manifest = {"version": "0.1.9"}
        self.assertIs(release.Tools(".", {}).sign_offer(manifest), manifest)
        tools = release.Tools(".", {"updates": {"signing_key": ["password-manager", "read", "release"],
                                               "public_keys": {"release": "public PEM"}}})
        tools.run = mock.Mock(return_value=mock.Mock(returncode=1, stdout="SECRET MATERIAL", stderr="details"))
        with self.assertRaisesRegex(release.Failed, "could not be read") as error:
            tools.sign_offer(manifest)
        self.assertNotIn("SECRET", str(error.exception))

    def test_missing_signing_key_or_pin_fails_closed_once_pins_are_configured(self):
        manifest = {"version": "0.1.9"}
        pinned_without_signer = release.Tools(".", {"updates": {"public_keys": {"release": "public PEM"}}})
        with self.assertRaisesRegex(release.Failed, "signing key command is missing"):
            pinned_without_signer.sign_offer(manifest)
        signer_without_pin = release.Tools(".", {"updates": {"signing_key": ["password-manager", "read", "release"]}})
        with self.assertRaisesRegex(release.Failed, "no matching pinned public key"):
            signer_without_pin.sign_offer(manifest)

    def test_release_tool_verifies_offer_signature_and_expiry_with_pins(self):
        private = release.subprocess.run(["openssl", "genpkey", "-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:2048"],
                                         check=True, capture_output=True).stdout
        public = release.subprocess.run(["openssl", "pkey", "-pubout"], input=private, check=True, capture_output=True).stdout.decode()
        files = {}
        for p, suffix in (("mac", "mac.zip"), ("windows", "windows-x86_64.zip"), ("linux", "linux-x86_64.tar.gz")):
            name = "neon-brass-0.1.9-%s" % suffix
            files[p] = {"name": name, "size": 1234, "sha256": "0" * 64, "url": "/download/files/0.1.9/" + name}
        signed = release.update_offer.sign_offer({"version": "0.1.9", "files": files}, "release", int(release.now()) + 600, private)
        tools = release.Tools(".", {"updates": {"public_keys": {"release": public}}})
        self.assertTrue(tools.verify_offer(signed))
        expired = dict(signed, signature=dict(signed["signature"], expires_at=int(release.now()) - 1))
        with self.assertRaisesRegex(release.Failed, "invalid or expired"):
            tools.verify_offer(expired)


class RehearsalPath(unittest.TestCase):
    def test_pre_232_updater_path_shape_is_preserved(self):
        settings = {"rehearsal": {"read": "https://rehearsal.example/prefix"}}
        pointer, key, _, url = release.place("rehearsal", settings, "rehearsal-20270102-0.1.9")
        version, name = "0.1.9", "neon-brass-0.1.9-mac.zip"
        self.assertEqual(pointer, "rehearsal-20270102-0.1.9/rehearsal.json")
        self.assertEqual(key(version, name), "rehearsal-20270102-0.1.9/0.1.9/neon-brass-0.1.9-mac.zip")
        self.assertEqual(url(version, name), "/download/files/0.1.9/neon-brass-0.1.9-mac.zip")
        # Pre-232 clients accepted only this exact package path.
        self.assertEqual(url(version, name), "/download/files/%s/%s" % (version, name))

    def test_loopback_rehearsal_serves_canonical_paths_as_uploaded_object_bytes(self):
        version, run_name = "0.1.9", "rehearsal-20270102-0.1.9"
        files, uploaded = {}, {}
        for platform, suffix in (("mac", "mac.zip"), ("windows", "windows-x86_64.zip"), ("linux", "linux-x86_64.tar.gz")):
            name = "neon-brass-%s-%s" % (version, suffix)
            key = "%s/%s/%s" % (run_name, version, name)
            data = (platform + " package bytes").encode()
            files[platform] = {"name": name, "key": key, "size": len(data), "sha256": hashlib.sha256(data).hexdigest(),
                               "url": "/download/files/%s/%s" % (version, name)}
            uploaded[key] = data
        manifest = {"channel": "rehearsal", "version": version, "files": files}
        fake_store = FakeStore("rehearsal")
        pointer = run_name + "/rehearsal.json"
        fake_store.replace(pointer, json.dumps(manifest).encode(), None)
        for key, data in uploaded.items():
            fake_store.replace(key, data, None)
        with release.RehearsalOfferServer(fake_store, pointer) as site:
            response = json.loads(urllib.request.urlopen(site.url, timeout=5).read())
            self.assertEqual(response["version"], version)
            origin = site.url.rsplit("/download/latest.json", 1)[0]
            for file in response["files"].values():
                requested = origin + file["url"]
                returned = urllib.request.urlopen(requested, timeout=5).read()
                self.assertEqual(returned, uploaded[file["key"]])
            with self.assertRaises(urllib.error.HTTPError) as missing:
                urllib.request.urlopen(origin + "/rehearsal/%s/%s/%s" % (run_name, version, files["mac"]["name"]), timeout=5)
            self.assertEqual(missing.exception.code, 404)


if __name__ == "__main__":
    unittest.main()
