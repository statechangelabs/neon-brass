# Neon Brass

A steampunk-neon real-time strategy game for two to four players, where humans, scripted bots and
LLM agents play each other through the same orders and tool calls.

![A fight in Neon Brass: Hackers and Suits clash among brass-lit city blocks at night](docs/screens/readme/match.gif)

*A real match, captured in the game: Hackers against Suits in the Depth rules.*

## What it is

- **Rulesets:** **Depth** (ruleset v2, the default) has counters, research, expansions and Neon
  Masts to hold on larger maps. **Rush** (ruleset v1) is the original, smaller game, frozen bit for
  bit so earlier data stays comparable. Pick Depth or Rush in match setup, or `--ruleset=v1`.
- **Seats and teams:** two, three or four seats, everyone alone or two against two. Each seat is a
  person, a scripted bot, a local or remote model, or a bot profile
  ([docs/seats.md](docs/seats.md)); online matches pair two players across computers
  ([docs/online.md](docs/online.md)).
- **Five sides:** the **Hackers** and the **Corporate Suits** are the core sides; the **Breakers**,
  **Lamplighters** and **Caravan** are in the game on Depth marked as experiments
  ([docs/factions.md](docs/factions.md)). Opt-in Depth options include airships
  ([docs/airships.md](docs/airships.md)), overpressure ([docs/pressure.md](docs/pressure.md)),
  friction ([docs/friction.md](docs/friction.md)) and maps made from a seed
  ([docs/generated-maps.md](docs/generated-maps.md)).
- **Watch and coach:** **Spectate** watches any match. A model seat can run in `coached` mode: a
  person gives it a strategy and live orders during the match, typed or spoken, while the view is
  locked to that seat's fog ([docs/orders.md](docs/orders.md), [docs/voice.md](docs/voice.md)).
- **Other views:** an **iOS spectator and phone-coach** build ([docs/ios-ar.md](docs/ios-ar.md)),
  an opt-in **PC OpenXR / SteamVR tabletop observer** behind `--vr-observer`
  ([docs/vr-observer.md](docs/vr-observer.md)), replay playback and MP4 export
  ([docs/video.md](docs/video.md)), and the desktop game.
- **Research harness:** deterministic headless matches, replays, batches, training traces, evals
  and The Circuit integration ([docs/harness.md](docs/harness.md), [docs/circuit.md](docs/circuit.md)).

## Play it

**Download the desktop game** for macOS, Windows or Linux at **<https://neonbrass.rakheja.xyz>**.
The builds are not signed yet, so your system warns about an unknown publisher the first time;
[docs/get-started.md](docs/get-started.md) shows how to open it.

