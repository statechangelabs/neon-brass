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
# Env: GODOT (default "godot").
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
TMP="$(mktemp -d "${TMPDIR:-/tmp}/nb_video.XXXXXX")"
AVI="$TMP/capture.avi"
# Movie Maker fixes its recording size at engine startup from the project's window-size
# override settings (not from --resolution). Use a temporary project root whose override.cfg
# sets that window size to --res, leaving game/ and normal launches untouched.
PROJ="$TMP/game"
mkdir -p "$PROJ"
for p in "$ROOT"/game/* "$ROOT"/game/.[!.]*; do
	[ -e "$p" ] || continue
	name="${p##*/}"
	[ "$name" = "override.cfg" ] && continue
	ln -s "$p" "$PROJ/$name"
done
printf '[display]\nwindow/size/window_width_override=%s\nwindow/size/window_height_override=%s\n' "$W" "$H" > "$PROJ/override.cfg"
PLAY="$DURATION"; [ "$DURATION" = "0" ] && PLAY=1800
MAXF=$(awk -v f="$FPS" -v a="$INTRO" -v b="$OUTRO" -v p="$PLAY" 'BEGIN { printf "%d", f * (a + b + p + 8) }')
GARGS=(--replay="$REPLAY" --movie "--movie-cam=$CAM" "--movie-speed=$SPEED" "--movie-duration=$DURATION"
	"--movie-start=$START" "--intro=$INTRO" "--outro=$OUTRO" "--movie-hud=$HUD")
[ -n "$TITLE" ] && GARGS+=("--title=$TITLE")
echo "make_video: capturing $BASE at ${RES} (speed ${SPEED}x, cam $CAM, start $START, ${DURATION}s, ${FPS} fps)..." >&2
"$GODOT" --path "$PROJ" --write-movie "$AVI" --fixed-fps "$FPS" --quit-after "$MAXF" -- "${GARGS[@]}" \
	> "$TMP/godot.log" 2>&1 || { tail -20 "$TMP/godot.log" >&2; echo "make_video: godot failed (log $TMP/godot.log)" >&2; exit 1; }
grep -E '^\{"movie' "$TMP/godot.log" >&2 || true
[ -s "$AVI" ] || { tail -20 "$TMP/godot.log" >&2; echo "make_video: no frames captured" >&2; exit 1; }
CAP="$(ffprobe -v error -select_streams v:0 -show_entries stream=width,height -of csv=s=x:p=0 "$AVI" 2>/dev/null || true)"
[ "$CAP" = "${W}x${H}" ] || { echo "make_video: captured $CAP, expected ${W}x${H}" >&2; exit 1; }

# 3) encode
AOPT=(-c:a aac -b:a 160k)
[ "$AUDIO" = "1" ] || AOPT=(-an)
ffmpeg -v error -y -i "$AVI" -vf format=yuv420p \
	-c:v libx264 -preset medium -crf "$CRF" -r "$FPS" "${AOPT[@]}" -movflags +faststart "$OUT"
if [ "$KEEP" = "1" ]; then
	cp "$AVI" "${OUT%.mp4}.avi"
fi
rm -rf "$TMP"
DUR="$(ffprobe -v error -show_entries format=duration -of default=nw=1:nk=1 "$OUT" 2>/dev/null || echo '?')"
echo "make_video: wrote $OUT (${DUR}s, ${RES} @ ${FPS} fps)" >&2
echo "$OUT"
