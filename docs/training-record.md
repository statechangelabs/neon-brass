# Follow an order through a match

A step reward ends at the seat's next decision. A training order may still be in the
barracks queue then. The record follows that order to the unit that came out, to the
shots it landed, and to the tick it fell. You can choose your own reward or look at
outcomes without scoring them.

## Make a dataset from scratch

Run this from the repository root with Python 3.10+ and Godot installed.

```sh
python3 harness/dataset.py harness/batches/training-dozen.json --out export/first-dozen
```

Open `export/first-dozen/index.html` locally. The same command resumes an
interrupted run. Use a new folder for a different recipe or game revision.
The [small example](../harness/batches/training-dozen.json) makes twelve
Depth games, two on District Two, two on Canal Cross and four fresh maps
played twice. The one-minute limit is for a quick check. To collect outcomes
from full games, remove `max_ticks` or set it to a full match horizon.

**What should I give the model?** Start with `training/sft.jsonl`. For each
row, pass the tool definitions and the system and user messages. Train the
model to produce the assistant message and its tool calls. The companion
`training/actions-sft.jsonl` uses the existing `--skip-wait-only` option.
It helps you inspect orders, but using only that file can teach a model
to act when it should wait. Exclude the reward,
return and metadata from the input. A scripted seat records the prompt that
a model in its place would receive. It makes a demonstration, with no model
reasoning. For trajectories, take one seat at a time from `training/atif/`.
Reset context at each decision. For a held-out split, group by match and keep
both starts of a fresh map in the same split. Do not sample individual rows
independently. See [Halo](halo.md) for the neutral, KTO and offline GRPO
formats. A GRPO row needs repeated prompts. Check for different completions
and returns before training on those groups.

The **private-not-for-prompts** directory holds the original traces, batch
configs and logs, replays, world and orders files and the outcome ATIF files.
Use the match id and action id to join these after an action for scoring.
The game, the recorder and both exporters run locally. No data is uploaded.

For example, read just the first demonstration with the standard library.

```python
import json

with open("export/first-dozen/training/actions-sft.jsonl", encoding="utf-8") as stream:
    row = json.loads(next(stream))
inputs = {"messages": row["prompt"][:-1], "tools": row["tools"]}
target = row["prompt"][-1]
print([message["role"] for message in inputs["messages"]])
print([call["function"]["name"] for call in target.get("tool_calls", [])])
```

A row can include both a game action and a wait. The action subset drops
whole turns with no game action. It leaves the timing of the retained answers
alone. Repeated prompts from deterministic teachers can give identical
completions and returns. If the page shows zero groups with different
returns, those groups cannot teach a relative preference. A time-limit
draw can still have a positive return from gathering brass. The KTO label
therefore does not mean the seat won.

### Change the recipe

Specify two players, each with a faction and an existing controller config.
The example uses the two standard factions supported by these Halo schemas.
For a local model replace a controller with
`{"type":"llm","backend":"ollama","model":"your-installed-model"}`.
Start the local server first. Scripted players record teacher prompts
automatically. A remote controller needs both provider and model names in
the recipe and an explicit matching `--allow-hosted PROVIDER/MODEL` for
the run and export. Such a run can cost money. Keep credentials out of the
recipe. Only the environment variable name belongs there.

Each series names a map and the number of matches, or uses
`"fresh_maps":true` with an even match count. Fresh pairs keep their
factions and trade starts on the same generated map, with separate game
seeds. The [batch runner](harness.md) expands and schedules these jobs.
Reserved evaluation games and maps are excluded. Supplying only held-out
seeds is an error. `parallel` defaults to one.

### Interruptions and verification

If interrupted, run the identical command. The runner checks for both a
closed trace and a replay. A separate receipt is saved after each game
reaches its recorded hash, passes all checkpoints, matches its commands and
has both ATIF documents. A complete matching receipt avoids replay work.
A changed verified source stops the run. Restore it or choose a new output
directory. Damaged derived files are rebuilt. Only use a set when the
command succeeds and the page reports the verified count. The summary lists
the game commit, each seed, map, seat order, outcome and final hash.

## Record an existing match

