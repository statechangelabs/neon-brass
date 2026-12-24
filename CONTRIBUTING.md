# Contributing to Neon Brass

Thank you for looking. This page is for people (and agents) who want to change the code. What the
project is and how to try it is in [README.md](README.md).

## Start here

1. Read [AGENTS.md](AGENTS.md): the rules that keep the simulation deterministic, ruleset v1 frozen
   and humans and models on one action space, and the suites to run before a pull request.
2. Set up with [docs/setup.md](docs/setup.md) (Godot 4.7, Python 3, optional local models).
3. Branch from `main` and open the pull request against `main`. Never push to `main` directly.
4. Work is tracked in the [issues](https://github.com/statechangelabs/neon-brass/issues); comment and
   label when you start and finish ([docs/HANDOFF.md](docs/HANDOFF.md)).

There is no CI. The local suites in AGENTS.md ("Check your change") are the check, and a pull
request shows their output.

## Quick start for development (macOS)

Needs [Godot 4.7](https://godotengine.org) (`brew install --cask godot`) and Python 3 for the
harness. A local model player also needs [Ollama](https://ollama.com) running.

```sh
godot --headless --path game --import        # once per checkout
scripts/play.sh                              # main menu
scripts/play.sh --play                       # you vs the scripted bot
scripts/play.sh --spectate                   # bot vs bot
scripts/play.sh --spectate --p0=llm:ollama:qwen3.5:4b --p1=scripted:easy   # a local model vs the easy bot
scripts/export_mac.sh && open "export/Neon Brass.app"                      # a double-clickable app
```

F1 in a match shows the controls. Any model tag Ollama has installed works in place of
`qwen3.5:4b`; the match setup screen lists them and can pull the catalog default, `qwen3:1.7b`.

One headless match with a trace and a replay, then the checks:

```sh
godot --headless --path game -s res://runner/cli_main.gd -- --match=default --seed=7
godot --headless --path game -s res://sim/selftest.gd
godot --headless --path game -s res://ai/tests/run_all.gd
python3 harness/v1_lock.py check
python3 -m unittest discover -s harness/tests -t harness/tests
```

## Where to read next

| If you want to | Read |
|---|---|
| set up, run a local model, export the app, fix a failed start | [docs/setup.md](docs/setup.md) |
| download the game for macOS, Windows or Linux and connect a model | [docs/get-started.md](docs/get-started.md); releasing a build: [docs/downloads.md](docs/downloads.md) |
| know what works and what is unfinished | [docs/status.md](docs/status.md), then the [issues](https://github.com/statechangelabs/neon-brass/issues) |
| change the code (agents and people) | [AGENTS.md](AGENTS.md), [docs/HANDOFF.md](docs/HANDOFF.md) |
| the interfaces between the parts | [docs/spec.md](docs/spec.md), [docs/spec-v2.md](docs/spec-v2.md) (ruleset v2) |
| matches of two to four, teams | [docs/seats.md](docs/seats.md) |
| the simulation and its rules | [docs/sim.md](docs/sim.md), [docs/maps.md](docs/maps.md), [docs/generated-maps.md](docs/generated-maps.md) (a new map for every match), [docs/depth.md](docs/depth.md), [docs/friction.md](docs/friction.md) (seeded late orders, failures and wear) |
| bots, model players, prompts, the model catalog | [docs/ai.md](docs/ai.md), [docs/orders.md](docs/orders.md), [docs/profiles.md](docs/profiles.md) (bot profiles: a bot as a text file), [docs/voice.md](docs/voice.md) (speak live orders in a coached match) |
| small tactical drills to test and train bots | [docs/scenarios.md](docs/scenarios.md) |
| play someone on another computer, the match server | [docs/online.md](docs/online.md) |
| batches, traces, replays, training data | [docs/harness.md](docs/harness.md), [docs/halo.md](docs/halo.md), [docs/data-v2.md](docs/data-v2.md), [docs/grpo_env.md](docs/grpo_env.md) |
| rendering, art, video export | [docs/rendering.md](docs/rendering.md), [docs/art-direction.md](docs/art-direction.md), [docs/video.md](docs/video.md) |
| asset credits and licences | [ASSETS.md](ASSETS.md), [docs/assets.md](docs/assets.md) |

## Layout

```
game/            Godot project
  sim/           deterministic simulation: integer math, seeded RNG, no rendering
  data/          unit, building and rule numbers, maps (v2/ = ruleset v2)
  ai/            scripted bots, model clients, prompts, model catalog and downloader
  runner/        match scheduling, think-time charging, traces, replays, CLI
  render/ ui/    3D view, effects, HUD, menus, thinking panels
  assets/        third-party art and audio, each logged in ASSETS.md
harness/         Python: batches, trace validation, Halo export, evals, cloud runs
web/             the website (site/, functions/) and the online match server (online/)
                 (the browser build also lets your own agent play, docs/webmcp.md)
scripts/         play.sh, make_video.sh, export_mac.sh
docs/            specs and one doc per area
```

Two rulesets exist. Depth (v2) is what players get by default: counters, tech, expansions,
masts to hold and three larger maps. Rush (v1: three units, three buildings, one map) is
the original game, frozen so that data already collected stays comparable; pick it with
`--ruleset=v1` or in match setup. Only what a player starts is changed: training, the
harness, Halo evals and datasets still default to v1 (a config without `"ruleset"` is v1).

## Assets and licences

The code is MIT ([LICENSE](LICENSE)). Third-party art and audio need one of the licences in
[the brief](docs/brief.md#assets-open-licensed-or-generated--made-by-us) (CC0, CC-BY, CC-BY-SA,
MIT, Apache-2.0, OFL for fonts; no NC, ND or "royalty-free" packs), a row in
[ASSETS.md](ASSETS.md) in the same commit, and an entry in [CREDITS.md](CREDITS.md). A file with no
recorded licence cannot be shipped. Your own music for a local build can go in a gitignored folder
([docs/assets.md](docs/assets.md#music)).

The original project brief is kept in [docs/brief.md](docs/brief.md).
