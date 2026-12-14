#!/usr/bin/env bash
# Record the landing page's clips and posters from the game itself (#82; docs/web.md).
#
#   scripts/web_clips.sh --think-replay=<file>       # every clip
#   scripts/web_clips.sh --only=hero,fight           # some of them
#   scripts/web_clips.sh --only=mine --sheet         # also a contact sheet of the loop, to check a framing
#   scripts/web_clips.sh --only=online               # the Play Online scene; starts a local match server
#
# Each clip is a stretch of one replay, rendered by scripts/make_video.sh (Godot Movie Maker,
# fixed camera, no HUD unless the table says so, no audio), then:
#   1. the first LEAD seconds are cut (the camera's zoom settles during them);
#   2. the last FADE second is cross-faded into the first, so the loop has no seam, and the
#      loop is turned to start at the table's tick (MID seconds in), so its first frame, the
#      poster, shows that moment;
#   3. it is encoded twice with H.264: 1280x720 for desktops, and a 720x720 square cut for
#      phones (the phone layout shows a squarish picture, so a 16:9 frame would waste most of
#      its pixels), with the moov atom first so playback starts before the download ends;
#   4. its first frame becomes the posters: WebP at 1600 and 960 px wide, and 720x720.
# Outputs: web/site/video/<name>-{1280x720,720x720}.mp4 and web/site/img/<name>-poster-{1600,960,720}.webp.
#
# A "menu" row records a page of the game's menus instead of a replay: scripts/web_clips_menu.gd opens it under
# Movie Maker (online: the Play Online page after CREATE MATCH, showing a match code). It needs a match server:
# --online-server=<ws url>, or else this starts one on this machine with scripts/online_server.sh (Node 20+,
# wrangler via npx; nothing is deployed) and stops it at the end. The code on the clip is a fresh one each time,
# and the page's online kicker shows it, so this prints it.
#
# Replays: "s7" is the scripted match the stills of #66 came from (seed 7, normal Hackers vs hard
# Suits, district_one, ruleset v1), played headless here. "think" is the recorded match of
# Claude Sonnet 5.5 vs DeepSeek V4 Pro (batch openrouter_vs_deepseek of 2026-12-08, seed 6,
# sonnet55_or_vs_dsv4pro__hs__s6.replay.json with its .thinking.jsonl sidecar unzipped beside it).
# It is not in the repository, so pass it with --think-replay; without it the think clip is skipped.
# Env: GODOT (default godot); needs ffmpeg and cwebp.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$ROOT/recordings/landing"
SITE="$ROOT/web/site"
ONLY=""; THINK=""; SHEET=0; OSRV=""
LEAD=4      # seconds cut from the start while the camera settles
SECS=6      # length of each loop
FADE=1      # seconds of cross-fade that close the loop
MID=3       # where in the recording the loop (and its poster) starts
FPS=30

for a in "$@"; do
	case "$a" in
		--only=*) ONLY="${a#*=}" ;;
		--think-replay=*) THINK="${a#*=}" ;;
		--online-server=*) OSRV="${a#*=}" ;;
		--sheet) SHEET=1 ;;
		-h|--help) sed -n '2,32p' "$0"; exit 0 ;;
		*) echo "web_clips: unknown option $a (see --help)" >&2; exit 2 ;;
	esac
done
command -v ffmpeg >/dev/null || { echo "web_clips: ffmpeg not found" >&2; exit 1; }
command -v cwebp >/dev/null || { echo "web_clips: cwebp not found" >&2; exit 1; }
mkdir -p "$WORK" "$SITE/video" "$SITE/img"

# name    replay  tick   camera(x,y,dist)  speed  hud        phone_x  crf
#   tick:    the moment of the poster and of the loop's first frame (20 ticks a second). The
#            recording runs from MID s of play before it to SECS - MID + FADE s after it. The
#            HUD on the page shows that tick's clock, brass and population, from the match trace.
#   camera:  the tile the fixed camera looks at, and its distance (movie mode's --cam=x,y,dist)
#   phone_x: left edge of the 900x900 square cut from the 1600x900 frame for phones
#   crf:     x264 quality of the desktop encode (higher is smaller); the phone encode uses crf + 1.
#            The two fights are busier, so they get a higher one to stay near 1 MB.
# A menu row has no replay, tick or speed: its camera is "t,shift" (where the backdrop's drift holds, in seconds,
# and how far right of centre the page is drawn, in pixels; web_clips_menu.gd) and its hud is the menu page.
CLIPS="
hero      s7      4340   14,19.5,19        1.5    none       560      29
city      s7      220    14.5,15,27        2      none       300      27
hackers   s7      4800   10.5,11,18        2      none       300      27
suits     s7      2560   51.5,53,18        2      none       500      27
mine      s7      560    4,12,14           2      none       560      27
build     s7      960    11.5,10.5,17      4      none       560      27
army      s7      2680   10.5,15,20        1.5    none       525      27
fight     s7      5600   39,37,22          1.5    none       520      29
think     think   4490   30,33,24          1      cinematic  700      27
online    menu    -      0,260             1      online-create  610 27
"

