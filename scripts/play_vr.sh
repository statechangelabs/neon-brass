#!/usr/bin/env bash
# Open Neon Brass in the headset (PC OpenXR / SteamVR). Start SteamVR first.
# Options go after it as in scripts/play.sh, e.g.:
#   scripts/play_vr.sh --spectate --p0=scripted --p1=scripted
#   scripts/play_vr.sh --replay=recordings/x.replay.json
#   scripts/play_vr.sh --as-headset --screenshot=shot.png   # made-up headset, no runtime needed
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GODOT="${GODOT:-godot}"
command -v "$GODOT" >/dev/null || { echo "play_vr: godot not found (install Godot 4.7 or set GODOT=...)" >&2; exit 1; }
"$GODOT" --headless --path "$ROOT/game" --import >/dev/null 2>&1 || true
exec "$GODOT" --path "$ROOT/game" --xr-mode on -- --vr-observer "$@"
