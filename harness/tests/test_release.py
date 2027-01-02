"""The release command (scripts/release.py, docs/release-command.md), with stand-ins for everything outside: which
releases are due, what players see when a step fails, how a wait, a way back and an unfinished tag go on, and when
somebody is told. The real parts are proved by the rehearsal (`release.py run --to=rehearsal`)."""
import contextlib
import hashlib
import io
import json
import os
import struct
import sys
import tempfile
import unittest
import zlib
from pathlib import Path
from unittest import mock

SCRIPTS = Path(__file__).resolve().parents[2] / "scripts"
sys.path.insert(0, str(SCRIPTS))
import desktop_start_test as start_test  # noqa: E402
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

    def copy(self, name, to, saved_as):
        assert name.endswith(saved_as)
        self.log.append(to)
        self.o[to] = self.o.get(name, (b"", ""))

    def names(self, prefix=""):
        return [n for n in self.o if n.startswith(prefix)]

    def delete(self, name):
        del self.o[name]


class FakeTools:
    """The world: a repository, a site that serves what is in the store, three systems, GitHub."""

    def __init__(self):
        self.stores = {"players": FakeStore(keep=10), "rehearsal": FakeStore("rehearsal")}
        self.tags, self.main, self.changed, self.main_time = ["v0.1.8"], "c9", ["game/x.gd"], T0 - 7200
        self.lacks, self.github, self.bad, self.said, self.tag_works, self.offline = [], None, {}, [], True, False
        self.since, self.done, self.player_refuses, self.deaf, self.made_at_github = [], [], False, "", []
        self.publish_first("0.1.8", "c8")

    def publish_first(self, v, commit):
        m = {"version": v, "commit": commit, "files": {p: {"name": n % v, "size": 1, "sha256": "0" * 64, "url": "/download/files/%s/%s" % (v, n % v), "key": "desktop/%s/%s" % (v, n % v)} for p, n in FILES.items()}}
        data = json.dumps(m).encode()
        s = self.stores["players"]
        for key in ("desktop/%s/manifest.json" % v, "desktop/latest.json"):
            s.replace(key, data, s.etag(key))
        for p, f in m["files"].items():
            s.o[f["key"]] = s.o[release.NEWEST[p]] = (("%s %s" % (p, v)).encode(), "")

    def sweep(self):
        self.done.append("sweep")

    def github_releases(self):
        return self.github

    def tagged(self, version):
        return version in self.made_at_github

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
        self.done.append("start " + platform)
        return self.bad.get(platform, [])

    def update_as_a_player(self, run, address=None):
        if address:
            return {"version": run.published["version"], "error": "The update points somewhere other than the Neon Brass site."}
        if self.deaf:
            return {"version": run.published["version"], "error": self.deaf}
        asked = self.published()["version"]  # what the site offers at this moment, and nothing else
        return {"version": run.published["version"] if self.player_refuses else asked, "error": ""}

    def register(self, version, commit, notes):
        assert commit and notes
        self.done.append("register")
        self.notes = notes
        if self.tag_works:
            self.tags.append("v" + version)
        return self.tag_works

    def report(self, how, version="", failed=""):
        self.said.append((how, failed))

    def store(self, target):
        return self.stores[target]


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
            self.t.stores["players"], url.split("https://storage.example/")[1])
        data = store.read(key)[0]
        if path:
            Path(path).write_bytes(data)
        return url, data

    def head(self, req, timeout=0):
        """The rules of the site (netlify.toml)."""
        path = req.full_url.split(release.SITE + "/download/")[1]
        key = "desktop/" + path[len("files/"):] if path.startswith("files/") else release.NEWEST[path]
        r = mock.MagicMock()
        r.__enter__.return_value.geturl.return_value = "https://storage.example/" + key
        r.__enter__.return_value.headers = {"Content-Length": str(len(self.t.stores["players"].read(key)[0]))}
        return r

    def release(self):
        return release.Release(self.home, {"rehearsal": {"read": "https://rehearsal.example/rehearsal"}, "players": {"read": "https://storage.example"}}, self.t)

    def go(self, target="players", **kw):
        self.at += 1  # a run has a folder of its own, named by the second
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            return self.release().run(target, **kw)

    def last(self):
        return json.loads(Path(self.home, "log.jsonl").read_text().splitlines()[-1])

    def offered(self):
        return self.t.published()["version"]

    def buttons(self):
        """The version each button of the page leads to."""
        return {self.t.stores["players"].read(k)[0].decode().split()[1] for k in release.NEWEST.values()}


