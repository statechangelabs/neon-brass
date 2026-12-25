#!/bin/bash
# Draws the source picture of one or more things of the set with the GPT image model, through Codex:
#   art/picture.sh --back <id>...   draws the same thing from behind, from its front picture: art/sources/<id>_back.webp
#   art/picture.sh --high <id>...   draws a figure as the game sees it, from the front and from behind:
#                                   art/sources/<id>_high.webp and <id>_highback.webp
#   art/picture.sh --plan <id>...   draws a building's roof straight from above and its front wall straight on:
#                                   art/sources/<id>_roof.webp and <id>_front.webp
#   art/picture.sh --views <id>...  draws an airship, then the same one straight from above and straight from the side:
#                                   art/sources/<id>.webp, <id>_top.webp and <id>_flank.webp
#   art/picture.sh <id>...      reads art/set.json and, for things, art/style.md, writes art/sources/<id>.webp
main() {      # read as a whole before it runs, so that an edit does not reach a run under way
set -e
cd "$(dirname "$0")/.."; W=${ART_WORK:-.graveyard/art}; mkdir -p "$W/pictures" art/sources
one() { local id=$1 d="$PWD/$W/pictures/$1"; mkdir -p "$d"
  local kind; kind=$(python3 -c 'import json,sys; print([i for i in json.load(open("art/set.json"))["items"] if i["id"]==sys.argv[1]][0]["kind"])' "$id")
  local bg="with a transparent background"; local shape=square; [ "$kind" = surface ] && bg="filled to its edges"; [ "$kind" = page ] && { bg="filled to its edges"; shape="in landscape format, three wide to two high"; }
  local like; like=$(python3 -c 'import json,sys; print([i for i in json.load(open("art/set.json"))["items"] if i["id"]==sys.argv[1]][0].get("like",""))' "$id")
  local ref=() also=""; [ -n "$like" ] && { ref=(-i "$PWD/$like"); also=" and with the attached picture as its reference"; }
  { echo "Use your built-in image generation tool once, $shape, at the largest size it offers, $bg$also. Pass on the whole description below word for word. Then copy the result into the current folder as picture.png, keeping its transparency, and answer with its pixel size."; echo
    [ -z "$like" ] || [[ "$kind" =~ ^(airship|page|part)$ ]] || { echo "The attached picture shows the side of the game to which this object belongs. The object has the same realism, the same density of detail, the same wear, materials and grit; where the picture has lime green, this object has cyan. Only the object described here is drawn, large, not the scene."; echo; }
    python3 -c 'import json,sys; s=json.load(open("art/set.json")); print([i for i in s["items"] if i["id"]==sys.argv[1]][0]["prompt"])' "$id"; echo; case "$kind" in surface|nature|airship|page|part) ;; *) cat art/style.md ;; esac
  } | codex exec -s workspace-write --skip-git-repo-check --ephemeral -C "$d" ${ref[@]+"${ref[@]}"} -o "$d/last.txt" - > "$d/run.log" 2>&1
  cwebp -quiet -q 90 -alpha_q 100 "$d/picture.png" -o "art/sources/$id.webp"; echo "$id: $(cat "$d/last.txt")"; }
back() { local id=$1 d="$PWD/$W/pictures/$1_back"; mkdir -p "$d"; magick "art/sources/$id.webp" "$d/front.png"
  { echo "Use your built-in image generation tool once, square, at the largest size it offers, with a transparent background and with the attached picture as its reference. Pass on the whole description below word for word. Then copy the result into the current folder as picture.png, keeping its transparency, and answer with its pixel size."; echo
    echo "The attached picture shows one object from the front. Draw the very same object seen exactly from behind: the camera has walked half way around it and stands as high, as far away and as tilted as before. Size, proportions, pose, materials, colors, wear and light are the same. What sat on the left of the object is now on the right of the picture. The back is worked out as carefully as the front, in the same materials and with a few of the same cyan lit parts. One object alone, whole in the picture, on a fully transparent background, with no shadow on the ground and no text."
  } | codex exec -s workspace-write --skip-git-repo-check --ephemeral -C "$d" -i "$d/front.png" -o "$d/last.txt" - > "$d/run.log" 2>&1
  cwebp -quiet -q 90 -alpha_q 100 "$d/picture.png" -o "art/sources/${id}_back.webp"; echo "$id from behind: $(cat "$d/last.txt")"; }

