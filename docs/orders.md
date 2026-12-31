# Player orders: your strategy and live orders for an LLM seat

*Issue #51. Approved by Akshay on 2026-12-11. Code: `game/ai/orders.gd`, `game/ai/llm_controller.gd`, `game/ai/prompt.gd`, `game/runner/match_runner.gd`, and in `game/ui/` the files `match_setup.gd`, `thinking_panel.gd`, `game_screen.gd` and `match_driver.gd`.*

Every LLM seat gets four things:

| | What | Where it goes | Set by |
|---|---|---|---|
| 1 | The rules | System prompt: rules only, identical for every model and both sides | Us, generated from `game/data` |
| 2 | The model | Controller config (`llama_server`, `ollama`, `remote_api`, any OpenAI-compatible URL) | The player |
| 3 | The player's strategy and orders | An ORDERS block at the top of the user message | The player |
| 4 | The state | The rest of the user message, every turn | The game |

The system prompt never carries player text. There are three reasons:
- **Fairness.** It is the one thing every model shares, so its `system_hash` stays identical across seats.
- **Training.** It is the prompt SFT v3 and GRPO train on.
- **No memory between turns.** Each decision is one standalone call, so an order has to be repeated every turn anyway. Pre-match strategy and live orders therefore share one channel.

Because the block sits before the tick line, it is part of the prefix that repeats every turn, so llama-server's prompt cache and Anthropic caching still cover it.

Bot profiles ([profiles.md](profiles.md)) are strategy-mode seats written as files: a profile's prompt is its strategy, sent in the same ORDERS block under the same 600-character cap.

## Modes

The modes are set by the controller config key `mode`.

| Mode | Strategy | Live orders | Use |
|---|---|---|---|
| `benchmark` (default) | ignored | ignored | Halo, evals, leagues, the headline rating. Prompts are byte-identical to before this feature. |
| `strategy` | yes, fixed for the match | no | "Bring your own strategy" matches: the entry is the model plus its strategy, and it is rated as one. |
| `coached` | yes | yes | A human coaches the AI during the match. Unrated: human skill decides too much. |

Orders take priority over the model's own judgment. The block tells the model to follow them when the rules allow, and to say why in its PLAN line if one cannot be done or looks risky. This keeps adherence measurable.

## The prompt

The block appears only when there is something in it. A v2 user message with orders:

```
You play the HACKERS. Tick limit 24000.
ORDERS FROM YOUR PLAYER (follow them when the rules allow; if one cannot be done or looks risky, say why in PLAN)
- Strategy: Expand early: take a second base before building a big army. Research the Overclock doctrine. Scout at 3:00.
- Latest order (given at tick 6420, 12 s ago): Pull back to the turrets and build antiarmor.
Tick 6660 (05:33).
...the state, unchanged...
```

Where the block goes:
- **v2 and v1 `prompt: "rules"`:** after the side line, before the tick line (`AiPrompt.user_message_rules(..., orders)`).
- **v1 lite and the JSON (`full`) prompt:** the block opens the user message.

Size caps keep both seats on an equal footing and keep turns fast; in fast mode, thinking time costs game time:

| Part | Cap | About |
|---|---|---|
| Strategy | 600 chars | 150 tokens |
| Notes | 300 chars | 75 tokens |
| An order | 200 chars | 50 tokens |

## Config

```json
{"type": "remote_api", "provider": "anthropic", "model": "claude-sonnet-5-5", "api_key_env": "ANTHROPIC_API_KEY",
 "mode": "strategy",
 "strategy": {"fields": {"opening": "boom", "doctrine": "overclock", "masts": "contest"}, "notes": "Scout at 3:00."}}
```

- **`strategy`:** free text, or `{fields, notes}`. `AiOrders.compile` turns the fields into sentences, in form order, then appends the notes.
- **Fields** (`AiOrders.FIELDS`): `opening`, `army`, `doctrine` (v2), `masts` (v2), `attack`.
  - Options that do not exist for the seat's faction or ruleset are dropped; `AiOrders.warnings` names them.
  - Example: drones (Suits only) asked of a Hackers seat.
- **Presets** (`AiOrders.PRESETS`) fill the form. Their names follow the v2 league archetypes, so league games can supply training rows for each one (see Training).
  - v2: Rush, Timing attack, Fast expand, Turtle and tech, Mast control.
  - v1: Rush, Timing attack, Economy first.
- **`orders`** (coached only): `[{"tick": 1200, "text": "Attack now."}]` gives orders at fixed ticks. Use it for headless adherence runs and tests.

