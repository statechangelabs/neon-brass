#!/bin/bash
# Draws the source picture of one or more things of the set with the GPT image model, through Codex:
#   art/picture.sh <id>...      reads art/style.md and art/set.json, writes art/sources/<id>.webp
set -e
cd "$(dirname "$0")/.."; W=${ART_WORK:-.graveyard/art}; mkdir -p "$W/pictures" art/sources
one() { local id=$1 d="$PWD/$W/pictures/$1"; mkdir -p "$d"
  { echo "Use your built-in image generation tool once, square, at the largest size it offers, with a transparent background. Pass on the whole description below word for word. Then copy the result into the current folder as picture.png, keeping its transparency, and answer with its pixel size."; echo
    python3 -c 'import json,sys; s=json.load(open("art/set.json")); print([i for i in s["items"] if i["id"]==sys.argv[1]][0]["prompt"])' "$id"; echo; cat art/style.md
  } | codex exec -s workspace-write --skip-git-repo-check --ephemeral -C "$d" -o "$d/last.txt" - > "$d/run.log" 2>&1
  cwebp -quiet -q 90 -alpha_q 100 "$d/picture.png" -o "art/sources/$id.webp"; echo "$id: $(cat "$d/last.txt")"; }
for id in "$@"; do one "$id" & done; wait