class Due(Case):
    def test_released_whole(self):
        self.assertEqual(self.go(), 0)
        self.assertEqual((self.offered(), self.t.tags[-1], self.last()["result"]), ("0.1.9", "v0.1.9", "released"))
        self.assertEqual(self.t.published()["previous"], "0.1.8")
        self.assertIn("New sounds (#7)", self.t.notes)
        self.assertIn("/#download", self.t.notes)
        self.assertEqual(self.t.said, [("ok", "")])
        self.assertEqual(self.t.done.count("register"), 1)

    def test_the_pointer_is_written_last_and_after_every_start(self):
        self.go()
        log = [n for n in self.t.stores["players"].log if n.startswith("desktop/")]
        self.assertEqual(log[-1], "desktop/latest.json")
        self.assertEqual({d for d in self.t.done if d.startswith("start")}, {"start mac", "start windows", "start linux"})
        self.assertEqual(self.buttons(), {"0.1.9"})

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

    def test_waits_while_github_releases(self):
        self.t.github = "a run of 'Release check' is still going at GitHub"
        self.assertEqual(self.go(), 0)
        self.assertEqual((self.offered(), self.last()["result"]), ("0.1.8", "waiting"))
        self.t.github = None
        self.go()
        self.assertEqual(self.offered(), "0.1.9")

    def test_a_run_at_github_just_before_publishing(self):
        asked = []

        def short():  # its check takes seconds and decides that nothing is due
            asked.append(1)
            return "a run of 'Release check' is still going at GitHub" if len(asked) in (2, 3) else None
        self.t.github_releases = short
        self.assertEqual((self.go(), self.offered()), (0, "0.1.9"))

    def test_github_made_the_same_number_meanwhile(self):
        self.t.made_at_github = ["0.1.9"]
        self.assertEqual(self.go(), 1)
        self.assertEqual((self.offered(), self.buttons()), ("0.1.8", {"0.1.8"}))
        self.assertIn("GitHub released 0.1.9 meanwhile", self.last()["detail"])
        self.assertNotIn("register", self.t.done)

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
        self.assertEqual((self.offered(), self.t.tags), ("0.1.8", ["v0.1.8"]))
        self.assertNotIn("register", self.t.done)
        self.assertTrue(self.last()["detail"].startswith("check: "))

    def test_the_buttons_go_back_too(self):
        with mock.patch.object(release.Release, "leads", side_effect=[None, None, None, release.Failed("check", "the Mac button leads elsewhere")]):
            self.assertEqual(self.go(), 1)
        self.assertEqual((self.offered(), self.buttons()), ("0.1.8", {"0.1.8"}))

    def test_nothing_is_published_where_there_is_nothing_to_go_back_to(self):
        published = self.t.published()
        self.t.published = lambda: published
        self.t.stores["players"].o.clear()
        self.assertEqual(self.go(), 1)
        self.assertEqual(self.t.stores["players"].o, {})
        self.assertIn("it says nothing and the site 0.1.8", self.last()["detail"])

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
        self.assertEqual((self.offered(), self.buttons()), ("0.1.8", {"0.1.8"}))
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


