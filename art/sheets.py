"""Draws concept sheets with Google's image model through the agy program, a few at once: with ten it answers that it is over
capacity, and a picture takes some minutes.

    python3 art/sheets.py [--at-once=3] [--until=17:30] [--letters=ab] [<name or start of a name>...]

Reads docs/concept/look4/prompts.json, a list of {"name", "like", "prompt"}; "like" names the picture that goes along.
Every sheet is drawn once per letter and written to docs/concept/look4/<name>_<letter>.webp. What is there already is
left alone, so that a run which was stopped goes on where it was. No sheet begins after --until.
"""
import concurrent.futures as cf
import datetime
import json
import os
import shutil
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "docs/concept/look4")
WORK = os.path.join(ROOT, os.environ.get("ART_WORK", ".graveyard"), "look4")
ALLOW = json.dumps({"permissions": {"allow": ["command(cp)", "command(ls)", "command(sips)", "command(file)", "command(sleep)"]}})

EMPTY = []


def draw(item, letter, common, until):
    name = f"{item['name']}_{letter}"
    out = os.path.join(OUT, name + ".webp")
    if EMPTY or os.path.exists(out) or datetime.datetime.now().strftime("%H:%M") >= until:
        return f"{name} left"
    d = os.path.join(WORK, name)
    os.makedirs(d, exist_ok=True)
    along = ""
    if item.get("like"):
        shutil.copy(os.path.join(WORK, "ref", item["like"] + ".jpg"), os.path.join(d, "reference.jpg"))
        along = " Give the tool the file reference.jpg in this folder as the attached picture."
    other = "" if letter == "a" else " This is another design than the first one that comes to mind: other outline, other arrangement, same description."
    ask = ("Generate one image with your image generation tool, in landscape format, and save it as picture.png in the current folder." + along +
           " The tool may run in the background: do not end your turn until picture.png exists in this folder and you have checked its pixel size."
           " In the shell use only cp, ls, sips, file and sleep, one plain command at a time, without pipes, && or redirections; everything else is refused."
           " Then answer in one line with that size. The description of the image, to be passed on word for word: " +
           item["prompt"] + other + " " + common[item["kind"]])
    try:
        r = subprocess.run(["agy", "-p", ask, "--mode", "accept-edits", "--settings", ALLOW, "--add-dir", d, "--print-timeout", "14m",
                            "--output-format", "text"], cwd=d, capture_output=True, text=True, timeout=880)
        if "RESOURCE_EXHAUSTED" in r.stdout + r.stderr or "quota exhausted" in r.stdout:
            EMPTY.append(name)                      # nothing more is asked for until somebody starts this again
        said = (r.stdout.strip().splitlines() or r.stderr.strip().splitlines() or ["nothing said"])[-1][:120]
    except subprocess.TimeoutExpired:
        return f"{name} took too long"
    pics = [p for p in sorted(os.listdir(d)) if p.startswith("picture.")]
    if not pics:
        return f"{name} FAILED: {said}"
    subprocess.run(["magick", os.path.join(d, pics[0]), "-resize", "1400x1400>", "-quality", "80", out], check=True)
    return f"{name} drawn"


def main():
    opts = dict(a[2:].split("=", 1) for a in sys.argv[1:] if a.startswith("--"))
    names = [a for a in sys.argv[1:] if not a.startswith("--")]
    data = json.load(open(os.path.join(OUT, "prompts.json")))
    items = [i for i in data["sheets"] if not names or any(i["name"].startswith(n) for n in names)]
    jobs = [(i, c) for c in opts.get("letters", "ab") for i in items]
    with cf.ThreadPoolExecutor(int(opts.get("at-once", 3))) as pool:
        for f in cf.as_completed([pool.submit(draw, i, c, data["common"], opts.get("until", "24:00")) for i, c in jobs]):
            print(datetime.datetime.now().strftime("%H:%M:%S"), f.result(), flush=True)


if __name__ == "__main__":
    main()
