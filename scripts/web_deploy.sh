#!/usr/bin/env bash
# Deploy neonbrass.rakheja.xyz to Cloudflare Pages: the landing page in web/site/ (#66), the
# /get-started page that scripts/web_pages.py builds from docs/get-started.md, and the Pages
# Functions in web/functions/ (/download/*, the desktop downloads of #67). Nothing to build
# first. Everything is staged in web/.deploy/ and deployed from there.
#
# --game deploys the browser build (#8) instead, as production did before #66: run
# scripts/web_bundle.sh --export first. It uploads index.wasm and index.pck to R2 and adds the
# function that streams them (web/game/). CI never passes it.
#
# Credentials: CLOUDFLARE_API_TOKEN and CLOUDFLARE_ACCOUNT_ID in the environment, or a prior
# `npx wrangler@4 login`. --branch=<name> picks where it goes: main is production, any other
# name a preview at <name>.neon-brass.pages.dev (default: the current git branch).
# --dry-run stages web/.deploy/ and stops. The last line printed is "web_deploy: <url>".
# docs/web.md has the layout and the one-time setup.
set -euo pipefail
cd "$(dirname "$0")/.."

PROJECT=neon-brass
BUCKET=neon-brass-builds
branch="$(git rev-parse --abbrev-ref HEAD)"
commit="$(git rev-parse HEAD)"
game=0
dry=0
for a in "$@"; do
	case "$a" in
		--branch=*) branch="${a#*=}" ;;
		--commit=*) commit="${a#*=}" ;;
		--game) game=1 ;;
		--dry-run) dry=1 ;;
		*) echo "web_deploy: unknown option $a" >&2; exit 2 ;;
	esac
done

out=web/.deploy
rm -rf "$out"
mkdir -p "$out/functions"
cp web/wrangler.toml "$out/"
cp -R web/functions/. "$out/functions/"
if [[ "$game" == 1 ]]; then
	if [[ ! -f web/generated/build.js || ! -d web/dist || ! -d web/r2 ]]; then
		echo "web_deploy: --game needs scripts/web_bundle.sh --export first" >&2
		exit 1
	fi
	cp -R web/dist "$out/dist"
	cp -R web/generated "$out/generated"
	cp -R web/game/functions/. "$out/functions/"
else
	python3 scripts/web_films.py || echo "web_deploy: the flight goes out with still battles where a film is missing" >&2
	cp -R web/site "$out/dist"
	python3 scripts/web_pages.py "$out/dist"
fi
echo "web_deploy: staged $out ($(du -sh "$out/dist" | cut -f1) of static files; functions: $(cd "$out/functions" && find . -name '*.js' | sed 's|^\./||' | tr '\n' ' '))"
if [[ "$dry" == 1 ]]; then
	exit 0
fi

wr() { npx --yes wrangler@4 "$@" < /dev/null; }

# Create the project and the bucket (wrangler.toml binds it as BUILDS) on first use.
projects="$(wr pages project list)"
grep -qw "$PROJECT" <<< "$projects" || wr pages project create "$PROJECT" --production-branch main
buckets="$(wr r2 bucket list)"
grep -qw "$BUCKET" <<< "$buckets" || wr r2 bucket create "$BUCKET"

if [[ "$game" == 1 ]]; then
	# Keys are content hashes, so re-uploading an unchanged file overwrites it with itself.
	keys=()
	while IFS= read -r k; do keys+=("$k"); done < <(cd web/r2 && find wasm pck -type f | sort)
	for key in "${keys[@]}"; do
		wr r2 object put "$BUCKET/$key" --file "web/r2/$key" --remote
	done
fi

log="$(mktemp)"
(cd "$out" && wr pages deploy --project-name "$PROJECT" --branch "$branch" \
	--commit-hash "$commit" --commit-dirty=true) 2>&1 | tee "$log"
url="$(grep -o 'https://[^ ]*\.pages\.dev' "$log" | tail -1 || true)"
rm -f "$log"
echo "web_deploy: ${url:-(no URL in wrangler output)}"
