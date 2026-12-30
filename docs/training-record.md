# Follow an order through a match

A step reward ends at the seat's next decision. A training order may still be in the
barracks queue then. The record follows that order to the unit that came out, to the
shots it landed, and to the tick it fell. You can choose your own reward or look at
outcomes without scoring them.

Run from the repository root after a [headless match](harness.md#quick-start).

```sh
python3 harness/training_record.py traces/run_default.jsonl --replay recordings/run_default.replay.json
```

The input can also be a compressed trace (`.jsonl.gz`). Use the game that recorded
the match. For an older revision, `--game path/to/game` selects the imported Godot
project. That project needs the reader `runner/world_record.gd`. If it predates
the reader, copy the reader into a separate checkout of the old game first.
Replaying is local and calls no model.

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
