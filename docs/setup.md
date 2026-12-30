# Setup on macOS: build, run, local models, exported app

Checked on 2026-12-12 on an Apple M3 Max, macOS 27.2, at commit `fd2d724`. Run every
command from the repo root.

## What you need

| Tool | Version checked | Install | Needed for |
|---|---|---|---|
| Godot | 4.7.2 (`project.godot` asks for 4.7) | `brew install --cask godot`, which puts `godot` on the PATH | everything |
| Python | 3.14; the harness uses the standard library only | `brew install python` | `harness/` |
| Ollama | 0.40 | [ollama.com](https://ollama.com), then leave the app running | local model players |
| ffmpeg | any recent | `brew install ffmpeg` | `scripts/make_video.sh` only |
| whisper.cpp | 1.9.5 | `brew install whisper-cpp`, then the speech model from Settings › Voice (190 MB) | voice orders only ([voice.md](voice.md)) |
| `uv` + `huggingface_hub`, Modal | | see [harness.md](harness.md) "Cloud runs" | cloud batches only |

None of this needs an admin password. There is nothing to compile: the game is GDScript.

## First run

```sh
godot --headless --path game --import     # about 6 s; builds game/.godot (class cache, imported assets)
scripts/play.sh                           # main menu
```

`scripts/play.sh` re-imports by itself when a script, JSON or PNG is newer than the class
cache, then starts the game. Arguments after it go to the game:

| Command | What you get |
|---|---|
| `scripts/play.sh` | main menu: Play, Spectate, match setup with a controller and model per seat |
| `scripts/play.sh --play` | you (Hackers) against the scripted Suits bot, under Depth (v2) |
| `scripts/play.sh --spectate` | scripted bot against scripted bot, camera follows the action |
| `scripts/play.sh --spectate --ruleset=v1` | the same under Rush, the original rules (v1). Depth (v2: more units, tech, masts, bigger maps) is the default; `--ruleset=v2` says so explicitly |
| `scripts/play.sh --spectate --p0=llm:ollama:qwen3.5:4b --p1=scripted:easy` | a local model against the easy bot, its thinking in the right-hand panel |
| `scripts/play.sh --replay=recordings/run_default.replay.json` | watch a recorded match |

In a match: F1 shows the controls, C toggles the follow camera, F2 switches whose vision
you see, Tab shows or hides the thinking panels, and the top-right buttons change speed and
pause. Add `--speed=4` to start faster. `game/main.gd` lists every flag at its top.

Rendered matches write their trace and replay to `traces/ui/` and `recordings/ui/` when
they end. Both directories are ignored by git.

## A local model player

1. Start Ollama. `curl -s http://127.0.0.1:11434/api/version` answers when it is up.
2. See what the game can find:
   `godot --headless --path game -s res://ai/dev/llm_smoke.gd -- --detect`
   lists the catalog and marks what is installed.
3. Check one decision before a whole match:
   `godot --headless --path game -s res://ai/dev/llm_smoke.gd -- --backend=ollama --model=qwen3.5:4b --runs=2`
   prints the model's plan and the commands that passed validation. Exit 0 means at least
   one valid command.
4. Play it: the Spectate or Play setup screen has a "Local LLM" controller with a model
   list (installed models first, and a button that pulls one that is not), or use the
   `--p0=llm:ollama:<tag>` shorthand above.

The catalog default is `qwen3:1.7b` (1.8 GB; the game offers to pull it). Any tag Ollama
has works, in the catalog or not. On the M3 Max, `qwen3.5:4b` answered in about 1.7 s per
decision once loaded (6.7 s for the first call), and `qwen3.5:0.8b` in about 0.5 s but with
weaker orders. Each second of thinking costs the model 20 game ticks, so a slower model
reacts later; that is the design ([spec.md](spec.md) §8).

Other backends, all through the same controller: llama.cpp `llama-server`, an MLX server,
or any OpenAI-compatible endpoint (`{"type":"llm","backend":"llama_server"|"mlx"|"openai_compat","base_url":...}`),
and remote APIs (`remote_api` on Anthropic, OpenAI, Google Gemini or OpenRouter, key read from the environment
variable you name). Details
and measured results are in [ai.md](ai.md). MLX has only been tested against a mock server.

Two things that look like bugs and are not:
- A game started from Finder or the Dock does not see variables exported in your shell, so
  a `remote_api` seat finds no key. Paste the key in match setup, or start from a terminal.
- Two matches sharing one Ollama take turns on it; latency per decision roughly doubles.
  `harness/run_batch.py` allows one match per endpoint for that reason.

## Headless matches and data collection

```sh
godot --headless --path game -s res://runner/cli_main.gd -- --match=default --seed=7
# one JSON line: winner, ticks, trace and replay paths, final hash. About 6 s for a 16-minute game.
godot --headless --path game -s res://runner/cli_main.gd -- --verify-replay=recordings/run_default.replay.json
python3 harness/validate_traces.py traces/run_default.jsonl --replays recordings/
python3 harness/run_batch.py harness/batches/bots.json --verify       # parallel batch + replay check
python3 harness/halo_export.py traces/bots --out traces/exports/bots_sft.jsonl
```

A model against a bot, headless, with thinking time charged to the model:

```sh
godot --headless --path game -s res://runner/cli_main.gd -- --match=default \
  --p0=llm:ollama:qwen3.5:4b --p1=scripted:easy --time-mode=fast --max-ticks=12000
```

[harness.md](harness.md) covers batch files, long unattended runs, ruleset v2 leagues and
cloud runs; [halo.md](halo.md) the export formats.

## Tests

There is no CI; these are the checks. Timings are from the M3 Max.

| Suite | Command | Result on 2026-12-12 |
|---|---|---|
| Sim v1 | `godot --headless --path game -s res://sim/selftest.gd` | 137 checks pass, 9 s (one check is a speed threshold and can fail on a busy machine; see [status.md](status.md)) |
| Sim v2 | `godot --headless --path game -s res://sim/selftest_v2.gd` | 452 checks pass, 22 s |
| AI | `godot --headless --path game -s res://ai/tests/run_all.gd` | 3073 pass, 30 s |
| v1 unchanged | `python3 harness/v1_lock.py check` | 36/36 identical, 24 s |
| Harness | `python3 -m unittest discover -s harness/tests -t harness/tests` | 196 tests pass, 41 s |
| UI through real input (opens a window), Depth (v2) default | `godot --path game -- --play --ui-selftest --ui-e2e` | passes |
| UI through real input, Rush (v1) | `godot --path game -- --play --ruleset=v1 --ui-selftest --ui-e2e` | passes |
| Audio audit | `godot --headless --path game -s res://ui/dev/audio_audit.gd` | pass |
| Music in the exported app (opens windows, ~2 min) | `python3 scripts/music_check.py --app="export/Neon Brass.app/Contents/MacOS/Neon Brass"` | pass |

For [shutdown under load](quit.md), run `python3 scripts/quit_check.py`. It checks 100 independent process exits after submitting work to the worker pool.

## The exported app

```sh
scripts/export_mac.sh        # -> export/Neon Brass.app (about 220 MB, universal, ad-hoc signed)
open "export/Neon Brass.app"
```

Double-clicking opens the main menu. The app takes the same flags as `scripts/play.sh`:

```sh
"export/Neon Brass.app/Contents/MacOS/Neon Brass" -- --spectate --p0=llm:ollama:qwen3.5:4b --p1=scripted:easy
```

- `scripts/music_check.py` launches the app for the menu, Play and Spectate (Depth and Rush) with `--audio-log` and fails unless the menu starts a "Neon Brass" version and every match starts the dark battle piece (#117).
- It needs Godot's export templates for the same version (Editor → Manage Export
  Templates).
- The preset is `game/export_presets.cfg`. Apple Silicon builds require
  `textures/vram_compression/import_etc2_astc` in `project.godot`, which is why that
  setting is on.
- The app is not notarized. It opens on the Mac that built it; a copy sent to another Mac
  is blocked until `xattr -dr com.apple.quarantine "Neon Brass.app"`.
- A packaged app writes traces and replays to its user data folder
  (`~/Library/Application Support/Godot/app_userdata/Neon Brass/traces/` and `recordings/`),
  since it has no repo root; `NB_OUT_ROOT` overrides that. The harness and batch tools run
  from a checkout, not from the app.
- The macOS, Windows and Linux builds that people download from the site are built by a
  GitHub Actions workflow, not this script: [downloads.md](downloads.md), and for players
  [get-started.md](get-started.md).

## When something goes wrong

| Symptom | Cause and fix |
|---|---|
| Script errors on start about an unknown class or identifier | the class cache is missing or stale: `godot --headless --path game --import` |
| `play: godot not found` | install Godot 4.7, or `GODOT=/path/to/godot scripts/play.sh` |
| A model seat sits idle, thinking panel shows an error | Ollama is not running, or the tag is not pulled (`ollama list`) |
| START is greyed out in match setup | a Remote API seat has no key; the red line under the seat says which variable it looked for |
| `ERROR: ... RID allocations ... leaked at exit` after quitting | Godot shutdown noise on exit; the run was fine |
| Small window with tiny text on a Retina display | you passed a dev flag such as `--screenshot`, which pins 1600x900; ordinary runs scale to the screen |
