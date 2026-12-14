# Friction: seeded unreliability

Friction makes the battlefield less reliable. Orders can arrive late, production takes a varying time, a unit or a
building can fail as it completes, and buildings wear down. A player has to plan for things going wrong, check that an
order took effect, and keep some slack. Issue #59. Ruleset v2 only. It is off unless a match config asks for it, and
off changes nothing.

```sh
godot --headless --path game -s res://runner/cli_main.gd -- --ruleset=v2 --friction=high --seed=7   # one match
scripts/play.sh --spectate --ruleset=v2 --friction=medium                     # watch bots under friction
scripts/play.sh --play --ruleset=v2 --friction=low                            # play under friction
python3 harness/run_batch.py harness/batches/friction_v2.json --verify        # every level, win rates per level
godot --headless --path game -s res://sim/selftest_v2.gd                      # the tests (selftest_friction.gd)
```

## Turning it on

The match config key is `"friction"`. It takes either a level name or an object:

```json
"friction": "medium"
"friction": {"level": "medium", "production_failure": {"unit_pct": 20}, "order_latency": {"chance_pct": 0}}
```

- The levels are `off`, `low`, `medium` and `high`. The presets are in `game/data/v2/friction.json`.
- An object starts from its `level` preset and overrides knobs one level deep. If any knob differs from the preset,
  the match's level is reported as `custom`.
- A missing key, `"off"`, or a level whose effects are all zero is off.
- The runner rejects an unknown level, and it rejects friction in a v1 match ("friction needs ruleset v2"). The sim
  itself ignores such a key with a warning.
- CLI: `--friction=off|low|medium|high`, in `runner/cli_main.gd`, `scripts/play.sh` and the rendered modes.
  `off` removes the key.
- Batches: `"friction_levels": ["off", "low", "medium", "high"]` in a batch file, or
  `run_batch.py --friction-levels off,high` (see Harness below).

## Levels

| level | late orders | production variance | failures: units / buildings, refund | wear: chance per 5 s, damage, floor |
|---|---|---|---|---|
| off | none | none | none | none |
| low | 15%, 0.5–1.5 s | ±10% | 2% / 2%, 50% back | 2%, 3% max hp, 50% |
| medium | 30%, 0.5–3 s | ±20% | 5% / 5%, 50% back | 4%, 4% max hp, 50% |
| high | 50%, 1–5 s | ±35% | 10% / 8%, 25% back | 6%, 6% max hp, 40% |

## The effects

Every draw comes from the sim's own seeded generator (`rng`, the one `damage_jitter_pct` uses) inside `step()`, in a
fixed order: late orders as commands come due, then production in entity id order, then wear. Friction matches are
therefore deterministic and replay from their seed. With friction off, none of this code runs and nothing is drawn.

| effect | knobs | what happens |
|---|---|---|
| order latency | `chance_pct`, `min_ticks`, `max_ticks` | When a command comes due, it is first checked exactly as it would be applied. A command that would be rejected is rejected now, as usual, and no draw is made. A command that would apply has `chance_pct` to be delayed by a uniform `min_ticks..max_ticks`. A delayed order is in transit: it applies at the start of the step where it arrives, before any newly due command, and is **checked again on arrival**, so it can still fail if things changed (no brass, a dead unit, a taken spot). Brass for an order in transit is held, so it cannot be spent twice. `wait`, `note` and `group` are never delayed. |
| production variance | `pct` | A unit's train time is scaled by a uniform integer percent in `100-pct .. 100+pct`, drawn when it starts training (it becomes the head of the queue). A construction site's build time is scaled the same way when it is placed. `train_progress` and `left_ticks` show the varied time. |
| production failure | `unit_pct`, `building_pct`, `refund_pct` | A unit that finishes training has `unit_pct` to fail. A construction site that completes has `building_pct` to fail. A failed unit never appears. A failed site disappears and frees its tiles; it has no death event and does not count as a building lost. `refund_pct` of the cost comes back to the owner (rounded down). The builder goes idle. **The rest of the brass is lost.** |
| building wear | `interval_ticks`, `chance_pct`, `damage_pct`, `floor_pct` | Every `interval_ticks`, each finished building (including the HQ) has `chance_pct` to lose `damage_pct` of its max hp (at least 1). Wear ignores armour, raises no attack alert, and never takes a building below `floor_pct` of its max hp, so on its own it never destroys anything. Nothing repairs it: the hp stays lost, and HQ hp still decides the tick-cap winner. |

## What the players see

The affected player sees every friction event.

- **Notes** (`observe().events`, and "Recent events" in the v2 prompt), to the owner only:
  - `friction: 2 orders delayed: move +1.5 s, train +3.0 s`
  - `late train rejected at apply: no_brass` (the order arrived and failed its check)
  - `friction: infantry failed in production at barracks 12 and is lost (12 brass refunded)`
  - `friction: depot 31 failed to complete and the site is lost (37 brass refunded)`
  - `friction: wear on barracks 12 -40 hp, hq 3 -90 hp`
- **Events** (`events_since()`), at the building concerned:

  | type | position | fields |
  |---|---|---|
  | `order_late` | the owner's HQ | `owner`, `tool`, `delay` (ticks), `arrive` (tick) |
  | `train_failed` | the building | `from` (building id), `unit_type`, `owner`, `refund` |
  | `build_failed` | the site | `to` (site id), `from` (builder id), `unit_type`, `owner`, `refund` |
  | `wear` | the building | `to`, `owner`, `unit_type`, `damage` (hp) |

