#!/usr/bin/env bash
# Render a Neon Brass replay to MP4 (spec §7 / §13; docs/video.md).
#
#   scripts/make_video.sh                                   # new bot-vs-bot match (seed 7) -> mp4
#   scripts/make_video.sh --replay=recordings/x.replay.json --duration=0 --start=0   # whole match
#   scripts/make_video.sh --seed=11 --p0=scripted:hard --p1=scripted:normal --start=finale
#
# Pipeline: (optional) headless match via runner/cli_main.gd -> rendered replay playback in
# movie mode under Godot Movie Maker (--write-movie, fixed fps => deterministic frames, game
# audio included, captured natively at --res) -> ffmpeg (H.264 + AAC). Prints the output path.
#
# Options (all --key=value):
#   --replay=<file>      existing *.replay.json (thinking sidecar *.thinking.jsonl is used if present)
#   --seed= --p0= --p1= --f0= --f1= --map=   match to play when no --replay (default seed 7,
#                        scripted:normal vs scripted:hard, hackers vs suits, district_one)
#   --out=<file.mp4>     default recordings/videos/<name>.mp4
#   --res=WxH            output and native capture resolution (default 1280x720)
#   --fps=N              frame rate (default 30)
#   --speed=X            game speed during the clip (default 4)
#   --cam=follow|overview|x,y[,dist]   camera (default follow: auto-follows the action)
#   --start=auto|finale|<tick>   auto = just before the first fight (default);
#                        finale = clip ends on the match result
#   --duration=S         gameplay seconds (default 22; 0 = until the match ends)
#   --intro=S --outro=S  title / result card seconds (default 3 / 3; 0 disables)
#   --title=<text>       extra line on the intro card
#   --hud=cinematic|full|none   overlay (default cinematic: top bar, minimap, thinking panels)
#   --crf=N              x264 quality (default 20)  --no-audio   --keep-avi
# Env: GODOT (default "godot"). Needs ffmpeg, ffprobe and POSIX symlinks.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GODOT="${GODOT:-godot}"
REPLAY=""; SEED=7; P0="scripted:normal"; P1="scripted:hard"; F0="hackers"; F1="suits"; MAP=""
OUT=""; RES="1280x720"; FPS=30; SPEED=4; CAM="follow"; START="auto"; DURATION=22
INTRO=3; OUTRO=3; TITLE=""; HUD="cinematic"; CRF=20; AUDIO=1; KEEP=0

for a in "$@"; do
	case "$a" in
		--replay=*) REPLAY="${a#*=}" ;;
		--seed=*) SEED="${a#*=}" ;;
		--p0=*) P0="${a#*=}" ;;
		--p1=*) P1="${a#*=}" ;;
		--f0=*) F0="${a#*=}" ;;
		--f1=*) F1="${a#*=}" ;;
		--map=*) MAP="${a#*=}" ;;
		--out=*) OUT="${a#*=}" ;;
		--res=*) RES="${a#*=}" ;;
		--fps=*) FPS="${a#*=}" ;;
		--speed=*) SPEED="${a#*=}" ;;
		--cam=*) CAM="${a#*=}" ;;
		--start=*) START="${a#*=}" ;;
		--duration=*) DURATION="${a#*=}" ;;
		--intro=*) INTRO="${a#*=}" ;;
		--outro=*) OUTRO="${a#*=}" ;;
		--title=*) TITLE="${a#*=}" ;;
		--hud=*) HUD="${a#*=}" ;;
		--crf=*) CRF="${a#*=}" ;;
		--no-audio) AUDIO=0 ;;
		--keep-avi) KEEP=1 ;;
		-h|--help) sed -n '2,28p' "$0"; exit 0 ;;
		*) echo "make_video: unknown option $a (see --help)" >&2; exit 2 ;;
	esac
done

command -v "$GODOT" >/dev/null || { echo "make_video: godot not found (set GODOT=...)" >&2; exit 1; }
command -v ffmpeg >/dev/null || { echo "make_video: ffmpeg not found" >&2; exit 1; }
command -v ffprobe >/dev/null || { echo "make_video: ffprobe not found" >&2; exit 1; }
if [[ ! "$RES" =~ ^[1-9][0-9]*x[1-9][0-9]*$ ]]; then
	echo "make_video: --res expects WxH, got '$RES'" >&2; exit 2
fi
W="${RES%x*}"; H="${RES#*x}"
if [ $((W % 2)) -ne 0 ] || [ $((H % 2)) -ne 0 ]; then
	echo "make_video: --res dimensions must be even for yuv420p H.264, got '$RES'" >&2; exit 2
