# Bot profiles: a bot is a text file

*Issue #57. Code: `game/ai/bot_profiles.gd` (parsing and validation), `game/ai/profiles/` (the shipped profiles),
`game/ui/match_setup.gd` (the Bot profile controller), `game/runner/cli.gd` (`--p0=profile:<name>`),
`game/ai/dev/profiles_tool.gd` and `harness/profiles.py` (the harness). The agent skill is
[`.claude/skills/define-bot/SKILL.md`](../.claude/skills/define-bot/SKILL.md).*

A bot profile is one small Markdown file that holds a model and a strategy prompt. The game lists every profile in
match setup; the harness plays them against each other by name. You can compare:
- one model with and without a prompt;
- a local model against a network model, with the same prompt;
- a fine-tune against its base model.

Anyone can write a profile, including an agent.

```markdown
---
name: qwen3-rusher
model: qwen3-1.7b
backend: llama_server
description: Qwen3 1.7B told to rush with infantry.
---
<!-- Notes for people go in comments like this one; they are not sent. -->
Rush. Keep 6 to 8 workers on brass, build a barracks as soon as you can afford one and a
second one soon after. Train infantry nonstop. Attack their hq with your whole army once
you have 6 infantry, then keep sending every new unit.
```

The settings sit between the two `---` lines. Everything after the second `---` is the prompt.

## What a profile can and cannot change

A model player gets four things (see [orders.md](orders.md)): the rules, the model, the player's strategy and the
game state. A profile sets two of them:
- **the model**: any model the game can talk to;
- **the strategy**: the prompt.

The rules stay fixed. Every profile plays with the rules-only system prompt that eval seats and training rows use:
`prompt: rules`, the PLAN line, 12 commands, no advisor. A profile cannot set these, so its system prompt and
`system_hash` are the same for every profile, every model and both sides. Results stay comparable with each other and
with the evals.

The prompt reaches the model in strategy mode (`AiOrders`). It goes in the ORDERS block at the top of every user
message and never in the system prompt. A profile with no prompt plays benchmark mode, which is exactly the eval seat.

`game/ai/tests/test_profiles.gd` checks both rules:
- each shipped profile's system prompt equals the eval seat's, in both rulesets, with the same `system_hash`. For v1 it also equals the sha256 recorded in [orders.md](orders.md) (`bead8d586d568d53`);
- with the ORDERS block removed, the user message is the eval seat's, byte for byte.

## Settings

