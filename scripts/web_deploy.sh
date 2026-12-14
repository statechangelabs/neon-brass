#!/usr/bin/env bash
# Deploy the browser build (#8) to Cloudflare: upload index.wasm and index.pck to R2, then
# deploy web/ to the Pages project. Run scripts/web_bundle.sh first.
# Credentials: CLOUDFLARE_API_TOKEN and CLOUDFLARE_ACCOUNT_ID in the environment, or a prior
# `npx wrangler@4 login`. --branch=<name> picks where it goes: main is production, any other
# name a preview at <name>.neon-brass.pages.dev (default: the current git branch).
# The last line printed is "web_deploy: <url>". docs/web.md has the one-time setup.
set -euo pipefail
cd "$(dirname "$0")/.."

PROJECT=neon-brass
BUCKET=neon-brass-builds
branch="$(git rev-parse --abbrev-ref HEAD)"
commit="$(git rev-parse HEAD)"
for a in "$@"; do
	case "$a" in
		--branch=*) branch="${a#*=}" ;;
		--commit=*) commit="${a#*=}" ;;
		*) echo "web_deploy: unknown option $a" >&2; exit 2 ;;
	esac
done
if [[ ! -f web/generated/build.js || ! -d web/dist || ! -d web/r2 ]]; then
	echo "web_deploy: run scripts/web_bundle.sh first" >&2
	exit 1
fi

wr() { npx --yes wrangler@4 "$@" < /dev/null; }

# Create the bucket and the project on first use.
buckets="$(wr r2 bucket list)"
grep -qw "$BUCKET" <<< "$buckets" || wr r2 bucket create "$BUCKET"
projects="$(wr pages project list)"
grep -qw "$PROJECT" <<< "$projects" || wr pages project create "$PROJECT" --production-branch main

# Keys are content hashes, so re-uploading an unchanged file overwrites it with itself.
keys=()
while IFS= read -r k; do keys+=("$k"); done < <(cd web/r2 && find wasm pck -type f | sort)
for key in "${keys[@]}"; do
	wr r2 object put "$BUCKET/$key" --file "web/r2/$key" --remote
done

log="$(mktemp)"
(cd web && wr pages deploy --project-name "$PROJECT" --branch "$branch" \
	--commit-hash "$commit" --commit-dirty=true) 2>&1 | tee "$log"
url="$(grep -o 'https://[^ ]*\.pages\.dev' "$log" | tail -1 || true)"
rm -f "$log"
echo "web_deploy: ${url:-(no URL in wrangler output)}"
