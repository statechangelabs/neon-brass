#!/usr/bin/env bash
# The hourly start of scripts/release.py on this Mac, by launchd (docs/own-releases.md).
#   scripts/release_schedule.sh on      every hour from now on, also after sleep; from a checkout of main kept for this alone
#   scripts/release_schedule.sh off     not any more
#   scripts/release_schedule.sh show    whether it is on, and what the last runs said
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
LABEL=xyz.neonbrass.release
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
HOME_DIR="${NB_RELEASE_HOME:-$ROOT/export/releases}"
case "${1:-}" in
	on)
		# `hourly` brings this checkout up to main by itself, so nobody may be working in it.
		[[ "$(git rev-parse --abbrev-ref HEAD)" == main ]] || { echo "release_schedule: this checkout is not on main; keep one for releases alone" >&2; exit 1; }
		[[ -z "$(git status --porcelain)" ]] || { echo "release_schedule: this checkout has changes; keep one for releases alone" >&2; exit 1; }
		[[ -f "$HOME_DIR/settings.json" ]] || { echo "release_schedule: no settings at $HOME_DIR/settings.json" >&2; exit 1; }
		python="$(command -v python3)"
		cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
	<key>Label</key><string>$LABEL</string>
	<key>ProgramArguments</key><array><string>$python</string><string>$ROOT/scripts/release.py</string><string>hourly</string></array>
	<key>EnvironmentVariables</key><dict>
		<key>PATH</key><string>/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
		<key>NB_RELEASE_HOME</key><string>$HOME_DIR</string>
	</dict>
	<key>StartCalendarInterval</key><dict><key>Minute</key><integer>40</integer></dict>
	<key>StandardOutPath</key><string>$HOME_DIR/schedule.log</string>
	<key>StandardErrorPath</key><string>$HOME_DIR/schedule.log</string>
</dict></plist>
PLIST
		plutil -lint -s "$PLIST"
		launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
		launchctl bootstrap "gui/$(id -u)" "$PLIST"
		echo "release_schedule: on, 40 minutes past every hour, from $ROOT"
		;;
	off)
		launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
		rm -f "$PLIST"
		echo "release_schedule: off"
		;;
	show)
		if launchctl print "gui/$(id -u)/$LABEL" >/dev/null 2>&1; then echo "on"; else echo "off"; fi
		python3 scripts/release.py status 2>/dev/null || true
		;;
	*) sed -n '2,5p' "$0" >&2; exit 2 ;;
esac