class Rehearsal(Case):
    def test_whole_and_nothing_stays(self):
        before = dict(self.t.stores["players"].o)
        self.assertEqual(self.go("rehearsal"), 0)
        self.assertEqual(self.last()["result"], "rehearsed")
        self.assertEqual(self.t.stores["players"].o, before)
        self.assertEqual((self.t.stores["rehearsal"].o, self.t.tags, self.t.said), ({}, ["v0.1.8"], []))
        self.assertNotIn("register", self.t.done)

    def test_a_game_that_does_not_look_for_an_update_when_it_is_told_nothing(self):
        self.t.deaf = "--update-now is a test switch: set NB_UPDATE_URL to the manifest to use"
        self.assertEqual(self.go("rehearsal"), 1)
        self.assertIn("as on a player's computer", self.last()["detail"])
        self.assertEqual(self.t.stores["rehearsal"].o, {})

    def test_no_name_a_game_asks_for(self):
        self.go("rehearsal")
        for name in self.t.stores["rehearsal"].log:
            self.assertNotIn("latest", name)
            self.assertNotIn("download/files", name)

    def test_nothing_stays_after_a_failure_either(self):
        for step in ("build", "start", "publish", "check", "back"):
            self.assertEqual(self.go("rehearsal", fail_at=step), 1, step)
            self.assertEqual(self.t.stores["rehearsal"].o, {}, step)


class Register(unittest.TestCase):
    def test_an_existing_release_is_read_only_and_must_match(self):
        tools = release.Tools(".", {})
        tools.tagged = mock.Mock(return_value=True)
        tools.gh = mock.Mock(side_effect=[mock.Mock(returncode=0, stdout="other\n"),
                                          mock.Mock(returncode=0, stdout="c9\n"),
                                          mock.Mock(returncode=0, stdout="false\n")])
        with self.assertRaisesRegex(release.Failed, "another commit"):
            tools.register("0.1.9", "c9", "notes")
        self.assertTrue(tools.register("0.1.9", "c9", "notes"))
        self.assertEqual([c.args[:2] for c in tools.gh.call_args_list if c.args[0] == "release"], [("release", "view")])

    def test_confirm_the_tag_and_public_notes_after_creation(self):
        tools = release.Tools(".", {})
        tools.tagged = mock.Mock(return_value=False)
        tools.gh = mock.Mock(side_effect=[mock.Mock(returncode=0),
                                          mock.Mock(returncode=0, stdout="c9\n"),
                                          mock.Mock(returncode=0, stdout="false\n")])
        self.assertTrue(tools.register("0.1.9", "c9", "notes"))
        self.assertEqual(tools.gh.call_args_list[0].args[:3], ("release", "create", "v0.1.9"))
        self.assertEqual(tools.gh.call_args_list[-1].args[:3], ("release", "view", "v0.1.9"))


