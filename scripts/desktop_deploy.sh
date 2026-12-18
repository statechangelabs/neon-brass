#!/usr/bin/env bash
# Publish the desktop downloads (#67) that scripts/desktop_bundle.sh built in export/desktop/
# to the R2 bucket the site reads (web/functions/download/[[path]].js):
#   desktop/<version>/<file>          each package, under its versioned key (never moved)
#   desktop/<version>/manifest.json   the manifest of that version
#   desktop/<channel>.json            the channel's pointer: the same manifest, written last, so
#                                     all three platforms switch to the new version in one write
# --channel=latest is what /download/mac, /download/windows, /download/linux and
# /download/latest.json serve; --channel=preview (the default) is /download/preview/<platform>
# and /download/preview.json, for checking a build before it is released.
# --channel=latest never moves the pointer backwards: when the pointer already names a higher x.y.z version, the
# script stops before it uploads anything (#104). It keeps what the pointer held in export/desktop/previous.json
# (empty when there was none), and --restore=<that file> puts it back, which the desktop workflow does when a
# check after the publish fails.
# Credentials: CLOUDFLARE_API_TOKEN and CLOUDFLARE_ACCOUNT_ID in the environment, or a prior
# `npx wrangler@4 login`. docs/downloads.md has the rest.
set -euo pipefail
cd "$(dirname "$0")/.."

BUCKET=neon-brass-builds
channel=preview
restore=""
for a in "$@"; do
	case "$a" in
		--channel=*) channel="${a#*=}" ;;
		--restore=*) restore="${a#*=}" ;;
		*) echo "desktop_deploy: unknown option $a" >&2; exit 2 ;;
	esac
done
case "$channel" in
	latest|preview) ;;
	*) echo "desktop_deploy: --channel must be latest or preview" >&2; exit 2 ;;
esac
wr() { npx --yes wrangler@4 "$@" < /dev/null; }

# Put the latest pointer back to a file saved by an earlier run (empty file: there was no pointer).
if [[ -n "$restore" ]]; then
	[[ -f "$restore" ]] || { echo "desktop_deploy: no file $restore" >&2; exit 1; }
	if [[ -s "$restore" ]]; then
		wr r2 object put "$BUCKET/desktop/latest.json" --file "$restore" --content-type application/json --remote
		echo "desktop_deploy: latest restored to $(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["version"])' "$restore")"
	else
		wr r2 object delete "$BUCKET/desktop/latest.json" --remote
		echo "desktop_deploy: latest pointer removed (there was none before)"
	fi
	exit 0
fi

dir=export/desktop
[[ -f "$dir/manifest.json" ]] || { echo "desktop_deploy: run scripts/desktop_bundle.sh first" >&2; exit 1; }

# The manifest plus where each file is served; this is what /download/<channel>.json returns.
published="$(mktemp)"
python3 - "$dir/manifest.json" "$channel" > "$published" <<'EOF'
import json, sys, time
m = json.load(open(sys.argv[1]))
m["channel"] = sys.argv[2]
m["published_at"] = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
prefix = "/download/" if m["channel"] == "latest" else "/download/%s/" % m["channel"]
for platform, f in m["files"].items():
    f["key"] = "desktop/%s/%s" % (m["version"], f["name"])
    f["url"] = "/download/files/%s/%s" % (m["version"], f["name"])
    f["download"] = prefix + platform
print(json.dumps(m, indent=2))
EOF
version="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["version"])' "$published")"

wr r2 bucket list | grep -qw "$BUCKET" || wr r2 bucket create "$BUCKET"

# What the pointer holds now, and the monotonic rule: latest only ever moves forward.
previous="$dir/previous.json"
rm -f "$previous"
if out="$(wr r2 object get "$BUCKET/desktop/$channel.json" --file "$previous" --remote 2>&1)"; then
	:
elif grep -qiE 'does not exist|not found|NoSuchKey|10007' <<< "$out"; then
	: > "$previous"
else
	echo "$out" >&2
	echo "desktop_deploy: could not read the current $channel pointer; stopping so it cannot move backwards" >&2
	exit 1
fi
if [[ "$channel" == latest && -s "$previous" ]]; then
	current="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["version"])' "$previous")"
	order="$(python3 scripts/release_check.py compare "$version" "$current")"
	if [[ "$order" == -1 ]]; then
		echo "desktop_deploy: refusing to move latest backwards: $version is older than the published $current" >&2
		exit 1
	fi
	echo "desktop_deploy: latest is $current; publishing $version ($([[ "$order" == 0 ]] && echo same || echo newer))"
fi

uploads="$(python3 - "$published" <<'EOF'
import json, sys
for f in json.load(open(sys.argv[1]))["files"].values():
    # wrangler uploads at most 315 MB in one object; past that it needs an S3 client (rclone).
    if f["size"] > 300 * 1024 * 1024:
        sys.exit("desktop_deploy: %s is %d bytes, over wrangler's upload limit" % (f["name"], f["size"]))
    t = "application/gzip" if f["name"].endswith(".tar.gz") else "application/zip"
    print(f["name"] + "\t" + t)
EOF
)"
while IFS=$'\t' read -r name type; do
	echo "desktop_deploy: desktop/$version/$name"
	wr r2 object put "$BUCKET/desktop/$version/$name" --file "$dir/$name" --content-type "$type" --remote
done <<< "$uploads"
wr r2 object put "$BUCKET/desktop/$version/manifest.json" --file "$published" --content-type application/json --remote
wr r2 object put "$BUCKET/desktop/$channel.json" --file "$published" --content-type application/json --remote
cp "$published" "$dir/published.json"
rm -f "$published"
echo "desktop_deploy: $version is now the $channel channel"
