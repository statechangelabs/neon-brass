#!/usr/bin/env bash
# Turn Godot's web export (export/web/) into what Cloudflare serves (#8):
#   web/dist/               the static site for Pages (everything but the two big files)
#   web/r2/<key>            index.wasm (gzipped) and index.pck, named by content hash, for R2
#   web/generated/build.js  the R2 keys this deployment's function serves
# --export runs the Godot export first. docs/web.md explains the layout. Production serves the
# landing page instead (#66); scripts/web_deploy.sh --game deploys this bundle.
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ "${1:-}" == "--export" ]]; then
	godot --headless --path game --import
	mkdir -p export/web
	godot --headless --path game --export-release "Web" ../export/web/index.html
fi

src=export/web
for f in index.html index.js index.wasm index.pck; do
	[[ -f "$src/$f" ]] || { echo "web_bundle: $src/$f is missing; run with --export" >&2; exit 1; }
done

rm -rf web/dist web/r2 web/generated
mkdir -p web/dist web/r2/wasm web/r2/pck web/generated
# The WebMCP polyfill and local relay the game loads on request (#86, docs/webmcp.md): next to index.html, also in
# export/web/ so a plain local server has them.
rm -rf "$src/webmcp"
cp -R web/game/static/webmcp "$src/webmcp"
cp -R "$src/webmcp" web/dist/webmcp
for f in "$src"/*; do
	[[ -f "$f" ]] || continue
	case "$(basename "$f")" in
		index.wasm|index.pck) ;;
		*) cp "$f" web/dist/ ;;
	esac
done
cp web/game/_routes.json web/dist/

hash() { shasum -a 256 "$1" | cut -c1-16; }
wasm_key="wasm/$(hash "$src/index.wasm").wasm.gz"
pck_key="pck/$(hash "$src/index.pck").pck"
gzip -9 -n -c "$src/index.wasm" > "web/r2/$wasm_key"
cp "$src/index.pck" "web/r2/$pck_key"

cat > web/generated/build.js <<EOF
// Written by scripts/web_bundle.sh. Do not edit.
export const BUILD = {
	"index.wasm": { key: "$wasm_key", type: "application/wasm", encoding: "gzip" },
	"index.pck": { key: "$pck_key", type: "application/octet-stream" },
};
EOF

echo "web_bundle: web/dist $(du -sh web/dist | cut -f1); R2 objects:"
(cd web/r2 && find wasm pck -type f | while read -r k; do echo "  $k $(du -h "$k" | cut -f1)"; done)