fi
mkdir -p "$ROOT/recordings/videos"
abspath() { case "$1" in /*) echo "$1" ;; *) echo "$ROOT/$1" ;; esac; }

# 1) a replay: given, or play a headless match now
if [ -z "$REPLAY" ]; then
	NAME="match_s${SEED}_$(date +%Y%m%d_%H%M%S)"
	REPLAY="$ROOT/recordings/videos/$NAME.replay.json"
	echo "make_video: playing headless match seed=$SEED $P0 ($F0) vs $P1 ($F1)..." >&2
	MARGS=(--match=default "--seed=$SEED" "--p0=$P0" "--p1=$P1" "--f0=$F0" "--f1=$F1"
		"--replay-out=$REPLAY" "--trace=$ROOT/traces/videos/$NAME.jsonl")
	[ -n "$MAP" ] && MARGS+=("--map=$MAP")
	SUMMARY="$("$GODOT" --headless --path "$ROOT/game" -s res://runner/cli_main.gd -- "${MARGS[@]}" 2>/dev/null | grep '^{' | tail -1 || true)"
	echo "make_video: $SUMMARY" >&2
	[ -f "$REPLAY" ] || { echo "make_video: headless match did not write $REPLAY" >&2; exit 1; }
else
	REPLAY="$(abspath "$REPLAY")"
	[ -f "$REPLAY" ] || { echo "make_video: no such replay $REPLAY" >&2; exit 1; }
fi
BASE="$(basename "$REPLAY" .replay.json)"
[ -n "$OUT" ] || OUT="$ROOT/recordings/videos/$BASE.mp4"
OUT="$(abspath "$OUT")"
mkdir -p "$(dirname "$OUT")"

# 2) capture with Godot Movie Maker (fixed fps; quits itself after the outro card)
TMP=""
cleanup() { [ -z "$TMP" ] || rm -rf "$TMP"; }
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
godot_log_tail() {
	if [ -s "$TMP/godot.log" ]; then
		echo "make_video: godot output:" >&2
		tail -30 "$TMP/godot.log" >&2 || true
	fi
}
TMP="$(mktemp -d "${TMPDIR:-/tmp}/nb_video.XXXXXX")"
AVI="$TMP/capture.avi"
# Movie Maker fixes its recording size at engine startup from the project's window-size
# override settings (not from --resolution). Use a temporary project root whose override.cfg
# sets that window size to --res, leaving game/ and normal launches untouched.
PROJ="$TMP/game"
mkdir -p "$PROJ"
# Git Bash without symlinks silently copies on `ln -s`; fail before duplicating game/.
: > "$TMP/symlink-target"
if ! ln -s "$TMP/symlink-target" "$TMP/symlink-probe" 2>/dev/null || [ ! -L "$TMP/symlink-probe" ]; then
	echo "make_video: POSIX symbolic links are required to build the capture project (on Windows use WSL or enable symlinks in Git Bash)" >&2
	exit 1
fi
rm -f "$TMP/symlink-probe" "$TMP/symlink-target"
for p in "$ROOT"/game/* "$ROOT"/game/.[!.]* "$ROOT"/game/..?*; do
	[ -e "$p" ] || continue
	name="${p##*/}"
	case "$name" in override.cfg|project.godot) continue ;; esac
	ln -s "$p" "$PROJ/$name"
done
# Copy project.godot with application/config/project_settings_override disabled, so the
# player's user://engine_override.cfg (docs/voice.md) loaded later by Godot cannot change
# the capture size; user:// settings/saves themselves are untouched.
awk '
	function is_header(line) {
		# Only a line starting with [ can be a section header; [name] may be followed by
		# whitespace and a ; comment (Godot accepts both).
		return line ~ /^[[:space:]]*\[[^]]*\][[:space:]]*(;.*)?$/
	}
	function section_name(line, s) {
		s = line
		sub(/^[[:space:]]*\[/, "", s)
		sub(/\].*$/, "", s)
		gsub(/^[[:space:]]+/, "", s)
		gsub(/[[:space:]]+$/, "", s)
		return s
	}
	BEGIN { sect = "" }
	is_header($0) { sect = section_name($0); print; next }
	sect == "application" && /^[[:space:]]*config\/project_settings_override[[:space:]]*=/ {
		print "config/project_settings_override=\"\""
		next
	}
	{ print }
