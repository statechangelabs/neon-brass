# AI lane (`game/ai/`)

Controllers that play Neon Brass through the same §5 tool schema a human uses:
a scripted bot (easy/normal/hard, and the [Warlord](warlord.md)) and LLM controllers for local and remote models.
The runner (`game/runner/`) schedules them; this lane never touches sim state.

All commands below run from the repo root. Run `godot --headless --path game --import` once
after a fresh checkout so `class_name`s resolve.

## Quick commands

| What | Command |
|---|---|
| Unit tests (tools, reasoning, prompt, bot, catalog, mock LLM servers) | `godot --headless --path game -s res://ai/tests/run_all.gd` |
| Bot vs bot on the real sim | `godot --headless --path game -s res://runner/cli_main.gd -- --match=default --p0=scripted:hard --p1=scripted:normal --f0=hackers --f1=suits --seed=1` |
| LLM vs bot on the real sim | `godot --headless --path game -s res://runner/cli_main.gd -- --match=default --p0=llm:ollama:qwen3:1.7b --p1=scripted:easy --time-mode=fast --max-ticks=12000` |
| One LLM decision on a fixture | `godot --headless --path game -s res://ai/dev/llm_smoke.gd -- --backend=ollama --model=qwen3:1.7b` |
| Detect local backends | `... llm_smoke.gd -- --detect` |
| Pull an Ollama model (streamed progress) | `... llm_smoke.gd -- --pull=qwen3-4b` |
| Download a GGUF (resumable) and serve it with llama-server | `... llm_smoke.gd -- --download=gemma3-1b --serve` |
| In-game model picker check through the real UI (window needed; screenshots + JSON) | `godot --path game --resolution 1600x900 -s res://ai/dev/picker_check.gd -- --model=qwen3:1.7b --watch=300` (shots go to `user://picker_check/`, or `--out=DIR`) |
| Bot vs bot on the AI-lane fake world | `godot --headless --path game -s res://ai/dev/bot_match.gd -- --p0=hard --p1=normal --world=fake` |
| Regenerate `game/ai/tools.json` | `godot --headless --path game -s res://ai/dev/export_tools.gd` |

`llm_smoke.gd` flags: `--backend=ollama|llama_server|mlx|openai_compat|remote_api`, `--model`,
`--base_url`, `--provider=anthropic|openai|gemini|openrouter`, `--api_key_env=VAR`, `--api=responses|chat`, `--fixture=early_game|mid_game|under_attack`,
`--faction`, `--runs=N`, `--max_think_ms`, `--think=true|false`, `--native_tools=true|false`, `--json`.
Exit 0 means at least one valid command, 1 means the model answered with nothing valid, 2 means a connection or config error.

## Files

| File | Role |
|---|---|
| `controller.gd` | `Controller` base (§8): `decide(obs, ctx)`, `prepare()`, `cancel()`, `shutdown()`, `thinking_partial` signal |
| `controller_factory.gd` | `AiFactory.create(cfg, player, faction := "")`, the runner's entry point (§15) |
| `tools.gd`, `tools.json` | One table drives the OpenAI and Anthropic tool schemas, the text tool list and validation/normalisation (`validate`, `validate_batch`). `tools.json` is generated and a test checks that it matches the table. |
| `scripted_bot.gd` | `ScriptedBot`, easy/normal/hard, uses only `observe()` data; hands v2 observations to `scripted_bot_v2.gd` |
| `scripted_bot_v2.gd` | The ruleset v2 bot: levels, presets, adaptive mode (see "Ruleset v2") |
| `tools_v2.json` | The v2 tool schema (spec-v2 §8), generated like `tools.json` |
| `llm_controller.gd` | `LlmController`: prompt, chat, reasoning extraction, repair, validation, rolling notes |
| `llm/*.gd` | Async clients: `ollama_client` (`/api/chat`, NDJSON), `openai_client` (llama-server, MLX, any OpenAI-compatible server; SSE), `anthropic_client` (Messages API) |
| `net/ai_http.gd` | Polling HTTPClient wrapper: streaming lines/chunks, abort, timeout, redirects, Range resume |
| `prompt.gd` | Prompts. Lite (default): short system prompt with a build-order cheat sheet and a plain-text state. Full: JSON observation. Both include the spec's think-time rule verbatim, `ctx.last_results` and `Notes`. |
| `advisor.gd` | Stateless advisor for lite prompts. From one observation it suggests numbered, valid next commands (opener, macro, defend, attack wave). |
| `reasoning.gd` | Thinking capture and fallback tool-call parsing: native, `<tool_call>` tags, fenced JSON, bare JSON |
| `repair.gd` | Observation-aware fixes for common small-model mistakes. Each repair is logged in `raw.repairs`. |
| `game_rules.gd` | Costs, pop and footprints from `game/data/*.json`, with fallbacks |
| `model_catalog.gd`, `data/model_catalog.json` | Model list with RAM hints, Ollama tags and HF GGUF files |
| `model_downloader.gd` | Backend detection, Ollama pull, GGUF download to `user://models/`, llama-server spawn and stop |
| `dev/` | Fixtures, fake world, match driver, CLIs |
| `tests/` | Test suites, plus an in-process mock HTTP server for client tests |

## Controller configs

Use runner shorthand (`scripted:hard`, `llm:ollama:<model>`, `remote:<provider>:<model>` or `llm:remote:<provider>:<model>`, `remote_api:<model>`, `profile:<name>`, `scenario:naive`) or a full dict in the match config. A bot profile ([profiles.md](profiles.md)) is a file in `game/ai/profiles/` that names a model and a strategy prompt; it resolves to one of these dicts with the rules-only eval seat's settings:

```json
{"type": "scripted", "level": "hard"}
{"type": "llm", "backend": "ollama", "model": "qwen2.5:7b-instruct", "max_think_ms": 20000}
{"type": "llm", "backend": "llama_server", "base_url": "http://127.0.0.1:8080", "model": "local"}
{"type": "llm", "backend": "mlx", "base_url": "http://127.0.0.1:8080", "model": "mlx-community/..."}
{"type": "remote_api", "provider": "anthropic", "model": "claude-sonnet-5-5", "api_key_env": "ANTHROPIC_API_KEY"}
{"type": "remote_api", "provider": "openai", "model": "gpt-6.2-sol", "api_key_env": "OPENAI_API_KEY"}
{"type": "remote_api", "provider": "gemini", "model": "gemini-4-hydrogen", "api_key_env": "GEMINI_API_KEY"}
{"type": "remote_api", "provider": "openrouter", "model": "anthropic/claude-sonnet-5.5", "api_key_env": "OPENROUTER_API_KEY"}
{"type": "remote_api", "provider": "openai", "base_url": "https://...", "model": "...", "api_key_env": "OPENAI_API_KEY"}
```

The last line is any other OpenAI-compatible host (a profile may name its own provider word, `base_url` and
`api_key_env`).

Optional LLM keys:
- `prompt`: `lite` (default) or `full` (the JSON observation prompt)
- `advisor` (lite, default true): show numbered advisor suggestions
- `advisor_pick` (default true): the model can issue suggestions by writing `USE 1,3` instead of writing each call
- `max_commands` (lite default 6, full 12)
- `plan` (lite, default true): the reply must start with `PLAN: <1-2 sentences of strategy>`. The reply text streams into the thinking panel; see "Strategic thinking in lite mode" below.
- `think` (bool; on local backends lite mode defaults to false, and `max_tokens` to 384)
- `native_tools` (force true or false)
- `repair` (default true)
- `default_wait_ticks`
- `temperature`
- `num_ctx`
- `effort` (Anthropic, default `low`); `reasoning_effort` (OpenAI default `low`, Gemini default `low`, OpenRouter and
  other hosts: sent only when set)
- `api` (`responses` or `chat`): which OpenAI API a `provider: openai` seat uses. The default is the Responses API on
  api.openai.com and Chat Completions on any other `base_url`.
- `mode` (`benchmark` default, `strategy`, `coached`), `strategy` (text or `{fields, notes}`), `orders` (coached: `[{tick, text}]`): the player's own strategy and live orders, sent in an ORDERS block at the top of the user message and never in the system prompt. See [orders.md](orders.md).

API keys are read only from the environment variable named by `api_key_env`, never from config files.

### Remote providers

A Remote API seat (match setup, a bot profile, `--p0=llm:remote:<provider>:<model>`) plays on one of four providers.
`game/ai/llm/providers.gd` is the one table behind all of them: key variable, endpoint, client, built-in model list.

| Provider | Key env var | Client and endpoint |
|---|---|---|
| `anthropic` | `ANTHROPIC_API_KEY` | Messages API, `https://api.anthropic.com/v1/messages` |
| `openai` | `OPENAI_API_KEY` | Responses API, `https://api.openai.com/v1/responses` |
| `gemini` | `GEMINI_API_KEY` | OpenAI-compatible Chat Completions, `https://generativelanguage.googleapis.com/v1beta/openai/chat/completions` |
| `openrouter` | `OPENROUTER_API_KEY` | Chat Completions, `https://openrouter.ai/api/v1/chat/completions` |

