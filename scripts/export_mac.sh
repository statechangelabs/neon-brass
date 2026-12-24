#!/usr/bin/env bash
# Build a double-clickable macOS app: export/Neon Brass.app (universal, ad-hoc signed).
#   scripts/export_mac.sh
# Needs Godot 4.7 and its export templates (Editor > Manage Export Templates, or
# ~/Library/Application Support/Godot/export_templates/<version>/macos.zip).
# The app is for this machine: it is not notarized, so a copy sent to another Mac is
# blocked by Gatekeeper until its quarantine flag is removed.
# Env: GODOT (default "godot").
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GODOT="${GODOT:-godot}"
command -v "$GODOT" >/dev/null || { echo "export: godot not found (install Godot 4.7 or set GODOT=...)" >&2; exit 1; }
OUT="$ROOT/export/Neon Brass.app"
mkdir -p "$ROOT/export"
"$GODOT" --headless --path "$ROOT/game" --import >/dev/null 2>&1 || true
"$GODOT" --headless --path "$ROOT/game" --export-release "macOS" "$OUT"
[ -x "$OUT/Contents/MacOS/Neon Brass" ] || { echo "export: no app at $OUT" >&2; exit 1; }
# State Change Circuit opens the installed game by this file (docs/circuit.md). It changes the app, so sign it again.
python3 "$ROOT/scripts/circuit_installed.py" "$OUT"
codesign --force --deep --sign - "$OUT" 2>/dev/null
echo "$OUT"
