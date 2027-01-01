# Neon Brass simulation core (SIM lane)

This document covers `game/sim/` and `game/data/`. The binding contract is `docs/spec.md`, and this file explains how the sim implements it, what it adds, and anything that is not obvious from the code.

## Files

| file | what |
|---|---|
| `game/sim/sim.gd` | `class_name Sim` (RefCounted): the whole deterministic simulation and the spec §2 API |
| `game/sim/pathfinder.gd` | grid A* (preloaded by `sim.gd`, no `class_name`) |
| `game/sim/selftest.gd` | headless self-test, scripted bot, perf bench and balance sweep |
| `game/sim/selftest_v2.gd` | ruleset v2 self-test (mechanics, determinism, replay, perf); see "Ruleset v2" |
| `game/sim/selftest_seats.gd` | seats and teams (docs/seats.md): allies, who is out, places, equal sides on every map |
| `game/data/v2/*.json` | ruleset v2 rules, units, buildings and tech (spec-v2) |
| `game/data/units.json`, `buildings.json` | per-faction stats (display names are ours) |
| `game/data/rules.json` | global rules: start brass and workers, pop cap, queue size, tick cap, fog and scan intervals, ranges |
| `game/data/maps/district_one.json` | the 64×64 ladder map (point-symmetric) |
| `game/data/maps/test_small.json` | a 32×32 map used by unit checks |
| `game/data/maps/gen_maps.py` | generator for both maps (`python3 game/data/maps/gen_maps.py`) |

## Running the checks

```sh
godot --headless --path game -s res://sim/selftest.gd                         # ~7 s, exit code 0 = pass
godot --headless --path game -s res://sim/selftest.gd -- --balance --seeds=6  # adds a bot-vs-bot sweep
```

