#!/usr/bin/env python3
"""Puts circuit.json into an exported Neon Brass.app, so that State Change Circuit can open the installed game.

    python3 scripts/circuit_installed.py "export/Neon Brass.app"      # after the export and before signing

The repository's circuit.json starts harness/circuit.py, which an installed copy does not have. This one starts the
app itself, which has the same commands inside (game/runner/circuit.gd, docs/circuit.md)."""
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def installed(game: dict, program: str) -> dict:
    """The description of an installed copy: no setup, no poster (it is not in the app), and its own commands."""
    start = [f"../MacOS/{program}", "--headless", "--", "circuit"]
    commands = {c: [*start, c, "{match}", "{out}"] for c in game["commands"] if c != "setup"}
    return {**{k: v for k, v in game.items() if k != "poster"}, "commands": commands}


def main() -> int:
    app = Path(sys.argv[1])
    programs = [p.name for p in (app / "Contents" / "MacOS").iterdir()]
    if len(programs) != 1:
        print(f"circuit_installed: expected one program in {app}, found {programs}", file=sys.stderr)
        return 1
    game = json.loads((ROOT / "circuit.json").read_text(encoding="utf-8"))
    out = app / "Contents" / "Resources" / "circuit.json"
    out.write_text(json.dumps(installed(game, programs[0]), indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
