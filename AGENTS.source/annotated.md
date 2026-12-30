# Working in Neon Brass

Neon Brass is a real-time strategy game for two to four players in Godot 4.7 where every seat can be a human,
a scripted bot or a language model, plus a Python harness that plays matches headless at
high speed and turns the traces into training data. `README.md` says what it is, `CONTRIBUTING.md` how to set up and run it, and this file what an agent
needs before changing it.

<!-- notes: The code is not on main (resolved 2026-12-13) -->
## Branches

`main` is the integration branch: everything was merged into it on 2026-12-13 (#53).
Base your branch on `main` and open pull requests against `main`. Never push to `main`
directly.

<!-- notes: Godot's class cache -->
## Run it

All commands run from the repo root. Setup, the local model runtime and the exported app
are in [docs/setup.md](docs/setup.md).

```sh
godot --headless --path game --import        # once, and again after adding a class_name script
scripts/play.sh --spectate                   # rendered bot vs bot; --play for human vs bot
godot --headless --path game -s res://runner/cli_main.gd -- --match=default --seed=7   # headless, prints one JSON line
```

A script error such as "identifier not declared" right after you add or rename a
`class_name` script usually means the class cache is stale: run the import again.

<!-- notes: There is no CI -->
## Check your change

There is no CI, so these local suites are the only check, and a pull request shows their
output. (The workflows check nothing else: `.github/workflows/web.yml` deploys the website,
the landing page at neonbrass.rakheja.xyz ([docs/web.md](docs/web.md)), `desktop.yml`
builds the desktop downloads (the hourly `release.yml` check, a tag or by hand; [docs/downloads.md](docs/downloads.md)),
and `online.yml` deploys the online match server from `main` after its unit tests
([docs/online.md](docs/online.md)).)
Each takes under a minute, unless it says otherwise.

| Suite | Command |
|---|---|
| Sim v1 | `godot --headless --path game -s res://sim/selftest.gd` |
| Sim v2 | `godot --headless --path game -s res://sim/selftest_v2.gd` |
| Seats and teams | `godot --headless --path game -s res://sim/selftest_seats.gd` |
| Maps made from a seed | `godot --headless --path game -s res://sim/selftest_maps.gd` |
| Microscenarios | `godot --headless --path game -s res://sim/selftest_scenarios.gd` |
| AI (bots, prompts, tool schema, mock model servers) | `godot --headless --path game -s res://ai/tests/run_all.gd` |
| v1 unchanged | `python3 harness/v1_lock.py check` |
| Two-player v2 unchanged, when your change should leave it alone (some minutes) | `python3 harness/v1_lock.py check --set v2` |
| Harness (runs Godot too; `NB_SKIP_GODOT=1` skips that) | `python3 -m unittest discover -s harness/tests -t harness/tests` |
| UI through real input (opens a window), Depth (v2) default rules | `godot --path game -- --play --ui-selftest --ui-e2e` |
| UI through real input, Rush (v1) rules | `godot --path game -- --play --ruleset=v1 --ui-selftest --ui-e2e` |
| Audio audit | `godot --headless --path game -s res://ui/dev/audio_audit.gd` |
| Music in an exported app (after `scripts/export_mac.sh`; opens windows) | `python3 scripts/music_check.py --app="export/Neon Brass.app/Contents/MacOS/Neon Brass"` |
| Online match server (Node 20+) | `cd web/online && npm test`; the Harness suite also plays two games through a local copy of it (`test_online.py`, needs `npx`) |

For anything you can see, look at it: `scripts/play.sh --spectate --screenshot=/abs/out.png --shot-after=20`
saves a frame and quits.

## What the rest depends on

<!-- notes: The sim's determinism is what everything else stands on -->
**The simulation is deterministic, and replays, trace validation, video export and the
cloud runs all rely on re-running it to the same hash.** About to touch `game/sim/`? Keep
state in integers (positions are milli-tiles), draw randomness only from the sim's own
seeded generator inside `step()`, process entities in id order, and read neither the wall
clock nor the scene tree. Rendering and audio read `view()` and `events_since()` and never
write back. `--verify-replay=<file>` and `run_batch.py --verify` show a break, with the
first diverging checkpoint.

<!-- notes: v1 is frozen bit for bit -->
**Ruleset v1 is frozen bit for bit; new mechanics go in v2.** Datasets and evaluations
already made on v1 stay comparable only if a config without `"ruleset"` behaves exactly as
before: same hashes, observations, prompts, tool schemas and bot decisions. v2 lives in
`game/data/v2/` and v2 code paths. `harness/v1_lock.py check` is the proof; a change that
needs the lock re-recorded is a decision for the project owner, not a fix.

<!-- notes: One action space -->
**Humans and models share one action space.** Every UI action is one command dict, and the
same table (`game/ai/tools.gd`) generates the tool schema models see. Adding something a
player can do means adding the command, its validation in the sim, the UI for it and the
tool together; the `tools*.json` files beside it are generated
(`godot --headless --path game -s res://ai/dev/export_tools.gd`) and a test compares them.

<!-- notes: "The other player" may be three -->
**A match has two to four seats, alone or in teams** ([docs/seats.md](docs/seats.md)), so "the other
player" may be three, and one of them an ally. About to write `1 - p`, `for p in 2` or "winner 2 is a
draw"? It works in every two-player test and is wrong with three or four. Ask the sim: `is_foe(a, b)`, `team_of(p)`,
`winners()`, `players.size()` (which is also what `winner()` returns for a draw). Rush (v1) and the microscenarios do
have two.

<!-- notes: docs/spec.md and docs/spec-v2.md are the contract -->
**`docs/spec.md` and `docs/spec-v2.md` are the contract between the parts;** the other
docs describe what was built. Where code and spec disagree, settle which is right and
change the other in the same pull request.

## Where things are

| Path | What |
|---|---|
| `game/sim/` | the simulation (`sim.gd`), pathfinding, self-tests |
| `game/data/` | unit, building and rule numbers, maps; `v2/` for ruleset v2 |
| `game/sim/mapgen.gd` | makes a map from a seed ([docs/generated-maps.md](docs/generated-maps.md)); any change to what comes out needs a new `VERSION` |
| `game/ai/` | controllers: scripted bots, model clients (Ollama, OpenAI-compatible, Anthropic), prompts, model catalog and downloader |
| `game/ai/profiles/` | bot profiles: one text file per bot, its model plus its strategy prompt ([docs/profiles.md](docs/profiles.md)); the `define-bot` skill in `.claude/skills/` tells an agent how to write and run one |
| `game/runner/` | match scheduling, think-time charging, traces, replays, CLI |
| `game/render/`, `game/ui/` | 3D view, effects, HUD, menus, thinking panels |
| `harness/` | Python: batches, trace validation, Halo export, evals, cloud runs |
| `harness/training_record.py` | [Training record](docs/training-record.md) of conversations, orders and consequences, with hidden state kept apart |
| `circuit.json`, `circuit/`, `harness/circuit.py` | the game's side of The Circuit, a league of AI players: one match file in, events, result and replay out ([docs/circuit.md](docs/circuit.md)) |
| `web/online/` | the online match server, a Cloudflare Worker ([docs/online.md](docs/online.md)); `game/runner/online_*.gd` is the game's side |
| `scripts/` | `play.sh`, `make_video.sh`, `export_mac.sh` |

Each area has its own doc: [sim](docs/sim.md), [seats and teams](docs/seats.md), [ai](docs/ai.md),
[harness](docs/harness.md), [rendering](docs/rendering.md), [video](docs/video.md),
[maps](docs/maps.md), [maps made from a seed](docs/generated-maps.md), [assets](docs/assets.md), [Halo export](docs/halo.md),
[microscenarios](docs/scenarios.md), [website](docs/web.md). What is
unfinished is in [docs/status.md](docs/status.md) and the GitHub issues, which are where
work is tracked: comment and label when you start and finish
([docs/HANDOFF.md](docs/HANDOFF.md)).

<!-- notes: Secrets, weights, assets; Things that cost money or publish -->
## Before you commit, spend or publish

- The repository is written to be made public. API keys reach the game only as the name of
  an environment variable; model weights download to Godot's `user://` directory;
  `traces/`, `recordings/` and `export/` are ignored by git.
- A third-party asset needs one of the licences listed in `docs/brief.md` (Assets), a row in
  `ASSETS.md` in the same commit, because a file with no recorded licence cannot be
  shipped.
- `remote_api` players, everything in `harness/cloud/` and any Hugging Face upload cost
  money or publish. Run them only when the person you work for asked for that run.