Records:
- **Decision records:** carry `prompt_meta.orders_mode` and `orders_block`, plus `order` and `order_tick` once a live order exists. A benchmark seat's `prompt_meta` is unchanged.
- **Match summary:** `players[i].orders_mode` and `orders` (the count) appear for non-benchmark seats only.
- **Trace format:** no new line types, so `validate_traces.py` passes as before.
- **Conversation.** The [training record](training-record.md) keeps each instruction and its first receipt in `x.talk.ndjson`. The decision stamp reflects the words in that prompt, even if a new order came while the model was answering.
- **Training export:** `halo_export.py` skips every decision made with an ORDERS block in its prompt (strategy or coached seats, and a teacher given `record_prompt.orders`) and counts them in its summary (`orders_decisions_skipped`, `orders_skipped_by_mode`). `--include-orders` keeps them, tagged `metadata.orders_mode`. Benchmark rows are byte-identical to before.

## Delivery and wake-up

- `MatchRunner.submit_order(p, text)` passes the order to the controller (`LlmController.set_order`). It returns `{ok, tick}` or `{ok: false, error}`, where the error is `not_coached`, `bad_player` or `rejected`. Sending `""` clears the order.
- An order wakes the seat:
  - a seat in `wait()` decides on the next tick;
  - a seat whose call is already in flight decides again as soon as that call returns, skipping its wait.
- The UI reaches the runner through `MatchDriver.submit_order`.

## UI

**Match Setup.** Each LLM or Remote API slot has an ORDERS FROM YOU section:
- **Mode:** Benchmark / Strategy / Coached.
- **Preset**, the form fields and **Notes**.
- **A preview** of the exact text the model will get each turn, with an approximate token count.

A benchmark slot adds nothing to the config.

**In the match.** The thinking card of a strategy or coached seat shows the STRATEGY line. A coached seat's card also has:
- the current ORDER, with the time it was given;
- under it, the first PLAN line the model wrote after receiving it, so the player can see whether it took the order on;
- quick orders (Defend, Attack, Expand, Masts, Tech, Scout, Clear; v1 swaps Expand / Masts / Tech for Economy);
- a text box. Enter focuses it, Enter sends, and Esc leaves it.
- voice ([voice.md](voice.md)): a MIC button (M toggles it, hold V to talk, in spectate) and the live transcript. A
  spoken order goes through `submit_order` like a typed one and is recorded the same way.

**Fog.** With one coached seat, the spectator view is locked to that seat's fog, and F2 refuses with an alert, so the coach cannot relay what the model cannot see. With two coached seats on one screen, F2 switches between P1 and P2 only, and Setup warns that neither side's fog is private.

## Tests

```sh
godot --headless --path game -s res://ai/tests/run_all.gd     # includes test_orders.gd: form, block, prompt invariants, controller modes, runner wake-up
godot --path game --resolution 1600x900 -- --spectate [--ruleset=v2] --orders-check[=<dir>]   # end to end through the UI against a mock model server
python3 harness/v1_lock.py check                              # v1 unchanged (36/36)
```

`test_orders.gd` checks that:
- the system prompt is identical with and without orders, in every mode and prompt path;
- a benchmark seat's user message is byte-identical to the one built without this feature;
- the block sits where this document says.

`--orders-check` drives a real spectate match:
- **Setup:** P1 is a coached LLM answered by `ai/tests/mock_llm_server.gd`. Its strategy uses only options of the
  ruleset being run: Fast expand and Contest the masts on v2, Economy first on v1. Run it on both rulesets.
- **Startup:** the strategy reaches the model, and vision is locked.
- **Quick order:** the Attack button wakes the seat out of `wait(200)` within a tick, the next request carries the order, the system message is unchanged, and the card shows the reply.
- **Typed order:** Enter focuses the box, and a typed order reaches the model.
- **Trace:** the written trace validates.

## Benchmark identity (merge check, 2026-12-11)

This feature was merged into `akshay-rakheja/increase-game-complexity-for` at be0e4bb on the branch `akshay-rakheja/orders-merge`. With no orders, the merged code was rendered the same way as be0e4bb and compared by sha256. Everything matched.

Rerun the check after any re-merge:

```sh
python3 harness/prompt_identity.py <data-branch head> <merged commit or .> --orders --matches   # exit 0 = identical
```

- Compare two revisions that share `game/data` and the scripted bot. The rules prompt is generated from `game/data`, and the teachers follow the bot's presets.
- The tool was checked against a known change: `66c3707` vs `be0e4bb` reports 20 differences, all in the v2 teacher PLAN lines and the later prompts whose notes carry them.

