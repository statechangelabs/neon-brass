#!/bin/bash
# Draws one concept picture with two image models, for a choice between them:
#   art/concept.sh <name> [reference picture [gpt|gemini]]     reads docs/concept/look3/prompts/<name>.txt and writes
#                                                  docs/concept/look3/<name>_gpt.jpg and <name>_gemini.jpg
# GPT's model is reached through Codex, Google's Nano Banana through agy; neither says which version answered.
main() {      # read as a whole before it runs, so that an edit does not reach a run under way
cd "$(dirname "$0")/.."; n=$1; ref=$2; W="$PWD/${ART_WORK:-.graveyard/art}/concept/$n"; mkdir -p "$W/gpt" "$W/gemini"
words=$(cat "docs/concept/look3/prompts/$n.txt")
gpt() { local a=(); [ -n "$ref" ] && a=(-i "$ref")
  printf '%s\n\n%s\n' "Use your built-in image generation tool once, at the largest size it offers${ref:+, with the attached picture as its reference}. Pass on the whole description below word for word. Then copy the result into the current folder as picture.png and answer with its pixel size." "$words" |
    codex exec -s workspace-write --skip-git-repo-check --ephemeral -C "$W/gpt" "${a[@]}" -o "$W/gpt/last.txt" - > "$W/gpt/run.log" 2>&1
  magick "$W/gpt/picture.png" -resize '1536x1536>' -quality 88 "docs/concept/look3/${n}_gpt.jpg" && echo "$n gpt: $(cat "$W/gpt/last.txt")"; }
gemini() { cd "$W/gemini"; [ -n "$ref" ] && magick "$OLDPWD/$ref" reference.png
  agy -p "Generate one image with your image generation tool and save it as picture.png in the current folder.${ref:+ Give the tool the file reference.png in this folder as the attached picture.} The tool may run in the background: do not end your turn until picture.png exists in this folder and you have checked its pixel size. Then answer in one line with that size. The description of the image, to be passed on word for word: $words" --mode accept-edits --settings '{"permissions":{"allow":["command(cp)","command(ls)","command(sips)","command(file)","command(sleep)"]}}' --add-dir "$PWD" --print-timeout 8m --output-format text > run.log 2>&1
  cd "$OLDPWD"; magick "$W/gemini/picture.png" -resize '1536x1536>' -quality 88 "docs/concept/look3/${n}_gemini.jpg" && echo "$n gemini: $(tail -1 "$W/gemini/run.log")"; }
case "$3" in gpt) gpt ;; gemini) gemini ;; *) gpt & gemini & wait ;; esac
}
main "$@"; exit
