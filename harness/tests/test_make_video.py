"""scripts/make_video.sh: native capture project setup, override.cfg merge, cleanup (no Godot needed)."""
import os
import shutil
import stat
import subprocess
import tempfile
import unittest
from pathlib import Path

MAKE_VIDEO = Path(__file__).resolve().parents[2] / "scripts" / "make_video.sh"


def executable(path: Path, text: str) -> None:
    path.write_text(text, encoding="utf-8")
    path.chmod(path.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)


class MakeVideoTest(unittest.TestCase):
    def setUp(self):
        if os.name == "nt" or shutil.which("bash") is None or shutil.which("awk") is None:
            self.skipTest("make_video.sh needs a POSIX shell with awk and symlinks")
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp, ignore_errors=True)
        self.repo = self.tmp / "repo"
        (self.repo / "scripts").mkdir(parents=True)
        (self.repo / "game").mkdir()
        shutil.copy2(MAKE_VIDEO, self.repo / "scripts" / "make_video.sh")
        (self.repo / "game" / "project.godot").write_text(
            '; Engine configuration file.\n'
            '[application]\n'
            'config/name="Neon Brass Test"\n'
            'config/project_settings_override="user://engine_override.cfg"\n'
            '[display]\n'
            'window/size/viewport_width=1600\n'
            'window/size/viewport_height=900\n'
            'window/stretch/mode="canvas_items"\n',
            encoding="utf-8")
        # An existing override.cfg with a stale size and non-size settings to preserve.
        (self.repo / "game" / "override.cfg").write_text(
            '[audio]\n'
            'driver/enable_input=true\n'
            '[application]\n'
            'config/project_settings_override="user://engine_override.cfg"\n'
            '[display]\n'
            'window/size/window_width_override=640\n'
            'window/size/window_height_override=360\n'
            'window/stretch/mode="canvas_items"\n'
            '[rendering]\n'
            'anti_aliasing/quality/msaa_3d=0\n',
            encoding="utf-8")
        (self.repo / "game" / "asset.txt").write_text("asset\n", encoding="utf-8")
        (self.repo / "game" / "..dotfile").write_text("dot\n", encoding="utf-8")
        (self.repo / "replay.json").write_text("{}", encoding="utf-8")
        self.bindir = self.tmp / "bin"
        self.bindir.mkdir()
        self.capture = self.tmp / "captured"
        self.work_tmp = self.tmp / "tmp"
        self.work_tmp.mkdir()
        executable(self.bindir / "godot", """#!/usr/bin/env bash
set -euo pipefail
if [[ " $* " == *" --headless "* ]]; then
  echo '{"ok":true}'
  exit 0
fi
path=""; out=""
while [ $# -gt 0 ]; do
  case "$1" in
    --path) path="$2"; shift 2 ;;
    --write-movie) out="$2"; shift 2 ;;
    *) shift ;;
  esac
done
mkdir -p "$CAPTURE_OUT"
cp "$path/override.cfg" "$CAPTURE_OUT/override.cfg"
cp "$path/project.godot" "$CAPTURE_OUT/project.godot"
[ -L "$path/asset.txt" ] && echo yes > "$CAPTURE_OUT/asset-symlink"
[ -e "$path/..dotfile" ] && echo yes > "$CAPTURE_OUT/two-dot-dotfile"
if [ -n "${FAIL_GODOT:-}" ]; then
  echo "boom from fake godot" >&2
  exit 7
fi
w=$(sed -n 's/^window\\/size\\/window_width_override=//p' "$path/override.cfg" | tail -1)
h=$(sed -n 's/^window\\/size\\/window_height_override=//p' "$path/override.cfg" | tail -1)
printf '%sx%s' "$w" "$h" > "$out"
echo '{"movie":{"fake":true}}'
echo '{"movie_done":{"seconds":0.1}}'
""")
        executable(self.bindir / "ffprobe", """#!/usr/bin/env bash
set -euo pipefail
case " $* " in
  *" format=duration "*) echo "0.1"; exit 0 ;;
esac
for last; do :; done
cat "$last"
""")
        executable(self.bindir / "ffmpeg", """#!/usr/bin/env bash
set -euo pipefail
if [ -n "${FAIL_FFMPEG:-}" ]; then
  echo "boom from fake ffmpeg" >&2
  exit 9
fi
in=""; out=""
while [ $# -gt 0 ]; do
  case "$1" in
    -i) in="$2"; shift 2 ;;
    *) out="$1"; shift ;;
  esac
done
cp "$in" "$out"
""")
        self.env = dict(os.environ, PATH=f"{self.bindir}:{os.environ.get('PATH', '')}",
                        TMPDIR=str(self.work_tmp), CAPTURE_OUT=str(self.capture), GODOT="godot")

    def run_make_video(self, *args):
        return subprocess.run(["bash", str(self.repo / "scripts" / "make_video.sh"), *args],
                              cwd=self.repo, env=self.env, capture_output=True, text=True, timeout=60)

    def test_existing_override_settings_preserved_and_res_wins(self):
        p = self.run_make_video("--replay=replay.json", "--res=1920x1080", "--duration=1",
                                "--intro=0", "--outro=0", "--no-audio", "--keep-avi",
                                "--out=out/clip.mp4")
        self.assertEqual(p.returncode, 0, p.stderr)
        ov = (self.capture / "override.cfg").read_text(encoding="utf-8")
        self.assertEqual(ov.count("window/size/window_width_override="), 1)
        self.assertEqual(ov.count("window/size/window_height_override="), 1)
        self.assertIn("window/size/window_width_override=1920\n", ov)
        self.assertIn("window/size/window_height_override=1080\n", ov)
        self.assertNotIn("=640", ov)
        self.assertNotIn("=360", ov)
        self.assertIn("[audio]\ndriver/enable_input=true\n", ov)
        self.assertIn('window/stretch/mode="canvas_items"\n', ov)
        self.assertIn("[rendering]\nanti_aliasing/quality/msaa_3d=0\n", ov)
        # Both project.godot and the merged override drop the user override path, so --res wins.
        self.assertIn('config/project_settings_override=""\n', ov)
        pg = (self.capture / "project.godot").read_text(encoding="utf-8")
        self.assertIn('config/project_settings_override=""\n', pg)
        self.assertNotIn("user://engine_override.cfg", ov + pg)
        # Symlinked game entries (including a dotfile beginning with two dots) are present.
        self.assertEqual((self.capture / "asset-symlink").read_text(encoding="utf-8").strip(), "yes")
        self.assertEqual((self.capture / "two-dot-dotfile").read_text(encoding="utf-8").strip(), "yes")
        self.assertEqual((self.repo / "out" / "clip.avi").read_text(encoding="utf-8"), "1920x1080")
        self.assertEqual((self.repo / "out" / "clip.mp4").read_text(encoding="utf-8"), "1920x1080")
        self.assertEqual(list(self.work_tmp.iterdir()), [])

    def test_commented_section_headers(self):
        (self.repo / "game" / "project.godot").write_text(
            '[application] ; app section\n'
            'config/name="Neon Brass Test"\n'
            'config/project_settings_override="user://engine_override.cfg"\n'
            '[display] ; display section\n'
            'window/size/viewport_width=1600\n'
            'window/size/viewport_height=900\n'
            'window/stretch/mode="canvas_items"\n',
            encoding="utf-8")
        (self.repo / "game" / "override.cfg").write_text(
            '[audio] ; audio section\n'
            'driver/enable_input=true\n'
            '[application] ; app override\n'
            'config/project_settings_override="user://engine_override.cfg"\n'
            '[display] ; display override\n'
            'window/size/window_width_override=640\n'
            'window/size/window_height_override=360\n'
            'window/stretch/mode="canvas_items"\n',
            encoding="utf-8")
        p = self.run_make_video("--replay=replay.json", "--res=1920x1080", "--duration=1",
                                "--intro=0", "--outro=0", "--no-audio", "--out=out/clip.mp4")
        self.assertEqual(p.returncode, 0, p.stderr)
        ov = (self.capture / "override.cfg").read_text(encoding="utf-8")
        self.assertEqual(ov.count("window/size/window_width_override="), 1)
        self.assertEqual(ov.count("window/size/window_height_override="), 1)
        self.assertIn("window/size/window_width_override=1920\n", ov)
        self.assertIn("window/size/window_height_override=1080\n", ov)
        self.assertNotIn("=640", ov)
        self.assertNotIn("=360", ov)
        self.assertEqual(ov.count("[display]"), 1)
        self.assertIn("[display] ; display override\n", ov)
        self.assertIn("[audio] ; audio section\ndriver/enable_input=true\n", ov)
        self.assertIn('config/project_settings_override=""\n', ov)
        self.assertNotIn("user://engine_override.cfg", ov)
        pg = (self.capture / "project.godot").read_text(encoding="utf-8")
        self.assertIn("[application] ; app section\n", pg)
        self.assertIn('config/project_settings_override=""\n', pg)
        self.assertNotIn("user://engine_override.cfg", pg)
        self.assertEqual((self.repo / "out" / "clip.mp4").read_text(encoding="utf-8"), "1920x1080")
        self.assertEqual(list(self.work_tmp.iterdir()), [])

    def test_ffmpeg_failure_keeps_avi_and_cleans_tmp(self):
        env = dict(self.env, FAIL_FFMPEG="1")
        p = subprocess.run(["bash", str(self.repo / "scripts" / "make_video.sh"),
                            "--replay=replay.json", "--res=1280x720", "--duration=1",
                            "--intro=0", "--outro=0", "--no-audio", "--keep-avi",
                            "--out=out/clip.mp4"],
                           cwd=self.repo, env=env, capture_output=True, text=True, timeout=60)
        self.assertNotEqual(p.returncode, 0)
        self.assertIn("boom from fake ffmpeg", p.stderr)
        self.assertTrue((self.repo / "out" / "clip.avi").exists())
        self.assertEqual((self.repo / "out" / "clip.avi").read_text(encoding="utf-8"), "1280x720")
        self.assertFalse((self.repo / "out" / "clip.mp4").exists())
        self.assertEqual(list(self.work_tmp.iterdir()), [])

    def test_godot_failure_prints_log_and_cleans_tmp(self):
        env = dict(self.env, FAIL_GODOT="1")
        p = subprocess.run(["bash", str(self.repo / "scripts" / "make_video.sh"),
                            "--replay=replay.json", "--res=1280x720", "--duration=1",
                            "--out=out/clip.mp4"],
                           cwd=self.repo, env=env, capture_output=True, text=True, timeout=60)
        self.assertNotEqual(p.returncode, 0)
        self.assertIn("boom from fake godot", p.stderr)
        self.assertNotIn("nb_video.", p.stderr)
        self.assertEqual(list(self.work_tmp.iterdir()), [])


if __name__ == "__main__":
    unittest.main()
