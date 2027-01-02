#!/usr/bin/env bash
# Publish the website to https://neonbrass.statechange.ai by hand (docs/web.md, "Publishing").
#   scripts/web_publish.sh            shows what it would do and to which address; sends nothing
#   scripts/web_publish.sh --draft    a preview at an address of its own; the live site stays as it is
#   scripts/web_publish.sh --live     the live site; only from a clean checkout of main as it is on GitHub
#   scripts/web_publish.sh --check[=<address>]   asks that address (the live one) whether it serves what is staged here
# Both publishing forms end with that check. Nothing publishes the site by itself. Needs Node and one sign-in to Netlify on this machine:
# npx netlify-cli@27.33.0 login. The site's id below is an address, not a secret.
set -euo pipefail
cd "$(dirname "$0")/.."
SITE=3bb810ea-58b8-47ce-be98-f1140896d8db   # Netlify site "neonbrass"
LIVE=https://neonbrass.statechange.ai
MODE=dry
for a in "$@"; do case "$a" in
	--check) MODE=check; TO="$LIVE" ;; --check=*) MODE=check; TO="${a#*=}" ;;
	--dry-run) MODE=dry ;; --draft) MODE=draft ;; --live) MODE=live ;;
	-h|--help) sed -n '2,10p' "$0"; exit 0 ;;
	*) echo "web_publish: unknown option $a" >&2; exit 2 ;;
esac; done

at="$(git rev-parse --short HEAD) on $(git rev-parse --abbrev-ref HEAD)"
dirty="$(git status --porcelain -- web/statechange scripts/web_pages.py docs/get-started.md CREDITS.md netlify.toml)"
python3 scripts/web_films.py || echo "web_publish: without a film the flight goes over the first picture of its battle" >&2
out=web/.publish; rm -rf "$out"; cp -R web/statechange "$out"; python3 scripts/web_pages.py "$out"    # and /get-started and /credits
files="$(find "$out" -type f | wc -l | tr -d ' ')"; size="$(du -sh "$out" | cut -f1)"
echo "web_publish: $files files, $size, commit $at${dirty:+, with changes that are not committed}"

if [[ "$MODE" == draft || "$MODE" == live ]]; then python3 scripts/web_films.py || { echo "web_publish: films are missing" >&2; exit 1; }; fi
if [[ "$MODE" == live ]]; then
	git fetch -q origin main
	[[ -z "$dirty" ]] || { echo "web_publish: commit or undo your changes first; the live site shows what is on main" >&2; exit 1; }
	[[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]] || { echo "web_publish: this checkout is not main as it is on GitHub; the live site shows only that" >&2; exit 1; }
fi
# Every page and script as staged, the downloads leading to the newest release, films in byte ranges (iPhones ask so). Of a film
# only the first 64 KB and the length: every byte the site sends costs credits.
check() {
	local to="${1%/}" bad=0 f path part size
	for f in index.html get-started.html credits.html style.css main.js flight.js flight/war.json; do
		path="${f%.html}"; [[ "$f" == index.html ]] && path=""
		cmp -s <(curl -fsSL "$to/$path") "$out/$f" || { echo "web_publish: $to/$path is not what is staged here" >&2; bad=1; }
	done
	for f in index.html get-started.html credits.html; do
		grep -Fq '<a href="https://statechange.ai/privacy-policy">Privacy Policy</a>' "$out/$f" \
			|| { echo "web_publish: $f does not link to the central Privacy Policy" >&2; bad=1; }
		grep -Fq '<a href="https://statechange.ai/terms-of-service">Terms of Service</a>' "$out/$f" \
			|| { echo "web_publish: $f does not link to the central Terms of Service" >&2; bad=1; }
	done
	part="$(mktemp)"
	for f in "$out"/flight/*.mp4; do
		size="$(curl -fsSL -r 0-65535 -o "$part" -w '%header{content-range}' "$to/flight/${f##*/}")" || size=none
		[[ "${size##*/}" == "$(($(wc -c < "$f")))" ]] && cmp -s "$part" <(head -c 65536 "$f") || { echo "web_publish: $to/flight/${f##*/} is not the film that is staged here" >&2; bad=1; }
	done
	rm -f "$part"
	curl -fsS "$to/download/latest.json" | python3 -c 'import json, sys; m = json.load(sys.stdin); print("web_publish: downloads are version", m["version"], "of", m["published_at"][:10])' || bad=1
	# The buttons lead to the files themselves: Netlify answers a request for a part of /download/* with a part of its own
	# redirect's text, which a download manager takes for the file (seen December 24).
	for f in mac windows linux; do
		link="$(curl -fsSL "$to/" | grep -o "data-os=\"$f\" href=\"[^\"]*" | sed 's/.*href="//')"; [[ "$link" == /* ]] && link="$to$link"
		[[ "$(curl -s -o /dev/null -w '%{http_code} %{content_type}' -L -r 0-99 "$link")" == "206 application/"* ]] || { echo "web_publish: the button for $f does not lead to a file: $link" >&2; bad=1; }
	done
	[[ "$bad" == 0 ]] && echo "web_publish: $to serves what is staged here"
	return "$bad"
}
publish() { # prints the address of what was published
	npx --yes netlify-cli@27.33.0 deploy --no-build --json --site "$SITE" --dir "$out" "$@" | python3 -c 'import json, sys; print(json.load(sys.stdin)["deploy_url"])'
}
case "$MODE" in
	dry) echo "web_publish: dry run, nothing was sent. --draft would make a preview; --live would replace $LIVE" ;;
	draft) url="$(publish --message "draft $at")"; echo "web_publish: preview at $url"; check "$url" ;;
	live) publish --prod --message "main $at" > /dev/null; echo "web_publish: published to $LIVE"; check "$LIVE" ;;
	check) check "$TO" ;;
esac
