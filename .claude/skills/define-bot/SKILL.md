---
name: define-bot
description: Define a Neon Brass bot as a profile file (its model plus its strategy prompt), validate it, and play it against another bot. Use when asked to create, write, change, compare or test a bot, a bot profile or an AI player for Neon Brass, or to compare models or prompts in the game.
---

# Define a Neon Brass bot

A bot is one Markdown file in `game/ai/profiles/`: its settings (name, model, optional controller settings) between two
`---` lines, then the strategy prompt. The game lists every profile in match setup. `harness/profiles.py` plays
profiles against each other by name. The format is defined in `docs/profiles.md`, which is the authority if this
skill and that doc ever disagree.

Run every command from the repository root.

## 1. Pick the model

- **A catalog model:** use its `id` from `game/ai/data/model_catalog.json`. To list the ids:
  `python3 -c "import json; [print(m['id'], m['backends']) for m in json.load(open('game/ai/data/model_catalog.json'))['models'] if not m.get('placeholder')]"`.
  Set `backend: llama_server` or `backend: ollama`; the entry's first backend is the default.
- **A GGUF already on this machine:** `model: local:<file.gguf>`. The file must be in the game's local models folder,
  which `docs/setup.md` describes.
- **A server on the network:** `model: openai_compat:<model>` plus `base_url: http://host:port/v1`.
- **A remote API:** `model: remote:anthropic:claude-sonnet-5-5`, or `remote:openai:<model>` or
  `remote:openrouter:<model>`, plus `api_key_env: <ENV_VAR_NAME>`.
  - Remote models are **paid per decision**.
  - Only ever write the env var's name; the repository is public.

## 2. Write the file

Write `game/ai/profiles/<name>.md`. The name must match the file name: lowercase letters, digits, `.`, `_` and `-`.

```markdown
---
name: gemma-turtle
model: gemma4-e2b
backend: llama_server
description: Gemma 4 E2B told to defend first and win late.
---
Defend first. Keep 12 workers on brass and build a second barracks before you attack.
Hold your army next to your hq until you have about 15 units, then attack their hq with all of it.
If they attack you early, pull every unit back to defend.
```

Settings you may add:

| Setting | Values |
|---|---|
| `mode` | `strategy` (the default with a prompt), `benchmark` (no prompt), or `coached` |
| `decision_interval` | Ticks to wait after a turn without `wait()`, 1 to 200 |
| `max_think_ms` | 1000 to 120000 |
| `temperature` | 0 to 2 |
| `base_url` | The server to call |
| `api_key_env` | Remote models only: the env var's name |

Rules for the prompt:
- **Keep it at 600 characters or less, about 150 tokens.** A longer prompt is rejected; the cap keeps both sides on an
  equal footing.
- **Write it as a player's orders.** Say what to build, when to attack, and what to do when attacked. Use the game's
  words: brass, workers, infantry, tanks, barracks, factory, hq. Ruleset v2 adds antiarmor, siege, drones, depots,
  turrets, labs, doctrines and Neon Masts.
- **Do not restate the rules.** The system prompt already has them.
- **You cannot change the system prompt, and must not try.** Every profile plays with the rules-only eval seat's
  system prompt; the profile's prompt is added to each user message as the player's ORDERS. That keeps profiles
  comparable with each other and with the evals.
- **To compare a prompt against no prompt,** write two profiles on the same model, one with an empty body.
- **Notes for people go in `<!-- comments -->`.** They are not sent.

## 3. Validate it

```sh
python3 harness/profiles.py validate game/ai/profiles/<name>.md
```

- Exit 0 means the file is valid. The command prints the controller config the bot will play with: check its model,
  `mode` and `strategy`.
- Otherwise it prints what is wrong and exits 1. Fix the file and run it again.

```sh
python3 harness/profiles.py list
```

This shows every profile the game loads, and every file it skipped, with the reason. Your profile must be listed;
it must not appear under SKIPPED.

## 4. Play it against another bot

```sh
python3 harness/profiles.py match <name> scripted:easy --max-ticks 6000      # quick check: 2 short games
python3 harness/profiles.py match <name> <other-profile> --seeds 3           # 6 full games, both faction orders
python3 harness/profiles.py league <a> <b> <c> scripted:normal --seeds 2 --ruleset v2
```

- **Opponents:** any profile name, or `scripted:easy|normal|hard`.
- **Results:** a table of wins per seat, labelled `profile:<name>`, and a head-to-head line per pairing.
  - Traces and `stats.json` are under `traces/<batch_id>/`.
  - Read the PLAN lines in the traces (the decision records' `thinking`) to see whether the model followed its
    prompt.
- **What the run needs, by model:**
  - **A llama-server model:** the harness starts a llama-server for each profile whose GGUF is on disk. If the GGUF is
    missing, the error names the file. Download it from match setup (pick the profile and press **Get model**), or
    choose a model that is on disk. Do not start large downloads unless you were asked to.
  - **An Ollama model:** the Ollama app must be running, with the model pulled.
  - **A remote model:** the harness refuses it unless you pass `--allow-paid`. **Pass it only when the person you work
    for asked for that paid run.**
- **Local runs use the GPU,** and in fast mode thinking time is game time. Do not run other heavy work, or two local
  runs, at the same time.

To watch it play in the game, run `scripts/play.sh --spectate --p0=profile:<name> --p1=scripted:normal`. Or open
**Play** and set a slot's Controller to **Bot profile**.

## 5. Finish

- Run the AI tests if you changed anything beyond a profile file:
  `godot --headless --path game -s res://ai/tests/run_all.gd`. `test_profiles.gd` loads every shipped profile and
  fails if one is invalid.
- Commit the profile file only if you were asked to add it to the repository. A personal profile can live in the
  game's `user://profiles` folder instead; `docs/profiles.md` gives its path.
- When you report results, name both profiles, the seeds, the ruleset and the win counts. Two games is a smoke test,
  not a comparison.