**Built-in model lists** (#77), checked against each provider's docs on **2026-12-14** (`Providers.CHECKED`): the
current chat models that take tool calls, by the name the provider gives them. The first one is the default, which
match setup preselects.

| Provider | Built-in list (default first) | Checked against |
|---|---|---|
| Anthropic | Claude Sonnet 5.5 `claude-sonnet-5-5` (balanced), Claude Haiku 5.5 `claude-haiku-5-5`, Claude Opus 5.5 `claude-opus-5-5`, Claude Fable 5.2 `claude-fable-5-2` | the models overview ("all current models support ... tool use") and the deprecations page |
| OpenAI | GPT-6.2 Sol `gpt-6.2-sol` (balanced), GPT-6 Luna `gpt-6-luna`, GPT-6.1 Terra `gpt-6.1-terra`, GPT-6.3 Astra `gpt-6.3-astra` | the models page and each model's page (function calling on the Responses API) |
| Google Gemini | Gemini 4 Hydrogen `gemini-4-hydrogen` (balanced), Gemini 3.5 Flash-Lite `gemini-3.5-flash-lite`, Gemini 3.8 Flash `gemini-3.8-flash`, Gemini 4 Neon `gemini-4-neon`, Gemini 4 Carbon `gemini-4-carbon` | the models page and each model's card ("Function calling: supported"), the deprecations page |
| OpenRouter | Claude Sonnet 5.5 `anthropic/claude-sonnet-5.5` (balanced, the model the Sonnet data was played with), Claude Haiku 5.5, GPT-6.2 Sol, GPT-6 Luna, Gemini 4 Hydrogen, Gemini 3.8 Flash, DeepSeek V4.1 Flash, Grok 4.7, Kimi K3.1 Pro, Qwen4 Max, GLM 5.4, Mistral Large 4 | `/api/v1/models?supported_parameters=tools` |

**The provider's own list.** Once a seat has a key (pasted, or found in its env var), match setup asks the provider
which models that key can use (`game/ai/llm/model_list.gd`) and keeps the ones that can play:

| Provider | List call | Kept |
|---|---|---|
| Anthropic | `GET /v1/models?limit=1000` (`after_id` pages), `x-api-key` + `anthropic-version` | `lifecycle` active; not Mythos (limited availability) |
| OpenAI | `GET /v1/models`, bearer key | `gpt-<n>…` and `o<n>…` chat models with no `shutdown_date`; no image, audio, realtime, TTS, transcription, search, Codex, embedding, moderation or video models; a dated snapshot only when its alias is not listed. The reply has no names, so unknown ids get one from the id (`gpt-6.2-astra` → GPT-6.2 Astra) |
| Google Gemini | `GET /v1beta/models?pageSize=1000` (`pageToken` pages), `x-goog-api-key` | `gemini-…` models with `generateContent`; no image, TTS, live, embedding, robotics or other non-chat models |
| OpenRouter | `GET /api/v1/models?supported_parameters=tools`, bearer key | `tools` in `supported_parameters`, serves `/api/v1/chat/completions`, text in and out, no `expiration_date`, no `:batch` variant |

The list shows the built-in models it found first (under "Suggested", with their notes), then the rest newest first
("More models"; on OpenRouter, one group per vendor: Anthropic, OpenAI and Google, then A–Z). A list longer than 20
models gets a Find field that filters by name, vendor or id (OpenRouter's has a few hundred). If the call fails (a
rejected key, no connection, a reply that is not a model list) or keeps nothing, the seat shows the built-in list and
the line under the picker says why. The key goes only into the request's header, never into a URL, a log, a trace or a
file; the result is cached for the screen under the provider and a hash of the key.

**Any other model id.** "Custom model id…" at the bottom of the list shows the Model id field, for an id the list does
not have. Bot profiles (`remote:<provider>:<model>`) and the CLI shorthands take any id, as before.

Which client, and why:
- **Anthropic: native.** The Messages API client (`anthropic_client.gd`) was already in place: adaptive thinking with
  summaries for the thinking panel, the system prompt cached.
- **OpenAI: native, the Responses API** (`openai_responses_client.gd`). OpenAI's docs say Chat Completions takes
  function calls from its current models only in some cases: not at all from GPT-6 Astra or GPT-6.1 Sol, and from
  GPT-6 Luna only with `reasoning_effort: none`. The Responses API takes them from every model and returns reasoning
  summaries, which the thinking panel shows. Each call sends `store: false`, `reasoning.effort` `low` and
  `reasoning.summary` `auto`, with no temperature unless the config sets one. An organization that may not receive
  summaries gets a 400; the client then asks again without them for the rest of the match. A `provider: openai` seat
  with another `base_url` keeps Chat Completions, so OpenAI-compatible hosts (Nebius and the like) play as before.
- **Gemini: its OpenAI-compatible endpoint** (`openai_client.gd`). It covers what a seat needs: streaming, tools with
  `tool_choice: auto`, `reasoning_effort` and usage. Thinking cannot be turned off on Gemini 3 and 4, so the seat
  asks for `low`, and `max_tokens` is 8192 because thinking counts toward it. Temperature is left out: Gemini 3.6+
  and 4 ignore it, and Google's guide says to remove it. Gemini's tool support is known, so the seat gets the
  native-tools prompt.
- **OpenRouter: OpenAI-compatible by design** (`openai_client.gd`). Its seats keep the settings the Sonnet data was
  collected with (`harness/batches/sonnet_main_*.json`), so nothing changes for them. The client reads reasoning
  from `delta.reasoning` or `reasoning_details`, and it reports an error that arrives inside a stream (HTTP 200 with
  an `error` chunk) instead of dropping it.

Errors: every client turns an API's error body into one line, `http_<status>: <type/code> <message>`, with key-like
strings masked (OpenAI quotes part of a rejected key). The thinking panel explains it in words: a rejected key (401,
or Gemini's 400 "API key not valid"), no credit (402, or OpenAI's 429 `insufficient_quota`), no access (403), an
unknown model (404, or OpenRouter's 400 "not a valid model ID"), a rate limit (429) and an overloaded API (503 or
529). A seat whose key variable is empty sends no request and reports `missing_api_key`.

All four are tested only against mock servers: `test_llm_clients.gd` checks each provider's request shape, tool calls
and errors, `test_model_lists.gd` each provider's list-models call (path, key header, paging, what is kept, the
merged order, the failures), and `harness/tests/test_remote_providers.py` plays two whole headless matches, one seat
per provider. No real key was used, so the first real match and the first real model list on each provider are still
to come.

