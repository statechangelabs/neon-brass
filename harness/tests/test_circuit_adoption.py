"""Circuit adoption (docs/circuit.md): the bundled circuit.json and the Save to Circuit serializer."""
import importlib.util
import json
import os
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import unittest
import zipfile
from pathlib import Path

import helpers  # noqa: F401
from common import GAME_DIR, REPO_ROOT, find_godot

GODOT = None if os.environ.get("NB_SKIP_GODOT") else find_godot()
SCRIPTS = REPO_ROOT / "scripts"
INSTALL_FILES = REPO_ROOT / "game" / "runner" / "install_files.gd"
PACKAGE_LAYOUTS = {
    "mac": ("macOS", "mac.zip", "Neon Brass.app"),
    "windows": ("Windows", "windows-x86_64.zip", "Neon Brass"),
    "linux": ("Linux", "linux-x86_64.tar.gz", "neon-brass"),
}


def install_allowlists():
    source = INSTALL_FILES.read_text(encoding="utf-8")
    lists = {}
    for platform in ("macOS", "Windows", "Linux"):
        match = re.search(r'"%s"\s*:\s*\[(.*?)\]' % re.escape(platform), source, re.S)
        if not match:
            raise AssertionError("no %s allowlist in install_files.gd" % platform)
        lists[platform] = set(re.findall(r'"([^"]+)"', match.group(1)))
    return lists


def bundled_files(package: Path, kind: str, root: str) -> set[str]:
    if kind == "linux":
        with tarfile.open(package) as archive:
            names = [member.name for member in archive.getmembers() if member.isfile()]
    else:
        with zipfile.ZipFile(package) as archive:
            names = [info.filename for info in archive.infolist() if not info.is_dir()]
    prefix = root + "/"
    if any(not name.startswith(prefix) for name in names):
        raise AssertionError("%s package contains a file outside %s: %s" %
                             (kind, root, sorted(name for name in names if not name.startswith(prefix))))
    return {name[len(prefix):] for name in names}