- **`observe().friction`**: the match's resolved knobs `{level, order_latency, production_variance, production_failure,
  building_wear}`. It is the last key, and only present when friction is on.
- **The rules prompt** gets a short FRICTION section with the match's numbers, only when friction is on. Off, the
  system prompt is byte-identical. The section costs about 70 tokens: the native-tools v2 prompt is 2,492 tokens at
  every level, and 2,568 with mechs too, against a 3,000-token budget counted as characters / 4 (`test_prompt_v2.gd`
  and `test_mechs.gd` check it). Gemma's tokenizer counts more: plain v2 is about 3,100 Gemma tokens
  (`docs/data-v2.md`). At high:

  ```
  FRICTION (high)
  - 50% of commands arrive 1-5 s late (checked on arrival).
  - Train and build times vary up to 35%.
  - 10% of units and 8% of buildings fail on completion: lost, 25% refunded.
  - Every 5 s each building may lose 6% max hp (6% chance, floor 40%).
  - Events report each one.
  ```

- **The game screen** shows a toast for a failed unit or site (with the refund) and pings the minimap, for the
  affected player or for a spectator. Wear and late orders get a toast for the local player only. Failures flash red
  at the building and wear throws sparks.

## Records

The level appears in every record of a friction match. Without friction, every record keeps its exact shape.

- Trace: `match_start.config.friction` (as configured) and `match_start.friction` (the resolved knobs and level);
  `match_end.friction` (the level).
- Runner summary line and batch manifest: `friction` (the level).
- Replay: the config, plus `friction` (the level) in the header.
- `sim.stats()[p].friction`: counters per player: `orders`, `late_orders`, `late_ticks`, `late_rejected`,
  `units_finished`, `units_failed`, `sites_finished`, `buildings_failed`, `refunded`, `wear_checks`, `wear_hits`,
  `wear_damage`. They also land in the trace's `match_end.stats`.
- `action_log()`: a delayed order is logged at the tick it came due, with `"late": <ticks>`. Replaying the log puts it
  back into the queue at that tick, so it draws the same delay again.
- Halo export: rows from a friction match carry `metadata.friction` (the level). One export never mixes levels by
  accident: traces with different levels are an error unless `--friction LEVEL` keeps one level (`off` = no
  friction) or `--friction any` keeps them all, each row tagged. `info.json` lists the levels.

## Harness

`run_batch.py` runs each pairing at each level in `friction_levels`. A match id gets the level after the pairing
(`hard_vs_normal__high__hs__s5900`), and `off` leaves the config without the key, so an off match is exactly a normal
match. `stats.json` gains `by_friction`: per level, the matches, draws, seat-0 win rate, average length, and a
per-controller tally (wins, losses, draws, win rate). `format_stats` prints one line per level. A batch without
friction keeps its exact stats.

`harness/batches/friction_v2.json` plays scripted hard vs normal on v2 at every level, five seeds, both faction
orders (40 matches, free and local).

## Measured (2026-12-13, `harness/batches/friction_v2.json`)

Scripted hard vs normal on v2, seeds 5900–5904, both faction orders: 10 matches per level, 40 in all, every replay
verified. The effects fired at their set rates (counters from `match_end.stats`, both players):

| level | late orders (mean delay) | unit failures | site failures | wear hits | late orders rejected on arrival | hard's win rate | avg length |
|---|---|---|---|---|---|---|---|
| off | – | – | – | – | – | 5/10 | 11.3 game-min |
| low | 14.0% of 6,296 (19.7 ticks) | 1.6% of 1,338 | 2.8% of 213 | 2.0% of 13,860 | 4 | 9/10 | 9.1 game-min |
| medium | 29.9% of 5,475 (34.5 ticks) | 6.1% of 1,139 | 3.4% of 207 | 3.8% of 11,842 | 27 | 9/10 | 8.3 game-min |
| high | 50.3% of 6,076 (60.8 ticks) | 11.5% of 1,296 | 7.7% of 222 | 6.2% of 13,236 | 77 | 9/10 | 8.9 game-min |

Ten matches per level is too few to say how friction moves the balance between the bots. Run more seeds before
reading anything into the win rates.

## Tests

`game/sim/selftest_friction.gd`, run by `selftest_v2.gd`:

- **Off is identical.** A 4,000-tick bot match with `"friction": "off"` or `{"level": "off"}` has the same hash every
  100 ticks, action log, `observe()`, `view()`, `stats()` and events as one without the key, and the generator is in
  the same state (no extra draw). All-zero knobs, unknown levels and friction in v1 resolve to off, and with friction
  off the `state_hash` formula is unchanged. `harness/v1_lock.py check` passes.
- **Same seed, same result.** A 6,000-tick high-friction bot match gives the same hash twice, replays from its
  action log (also through a JSON round trip of the log), differs from the off match and from another seed, and
  survives `state_clone`.
- **Each effect fires at its rate.** Late orders (40% over 400 commands, delays inside 10–30 ticks, the mean near
  20); a late order arrives on its tick and is checked again then; train and build times stay inside ±30%; unit
  failures (25% over 160 trains) and site failures (30% over 100 sites) with the exact refund and brass accounting;
  wear (10% over 1,600 checks, the damage per hit, the floor).
- Every friction field moves `state_hash`.

`game/ai/tests/test_prompt_v2.gd` checks the prompt section: absent when off, the numbers per level, the budget, and
that the model clients take it from `observe().friction`. `harness/tests/test_friction.py` checks batch expansion,
per-level win rates, and the export's tagging and mixing guard.