wanted() { [ -z "$ONLY" ] || [[ ",$ONLY," == *",$1,"* ]]; }

# The scripted match: deterministic, so playing it again gives the same replay. Only if a row needs it.
S7="$WORK/s7.replay.json"
NEED_S7=0
for n in hero city hackers suits mine build army fight; do wanted "$n" && NEED_S7=1; done
if [ "$NEED_S7" = 1 ] && [ ! -f "$S7" ]; then
	echo "web_clips: playing the seed 7 scripted match headless..." >&2
	"${GODOT:-godot}" --headless --path "$ROOT/game" -s res://runner/cli_main.gd -- --match=default --seed=7 \
		--p0=scripted:normal --p1=scripted:hard --f0=hackers --f1=suits \
		"--replay-out=$S7" "--trace=$ROOT/traces/landing/s7.jsonl" > "$WORK/s7.log" 2>&1
	[ -f "$S7" ] || { tail -20 "$WORK/s7.log" >&2; echo "web_clips: the match wrote no replay" >&2; exit 1; }
fi

# A match server for the menu rows: the one given, or a local one for as long as this runs.
SRV_PID=""
stop_server() { [ -z "$SRV_PID" ] || kill "$SRV_PID" 2>/dev/null || true; }
trap stop_server EXIT
need_server() {
	[ -z "$OSRV" ] || return 0
	local port=8798
	echo "web_clips: starting a local match server on port $port (scripts/online_server.sh)..." >&2
	"$ROOT/scripts/online_server.sh" "$port" > "$WORK/online_server.log" 2>&1 &
	SRV_PID=$!
	for _ in $(seq 1 90); do
		if curl -fsS "http://127.0.0.1:$port/v1/status" > /dev/null 2>&1; then
			OSRV="ws://127.0.0.1:$port"
			return 0
		fi
		sleep 1
	done
	tail -20 "$WORK/online_server.log" >&2
	echo "web_clips: the local match server did not answer" >&2
	exit 1
}