Screens: `docs/screens/remote_providers/` (#75) has the provider menu, a Gemini seat with a pasted key, an Anthropic
key pasted under OpenAI, and a spectated match where the Gemini seat plays through a mock while the OpenRouter seat's
key is rejected (`remote_seats_in_match.jpg`). `docs/screens/model_picker/` (#77) has each provider's model list
(`model_list_<provider>.png`, from a mock of its list call; `model_list_anthropic_builtin.png` before a key),
OpenRouter's list searched for "kimi", a custom model id, the seat after Anthropic's list loaded, the line a
failed list call leaves, and the same picker on the Play Online seat page (`online_seat_model_list.png`).

In Match Setup, a Remote API slot takes either a pasted key or an env var name. A pasted key is put into a process-local env var (`NEON_BRASS_API_KEY_P<n>`), and only that name goes into the config, trace and replay. The slot says where its key comes from, and START is blocked while no key is found. Apps launched from Finder or the dock do not see shell exports, so the env var route needs the game started from a shell. Its provider menu sets the key variable and the model list, with the provider's default model picked; a model id the
player types under "Custom model id…" is kept, and a pasted key that clearly belongs to another provider (an `sk-ant-`
key under OpenAI, say) turns the key line amber. The Play Online seat pages (create, join, quick match;
[online.md](online.md)) are this screen with one seat, so their Remote API seat has the same picker and list.
`ui/dev/remote_seat_check.gd` drives all of this through the real controls, the online seat pages included, with a
mock of the four list-models endpoints. When a call fails (no key, 401, 402, 404,
429, refusal), the thinking panel shows the reason in red and the controller backs off with a `wait`: 200 ticks for config or auth errors, 60 for transient ones. The error is also kept in the trace as `raw.error`.

**Local GGUF files (no download).** Any `*.gguf` file, or a symlink to one, in `user://models/local/` (on macOS `~/Library/Application Support/Godot/app_userdata/Neon Brass/models/local/`) shows up in the picker as "<file> · llama-server (local file)". START launches llama-server with it, so models already on disk elsewhere work without copying. Example: `ln -s /path/to/gemma-4-E2B_q4_0-it.gguf ".../Neon Brass/models/local/"`. Gemma 4 E2B (q4_0) checked this way: native tools via `--jinja`, 1.6–4.2 s per lite decision, 4 valid commands per call.

**Scripted teacher prompts (`record_prompt`).** `{"type": "scripted", "level": "hard", "record_prompt": true}` makes the bot also record, on every decision, the lite prompt an LLM in its seat would get (`prompt_meta.system_prompt`, `user_prompt`, `teacher: true`, `prompt_opts`). It uses `LlmController.lite_messages`, the same function the LLM controller calls. The defaults match an imitation target of a PLAN line plus tool calls: `{"native_tools": true, "advisor": true, "advisor_pick": false, "plan": true, "max_commands": 12}`. With `plan` on, the bot turns its reasons for the decision (defend, wave, regroup, build, eco…) into a 1-2 sentence plan in an LLM's words and stores it in `raw.plan` (`ScriptedBot.plan_text`). Turns where it only waits get "Nothing needs new orders right now, so I wait for production." Pass a dict to override the options, and run the trained student with the same options. The bot's play is unchanged (same final hash with and without it), and the match runs about 5% slower. Export with `halo_export.py ... --controller-type scripted --winner-only --skip-wait-only`; the bot's debug line is not exported as reasoning (`--keep-bot-thinking` keeps it).

**PLAN in exports.** `halo_export.py` puts `raw.plan` into the assistant message's `content` as `PLAN: <plan>` for every controller (LLM turns get it from their reply, teacher turns from `plan_text`), so the PLAN is part of the SFT target, followed by the tool calls. If the LLM's visible prose was merged into its thinking, the PLAN line is removed from `reasoning_content` so it is not trained twice. `--no-plan` leaves content empty.

**Grouped units (fixed).** When a side has more than 30 units, the sim groups own units by type (spec §9). The lite state text failed on those groups and came out empty, and the advisor undercounted workers and army, so big late-game LLM prompts had no STATE section. `AiPrompt.own_units()` now expands groups for both. In v2 the sim keeps `own.units` per unit up to `pop_max` (60), so v2 observations are never grouped; the v2 bot's grouped fallbacks (type centres, no per-unit checks) no longer trigger in real games.

The Local LLM model picker lists installed models first (marked ●: in Ollama, or a GGUF already downloaded for llama-server). Installed Ollama models that are not in the catalog are added at the top too.

## Microscenario controller

`scenario_bot.gd`, type `scenario` ([scenarios.md](scenarios.md)): `policy: "script"` plays a scenario's opponent
timeline, `"naive"` is a no-tactics baseline (idle army attack-moves at the goal, idle workers mine) and `"idle"` does
nothing. In a drill, an LLM seat's user message opens with a `SCENARIO` block (`Prompt.scenario_block`: title, brief,
goal, fail conditions, clock, every unit with hp), placed where the ORDERS block goes; it is `""` without a scenario,
so normal prompts are unchanged. Tests: `ai/tests/test_scenario.gd`.

## Scripted bot

The build order is worker, then barracks, then factory. After that it:
- expands workers and spreads them across brass nodes,
- defends buildings within `defend_radius`,
- scouts,
- sends attack waves that regroup, then advance as a blob and retreat when outnumbered,
- focuses the HQ and uses the hijack ability (hard only).

For placement it prefers the sim's `obs.available.build_spots`, which are already checked against terrain and explored tiles. If there are none, it falls back to its own ring search. It targets `obs.map.enemy_start` until it sees the enemy HQ.

The bot reads `ctx.last_results`, the runner's submit results for its previous decision:
- `cant_afford` sets an exact cost floor, parsed from the "costs N" detail.
- `bad_placement` moves it to the next spot at once.
- `no_ability` stops hijack attempts.

Without `ctx.last_results` (older runners) it falls back to inferring failures from the observation.

| Level | Decides every | Workers | Barracks | First wave | Extras |
|---|---|---|---|---|---|
| easy | 40 ticks | 8 | 1 | 8 units at 6:00 | no regroup |
| normal | 20 ticks | 12 | 2 | 8 at 4:00 | regroup, focus HQ |
| hard | 10 ticks | 16 × 8/carry (Suits 13) | 3 (+2 factories) | 10 at 3:00 (Hackers 14) | value-based army comparisons, hijack, attacks with a 1.2× value advantage |

The hard-only flags in `LEVELS.hard` are:
- `value_compare`: the "strong enough", "outnumbered" and retreat checks compare brass value, not unit counts, because Suits field fewer and pricier units. "Maxed" counts fielded pop only, since `obs.resources.pop` includes queued units.
- `carry_scaled_workers`
- `tank_pref`: off, because it measured worse.
- A per-faction override, for any of the five sides: `"hackers": {"first_wave": 14, "wave_growth": 2}`.

A controller config can override any level parameter, for sweeps. For example: `{"type": "scripted", "level": "hard", "tune": {"suits": {"workers": 14}}}`.

Results on the real sim, on the district_one map with lead's 'mid' Enforcer stats (hp 105, dmg 11, pop 2, cost 85):

| Matchup (16 seeds × both seats) | Before | After |
|---|---|---|
| hard Hackers vs normal Suits | 28 of 30 | 30 of 32 |
| hard Suits vs normal Hackers | 3 of 30 | 32 of 32 |
| hard vs normal, Hackers mirror | 26 of 30 | 28 of 32 |
| hard vs normal, Suits mirror | 19 of 30 | 30 of 32 |

From `python3 harness/balance_report.py --run harness/batches/balance.json` (30 seeds × 4 faction combos):

| Pairing | Result |
|---|---|
| hard vs hard, Hackers vs Suits | Hackers win 56.7% (34 of 60, CI 44–68); before, 85–100% |
| normal vs normal, Hackers vs Suits | 50.0% |
| Mean match length | hard 8.8 min, normal 10.2 min |

The earlier all-Hackers data (before the mid stats) had hard beating normal 8 of 8 and normal beating easy 8 of 8. Replays verify.

Hard pulls workers to defend only if the data says workers deal damage. In the current `units.json` they don't (`dmg: 0`).

## Ruleset v2

Everything v2 is selected by `obs.ruleset == "v2"` (spec-v2 §1) or an explicit `ruleset` argument. v1 callers keep their defaults, and `tests/test_v1_golden.gd` plus `python3 harness/v1_lock.py check` prove v1 prompts, schemas, validation and bot decisions are byte-identical.

### Plumbing

| Piece | v2 behaviour |
|---|---|
| `game_rules.gd` | `ruleset_of(obs)`, `data_path`, `rules`, `techs`, `tech`, `type_ids`, `has_type`, `entry`, `map_data(name)` (public map file: sites, masts); `cost`, `pop`, `stat`, `footprint`, `can_attack` take a trailing `ruleset` |
| `tools.gd`, `tools_v2.json` | `table("v2")`: `research` after `train`, enums for `build.building`, `train.unit`, `use_ability.ability`, the v2 descriptions; `validate`/`validate_batch(..., ruleset)` add the sweep (x,y) and hijack/jam (target) checks and v2-only aliases. `dev/export_tools.gd` writes both JSON files. |
| `repair.gd` | `repair(call, obs, ruleset)`: v2 footprints for spot snapping, depots also snap to free expansions, research building fix, sweep caster and target→x,y, jam/hijack caster fix |
| `llm_controller.gd` | `ruleset_for(obs, ctx)`; v2 always uses the rules-only prompt (no advisor), the v2 tools, and records `prompt_meta.ruleset` |
| `prompt.gd` | `system_prompt_rules(..., "v2")` and `state_text_v2(obs)` |

### Prompts (rules and state only)

The v2 system prompt is generated from `game/data/v2` (units, buildings, damage table, research, abilities, masts, how a match ends, fog). Where a match changes rules for itself, as one "At war" does, the prompt gives that match's numbers, from `observe().rules`. It has no strategy tips, build orders or advice; `tests/test_prompt_v2.gd` checks a no-strategy word list. Sizes, measured as chars/4 with `godot --headless --path game -s res://ai/dev/prompt_size.gd -- --ruleset=v2`. The budget (`docs/depth.md` P5) is 3,000 tokens by that count for every native-tools v2 prompt: plain, friction at every level, mechs, and mechs with friction. `tests/prompt_budget.gd` holds it; `tests/test_prompt_v2.gd` and `tests/test_mechs.gd` check it. Gemma's tokenizer counts more: plain v2 is about 3,100 Gemma tokens (`docs/data-v2.md`).

| Prompt | Size |
|---|---|
| system, native tools (the training setup) | 2,687 tokens (budget 3,000; was 2,676 before the faction balance, #94, 2,572 before the refinery, #92, and 2,420 before the raider and bastion, #89) |
| system, text tool protocol (tool list inlined; not budgeted) | 3,337 tokens |
| user state text, mid-game fixture `v2_mid_game` | 718 tokens (budget about 1,500) |

### Mechs (opt-in, `docs/mechs.md`)

Everything here is keyed on `obs.mechs`, which only a v2 match with `"mechs": true` has. Without it, every path below is plain v2, byte for byte (`tests/test_mechs.gd`).

- **Tools:**
  - `tools.gd` takes a trailing `mechs` flag on `table`/`spec_for`/`openai_tools`/`anthropic_tools`/`tool_list_text`/`validate`/`validate_batch`.
  - It adds the chassis to `train.unit`, the loadout rule to the train description, and a `loadout` enums argument (at most 3).
  - Loadouts are lower-cased, and the validator accepts a comma string, a JSON string, plurals and aliases.
  - `dev/export_tools.gd` also writes `tools_v2_mechs.json`.
- **Prompt:**
  - `system_prompt_rules(..., mechs)` adds one MECHS section after the rules (`AiGameRules.mechs_reference()`, generated from the data, facts only).
  - The rules prompt goes from 2,420 to 2,496 tokens (characters / 4), and to 2,568 with friction too, within the 3,000 budget (`docs/mechs.md` §7). Gemma's tokenizer counts more.
  - `state_text_v2` lists loadouts on own and enemy mech lines.
- **Controller:**
  - `llm_controller.gd` passes the flag to the prompt, tools and validation.
  - It records `prompt_meta.mechs: true` only when the flag is on.
- **Scripted bot:**
  - The v2 bot ignores mechs by default.
  - Knob `mech_loadout` takes `"lance+plating"`, `["lance","plating"]` or a list of loadouts used in turn. With it, the bot trains mechs in place of tanks when the match has the setting.
  - With the setting on, the bot books every mech as a tank. Without the setting the knob does nothing.

### Maps made for the match (`docs/generated-maps.md`)

Only when the observation's `map` has `new`: `state_text_v2` opens with the ground instead of the map's name: its plan in letters, the ways into the base, the walk to every other headquarters, and open ground near the base nobody has looked at. The system prompt does not change. The scripted bot knows the streets of such a map and none of its brass; `_look_for_brass` in `scripted_bot_v2.gd` sends a worker, starting 1,000 ticks before its first expansion.

### Seats (`docs/seats.md`)

Only when the observation has `seats` (more than two seats, or allies):
- the system prompt's first lines and endings speak of several players, and a SEATS section follows (`AiGameRules.seats_reference`). It depends on the number of seats and the teams only, so it does not change during a match;
- the state text starts with who sits where, then how each ally stands (`AiPrompt._seats_text`); visible enemies and known buildings name their owner's seat;
- the tools have `surrender` (`tools_v2_seats.json`).
Without `seats` every prompt and schema is byte-identical to plain v2 (`tests/test_seats.gd`).

### The Warlord (`scripted_bot_war.gd`)

`scripted:warlord` is a bot of its own on top of the one below: small mixed groups at several places at once, heavy units and
airships early. How it plays, the start at war (`--war`) and what was measured: [warlord.md](warlord.md).

### Scripted bot v2 (`scripted_bot_v2.gd`)

`ScriptedBot.decide()` hands every v2 observation to `scripted_bot_v2.gd`, created on the first one with the same controller config and loaded at run time so the v1 path never parses it. Same contract as v1: fog-filtered observation plus public rules and the public map file only, deterministic, ordinary commands, at most 11 commands plus a `wait` (a priority order drops squads and rallies first, never defence).

Controller config: `{"type": "scripted", "level": "easy|normal|hard", "preset": "<name>", "tune": {...}}`. Knobs resolve as `DEFAULTS` → level → preset → `tune` (a `preset` key inside `tune` also works; a nested dict such as `comp` is replaced whole). Per-faction overrides go under `"hackers"` / `"suits"`, as in v1, in any layer (the hard level uses one); each layer's override applies right after that layer, so a `tune` value beats a level's faction override, and a `tune` faction override merges with the level's key by key.

What it does each decision:
- **Economy.** Each node takes one miner at a time, so income comes from nodes, not workers. Idle workers go to the least-loaded node of their nearest base (`workers_per_node`), workers move from an over-full base to one with free nodes, and the hq rally points at the least-loaded node. The worker target is nodes × `workers_per_node` + 2, capped by `workers`, and counts the nodes of a depot still being built.
- **Depots.** A supply depot when the future cap (finished plus building plus ordered) is within `depot_slack` (+2 per production building beyond the first) of the pop in use. Expansions from `available.expansions`, else from the map file's `sites` (a worker walks there first, since placement needs explored tiles): natural, then thirds, then the centre, only on our side, never next to known enemy buildings or armies. Further expansions when the bases are `expand_sat` saturated or running dry, up to `max_bases`; with `safe_expand` a base beyond the second also waits until our army is worth at least the enemy army we know of (an expansion taken just before an attack lands is lost with the army it cost). The depot goes on the site itself (the map's depot spot; district_two natural (26,7)); only if a placement there failed does it move to the open spot within two tiles with the shortest total walk to the site's nodes. A site is listed in `available.expansions` once its centre tile is explored, but placement needs every footprint tile explored, so the depot is ordered only once one of our units or buildings stands within its vision minus 2.5 tiles (`EXP_SEE`) of the site; until then a worker walks there. (Ordering it as soon as the site was listed failed for about half of all expansion depots, each failure moving the spot.) Supply never waits for an expansion: when the depot for supply would be the expansion's but the site is still being looked at (or has no free builder), it goes up at home in the same decision. Two army units (not siege, easy never) escort an expansion from the scouting walk until its depot is up, standing 4 tiles off the site toward the map centre: a lone builder is easy prey for a Hackers hijack.
- **Spending order.** Each decision: essential builds (supply, expansion, first barracks and factory, the lab when a doctrine or logistics is planned, turrets when turtling or attacked) and the doctrine/logistics commitment, then workers, then army units, then optional builds (extra production, sensors, other turrets) and combat upgrades from what is left. Extra production needs brass left over for `FLOAT_TICKS` (300) with every production building busy, so the decision rate does not change how much is built.
- **Placement.** Home buildings keep 1.5+ tiles from other footprints (2 inside the hq's sight), off the hq→node mining lanes, and away from nodes, masts and expansion sites: first the sim's `build_spots`, then 72 fixed candidates on rings 5–12 tiles from the hq fanning out from the enemy's direction. A full base (hq, two or three depots, barracks, factory, lab) uses those up, so then every tile within `CROWD_R` (13) of home and of each expansion is tried, nearest first, in falling quality: a 1.5-tile gap with the lanes clear, a 1-tile gap with the lanes clear, the sim's own suggestion, a 1-tile gap anywhere. Tiles must be seen (our explored-cell memory, or inside the vision of one of our buildings), since placement needs explored tiles. When nothing passes, the scan rests for 150 ticks (`CROWD_RETRY`), and an essential build that finds no spot or builder says so (`no spot or builder for …`) instead of failing silently.
- **Construction sites.** A `build` of the same type at an own unfinished site's top-left resumes it, and each unfinished site names its `builder` (null when nobody builds it) (sim). A site nobody builds (its builder died, was hijacked, or was taken for something else; Hackers infantry hijack lone expansion builders often) is resumed by the nearest free worker 40 ticks after its progress stops, unless enemy army stands within 8 tiles of it. Then it is written off at once (no longer counted toward supply or bases) and resumed when the enemy has gone, at most 3 resume orders per site (`MAX_RESUMES`). A site with a builder whose progress has not moved for 900 ticks is written off.
- **Production and tech.** Barracks, factory, lab and extra production as above. Research: the doctrine at `doctrine_at`, then `upgrades` in order (the lab is held for the doctrine in the 900 ticks before it). Units by the largest value deficit against `comp`, bent toward counters by `counter`.
- **Defence.** Turrets per base within the anchor radius, facing the enemy. A small raid gets the nearest units worth twice its value; a real attack gets everyone, and recalls a wave if it is big or at the hq. With `hold_home`, a real attack worth more than our army (valued at the largest it has been in this defence, or at the enemy army we know of if that is larger, so neither a vanguard in sight nor the part of an attack in sight pulls the army out, nor units arriving one at a time) that is still more than 9 tiles (`HOLD_R`) from the hq is met beside the hq, 3 tiles out toward it, where the hq and its turrets shoot too; once it comes closer the army fights it. No building is started within 8 tiles (`ENEMY_CLEAR`) of a visible enemy army unit, so depots are not rebuilt into an attack.
- **Army.** v1 wave logic in brass value: launch at `first_wave` units (in a match with airships or a newer side they count by the places they take, 1.3 to a unit as in a Hackers army, and never as less than one: where a soldier takes two places, fourteen heads are more than the house holds beside its workers) with a value `advantage` over the enemy estimate plus the hq and turrets at the target (or when pop is maxed), regroup, advance as a blob, retreat when outnumbered (counting the static defence there), focus the hq. The gathering point and the steps of the advance lie in a straight line and heed no wall: on `roundhouse` a wave stands at the edge of the pit ([factions.md](factions.md), "What is still off"). With `counter_attack`, when a real enemy attack (worth 3+ infantry) breaks on our defence and our defenders kept 60% of their value, the army goes at once whatever its size. With `focus_fire` the army and the defenders shoot the weakest armed enemies near them (three at most, shooters split by the targets' hp) instead of each unit's nearest one. Known enemy turrets on the way trigger a siege push: siege attack the turret from range while the rest hold just outside its reach as spotters; siege with an enemy inside `min_range` steps back. Hackers tanks jam shooting buildings they are fighting (Overclock).
- **Map and information.** A mast squad takes masts (one of ours being captured first); a mast where it lost a unit or had to fall back is left alone for 1500 ticks (`MAST_COOL`) instead of being fed one squad at a time, and with nothing to take the squad rejoins the army. If the enemy holds a mast majority, the main army contests an enemy mast. A harass squad raids known enemy depots, else the mirrored mining area. Scouts: a fast unit (a worker only in the opening) visits the enemy natural and start; Suits sweep on the `rescout` clock and to spot turrets in front of a wave; Hackers place sensors ahead of the staging point and along the approach; a Suits drone patrols the enemy sites and masts.
- **Adaptive** (`adaptive: true`). Every 300 ticks it infers the enemy plan from what it has seen and overlays a response on its base knobs:

| Enemy plan (evidence) | Response |
|---|---|
| masts (enemy holds a majority, or 2+ masts and more than ours) | mast squad of 7+, army targets masts |
| rush (3+ infantry worth of army at our buildings before 6000) | 2 turrets per base now, expansion delayed, counters, attack only with a 1.3× advantage |
| turtle (2+ turrets seen, or Fortress) | siege weight +3, expand now, one more base |
| fast expand (an enemy depot away from their start before 6000, small army) | timing attack on their economy now with a smaller first wave |
| Fortress / Drone Wing / Overclock / Swarm doctrine | siege / rifle infantry home guard and turrets / antiarmor / tanks and siege |

If its own doctrine is not chosen yet, it also picks the counter doctrine (for example Overclock against a turtle, Fortress against Swarm).

#### Ring trap (fixed in the sim)

A worker mines from the first point within 1.3 tiles of its node and deposits within 0.9 tiles of its drop-off; it walks to the one-tile ring around each. When the mining point lay inside a drop-off's ring but more than 0.9 tiles from it, the v1 path search returned an empty path (the start is already in the goal rect), the worker "arrived", failed the range check and searched again every tick without moving. A few such workers used their player's whole path budget (4 searches a tick) and froze the army. Every natural and third site on the three v2 maps had one such node with the depot on the site (district_two natural (26,7), node (24,4): the miner stopped at (25.5, 6.2)).

The sim lane fixed it for v2 (docs/sim.md, "Movement (v2)"): a unit that needs a path to a rect goal while already standing inside it walks to the centre of its tile, every v2 goal ring is sized so each tile centre is in range, and a search that finds no step waits 20 ticks before the next. v1 keeps the old behaviour (v1 lock). The v2 bot therefore no longer avoids trap footprints: `_ring_trap` is gone, expansion depots go on the sites themselves, and the old "builder stuck beside its site" check is gone (a site nobody builds is resumed, see "Construction sites").

#### Knobs (authoritative; spec-v2 §10 names)

| Knob | Meaning | normal |
|---|---|---|
| `every` | ticks between decisions | 20 |
| `reissue` | ticks before an army order is repeated | 100 |
| `queue_depth` | production queue depth (+2 when brass ≥ 600, not easy) | 2 |
| `workers` | worker cap | 22 |
| `workers_per_node` | target workers per mining node | 2 |
| `depot_slack` | pop headroom that triggers a depot | 4 |
| `expand_at` | tick of the first expansion, -1 never | 3000 |
| `expand_sat` | worker saturation that triggers a further expansion | 0.8 |
| `max_bases` | bases including the main | 2 |
| `safe_expand` | a base beyond the second waits until the army is worth the enemy army we know of (new in round 2) | false |
| `barracks_at` | workers before the first barracks (or tick 2400) | 7 |
| `max_barracks`, `factory_at` (-1 never), `max_factory` | production buildings | 2, 3600, 1 |
| `comp` | army value weights `{infantry, antiarmor, tank, siege, drone, raider}` | 3, 1, 2, 0.5, 0, 0 |
| `counter` | 0..1 blend of `comp` toward counters of the enemy seen (true = 0.5) | 0.3 |
| `turrets`, `turret_at` | turrets per base, from tick | 1, 4800 |
| `def_spread`, `def_core` | (issue #93) `def_spread`: the next turret or bastion goes to the base with the fewest, ties to the one nearest the enemy, rather than filling the main first; `def_core`: how many per base are bought ahead of the army (the rest come from what it leaves) | false, 99 |
| `bastions`, `bastion_at`, `bastion_counter` | bastions per base (needs the lab), from tick; `bastion_counter` adds one (two against a tank army) per base once the enemy has shown tanks worth 3+ tanks and 30%+ of what it showed | 0, 4800, false |
| `refineries`, `refinery_at` | refineries per depot that has brass nodes (needs a barracks; at most 3 in all), from tick; built before army and turrets unless the base is under attack | 0, 2400 |
| `defend_radius` | tiles around hq/depots (×0.75 around other buildings) | 14 |
| `home_guard` | rifle infantry kept with the home workers | 0 |
| `hold_home` | meet an attack worth more than the army beside the hq instead of in the open (new in round 2) | true |
| `lab_at` (-1 never), `upgrades` (ordered) | tech | 4800, [weapons, armor] |
| `doctrine`, `doctrine_at` | a doctrine id, `auto` or `none`; a wrong-faction id maps swarm↔drone_wing, overclock↔fortress | auto, 6000 |
| `jam` | Hackers tanks jam turrets and the hq in a fight | true |
| `mast_squad`, `mast_at` | units in the mast squad (counted by places like `first_wave`: 3 are two Enforcers), from tick | 2, 4800 |
| `remote_at` | from this tick the remote outpost sites of a large map (`frontier`) count as expansion sites after the natural, thirds and centre; -1 never | -1 |
| `scout_at` (-1 never), `rescout` | first scout, rescout interval | 2400, 4800 |
| `sweeps` | Suits hq sweeps | true |
| `sensors` | Hackers sensors to keep (max 4) | 1 |
| `adaptive` | infer the enemy plan and switch | false |
| `attack_after`, `first_wave`, `wave_growth`, `advantage`, `retreat_frac`, `regroup`, `focus_hq`, `stage_fwd`, `all_in`, `hijack`, `value_compare` | the v1 wave knobs | 4800, 14, 3, 1.3, 0.3, true, true, 7, false, true, true |
| `target` | `hq`, `economy` (known depots first), `army`, `masts` | hq |
| `harass`, `harass_at` | raid squad size, from tick | 0, 2400 |
| `counter_attack` | attack right after beating off a real enemy attack (new in v2) | false |
| `focus_fire` | in fights, shoot the weakest armed enemies near the army (new in v2) | false |
| `dense` | with the house nearly full (within 8 of the population limit) and 500 brass left over, places are what is short: types are weighed by what each place is worth (cost ÷ population, squared), a type over its share is not trained, and up to three factories go up. Hard Caravan, Breakers and Suits have it on; it works only in a match with airships or a newer side ([factions.md](factions.md), "Balance") | false |
| `valve`, `valve_vent` | with overpressure ([pressure.md](pressure.md)): the pressure in percent at which it shuts a valve (0: opens none), and whether a worker lets the steam off | 72, true |

v1 knobs the v2 bot ignores: `carry_scaled_workers` (v2 worker targets come from nodes × `workers_per_node`) and `pull_workers` (v2 never pulls workers into fights). The harness can drop them from its v2 knob table.

Levels differ from normal in:

| Level | Differences |
|---|---|
| easy | every 40, 12 workers, one base, 1 barracks, factory at 7200, no lab, turrets, masts, scouting or counters, first wave 8 at 7200, no regroup, focus or `hold_home` |
| hard | expands at 2400 and to a third base (`max_bases` 3, `safe_expand`), no turrets, army before tech (lab at 7200, doctrine at 8400), mast squad 3 at 3000, scouts at 1200 and every 2400 (Hackers: first scout at 2400, so it is infantry and can hijack), counter 0.6, attacks at a 1.1 value edge (`advantage`), army orders repeated every 60 ticks, `counter_attack`, as Suits up to 3 barracks (round 2 dropped `adaptive` and the turret at 3600; see below) |

Why hard looks like this (measured in v2 batches against normal, 48 games per variant): pop is capped at 60 and most games are decided when the first side to max out attacks, so workers past two saturated bases shrink the maxed army (the old hard with 34 workers and 3 bases won 12% against the new normal); early tech delays the army; deciding every 10 ticks instead of 20 lost (33 to 40%), while re-issuing army orders every 60 ticks won (62%). Earlier expansion and an earlier mast squad helped (60% and 58%); logistics, more production buildings, a third base, two turrets per base, a larger mast squad and earlier upgrades did not. `focus_fire` measured neutral for normal and slightly negative on top of hard, so it is off at every level. Later, 96 games per variant on seeds 500-503 (both orders, all faction pairs, three maps): the mast cooldown and the expansion escort changed both levels (the old mast squad fed normal's units into hard's squad one at a time, which had been a large part of hard's lead; the escort is meant to keep normal's scout from hijacking hard's early natural builder, which had cost hard nearly every Hackers mirror on district_two, but it often arrives too late; hard's own infantry scout, below, mattered more). Before the escort, hard without the last two knobs won 61.5%, with `counter_attack` 62.5%, with `adaptive` 63.5% and with both 67.7%; without its mast squad 40.6%, with a squad of 5 57.3%, a squad of 4 from 2400 68.8% and a first wave of 10 59.4%. With the escort, hard without the last two knobs won 65.6%, a squad of 4 from 2400 62.5% (64.6% adding `adaptive`, 67.7% adding both). The spread between these variants is within the noise of 96 games (about ±5 points). Hard's Hackers games were the weak part (about 40% won): its worker scout at 1200 can hijack nothing, while normal's infantry scout at 2400 hijacked hard's natural builder. With the Hackers scout at 2400 (infantry), hard as Hackers won 33 of 48 instead of 20 of 48 (expanding at 1800 instead: 27, at 3600: 15). The final setting was confirmed on other seeds (Results below).

Round 2 (96 games per variant, seeds 830–833 unless noted). `hold_home` made normal much harder to break: with it hard fell from 66.7% to 58.3% against normal. Variants of hard against that normal: without `adaptive` 65.6%, also without the turret 69.8%, without `adaptive` at a 1.1 edge 71.9%, a mast squad of 4 46.9%. Once normal also held against the army it knew of (a vanguard counts): base 64.6%, without `adaptive` and turrets 70.8%, plus the 1.1 edge 72.9%, plus a third base for Suits only 75.0%, for both factions 81.2% (chosen); `focus_fire` on top of the 1.1 edge 69.8%. (Round 1 found no gain from a third base; with normal holding at home, hard's third base won.) `safe_expand` on top won 82/96 instead of 78/96 here and 80/96 instead of 76/96 on seeds 840–843, where hard as Suits against normal Hackers on district_two went from 0/8 to 3/8. That cell stayed the weakest, so it was measured alone (hard Suits against normal Hackers, both seat orders): a third barracks for Suits won 25/48 instead of 21/48 (seeds 860–871, two maps) and 46/72 instead of 41/72 (seeds 872–883, three maps), and on a full bar on seeds 890–893 82/96 instead of 79/96 (hard as Suits 40/48 instead of 37/48). Turrets for Suits (19/48), a later Suits expansion (13/48) and an earlier Suits lab and doctrine (21/48) did not help that cell.

Presets (overlays on any level):

| Preset | Leans on |
|---|---|
| `rush` | 3 barracks on one base, infantry, first wave 6 at 1800 at their economy; no factory, lab or expansion |
| `timing` | early factories and lab, weapons + armor, one strong tank/siege wave of 16 at 6000, expands after |
| `boom` | expand at 1500 to 4 bases, 44 workers, logistics first, a turret and a home guard of 2 from 2400, factory at 3600, big army from 9000 |
| `turtle` | (issue #93) expands from 2000 to 3 bases and the remote outposts from 3000 with 30 workers, 3 barracks and 2 factories, 2 turrets per base from 2800 spread over the bases (the first per base is bought ahead of the army, the rest from what it leaves), Fortress at 3000 (Overclock for Hackers), siege-heavy, attacks from 9000 with a 1.3× advantage; meets attacks in the field (no `hold_home`) |
| `swarm` | Swarm doctrine at 2400, 4 barracks, infantry and antiarmor, hijack |
| `overclock` | Overclock at 3000, 3 factories, tanks, jam |
| `fortress` | Fortress at 3000, 2 turrets per base, infantry and siege; meets attacks in the field (no `hold_home`) |
| `drone_wing` | lab at 3600, Drone Wing at 4200, drones, a harass squad of 4 at their economy from 6000 |
| `mast` | mast squad of 6 from 1800, waves go for masts |
| `harass` | raid squad of 6 from 2400, waves go for their economy |
| `adaptive` | `adaptive`, counter 0.7, early scouting and rescouting, sweeps, 2 sensors |
| `outpost` | (issue #89) expands from 1500 to 4 bases and takes the remote outposts from 2400, a turret and a bastion per base, home guard of 2, lab at 3000, raiders and antiarmor in the mix; attacks from 9000 |
| `tycoon` | (issue #92) the economy preset: 4 bases and the remote outposts from 3000, a refinery at every depot with nodes from 1800, logistics, 48 workers, a turret per base, a late tank and siege army (first wave 24, attacks from 10800) |
| `raiders` | (issue #89) a raid squad of 6 from 2400 made of raiders, going for their economy; no turrets, rifle infantry and a few tanks |
| `bulwark` | (issues #89, #93) expands from 1800 to 3 bases and the remote outposts from 3000 with 30 workers, 3 barracks and 2 factories; lab at 3600, 2 bastions per base from 4800 (more against tanks, 4 in all) and a turret from 3000, spread over the bases; antiarmor and siege; attacks from 9000 |

`boom` also takes the remote outposts from 4200 (only maps that have them). `boom` and `outpost` build refineries (issue #92).

A doctrine preset played by the other faction takes the same-style doctrine of its own faction (`swarm` as Suits plays Drone Wing).

#### Results (real headless v2 games)

All games are real headless matches on district_two, canal_cross and long_haul, with all four faction pairs, both seat orders and `max_ticks` 72000, run three at a time. Round 2 final code (936c51e) on seeds 850–853, which no tuning decision used (96 games per pairing; normal vs easy ran on 3a0645b, and later changes touch only the hard level). The round-1 code (2512dc1) on the same seeds is shown for comparison:

| Pairing | Round 2 | Round-1 code, same seeds | Minutes, median [range] | 8–20 min | End reasons |
|---|---|---|---|---|---|
| normal vs easy | normal wins 96/96 (100%) | 82/96 (85.4%) | 8.4 [5.7–18.2] | 51% | hq 96 |
| hard vs normal | hard wins 79/96 (82.3%) | 70/96 (72.9%) | 8.5 [5.9–16.2] | 62% | hq 88, mast 8 |

Rejected commands: none (easy 0 of 12,133, normal 0 of 24,552 against easy and 0 of 27,420 against hard, hard 0 of 36,965). No game reached the tick cap. One of 384 seats was supply-blocked (600+ ticks at the cap with 250+ brass): a normal seat, for 693 ticks; the round-1 code had 12 of 384. Other seed sets with the final hard: 82/96 on seeds 890–893. The code one change earlier (without the Suits barracks) won 80/96 on seeds 840–843 and 82/96 on 830–833.

Normal won every cell against easy (8/8 each). The round-1 code won canal_cross Hackers vs Suits 0/8 and Suits vs Suits 2/8. Hard against normal, by hard's faction and opponent (wins out of 8, seeds 850–853):

| hard / normal | canal_cross | district_two | long_haul |
|---|---|---|---|
| Suits / Hackers | 4 | 1 | 6 |
| Suits / Suits | 8 | 7 | 7 |
| Hackers / Hackers | 7 | 8 | 8 |
| Hackers / Suits | 8 | 7 | 8 |

Hard won 46 of 48 games as Hackers and 33 of 48 as Suits. The round-1 code's worst cells on these seeds were long_haul Suits vs Hackers (0/8) and district_two Hackers vs Suits (1/8). Now the weak cell is hard as Suits against normal Hackers, worst on district_two. With the final code, on seeds 850–893, hard won 99 of 168 such games (59%), 27 of 64 (42%) on district_two. That is mostly faction balance. At equal level on seeds 850–853, Suits won 2 of 24 cross-faction normal games and 6 of 24 hard games, and 0 of 8 on district_two at both levels (the round-1 code: 6 and 8 of 24). Hackers workers are cheaper and faster with the same carry. In the district_two normal game on seed 850 (Suits in the first seat), Hackers gathered 6,575 brass and Suits 5,350 by tick 9,893. The balance numbers are reported to the lead, since the data is theirs.

Supply blocks (round 2). The league found seats sitting at the population cap with brass in hand. Root cause: home placement tried only the sim's three `build_spots` and 72 fixed ring points. A full base used them all up, so the depot failed placement silently and stayed at the head of the plan, and brass piled up at the cap. The fix is the crowded-spot scan (Placement, above). Supply also never waits for an expansion, and an essential build that finds no spot or builder says so. The league was regenerated with fresh seeds by `variant_league.py gen --ruleset v2 --variants 30 --games 300 --anchor-frac 0.2 --seed 21 --seed-start 46000`. On it, seats blocked 600+ ticks with 250+ brass went from 147 of 600 (24.5%; those seats lost 61) to 6 of 600 (1.0%; those seats lost none). The remaining blocks come late in fights: a turtle with no spot for another turret, or depots lost or rebuilt during a defence.

Game lengths in that league: median 10.5 min before and 10.4 min after; 10–15 min 41% before and 41% after; 7 tick-cap games before and none after. The level bars run shorter (medians 8.4 and 8.5 min).

Presets at level normal against plain normal (seeds 700–701, 12 games each, the preset seat plays both factions). The win rates say how strong each style is against a balanced build; the counts are per game and show that each preset plays its own way:

| Preset | Wins vs normal | What it did per game |
|---|---|---|
| rush | 5/12 | 49 infantry and 15 antiarmor, no factory or lab, 2.4 barracks, waves 1–3 in most games, raids their economy |
| timing | 2/12 | 2.2 labs, weapons and armor, 7 tanks and 3.5 siege out of 32 units, one late wave |
| boom | 2/12 | 13 depots (four bases), 8.6 barracks, 10 turrets, logistics, mobility, weapons and armor |
| turtle | 0/12 | 7 turrets, Fortress or Overclock, armor first, about 24 units, never launched a wave in these games (lost 6 to masts) |
| swarm | 2/12 | Swarm (Drone Wing as Suits), 4.4 barracks, 29 infantry and 11 antiarmor |
| overclock | 5/12 | Overclock (Fortress as Suits), 3 factories, 17 tanks, jam |
| fortress | 1/12 | Fortress (Overclock as Hackers), 5.6 turrets, 5.3 siege |
| drone_wing | 3/12 | Drone Wing (Swarm as Hackers), 14 drones, drone scout, harass squad raids their economy |
| mast | 3/12 | mast squad of 6 from 1800, waves at the masts (`take masts`), 2.8 labs |
| harass | 3/12 | raid squad of 6 at their economy, 42 infantry and 8.5 drones |
| adaptive | 5/12 | reads the enemy plan (`adapt:`), 4.2 sweeps, 14 antiarmor |
| (plain normal, for comparison) | | 1.6 barracks, 1.3 factories, 2.8 turrets, 30 infantry, 9 antiarmor, 8.5 tanks, 4.4 siege |

Adaptive (level normal) against each preset (seeds 710, 12 games per preset, both factions each). It named the expected plan in every pairing: rush → turrets and counters at home; turtle and Fortress → siege and expand; boom → timing attack on the expansion; mast → mast squad of 7; Swarm → tanks and splash; Drone Wing → rifle infantry guard and turrets; Overclock → antiarmor. It also switches back and forth as evidence comes and goes (a turret sighting reads as a turtle, a brief enemy mast lead as a mast plan). It won 61 of 96: rush 8, boom 5, turtle 11, swarm 9, overclock 4, fortress 8, drone_wing 10, mast 6 (of 12 each).

Known weaknesses:
- Hackers beat Suits in most games at equal level (above), a balance question for the lead. Hard as Suits against normal Hackers wins only about 42% on district_two, and a cell of 8 games there can show 1/8.
- A few supply blocks remain in late fights (6 of 600 league seats, all of them won): a turtle with no spot for another turret, or depots lost or rebuilt during a defence.
- A lone builder is still hijacked fairly often: the escort does not always reach the builder before the enemy scout does. The site is resumed once the enemy has gone (at most 3 times).
- The turtle and fortress presets rarely attack and lose to plain normal, by masts or by a maxed army. They suit league variety, not strength. (Since #93 `turtle` and `bulwark` run a three-base economy and spread their guns; on Frontier they win 57% and 37% against the other presets, docs/depth.md §13.)
- Adaptive's plan can flip between responses within a game.
- `focus_fire` did not pay off in measurement and is off at every level.

#### Reasons (`thinking`)

The debug line is `[<level> bot t=<tick>] [preset <name>, ]brass, pop, workers, army, bases. <reasons>`. It keeps the v1 phrases the harness fingerprint counts (`wave N:`, `retreat:`, `harass:`, `raid economy`, `hunt army`, `defend:`), and adds `expand:`, `build depot for supply`, `build turret`, `research`, `doctrine`, `mast:`, `siege:`, `jam`, `sweep`, `scout`, `drone scout`, `guard:`, `rebalance`, `adapt:`. With `record_prompt`, `ScriptedBotV2.plan_text` turns them into a PLAN line (v2 patterns first, then the v1 ones), and the teacher prompt is the v2 rules prompt.

#### Dev tools

- `godot --headless --path game -s res://ai/dev/v2_smoke.gd -- --map=district_two --p0=hard --p1=normal [--preset0=turtle] [--verbose]` runs a whole game and prints rejected commands by tool and error, tool counts and the final armies. Until the v2 sim lands it runs the v1 sim on the v2 map with v2-tagged observations (v2-only commands come back rejected), which tests robustness only.
- `tests/test_scripted_bot_v2.gd`: config layering, delegation, schema and fog validity of every command for every level and preset, determinism, and each mechanic on hand-built district_two observations.

## LLM path

Each decision runs these steps:
1. Build the prompt: system prompt, then the compacted observation, last cost ("X ms = Y ticks"), rolling notes and the `available` hints.
2. Call `client.chat`, streaming thinking through `thinking_partial`. The call is aborted at `max_think_ms`.
3. Extract reasoning and tool calls (`reasoning.gd`).
4. Repair common mistakes (`repair.gd`). `Repair.VERSION` goes up when the same answer would come out as other commands. Matches with a model seat name it in `match_start.repair_version` and, per model decision, `raw.repair_version` (0 = switched off, missing = 1). Scripted matches have no repair step and keep their trace unchanged.
5. Validate with `validate_batch`.

In Depth, repair version 5 reserves workers named by explicit orders anywhere in the answer.
Builds that need a worker take distinct remaining workers in observation order, idle first.
If none remain, the repair log says so and validation rejects the build. An explicit
second order for the same worker stays as written. The next answer starts fresh.
Rush keeps its original worker choices. With several enemy seats, an attack whose target is
only `hq` goes to the enemy hq nearest the surviving attacking units (or your hq when attackers
have no valid coordinates), breaking ties deterministically by smallest id.
Attack unit lists are read the way validation reads them (canonical, aliased or string; e.g. `#5` is
unit 5) and rewritten under the same key, so targeting and the surviving command agree.

The output is at most 12 commands, counting `note` (first) and `wait` (last).

On timeout the controller returns no commands and a latency of `max_think_ms`, and the runner calls `cancel()`. Models without native tool support (for example gemma3, or llama-server without a tool template) use a `<tool_call>{json}</tool_call>` text protocol. Support is detected through `/api/show` on Ollama and `/props` on llama-server.

`prompt_meta` holds the model, backend, system and user prompts and the tools hash. `raw` holds the parser used, repairs, rejected and dropped calls, and the token split.

### Lite mode: prompt, advisor and `USE`

Local models now use the lite prompt by default (`prompt: "lite"`). It has three parts:
- A short system prompt with a build-order cheat sheet.
- A plain-text state of a few hundred tokens instead of the JSON observation. It includes `ctx.last_results` ("Last turn: 3 accepted; REJECTED: build barracks → bad_placement …").
- Up to about six numbered **advisor** suggestions from `advisor.gd`, rendered as ready-made `<tool_call>` lines.

The model can write its own calls, or answer `USE 1,3` (or `USE all`) to issue suggestions by number. On local backends lite mode turns thinking off and caps output at 384 tokens. The full JSON prompt is still available with `prompt: "full"`.

### Results against `scripted:easy`

Setup: the real sim through the runner, `district_one`, `--time-mode=fast` (each think costs its wall-clock latency in ticks), 12,000-tick cap, LLM in seat P0. Hardware: an Apple Silicon laptop with Ollama 0.40, 'mid' Enforcer stats.

"Army" is the largest army each side fielded at once. "Accepted" counts non-wait commands the sim accepted.

| Model (lite + advisor + `USE`) | Games | Wins | Avg latency | Army (LLM vs easy) | Accepted | Notes |
|---|---|---|---|---|---|---|
| **qwen3:1.7b** (default) | Hackers s1–4, Suits s1–2 | **5 W, 1 L** (wins at 3900–4642 ticks) | 0.85–1.1 s | 12–17 vs 2–11 | 103–184 / 122–215 | lost Hackers s4 at 10,776 ticks after training 51 units to easy's 29 and still losing the fights |
| gemma3:4b (text protocol) | Hackers s1 | 1 W (6200 ticks) | 4.4 s | 22 vs 3 | 100 / 165 | 35 `dead` rejections |
| qwen2.5:7b-instruct | Hackers s1–3, Suits s1 | 2 W, 2 L | 3.5–4.4 s | 10–14 vs 4–14 | 52–118 / 73–163 | lost Hackers s1 and s2 at about 9600–9800 ticks |
| gemma3:1b (text protocol) | Hackers s1 | 0 W, 1 L | 0.5 s | 10 vs 14 | 116 / 128 | issued only 146 of 654 suggestions; first barracks at 2425 ticks |
| qwen3:4b (Ollama tag) | Hackers s1–2 | 0 W, 2 L | 16–18 s | 0 vs 16 | 1–17 | the tag is Qwen3 *Thinking*: ignores `think=false` and fills the 384-token cap with reasoning |

**Baselines and ablations:**

| Configuration | Games | Result | Notes |
|---|---|---|---|
| Advisor alone (a stub server that answers `USE all` instantly) | Hackers s1–4, Suits s1–2 | 1 W, 4 L, 1 D | It follows every suggestion at once, attacks with 10-unit waves and loses all 4 Hackers games. The models above do better than the advisor alone, so the model's choices matter. |
| qwen2.5:7b, lite, no advisor | Hackers s1–2 | 0 W, 2 L | 6.2 s per decision; 17–21 commands accepted per game |
| qwen2.5:7b, advisor shown but no `USE` | Hackers s1 | 0 W, 1 L | 5.8 s; it copies some calls by hand |
| qwen2.5:7b, full JSON prompt | Hackers s1, 6000 ticks | draw | 12.4 s per decision; army of 3 against 12 |

How to read these results:
- The samples are small: 1–6 games per model, mostly as Hackers. Treat the table as a ranking, not a win rate.
- The wins depend on the advisor. Without it, the best model (qwen2.5:7b) lost both games. With it, the models mostly pick suggestions (qwen3:1.7b issued 1215 of 1317 offered suggestions, 92%). They still beat the advisor played blindly, so they are not just rubber-stamping.
- Speed matters more than size here. The 1.7B model makes 3–4 decisions in the time the 7B model makes one.
- In these runs the most common rejection was `dead`: back then, a multi-unit command was rejected whole when one listed unit had died during the think delay. Since #24 the sim skips dead or unknown ids and reports them as `"skipped": [ids]` on an ok result (docs/spec.md §5). It fails with `dead` or `no_such_entity` only when no listed unit is left. The next most common rejection is `cant_afford`, from picking several spend suggestions at once.
- Earlier, against the pre-'mid' sim, the same configurations scored: qwen2.5:7b 2 of 2, qwen3:1.7b 2 of 2, gemma3:4b 2 of 2, gemma3:1b 1 of 2.

Reproduce one row with this command (one JSON result line; add `--trace=` for the full trace):

```
godot --headless --path game -s res://runner/cli_main.gd -- --match=default \
  --p0='{"type":"llm","backend":"ollama","model":"qwen3:1.7b"}' --p1=scripted:easy \
  --f0=hackers --f1=suits --seed=1 --time-mode=fast --max-ticks=12000
```

The default model is **qwen3:1.7b** (catalog `"default"`, the only `recommended` entry). It won 5 of 6 games against easy, it is about 4× faster than qwen2.5:7b, it needs 1.8 GB and about 5 GB RAM, and it supports native tools in Ollama. qwen2.5:7b-instruct is the stronger-looking but slower alternative for machines with 9+ GB free.

### Strategic thinking in lite mode (#30)

Lite mode turns model reasoning off for speed. On its own, that would leave the Thinking Panel showing only `USE 1,2`. With `plan: true` (the default):
- **Prompt:** the reply must start with `PLAN: <1-2 sentences on the strategy right now and why>`, then the `USE` line and/or tool calls. The system prompt gives one example, a defensive one so the model doesn't copy it in economy states. The user prompt ends with the same reminder.
- **Streaming:** the controller passes `on_content` to the client. While no reasoning tokens are streaming, the reply prose (tool-call blocks cut off) is emitted as `thinking_partial`, so the panel types the plan live. The model's own reasoning tokens, when enabled, still take precedence.
- **Recording:** `decision.thinking` is the model's own text ("PLAN: … USE 1,2"; nothing added by the controller), `raw.plan` holds the extracted plan, and `prompt_meta.plan` records the setting.
- **Honest accounting:** the extra tokens are part of the measured latency, so they cost game ticks like any other think time.

Examples from a match:
- "PLAN: I will gather workers to collect brass from node 13 to increase my brass pool and train 1 infantry at barracks 25 to strengthen my defense. USE 1,2"
- "PLAN: Defend with all 4 army units to counter the enemy fighters near my base, send the idle workers to the brass node to gather more brass, and train a worker at the hq."

A/B test: qwen3:1.7b vs `scripted:easy`, same seeds (Hackers s1–4, Suits s1–2), current sim (dead ids skipped), `--time-mode=fast`, run alternately:

| | `plan: true` (default) | `plan: false` |
|---|---|---|
| Wins | **6 of 6** | 6 of 6 |
| Mean ticks to win | 4362 | 4265 |
| Latency per decision | 1.45–1.63 s (mean 1.56 s) | 0.88–1.07 s (mean 1.00 s) |
| Decisions per game | 109 | 151 |
| Commands accepted | 627 / 733 (86%) | 812 / 989 (82%) |
| Largest army (LLM vs easy) | 12–17 vs 2–11 | 12–16 vs 2–11 |
| Decisions with a PLAN line | 119 of 119 (Hackers s1) | — |

The plan costs about 0.55 s per decision and about 2% longer wins, with no lost games, so it stays on. Set `"plan": false` to get the fastest possible decisions.

### In-game model picker check (#27)

`ai/dev/picker_check.gd` drives the real menus. It uses no flags in `main.gd` and does not create the config directly.
1. It loads `main.tscn` and clicks **Spectate AI vs AI**.
2. It sets Player 1 to *Scripted · easy*.
3. It opens the Player 2 **Model** dropdown, picks another model, then picks **Qwen3 1.7B (default) · ollama**.
4. It sets the speed to 2x and clicks **START MATCH**.
5. It watches the match and prints a JSON summary.

Buttons get synthetic mouse clicks; dropdowns are opened with a mouse press, then navigated with arrow keys and Enter. The model list is long, so its popup opens over the button, and a mouse release there would pick whatever row lies under the cursor.

Result on a 1600×900 window (Apple Silicon laptop, Ollama):
- **Picker:** the default qwen3:1.7b is first in the list. Its note shows the Ollama tag, URL, size, licence, `[recommended]` and the benchmark line.
- **Match config:** the built config was `{"type":"llm","backend":"ollama","model":"qwen3:1.7b"}`. Lite mode then added `think: false` and `max_tokens: 384` on its own.
- **Play:** the LLM made 83 decisions at an average of 1.12 s. Its 109 commands were train, build, gather and attack_move.
- **Outcome:** qwen3:1.7b won at tick 4898 (4:04 game clock at 2x), 25 kills to 6. An earlier full run also won, at tick 4799.
- **Thinking panel:** the LLM card fills in during play. While a request is in flight it shows "thinking… 1.2s (≈ 24 ticks of game time)". After each decision it shows the model's text with a typewriter effect, then the tool calls, then running stats ("84 decisions · avg 1119 ms · total think cost …").

At the time of this check (before #30), the panel showed the model's reply, not streamed reasoning. Lite mode turns thinking off for speed, so no `thinking_partial` events arrived (0 in the run). Since #30 the reply starts with a PLAN line and streams into the panel. The text is what the model wrote: usually `USE 1,2`, sometimes a sentence ("The advisor suggests training infantry at barracks 25 and 43, and attacking the enemy hq area… USE 1,2,3"). The tool-call list under it shows what the picks did.

Screenshots:
- [`picker_setup.png`](screens/picker_setup.png)
- [`picker_model_dropdown.png`](screens/picker_model_dropdown.png)
- [`picker_match_20s.png`](screens/picker_match_20s.png)
- [`picker_match_90s.png`](screens/picker_match_90s.png)
- [`picker_game_over.png`](screens/picker_game_over.png)

Gaps (filed for the UI lane):
- #29: the picker cannot pull a missing model. It only warns that the model must be served first. `AiModelDownloader.ensure()` could back a "Get model" button.
- #28: the thinking panels run about 10 px past the right edge at 1600×900, which cuts off their stats lines.

## Models

`data/model_catalog.json` lists 17 verified entries:
- Qwen2.5: 3b, 7b
- Qwen3: 1.7b, 4b, 4b-2507
- Qwen3.5: 0.8b, 2b, 4b, 9b
- Gemma3: 1b, 4b
- Gemma4: e2b, e4b
- Llama3.2: 1b, 3b

It also has 2 placeholder entries (`"placeholder": true`, repo `TODO-neon-brass/...`) for future fine-tunes. `neon-brass-gemma4-e2b-ft` is the Halo competition model: a Gemma 4 E2B derivative under the Gemma Terms of Use, played as a q4_0 GGUF.

The top-level `"default"` (read with `AiModelCatalog.default_entry()`) is `qwen3-1.7b`. `recommended()` and the UI picker sort it first.

GGUFs download to `user://models/<repo>/<file>` with `.part` resume, and are never written into the repo. Set `HF_TOKEN` for gated repos.

I checked both download paths end to end (#11):
- **Ollama `/api/pull`** with streamed progress, via `llm_smoke.gd -- --pull=<id>`: gemma3:1b, 769 MB in 21 s; qwen2.5:7b, 4.7 GB in 88 s; qwen3:4b, 2.5 GB in 44 s.
- **GGUF from Hugging Face** (`gemma3-1b`, 806 MB), via `llm_smoke.gd -- --download=gemma3-1b --serve`:
  1. I killed the download at 425 MB. Re-running resumed from the `.part` file.
  2. It spawned `llama-server` and passed the `/props` probe.
  3. It made one fixture decision: 1 valid command, 1.24 s.
  4. It stopped the server.

**Disk space (#26).** `AiModelDownloader` guards both download paths:
- **Before starting**, it refuses a download unless `min_free_after` (default 2 GB) would stay free once the download completes. Bytes already on disk count toward the download. For Ollama it checks the store at `OLLAMA_MODELS` (default `~/.ollama/models`), and only when the server is local.
- **While running**, it re-checks free space every 64 MB. Below `abort_floor` (default 0.5 GB), or on a failed write, it aborts the download.
- **Partial files.** After a space failure it deletes the model's `.part` files, or the Ollama `*-partial*` blobs created during that pull, so a failed attempt never leaves the disk fuller than before. Network failures still keep the `.part` file so the download can resume.
- **Testing it.** `llm_smoke.gd --pull/--download ... --min-free-gb=N` sets the margin. With a huge margin, both paths refuse immediately and report free space and the path they checked.

## Stubbed or untested

- The fine-tune catalog entries are placeholders.
- The remote API clients (Anthropic, OpenAI, Gemini, OpenRouter) and match setup's list-models calls (#77) are tested only against mock servers, because no real key was available.
- MLX was not installed, so it is covered by the OpenAI-compatible mock and has not been tested live.
- The Anthropic client does not stream; its thinking arrives with the final response.
- Thinking-token counts from Ollama are estimates (chars/4), flagged with `reasoning_estimated`.

## Deviations and requests for the lead

- The model catalog lives at `game/ai/data/model_catalog.json` (the AI lane owns it), not `game/data/`.
- `AiFactory.create(cfg, player, faction := "")` takes an optional third argument. Without it, controllers learn their faction from `obs.faction`.
- `ctx.last_results` was added in `game/runner/match_runner.gd` (a minimal AI-lane edit, as requested). It is `[{"cmd": {...}, "result": {"ok", "error"?, "detail"?}}]` for the controller's previous decision. Results for commands not applied yet read `"pending"`. The spec §8 ctx line could mention it.
- Resolved (#24, sim lane): multi-unit commands used to be rejected whole when one listed unit had died during the think delay (error `dead`). That was the most common LLM rejection, because an LLM's unit lists are 50–200 ticks old when applied. Now dead or unknown ids are skipped and listed in the result's `"skipped"` (docs/spec.md §5).
- Observation compaction for prompts happens in this lane (`AiPrompt.compact_obs`). The exact user prompt is recorded in `prompt_meta.user_prompt`.
- `note` is returned as the first command and `wait` as the last. Both count toward the 12-command cap, matching the runner.
- Resolved (sim lane, #50 follow-up): the v2 ring trap (a unit in its goal ring but out of range searched for a path every tick and froze its army) is fixed in the v2 sim; see "Ring trap (fixed in the sim)" above. The v2 bot no longer works around it.
- Resolved (sim lane, #50 follow-up): `build` of the same type at an own unfinished site's top-left resumes the site, and the observation names its `builder`. The v2 bot resumes sites whose builder died or stalled (see "Construction sites"). There is still no `cancel`, so a site written off while enemy army stood at it keeps its tiles.
- Resolved (sim lane, #50 follow-up): v2 `own.units` stays per unit up to `pop_max` (60) instead of grouping by type above 30, so focus fire, siege spacing, builder checks and per-worker mining keep per-unit data all game. (v1 still groups above 30.)