class PlayerCheck(unittest.TestCase):
    """Start both commands as in a rehearsal. Only downloading and unpacking the game are replaced."""

    def setUp(self):
        import desktop_check
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.tools = release.Tools(work.name, {})
        old = {"name": "old.zip", "url": "/download/files/old.zip", "sha256": hashlib.sha256(b"old").hexdigest()}
        self.run_data = release.Run(work.name, "rehearsal", "c9", "0.1.9", {"version": "0.1.8", "files": {"mac": old}})

        def unpack(package, folder):
            exe = Path(folder, desktop_check.EXECUTABLES["mac"])
            exe.parent.mkdir(parents=True)
            exe.write_text("""#!/bin/sh
case "$*" in
  *--version) echo '{"version":"0.1.8"}'; exit 0 ;;
  *--update-now)
    if [ -n "$NB_UPDATE_URL" ]; then
      echo '{"step":"check","ok":false,"error":"wrong address"}'
      exit 1
    fi
    if [ -n "$TEST_NO_ANSWER" ]; then exit 1; fi
    echo '{"step":"check","ok":true,"update":false,"current":"0.1.8","version":"0.1.8"}'
    exit 3 ;;
esac
exit 2
""")
            exe.chmod(0o755)

        download = mock.patch.object(release, "get", side_effect=lambda url, path, timeout: Path(path).write_bytes(b"old"))
        game = mock.patch.object(desktop_check, "unpack", side_effect=unpack)
        for patch in (download, game):
            patch.start()
            self.addCleanup(patch.stop)

    def test_expected_refusal_does_not_carry_over_to_the_normal_check(self):
        first = self.tools.update_as_a_player(self.run_data, "https://rehearsal.example/test.json")
        self.assertEqual(first, {"version": "0.1.8", "error": "wrong address"})
        self.assertEqual(self.tools.update_as_a_player(self.run_data), {"version": "0.1.8", "error": ""})

    def test_the_normal_check_ignores_an_inherited_test_address(self):
        with mock.patch.dict(os.environ, NB_UPDATE_URL="https://rehearsal.example/test.json"):
            self.assertEqual(self.tools.update_as_a_player(self.run_data), {"version": "0.1.8", "error": ""})

    def test_a_version_line_alone_does_not_prove_the_game_checked(self):
        with mock.patch.dict(os.environ, TEST_NO_ANSWER="1"), self.assertRaises(release.Failed):
            self.tools.update_as_a_player(self.run_data)


class Login(unittest.TestCase):
    def test_a_command_that_prints_only_the_id_and_secret(self):
        say = lambda *words: [sys.executable, "-c", "print(%r)" % "\n".join(words)]
        self.assertEqual(store.login(say("id", "secret")), ("id", "secret"))
        for bad in (say("only-one"), say("id", "secret", "https://s"), ["./not-there"], [sys.executable, "-c", "raise SystemExit('secret text')"]):
            with self.assertRaises(store.StoreError) as e:
                store.login(bad)
            self.assertNotIn("secret", str(e.exception))


    def test_the_address_comes_from_the_settings(self):
        say = lambda *words: [sys.executable, "-c", "print(%r)" % "\n".join(words)]

        def asked(**settings):
            with mock.patch.object(store.subprocess, "run", wraps=store.subprocess.run) as run:
                s = store.Store(dict(settings, bucket="b"))
                run.side_effect = lambda args, **kw: mock.DEFAULT if args[0] != "aws" else mock.Mock(returncode=0, stdout="", stderr="")
                s.reachable()
            return [c.args[0][2] for c in run.call_args_list if c.args[0][0] == "aws"]
        self.assertEqual(asked(endpoint="https://set", login=say("id", "secret")), ["https://set"])
        with mock.patch.object(store, "login") as login, self.assertRaises(store.StoreError):
            asked(login=say("id", "secret"))
        login.assert_not_called()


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
        self.assertEqual([os.path.basename(f) for f in r["files"]], ["desktop_start_test.py", "desktop_check.py", "desktop_update_test.py", "p.zip"])

    def test_a_test_that_did_not_end_well_says_why(self):
        with tempfile.TemporaryDirectory() as home:
            with self.assertRaisesRegex(machines.MachineError, "no room"):
                self.machine(home, "print('no room'); sys.exit(1)").test([], [], os.path.join(home, "out"))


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
        copy = FakeStore(keep=10)
        for v in ["0.1.%d" % i for i in range(1, 14)]:
            copy.replace("desktop/%s/manifest.json" % v, b"{}", None)
        copy.replace("something/else", b"x", None)
        self.release().tidy(copy, "0.1.13")
        self.assertEqual(sorted(n.split("/")[1] for n in copy.o), sorted(["0.1.%d" % i for i in range(4, 14)] + ["else"]))

    def test_without_a_number_everything_stays(self):
        have = FakeStore()
        for v in range(20, 40):
            have.replace("desktop/0.0.%d/manifest.json" % v, b"{}", None)
        self.release().tidy(have, "0.1.9")
        self.assertEqual(len(have.o), 20)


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


if __name__ == "__main__":
    unittest.main()