def load_script(name: str):
    spec = importlib.util.spec_from_file_location(name, SCRIPTS / (name + ".py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


class BundleDescriptionTest(unittest.TestCase):
    @unittest.skipIf(sys.platform == "win32", "desktop_bundle.sh needs a POSIX shell")
    def test_desktop_bundle_files_are_in_updater_allowlists(self):
        allowed = install_allowlists()
        bash = shutil.which("bash")
        tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, tmp, ignore_errors=True)
        repo, bindir = self._fake_bundle_repo(tmp, "ok")
        p = subprocess.run([bash, str(repo / "scripts" / "desktop_bundle.sh"), "--version=0.0.0-test",
                            "--platforms=mac,windows,linux"], cwd=str(repo),
                           env={"PATH": str(bindir), "HOME": str(tmp)}, capture_output=True, text=True, timeout=60)
        self.assertEqual(p.returncode, 0, p.stdout + p.stderr)
        for kind, (platform, suffix, root) in PACKAGE_LAYOUTS.items():
            with self.subTest(platform=platform):
                package = repo / "export" / "desktop" / ("neon-brass-0.0.0-test-%s" % suffix)
                self.assertTrue(package.is_file(), "desktop_bundle.sh did not write %s" % package.name)
                self.assertEqual(bundled_files(package, kind, root), allowed[platform],
                                 "%s package and updater file lists differ" % platform)

    def test_root_circuit_json_is_ready_for_a_bundle(self):
        game = json.loads((REPO_ROOT / "circuit.json").read_text(encoding="utf-8"))
        self.assertEqual(game["circuit"], 1)
        self.assertEqual(game["game"], "neon-brass")
        self.assertIn("openai_compat", game["services"])
        self.assertIn("replay.json", game["verify_from"])
        self.assertIn("max_tokens", game["takes"])

    def test_bundle_script_puts_circuit_json_in_the_mac_app(self):
        text = (SCRIPTS / "desktop_bundle.sh").read_text(encoding="utf-8")
        self.assertIn("Contents/Resources/circuit.json", text)
        self.assertIn("Neon Brass.app", text)
        self.assertIn("codesign --verify --deep --strict", text)

    def test_desktop_check_accepts_only_a_valid_bundled_circuit_json(self):
        desktop_check = load_script("desktop_check")
        root = json.loads((REPO_ROOT / "circuit.json").read_text(encoding="utf-8"))
        tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, tmp, ignore_errors=True)
        path = tmp / "circuit.json"
        path.write_text(json.dumps(root), encoding="utf-8")
        self.assertEqual(desktop_check.circuit_problem(str(path)), "")
        bad = dict(root, services=[s for s in root["services"] if s != "openai_compat"])
        path.write_text(json.dumps(bad), encoding="utf-8")
        self.assertIn("openai_compat", desktop_check.circuit_problem(str(path)))
        self.assertIn("circuit.json", desktop_check.circuit_problem(str(tmp / "missing.json")))

    def test_desktop_check_rejects_missing_codesign_or_stale_signature(self):
        desktop_check = load_script("desktop_check")

        class Done:
            def __init__(self, returncode, stdout="", stderr=""):
                self.returncode, self.stdout, self.stderr = returncode, stdout, stderr

        # No codesign on the checking host: never pass a bundle that cannot be verified.
        why = desktop_check.signature_problem("/tmp/Neon Brass.app", which=lambda _: None)
        self.assertIn("codesign is unavailable", why)
        # codesign present but the bundle was edited after signing (e.g. circuit.json added): stale seal fails.
        why = desktop_check.signature_problem("/tmp/Neon Brass.app", which=lambda _: "/usr/bin/codesign",
                                              run=lambda *a, **k: Done(1, stderr="a sealed resource is missing or invalid"))
        self.assertIn("stale", why)
        self.assertIn("sealed resource", why)
        self.assertEqual(desktop_check.signature_problem("/tmp/Neon Brass.app", which=lambda _: "/usr/bin/codesign",
                                                         run=lambda *a, **k: Done(0)), "")

    def _fake_bundle_repo(self, root, codesign):
        repo = root / "repo"
        for d in ("game", "scripts", "bin"):
            (repo / d).mkdir(parents=True)
        shutil.copy(SCRIPTS / "desktop_bundle.sh", repo / "scripts" / "desktop_bundle.sh")
        shutil.copy(SCRIPTS / "macos.entitlements", repo / "scripts" / "macos.entitlements")
        shutil.copy(REPO_ROOT / "circuit.json", repo / "circuit.json")
        bindir = repo / "bin"
        (repo / "game" / "icon.png").write_bytes(b"fake icon")
        (repo / "scripts" / "check_exe_icon.py").write_text("raise SystemExit(0)\n", encoding="utf-8")
        for tool in ("python3", "zip", "unzip", "tar", "cat", "cp", "mkdir", "rm", "dirname", "head", "cut", "sed", "chmod", "du"):
            found = shutil.which(tool)
            if found:
                os.symlink(found, bindir / tool)
        scripts = {
            "git": "#!/bin/sh\nif [ \"$1\" = \"rev-parse\" ]; then echo 0123456789abcdef0123456789abcdef01234567; exit 0; fi\nexit 0\n",
            "uname": "#!/bin/sh\necho Linux\n",
            "godot": "#!/bin/sh\nif [ \"$1\" = \"--version\" ]; then echo 4.7.2.stable; exit 0; fi\n"
                     "case \" $* \" in *\" --import \"*) exit 0 ;; esac\n"
                     "preset=\"$5\"; for a in \"$@\"; do out=\"$a\"; done\n"
                     + sys.executable + " - \"$preset\" \"$out\" <<'PY'\n"
                     "import sys, zipfile\nfrom pathlib import Path\n"
                     "preset, output = sys.argv[1], Path(sys.argv[2])\noutput.parent.mkdir(parents=True, exist_ok=True)\n"
                     "if preset == 'macOS':\n"
                     "    files = ['Contents/MacOS/Neon Brass', 'Contents/Resources/Neon Brass.pck', "
                     "'Contents/Resources/icon.icns', 'Contents/Resources/PrivacyInfo.xcprivacy', "
                     "'Contents/Info.plist', 'Contents/PkgInfo', 'Contents/_CodeSignature/CodeResources', "
                     "'Contents/CodeResources']\n"
                     "    with zipfile.ZipFile(output, 'w') as z:\n"
                     "        for name in files: z.writestr('Neon Brass.app/' + name, 'fixture')\n"
                     "elif preset == 'Windows':\n"
                     "    output.write_bytes(b'exe')\n"
                     "    output.with_name('Neon Brass.console.exe').write_bytes(b'console')\n"
                     "    output.with_name('Neon Brass.pck').write_bytes(b'pck')\n"
                     "elif preset == 'Linux':\n"
                     "    output.write_bytes(b'linux')\n"
                     "    output.with_name('neon-brass.pck').write_bytes(b'pck')\n"
                     "else: raise SystemExit('unexpected preset ' + preset)\nPY\n",
        }
        if codesign == "fails":
            scripts["codesign"] = ("#!/bin/sh\ncase \" $* \" in *\" --verify \"*) "
                                   "echo 'a sealed resource is missing or invalid' >&2; exit 1 ;; esac\nexit 0\n")
        elif codesign == "ok":
            scripts["codesign"] = "#!/bin/sh\nexit 0\n"
        for name, body in scripts.items():
            path = bindir / name
            path.write_text(body, encoding="utf-8")
            path.chmod(0o755)
        return repo, bindir

    @unittest.skipIf(sys.platform == "win32", "needs a POSIX shell")
    def test_desktop_bundle_fails_without_codesign_and_on_a_stale_signature(self):
        bash = shutil.which("bash")
        for mode in ("missing", "fails", "ok"):
            with self.subTest(codesign=mode):
                tmp = Path(tempfile.mkdtemp())
                self.addCleanup(shutil.rmtree, tmp, ignore_errors=True)
                repo, bindir = self._fake_bundle_repo(tmp, mode)
                p = subprocess.run([bash, str(repo / "scripts" / "desktop_bundle.sh"), "--version=0.0.0-test",
                                    "--platforms=mac"],
                                   cwd=str(repo), env={"PATH": str(bindir), "HOME": str(tmp)}, capture_output=True, text=True, timeout=60)
                if mode == "ok":
                    self.assertEqual(p.returncode, 0, p.stdout + p.stderr)
                    package = repo / "export" / "desktop" / "neon-brass-0.0.0-test-mac.zip"
                    with zipfile.ZipFile(package) as archive:
                        self.assertIn("Neon Brass.app/Contents/Resources/circuit.json", archive.namelist())
                else:
                    package = repo / "export" / "desktop" / "neon-brass-0.0.0-test-mac.zip"
                    self.assertNotEqual(p.returncode, 0, "must fail rather than ship a stale signature")
                    self.assertFalse(package.exists(), "no signed-looking package may remain after failure")
                    self.assertIn("codesign" if mode == "missing" else "sealed resource", p.stderr)