The self-test covers:
- error codes
- economy (income, Suits carry more, pop cap, can't afford)
- placement and construction
- training, rally and cancel
- combat (1v1, splash, building attack, HQ kill wins, tick cap)
- fog (visible vs last-known, ghosts in `view`)
- hijack (convert, cooldown, `no_ability`)
- the shape of `observe` and `view`
- determinism: the same seed and commands give an identical `state_hash` every 100 ticks; a replay from `action_log` gives the same final hash, including after a JSON round trip; a different seed diverges
- a bot-vs-bot smoke match played to a winner
- a performance bench of about 100 entities in a large fight (must be at least 2000 ticks/s with the machine to itself: `game/sim/yardstick.gd` times a fixed piece of work between the steps, so other programs do not count)

## Conventions

- **Positions:** stored as integer milli-tiles (1 tile = 1000). Every API boundary uses **float tiles**: the `x`/`y` in commands, `view` and `observe`. Entity `x,y` is always the **centre** of the entity, including buildings and brass nodes.
- **Tiles:** tile `(tx,ty)` covers `[tx, tx+1)`, and its centre is `tx + 0.5`. `build` takes the **top-left tile** of the footprint (integers). `observe` gives each building's `tile: [tx,ty]`, and `view` gives `tx, ty, w, h`.
- **Integer math:** state uses integers only. `Sim.isqrt` seeds with float `sqrt` and then corrects with integer comparisons, so its result is exactly `floor(sqrt(n))`. Floats appear only when converting at the API boundary, such as the facing angle in `view`.
- **Entity order:** entities live in `_order`, sorted by ascending id. Ids are never reused.
- **RNG:** the only random draw is the ±10 % damage jitter in `_fire`. It uses `rng` (seeded from `config.seed`) and is advanced only inside `step()`.
- **`state_hash()`:** a 32-bit FNV-style mix of every alive entity's core fields, each player's brass and key stats, the RNG state, projectiles and the pending command count. It is always below 2^32, so it survives a JSON round trip exactly.

## Tick order (`step()`)

1. Apply queued commands with `apply_tick <= tick`, ordered by (apply_tick, submit order). Each one is re-validated, and only the ones that apply cleanly go into `action_log()` with `tick` set to the current tick.
2. Rebuild the spatial cells: 8×8-tile buckets used for target scans and splash.
3. Update every alive entity in id order. Units run their order logic, auto-acquire, fire and move. Buildings progress training and run the HQ turret.
4. Resolve projectiles whose impact tick has arrived.
5. Clean up the dead: emit events, update stats, unblock footprints, and check whether an HQ has fallen.
6. Run separation (local avoidance) on even ticks.
7. Recompute fog every `fog_interval` ticks (10, so twice a second).
8. Check elimination every 100 ticks, and apply the tick cap.
9. `tick += 1`.

`events_since(t)` returns events with `e.tick >= t`. An event's `tick` is the index of the step that produced it, so after that step `sim.tick == e.tick + 1`. A renderer can therefore do `evs = sim.events_since(seen); seen = sim.tick` and never see an event twice. Events are kept for 600 ticks.

## Commands

`submit(player, cmd, apply_tick=-1)`:
1. Normalises the command. Ids may be ints, integral floats from JSON, or numeric strings. A single `unit` is accepted where `units` is expected. `x`/`y` are snapped to 0.001 tiles.
2. Validates it against the current state, **plus reservations for this player's commands that are queued but not yet applied** (brass, queue slots, pop, and the footprints of pending builds). This means two `train` calls in one decision cannot both succeed at submit time if only one is affordable.
3. Queues it. It returns `{"ok":true,"apply_tick":T}`, or `{"ok":false,"error":code,"detail":human_text}`. A rejected command never changes state.

A queued command is re-validated when it is applied. If the world changed and it now fails (for example, the unit died), it is dropped, left out of `action_log`, and shows up in `observe().events` as `"<tool> rejected at apply: <code>"`.

**Stale ids in multi-unit commands** (`move`, `attack_move`, `stop`, `attack`, `gather`, `group set`; issue #24): dead or unknown ids are skipped, and the command runs for the listed units that are still alive. This applies both at submit time and when the command is applied. An LLM's unit lists are often 50–200 ticks old by the time they are applied, which is why this rule exists.
- The submit result then carries `"skipped":[ids]`. When nothing was skipped, the result has no `skipped` key.
- At apply time a skip leaves the event `"<tool> applied without N dead/unknown unit id(s) [ids]"`.
- The command fails with `dead` or `no_such_entity` only when none of the listed units is left. Ids are sorted, so the error is the one for the lowest id.
- A live id that is not one of the player's units still rejects the whole command (`not_owner` / `bad_args`), because that means the order itself is wrong.
- Single-unit commands (`build`, `use_ability`) behave as before.
- `action_log` keeps the command as submitted, including the stale ids. Replays apply the same filtering, so they stay deterministic.

Special cases:
- `wait` and `note` return `ok` and are never queued.
- `group` is handled immediately. `set` is written to the action log at the current tick, so replays restore groups. `recall` returns `{"ok":true,"units":[alive ids]}` and is not logged.

The error codes are exactly the ones in spec §5. Notes on when each applies:
- `not_visible`: the target of `attack` or `use_ability` is not in the player's current visibility, or a `gather` node is on an unexplored tile.
- `requires_building`: placing a factory before a barracks is finished, or training in a building that is still under construction.
- `bad_placement`: off-map, overlapping terrain, a building or a brass node, any footprint tile still unexplored, or overlap with a pending build.
- `attack` with a mix of armed and unarmed units: the unarmed ones ignore it. If no unit in the list is armed, the result is `bad_args`.

### Replays

`Sim.replay_hash(config, actions, ticks)` and `sim.run_actions(actions, ticks)` rebuild a match: before each `step()` they submit every logged action whose `tick == sim.tick`, with `apply_tick = sim.tick`. Submitting at the recorded tick matters, because validation reads the current state. Do not pre-submit the whole log with future apply ticks.

## Movement

- **Pathfinding:** 8-connected A* with octile costs (10/14) and no corner cutting. The goal is a tile rectangle: a point for moves, the ring around a node or building for gather, deposit and build. If the goal is unreachable, the path goes to the closest expanded tile. The heap key is `(f, h, euclid², index)`, and the euclidean term makes paths mirror-equivalent for both players.
- **Path smoothing:** waypoints are tile centres where the direction changes. For point goals within 12 tiles that have a clear straight line (sampled every 0.3 tile), the unit moves straight and skips A*. This shortcut covers most chase paths.
- **Path budget:** at most 8 A* runs per tick. Units over budget wait a tick, deterministically in id order.
- **Group moves:** the first unit (lowest id) goes to the exact point. The others take open tiles around it, ordered by distance from the exact point and then by distance to the group's centroid. If the point is blocked, as when you target the enemy HQ's centre, the nearest open tile is chosen with the same rule. Measuring from the exact point instead of its floored tile was needed for fairness. Without it, attacks on the enemy HQ centre went behind the HQ for player 0 and in front of it for player 1.
- **Blocked tiles:** a unit never moves into a blocked tile. If a step would clip a corner, it slides back to its tile centre, and after 30 such ticks it re-paths.
- **Local avoidance:** on even ticks, overlapping units are pushed apart (sort-and-sweep on x, at most 60 mt per pair). Units that are attacking hold their ground. Gathering and constructing workers pass through other units.

## Combat

- **Range:** measured edge to edge. For a unit target it is the centre distance minus the target's radius. For a building or node it is the distance to the footprint rectangle.
- **Damage:** `max(1, dmg*jitter - armor)`, where jitter is 90–110 %. Tanks deal `building_pct` (150 %) against buildings.
- **Projectiles:** infantry hit instantly (`projectile_ticks` 0). Tanks fire shells that land `projectile_ticks` later. Shells home onto the target's current position if it is still alive; otherwise they land where the target was. Splash hits enemy units within `splash` plus their radius for `splash_pct` of the damage. Each shot emits a `shot` event (`tx`, `ty`, `travel_ticks`), and the impact emits a `hit` event (`damage`, `splash`).
- **Rattletrap shells** slow the target by `slow_pct` for `slow_ticks` (the "EMP-slow shot").
- **Auto-acquire:** checked every 5 ticks, staggered by id, for idle units (radius = range + 1.5 tiles) and attack-moving units (radius = vision). Priority is armed units, then unarmed units, then buildings, then the nearest. Only currently visible enemies are considered. Idle units drop targets that leave their vision. Idle armed units fire back at whoever damages them.
- **HQ turret (an addition, see below):** the HQ shoots units within 6.5 tiles of its centre, 10 damage per second.
- **Alerts:** the first damage to any of a player's entities in a 10-second window emits an `alert` event and an `observe` event line.

## Economy and construction

- **Gather loop:** the worker walks to the node, mines for `gather_ticks` (taking `carry` brass), walks to its HQ, deposits, and repeats. When the node runs out, it moves to the nearest explored node within 16 tiles, or goes idle. The drop-off HQ is cached per worker.
- **Sharing nodes:** any number of workers can mine one node.
- **`build`:** brass is charged when the command is applied, and the construction site appears immediately at 10 % hp and blocks its footprint. Units standing on it are moved out. The worker walks to the site, then adds 1 progress per tick while adjacent, and hp grows with progress. The site emits `build_start` and then `build_done`.
- **Training:** brass and pop are reserved when a unit is queued. `cancel` refunds the full cost. A trained unit appears on the free tile around the building that is closest to the rally point (or to the map centre). A rally set on a node makes new workers gather there automatically.
- **Pop cap:** a fixed 40 (spec §3), set in `rules.json`.

## Fog of war

- **Visibility:** recomputed every 10 ticks as tile discs of radius `vision/1000` centred on each own entity's tile. `explored` only ever grows.
- **Enemy buildings:** remembered in `Player.known` (type, footprint, `last_seen_tick`) once seen. They are dropped when the player sees the spot empty again.
- **`observe`:** `visible_enemies` holds only what is currently visible (units and buildings). `known_enemy_buildings` holds every remembered enemy building, including ones visible now.
- **`view`:** for a player, shows own entities, currently visible enemies, brass nodes on explored tiles, and remembered buildings that are not currently visible as `"ghost": true` (hp -1, plus `last_seen_tick`). `view(-1)` is omniscient, and its `visible`/`explored` are all ones.

## Winning

1. An HQ is destroyed: the other player wins. If both fall on the same tick, the result is 2 (draw).
2. **Elimination (an addition, see below):** checked every 100 ticks. A player with no units, nothing in production or under construction, and not enough brass for the cheapest unit any of their finished buildings can train can never act again, so they lose. If both players are in that state, HQ hp % decides.
3. Tick cap (`max_ticks`, default 72000): the higher HQ hp % wins, and equal is a draw (2). In v2 the percent is taken of the strength the HQ was built with, so an untouched one under Fortress counts 125 %. In a match with airships or with one of the three newer sides it is taken of its strength now, 100 % (`sim/sides.gd`; the match records `sides_version`, and recordings without it keep their result).

A microscenario ([scenarios.md](scenarios.md)) replaces all three with its own goal, fail conditions and tick limit.
`game/sim/scenario.gd` holds that code; `sim.gd` only calls it when the config has `"scenario"`, so other matches
take none of its branches (`_setup_start` was split so the scenario start can reuse `_setup_resources`). Self-test:
`godot --headless --path game -s res://sim/selftest_scenarios.gd`.

## observe() / view() details and deviations from spec §9

`observe(p)` follows §9, with these choices:
- `own.hq.queue` uses the same `[{unit,left_ticks}]` format as other buildings. The §9 example shows a bare list of names.
- Every building has `tile:[tx,ty]` (its top-left); its `x,y` is the centre. Unfinished buildings have `progress` (0–100).
- `visible_resources[].x/y` are the node **centres** (for example 13.5), the same as every other entity. Using tile corners made a nearest-node bot asymmetric between the two sides.
- Units also report `orders` (`idle|move|attack|attack_move|gather|build|ability`). Workers report `carrying` and, while gathering, `target` = node id. Hacker infantry report `ability:"hijack"` and `ability_ready_in` (ticks). Slowed units report `slowed:true`.
- `map` adds `your_start` and `enemy_start` (HQ centres; start positions are public in 1v1).
- `available.build_spots["3x3"]`: up to 3 valid top-left tiles near the HQ with a 1-tile walkway, ready to pass to `build`.
- `events`: human-readable lines from the last 10 s (at most 12), such as finished units and buildings, losses, kills, attack alerts, hijacks and commands rejected at apply.
- When a player has more than 30 units, `own.units` collapses to one entry per type: `{type,count,ids,center,hp_pct,states}`. v2 raises the threshold to `pop_max` (see "Ruleset v2", Observation and view).
- `last_decision` holds whatever the runner last passed to `sim.set_last_decision(p, {...})`.

`view(p)` entities have every key in spec §2, plus:
- all entities: `faction`
- units: `order`, `radius`, `slowed`
- buildings: `tx, ty, w, h, queue, train_progress`
- resources: `amount`, `tx, ty, w, h`

The returned dictionary also has `tick`, `width` and `height`.

`stats()` is keyed by **int** player index (0, 1). Each entry holds `faction, brass, resources_gathered, units_built, units_lost, kills, buildings_built, buildings_lost, value_destroyed, value_lost, brass_spent, hq_hp, hq_max_hp, pop`. `value_*` is the brass cost of what was destroyed, which is what the spec §11 reward shaping needs.

## Extra public helpers (not in spec §2)

- `set_last_decision(p, d)`: used by the runner to fill `observe().last_decision`.
- `Sim.replay_hash(cfg, actions, ticks)` (static) and `run_actions(actions, ticks)`: replay helpers.
- Map and terrain queries: `placement_error(p, type, tx, ty) -> ""|code`, `is_visible_to(p, id)`, `is_blocked(tx, ty)`, `terrain_tiles()` (map rows: `#` blocked, `~` decoration), `map_size()`.
- `faction_of(p)`, `display_name(faction, type)`, `pop_cap(p)`.
- `debug_spawn`, `debug_set_brass`, `debug_ent`: **test only**. They bypass the action log, so a replay will not reproduce them.

## Additions beyond spec, for the lead to ratify

1. **HQ turret:** the HQ attacks enemy units, and both factions get the same turret. Without it, an early trickle of units can end a game against an undefended base, and matches ran 4–5 minutes.
2. **Elimination rule:** without it, games where both sides lost every worker stalled until the 60-minute cap.
3. Extra fields in `observe`, `view`, `stats` and events (listed above), and the extra helpers.

## Balance (v1 numbers)

| | Hackers | Suits |
|---|---|---|
| worker | Tinker: 45 brass, 11 s, 40 hp, carries 8 | Clerk-Unit: 55 brass, 13 s, 50 hp, carries **10** |
| infantry | Cutout: 43, 9 s, 50 hp, 6 dmg / 0.75 s, range 5, speed 3.0 t/s, **hijack** | Enforcer: 85, 16.5 s, **2 pop**, 105 hp, armour 1, 11 dmg / 0.9 s, range 5, speed 2.3 t/s |
| tank | Rattletrap: 135, 20 s, 230 hp, 22 dmg / 2 s, splash 0.8 t, range 5, **slows** | Brassback: 210, 32.5 s, 420 hp, 30 dmg / 2.5 s, splash 0.9 t, range 5.5, speed 1.7 t/s |
| HQ | 2000 hp, armour 2 | 2200 hp, armour 3 |
| barracks / factory | 140 / 220 | 160 / 250 |

Hijack: range 5 tiles, cooldown 60 s, converts one visible enemy **worker**. If the target is out of range, the Cutout walks to it first.

Mining takes 6 s per trip. Four workers make about 290 (Hackers) or 360 (Suits) brass per minute on the small test map.

These numbers come from equal-cost fight tests plus the bot-vs-bot sweep. At equal cost, Hacker armies beat Suits armies, which offsets the Suits' +25 % income. Results with the self-test bot on district_one are in the final report and can be reproduced with `--balance`. Matches end in about 5–12 game minutes, and neither faction wins every seed. The bot is deliberately simple: 12 workers, 1–2 barracks and a factory, and it rallies at a staging point and attacks once its army is worth about 900 brass (600 after the first wave). Its outcomes are chaotic across seeds, which is what we want.

### Balance check against the AI lane's scripted bot (lead `c640755`)

Damage jitter is ±25 % (`rules.damage_jitter_pct`). The Enforcer is a heavier 2-pop unit, so the Suits field fewer, tougher infantry. Setup: `district_one`, scripted bot vs scripted bot at the same level, seeds 1–20, each faction pairing played from both seats. Win rates have 95 % Wilson CIs; lengths are in game minutes. Reproduce with `harness/batches/balance.json` and `harness/balance_report.py`.

| Level | Matchup (40 games) | Hackers win | Suits win | Mirror Hackers, P0 / P1 (20) | Mirror Suits, P0 / P1 (20) | Mean length H v S |
|---|---|---|---|---|---|---|
| normal | Hackers vs Suits | **55 %** (22, CI 40–69) | 45 % (18, CI 31–60) | 55 % / 45 % | 60 % / 40 % | 10.6 |
| hard | Hackers vs Suits | **95 %** (38, CI 83–99) | 5 % (2, CI 1–17) | 35 % / 65 % | 60 % / 40 % | 5.8 |

The data is tuned for `normal`, because that is the default opponent. Every mirror's seat split includes 50 % in its CI, so no seat bias shows up. `hard` is not balanced: no Enforcer stat set balances both levels against this bot. Normal and hard react in opposite directions, and results jump between neighbouring stat values. Two causes were tested and ruled out: comparing armies by unit count instead of pop, and hijack (hard is still 80–85 % Hackers with hijack off). Hard-level tuning is assigned to the AI lane.

## Performance

On an Apple M4, headless, the bench in the self-test (~120 entities with a large infantry and tank fight in the middle of the map, plus both economies) runs at about **4000–4500 ticks/s**. A full bot-vs-bot match runs at about 5000 ticks/s including the bots' `observe()` calls. `observe()` takes about 0.2 ms, and its JSON is about 5k chars mid-game.

## Known limitations

- Units do not block each other's pathing. Crowds rely on separation, so big blobs can briefly overlap.
- Only HQs accept brass. With no depots, workers at expansion nodes walk all the way home.
- The `submit()` result is provisional when the world changes before `apply_tick`. A failure at apply time appears in `observe().events`, not in the original result.
- Fog uses a 10-tick (0.5 s) cadence, so a unit can stay hidden for up to 0.5 s after entering vision.

## Ruleset v2

The contract is `docs/spec-v2.md`. This section covers how `sim.gd` implements it, what it chose where the spec is silent, and what the other lanes need to know. **v1 is unchanged:** every v2 behaviour sits behind `v2` (set only when the config says `"ruleset": "v2"`) or behind a field that only v2 data has.

### Checks

```sh
godot --headless --path game -s res://sim/selftest.gd       # v1, unchanged behaviour (+ win_reason checks)
godot --headless --path game -s res://sim/selftest_v2.gd    # v2, ~16 s, exit code 0 = pass
python3 harness/v1_lock.py check --parallel 3 --replays <v1 replays dir> --n 40
```

`selftest_v2.gd` uses inline map dictionaries for the unit checks, and the three v2 map files for a load, mirror-fairness and bot smoke check. It covers:
- saturation, depots and population, drop-off re-routing, turrets;
- every weapon against every armour class (direct and splash), siege `min_range`, drones;
- research (cost, reservation, cancel, effects, `hp_pct`), doctrines, `requires_tech`, jam, sweep, sensors;
- masts and mast victory, `win_reason` and the check order;
- the ring trap (the district_two natural case, four trapped workers next to an army order, the gather side, attack rings) and unreachable goals;
- construction site resume (free, one builder, rejections, v1 unchanged, determinism);
- the v2 observation and the unchanged v1 shape, per-unit `own.units` up to `pop_max` (v1 still groups above 30);
- `state_hash` coverage of every v2 field, determinism and replay, a deep copy through `runner/state_clone.gd`, and a perf bench.

Besides the v1 lock, the v1 outputs were compared byte for byte against the pre-v2 sim (`cb1f526`) over four ScriptedBot matches (hard vs normal, both seats, seeds 11 and 23). The comparison covered `observe(0/1)` every 20 ticks, every `submit()` result, and `view(0/1/-1)`, `stats()`, events and `state_hash` every 50 ticks. All were identical.

### Selection, data and maps

- `"ruleset": "v2"` loads `res://data/v2/{rules,units,buildings,tech}.json`. Anything else (missing, `"v1"`, `""`) is v1; an unknown value warns and runs v1.
- Per-match `rules` overrides merge **one level deep** in v2, so `{"mast": {"victory_ticks": 0}}` keeps the other mast keys. v1 keeps its flat merge.
- Map: no `map` (or `""`) gives `rules.default_map`; `"pool"` gives `rules.map_pool[posmod(seed, len)]`; a bare name such as `"canal_cross"` or `"frontier"` resolves like v1 names do (`rules.extra_maps` only decides what match setup lists). `observe().map.name` is the map used.
- Masts are `Mast` objects in `sim.masts` (ascending id), kept out of `ents`/`_order`, so unit, combat and economy code never see them. Their ids come from `next_id` after the resources. Each blocks its tile with block code 4. Sites are kept as `sim.sites` (`[{x, y, kind}]`).
- New `TYPE_CODES`: antiarmor 4, siege 5, drone 6, raider 8, depot 13, turret 14, lab 15, sensor 16, bastion 17, refinery 18, mast 21. Validation uses `unit_types`, `build_types` and `tools`, which hold the v2 lists in v2; the v1 constants are unchanged.

### Economy (spec-v2 §3)

- **Saturation.**
  - A node keeps `miners`, the ids holding a mining slot. A worker that reaches a node takes a slot if fewer than `node_miners` valid holders are mining it; stale ids are pruned at that point. Otherwise it waits beside the node (`waiting = true`, state `gathering`).
  - Slots are taken in entity id order. The slot frees when the trip's brass is taken.
  - After `miner_wait_switch_ticks` of waiting, the worker moves to the nearest explored node with a free slot within `node_search_tiles` of itself (ties: lower id). If there is none, it keeps waiting and checks again every 20 ticks.
  - A worker whose node is gone picks a free node first, then any node.
- **Yield.** A trip carries `carry * yield_pct / 100` (`yield_pct` 150 gives 12 brass with carry 8).
- **Drop-offs.** Workers return to their nearest finished own `dropoff` building.
  - The cache (`Ent.drop`) is dropped when that building dies (checked on use), and for every worker of the owner when a drop-off finishes.
  - A returning worker whose nearest drop-off changes re-routes at once (`Ent.dpath`).
- **Population.** `pop_cap = min(pop_max, sum(pop_provided of finished own buildings))`.
- **Turret anchor.** `placement_error` also applies `anchor_radius`, measured from the footprint centre to the centre of a finished own `hq` or `depot`, inclusive. The `bad_placement` detail names the rule.
- **Refinery (#92).** `refinery` is an unarmed 2x2 building anchored to a finished own `depot` (`anchor_types ["depot"]`, 6 tiles, the turret's anchor rule). On a deposit at a finished depot, `_refine_pct(depot)` scans `_order` for finished own refineries whose centre is within `refine_radius` of the depot centre and returns the best `refine_pct`; the player is paid `load + load * pct / 100` (integers) and the `deposit` event carries the paid amount. Deliveries to the hq pay the plain load. It adds no state, so the hash needs no change; the scan runs only on deposits.
- **Jam.** A jammed building (`tick < jammed_until`) skips its turret logic, so it neither fires nor counts down its cooldown.
- **Site resume.** A site whose builder dies, is hijacked or gets another order stays at its progress. `build` of the **same type at the same top-left tile** as an own unfinished building sends that worker to finish it:
  - free: no cost, and no requirement, limit or placement check (the site passed them when placed);
  - one builder per site: rejected (`bad_placement`, the detail names the builder) while another own worker has the build order on it, or while another resume of it is queued; the builder itself may repeat the order;
  - a different type there, a finished building or an enemy site is not a resume: the command goes down the normal path and fails `bad_placement`, with a detail that says so ("your unfinished depot 12 is at (x,y): build depot there to resume it", "already stands", "an enemy barracks stands at (x,y)" when visible);
  - it emits `build_start` with `resume: true` and a note; `_pending` reserves nothing for it;
  - `observe()` gives each own unfinished building `builder`: the worker building it, or `null`.

### Movement (v2): the ring trap and unreachable goals

Gather, deposit and build walk to the one-tile ring around the node or building (goal rect `tx-1 .. tx+w`) and act within `gather_range` / `deposit_range` / `build_range`; an attacker walks to a wider ring around a building. A unit can stop on a ring tile and still be out of range: a miner mines from the first point within 1.3 tiles of its node, and that point can lie in a drop-off's ring more than 0.9 tiles from it (district_two natural (26,7), node (24,4): the miner stops at (25.5, 6.2), 0.94 tiles away). In v1 `pf.find` then returns an empty path (the start is already in the goal rect), the unit "arrives", fails the range check and asks for the same path next tick, forever: it never moves and spends one of its player's 4 searches per tick, so a few such units starve the army of paths. v1 keeps this behaviour (the v1 lock); v2 fixes it:

- **Already in the goal ring.** When a unit needs a path to a rect goal and its tile is inside the rect, it walks to the centre of that tile. No A*, no path budget. Every v2 rect goal is sized so that each of its tile centres is in range:
  - one-tile rings (gather, deposit, build): a ring tile centre is at most 0.71 tiles from the footprint;
  - attack and jam rings around a building: the slack is `_ring_slack(range)`, the largest `k` with `(k + 0.5) * sqrt(2) <= range` in tiles. v1 uses `range - 1`, whose corner tiles can be out of range: for infantry (range 5) a corner tile centre is 6.4 tiles away, and an attacker that arrives there stands still.
- **No step found.** When an A* search from outside the goal finds no step (the goal is unreachable and the unit already stands on the closest tile), the unit has arrived as far as it can, and it does not search again for `NOPATH_WAIT` = 20 ticks (`Ent.nopath_until`; a new order clears it). v1 walks straight at a point goal instead, clips the wall and searches again every tick.
- **Made maps** ([generated-maps.md](generated-maps.md)) are up to five times as large, so there a search may take several ticks (`_search_on`): all searches of a tick open at most `PATH_TILES` = 8,000 tiles, in equal parts for the seats, and each seat has one search under way at a time. In pieces a search finds the way it finds at once. If a goal cannot be reached (all its tiles built over, or a yard of fewer than `POCKET` tiles with no way out), the way leads to the nearest tile that can. Hand-made maps keep the search described above.

### Counters (§4)

- `rules.damage_table` is read into `[light, armoured, structure]` percents per weapon. An unknown weapon deals 100 %.
  - Impact: `max(1, dmg * pct / 100 - armor)`.
  - Splash: `max(1, dmg * splash_pct / 100 * pct / 100 - armor)`, with the victim's own class. Splash still hits **units only**, as in v1.
- **Siege.** `min_range` uses the same edge distance as range.
  - Auto-acquire skips targets inside it, and an auto-acquired target that comes inside it is dropped.
  - An explicit `attack` on a target inside it holds position with the order kept, and fires once the target is in the band.
  - Siege vision (7) is shorter than its range (9). An idle v2 unit therefore keeps a target out to `max(vision, range + 1.5 tiles)`, the radius it acquires at. In v2 data this only affects siege, and v1 is untouched.
- **Drones.**
  - `flying` units fly straight to the exact goal point (blocked tiles included), clamped to the map. They skip A*, the path budget, separation and eviction.
  - A group made only of flyers takes slots around the exact point, blocked tiles included. A mixed group uses the ground rules for everyone.

### Commitments and information (§5)

- **Research** reuses `cancel`: `cancel {building, index:0}` on a researching building cancels the research with a full refund. While a building researches, its `queue[0]` therefore can't be cancelled. Only the Suits lab both trains and researches.
- **Research rejection order:**
  1. unfinished building: `requires_building`
  2. the other faction's tech: `bad_args`
  3. not in this building's `researches`: `bad_args`
  4. already done: `bad_args`
  5. in progress or queued anywhere: `bad_args`
  6. this building busy, or one already queued for it: `queue_full`
  7. another doctrine chosen (done, in progress or queued): `limit_reached`
  8. tech `requires` unmet: `requires_building`
  9. not enough brass: `cant_afford`
- **Effects.**
  - When a research finishes, every own unit and building is rebuilt from data base values plus every done effect (`Player.fx`, never compounded). Effects also apply at spawn.
  - Percent effects round half up: `(v * pct + 50) / 100`. This is deliberate: truncation would make `weapons` (+15 %) a no-op on the 6-damage Cutout and drone.
  - `hp_pct` raises current hp by the max-hp increase, including on buildings under construction.
  - Hijack recomputes the worker for its new owner.
- **Doctrine** is stored on the lab (`Ent.doctrine`) from the start of its research. It is shown on visible enemy labs and remembered with the building in `known`, as a ninth field of the known entry.
- **Abilities.**
  - `use_ability.unit` may be a building.
  - An ability gated by `ability_requires_tech` does not exist before the tech: `use_ability` returns `no_ability` with a detail naming the tech, and `observe` has no `ability` key.
  - Jam has a per-tank cooldown and no player-wide cooldown.
  - Sweep checks, in order: cooldown; a sweep from that HQ already queued (`on_cooldown`); missing or off-map `x,y` (`bad_args`); brass (`cant_afford`, with the cost reserved at submit).
  - The sweep reveal is stamped into `visible`/`explored` at once, and again at every fog update until `until`.
- **Sensors.**
  - Detection is a per-sensor bitmask (`Ent.det`), recomputed at the start of each fog update. An enemy detects a sensor while one of its units or buildings is within `stealth_radius`, centre to centre.
  - `_vis` skips undetected sensors, which covers `observe`, `view`, `attack` validation and building memory. `_acquire` skips them too.
  - Enemy `build_spots` treat undetected sensor tiles as open, so the list does not give them away.

### Map control (§6)

- Every 10 ticks (`tick % 10 == 0`), after the HQ and elimination checks, each mast counts each player's alive non-worker units within `capture_radius`. Drones count.
  - Both present: `contested`, and nothing changes.
  - One non-owner present: if it is not the current `capturer`, progress restarts at 0. Progress then rises by 10. At `capture_ticks` the mast changes owner directly, so an enemy mast does not pass through neutral.
  - Nobody present, **or only the owner**: progress decays by 10 to 0, and `capturer` clears at 0. Defending a mast therefore undoes the enemy's capture progress.
- Income is paid at `tick % income_ticks == 0`.
- Mast victory: a player with at least `floor(n/2)+1` masts gains 10 hold ticks per check, and losing the majority resets the count to 0. `victory_ticks: 0` turns it off.

### Observation and view (§7)

- **Key order.** v2 `observe()` keys: `tick, clock, ruleset, you, faction, map, resources (+pop_max), last_decision, own, bases, tech, visible_enemies, visible_resources, known_enemy_buildings, masts, mast_hold, summary (+waiting_workers), available (+research, +expansions), events`.
- **`own.units` per unit up to `pop_max`.** v1 groups own units by type above 30. v2 keeps one entry per unit (id, position, hp, state, orders, `carrying`, ability clock, ...) up to `max(30, rules.pop_max)` own units, 60 with the shipped data, so a bot or LLM keeps every unit's state in a late game. Every v2 unit costs at least 1 pop and `pop_cap <= pop_max`, so a legal army never reaches the grouped form. Only debug spawns or a data change can, and then the v1 groups `{type,count,ids,center,hp_pct,states}` are used. The threshold is `sim.obs_group_over`, set from the merged rules (a per-match `pop_max` override moves it). Sizes, measured on a district_two late game (p1 Hackers, tick 5700, 45 own units) and on the same observation padded to 60 units:

  | own units | raw `observe()` JSON | `compact_obs` JSON (full prompt) | rules-only user message (text state) |
  |---|---|---|---|
  | 45, grouped (before) | 5,041 chars | 1,165 tokens | 690 tokens |
  | 45, per unit | 10,453 chars | 2,287 tokens | 702 tokens |
  | 60, grouped (before) | 5,102 chars | 1,181 tokens | 695 tokens |
  | 60, per unit | 12,523 chars | 2,699 tokens | 707 tokens |

  Tokens are chars/4 (`game/ai/dev/prompt_size.gd --obs=...`). The v2 LLM prompt is the rules-only one, whose state text lists ids by type, so per-unit entries add about 12 tokens to it. Its system prompt is 2,335 tokens (native tools).
- **`bases[]`.** `miners` counts own workers gathering from those nodes, whether walking, mining or waiting. `waiting` is the waiting subset.
- **`available` lists.** None of them account for commands still queued.
  - `train` lists only units trainable now.
  - `build` leaves out types at their `max_count`.
  - `research` lists the techs each finished idle lab can start, ignoring brass.
- **`available.expansions`** lists explored sites, meaning the site's centre tile is explored. Distances are from the depot centre `(x+1.5, y+1.5)`.
  - `nodes` and `brass_left` count explored nodes within `base_radius_tiles` of the depot centre. A `kind: "home"` site counts around the nearer start's HQ centre instead, which gives all 5 home nodes.
  - `taken` is `"you"` for any own drop-off within 6 tiles, including one under construction. Otherwise it is `"enemy"` for a remembered enemy drop-off within 6 tiles.
- **`available.build_spots`.** In v2, `"3x3"` (near the HQ) and `"2x2"` (valid turret spots around each anchor, only while a turret is buildable) are both searched in each player's mirrored frame. On a symmetric state, player 1's list is therefore exactly the mirror of player 0's. The v1 `_build_spots` is untouched.
- **Masts.** `masts[].progress` is 0–100, and `mast_hold` is `{you, enemy, need: victory_ticks, majority}`.
- **`observe_full(p)`** is `observe(p)` with fog ignored: every enemy entity, every node and every site is visible, and `known_enemy_buildings` lists all enemy buildings now (`last_seen_tick` = now). Placement suggestions still use the player's explored map. It has the same shape in v1.
- **`view()` additions** in v2:
  - buildings: `research`, `research_progress`, `doctrine`, `jammed`, `stealth`
  - resources: `yield_pct` (when not 100)
  - units: `flying`, `waiting`
  - ghosts keep `doctrine`
  - masts, appended for every viewer: `{id, owner (-1|0|1), kind:"mast", type:"mast", x, y, tx, ty, w:1, h:1, hp:0, max_hp:0, state:"idle"|"contested", progress: 0..1, capturer, contested, ...}`
- `is_visible_to(p, mast_id)` is true.
- `stats()` adds `mast_income` and `techs` (done techs in order) in v2.

### Events (v2)

Every event has `tick, type, x, y` (float tiles).

| type | position | fields |
|---|---|---|
| `research_done` | the building | `from` (building id), `owner`, `tech`, `unit_type` (building type) |
| `mast_capture` | the mast | `to` (mast id), `owner` (new), `prev_owner` (-1 if neutral), `unit_type: "mast"` |
| `mast_victory` | map centre | `owner`, `masts` (count held), `hold_ticks` |
| `sweep` | the circle centre | `from` (HQ id), `owner`, `radius` (tiles), `until` (tick), `unit_type: "sweep"` |
| `jam` | the tank | `from` (tank id), `to` (building id), `owner`, `tx, ty` (target, tiles), `until` (tick), `unit_type: "jam"` |

Each event also writes a note to `observe().events`:
- research start, done and cancel: the owner
- sweep: the owner
- jam: both sides
- mast capture and mast victory: both sides

### Winning and `win_reason()`

- Order inside a tick: HQ destroyed (on cleanup), elimination (every 100 ticks), mast victory (every 10), tick cap.
- `win_reason()` returns `"hq" | "elimination" | "mast" | "tick_cap" | ""` in both rulesets. It is not part of `state_hash`.
- When looking for the cheapest trainable unit, elimination ignores units whose `requires_tech` is not done. Sensors and masts never keep a player alive.

### `state_hash` (v2 only, v1 unchanged)

| scope | fields |
|---|---|
| unit | `wait_t, waiting, dpath, gnode, slowed_until, max_hp, dmg, speed, nopath_until` |
| building | research tech and progress, doctrine, `jammed_until`, `ab_ready`, sensor detection bits, `max_hp` |
| node | its slot holders |
| player | `tech_mask`, `mast_income`, `mast_hold`, active reveals |
| mast | id, owner, capturer, progress, contested |

The `state_hash covers ...` checks in the self-test mutate each field and confirm the hash moves.

### Friction (#59)

Seeded unreliability on v2, off unless the config has `"friction"`: late orders, production time variance, production
failures and building wear. Everything is in `docs/friction.md` (semantics, events, notes, records) and spec-v2 §12.
For the sim:
- The code is the `friction` section at the end of `sim.gd`, with hooks in `_apply_due` (late orders land first, then
  newly due commands are dry-checked and may be delayed), `_update_building` (the train-time draw on a queue head's first
  progress tick, the failure roll when it finishes), `_check_build_v2` (the build-time draw), `_construct` (the site
  failure roll), `step()` (wear every `interval_ticks`, after cleanup) and `_cleanup` (a failed site leaves without a
  death event).
- With friction off none of it runs or draws, and `state_hash` is unchanged. `selftest_friction.gd` (run by
  `selftest_v2.gd`) proves that and checks each effect's rate.
- `run_actions` / `replay_hash` re-enqueue a logged command straight into the queue at its tick when latency is on, so
  it is checked and draws exactly as in the original step.

### Mechs (opt-in, `docs/mechs.md`)

- **Turning it on:** `"mechs": true` in a v2 config calls `_init_mechs()`.
  - Each chassis in `data/v2/mechs.json` becomes a `udata` entry, which is its frame. A frame has no weapon until a loadout gives it one.
  - The chassis is added to the `trains` of its building, and to `unit_types`.
  - `game/sim/mechs.gd` is preloaded and has no `class_name`. It holds the catalogue, `loadout_error`, `stats`, `cost`, `train_ticks`, `min_cost` and `label`.
  - Without the flag, `mechs` stays false and none of these paths run. v1 ignores the flag with a warning.
- **Per entity:**
  - `Ent.parts` is a unit's loadout, in catalogue order.
  - `Ent.base` holds the stats built from it. `_recompute` starts from `base` instead of `udata`, so research applies on top.
  - `Ent.qparts` is a building's loadout per queue entry, parallel to `queue`.
- **Brass:**
  - `_queued_cost(b, i)` prices queue entry `i`. The cancel refund uses it, and so does the branch runner's material value.
  - `_pending` reserves the full mech cost.
- **Other effects:**
  - Elimination counts the cheapest whole mech (`Mechs.min_cost`).
  - `debug_spawn(..., parts)` spawns a mech with a loadout for tests.
- **Determinism:**
  - Loadouts are part catalogue indices in `state_hash`.
  - A mechs match replays to the same hash (`--verify-replay`).
  - Its self-test covers determinism, JSON replay and `state_clone`.

### Known limitations (v2)

- Sensor information can still leak through side channels: a `build` on a hidden sensor tile is rejected (`bad_placement`), and ground paths route around its tile.
- Sensor detection and sweep vision follow the 10-tick fog cadence, though a sweep is visible at once when cast.
- Mast capture counts in 10-tick steps, so a capture takes 300–310 ticks from first presence.

### Performance (v2)

On an Apple M4, headless, the v2 bench runs at about **4000 ticks/s**, the same as v1. The bench has about 120 entities, including every unit type and drones, on a 48×48 map with masts. A v2 `observe()` takes about 0.6 ms and is about 2.8k chars (~700 tokens) on the test map.
