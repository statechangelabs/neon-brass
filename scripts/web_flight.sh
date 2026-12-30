#!/usr/bin/env bash
# Take the website's flight again from the game as it is now (docs/web.md, "The flight"):
#   scripts/web_flight.sh                        everything
#   scripts/web_flight.sh --only=war,films       some of the steps, in this order: match cards war films first
#   BATTLE=raid,guns scripts/web_flight.sh --only=war,films     some of the battles
# match  plays the scripted match of web/flight/cards.json without a window and keeps its replay
# cards  photographs the game's screen at the moments cards.json names (scripts/web_shots.gd) and packs the pictures
# war    films the battles of web/flight/war.json and the empty places round them (scripts/web_war.gd)
# films  packs the films into web/statechange/flight/ (web/flight/films.mjs)
# first  photographs the flight's first view in Chrome, the picture shown until it is ready (web/flight/look.mjs)
# No step opens a window on a Mac (scripts/godot_offscreen.py). Work files stay in recordings/war/ (ignored): about
# a gigabyte for each battle. Needs Godot, Node 22+, Chrome, ffmpeg with SVT-AV1 and x265, avifenc and cwebp.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"; WORK="$ROOT/recordings/war"; ONLY="match,cards,war,films,first"
for a in "$@"; do case "$a" in --only=*) ONLY="${a#*=}" ;; -h|--help) sed -n '2,13p' "$0"; exit 0 ;; *) echo "web_flight: unknown option $a" >&2; exit 2 ;; esac; done
mkdir -p "$WORK"
step() { [[ ",$ONLY," == *",$1,"* ]]; }
say() { node -p "const p = require('$ROOT/web/flight/$1.json'); $2"; }
gd() { scripts/godot_offscreen.py --audio-driver Dummy --path game "$@" 2>&1 | grep -vE '^(Godot|Metal|Vulkan|$)|Embedded window' || true; }
film() { scripts/godot_offscreen.py --fixed-fps 30 --audio-driver Dummy --path game -s "$ROOT/scripts/web_war.gd" -- --look=foundry "--war=$ROOT/web/flight/war.json" "--battle=$1" "--out=$WORK/$1" "${@:2}" 2>&1 | grep -E '^web_war|SCRIPT ERROR' || true; }

if step match; then
	args="$(say cards "Object.entries(p.match).map(([k, v]) => '--' + k + '=' + v).join(' ')")"
	# shellcheck disable=SC2086
	godot --headless --path game -s res://runner/cli_main.gd -- --match=default $args "--replay-out=$WORK/match.replay.json" "--trace=$ROOT/traces/flight/match.jsonl" 2>/dev/null | grep '^{' | tail -1 | cut -c1-120
fi
if step cards; then # at twice the size of the window: the game's lettering stays sharp when a part is held closer
	gd --resolution 3200x1800 -s "$ROOT/scripts/web_shots.gd" -- --look=foundry "--out=$WORK/cards" "--plan=$ROOT/web/flight/cards.json" "--replay=$WORK/match.replay.json"
	node web/flight/cards.mjs "$WORK/cards"
fi
battles="${BATTLE:-$(say war "p.battles.map((b) => b.name).join()")}"
if step war; then
	film city --plate
	for b in ${battles//,/ }; do rm -f "$WORK/$b"/[ch]_*; film "$b" --plate; film "$b"; done
fi
if step films; then node web/flight/films.mjs "$WORK" "--only=$battles"; fi
if step first; then node web/flight/look.mjs --first; fi
