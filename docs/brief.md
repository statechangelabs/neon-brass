# The brief

The original project brief, kept as the statement of intent. It moved here from the README, which now introduces the project to newcomers ([README.md](../README.md)). The asset licence policy below is the one `AGENTS.md` and `CONTRIBUTING.md` refer to.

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
- **Remote API model:** optional, with your own key from Anthropic, OpenAI, Google Gemini or OpenRouter, for example Claude Sonnet as a strong rival or a teacher ([docs/ai.md](ai.md), Remote providers).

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
4. **Microscenarios:** small tactical drills (focus fire, retreat a wounded unit, hold a choke, mining under a raid) that score one bot on one skill in seconds, headless or in the game ([docs/scenarios.md](scenarios.md)).
5. **Replay and video:** a deterministic replay from a seed plus the logged actions, then MP4 export (Godot Movie Maker mode) for player-vs-bot and bot-vs-bot clips.

## Engineering notes
- **Deterministic simulation:** fixed tick, seeded RNG. The simulation is kept separate from rendering so it can run headless, fast, and in replays.
- **Never commit** model weights, API keys or `.env` files. The repository is private today and is written to be made public.