@unittest.skipUnless(GODOT, "godot not available")
class SaveToCircuitToolTest(unittest.TestCase):
    def test_serializer_cli_is_portable_and_secret_free(self):
        tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, tmp, ignore_errors=True)
        inp = tmp / "bot.json"
        inp.write_text(json.dumps({
            "name": "Velvet Bluff", "maker": "Ray", "story": "Born in a late-night match.",
            "controller": {"type": "remote_api", "provider": "openrouter", "model": "anthropic/claude-sonnet-4.5",
                           "api_key_env": "OPENROUTER_API_KEY", "base_url": "http://127.0.0.1:4321/v1",
                           "api_key": "sk-or-secret"},
            "soul": "Stay calm, quantify odds.", "addendum": "Raise aggressively.",
            "temperature": 0.5, "max_tokens": 800}), encoding="utf-8")
        p = subprocess.run([GODOT, "--headless", "--path", str(GAME_DIR), "-s", "res://ai/dev/save_to_circuit_tool.gd", "--",
                            f"--input={inp}"], capture_output=True, text=True, timeout=120, cwd=str(REPO_ROOT))
        self.assertEqual(p.returncode, 0, p.stdout + p.stderr)
        line = [l for l in p.stdout.splitlines() if l.strip().startswith("{")][-1]
        r = json.loads(line)
        self.assertTrue(r["ok"], r)
        payload = r["payload"]
        self.assertEqual([payload["schema"], payload["source_game"], payload["service"], payload["model"]],
                         ["circuit.save-to-circuit/v1", "neon-brass", "openrouter", "anthropic/claude-sonnet-4.5"])
        self.assertEqual(payload["soul"], "Stay calm, quantify odds.")
        self.assertEqual(payload["addendum"], "Raise aggressively.")
        self.assertEqual(payload["inference_params"], {"temperature": 0.5, "max_tokens": 800})
        text = json.dumps(payload)
        for banned in ["sk-or-secret", "127.0.0.1", "OPENROUTER_API_KEY", "base_url", "key_env", "api_key_env", "api_key", "headers"]:
            self.assertNotIn(banned, text)


if __name__ == "__main__":
    unittest.main()