**Your first match.** Open the game and choose **Play**: you against the scripted bot. Drag to
select, right-click to command, and press F1 for the controls. Choose **Spectate** to watch bots,
or set a seat to a model ([docs/get-started.md](docs/get-started.md#2-connect-a-model)): a local
model through Ollama or llama.cpp, a bot profile, or a remote model with your own API key. You can
also play someone on another computer ([docs/online.md](docs/online.md)).

**The browser build** is not on the website. It runs locally, and is where your own agent can play
a seat through WebMCP: see [docs/web.md](docs/web.md#the-browser-build) and
[docs/webmcp.md](docs/webmcp.md).

**Other surfaces.** The iOS export is a spectator and phone-coach build
([docs/ios-ar.md](docs/ios-ar.md)). On a PC with Godot 4.7.2, SteamVR and an OpenXR headset,
`scripts/play_vr.sh` opens the opt-in tabletop observer ([docs/vr-observer.md](docs/vr-observer.md));
it has been tested with a synthetic headset, not yet on a physical headset. The Circuit runs
matches from a `circuit.json` agreement through `harness/circuit.py`, with sample match files in
`circuit/matches/` ([docs/circuit.md](docs/circuit.md)).

## Research

Neon Brass started as a game and became a testbed for one question: how well can a language model
play a real-time game when it must use the same orders a person gives, and the clock does not wait
for it?

- **One action space.** A mouse click and a model's tool call are the same command, and one table
  generates both the UI's actions and the tool schema the model sees
  ([docs/ai.md](docs/ai.md)). Anyone can sit in a seat: a person, a scripted bot, a local model, a
  model through the Anthropic, OpenAI, Gemini or OpenRouter APIs, or your own agent through WebMCP
  ([docs/webmcp.md](docs/webmcp.md)). Seats can be mixed in one match.
- **Thinking costs game time.** In real-time play the game keeps running while a model thinks. In
  fast and headless runs, each decision's measured latency is charged to that player as game ticks.
  The model's reasoning shows in a thinking panel.
- **Matches make training data.** The headless harness plays seeded, deterministic matches and
  writes traces: each observation, the reply and the commands the game accepted
  ([docs/harness.md](docs/harness.md), [docs/halo.md](docs/halo.md)). A GRPO environment restores a
  saved game state, applies one model reply and plays on to score it
  ([docs/grpo_env.md](docs/grpo_env.md)).
- **Tests of robustness.** Friction (late orders, production and unit failures, wear) makes the
  battlefield unreliable, at three strengths (low, medium, high), and is off by default
  ([docs/friction.md](docs/friction.md)). Four small tactical drills (focus fire, hold a choke,
  mining under a raid, retreat a wounded unit) score one skill in seconds
  ([docs/scenarios.md](docs/scenarios.md)).
- **Overpressure** (an option of Depth, off): every workshop, tank and gun tower has a valve. Open,
  it works a third faster while its pressure climbs in everybody's sight, and in the end it bursts
  ([docs/pressure.md](docs/pressure.md)).

**Halo work.** With [White Circle's Halo](https://github.com/whitecircle/halo) framework we
post-trained Gemma 4 E2B to play, in five stages: SFT, DAgger, imitation of the hard bot, a second
DAgger round, then GRPO. It was an entry to the Halo competition, by Akshay Rakheja and Ray Deck
(co-author). Everything below is from the
[writeup](https://huggingface.co/spaces/akshayrakheja/neon-brass-halo-writeup)
(source: [docs/halo_submission/writeup.md](docs/halo_submission/writeup.md)).

- On the judged decision eval, which scores agreement with the scripted reference player on 300
  held-out game states with 3 seeds, the base model scores 0.080 and the submitted model 0.291.
  The paired gain is +0.211 (95% CI +0.174 to +0.248).
- The base model has not won a game in any of our runs. The submitted checkpoint won 7 of 60
  held-out games against the scripted bots, at real latency on an L4 GPU. Three of our checkpoints
  beat the scripted normal bot once each on the dev seeds, the first wins against normal in this
  project.
- The limits: ten games per cell is a small sample, and on the 30 eval-seed games the model won 2
  (both against easy) and lost every game against normal and hard. Scripted hard is unbeaten. The
  decision eval measures imitation of a scripted player, not strength. GRPO ran only 50 steps and
  barely moved.

Models, data and the announcement: the checkpoints
[SFT v2d](https://huggingface.co/akshayrakheja/neon-brass-gemma4-e2b-sft-v2d),
[v2f c360](https://huggingface.co/akshayrakheja/neon-brass-gemma4-e2b-sft-v2f-c360) and the
submitted [v2g c610](https://huggingface.co/akshayrakheja/neon-brass-gemma4-e2b-sft-v2g-c610)
(each also has `-merged` and `-gguf` repos), the
[agent trajectories](https://huggingface.co/datasets/akshayrakheja/neon-brass-halo-trajectories)
from building it, and the [announcement](https://x.com/akshayrakheja_/status/2132275343130308730).

Qwen models also play through Ollama (`qwen3:1.7b` is the catalog default), but Gemma 4 E2B is the
only model we have trained so far.

## Quick start

**Requirements:** [Godot 4.7](https://godotengine.org) (on macOS, `brew install --cask godot`) and
Python 3. Add Ollama for local model seats, `ffmpeg` for video export, and `whisper.cpp` for voice
orders ([docs/setup.md](docs/setup.md)).

**Run the game from source:**

```sh
godot --headless --path game --import                  # once per checkout (and after new class_name scripts)
scripts/play.sh --play                                 # you vs the scripted bot (no flag opens the menu)
scripts/play.sh --spectate                             # bot vs bot
scripts/play.sh --spectate --seats=4                   # four bots, Depth rules
```

**Collect data headless:**

```sh
godot --headless --path game -s res://runner/cli_main.gd -- --match=default --seed=7
# -> one JSON line; writes traces/run_default.jsonl and recordings/run_default.replay.json
godot --headless --path game -s res://runner/cli_main.gd -- --verify-replay=recordings/run_default.replay.json
python3 harness/validate_traces.py traces/run_default.jsonl --replays recordings/
python3 harness/run_batch.py harness/batches/bots.json --verify          # parallel batch + replay check
python3 harness/run_batch.py harness/batches/dev_smoke.json              # quick smoke batch (fake model)
python3 harness/halo_export.py traces/bots --out traces/exports/bots_sft.jsonl
```

Headless runs and the harness use ruleset v1 (Rush) unless a config says `"ruleset": "v2"`, so
data already collected stays comparable. **[docs/harness.md](docs/harness.md)** covers batch files,
leagues, ruleset v2 and cloud runs.

**Eval:**

```sh
python3 harness/run_batch.py harness/batches/eval_ingame.json            # in-game eval seed batch (needs local Gemma GGUF)
python3 harness/halo_task/eval.py --backend openai --base-url http://127.0.0.1:18080 --items <items.jsonl> --seeds 0 1 2
```

Build `items.jsonl` with `harness/halo_task/items.py`; [docs/halo.md](docs/halo.md) has the full
evaluation pipeline.

**Render a video (Godot Movie Maker + ffmpeg):**

```sh
scripts/make_video.sh --seed=7 --start=finale --duration=22
scripts/make_video.sh --replay=recordings/run_default.replay.json --start=0 --duration=0 --speed=8 --res=1920x1080
```

`--res=WxH` sets both the output and the native capture size (even dimensions; default `1280x720`);
see [docs/video.md](docs/video.md) and `scripts/make_video.sh --help`.

**Checks:**

```sh
godot --headless --path game -s res://sim/selftest.gd
godot --headless --path game -s res://sim/selftest_v2.gd
godot --headless --path game -s res://ai/tests/run_all.gd
python3 harness/v1_lock.py check
python3 -m unittest discover -s harness/tests -t harness/tests
```

**Circuit:**

```sh
python3 harness/circuit.py setup
python3 harness/circuit.py run circuit/matches/bots.json traces/circuit/bots
python3 harness/circuit.py verify circuit/matches/bots.json traces/circuit/bots
```

See [docs/circuit.md](docs/circuit.md) for `window`, `replay`, coaching and match-file options.

## Repository map

```
game/             Godot 4.7 project
  sim/            deterministic simulation: integer math, seeded RNG, no rendering
  data/           unit, building and rule numbers, maps (v2/ = ruleset v2)
  ai/             scripted bots, model clients, prompts, profiles, model catalog and downloader
  runner/         match scheduling, think-time charging, traces, replays, CLI, Circuit events
  render/ ui/     3D view, effects, HUD, menus, thinking panels, phone UI, voice coach
  xr/             opt-in OpenXR / SteamVR tabletop observer
  assets/         third-party art and audio, each logged in ASSETS.md
harness/          Python 3: batches, trace validation, evals, Halo/GRPO export, Circuit, balance
  halo_task/      offline decision eval, item building and scoring
  tests/          unit and end-to-end tests
scripts/          play.sh, play_vr.sh, make_video.sh, export_mac.sh, desktop/web release tooling
art/              asset pipeline: Blender/Python model scripts, set.json, concepts and sources
web/              website (statechange/, site/), online match server (online/),
                  browser build (game/) and download functions (functions/)
circuit.json      The Circuit agreement; circuit/matches/ holds sample match files
docs/             specs, per-area docs, design notes, screenshots
```

**Ruleset v1 vs v2.** Depth (v2) is what players get by default: counters, tech, expansions, masts
to hold and larger maps. Rush (v1: three units, three buildings, one map) is the original game,
frozen so earlier data stays comparable. Training, the harness, Halo evals and datasets still
default to v1 (a config without `"ruleset"` is v1), except the v2 eval batches. The binding
contracts are [docs/spec.md](docs/spec.md) and [docs/spec-v2.md](docs/spec-v2.md).

## Docs index

| Area | Docs |
|---|---|
| Start here | [Setup](docs/setup.md), [Get started](docs/get-started.md), [Downloads](docs/downloads.md), [Status](docs/status.md), [Handoff](docs/HANDOFF.md), [Brief](docs/brief.md) |
| Rules and simulation | [Spec v1](docs/spec.md), [Spec v2](docs/spec-v2.md), [Simulation](docs/sim.md), [Depth](docs/depth.md), [Factions](docs/factions.md), [Seats and teams](docs/seats.md), [Maps](docs/maps.md), [Generated maps](docs/generated-maps.md) |
| Optional Depth features | [Airships](docs/airships.md), [Overpressure](docs/pressure.md), [Friction](docs/friction.md), [Mechs](docs/mechs.md), [Warlord](docs/warlord.md), [Microscenarios](docs/scenarios.md) |
| AI and players | [AI lane](docs/ai.md), [Player orders and coaching](docs/orders.md), [Voice orders](docs/voice.md), [Bot profiles](docs/profiles.md) |
| Harness and training | [Harness](docs/harness.md), [Training record](docs/training-record.md), [Halo export and eval](docs/halo.md), [Ruleset v2 data](docs/data-v2.md), [GRPO environment](docs/grpo_env.md), [The Circuit](docs/circuit.md) |
| Play surfaces | [Online matches](docs/online.md), [Website](docs/web.md), [WebMCP](docs/webmcp.md), [iOS spectator and coach](docs/ios-ar.md), [VR tabletop observer](docs/vr-observer.md) |
| Presentation and assets | [Replays and video](docs/video.md), [Rendering](docs/rendering.md), [Art direction](docs/art-direction.md), [Assets](docs/assets.md), [Sound](docs/sound.md) |
| Credits and licences | [CREDITS.md](CREDITS.md), [ASSETS.md](ASSETS.md), [LICENSE](LICENSE) |

## Project status

- **Works today:** the desktop game with human, scripted-bot, local-model, API-model and
  profile seats; Depth and Rush; two to four seats and teams; five sides with three marked
  experimental; spectator and coached seats; online matches; replays and video export; the iOS
  spectator/coach build; the opt-in PC VR observer (synthetic-headset tests only so far); the
  headless harness, microscenarios and friction; WebMCP in a local browser build; and The Circuit
  integration.
- **Unfinished:** desktop builds are unsigned; the browser build is not on the website; the three
  experimental sides and generated maps are not balance-certified; the VR observer has not been
  tried on a physical headset; the trained models cannot yet beat the scripted hard bot.
  [docs/status.md](docs/status.md) and the
  [issues](https://github.com/statechangelabs/neon-brass/issues) track the rest.

## Contributing

Read [CONTRIBUTING.md](CONTRIBUTING.md) and [AGENTS.md](AGENTS.md). Branch from `main`, open pull
requests against `main`, and run the local suites AGENTS.md lists on your own machine: there is no
general CI for the game, harness or desktop builds. The workflows build and deploy the website,
desktop releases and the online server; `.github/workflows/online.yml` also runs the online
server's unit tests before deploying it. Work is tracked in
[GitHub issues](https://github.com/statechangelabs/neon-brass/issues); comment and label when you
start and finish ([docs/HANDOFF.md](docs/HANDOFF.md)). The live label families are:

- `lane:` `sim`, `ui`, `ai`, `assets`, `harness`, `replay`
- `status:` `blocked`, `in-progress`, `done`
- `type:` `bug`, `feature`
- `milestone:` `1-slice`, `2`

## License and credits

The code is released under the [MIT license](LICENSE). The MIT license covers the code only: the
art, models, sounds, music and fonts keep their own licenses, listed in [CREDITS.md](CREDITS.md)
(full log in [ASSETS.md](ASSETS.md)). Third-party assets need an allowed license, a row in
`ASSETS.md` in the same commit, and an entry in `CREDITS.md`
([docs/brief.md](docs/brief.md#assets-open-licensed-or-generated--made-by-us)).