| Setting | Required | Meaning |
|---|---|---|
| `name` | yes | Must match the file name (`qwen3-rusher` lives in `qwen3-rusher.md`). Lowercase letters, digits, `.`, `_`, `-`; up to 48 characters. Match setup, `--p0=profile:<name>` and the harness use it. |
| `model` | yes | What plays. See [Models](#models). |
| `backend` | no | Catalog ids only: `ollama` or `llama_server`, and the entry must list it. Default: the entry's first backend. |
| `base_url` | no | The server to call, e.g. `http://192.168.1.20:8000/v1`. Default: the backend's local address. When this is set, the harness starts no server for the profile. |
| `api_key_env` | no | Remote models only. The **name** of the environment variable that holds the key, e.g. `ANTHROPIC_API_KEY`. A key itself is refused: the repository is public. |
| `mode` | no | `strategy` (the default with a prompt), `benchmark` (the default without one), or `coached`. Coached is strategy plus live orders from the match's thinking card. `benchmark` with a prompt is an error, because the prompt would be ignored. |
| `decision_interval` | no | Ticks to wait (1 to 200) after a turn in which the model did not call `wait()` (the controller's `default_wait_ticks`). |
| `max_think_ms` | no | 1000 to 120000. A call that takes longer is cut off, and that turn issues no commands. Default 20000 for local models, 30000 for remote. In fast mode, thinking time costs game time. |
| `temperature` | no | 0 to 2 (default 0.4). |
| `max_tokens` | no | Whole number of 1 or more; the reply token budget (backend default when unset). |
| `description` | no | One line, up to 160 characters, shown in match setup. |

Lines starting with `#` are comments, and so is anything after ` #` on a line. Put a value in quotes to keep a `#`
in it. Any setting not in this table is an error, so a typo such as `modle:` cannot pass silently.

## Models

| `model:` | Plays on | Example |
|---|---|---|
| a catalog id (`game/ai/data/model_catalog.json`) | Ollama or llama-server (`backend`), with the catalog's tag or GGUF | `qwen3-1.7b`, `gemma4-e2b` |
| `local:<file.gguf>` | llama-server, with a GGUF from the game's local models folder (see [setup.md](setup.md)) | `local:gemma-4-E2B_q4_0-it.gguf` |
| `ollama:<tag>` | Ollama, any tag | `ollama:qwen3:1.7b` |
| `llama_server`, `mlx:<model>`, `openai_compat:<model>` | an OpenAI-compatible server at `base_url`, on this machine or on the network | `openai_compat:qwen3` + `base_url: http://10.0.0.5:8000/v1` |
| `remote:<provider>:<model>` | a remote API, **paid per decision** | `remote:anthropic:claude-sonnet-5-5`, `remote:gemini:gemini-4-hydrogen` |

The game knows four remote providers, so their profiles need no endpoint settings. `api_key_env` defaults to the
provider's own variable:

| Provider | Key env var | URL | Example `model:` |
|---|---|---|---|
| `anthropic` | `ANTHROPIC_API_KEY` | the Anthropic API (Messages) | `remote:anthropic:claude-sonnet-5-5` |
| `openai` | `OPENAI_API_KEY` | `https://api.openai.com/v1` (Responses) | `remote:openai:gpt-6.2-sol` |
| `gemini` | `GEMINI_API_KEY` | `https://generativelanguage.googleapis.com/v1beta/openai` | `remote:gemini:gemini-4-hydrogen` |
| `openrouter` | `OPENROUTER_API_KEY` | `https://openrouter.ai/api/v1` | `remote:openrouter:anthropic/claude-sonnet-5.5` |

For any other provider, give its `base_url` and `api_key_env`. A Gemini bot, for example:

```markdown
---
name: gemini-turtle
model: remote:gemini:gemini-4-hydrogen
description: Gemini 4 Hydrogen told to defend first (paid).
---
Defend first. Keep 12 workers on brass and build a second barracks before you attack.
```

`python3 harness/profiles.py validate <file>` checks it. Which API each provider is called through, and why, is in
[ai.md](ai.md) (Remote providers).

A profile is **local** when its model runs on this machine and **network** otherwise. Match setup and
`profiles.py list` show which.

## The prompt

- The prompt is sent as written, with these changes:
  - runs of whitespace collapse to one space;
  - `<!-- comments -->` are dropped.
- **Cap: 600 characters, about 150 tokens.** This is the same cap as a player's strategy ([orders.md](orders.md)). It
  keeps the two sides on an equal footing and keeps turns fast. A longer prompt is an error, not a silent cut.
- Write it as a player's orders:
  - Say what to build, when to attack, and what to do when attacked.
  - Use the game's own words (brass, workers, infantry, barracks, hq). In ruleset v2, you can also mention depots,
    turrets, labs, doctrines, siege, drones and Neon Masts.
  - Restating the rules is wasted space: the system prompt already has them.
- The model is told to follow its orders when the rules allow, and to say in its PLAN line why if one cannot be done.
  Read the PLAN lines (thinking cards or traces) to see whether it took the prompt on.

## Where profiles live

| Folder | What |
|---|---|
| `game/ai/profiles/` (`res://ai/profiles`) | Profiles in the repository. They ship with the exported app (its export filter includes `*.md`). |
| `user://profiles` | The player's own profiles. From the repo on macOS that is `~/Library/Application Support/Godot/app_userdata/Neon Brass/profiles`. |

The game reads both folders each time match setup opens, so a new file appears without a restart.
- A file that fails to parse is skipped. Match setup names it and the reason in its warning line, and the log has a
  warning too. The game never crashes on a bad file.
- If two files use the same name, the first one loaded wins and the second is reported. The repository folder is
  read first.

The shipped profiles form a two-by-two (model × prompt):

| | No prompt | Rush prompt |
|---|---|---|
| **Local**: Qwen3 1.7B on llama-server | `qwen3-plain` | `qwen3-rusher` |
| **Network**: Claude Sonnet 5.5 (paid) | `sonnet-plain` | `sonnet-rusher` |

`qwen3-rusher` and `sonnet-rusher` share the same prompt.

## Save to Circuit

A model or bot-profile slot in match setup has **Save to Circuit** (docs/circuit.md). It exports the ad-hoc bot as a
portable `circuit.save-to-circuit/v1` JSON file under `user://circuit-exports/` for `circuit promote <file>`: the
form takes a name, maker, story, portable Core Soul and optional Neon Brass addendum. Keys, tokens, local endpoints
and environment-variable names are never written. `game/ai/save_to_circuit.gd` holds the serializer and its
`assert_no_secrets` check.

## In the game

In **Match setup** (Play, or Spectate AI vs AI), set a slot's **Controller** to **Bot profile** and pick one from
**Profile**. Under the menu, the slot shows:
- the profile's description, model, backend and mode;
- whether the model is local or network, and whether it is paid;
- the exact prompt, with a token estimate;
- the file the profile came from.

The model picker and the orders form are hidden, because the profile already says what they would.
- **Catalog model or `local:` file:** the slot shows the usual install state and **Get model** / **Start server** button,
  and START launches llama-server for a downloaded GGUF, as it does for a Local LLM slot.
- **Remote profile:** the slot shows the key fields. The env var comes from the profile; a pasted key stays in memory.

In the match, the thinking card's subtitle starts with the profile's name. The strategy line shows its prompt.

From the command line, `--p0=` / `--p1=` take `profile:<name>`, both headless and rendered:

```sh
godot --headless --path game -s res://runner/cli_main.gd -- --match=default --p0=profile:qwen3-rusher --p1=scripted:easy
scripts/play.sh --spectate --p0=profile:qwen3-rusher --p1=profile:qwen3-plain
```

An unknown or invalid profile stops the match with the reason. It does not fall back to another controller.

## In the harness

```sh
python3 harness/profiles.py list                                   # every profile, and the files skipped and why
python3 harness/profiles.py validate game/ai/profiles/my-bot.md     # exit 0 when valid; prints the controller config
python3 harness/profiles.py match qwen3-rusher qwen3-plain          # both faction orders, 1 seed: 2 games
python3 harness/profiles.py league qwen3-plain qwen3-rusher scripted:easy --seeds 3 --ruleset v2
```

A seat is a profile name, or `scripted[:easy|normal|hard]` as a baseline.
- **What `match` and `league` run:** they write a `run_batch.py` batch to `traces/<batch_id>/batch.json` and run it.
  The batch is a round robin; each seed is played in both faction orders, on training seeds only.
- **What they print:** run_batch's results table, with each seat labelled `profile:<name>`, then a head-to-head line
  per pairing.
- **Where the results go:** traces, replays, `manifest.json` and `stats.json` land next to the batch.

How each kind of model is served:
- **llama-server models**: each profile on llama-server with a GGUF on disk gets its own llama-server for the run,
  on ports from 18090 up. That covers a downloaded catalog model and a `local:` file. Because every profile has its
  own server, neither side waits on the other's requests.
  - A profile with `base_url` uses that server as it is.
  - A missing GGUF is an error that names the file.
- **Ollama models** need the Ollama app running, with the model pulled.
- **Remote models** cost money for every decision, so `match` and `league` refuse them without `--allow-paid`. Run one
  only when the person you work for asked for that run.

Options:

| Option | Default | What it does |
|---|---|---|
| `--seeds N` | 1 | Seeds per pairing. |
| `--seed-start` | 1 | First seed. |
| `--ruleset` | `v1` | `v1` or `v2`. |
| `--max-ticks` | 36000 | Game length cap. |
| `--map` | | Map to play. |
| `--parallel` | | Matches at once. |
| `--out` | `traces/` | Output folder. |
| `--batch-id` | | Name of the batch and its folder. |
| `--dry-run` | | Write the batch and list its games without playing. |
| `--dir <folder>` | | Read profiles from these folders instead of the game's. Repeatable. |

A real run on 2026-12-13, an M4 Mac with 16 GB:
- **Setup:** `gemma-rusher`, a profile on `local:gemma-4-E2B_q4_0-it.gguf` with a rush prompt, against
  `scripted:easy`, at 2400 ticks.
- **Run:** the harness started llama-server on port 18090 and played 2 of 2 games, at about 2.2 s per decision.
- **Model's response:** its PLAN lines took the orders on, for example "…then queue infantry as per the rush
  strategy".

## Records

- **Controller config.** A profile seat's controller config carries `"profile": "<name>"`.
  - Traces (`match_start.controllers`) record it, along with the full model, mode and strategy.
  - The controllers themselves ignore the key.
- **Decision records:** carry `prompt_meta.orders_mode` and the `orders_block` ([orders.md](orders.md)).
- **Training export:** `halo_export.py` skips decisions made with an ORDERS block unless `--include-orders` is given.
  So by default:
  - games of profiles that have a prompt add no rows to training data;
  - games of plain profiles do, because they are benchmark seats.

## Tests

```sh
godot --headless --path game -s res://ai/tests/run_all.gd           # test_profiles.gd: format, validation, models, folders, CLI, prompt invariants
python3 -m unittest discover -s harness/tests -t harness/tests       # test_profiles.py: seats, batches, paid guard, servers; with Godot, an
                                                                      # end-to-end match against a mock model that checks where the prompt went
godot --path game --resolution 1600x900 -s res://ui/dev/profiles_check.gd -- --out=/abs/dir   # match setup through its controls, with screenshots
```
