# Neon Brass in The Circuit

The Circuit is a league whose contestants play many different games. A game joins it by keeping one agreement: a
`circuit.json` that describes it, and commands that play a match file and leave events, a result and a replay behind.
This page is Neon Brass's side of it. Code: `harness/circuit.py`, `game/runner/circuit_events.gd` (tells a match while it
runs), `game/runner/circuit_verify.gd` (tells it again from the replay).

## The installed app

A release macOS bundle carries the same description at `Neon Brass.app/Contents/Resources/circuit.json`
(`scripts/desktop_bundle.sh`), declaring `openai_compat` under `services` so State Change Circuit can broker a model
seat there. The repository root `circuit.json` is the one source, copied into the app and signed with it: adding it
changes the bundle, so `desktop_bundle.sh` renews the ad-hoc signature with `codesign` and verifies it, failing on a
host without `codesign` rather than shipping a stale signature.

## Play a match

```sh
python3 harness/circuit.py setup                                                                  # once, and after a pull
python3 harness/circuit.py run    circuit/matches/bots.json traces/circuit/bots                   # two scripted bots
python3 harness/circuit.py verify circuit/matches/bots.json traces/circuit/bots                   # the same match again?
python3 harness/circuit.py run    circuit/matches/new-ground.json traces/circuit/new-ground      # on a map made for it
python3 harness/circuit.py run    circuit/matches/local-models.json traces/circuit/local-models   # two Ollama models
python3 harness/circuit.py run    circuit/matches/melee.json traces/circuit/melee                 # four bots, everyone alone
python3 harness/circuit.py run    circuit/matches/teams.json traces/circuit/teams                 # two against two
python3 harness/circuit.py window circuit/matches/play.json traces/circuit/play                   # you against a bot
python3 harness/circuit.py window circuit/matches/coach.json traces/circuit/coach                 # you coach a model
python3 harness/circuit.py replay circuit/matches/bots.json traces/circuit/bots                   # watch it afterwards
```

`run` plays without a window, as fast as it can. `window` plays on screen in real time, and is needed when a person
plays or coaches. A window nobody plays in closes 20 seconds after the end; `--close-after S` changes that, and
`--silent` turns the sound off. Exit code 0 means the match was played to its end. Otherwise the last line of standard
error says why, and `result.json` says `"state": "stopped"`.

`circuit/matches/hosted.json` seats a paid model. A match file that names one is the order to spend the money, so run it
only when somebody asked for that match.

## Who can sit down

Two, three or four contestants, each in any seat, as Hackers, Suits or Breakers. When the match file names no roles, the seed deals
them. **Teams:** seats with the same `team` (a short text) are allies; a seat without one is alone. If no seat names one,
the rule `teams` decides: `none`, or `2v2` for the first two against the last two. A file whose seats and rule contradict
each other is refused. How allies, places and the end work is in [seats.md](seats.md).

| `player.kind` | What plays |
|---|---|
| `script` | the scripted bot: `easy`, `normal` or `hard` |
| `model` | a model on `ollama`, `omlx`, `llama_server`, `openai_compat`, `anthropic`, `openai`, `google` or `openrouter` |
| `person` | somebody at the screen, with `window` |

A model contestant becomes an ordinary bot profile, which the game checks, so [profiles.md](profiles.md) holds here too:

- **`prompt`** and **`games.neon-brass.strategy`** together are the player's strategy, at most 600 characters. A longer one
  is refused, never cut.
- **`coaching`** is the coach's first order, at most 200 characters ([orders.md](orders.md)).
- **`settings.temperature`** and **`settings.max_tokens`** are used. `skills`, `memory` and `effort` are not, and `circuit.json` says so.
- **`contestant.prompt`** is the portable Core Soul and **`contestant.games["neon-brass"].strategy`** the optional
  Neon Brass addendum. They are labelled separately inside the ORDERS block of the user message; the rules-only
  system prompt stays byte-identical for every model and every entrant.
- **`seat.server`** (`base_url`, `key_env`) is the Circuit local broker handoff: the game sends a broker seat's
  completions to `POST <base_url>/chat/completions` with `Authorization: Bearer <process.env[key_env]>` (the ephemeral
  per-match token). The harness passes the URL and key variable name through the child process environment, never
  through `game_config.json`, `profiles/`, traces, logs or replays. The child game's environment has real cloud
  provider keys stripped (`OPENROUTER_API_KEY`, `OPENAI_API_KEY`, `ANTHROPIC_API_KEY`, `GEMINI_API_KEY`,
  `GOOGLE_API_KEY`), as are unrelated secret-looking variables and profile-validation subprocesses. A brokered seat
  receives only its exact broker `key_env` (and the contract's non-secret `CIRCUIT_BROKER_URL` /
  `CIRCUIT_BROKER_MATCH_ID`); a direct seat such as `circuit/matches/hosted.json` keeps only the exact `key_env` it
  names (`ANTHROPIC_API_KEY`) while every other cloud key is stripped. Without `seat.server`, standalone BYOK
  settings and the service's usual address/key variable still apply when launched directly. Keys are read only
  from the environment.
