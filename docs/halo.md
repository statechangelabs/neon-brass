# Halo export: what we found and what we assume

The exporter reads traces alone. It ignores [training record](training-record.md) files, excludes matches with scripted turns mislabeled as model responses and omits hosted responses unless you pass `--include-hosted`.

*HARNESS lane, 2026-12-06. Code: `harness/halo_export.py` (trace → neutral records) and `harness/halo_adapter.py` (neutral → Halo rows; the only Halo-specific file).*

## What Halo is

[Halo](https://github.com/whitecircle/halo) is White Circle's open-source training framework for LLMs and multimodal models. It covers pre-training, SFT, DPO/SMPO, KTO, reward modelling, distillation, and offline, online and async multi-turn GRPO. It trains Hugging Face models directly and saves standard SafeTensors checkpoints. You launch it as `halo launch <method> <config.yaml>`; the `whitehalo` PyPI package is the launcher for a host machine. The official docs are at <https://whitecircle.com/halo/docs>. The blog post is at <https://whitecircle.com/research/halo>.

The distributed Halo trainer uses NVIDIA GPU kernels. The [local CPU check](training-record.md#try-a-hundred-rows-on-a-cpu) exercises Halo’s data path and the underlying TRL trainer on a small random model. It also writes a Qwen3 data snippet with the assistant marker and a measured length limit.

> Name collision: `context-labs/halo` and the `halo-engine` PyPI package are a different "HALO", an agent trace-analysis tool. They are **not** White Circle's framework.

## Dataset format (from the docs)

Sources: `human-docs/data.md` and `agent-docs/data/dataset-formats.md` in `whitecircle/halo` (branch `main`, read 2026-12-06).

- A dataset is a list of records. It can be a local JSON/JSONL file, Parquet, a Hub id (`repo@split`) or an `s3://` path.
- Conversation columns hold lists of `{"role": "system"|"user"|"assistant", "content": str}`.
- **Tool use keeps the OpenAI message shape.** An assistant turn carries `tool_calls`, a `tool` turn carries its result, and the config key **`tools_field`** names the column that holds tool schemas. A call's `arguments` may be a mapping or its JSON text. Halo parses the text form into a mapping unless the chat template writes it verbatim (Qwen3-native, Ling and GPT-OSS templates). Some templates (Qwen3.5/3.6, Gemma 4, GLM) *raise* on the text form, so **the mapping form is the safe default**.
- **Reasoning:** vLLM and Halo pass an assistant turn's `reasoning_content` (or `reasoning`) to the chat template. A bare `thinking` key is dropped. In preference data, a reply that holds only reasoning counts as empty.
- **Columns per method:**

  | method | required columns |
  |---|---|
  | SFT | `prompt` (List[msg]); renamable via `conversation_field` |
  | DPO / SMPO / Reward | `chosen`, `rejected` (+ optional `prompt`) |
  | KTO | `prompt`, `completion`, `label` (bool) |
  | Offline GRPO | `prompt`, `completions` (List[List[msg]]), `rewards` (List[float]); names fixed |
  | Online / async GRPO | `prompt` (+ `answer`) |
  | Teacher distillation | `messages` |

- **Useful SFT config keys:** `conversation_field: prompt`, `tools_field: tools`, `train_on_completions_only: true`, `train_on_last_assistant_only`. `system_prompt` / `model_supports_system_role` also exist.
- **Mixing sources:** only columns common to every source survive. Keep column types consistent across exports.

## What we export

`python3 harness/halo_export.py <traces...> --out X.jsonl --format {sft|kto|grpo|neutral}`

| format | row | Halo config |
|---|---|---|
| `neutral` | spec §12 record: `messages`, `tools`, `reward`, `return`, `metadata` | (internal; also suits teacher distillation if `messages` is renamed) |
| `sft` (default) | `{"prompt": [system, user, assistant], "tools": [...], "reward", "return", "metadata"}` | `conversation_field: prompt`, `tools_field: tools`, `train_on_completions_only: true` |
| `kto` | `{"prompt": [system, user], "completion": [assistant], "label": return > --kto-threshold, "tools"}` | `completion_field: completion`, `label_field: label` |
| `grpo` | `{"prompt": [system, user], "completions": [[assistant]...], "rewards": [return...], "tools"}` | offline GRPO |

Each export also writes `X.jsonl.halo.yaml`, a data-section snippet to paste into the Halo config.

How each message is built:
- **system:** in priority order, the controller's own `prompt_meta.messages` or `prompt_meta.system_prompt` if the AI lane records them; then a file `game/ai/system_prompt.{txt,md}`; then a built-in fallback that includes the §8 think-time rule.
- **user:** `prompt_meta.user_prompt` if recorded, else the observation JSON from the trace (it already includes `last_decision`).
- **assistant:** `content: "PLAN: <plan>"` (from `raw.plan`; `--no-plan` leaves it empty), `reasoning_content: <thinking>`, and `tool_calls` with one call per command (`{"id": "call_i", "type": "function", "function": {"name": tool, "arguments": {...}}}`). `wait` and `note` stay in, since they are real actions. Commands the sim rejected are dropped by default (`--keep-rejected` keeps them). Commands over the 12-per-decision limit are always dropped. Use `--thinking-style think_tags` for templates that expect `<think>` in the content, and `--arguments-style json` for Qwen3-native.
- **tools:** `game/ai/tools.json` if the AI lane exports one, else `harness/tool_schema.py`, a mirror of spec §5 plus `note`.
- **reward / return:** `reward` is the decision's step reward (§11 shaping). `return` is the discounted return-to-go for that player from this decision, with the terminal ±1 included (`--gamma`, default 1.0).
- **repair:** the tool calls are the commands after the game's repair step (`game/ai/repair.gd`), not the model's own words, which stay in the trace (`raw.tool_calls_raw`, `raw.content`). A model seat's rows carry `metadata.repair_version` when the trace names a version; a v2 export that would mix versions stops unless `--repair N` or `--repair any` is given.
- **filters:** `--winner-only`, `--min-reward`, `--min-return`, `--controller-type llm,remote_api`, `--player`, `--skip-wait-only`. Human decisions are excluded unless `--include-human` is passed.

## Gemma 4 E2B (the competition model)

The Halo competition entry post-trains `google/gemma-4-E2B-it` (track ft-gemma). The game plays the same model as `gemma-4-E2B_q4_0-it.gguf` through llama-server `--jinja` with thinking off, so in-game numbers are for the q4_0 quant; the judges score the bf16 HF checkpoint.

**Chat-template parity** (`harness/template_parity.py`). It renders exported rows with the HF tokenizer's template and with llama-server's `/apply-template` on the GGUF, then diffs them. Both the prompt render (system + user, thinking off) and the full row render are byte-identical. Findings:
- Gemma 4 writes native calls as `<|tool_call>call:NAME{key:value,...}<tool_call|>`, with keys sorted and strings wrapped in `<|"|>`. Its template always renders an assistant's `content` **after** its tool calls. The model writes PLAN first, and llama.cpp drops text that comes after the calls. So export Gemma SFT rows with **`--plan-placement split`**: PLAN goes in one assistant message and the calls in a second. Gemma merges the two into one model turn, `PLAN: …<|tool_call>…`, which is the inference order. The generated `.halo.yaml` then sets `train_on_last_assistant_only: false`. Halo trains a turn written in segments as one span.
- Keep dict arguments (the default). `--arguments-style json` makes the HF template raise.
- `reasoning_content` renders as a thought block `<|channel>thought…<channel|>`, but the game plays with thinking off. Export Gemma rows with `--thinking-style none` unless the student will think.
- The HF render starts with `<bos>`. Don't add special tokens again when tokenizing it.
- The prompt's ADVISOR lines are in Hermes `<tool_call>{json}</tool_call>` form. The untrained model copies that form; the game's text fallback parses it, llama.cpp's native parser does not.

**Held-out eval seeds** (`harness/eval_split.json`, seeds 900000–909999). `run_batch.py` skips them in any batch without `"purpose": "eval"` and refuses other seeds in an eval batch. `halo_export.py` drops their games (`held_out_eval_matches` in its summary). The hold-out is by whole game, never by row.

**Offline decision eval** (`harness/halo_task/`, stdlib apart from the backends). This is the judges' `eval_command`: it needs no Godot and no server.
- Items (`items.py build`): decisions from games on eval seeds where a scripted hard player recorded the student's exact prompt (`harness/batches/eval_items.json`). Each item holds the prompt, an index of what is valid in that state (own unit/building ids, trainable units, build spots, visible enemies, brass nodes, map size) and the reference commands.
- Fresh items (`items.py generate --pool pool.jsonl --exclude eval.jsonl --seed S`): draws new items from the held-out pool, disjoint from the published eval set. Sampling is stratified by phase and intent, with wait-only items capped at 15%.
- Score (`score.py`): parses the reply in the formats the game accepts (native tool calls, Gemma 4 native text, `<tool_call>` blocks, fenced or bare JSON). Each call is validated against the schema and the state. The **agreement** score is the F1 between the reply's intent set and the reference's intent set, with invalid calls removed. An intent is gather, train:<unit>, build:<type>, army:engage/move:home/away, and so on. It also reports valid_call_rate, clean_rate, parse_rate and plan_rate. The reference commands score 1.0 on all of them.
- Run (`eval.py`): `--backend hf` uses transformers with bf16 and SDPA (what the judges run), and `--backend openai` points at any OpenAI-compatible server such as llama-server. Defaults are seeds 0 1 2 and temperature 0.7; `--no-advisor` strips the ADVISOR block.

```bash
python3 harness/halo_task/eval.py --model google/gemma-4-E2B-it --items eval.jsonl --seeds 0 1 2           # GPU, bf16
python3 harness/halo_task/eval.py --backend openai --base-url http://127.0.0.1:18080 --items eval.jsonl   # local GGUF
```

The secondary eval is in-game win rate: `harness/batches/eval_ingame.json` plays E2B with and without the advisor against scripted normal and hard on eval seeds. Its batch-managed `llama_servers` block starts llama-server with the game's flags.

### Ruleset v2

On 2026-12-11 the entry moved to ruleset v2 (docs/spec-v2.md): it is trained and judged on v2. The offline eval follows the ruleset of its items.
- **Items.** `items.py build` reads `.jsonl` and `.jsonl.gz` traces. An item from a v2 game carries `"ruleset": "v2"` and `"map"`. Its state index carries `"ruleset": "v2"` plus the v2 options: `available.research`, tech and doctrine, ability casters and their readiness, unfinished sites (top-left tile and builder), and the valid build tiles (below). The rule facts the scorer needs come from `game/data/v2` when the item is built: count limits, doctrines, and which buildings fire. So build v2 items from the commit the games were played on (`--data-dir` to point elsewhere). `score.py` reads no game data. A v1 item has no ruleset key. v1 output is byte-identical to before: we checked the pool, the sample and the scores on v1 eval traces and on the published v1 file. Build, generate and eval each refuse a file that mixes rulesets.
- **Rules-only.** A v2 item must carry the rules-only prompt. Building, `generate` and eval refuse a v2 item whose prompt contains any of `validate_sft.BANNED_RULES` (`ADVISOR`, `CHEAT SHEET`, `Your last decision took`). The v1 items, which carry the ADVISOR block, are left as they are.
- **Scoring.** v2 items are scored against `halo_task/tools_v2.json`, a copy of `game/ai/tools_v2.json` (a test keeps the two equal). The state checks for each tool:
  - `research`: the tech must be listed as startable now at that lab. A reply is checked call by call, so it cannot start two doctrines, two researches at one lab, or one tech twice.
  - `use_ability`: the caster must have the ability, and it must be ready. Hijack takes a visible enemy worker, jam a visible enemy building that fires, and sweep an x,y on the map.
  - `build`: a worker either resumes an own site of that type that has no builder, or builds a type that can be built now (`available.build`) on a tile from the item's placement set. Within one reply, a later build may not overlap an earlier one, and each type's count limit counts the reply's builds. Brass is not checked, as in v1.
  - Intents: `research:<tech>`, `ability:hijack|jam|sweep`; everything else as v1.
- **Build tiles come from the sim.** In v2 a building may stand on any tiles that meet the placement rule: the whole footprint inside the map, explored, and free of terrain, buildings and brass nodes; a turret must also be near an own finished hq or depot. The prompt says so. The state lists only some valid tiles: the scripted reference builds on an unlisted tile for 57% of its builds (2,837 accepted builds in 200 league games), and sensors never have a listed spot. So `halo_task/placements.py` re-runs each game in Godot (`placements.gd`, using the GRPO branch runner's restore) to every recorded decision. For each type the player may build there, it records every top-left tile where the sim's `placement_error` is empty. `items.py build --placements` stores that set in the item (`state.placement`: one zlib+base64 bitmask per footprint class, about 350 characters per item). The scorer accepts exactly those tiles. Three checks guard the sets:
  - The re-run must pass the source replay's hash checkpoints.
  - The restored state must match the trace's observation at each decision (brass and own building ids).
  - Every build the game accepted for the reference (`accepted_builds`, resumes aside) must be in its set, or the build stops. A v2 item without a placement set is refused.
  - Measured on 2 full training games: 552 decisions in 29 s, 27 checkpoints passed, all 42 reference builds in their sets (26 of them on unlisted tiles), reference score 1.0 on every metric.
  - One caveat follows from using the sim's own verdict: a tile under an enemy sensor the player cannot see is invalid, as the game would refuse it.
- **Train/eval duplicates.** Games on the same map, with the same factions and seats, open with the same states. So early prompts repeat across games even on different seeds. In a 900-game v2 league sample, the share of prompts also seen in another game was 67% before tick 600, 26% at ticks 600–1199, 4% at 1200–2999 and 0.5% from 3000. `halo_task/dedupe.py` matches on the sha256 of the user message, with nothing normalised. Every row shares the system prompt, so it is not part of the key.
  - `dedupe.py pool` drops every pool item whose user prompt appears in a training file. It prints counts by tick band and writes an audit JSON fit to publish: file hashes, counts by band, and the dropped item ids with their prompt hashes, but no prompt text.
  - `dedupe.py train` does the reverse. It lists the training rows whose user prompt is in the pool, and with `--out-dir` writes the training files without them.
  - `items.py build --min-tick T` leaves out decisions before tick T. `build` always writes `report.json`, the tick distribution of the pool and of the sample.
- **Items batch.** `harness/batches/eval_items_v2.json` uses eval seeds 900200–900223, with the map rotating over the v2 pool (8 seeds per map). It plays hard vs normal and hard vs hard in both faction orders, and every seat records the v2 rules-only prompt. Run it only after the v2 freeze, from the frozen commit. Build the items into a new versioned path. The v1 items and the HF dataset stay as they are until `eval_command` is switched on purpose.

```bash
python3 harness/run_batch.py harness/batches/eval_items_v2.json                           # after the freeze only
python3 harness/halo_task/placements.py traces/eval_items_v2 --out <dir>/placements.jsonl  # same frozen commit
python3 harness/halo_task/items.py build traces/eval_items_v2 --placements <dir>/placements.jsonl --out-dir <dir> [--min-tick T]
python3 harness/halo_task/dedupe.py pool --pool <dir>/pool.jsonl --train <every training file> \
    --out <dir>/pool_clean.jsonl --audit <dir>/dedupe_audit.json
python3 harness/halo_task/items.py generate --pool <dir>/pool_clean.jsonl --n 300 --seed 0 --out <dir>/eval.jsonl
python3 harness/halo_task/dedupe.py train --pool <dir>/pool_clean.jsonl --train <training file> \
    --report <dir>/train_hits.json --out-dir <clean training dir>   # for every dataset built later
python3 harness/halo_task/eval.py --model <checkpoint> --items <dir>/eval.jsonl --seeds 0 1 2
```

## Assumptions and open points

1. **Single-turn rows.** Each decision is its own row (spec §10: no multi-turn loop), and the prompt is rebuilt from the trace. If the AI lane's prompt adds more context (for example the rolling notes, which the runner also stores as `notes` on each decision), the exact prompt is only reproduced if the controller records `prompt_meta.messages` or `system_prompt` + `user_prompt`. **Request to the AI lane:** put those in `decide()`'s returned `prompt_meta`, at least once per match for the system prompt.
2. **Offline GRPO needs groups of completions for the same prompt.** Our traces rarely contain identical prompts, so `--format grpo` only groups exact duplicates (`--min-group`, default 2). Real GRPO data would come from branching: fork the sim at a decision, sample N completions, and score each by rollout. This is future work. The deterministic replay makes it feasible: replay to tick T, then branch.
3. **KTO labels** default to `return > 0`. With the current §11 weights, brass shaping outweighs the terminal (about +6 for 6000 brass against ±1 for the result), so `return` mostly measures economy. Use `--winner-only` or a higher `--kto-threshold` until the lead retunes the weights (see the harness report).
4. **Schema drift.** If Halo changes column names or message keys, edit `halo_adapter.py` only.
5. **Not verified by running Halo itself.** That needs Linux and NVIDIA GPUs. The format is checked against the docs, not by a training run.