' "$ROOT/game/project.godot" > "$PROJ/project.godot"
# Keep non-size entries from an existing game/override.cfg, replacing only the two window
# size keys (and neutralising an external override path if one was set there).
OVERRIDE_SRC="$ROOT/game/override.cfg"
[ -f "$OVERRIDE_SRC" ] || OVERRIDE_SRC="/dev/null"
awk -v w="$W" -v h="$H" '
	function is_header(line) {
		return line ~ /^[[:space:]]*\[[^]]*\][[:space:]]*(;.*)?$/
	}
	function section_name(line, s) {
		s = line
		sub(/^[[:space:]]*\[/, "", s)
		sub(/\].*$/, "", s)
		gsub(/^[[:space:]]+/, "", s)
		gsub(/[[:space:]]+$/, "", s)
		return s
	}
	function emit_missing() {
		if (in_display) {
			if (!seen_w) { print "window/size/window_width_override=" w; seen_w = 1 }
			if (!seen_h) { print "window/size/window_height_override=" h; seen_h = 1 }
		}
	}
	BEGIN { in_display = 0; seen_display = 0; seen_w = 0; seen_h = 0; sect = "" }
	is_header($0) {
		if (in_display) emit_missing()
		sect = section_name($0)
		in_display = (sect == "display")
		if (in_display) seen_display = 1
		print
		next
	}
	sect == "application" && /^[[:space:]]*config\/project_settings_override[[:space:]]*=/ {
		print "config/project_settings_override=\"\""
		next
	}
	in_display && /^[[:space:]]*window\/size\/window_width_override[[:space:]]*=/ {
		if (!seen_w) { print "window/size/window_width_override=" w; seen_w = 1 }
		next
	}
	in_display && /^[[:space:]]*window\/size\/window_height_override[[:space:]]*=/ {
		if (!seen_h) { print "window/size/window_height_override=" h; seen_h = 1 }
		next
	}
	{ print }
	END {
		if (in_display) emit_missing()
		if (!seen_display) {
			if (NR > 0) print ""
			print "[display]"
			print "window/size/window_width_override=" w
			print "window/size/window_height_override=" h
		}
	}
' "$OVERRIDE_SRC" > "$PROJ/override.cfg"
PLAY="$DURATION"; [ "$DURATION" = "0" ] && PLAY=1800
MAXF=$(awk -v f="$FPS" -v a="$INTRO" -v b="$OUTRO" -v p="$PLAY" 'BEGIN { printf "%d", f * (a + b + p + 8) }')
GARGS=(--replay="$REPLAY" --movie "--movie-cam=$CAM" "--movie-speed=$SPEED" "--movie-duration=$DURATION"
	"--movie-start=$START" "--intro=$INTRO" "--outro=$OUTRO" "--movie-hud=$HUD")
[ -n "$TITLE" ] && GARGS+=("--title=$TITLE")
echo "make_video: capturing $BASE at ${RES} (speed ${SPEED}x, cam $CAM, start $START, ${DURATION}s, ${FPS} fps)..." >&2
if ! "$GODOT" --path "$PROJ" --write-movie "$AVI" --fixed-fps "$FPS" --quit-after "$MAXF" -- "${GARGS[@]}" \
	> "$TMP/godot.log" 2>&1; then
	godot_log_tail
	echo "make_video: godot failed" >&2
	exit 1
fi
grep -E '^\{"movie' "$TMP/godot.log" >&2 || true
if [ ! -s "$AVI" ]; then
	godot_log_tail
	echo "make_video: no frames captured" >&2
	exit 1
fi
CAP="$(ffprobe -v error -select_streams v:0 -show_entries stream=width,height -of csv=s=x:p=0 "$AVI" 2>/dev/null || true)"
if [ "$CAP" != "${W}x${H}" ]; then
	godot_log_tail
	echo "make_video: captured $CAP, expected ${W}x${H}" >&2
	exit 1
fi
# Keep the raw capture before encoding: the AVI lives in $TMP, so --keep-avi must copy it
# out before ffmpeg can fail or be interrupted and the EXIT trap removes $TMP.
if [ "$KEEP" = "1" ]; then
	cp "$AVI" "${OUT%.mp4}.avi"
fi

# 3) encode
AOPT=(-c:a aac -b:a 160k)
[ "$AUDIO" = "1" ] || AOPT=(-an)
ffmpeg -v error -y -i "$AVI" -vf format=yuv420p \
	-c:v libx264 -preset medium -crf "$CRF" -r "$FPS" "${AOPT[@]}" -movflags +faststart "$OUT"
DUR="$(ffprobe -v error -show_entries format=duration -of default=nw=1:nk=1 "$OUT" 2>/dev/null || echo '?')"
echo "make_video: wrote $OUT (${DUR}s, ${RES} @ ${FPS} fps)" >&2
echo "$OUT"