side() { local id=$1 what=$2 d="$PWD/$W/pictures/$1_$2" words; mkdir -p "$d"; magick "art/sources/$id.webp" "$d/ref.png"
  words=$(python3 -c 'import json,sys; print([i for i in json.load(open("art/set.json"))["items"] if i["id"]==sys.argv[1]][0].get(sys.argv[2],""))' "$id" "$what")
  { echo "Use your built-in image generation tool once, square, at the largest size it offers, with a transparent background and with the attached picture as its reference. Pass on the whole description below word for word. Then copy the result into the current folder as picture.png, keeping its transparency, and answer with its pixel size."; echo
    if [ "$what" = roof ]; then echo "The attached picture shows a building. Draw only its roof, as a plan: seen exactly straight down from above, like an architect's drawing made real, without any perspective. No wall can be seen. The outline is one exact rectangle whose four sides run parallel to the sides of the picture; the front edge of the building is at the bottom. The rectangle nearly fills the picture. Everything that lies on the roof is in the same place, in the same materials, colors and wear as in the attached picture, and is seen straight from above too."
    elif [ "$what" = top ]; then echo "The attached picture shows a flying warship. Draw the very same ship seen exactly straight down from above, like a plan made real, without any perspective. Its long axis lies exactly level, the bow points to the right of the picture, the stern to the left, and it nearly fills the picture from left to right. The hull lies symmetrically about that axis. Everything that stands on its back or sticks out of its sides is seen from straight above, in the same number, size, place, materials, colors and wear as in the attached picture: turrets with their barrels pointing to the bow, plates, painted fields, guns that stick out of both flanks, engines, fins."
    elif [ "$what" = flank ]; then echo "The attached picture shows a flying warship. Draw the very same ship seen exactly from its right side, level, without any perspective, like an elevation made real. Its long axis lies exactly level, the bow points to the right of the picture, the stern to the left, and it nearly fills the picture from left to right. Everything is seen in the same number, size, place, materials, colors and wear as in the attached picture: the turrets on its back with their barrels pointing to the bow, plates, the strips of cloth between them, the guns of this flank, what hangs under the belly, engines, fins."
    elif [ "$what" = high ] || [ "$what" = highback ]; then
      local from="from the front"; [ "$what" = highback ] && from="from behind"
      echo "The attached picture shows one figure. Draw the very same figure in the very same pose, seen $from by a camera high above that looks down at sixty degrees, as in a strategy game. The top of the head or helmet, the shoulders, the pack and the upper side of the arms are nearest to the camera and take most of the picture; the legs and boots are short below them. Size, proportions, materials, colors, wear and lit cyan parts are the same. The helmet, the shoulders and the pack are clear large shapes with strong light and dark, so that the figure can be told from others when it is only sixty pixels tall. The large cyan parts are as large as in the attached picture. One figure alone, whole in the picture."
    else echo "The attached picture shows a building. Draw only its front wall, seen exactly straight on at eye level, like an architect's elevation made real, without any perspective. No roof and no side wall can be seen; the wall ends at its upper edge in one straight level line. The outline is one exact rectangle whose sides run parallel to the sides of the picture; it nearly fills the picture from left to right and is transparent above and below. Doors, windows, lamps, pipes, brick and trim are in the same places, materials, colors and wear as in the attached picture."; fi
    [ -z "$words" ] || echo "$words"
    echo "Soft even studio light from all sides; nothing casts a shadow. Everything outside it is fully transparent. No ground, no text."
  } | codex exec -s workspace-write --skip-git-repo-check --ephemeral -C "$d" -i "$d/ref.png" -o "$d/last.txt" - > "$d/run.log" 2>&1
  cwebp -quiet -q 90 -alpha_q 100 "$d/picture.png" -o "art/sources/${id}_$what.webp"; echo "$id $what: $(cat "$d/last.txt")"; }
plan() { side "$1" roof & side "$1" front; wait; }
high() { side "$1" high & side "$1" highback; wait; }
views() { [ -f "art/sources/$1.webp" ] || one "$1"; side "$1" top & side "$1" flank; wait; }

do=one; [ "$1" = --back ] && { do=back; shift; }; [ "$1" = --plan ] && { do=plan; shift; }; [ "$1" = --views ] && { do=views; shift; }; [ "$1" = --high ] && { do=high; shift; }
for id in "$@"; do $do "$id" & done; wait
}
main "$@"; exit
