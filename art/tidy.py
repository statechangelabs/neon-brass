"""Writes art/set.json with one thing to a line, so that changes can be read."""
import json
import os

p = os.path.join(os.path.dirname(os.path.abspath(__file__)), "set.json")
s = json.load(open(p))
open(p, "w").write('{"items": [\n' + ",\n".join(json.dumps(i, ensure_ascii=False) for i in s["items"]) + "\n]}\n")
