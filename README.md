# Neon Brass

A 1v1 real-time strategy game in Godot 4.7, set in a steampunk city lit with neon, where
either seat can be a human, a scripted bot, or a language model running on your own
machine. Models play through the same commands a human's mouse produces, their reasoning
shows in a thinking panel, and thinking costs them game time. A Python harness runs
matches headless at about 3,000 ticks a second, records every decision, and exports the
traces as training data for White Circle's Halo framework.

## Quick start (macOS)

Needs [Godot 4.7](https://godotengine.org) (`brew install --cask godot`) and Python 3 for
the harness. A local model player also needs [Ollama](https://ollama.com) running.

```sh
godot --headless --path game --import        # once per checkout
scripts/play.sh                              # main menu
scripts/play.sh --play                       # you vs the scripted bot
scripts/play.sh --spectate                   # bot vs bot
scripts/play.sh --spectate --p0=llm:ollama:qwen3.5:4b --p1=scripted:easy   # a local model vs the easy bot
scripts/export_mac.sh && open "export/Neon Brass.app"                      # a double-clickable app
```

F1 in a match shows the controls. Any model tag Ollama has installed works in place of
`qwen3.5:4b`; the match setup screen lists them and can pull the catalog default,
`qwen3:1.7b`.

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
| the simulation and its rules | [docs/sim.md](docs/sim.md), [docs/maps.md](docs/maps.md), [docs/depth.md](docs/depth.md), [docs/friction.md](docs/friction.md) (seeded late orders, failures and wear) |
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

---

## The brief

The original project brief, kept as the statement of intent.

A 1v1 real-time strategy game built in Godot 4. The setting is a steampunk city lit with neon, where Hackers fight Corporate Suits. Either player slot can be a human (mouse and keyboard) or an AI. A data-collection mode runs AI-vs-AI matches at high speed and records traces for post-training small local models, using White Circle's HALO framework.

*Neon Brass* is a working title.

## The game
- **Core RTS loop:** build a base, gather resources and fight. Matches are 1v1.
- **Two factions with different playstyles:**
  - **Hackers:** cheap and fast units, sabotage and electronic warfare, hijacking.
  - **Corporate Suits:** expensive armour, economic power, drones and security forces.
- **Any matchup works:** Hackers vs Suits, Hackers vs Hackers, Suits vs Suits.
- **Both factions field infantry and tanks.** Combat must look good: projectiles, muzzle flashes, explosions, neon glow, screen shake.
- **The setting is an original steampunk + neon urban world.** Brass, gears and steam pipes sit under neon signs at night. It is our own game and does not copy any existing RTS's names, units, art or maps.

## Assets: open-licensed, or generated / made by us
Assets either come from others under one of these licences, or are generated or made by us.

Licences allowed for third-party assets:
- **CC0**
- **CC-BY / CC-BY-SA:** attribution is fine.
- **MIT / Apache-2.0**

Not allowed:
- "royalty-free" or custom-licence packs
- NC (non-commercial) or ND (no-derivatives) licences

Every third-party asset is logged in `ASSETS.md` with its file path, source URL, author, licence, and any attribution text.

Every generated asset (AI-generated included) must be logged in `ASSETS.md` with its file path, the tool/provider and model, the date, the prompt (or a pointer to a prompt file), and who generated it. A generated asset without that row does not go in.

Places to start looking (always check the licence on each item's own page):
- Kenney.nl (CC0)
- Quaternius and Poly Pizza (CC0 or CC-BY)
- OpenGameArt.org, filtered by licence
- itch.io asset packs tagged CC0
- ambientCG (CC0 textures)
- Freesound.org, filtered to CC0 or CC-BY
- Sound effects from OpenGameArt
- Music: OpenGameArt, or Kevin MacLeod / incompetech (CC-BY)

What we need:
- Units, buildings, terrain and props
- UI and icons
- Fonts (OFL is also allowed for fonts)
- Music for the menu, battle and victory
- Sound effects: gunfire, cannons, engines, steam, construction, UI clicks, unit acknowledgements
- Ambience: rain, city hum, neon buzz

## Who plays each side
Each player slot is set to one of these controllers:
- **Human:** mouse and keyboard, with standard RTS controls: box select, right-click commands, control groups, hotkeys, minimap, build menu.
- **Scripted bot:** a baseline opponent, and the default rival for smoke tests.
- **Local LLM:**
  - It runs through Ollama, llama.cpp `llama-server`, or an MLX server (all three are available on the dev Mac), or through any OpenAI-compatible endpoint.
  - Pick a model from a list in the game. The game downloads the matching fine-tuned model (GGUF from Hugging Face) the first time it's used.
- **Remote API model:** optional, with your own key from Anthropic, OpenAI, Google Gemini or OpenRouter, for example Claude Sonnet as a strong rival or a teacher ([docs/ai.md](docs/ai.md), Remote providers).

### Contract for AI players
- **Observation:** each decision gets a compact JSON snapshot of what that player can see through fog of war:
  - its own units and buildings, resources, and production queues
  - visible enemies
  - the map summary
  - the game clock
- **Actions:** the model replies with tool calls. Every human UI action maps to exactly one tool, so the two kinds of player share one action space. Example tools:
  - `move`, `attack`, `attack_move`
  - `gather`, `build`, `train`
  - `research`, `set_rally`, `use_ability`
  - `group`, `wait`
- **Visible thinking:** the model's reasoning is captured and shown in an optional "thinking panel", so a human or a viewer can watch its strategy.
- **Thinking costs time:**
  - In real-time play, the game clock keeps running while the model thinks. Slow thinking means slow reactions.
  - In fast or headless mode, the engine measures each call's wall-clock latency and charges it to that player in game time, so traces keep the cost of thinking.
  - The prompt tells the model how much time its last decision cost.

## Modes
1. **Play:** human vs AI, or human vs human on the same machine if it's cheap to add.
2. **Spectate:** watch AI vs AI live, with both thinking panels, a free camera and a speed control.
3. **Data collection (harness):**
   - Runs headless or rendered at high time scale.
   - Runs many matches with fixed seeds and pairings set in config.
   - Writes JSONL traces: observation, the model's thinking, tool calls, outcome and reward for each decision, plus match metadata.
   - The traces should be ready to feed into SFT/RL with HALO.
4. **Microscenarios:** small tactical drills (focus fire, retreat a wounded unit, hold a choke, mining under a raid) that score one bot on one skill in seconds, headless or in the game ([docs/scenarios.md](docs/scenarios.md)).
5. **Replay and video:** a deterministic replay from a seed plus the logged actions, then MP4 export (Godot Movie Maker mode) for player-vs-bot and bot-vs-bot clips.

## Engineering notes
- **Deterministic simulation:** fixed tick, seeded RNG. The simulation is kept separate from rendering so it can run headless, fast, and in replays.
- **Never commit** model weights, API keys or `.env` files. The repository is private today and is written to be made public.