# One line at a time, so ffmpeg and Godot cannot read the table from stdin.
OLDIFS="$IFS"; IFS=$'\n'; ROWS=($CLIPS); IFS="$OLDIFS"
for ROW in "${ROWS[@]}"; do
	read -r NAME REPLAY TICK CAM SPEED HUD PX CRF <<< "$ROW"
	[ -n "${NAME:-}" ] || continue
	wanted "$NAME" || continue
	case "$REPLAY" in
		s7) R="$S7" ;;
		think)
			if [ -z "$THINK" ]; then echo "web_clips: skipping $NAME (no --think-replay)" >&2; continue; fi
			R="$THINK" ;;
		menu) R="" ;;
	esac
	DUR=$((LEAD + SECS + FADE))
	RAW="$WORK/$NAME.raw.mp4"
	if [ "$REPLAY" = menu ]; then
		# Record LEAD + SECS + FADE seconds (and one spare) of the menu page from its first frame.
		need_server
		echo "web_clips: $NAME: menu page $HUD, backdrop and shift $CAM, server $OSRV" >&2
		AVI="$WORK/$NAME.raw.avi"
		"${GODOT:-godot}" --path "$ROOT/game" --write-movie "$AVI" --fixed-fps "$FPS" --quit-after "$(((DUR + 10) * FPS))" \
			-s "$ROOT/scripts/web_clips_menu.gd" -- "--menu-page=$HUD" "--menu-secs=$((DUR + 1))" "--menu-fps=$FPS" \
			"--menu-t=${CAM%,*}" "--menu-shift=${CAM#*,}" "--online-server=$OSRV" > "$WORK/$NAME.godot.log" 2>&1 < /dev/null || true
		INFO="$(grep -o '{"menu_clip".*' "$WORK/$NAME.godot.log" | tail -1 || true)"
		[ -n "$INFO" ] && [ -s "$AVI" ] || { tail -20 "$WORK/$NAME.godot.log" >&2; echo "web_clips: $NAME: the menu recording failed" >&2; exit 1; }
		ffmpeg -nostdin -v error -y -i "$AVI" -an -vf format=yuv420p -c:v libx264 -preset medium -crf 10 -r "$FPS" "$RAW"
		rm -f "$AVI"
		CODE="$(sed -n 's/.*"code":"\([A-Z0-9]*\)".*/\1/p' <<< "$INFO")"
		[ -z "$CODE" ] || echo "web_clips: $NAME shows the code $CODE: put it in the online card's kicker in index.html" >&2
	else
		# Record LEAD + SECS + FADE seconds of play, starting LEAD + MID seconds before the tick.
		START=$(awk -v t="$TICK" -v l="$((LEAD + MID))" -v s="$SPEED" 'BEGIN { printf "%d", t - l * s * 20 }')
		echo "web_clips: $NAME: tick $TICK, cam $CAM, ${SPEED}x" >&2
		"$ROOT/scripts/make_video.sh" "--replay=$R" "--start=$START" "--cam=$CAM" "--speed=$SPEED" \
			"--duration=$DUR" "--hud=$HUD" --intro=0 --outro=0 --res=1600x900 --crf=10 --no-audio \
			"--out=$RAW" > /dev/null < /dev/null
	fi

	# The loop, from the recording's frames [LEAD, LEAD + SECS + FADE): the last FADE s (tail)
	# fades into the first FADE s (head), which closes the loop; turned to start MID s in:
	#   play[MID, SECS) + fade(tail -> head) + play[FADE, MID)
	a=$((LEAD * FPS)); f=$((FADE * FPS)); m=$((MID * FPS)); n=$((SECS * FPS))
	LOOP="$WORK/$NAME.loop.mp4"
	ffmpeg -nostdin -v error -y -i "$RAW" -filter_complex "
		[0:v]trim=start_frame=$a:end_frame=$((a + n + f)),setpts=PTS-STARTPTS,split=4[p][q][r][s];
		[p]trim=start_frame=0:end_frame=$f,setpts=PTS-STARTPTS[head];
		[q]trim=start_frame=$f:end_frame=$m,setpts=PTS-STARTPTS[early];
		[r]trim=start_frame=$m:end_frame=$n,setpts=PTS-STARTPTS[late];
		[s]trim=start_frame=$n:end_frame=$((n + f)),setpts=PTS-STARTPTS[tail];
		[tail][head]xfade=transition=fade:duration=$FADE:offset=0[seam];
		[late][seam][early]concat=n=3:v=1:a=0,format=yuv420p[out]" \
		-map "[out]" -c:v libx264 -preset veryfast -crf 8 -r "$FPS" "$LOOP"

	X264=(-c:v libx264 -preset veryslow -profile:v high -pix_fmt yuv420p -r "$FPS" -an -movflags +faststart)
	ffmpeg -nostdin -v error -y -i "$LOOP" -vf "scale=1280:720:flags=lanczos" "${X264[@]}" -crf "$CRF" "$SITE/video/$NAME-1280x720.mp4"
	ffmpeg -nostdin -v error -y -i "$LOOP" -vf "crop=900:900:$PX:0,scale=720:720:flags=lanczos" "${X264[@]}" -crf "$((CRF + 1))" "$SITE/video/$NAME-720x720.mp4"

	# Posters: the loop's first frame, so nothing jumps when the clip starts.
	ffmpeg -nostdin -v error -y -i "$LOOP" -frames:v 1 "$WORK/$NAME.poster.png"
	ffmpeg -nostdin -v error -y -i "$WORK/$NAME.poster.png" -vf "crop=900:900:$PX:0,scale=720:720:flags=lanczos" "$WORK/$NAME.poster-sq.png"
	cwebp -quiet -q 72 -m 6 "$WORK/$NAME.poster.png" -o "$SITE/img/$NAME-poster-1600.webp"
	cwebp -quiet -q 72 -m 6 -resize 960 540 "$WORK/$NAME.poster.png" -o "$SITE/img/$NAME-poster-960.webp"
	cwebp -quiet -q 72 -m 6 "$WORK/$NAME.poster-sq.png" -o "$SITE/img/$NAME-poster-720.webp"

	if [ "$SHEET" = 1 ]; then
		ffmpeg -nostdin -v error -y -i "$LOOP" -vf "select='not(mod(n\,45))',scale=640:-1,tile=4x1" -frames:v 1 "$WORK/$NAME.sheet.jpg"
		echo "web_clips: sheet $WORK/$NAME.sheet.jpg" >&2
	fi
	sz() { stat -f %z "$1" 2>/dev/null || stat -c %s "$1"; }
	echo "web_clips: $NAME -> $(( $(sz "$SITE/video/$NAME-1280x720.mp4") / 1024 )) KB desktop, $(( $(sz "$SITE/video/$NAME-720x720.mp4") / 1024 )) KB phone" >&2
done