Run from the repository root after a [headless match](harness.md#quick-start).

```sh
python3 harness/training_record.py traces/run_default.jsonl --replay recordings/run_default.replay.json
```

The input can also be a compressed trace (`.jsonl.gz`). Use the game that recorded
the match. For an older revision, `--game path/to/game` selects the imported Godot
project. That project needs the reader `runner/world_record.gd`. If it predates
the reader, copy it and its companion `runner/record_pass.gd` into a separate checkout of the old game first.
Replaying is local and calls no model.

The [match timeline](match-moments.md) and this tool both use
`game/runner/order_links.gd`. Recording or rebuilding links requires Godot.
The Python harness passes the commands and events to the game and reads
the resulting links. Existing completed records can be exported offline.

## Which file to open

| File beside `x.jsonl` | When written | What it knows |
|---|---|---|
| `x.talk.ndjson` | During a traced strategy or coached match | The strategy and each live order, who could hear it and the first decision that saw it |
| `x.world.ndjson` | After the match | The simulation under the fog, including events and per-seat visibility |
| `x.orders.ndjson` | After the match | One row per command, its result and the later facts linked to it |

Keep the files together and local. Each begins with a versioned header
(`talk_v`, `world_v`, `orders_v`, currently 1). A trace keeps its existing line types.
The original observations and model words live there once. For a decision, use
only that seat's recorded prompt or observation as input. A conversation can include
unseen or superseded instructions. Every world and orders row carries
`"scope":"world"` because it can reveal hidden state or the future. The
[Halo exporter](halo.md) reads none of the three files.

## Joining the files

Count decisions from zero **within each seat**, in trace order. Seat 2's fourth
decision is `s2.d3`, and its first command is `s2.d3.c0`. The decision includes
`obs`, `prompt_meta`, the recorded reply (`raw.content`, capped by the controller,
and `raw.tool_calls_raw`), `commands` after repair, and the corresponding
`results`. A timeout can lack a reply or full prompt. Lean traces can lack
observations. Missing information stays missing.

* A conversation begins with `talk_start`. A `say` has an id, tick, speaker
  (`from`), intended seats (`to`), seats that could hear it (`heard_by`), kind
  and text. An empty order withdraws the previous one. A `seen` links the say id
  and seat to a decision, observation tick and scheduled application tick.
  A revision number inside the controller distinguishes identical instructions
  given at the same tick. A replaced order can have no receipt. The current
  speaker is the player coaching a seat (`coach:0`, for example). The reader
  accepts per-seat receipts for a shared message. The game has no ally or rival
  chat yet. The closing row binds the conversation to the match length and hash.
* For older matches, `training_record.talk` can recover the strategy and live
  orders that appear in prompt blocks. These carry `source: "prompts"`. It
  cannot recover words replaced before a prompt. Use the block over the old
  live stamp, which could change while the model answered ([#177](https://github.com/statechangelabs/neon-brass/issues/177)).
* The world starts at tick zero. A `state` describes the map before the step
  at that tick. There is one at least every 100 ticks, at recorded decisions
  and application ticks within the match, and at the end. Each entity lists
  `seen_by`. The seat may have been told only a summary of what was visible.
  `reports[decision_id]` compares the ids in visible enemies, remembered
  buildings and reports with real entities at that tick. `as_told`, `moved`,
  `gone` and `decoy` describe position, disappearance or a disguised entity.
  The comparison stays in the world file. The reader preserves events
  such as `found_out` if a replay supplies them. This does not enable decoys.
* An `action` has the replay index `n`. Each submitted command in the orders
  file has the same index. `decided_tick` is the observation tick, `tick` the
  actual submission tick if known, otherwise the scheduled tick. Local
  `wait` and `note`, dropped commands and commands due after the end have no
  replay index. A rejected command has no attributed consequences. The first
  command carries any repairs for the whole answer. A decision with no commands
  still exists in the trace.
* `world_end` holds the simulated winner, winning seats, reason and hash.
  For the official outcome, including a stop, draw or forfeit, use
  `match_end` in the trace. Use `winners` for teams and the seat count for a
  draw. The runner can end a match while the simulation still says `-1`.
  The orders header records the last tick and hash.

The reader verifies checkpoints, the final hash, length, seed, command matches
in both directions and results before replacing a previous record. Run again
without `--replay` to rebuild the orders from a verified world. A divergent
replay needs the right game revision. A state hash validates the simulation,
not the provenance of the reported conversation.

## What a link means

A fact has a tick, a kind (`what`) and a link. The envelope of seats, decisions,
commands, audiences, clock and outcome can be used by other games. These
particular facts belong to Neon Brass.

* `id` follows identifiers and queue order. Placement and resumption attach
  to a site. Completion, failure, units trained there, deposits there and
  destruction refer to that site. The same site can have several resume
  orders. Count each distinct deposit once when adding up income. Training
  respects counts, queue cancellations and failed production. Follow the
  resulting unit through later orders to see when it fell or hit an opponent
  on the tick that opponent died.
* `while` follows the last command issued to a unit, until it is replaced or
  the unit falls. The unit might already be idle. Skipped units keep their
  previous command. Damage includes splash and uses the impact tick.
  `hit_on_death` records a shot aimed at the victim that tick. Several
  shooters can share a tick, and the fatal blow can be splash. The record
  gives no exclusive kill credit. A mast capture identifies fighters in
  range at capture, then tracks loss or possession at the final snapshot.

The two kinds of link can describe the same event from different orders.
Neither establishes what would have happened otherwise. The record contains no
estimate of win probability. A future estimate would need its own method and
version, for example using [branches from a snapshot](grpo_env.md).

## One measurement

A 13,724-tick Depth match between the hard and normal scripted bots on seed 11
had 1,308 decisions and 1,736 commands including waits. Replaying and writing
both files took 31.16 seconds of wall time on a busy Mac (7.64 seconds of user
CPU time), excluding queue time. This is a single post-match measurement.
During play a scripted match writes neither file and has no conversation writer.

| File | Bytes | Bytes with gzip |
|---|---:|---:|
| Trace | 7,670,779 | 232,366 |
| World | 5,082,119 | 158,807 |
| Orders | 580,684 | 48,379 |

The two new files added 207,186 bytes compressed. The world includes a snapshot
at every recorded decision, including those of both scripted seats here. The
size depends on how often the seats decide and how many entities are alive.

## Training exclusions

The recording script can hand a model seat to a bot and back. Each decision
uses the controller that made it. Older recordings can have scripted
`raw.level` and no model backend under a model name. The training exporters
exclude the entire affected match, including the other seats, because their
returns reflect the substitution too. This works after moving or compressing a
recording. Halo counts affected matches and bot turns in its summary.
Hosted responses require explicit opt-in. Existing rules for unfogged seats,
evaluation seeds, player orders and human play still apply.

## Checks

```sh
PYTHONPATH=harness/tests python3 -m unittest test_training_record test_export
godot --headless --path game -s res://ai/tests/run_all.gd -- --only=orders,repair,tools_v2
```

The tests include a scripted replay, the distinction between a receipt and an
unheard order, two sites assigned to one worker on the same tick, and byte
comparisons of neutral, SFT, KTO and GRPO rows with and without the extra files.

## ATIF 2.0

[Agent Trajectory Interchange Format 2.0](https://atif.harborframework.com/spec/v2.0/index.md)
was released on 18 December 2026. Its trajectory document lets seats share a
session without sharing a conversation. The [scripted example](examples/scripted.atif.ndjson)
is a complete 20-tick match with one decision for each bot.

```sh
python3 harness/atif_export.py traces/run_default.jsonl --out export/run.atif.ndjson
# Optional post-match document after running training_record.py
python3 harness/atif_export.py traces/run_default.jsonl --out export/run.atif.ndjson \
  --world-out export/run.world.atif.ndjson
```

Both documents use the ATIF `trajectories` header. The `.ndjson` suffix keeps
them out of trace directories' `*.jsonl` searches. The exporter needs only
the Python standard library. The first command works without Godot, a replay,
a world file or an orders file. Each export takes one match. A mislabeled,
omniscient or reserved evaluation match is ineligible. For a match with hosted
or human play, the relevant flags are `--include-hosted` and `--include-human`.
The exporter writes only to local files.

* **Seats.** A trajectory per seat, two steps per decision. The user step holds
  the recorded prompt, the scripted bot's fogged observation or an explicit
  indication that the input was unavailable. A recorded teacher prompt is
  marked as such. Constant system instructions live on the trajectory. When
  they vary or are missing for some decisions, read each user step's extension.
  Each decision starts fresh. Feeding an entire trajectory back as chat history
  would give the model a memory the game did not give it.
* **Answers.** The agent step keeps the recorded reply text and any original
  calls and repairs. Its actions are the commands after repair, with the
  corresponding results as outputs. An action's id matches the order id. A
  timeout with no answer has no invented text. The runner can limit the
  recorded content to 4,000 characters.
* **Clock and audience.** Extensions use
  `com.github.statechangelabs.neon-brass`. The session gives milliseconds
  per tick. Decision, scheduled and actual application ticks keep their game
  times. There is no invented wall-clock timestamp. Receipt extensions are
  scoped to the trajectory that first received the words. The audience can be
  larger than the set of receipts.
* **Post-match analysis.** Only `--world-out` reads the world. This separate
  document has a replay observer with zero prompt steps. Its extensions keep
  the full conversation, including unseen remarks, the match outcome and
  existing per-decision rewards, order facts and replay states. An `order`
  carries a command id. A `unit_order` marks a change in a unit's standing
  order, which can happen on arrival without a new command. The exporter
  reads the saved orders and checks their match, hash and commands against the trace. Join by session,
  decision and command id. Keep this file out of model input.

To reproduce the example locally, play a one-second match with a fixed seed.

```sh
godot --headless --path game -s res://runner/cli_main.gd -- --match=default --ruleset=v2 \
  --match-id=scripted-example --seed=7 --p0=scripted:normal --p1=scripted:normal \
  --max-ticks=20 --trace=traces/scripted-example.jsonl --replay-out=recordings/scripted-example.replay.json
python3 harness/atif_export.py traces/scripted-example.jsonl --out export/scripted.atif.ndjson
PYTHONPATH=harness/tests python3 -m unittest test_atif_export
```

The [published JSON Schema](https://github.com/harbor-framework/atif/tree/main/spec/v2.0/schema)
checks individual records. The tests also check order across lines, contiguous
step numbers, unique action ids, manifest counts and separation of the two
documents.

Other interfaces considered on 29 December 2026 were
[RLlib MultiAgentEpisode](https://docs.ray.io/en/latest/rllib/api/env/multi_agent_episode.html)
for a shared episode clock,
[TRL and OpenEnv](https://huggingface.co/docs/trl/en/openenv) for live environment
rollouts, and [Minari](https://minari.farama.org/content/dataset_standards/)
for datasets of observations, actions and rewards. ATIF keeps the prompts,
tool calls and results in an exchange file with space for game-specific links.