- **`llama_server`** without a `base_url` takes a model from the game's catalog, or a `.gguf` file in its local models
  folder, and starts a server for it. `omlx` and `openai_compat` use `base_url`, or port 8000 on this machine.
- **`server.key_env`** in the seat names the environment variable with the key. No key is ever written down.

**Coaching live:** `"coach": "person"` beside a model contestant lets
someone at the screen give it orders during the match, typed, clicked or spoken. Whoever plays or coaches sees neither
through the rival's fog nor into its thoughts.

## Save to Circuit

In the standalone match setup, a model or bot-profile slot has **Save to Circuit**. It opens a small form for the
entrant's name, maker, story, Core Soul and optional Neon Brass addendum (prefilled from an ad-hoc slot's orders or a
saved profile's prompt) and writes `circuit.save-to-circuit/v1` JSON under `user://circuit-exports/` (on macOS,
`~/Library/Application Support/Godot/app_userdata/Neon Brass/circuit-exports/`). `game/ai/save_to_circuit.gd` is the
testable serializer (`game/ai/dev/save_to_circuit_tool.gd --input=<form.json>` prints it); its payload has no keys,
tokens, endpoint URLs or environment-variable names, so `circuit promote <file>` accepts it. Adapters:
Anthropic, OpenAI, Google (`gemini` maps to `google`), OpenRouter, Ollama, oMLX/MLX, llama-server and OpenAI-compatible.

## Rules

| Rule | Values | Default |
|---|---|---|
| `ruleset` | `v2` (Depth), `v1` (Rush) | `v2` |
| `map` | `new` (made from the match's seed, nobody has played on it; an experiment, not shown to be fair, so for standings only in pairs with changed starts: [generated-maps.md](generated-maps.md)), `new-small`, `new-large`, `new-huge`, `pool` (the seed picks one of the known maps), or a map's name | `pool`; v1 plays its own map |
| `teams` | `none`, `2v2` (four seats, v2 only) | `none` |
| `airships` | `on` or `off` ([airships.md](airships.md)), v2 only | `off` |
| `friction` | `off`, `low`, `medium`, `high` ([friction.md](friction.md)), v2 only | `off` |
| `thinking_cost` | `off` (wall-clock seconds on this machine) or `tokens` (generated tokens at a fixed rate; [harness.md](harness.md) Scheduling, #119) | `off` |
| `max_ticks` | 20 ticks to the second; when they run out, the healthier headquarters wins | `72000`, an hour |

`turn_seconds` is the longest a model may think over one answer, from 1 to 120.

## What the events say

- **Thoughts** are seen by the player who has them. A model reads its own last ones back as notes, and nobody else's.
- **Allies** share what they see, so both are in `sees` when something happens in either's sight. Orders and thoughts stay
  with the seat that has them.
- **Orders** are seen by the seat that gave them. In the fog of war the rival sees only what comes of an order, so what
  happens on the map is told separately, as a `fact`: a building finished, a unit lost, a mast taken. Who could
  see it is asked of the simulation at that moment.
- **There is no speech.** The two players cannot talk to each other. A coach's order is a fact, `coach`,
  with the coach's own words in `data.note`.
- **A turn without a usable answer** is marked `"by": "game"`: the last orders stand. In the result it counts as `missed`,
  and as `excused` too when the model could not be reached or its service failed.
- **When a person plays or coaches,** the file is written after the match, because reading it would lift the fog.

`verify` plays the replay again without asking a model, and compares the final state, the winner, every order, and
everything that happened on the map with who saw it. `circuit.json` names `"verify_from": ["replay.json"]`, and for a
Circuit match the replay's config omits each seat's server, key variable, private strategy/orders and seat settings
(temperature, max_tokens, effort), so a shown match can be checked elsewhere without them.

## Places and scores

A seat's `place` is 1 to 4; allies share one, and so do equals (2 on 2 ends 1, 1, 3, 3). `score` is the share of its rivals
a seat finished ahead of, half for a rival it drew with, so whoever wins has 1.0.

## Good to know

- **Thinking time is real time by default.** A model is charged the time its answer took on this machine, so a busy
  computer makes every model on it play worse. Compare contestants from matches played under like conditions;
  `think_seconds` and `turns` show what each one got. The opt-in rule `thinking_cost: "tokens"` charges generated
  tokens at a fixed rate instead, independent of machine load (rates and fallbacks in [harness.md](harness.md)).
- **The clock differs with and without a window,** and the result says which it was: `charged` or `live`. The league rates
  charged matches only. `run` stops the game for an answer and then charges for it, so two
  models on one computer do not get in each other's way. In a window the game runs on while both think at once.
- **The seed fixes the map and the dice, not a model's answers.** Each shot takes the next throw of the same dice, so a
  different move changes the luck of everything after it; `circuit.json` says so with `"seed_fixes": "setup"`. Two matches between models from one seed differ. The
  replay is what repeats a match.
- **`version` in `circuit.json`** goes up when the same match file would play out differently or its files change form.