**Prompts.** `game/ai/dev/prompt_identity.gd` renders 234 prompts per checkout. The v1 observation is fixture `mid_game` as the Suits; the v2 observation is `v2_mid_game` as the Hackers.
- **LLM seats:** prompt `lite`, `rules`, `full`, and `rules` with `max_commands` 12 (the eval seat). Each in native, text and hybrid tool protocol, with and without notes. It renders the system prompt, the user message and `prompt_meta`.
- **Scripted teachers:** `record_prompt` in rules style at levels normal and hard, three decisions in a row so the recorded notes feed the later prompts. Also v1 rules without the advisor, the v1 lite default, and the v2 default. It renders the system prompt, the user prompt, and the rest of `prompt_meta` with the PLAN line and commands.
- **Result:** the list of 234 hashes has sha256 `47982e1a261236f61060249ef971bf545a9f06dcf27b6e8516b9abb0d7206206` on both checkouts, and all 234 dumped prompt files are byte-identical.

| Prompt (sha256, first 16 hex) | v1 | v2 |
|---|---|---|
| System, rules-only, 12 commands: eval seat = every teacher row | `bead8d586d568d53` | `bfd234b9c677e6b1` |
| System, rules-only, LLM default (6 commands) | `f9ac2283bfb531c2` | `1aa4b7af71194d9c` |
| User, rules, no notes (LLM seat = teacher's first prompt) | `05f85f54c623805e` | `e042951543c6626a` |
| Teacher user, rules, normal, third decision (with notes) | `6398d5dcb4411dfa` | `0c7b6275b04da3b4` |

**Traces (`--matches`).** Each checkout plays one 6000-tick match per ruleset on seed 4242, hard vs normal. Both seats record with `variant_league.py`'s `RULES_PROMPT` (v1) or `RULES_PROMPT_V2` (v2).

| Hash (first 16 hex) | v1 | v2 |
|---|---|---|
| Final state hash | `00000000d26d06aa` | `00000000f2d84158` |
| Teacher decisions | 832 | 572 |
| All teacher user prompts, joined | `28145549ffdc159f` | `4e0a9ac790a97e22` |
| Every decision record | `6f5d509f29abb511` | `f0d5708706200731` |

In the trace files, only `git_sha`, the trace and replay paths in `match_start`, and `wall_ms` differ.

**Export.** Apart from the new `prompt_identity.py`, the merge leaves `harness/` unchanged. Each revision's own `halo_export.py` gives the same rows once `metadata.git_sha` is set aside.
- With the harvest flags (`--controller-type scripted --plan-placement split --thinking-style none --ruleset vN`): v1 is 832 rows, `f5250f71a7440999`; v2 is 572 rows, `ba8a11cdfff5455d`.
- With the defaults: v1 `e02ee873d96e75d0`, v2 `91d21a7f6b7e52df`.

**With orders.** `prompt_identity.gd --orders` covers `lite`, `rules` and `full` in strategy and coached mode, in both rulesets: 40 of 40 checks pass.
- The system prompt equals the benchmark one in every case.
- The block follows the side line for v2 `lite`/`rules` and v1 `rules`. It opens the message for v1 `lite` and for `full` in both rulesets.
- Deleting the block gives the benchmark message byte for byte.
- The same holds for a teacher given the block through `record_prompt.orders`.

## Not done yet

- **Adherence measurement.** Run the same seeds with and without a strategy, on Sonnet and SFT v3, and score from traces: doctrine chosen, unit mix, expansion timing, mast hold time, first attack tick. Paid Sonnet runs need Akshay's go-ahead.
- **Training (after the Halo cutoff, Dec 13).** The SFT v3 Gemma has never seen an ORDERS block and will likely ignore it.
  - Plan: league games already record each variant's archetype (`controller.variant`, `variants[].archetype`, `controller.preset`). Put that archetype's preset text in the ORDERS block on about half of the SFT rows (`lite_messages` takes `opts.orders`, also in `record_prompt` mode), and leave the other half without, so benchmark play stays in distribution.
  - Caveat from the depth lane (2026-12-11): doctrine presets are currently worth ≤ 0 in their own plans, and the timing, turtle and boom presets lose mostly by expanding late. Doctrines may be redesigned, so check preset texts against the current rules before generating data.
- **Replays.** The sidecar does not record orders yet, so replay thinking cards do not show them. The trace has them.
- **Rating.** Strategy-mode entries (model plus strategy) need their own leaderboard rows; coached games stay unrated.
