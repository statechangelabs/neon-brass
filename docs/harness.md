# Harness: headless matches, traces, replays, batches, Halo export

HARNESS lane. Code: `game/runner/` (GDScript) and `harness/` (Python 3, stdlib only).
Run all commands from the repo root. `godot` means `/opt/homebrew/bin/godot` (4.7.2).

For a [complete dataset from a recipe](training-record.md#make-a-dataset-from-scratch), run `python3 harness/dataset.py harness/batches/training-dozen.json --out export/first-dozen`. For existing traces, see the [training record](training-record.md#record-an-existing-match).

## Quick start

```sh
# 0. once per checkout, and after other lanes add class_name scripts: refresh Godot's class cache
godot --headless --path game --import

# 1. one headless bot-vs-bot match (real sim if game/sim/sim.gd exists, else the dev fake sim)
godot --headless --path game -s res://runner/cli_main.gd -- --match=default --seed=7
#    -> prints one JSON summary line: {"winner":1,"ticks":4886,"wall_ms":1156,"trace":"...","replay":"...",...}
#    -> writes traces/run_default.jsonl, recordings/run_default.replay.json (+ .thinking.jsonl)

# 2. determinism check: re-run the replay and compare final_hash (exit 0 ok, 3 mismatch)
godot --headless --path game -s res://runner/cli_main.gd -- --verify-replay=recordings/run_default.replay.json

# 3. validate traces against spec §11
python3 harness/validate_traces.py traces/run_default.jsonl --replays recordings/

# 4. a parallel batch, with replay verification and aggregate stats
python3 harness/run_batch.py harness/batches/bots.json --verify

# 5. export to Halo SFT rows (see docs/halo.md)
python3 harness/halo_export.py traces/bots --out traces/exports/bots_sft.jsonl

# 6. tests (unit + headless Godot end-to-end; NB_SKIP_GODOT=1 skips the Godot ones)
python3 -m unittest discover -s harness/tests -t harness/tests
```

With `main.gd` wired up (UI lane, see "Interface for main.gd"), the spec §7 form works too:
`godot --headless --path game -- --match=path/to/config.json`.

## CLI (`--` user args)

| arg | meaning |
|---|---|
| `--match=<config.json>` or `--match=default` | Run a match. The config follows spec §6. Relative paths resolve against `$NB_OUT_ROOT`, else the repo root. `default` = scripted vs scripted, hackers vs suits, seed 1234. |
| `--scenario=<name\|path>` | Run one microscenario headless ([scenarios.md](scenarios.md)): `--p0` defaults to `scenario:naive`, seat 1 is the scenario's opponent unless `--p1` is given; the summary line adds `"scenario"`. |
| `--verify-replay=<replay.json>` | Headless determinism check. `--replay=X` together with `--headless` does the same. |
| `--seed=N --speed=F --time-mode=realtime\|fast\|fixed --max-ticks=N --fixed-latency=N` | config overrides (§7) |
| `--thinking-cost=clock\|tokens --tokens-per-second=N --ticks-per-decision=N --fallback-tokens=N --failed-ticks=N` | opt-in token-based thinking cost (#119; clock is the default) |
| `--p0=… --p1=…` | Controller: a JSON object, or shorthand `scripted[:level]`, `llm:<backend>:<model>`, `remote_api:<model>`, `profile:<name>` (a bot profile, [profiles.md](profiles.md)), `scenario[:policy]`, `human`, `dev_bot`, `dev_llm[:latency_ms]`. |
| `--f0=hackers\|suits --f1=…` | factions |
| `--trace=<path> --replay-out=<path> --match-id=<id> --map=<res://…>` | outputs and map |
| `--ruleset=v1\|v2` | Ruleset override (docs/spec-v2.md §1). `v1` removes the key, since a v1 config carries none. See [Ruleset v2](#ruleset-v2). |
| `--dev` | Force the dev fake sim and dev bots (`runner/dev/`). |
| `--allow-fake-llm` | If no AI-lane factory exists, `llm` players become latency-emulating dev bots. |

Exit codes: 0 ok; 1 config or runtime error (stdout gets `{"error": …}`); 3 replay hash mismatch.

Example: an LLM against a bot, fast mode, from the shell:
```sh
godot --headless --path game -s res://runner/cli_main.gd -- --match=default \
  --p0=llm:ollama:qwen2.5:7b-instruct --p1=scripted:normal --time-mode=fast --max-ticks=24000 \
  --trace=traces/qwen_vs_bot.jsonl --replay-out=recordings/qwen_vs_bot.replay.json
```

Three and four seats ([seats.md](seats.md)): `--p2= --p3= --f2= --f3=`, `--seats=3|4`, `--teams=ffa|2v2|a,b,a,b`. A batch pairing
names `"players": [...]` and `"teams": [...]` in place of `p0` and `p1`. `harness/seats_balance.py` writes balanced batches
and prints win rates by faction, map and seat.

## Scheduling (spec §8), as implemented in `runner/match_runner.gd`

For each tick X, with `sim.tick == X` before stepping:
1. Submit the pending commands whose `apply_tick <= X`. Each command goes to `Sim.submit(p, cmd, -1)` and is applied by the next `step()`. Results are written into the decision's trace record.
2. Each AI player with `ready_tick <= X` and no call in flight gets `obs = sim.observe(p)`. The runner injects `obs.last_decision = {cost_ticks, cost_ms, thinking_tokens}`, then calls `decide(obs, ctx)`.
   - In `fast` and `fixed` modes the call is awaited, so the sim is paused. In `realtime` mode it is started and not awaited, so the sim keeps ticking.
   - `ctx = {tick, last_cost:{ms,ticks}, time_mode, player, notes, max_think_ms, match_id}`
3. Submit commands that are already due (cost 0). Then `sim.step()` and collect events.

| | rule |
|---|---|
| cost | Scripted: 0. Token mode (`thinking_cost` below): generated tokens, see below. `fixed`: `fixed_latency_ticks`. `fast`/`realtime`: `ceil(latency_ms / 50)`. `latency_ms` comes from the controller's result, or from wall-clock measurement if missing. |
| timeout | `max_think_ms` (per controller, default 20000). Commands become `[]`. In clock mode the cost is charged as `max_think_ms`; in token mode as `failed_ticks`. The controller's optional `cancel()` is called. |
| apply_tick | `fast`/`fixed`: `T + cost`. `realtime`: `max(T + cost, tick at which the answer arrived)`. |
| next ready | Model seats: `max(apply_tick + 1, T + 1) + wait_ticks`, so they next decide on a state their commands have reached (since 2026-12-12). Scripted controllers: `max(apply_tick, T + 1) + wait_ticks`, at least `T + 10`. `wait` is clamped to 1..200. |
| per decision | At most 12 commands; extras get the result `{"ok":false,"error":"dropped_over_limit"}`. `wait` and `note` are handled by the runner and never sent to the sim (`{"ok":true,"local":true}`). Up to 3 notes of at most 200 chars each are passed back in `ctx.notes`. |

### Token-based thinking cost (opt-in, #119)

By default thinking is charged in wall-clock time, so the same model plays worse on a busy computer. A match config
can opt into a match rule that charges generated tokens instead:

```json
"thinking_cost": "tokens"
```
or, with explicit rates (these are the defaults):
```json
"thinking_cost": {
  "mode": "tokens",
  "tokens_per_second": 50,
  "ticks_per_decision": 2,
  "fallback_tokens": 128,
  "failed_ticks": 20
}
```
`"clock"` (or `{"mode": "clock"}`, or no key at all) is the original wall-clock rule and records nothing new (an
explicit clock setting is omitted from nested trace/replay config too), so v1, existing v2 records and every earlier
dataset keep their exact shape.

In token mode, for a non-scripted seat:
- **charge:** `cost_ticks = ticks_per_decision + ceil(completion_tokens * 1000 / (tokens_per_second * TICK_MS))`.
  `tokens_per_second` is the model's game-time speed (50 tokens/s means 50 generated tokens cost one second = 20
  ticks). The rate and all other knobs are whole numbers (`tokens_per_second >= 1`, the others `>= 0`), each capped
  at `1,000,000`; reported/fallback token counts are capped the same way so integer arithmetic stays bounded.
- **which tokens:** generated output/completion tokens (`tokens.completion`) only. Prompt tokens are not charged:
  context length and caching are not the player's speed. Reasoning tokens are not added on top because the
  backends' completion/output count already includes them (`tokens.reasoning` stays informational).
- **missing token count:** a successful answer whose backend reported no positive `completion` count (missing,
  null, zero, or non-numeric) is charged `fallback_tokens` instead, so the `token_source` is `"fallback"`.
- **failed calls:** a call that errors or refuses (`raw.error` non-empty) or hits the `max_think_ms` guard is charged
  the flat `failed_ticks` (its own charge, `token_source` `"error"` or `"timeout"`), not token cost and not wall time.
- **scripted seats** stay free (`cost_ticks = 0`, `token_source` `"scripted"`). Humans and online orders are still
  immediate with cost 0.
- `max_think_ms` remains the wall-clock guard on the call; it is not a thinking-cost rule.
- Token mode supersedes `fixed_latency_ticks` for non-scripted seats in any `time_mode`; in `realtime` the usual
  `apply_tick = max(T + cost, arrival tick)` still applies.

The resolved rule is recorded on `match_start`, `match_end`, the summary and the replay as `thinking_cost`. Each
decision record adds `"thinking_cost": {"mode":"tokens", "charged_tokens": n, "token_source": "reported|fallback|timeout|error|scripted|human|online", "token_ticks": t, "fixed_ticks": f, "total_ticks": cost}`. The actual wall-clock `latency_ms`
is still recorded, so busy and idle runs can be compared directly. The next observation's `last_decision.cost_ms` is
the charged game-time equivalent (`cost_ticks * 50`) in token mode, so the model sees the same turn on a busy or an
idle machine. The summary's `players[i]` adds `thinking_tokens` (the total charged tokens). None of these keys exist
in clock mode.

`circuit.py` exposes this as the match-file rule `thinking_cost: "off" | "tokens"` (default `off`); a raw config can
set the rates.

Headless runs are a plain `while` loop over `tick_once()` with no frame limit. The loop yields to the engine only while an async (LLM) call is in flight, which lets HTTP make progress. `realtime` headless runs are paced by wall clock × `speed`.

## Trace (spec §11)

JSONL with `v`, `match_id` and `type` on every line: one `match_start`, then `decision` lines, then one `match_end`. Extra fields the runner adds (validators must ignore unknown fields):
- `match_start`: `time_mode`, `tick_ms`. `controllers[i].impl` is the script that was actually used, either an AI-lane factory or a dev fake. In token cost mode, `thinking_cost` is the resolved rule.
- `decision`: `controller`, `time_mode`, `timed_out`, `next_ready_tick`, `applied_tick`, `notes`, and `raw` (if the controller returns it). In token cost mode, `thinking_cost` breaks down the token/fixed debit (see Scheduling). `reward.shaping` holds the components (`brass`, `value`, `think`) plus the raw deltas (`d_brass_gathered`, `d_enemy_value_destroyed`, `d_own_value_lost`, `interval_ticks`). The player's last decision also has `reward.terminal` and `reward.final`.
- `match_end`: `final_hash`, `final_hash_hex`, `value_lost`, and `players[]` (decisions, timeouts, avg_latency_ms, avg_cost_ticks, commands, rejected, dropped; in token cost mode also `thinking_tokens`, and `thinking_cost` carries the resolved rule).

Reward follows spec §11. A decision's step reward covers the interval from its tick to the same player's next decision, so a decision line is written when the next one starts, or at match end. Value destroyed and lost come from `Sim.stats()[p].value_lost` when the sim provides it. Otherwise they come from `death` events × unit cost from `data/units.json`. `returns[p]` is the sum of step rewards plus the terminal reward, and the validator checks this.

Human players are traced through `MatchRunner.submit_human(p, cmd)`. Each call writes a `decision` line with `controller:"human"`, cost 0 and reward 0.

## Replay (spec §13) and determinism

`recordings/<id>.replay.json` = `{v, config, actions:[{tick, player, cmd}], final_hash, final_hash_hex, ticks, winner, checkpoints:{"1000": hex, …}}`.
- `tick` is the `sim.tick` at the moment the command was submitted, so the command was applied by the next `step()`. Replay re-submits each action at exactly that point. Rejected commands are recorded too, since they replay deterministically.
- Commands are canonicalised before submission, both live and on replay: JSON round-trip, integral numbers become ints, `x`/`y` are floats except for `build`. Live and replayed dicts are therefore identical.
- `final_hash_hex` is the value that gets compared. Godot's JSON reader turns 64-bit ints into doubles, which is why the hex form exists. `checkpoints` hold the state hash every 1000 ticks, so a mismatch reports `first_divergence`.
- The thinking sidecar `<id>.thinking.jsonl` has one `{tick, apply_tick, player, thinking}` line per decision that produced thinking.

To check determinism for a whole batch, run `python3 harness/run_batch.py <batch> --verify`, or set `"verify_replays": true` in the batch. Every replay is re-run in parallel.

## Microscenarios (`harness/scenarios.py`)

Runs one bot on the drills in `game/data/scenarios/` over a list of seeds and writes per-scenario results
(`results.json` and a table); `--compare` sets several results side by side. Usage, output and baselines are in
[scenarios.md](scenarios.md).

```sh
python3 harness/scenarios.py --p0 scenario:naive --seeds 1-10 --verify
```

## Batches (`harness/run_batch.py`)

To play bot profiles against each other by name, `harness/profiles.py match|league <name> ...` writes and runs a batch for you (round robin, both faction orders, a llama-server per local profile, paid seats only with `--allow-paid`); see [profiles.md](profiles.md).

To play one match from a Circuit match file, with contestants, a person or a coach in the seats, use `harness/circuit.py`; see [circuit.md](circuit.md).

Batch file (JSON):
```json
{
  "batch_id": "bots",
  "base_config": {"map": "res://data/maps/district_one.json", "max_ticks": 72000, "time_mode": "fast"},
  "pairings": [{"name": "normal_vs_hard", "p0": {"type": "scripted"}, "p1": {"type": "scripted", "level": "hard"}}],
  "seeds": {"start": 1, "count": 10},
  "factions": [["hackers", "suits"], ["suits", "hackers"]],
  "repeats": 1,
  "parallel": 4,
  "timeout_s": 3600,
  "endpoint_concurrency": {"http://127.0.0.1:11434": 1},
  "verify_replays": true,
  "dev_fakes": false
}
```
- Jobs are pairings × factions (default: all 4 combos) × seeds × repeats. Each match gets the id `<pairing>__<f0[0]><f1[0]>__s<seed>`.
- Parallelism defaults to CPU count / 2. A match with an LLM player holds a slot on its endpoint: `base_url`, or the backend's default URL, or `remote:<provider>`. Each endpoint allows 1 match at a time by default, so local models are never hit concurrently, while bot-vs-bot matches fill the remaining slots.
- Output in `traces/<batch_id>/` (gitignored): `<match_id>.jsonl`, `replays/`, `configs/`, `logs/` (stdout and stderr per match), `manifest.json` (per-match summary, exit code, wall time, verify result) and `stats.json`. Stats cover win rate per controller label, per faction and per pairing, average match length in ticks and game-minutes, average think latency and cost in ticks, and the replay verify tally.
- Flags: `--parallel N`, `--verify`, `--dev`, `--max-ticks N`, `--dry-run`, `--no-import`, `--out DIR`, `--godot PATH`.
- `--stats-only traces/<batch_id>` recomputes `stats.json` from the manifest.
- Friction (v2, [friction.md](friction.md)): `"friction_levels": ["off", "low", "medium", "high"]` (or `--friction-levels off,high`) runs every job at each level. The match id gets the level after the pairing (`<pairing>__<level>__<f0[0]><f1[0]>__s<seed>`), `off` leaves the config without the key, and `stats.json` gains `by_friction` (per level: matches, draws, seat-0 win rate, average length, per-controller tally). `harness/batches/friction_v2.json` runs scripted hard vs normal at every level.
- Before each batch it runs `godot --import` (skip with `--no-import`) and passes `NB_GIT_SHA` to the child processes.

### Long unattended runs (overnight data collection)

```sh
# local + free: scripted hard vs normal/hard in parallel, qwen3:1.7b vs normal one at a time on Ollama
python3 harness/run_batch.py harness/batches/overnight.json --hours 8 --resume
# paid teacher data: Claude Sonnet 5.5 vs the hard bot (export ANTHROPIC_API_KEY first; run one match to measure cost)
python3 harness/run_batch.py harness/batches/overnight_claude.json --until 07:30 --resume
# then: training rows from every finished match
python3 harness/halo_export.py traces/overnight --out traces/exports/overnight_sft.jsonl
```
- `--hours N` / `--until HH:MM` repeat the batch with fresh seeds (the seed block shifts by its span each round) until the deadline. No match starts after it; running ones finish within `timeout_s`.
- `--resume` skips matches whose trace already ends with `match_end`, so a crashed or stopped run picks up where it left off.
- `manifest.json` / `stats.json` are rewritten after every match and merged with earlier runs of the same batch.
- Each match's `players[]` summary has `errors`: LLM calls that failed (missing key, HTTP errors, refusals). A slot with a bad key shows up there, and in the traces as `raw.error`.
- `python3 harness/cost_report.py traces/<batch>` totals API tokens (input, cache read/write, output incl. thinking) and dollars per match, per decision and per wall-clock hour. Run `harness/batches/cost_probe_claude.json` (one paid match) before an overnight Claude batch. The Anthropic client caches the system prompt + tools per request, so after the first call that prefix bills at the cache-read rate.
- `halo_export.py` drops failed or timed-out LLM decisions by default (`metadata.failed`; `--keep-failed` keeps them), so a dead API key never becomes "do nothing" training data.

Sample batches: `harness/batches/dev_smoke.json` (dev fakes, about 1 min), `bots.json`, `llm_vs_bot.json` (Ollama qwen2.5 7B against the scripted bot).

## Ruleset v2

A match config's `"ruleset"` picks the rules (docs/spec-v2.md §1). A missing key means v1, and v1 configs never carry one. v1 behaviour is locked: `python3 harness/v1_lock.py check --replays <v1 replays dir> --n 40` must report every match and replay identical.

**Runner** (`game/runner/`):
- Passes `ruleset` to the Sim. `--ruleset=v1|v2` overrides it on the CLI.
- An unknown ruleset is a config error. v2 reward accounting reads unit and building costs from `data/v2/`.
- `map` can be a `res://` path, a bare name (`"canal_cross"` → `res://data/maps/canal_cross.json`) or `"pool"` (the sim picks `rules.map_pool[seed % len]`). Without a map, v2 uses `rules.default_map`.
- The map actually played comes from the sim (`map_name`, else `observe().map.name`). It is recorded as `match_start.map_name`, summary `map` and replay `map_name`.
- `match_start` and the summary also record `ruleset`.
- `sim.win_reason()` becomes `end_reason` in `match_end` and the summary:
  - values: `"hq" | "elimination" | "mast" | "tick_cap"`;
  - a match the runner stopped at `max_ticks` is `tick_cap`;
  - with a sim that has no `win_reason()`, nothing is recorded.
- `--verify-replay` reports `ruleset`, `map_name` and `end_reason`.
- A controller with `"omniscient": true` gets `sim.observe_full(p)` instead of `observe(p)` (spec-v2 §10):
  - its decisions carry `"omniscient": true`, and `match_start.omniscient` lists the flags;
  - with a sim lacking `observe_full` the match fails at setup (it never silently plays fogged);
  - omniscient games measure the value of information and are never training data.
- These are additive keys. v1 hashes, replays and existing fields are unchanged.

**Batches**:
- `"base_config": {"ruleset": "v2", ...}`. A v2 batch with no `map` leaves it to the sim (not v1's district_one default).
- A pairing may carry `"config": {...}`, match-config overrides for its games only, e.g. `{"map": "long_haul"}`.
- `stats.json` adds `rulesets`, `end_reasons` and `by_map` (matches and average game-minutes) when the summaries record them.
- An omniscient seat's label gets `+omni`, so it never pools with its fogged twin.

**Validation and export**:
- `validate_traces.py` takes the ruleset from `match_start`:
  - v2 adds the `research` tool and warns on enum values outside the v2 tool schema;
  - an `end_reason` outside spec-v2 §9 is an error, and a v2 `match_end` without one is a warning.
- `halo_export.py` gives v2 rows the v2 tools (`game/ai/tools_v2.json`, else the §8 mirror in `tool_schema.py`) and `metadata.ruleset` / `metadata.map`.
- Rows from a friction match carry `metadata.friction` (the level). `halo_export.py` refuses traces that mix friction levels unless `--friction LEVEL` keeps one level (`off` = no friction) or `--friction any` keeps them all ([friction.md](friction.md)).
- One export never mixes rulesets: `--ruleset v1|v2` keeps one, and finding two without it is an error.
- Matches with an omniscient seat are never exported.
- v1 rows are byte-identical to before.

**League** (`harness/variant_league.py gen --ruleset v2`):
- Variants come from the v2 archetype table at the top of the v2 block: `V2_COMMON`, `V2_ARCHETYPES`, `V2_PINNED`.
- The archetypes are rush, timing, boom, turtle, `tech_swarm` / `tech_overclock` / `tech_fortress` / `tech_drone_wing`, masts, harass, adaptive and wild.
- Knob names, meanings and defaults are the v2 bot's knob table in docs/ai.md ("Ruleset v2 > Knobs"); the ranges sit around its normal level and presets. Variants play level `normal` with the drawn tune. To change what the league explores, edit the table, nothing else.
- Doctrines are faction-locked, so they live in the per-faction `"hackers"` / `"suits"` overrides that the bot merges.
- A tech archetype always plays its doctrine's faction: the variant carries `"faction"` and its games are seated to match.
- Paced and fast variants each take the archetypes in turn.
- Paced seats record the rules-only prompt with `"ruleset": "v2"`.
- `--diverse`, evolve (`--parent-batch`) and `--rematch` work as in v1.
- Each game's map is `maps[seed % len]`, written into its pairing's `config`. The list is `rules.map_pool`, or `--maps a,b`; `--maps pool` leaves the draw to the sim.
- `--voi` appends value-of-information games on fresh seeds after the league's:
  - `--voi-twins` fixed and `--voi-adaptive-twins` adaptive variants each play normal, hard and `--voi-opps` other fixed variants, `--voi-games` seeds per pair;
  - each game is played twice on the same seed, map, seats and factions, once fogged (`voi_f*`) and once omniscient (`voi_o*`, seat `<variant>+omni`);
  - adaptive variants play `--voi-adaptive-games` games against each fixed archetype (`voi_a*`);
  - no VOI seat records a prompt;
  - this also works for v1, where there are no adaptive games.
- Leagues never mix rulesets:
  - `rate` refuses mixed batches, writes `"ruleset"` into a v2 table and skips omniscient games;
  - evolve, rematch and `select` refuse a parent, ratings or batch of another ruleset;
  - `select` drops rows of another ruleset (`other_ruleset`) and rows from VOI games (`voi_game`).

**Depth report**:
- Besides the v1 scorecard (unchanged), `depth_report.py` reports:
  - `ruleset` (it refuses mixed batches);
  - `end_reasons` (shares of hq / elimination / mast / tick_cap);
  - `minutes_by_map`;
  - `voi.adaptive`: the adaptive group's mean win rate against the fixed archetypes, each weighing the same, minus the best fixed archetype's mean against the other fixed archetypes. Anchors are out of both, so the VOI schedule cannot tilt it. docs/depth.md target: ≥ +10 points.
  - `voi.omniscient`: the twin's mean score omniscient minus fogged over paired games, overall, fixed vs adaptive, and per group. Target: ≥ 10 points.
- `counter_pick` (both rulesets): for each strategy in the equilibrium mix, the best observed counter's rate against it, weighted by the mix, minus 0.5. It reads only the win matrix, so it measures whether knowing the opponent's plan pays even when no bot adapts well. docs/depth.md target: ≥ +10 points.
- Every other metric uses fogged games only.

A full v2 league with value of information (paced variants' rows become SFT data; at most 3 parallel Godot processes on a shared machine):
```sh
python3 harness/variant_league.py gen --ruleset v2 --variants 120 --games 3000 --anchor-frac 0.2 --voi \
    --seed-start 40000 --out harness/batches/league_v2r_g1.json
python3 harness/run_batch.py harness/batches/league_v2r_g1.json --parallel 3 --resume
python3 harness/variant_league.py rate harness/batches/league_v2r_g1.json traces/league_v2r_g1 \
    --out traces/league_v2r_g1/ratings.json
python3 harness/depth_report.py harness/batches/league_v2r_g1.json traces/league_v2r_g1 --matrix \
    --out traces/league_v2r_g1/depth.json
# next generation (same flags as v1; the ratings say ruleset v2)
python3 harness/variant_league.py gen --ruleset v2 --parent-batch harness/batches/league_v2r_g1.json \
    --parent-ratings traces/league_v2r_g1/ratings.json --keep 15 --opp-top 15 --anchor-frac 0.3 --fresh 6 \
    --prefix x --seed-start 50000 --voi --out harness/batches/league_v2r_g2.json
# SFT rows
python3 harness/variant_league.py harvest harness/batches/league_v2r_g1.json traces/league_v2r_g1/ratings.json \
    traces/league_v2r_g1 --min-opp-elo 900 --out exports/league_v2r_g1_raw.jsonl
python3 harness/variant_league.py select harness/batches/league_v2r_g1.json traces/league_v2r_g1/ratings.json \
    exports/league_v2r_g1_raw.jsonl --cap-per-variant 300 --balance-factions --out exports/league_v2r_g1.jsonl
```
With the defaults, `--voi` adds about 620 games to a 3,000-game league:
- 11 twins × 6 opponents × 3 seeds × 2 = 396 paired games;
- 11 fixed archetypes × 20 = 220 adaptive games.

## Cloud runs (HF Jobs CPUs + this Mac): `harness/cloud/hf_batch.py`

A scripted batch can be split between this Mac and Hugging Face Jobs CPU machines, with all shards running at once. The CLI needs `huggingface_hub` (`uv run --with huggingface_hub python3 harness/cloud/hf_batch.py …`). The HF token comes from `~/.cache/huggingface/token`; jobs receive it as the `HF_TOKEN` secret.

```sh
B=harness/batches/X.json; L=harness/batches/X.ledger.json; H="uv run --with huggingface_hub python3 harness/cloud/hf_batch.py"
$H determinism --sha <frozen sha> --pairings 30          # gate first: N games here and in one cloud job, at that sha
$H split $B --sha <frozen sha> --cloud-shards 8 --flavor cpu-xl --local-rate 41 --canaries 48
$H launch $L --flavor cpu-xl --max-cost 30                # refuses if every job running to its hard timeout costs more
$H run-local $L --parallel 8                              # the local shard, in another terminal, while the jobs run
$H status $L [--wait]                                     # stages, start/end, billed minutes, cost -> ledger
$H cancel-all $L                                          # every unfinished job of the run (ledger ids + nb-run label)
$H collect $L --out traces                                # download, verify, gate, merge -> traces/<batch_id>/
```

**Split.** The batch expands into games: one pairing × one faction order × one seed, with repeats kept together. The games are dealt into:
- a `local` shard sized for the Mac (`--local-rate`, games/min at `--parallel 8`);
- K cloud shards (`--cloud-rate` per job, plus `--overhead-min` of start-up), sized so every shard ends at about the same time.

`--canaries N` evenly spaced games are played both in the local shard and in a cloud shard (spread over the cloud shards). Shard files are ordinary run_batch batches named `<batch_id>__local` / `__c000`… with a `shard` key, and they keep the original match ids. `split` checks that every game is in exactly one shard (canaries in exactly one local and one cloud shard). Scripted seats only: a batch with LLM seats or llama-servers is refused.

**Code.** Both sides run `git archive <sha> game harness`, so the code is the commit, never the working tree:
- `launch` uploads the archive to the private dataset repo `akshayrakheja/neon-brass-cloud-runs` (it refuses a public repo) as `code/<sha>.tar.gz`;
- every job checks the tarball's sha256 and the commit id that git embeds in it against the run's sha before running;
- `run-local` plays the local shard from the same archive, extracted outside the repo (`~/.cache/neon-brass-cloud/src/<sha>`);
- traces and manifests record that sha (`NB_GIT_SHA`; a tiny `git` shim covers commits whose `common.git_sha` predates it).

The in-job runner (`harness/cloud/job_entry.py`) is shipped next to the code with its own sha256, so it also works for commits that predate it.

**Jobs.** One HF job per cloud shard, image `python:3.12-slim`:
- **Godot:** downloads the official Godot 4.7.2 Linux build, checks it against the pinned SHA-512 and checks that `--version` is `4.7.2.stable.official.ed1daf0bf` (the Mac's build).
- **Games:** runs `run_batch.py` with parallel = the job's cores.
- **Checkpoints:** every `--checkpoint-min` (15) minutes, uploads the games finished so far as a tar part plus the manifest to `runs/<run_id>/out/<shard>/`.
- **Soft stop:** stops before the hard timeout.
- **Final upload:** always uploads a final part, `manifest.json`, `stats.json`, `run_batch.log` and `done.json` (host, CPU model, Godot build, phases, games/min).
- **Timeouts:** every job has a hard timeout (`--timeout`, default 1.5 × eta + 15 min) and a `--scheduling-timeout` (30 min), so a job that cannot get hardware fails instead of starting late.

**Ledger.** `<batch>.ledger.json` sits next to the batch; commit it. Per run it holds:
- the split, shard files and hashes;
- the code sha, `game/` tree and tarball hash;
- for every job: id, flavor, hard timeout, launch/start/end times, billed minutes and cost;
- events (launch, local start/end, cancel, collect) and the collect result with the gate.

`launch` writes each job id as soon as the job exists. If launching fails partway, it cancels the jobs it started. `collect` refuses while any job is still running (`--partial` overrides).

**Collect.**
1. Downloads every cloud shard and checks each part's sha256 against `parts.json`.
2. Checks per shard: `done.json` exists, its git sha and Godot build are the run's, and every ok game has a complete trace whose winner, ticks and `git_sha` match the manifest.
3. Merges the local shard dirs (`traces/cloud/<run_id>/local/*`) and the cloud shards into `traces/<batch_id>/`: gzipped traces, replays, configs, logs, one `manifest.json` and `stats.json`.

The merged manifest adds:
- `shards`: provenance per shard: kind local/cloud, host, Godot build, git sha, job id, flavor, times, cost;
- `shard` on every match;
- `missing`, `failed`, `unexpected` and `duplicates_ok` match ids;
- `quarantined`;
- `determinism_gate`.

Missing or failed games are written to a `rerunN` shard; play it with `run-local --shard rerunN`, then collect again.

**Determinism gate (hard).** Every game played both locally and in the cloud (the canaries) is compared:
- winner, ticks, `final_hash_hex`, end reason, returns, end stats;
- a hash of the decision stream (player, tick, commands and results per decision);
- a hash of every recorded teacher prompt (system + user text), of the bot's thinking/plan/notes, and of the rewards.

The gate passes only if every declared canary was compared and all are identical. Otherwise the cloud games go to `traces/<batch_id>.cloud_quarantine/`, never into the batch dir, and `collect` exits 1. `hf_batch.py determinism --sha X` runs the same check on its own: it plays N sampled games (default 30 from league_v2r_g1) locally (`--local-parallel 2`) and in one cloud job. It writes the report to `harness/batches/cloud/<run_id>.determinism.json` next to the ledger, and exits 0 only on a pass. `compare DIR_A DIR_B` compares any two batch dirs.

**Measured 2026-12-11** (league v2 scripted games, about 14k ticks; ledgers `harness/batches/cloud_det_v2.ledger.json` and `cloud_smoke_v2.ledger.json`):
- **Determinism at d6037eb** (`game/` tree identical to be0e4bb): 30/30 games identical between the Mac (arm64, macOS 26.5, Godot 4.7.2 official) and HF Jobs (x86_64 AMD EPYC 7R13, Linux 6.12, glibc 2.41, the same Godot build). The comparison covered winner, ticks, final hash, the decision stream (18,416 decisions), all 4,672 recorded teacher prompts (byte-identical), thinking and rewards. The cloud's own replay verification passed 30/30. In the smoke run, 6/6 canaries were identical on a cpu-upgrade and a cpu-xl host.
- **Speed per Godot process:**

  | machine | ticks/s per process |
  |---|---|
  | Mac (41 games/min at `--parallel 8`) | ~1,200 |
  | cpu-upgrade (8 vCPU, $0.03/h) | 270–305 |
  | cpu-xl (16 vCPU, $1.00/h) | 633 |

- **Per job at steady state:**

  | flavor | games/min | cost per 1,000 games |
  |---|---|---|
  | cpu-upgrade | ~9–10 | ≈ $0.05 |
  | cpu-xl | ~42 (about one Mac) | ≈ $0.40 |

  cpu-performance is not measured.
- **Overheads:** a job starts 17–32 s after launch; the Godot download and check take under 2 s. A 50-game shard uploads in 5–36 s, about 300 KB per game (16 MB per 50 games).
- **20k games, all shards finishing together:**
  - cpu-xl: about 8 jobs plus the Mac for about 1 h, ≈ $8–10;
  - cpu-upgrade: about 31 jobs plus the Mac for 1 h, or 19 jobs for 1.5 h, ≈ $1;
  - the limit on concurrent jobs per account is not documented and was not probed (at most 2 jobs ran at once here).

## Interface for main.gd (UI lane) and rendered modes

```gdscript
# main.gd _ready():
if Runner.run_from_args(OS.get_cmdline_user_args()):
    return   # headless match / verify: the runner prints the summary and quits the tree itself
```
`run_from_args` returns `false` for anything it does not own: the menu, rendered matches (config `headless: false` in a windowed run) and rendered `--replay`. For rendered play or spectating:
```gdscript
var r = Runner.prepare_match(args, config_dict)   # {"runner": MatchRunner, "error": String}
var runner = r.runner
runner.decision_started.connect(...)   # (player, tick): show "thinking..."
runner.decision_made.connect(...)      # (player, info{thinking, commands, cost_ticks, latency_ms, ...}): thinking panel
func _process(delta): await runner.advance_realtime(delta)   # realtime mode at runner.speed
runner.submit_human(player, cmd)                             # human input, traced
runner.sim.view(-1)                                          # rendering
runner.finish()                                              # when runner.is_over(); writes trace end + replay
```
`ReplayIO.verify(path)` is the headless re-simulation. A rendered replay player can follow the same loop (submit actions at their tick, then `step()`) and read thinking from the sidecar.

## How the runner finds Sim and controllers (`runner/factory.gd`)

- **Sim:** `res://sim/sim.gd` (`Sim.new(config)`). If it is missing, or `--dev` / `"dev_fakes": true` is set, the runner uses `res://runner/dev/fake_sim.gd`.
- **Controllers:** the runner looks for the first existing file among `res://ai/controller_factory.gd`, `res://ai/factory.gd` and `res://ai/controllers.gd`. That file must have a static `create(cfg: Dictionary, player: int) -> Controller`; `make`, `from_config` and `create_controller` are also accepted. Without one, `scripted` falls back to the dev bot. `dev_bot` / `dev_llm` always use the dev bot, which reads only §9 observation fields, so it also drives the real sim. `llm` fails clearly unless `--allow-fake-llm` is passed.
- Controller result keys the runner reads: `commands`, `thinking`, `latency_ms`, `tokens`, `raw`, `prompt_meta` (`model`, `backend`, `system_hash`, optional `system_prompt`, `user_prompt`, `messages` for export). Optional methods: `prompt_meta()`, `cancel()` (called on a `max_think_ms` timeout).

## Dev fakes (`game/runner/dev/`)

- `fake_sim.gd` is a small deterministic stand-in with the §2 API. The HQ trains workers and infantry, and the sim handles barracks, gathering, combat and the HQ win condition. Integer milli-tiles and a seeded RNG make its replays verify.
- `fake_bot.gd` is a §9-only bot: it gathers, trains, builds one barracks and attack-moves. With `latency_ms > 0` (`dev_llm`) it awaits a timer and returns thinking text and token counts, which exercises fast, realtime and timeout accounting without a model.

**Local GGUF players and eval seeds.** A batch can start its own llama-servers. `"llama_servers": [{"gguf": "local:gemma-4-E2B_q4_0-it.gguf", "port": 18080}]` starts each one with the game's flags (`--jinja`), unless something already answers on that port, and stops it at the end. `local:` means the game's local model folder (`$NB_MODELS_LOCAL` overrides). Seeds 900000–909999 are reserved for evaluation (`harness/eval_split.json`): only batches with `"purpose": "eval"` play them, and `halo_export.py` never exports them. See docs/halo.md.
