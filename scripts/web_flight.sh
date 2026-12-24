#!/usr/bin/env bash
# Take the website's flight again from the game as it is now (docs/web.md, "The flight"):
#   scripts/web_flight.sh                       everything that needs no model
#   scripts/web_flight.sh --only=shots,pack     some of the steps, in this order: match shots bake pack first
#   scripts/web_flight.sh --only=live           the two cards with a model: plays a real match of about eight
#                                               minutes with the local model web/flight/live.json names, then
#                                               name the pictures to use under "live" in web/flight/plan.json
# match  plays the scripted match of web/flight/plan.json without a window and keeps its replay
# shots  photographs the game's screen at the plan's moments (scripts/web_shots.gd)
# bake   photographs the city and every unit, and copies the city's shape (scripts/web_bake.gd)
# pack   writes web/site/flight/ and web/site/img/screen-* (web/flight/pack.mjs)
# first  photographs the flight's first view in Chrome, the picture shown until it is ready (web/flight/look.mjs)
# BAKE=near (or far,sides,mesh,units) does a part of the bake. A bake goes on where the last one was cut
# short; to take the city anew, empty recordings/flight/bake first.
# No step opens a window on a Mac (scripts/godot_offscreen.py). Work files stay in recordings/flight/ (ignored).
# Needs Godot, Node 22+, Chrome, avifenc and cwebp.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"; WORK="$ROOT/recordings/flight"; ONLY="match,shots,bake,pack,first"
for a in "$@"; do case "$a" in --only=*) ONLY="${a#*=}" ;; -h|--help) sed -n '2,19p' "$0"; exit 0 ;; *) echo "web_flight: unknown option $a" >&2; exit 2 ;; esac; done
mkdir -p "$WORK"
# The lights of the day: the game's own file once it has one, until then the numbers for today's art.
LIGHTS="$ROOT/game/data/light.json"; [ -f "$LIGHTS" ] || LIGHTS="$ROOT/web/flight/light.json"
step() { [[ ",$ONLY," == *",$1,"* ]]; }
plan() { node -p "const p = require('$ROOT/web/flight/plan.json'); $1"; }
gd() { scripts/godot_offscreen.py --audio-driver Dummy --path game "$@" 2>&1 | grep -vE '^(Godot|Metal|Vulkan|$)|Embedded window' || true; }

if step match; then
	args="$(plan "Object.entries(p.match).map(([k, v]) => '--' + k + '=' + v).join(' ')")"
	# shellcheck disable=SC2086
	godot --headless --path game -s res://runner/cli_main.gd -- --match=default $args "--replay-out=$WORK/match.replay.json" "--trace=$ROOT/traces/flight/match.jsonl" 2>/dev/null | grep '^{' | tail -1 | cut -c1-120
fi
# The screens at twice the size of the window: the game's lettering stays sharp when a part is held closer.
if step live; then gd --resolution 3200x1800 -s "$ROOT/scripts/web_shots.gd" -- "--out=$WORK/shots/live" "--live=$ROOT/web/flight/live.json" "--lights=$LIGHTS"; fi
if step shots; then gd --resolution 3200x1800 -s "$ROOT/scripts/web_shots.gd" -- "--out=$WORK/shots" "--plan=$ROOT/web/flight/plan.json" "--lights=$LIGHTS" "--replay=$WORK/match.replay.json"; fi
if step bake; then
	gd -s "$ROOT/scripts/web_bake.gd" -- "--out=$WORK/bake" "--replay=$WORK/match.replay.json" "--tick=$(plan p.bake.tick)" "--tracks=$(plan p.bake.tracks)" "--only=${BAKE:-near,far,sides,mesh,units}"
fi
if step pack; then
	[ -d web/flight/node_modules ] || (cd web/flight && npm install --silent)
	node web/flight/pack.mjs "$WORK/bake" "$WORK/shots"
fi
if step first; then node web/flight/look.mjs --first; fi
