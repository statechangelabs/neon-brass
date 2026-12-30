# Neon Brass — ruleset v2 interface spec

This is the binding contract for ruleset v2 (issue #50; design rationale in `docs/depth.md`). It extends `docs/spec.md`. Anything this file doesn't mention works as in v1.

**Golden rule: v1 does not change.** A match config without `"ruleset"` (or with `"ruleset": "v1"`) must behave bit-for-bit as before: the same state hashes, observations, prompts, tool schemas and scripted-bot decisions. `python3 harness/v1_lock.py check` proves this and must pass after every change. Every v2 mechanic is switched on by a v2 data field or a v2 code path; v1 data files are never edited.

## 1. Selecting the ruleset

- Match config: `"ruleset": "v1" | "v2"`. Missing means `"v1"`.
- Data: v1 reads `res://data/{rules,units,buildings}.json`. v2 reads `res://data/v2/{rules,units,buildings,tech}.json`.
- Map (`rules.map_pool` is what `"pool"` draws from; `rules.extra_maps`, today `frontier` and `roundhouse`, are listed in match setup only; `rules.seat_maps` has those for three and four seats, §16): if the config has no `map`, v1 uses `district_one` and v2 uses `rules.default_map` (`district_two`). The value `"map": "pool"` picks `rules.map_pool[seed % len(pool)]`. `observe().map.name` reports the map actually used.
- `observe()` gains `"ruleset": "v2"`. The key is left out in v1, so v1 observations stay byte-identical.
- Match config `"rules": {...}` changes numbers of `rules.json` for one match, one level deep (`{"mast": {"income": 20}}` keeps the other mast rules). `observe()` then gains `rules`: what differs from `rules.json`, in the same form (`game/sim/own_rules.gd`). The rules prompt and the texts on the screen use these numbers. A match that changes nothing has no such key.
- Traces and replays carry the full config (with `ruleset`), so replays rebuild v2 matches. Training sets never mix rulesets.
- AI-side static rules (`game/ai/game_rules.gd`), tool schemas and prompts take the ruleset as a parameter. v1 callers keep the current defaults.

## 2. Ids

| kind | v1 ids (unchanged) | new in v2 |
|---|---|---|
| units | `worker`, `infantry`, `tank` | `antiarmor`, `siege`, `raider`, `drone` (Suits only, needs the Drone Wing doctrine) |
| buildings | `hq`, `barracks`, `factory` | `depot`, `turret`, `lab`, `bastion`, `refinery`, `sensor` (Hackers only) |
| neutral | `brass_node` | `mast` (new entity kind `"mast"`) |
| abilities | `hijack` | `jam` (Hackers tank, needs Overclock), `sweep` (Suits HQ) |
| techs | none | upgrades `weapons`, `armor`, `logistics`, `mobility`; doctrines `swarm`, `overclock` (Hackers), `fortress`, `drone_wing` (Suits) |
| error codes | spec §5 list | `requires_tech`, `limit_reached` |
| events | spec §4 list | `research_done`, `mast_capture`, `mast_victory`, `sweep`, `jam` |

`TYPE_CODES` additions: antiarmor 4, siege 5, drone 6, raider 8, depot 13, turret 14, lab 15, sensor 16, bastion 17, refinery 18, mast 21.

Display names (ours): Spanner / Liquidator (antiarmor), Pipe Mortar / Auditor (siege), Skimmer / Repo Rider (raider), Slag Spitter / Rail Nest (bastion), Slag Still / Brass Exchange (refinery), Gyro Drone (drone), Relay Shack / Branch Office (depot), Spark Coil / Sentry Post (turret), Back Room / R&D Floor (lab), Wiretap (sensor), Neon Mast (mast); doctrines Swarm, Overclock, Fortress, Drone Wing.

All numbers live in `game/data/v2/*.json`. The tables in this file describe what the fields mean; the JSON holds the values.

## 3. Phase A: economy and defence

**A1. Node saturation.**
- `rules.node_miners` (v2: 1) is how many workers can be in the mining phase at one node at once. A worker that reaches an occupied node waits next to it: its state stays `gathering`, it reports `"waiting": true`, and it takes the slot when one frees.
- After `rules.miner_wait_switch_ticks` (20) of waiting, it switches to the nearest explored node with a free slot within `rules.node_search_tiles` of itself, if there is one. Ties break by id.
- Slots are taken in entity id order within a tick, so the outcome is deterministic.
- v1 has no `node_miners` key and keeps unlimited sharing.

**A2. Drop-offs and population.**
- A building whose data has `"dropoff": true` (v2: `hq`, `depot`) accepts brass. Workers return to their nearest finished drop-off. `_nearest_drop` keeps its cache and invalidates it when the drop-off dies.
- Each finished building with `pop_provided` adds that much to the cap: `pop_cap = min(rules.pop_max, sum(pop_provided))`. In v2 the HQ gives 15 and a depot 10, with `pop_max` 60.
- A building under construction provides nothing.
- v1 has no `pop_max` and keeps the flat `rules.pop_cap` of 40.
- `observe().resources` gains `pop_max`.

**A3. Maps and yield.**
- New map fields:
  - `resources[].yield_pct` (default 100): a trip carries `carry * yield_pct / 100`.
  - `masts: [{x,y}]`
  - `sites: [{x,y,kind}]`: suggested depot top-left tiles at expansion sites, where `kind` is `home`, `natural`, `third` or `centre`.
  - `ruleset: "v2"` (informational).
- Resource lists alternate mirrored pairs (one side's node, then its mirror), as in district_one, so id order favours neither side.
- v2 maps: `district_two` (72×72, the default), `canal_cross` (64×64, chokes and bridges), `long_haul` (80×80, long rush distance, many sites), `frontier` (112×112, remote outposts, §14). All are point-symmetric and generated by `game/data/maps/gen_maps.py`. `game/data/maps/check_maps.py` validates symmetry, reachability and site validity.
- Layout per side:
  - home: 5 nodes × 1,000
  - one natural behind a choke: 4 × 1,500
  - two thirds in the open: 4 × 1,500 each
  - shared centre site: one mirrored pair of nodes × 2,000 at `yield_pct` 150
  - 4 or 6 masts in total (an even number: on an even-sized point-symmetric map no tile maps onto itself, so there is no centre tile)

**A4. Static defence (`turret`).**
- 2×2, armed (`dmg`, `range`, `cooldown`, `weapon: "bolt"`). It requires a finished barracks.
- Placement: the footprint centre must be within `anchor_radius` (8 tiles, measured centre to centre) of a finished own building whose type is in `anchor_types` (`hq`, `depot`). Otherwise the result is `bad_placement`, with a detail saying "must be within 8 tiles of your hq or a depot".
- Turrets fire like the HQ turret (units only, range from the centre).

## 4. Phase B: counters

**B1. Armour classes and weapons.**
- Every unit and building type has `armor_class` (`light | armoured | structure`) at type level. Every armed faction entry has `weapon` (`rifle | cannon | charge | blast | bolt`).
- `rules.damage_table[weapon][armor_class]` is an integer percent.
- On impact, the target takes `max(1, dmg * pct / 100 - armor)`. Splash uses each victim's own class: `max(1, dmg * splash_pct / 100 * pct / 100 - armor)`.
- The table replaces `building_pct` in v2; v2 data has no `building_pct`. The v1 path, with no table, is unchanged.

**B2. `antiarmor`** infantry, trained at the barracks, `weapon: charge`: strong against armoured units and structures, weak against light.

**B3. `siege`**, trained at the factory, `weapon: blast`, `min_range`:
- It cannot fire at a target whose edge distance is below `min_range`. Auto-acquire skips such targets.
- An explicit `attack` order on a target that is too close leaves the unit holding position, not firing.
- It has splash and a slow shell (`projectile_ticks`).
- Its `vision` is shorter than its range, so it needs spotters.

**Flying (`drone`).**
- `"flying": true` units move in a straight line to their goal and skip A*, blocked-tile checks, separation and eviction.
- Positions are clamped to the map.
- Every weapon can hit them, and they never block anything.

## 5. Phase C: commitments and information

**C1. Research.**
- New tool `research {building:int, tech:string}`.
- The building must be own, finished, idle (one research at a time per building) and list the tech in its faction's `researches`.
- The tech must not be done or in progress anywhere for this player.
- Its `requires` (a building type) must be finished.
- Cost is charged when the command is applied, and pending research commands are reserved at submit time like `train`.
- Progress advances 1 per tick, and the research finishes after `ticks`.
- `cancel {building, index:0}` on a researching building stops it with a full refund.
- When a research finishes, its effects apply to existing entities and to future spawns. The completion emits event `research_done` and a note.

**C2. Upgrades.** Effects use a fixed vocabulary, all integer:

| key | meaning |
|---|---|
| `dmg_pct` | damage +% (from data base) |
| `armor_add` | armour + |
| `speed_pct` | speed +% |
| `carry_add` | worker carry + |
| `train_pct` | train time −% |
| `hp_pct` | max hp +% (current hp rises by the same amount) |
| `range_add` | range + (milli-tiles) |
| `slow_ticks_pct` | slow duration +% |
| `ability_range_add` | ability range + |

- Each effect has `types`, a list of unit or building type ids, or `"army"`, meaning every unit type except worker.
- Stats are always recomputed from data base plus all done effects, never compounded on current values.
- A tech with `faction` can only be researched by that faction.
- **Unlocks are data on the gated thing, not effects:**
  - A unit faction entry with `requires_tech` (the drone needs `drone_wing`) is trainable only once that tech is done. Before then `train` returns `requires_tech`, and the unit is left out of `available.train`.
  - An ability with `ability_requires_tech` (Hackers tank `jam` needs `overclock`) does not exist for the unit until the tech is done: `use_ability` returns `no_ability`, and `observe` doesn't report it.
- **Per-faction fields:** a building's faction entry may override the type-level `trains` and carries `researches`. The lab's `trains` is `[]` for Hackers and `["drone"]` for Suits.

**C3. Doctrines.**
- Techs with `"doctrine": true` are exclusive. Once one is in progress or done, the other doctrines are rejected with `limit_reached` ("doctrine already chosen: swarm"). Cancelling an in-progress doctrine frees the choice.
- The chosen doctrine is visible to the enemy:
  - a visible enemy `lab` carries `"doctrine": id` in `visible_enemies` from the moment its research starts;
  - `known_enemy_buildings` keeps it once seen.

**C4. Abilities.** `use_ability {unit, ability, target?, x?, y?}`. In v2, `unit` may be a unit or a building that has the ability.

| ability | caster | target | effect | cost / cooldown |
|---|---|---|---|---|
| `hijack` | Hackers infantry | enemy worker | as v1 (Swarm adds `ability_range_add`) | as v1 |
| `jam` | Hackers tank (needs `overclock`) | visible enemy building with `dmg > 0`, within `ability_range` | the building cannot fire for `jam_ticks` (`jammed_until`) | per-tank cooldown |
| `sweep` | Suits hq | any `x,y` on the map | reveals a circle of `sweep_radius` for `sweep_ticks` to the caster; the circle counts as vision in fog updates | `ability_cost` brass, cooldown |

- A tank given `jam` on a target out of range walks to it first, like hijack.
- `observe` reports `ability` and `ability_ready_in` for every unit or building that has an ability. Tanks only report it once `jam` is unlocked.

**C5. Sensors (`sensor`, Hackers only).**
- A 1×1 building, placed anywhere explored and open with the normal `build` tool. A worker walks there and builds it.
- At most `max_count` (4) can be alive or pending per player; one more is rejected with `limit_reached`.
- `stealth_radius`: enemies see a sensor only while one of their units or buildings is within that distance of it (centre to centre). Then it is visible and can be attacked.
- It gives vision as a normal building and trains nothing.

## 6. Phase D: map control

**Masts** are neutral map objects stored apart from `ents`/`_order`, so unit code never sees them.
- Ids come from `next_id` at setup. A mast blocks its 1×1 tile (block code 4). It cannot be attacked.
- Every 10 ticks, each mast counts each player's capture-capable units within `mast.capture_radius` (centre distance). Every alive unit except workers counts.
  - If exactly one player is present and does not own the mast, that player's capture progress rises by 10 (`capturer` = that player). If `capturer` changes, progress restarts at 0. At `capture_ticks` the mast becomes that player's (event `mast_capture`).
  - With nobody present, progress decays by 10 per check to 0.
  - With both present, nothing changes (contested).
- An owned mast pays `income` brass to its owner every `income_ticks`. This counts in `resources_gathered` and in a new `stats().mast_income`. It also gives the owner vision of radius `vision`.
- **Mast victory** (`rules.mast.victory_ticks`, 0 = off; v2 default 4800, which is 4 minutes (3600 before the balance pass, docs/depth.md §9)):
  - a player who owns at least `floor(n/2)+1` masts accumulates hold ticks;
  - losing the majority resets their count to 0;
  - reaching `victory_ticks` wins (event `mast_victory`).
  - Checked every 10 ticks, after HQ and elimination checks.
- Mast state is public. `observe()` has:
  - `masts: [{id,x,y,owner:"you"|"enemy"|"none",progress:0-100,capturing:"you"|"enemy"|null,contested:bool}]`
  - `mast_hold: {you, enemy, need, majority}`
- `view()` includes masts as entities with `kind: "mast"`, `owner` -1, 0 or 1, and `progress`.
- Every mast field goes into `state_hash`.

## 7. Observation additions (v2 only; v1 unchanged)

- `ruleset`, `resources.pop_max`.
- `own.units[]`: `waiting: true` for queued miners; `flying: true` for drones.
- `own.units[]` stays one entry per unit (id, x, y, hp, state, ...) up to `pop_max` (60) own units; v1 groups by type above 30. Every unit costs at least 1 pop, so a legal army never reaches the grouped form `{type,count,ids,center,hp_pct,states}` (only debug spawns above `pop_max` do).
- `own.buildings[]`:
  - `builder`: on an unfinished building, the id of the own worker building it, or `null` (resume it with `build`, §8);
  - `researching: {tech, left_ticks}`;
  - `jammed: true`;
  - `ability` and `ability_ready_in` for the HQ sweep.
- `tech: {done:[...], researching:[{tech,building,left_ticks}], doctrine: id|null}`.
- `visible_enemies[]`: `doctrine` on enemy labs (§C3); `flying` on drones.
- `known_enemy_buildings[]`: `doctrine` once seen.
- Offline Depth with [False reports](reports.md) selected (`"false_reports": true`) adds `reports: [{id, type, x, y, last_seen_tick, owner}]` to the seat observation and view. These are last sightings of enemy units outside current vision. Orders against a reported id return `not_visible`, even after a hidden death. The omniscient observation has live information and an empty list. The option is off by default and unavailable online.
- The simulation updates sightings on each step. Reacquiring the unit or seeing its old tile clears the report, as does reaching 1,200 ticks since the last sighting. Building memory keeps its existing lifetime. Only with False reports on, the remembered records and their dates enter `state_hash`. The state text dates the remembered buildings and lists unit reports separately.
- With the same option, `build.building` also accepts `decoy_tank` (1×1, 25 brass, 80 ticks) and `decoy_factory` (3×3, 45 brass, 160 ticks), six at a time per seat including sites and reservations. The owner's side sees their actual type. Enemies see an idle tank or a factory until a seeing unit within three tiles, friendly lamplight or a hit exposes it to their team. A sweep alone only grants sight. `found_out` identifies the discovering seat and object. A hit destroys the shell without value credit, a kill or a wreck. New tanks and tank shells face the map centre from their original tile. The finished shell yields to passing traffic like an idle tank but cannot turn to engage, chase or fire. The disguise and discovered teams are hashed. The option adds no new command.
- `masts`, `mast_hold` (§6).
- `bases`: own finished drop-offs, each `{id, type, x, y, nodes, brass_left, miners, waiting}`. Nodes count when within 10 tiles of the drop-off centre.
- `available`:
  - `train`: only units trainable now, including tech-gated ones;
  - `build`: buildable types whose requirements are met;
  - `build_spots`: `{"3x3": up to 3 near the hq, "2x2": up to 3 valid turret spots near your anchors}`;
  - `research: {"<building id>": [techs startable now]}`;
  - `expansions: [{x, y, kind, nodes, brass_left, taken:"you"|"enemy"|null}]`, listing explored map `sites`. `taken` means a known drop-off of that side is within 6 tiles; `x, y` is a valid depot top-left when free.
- `summary.waiting_workers`.
- Size budget: a typical v2 mid-game observation stays under about 3k tokens. With 60 own units, per unit, the raw observation is about 12.5k chars and `compact_obs` about 2.7k tokens. The rules-only text state stays about 700 tokens (docs/sim.md, Ruleset v2, Observation and view).

## 8. Tools (v2 schema: `game/ai/tools_v2.json`; v1 `tools.json` unchanged)

- `build.building`: `barracks | factory | depot | turret | lab | sensor | bastion | refinery`.
- `build` resumes a site (#50): the same type at the same top-left tile as an own unfinished building sends the worker to finish it, at no cost and without the requirement, limit and placement checks. One builder per site: while another own worker builds it (or is queued to resume it) the result is `bad_placement`. A different type there, a finished building or an enemy site is not a resume (normal path, `bad_placement`).
- `train.unit`: `worker | infantry | antiarmor | tank | siege | drone | raider`.
- `research`: `{building:int, tech: weapons|armor|logistics|mobility|swarm|overclock|fortress|drone_wing}`.
- `use_ability.ability`: `hijack | jam | sweep`. `unit` is a unit or building id; `target` (entity) for hijack and jam; `x, y` for sweep.
- `cancel` also stops research (index 0).
- Every other tool is as v1.
- Rejections keep the stable codes and give a human-readable `detail` that says why and what would make the command valid. Example: `pop_cap`: "pop 15/15: finish a depot (+10, max 60)".

## 9. Winning (v2)

Checks run in this order: HQ destroyed; elimination (as v1; sensors and masts don't count); mast victory; tick cap (HQ hp %, as v1).

`sim.win_reason()` returns `"hq" | "elimination" | "mast" | "tick_cap" | ""` (empty while running) in both rulesets, or `"scenario"` for a microscenario (spec §16); v1 sets it without changing any other behaviour or hash. The runner puts it in the match summary and the trace `match_end` as `end_reason`.

## 10. Scripted bot v2 contract (AI lane ↔ harness lane)

- `ScriptedBot` reads `obs.ruleset` and plays v2 with every mechanic: depots for supply and expansion, saturation-aware worker distribution, turrets, lab research, doctrine, counter composition, siege against defences, mast squads, sweeps and sensors.
- Levels `easy | normal | hard` exist for v2 too, with their own defaults.
- v2 knobs (all optional; the list in `docs/ai.md` is authoritative once the bot lands):
  - **economy:** `workers`, `depot_slack` (pop headroom that triggers a depot), `expand_at` (tick, or -1 for never), `max_bases`.
  - **defence:** `turrets` (per base), `turret_at`.
  - **army:** `comp` (weights `{infantry, antiarmor, tank, siege, drone}`), `counter` (adapt `comp` to the scouted enemy).
  - **tech:** `lab_at`, `upgrades` (ordered list), `doctrine` (an id or `"none"`), `doctrine_at`.
  - **map:** `mast_squad` (units), `mast_at`.
  - **information:** `scout_at`, `sweeps` (bool), `sensors` (count).
  - **adaptive:** `adaptive` (scout, infer the enemy's plan, switch archetype).
  - All v1 knobs (`attack_after`, `first_wave`, `wave_growth`, `advantage`, `retreat_frac`, `target`, `harass`, ...).
- **Omniscient flag:** controller config `"omniscient": true` makes the runner pass `sim.observe_full(p)`, an unfogged observation of the same shape, to that controller. It exists only to measure the value of information and is never used for training data.

## 11. Verification each lane must run

- `python3 harness/v1_lock.py check --replays <some v1 replays dir>`: identical.
- `godot --headless --path game -s res://sim/selftest.gd` (v1) and `res://sim/selftest_v2.gd` (v2 mechanics, determinism and replay).
- `godot --headless --path game -s res://ai/tests/run_all.gd`
- `python3 -m unittest discover -s harness/tests -t harness/tests`
- UI: `godot --path game -- --play --ui-selftest --ui-e2e` (Depth, the default) and `godot --path game -- --play --ruleset=v1 --ui-selftest --ui-e2e` (Rush), plus a v2 render check.

## 12. Friction (#59, docs/friction.md)

Seeded unreliability, v2 only. Off by default; with it off, every hash, observation, prompt, record and dataset is as before.

- Match config: `"friction": "off" | "low" | "medium" | "high"`, or `{"level": <preset>, <effect>: {<knob>: int}}` to override knobs one level deep (the level is then reported as `custom` if any knob differs). Presets: `game/data/v2/friction.json`. Missing or `"off"` = off. The runner rejects an unknown level and friction in a v1 match; CLI `--friction=<level>` (`off` removes the key).
- Effects and knobs: `order_latency {chance_pct, min_ticks, max_ticks}`, `production_variance {pct}`, `production_failure {unit_pct, building_pct, refund_pct}`, `building_wear {interval_ticks, chance_pct, damage_pct, floor_pct}`. Semantics in docs/friction.md.
- Determinism: every draw uses the sim's seeded `rng` inside `step()`; no other random source. Late orders are checked as at apply time before the draw (a command that would be rejected draws nothing), then checked again on arrival. `action_log()` entries of delayed orders carry `"late": <ticks>`, logged at the tick they came due; replaying the log reproduces the draws. Orders in transit, the drawn train time of each queue head and each site's build time are in `state_hash` (only when friction is on).
- A failed construction site is removed without a `death` event and does not count in `buildings_lost`; `refund_pct` of the cost is refunded (rounded down) and `brass_spent` is reduced by the refund. A failed unit never spawns.
- `observe()` gains `friction` (the resolved knobs with `level`) as its last key, only when friction is on. The owner gets a note per friction event in `observe().events`.
- Events: `order_late {owner, tool, delay, arrive}` (at the owner's HQ), `train_failed {from, unit_type, owner, refund}`, `build_failed {to, from, unit_type, owner, refund}`, `wear {to, owner, unit_type, damage}`.
- `stats()[p].friction`: `orders, late_orders, late_ticks, late_rejected, units_finished, units_failed, sites_finished, buildings_failed, refunded, wear_checks, wear_hits, wear_damage`, only when friction is on.
- Records (only when friction is on): trace `match_start.friction` (resolved knobs) and `match_end.friction` (level); summary, manifest and replay header `friction` (level); Halo rows `metadata.friction`. An export never mixes levels unless `--friction any`.
- Prompt: the v2 rules prompt gets a FRICTION section with the match's numbers, only when `observe().friction` is present; the native-tools prompt stays within its 3,000-token budget at every level, with or without mechs (§13). The budget is counted as characters / 4; Gemma's tokenizer counts more (plain v2 is about 3,100 Gemma tokens, `docs/data-v2.md`).
- Harness: batch `friction_levels` runs each pairing at each level; `stats.json` `by_friction` has win rates per level.

## 13. Mechs (opt-in prototype; design in `docs/mechs.md`)

- **Selection:** match config `"mechs": true` together with `"ruleset": "v2"`.
  - The runner refuses `"mechs"` without v2. The sim ignores it on v1 and prints a warning.
  - Without the key, or with `false`, everything in §1–§11 is unchanged: the hash, observation, events, tools, prompts and bots.
- **Data:** `game/data/v2/mechs.json`, read by `game/sim/mechs.gd`.
  - Every chassis becomes a v2 unit type and is added to the `trains` of its `built_at` building.
  - Parts have a `slot` (`weapon` or `system`) and a `cost`.
    - A weapon part carries the weapon fields of a unit (`weapon`, `dmg`, `cooldown`, `range`, ...).
    - A system part carries `effects` in the `tech.json` vocabulary and optionally an `armor_class`.
- **Command:** `train {building, unit: <chassis>, loadout: [part ids], count?}`.
  - The loadout is stored in catalogue order.
  - It is `bad_args` when it is missing or empty, names an unknown part, has no weapon, or holds more parts of a slot than the chassis has.
  - A loadout on any other unit is ignored.
  - The cost (chassis plus parts) is paid and reserved like any train, and cancel refunds all of it.
- **Stats:** the chassis, then the weapon part's fields, then each system's effects and armour class.
  - The result is the unit's base.
  - Research and doctrines apply on top of the base, as for any army unit.
- **Observation** (only with the setting on):
  - `mechs: {parts: [...]}` right after `ruleset`;
  - `loadout` on own mechs, on visible enemy mechs and on queue entries;
  - a `loadouts` tally on grouped own mech rows;
  - `available.train` includes the chassis.
- **Events:** `train_done` carries `loadout`.
- **View:** a `loadout` on mechs and `queue_loadouts` on buildings.
- **state_hash:** every mech's loadout and every queued loadout.
- **Tools:**
  - `game/ai/tools_v2_mechs.json`: the v2 schema with the chassis in `train.unit` and a `loadout` array of part enums (`maxItems` 3).
  - `tools_v2.json` is unchanged.
  - Traces record `"mechs": true` in `match_start`, and `harness/validate_traces.py` validates those against the mechs schema.
- **Elimination** works as in §9: no units, nothing queued, and not enough brass for the cheapest unit a finished building can train. For a mech that price is the frame plus the cheapest weapon, not the bare frame.
- **With friction (§12):** a mech is an ordinary train. Its train time varies like any unit's, and a failed mech refunds `refund_pct` of its whole cost, frame plus parts.
- **Verification:**
  - the mechs sections of `res://sim/selftest_v2.gd`;
  - `game/ai/tests/test_mechs.gd`, which also checks that the prompts and tools without the setting are byte-identical to plain v2, and that the native-tools prompts with it, alone and with friction at every level, stay within the 3,000-token budget (§12);
  - `harness/tests/test_mechs.py`.

## 14. Large map, remote sites, raiders and bastions (issue #89)

Everything here is v2 data (`game/data/v2/*.json`, `game/data/maps/frontier.json`); the v1 files are untouched.

- **`frontier`** (112×112): `docs/maps.md`. `rules.extra_maps` lists maps that match setup offers next to the pool; `"pool"` never draws them, so the seed-to-map choice of existing batches does not move. `sites[].kind` gains `remote`: far outposts, 3 nodes of 3,000 brass at `yield_pct` 200 per site, two per side, 51-53 tiles from the HQ. `observe().available.expansions` lists them like any site; a depot there banks the brass (nothing new in the sim).
- **`raider`** (Skimmer / Repo Rider), trained at the barracks: light, rifle, speed 210 / 175 milli-tiles per tick (infantry 150 / 115), 40 / 75 hp, cost 50 / 90.
- **`bastion`** (Slag Spitter / Rail Nest): a 2×2 armed building with `weapon: "charge"` (200 % vs armoured, 150 % vs structure, 40 % vs light). It requires a finished lab (not the barracks), obeys the turret's `anchor_radius` / `anchor_types` rule (within 8 tiles of an own finished hq or depot, so a remote depot can have one) and `max_count` 4 alive or pending (`limit_reached`). Hackers 520 hp, 32 damage every 45 ticks at range 5.5, cost 90; Suits 640 hp, 42 every 50 at range 6, cost 110 (a first set at 380/480 hp, 26/34 damage and 130/160 brass did not change a game against Overclock; see docs/depth.md §11). Like the turret it shoots units only; `build_spots["2x2"]` lists its spots too.
- The rules prompt grows from 2,420 to 2,572 tokens (characters / 4, budget 3,000); `tools_v2.json` gains the two ids.

## 15. Refinery (issue #92)

v2 data only (`game/data/v2/buildings.json`, `rules` untouched); v1 is unchanged.

- **`refinery`** (Slag Still / Brass Exchange): a 2×2 unarmed building that makes the brass a depot banks worth more. It requires a finished barracks, must stand within `anchor_radius` 6 tiles (centre to centre) of a finished own **depot** (`anchor_types: ["depot"]`: the hq is not an anchor, so the bonus is paid for expanding, not for the main base), and `max_count` 3 are allowed alive or pending (`limit_reached`). Hackers 380 hp, armour 1, cost 100, build 360 ticks; Suits 480 hp, armour 2, cost 125, build 400 ticks (the same price as the depot it sits beside).
- **Effect (`refine_pct` 50, `refine_radius` 6000).** When a worker delivers a load to a finished **depot** of its owner and a finished refinery of that owner stands with its centre within `refine_radius` of the depot's centre, the player receives `load + load * refine_pct / 100` (integer division) and `resources_gathered` counts the same amount; the `deposit` event's `damage` field carries what was paid. Refineries do not stack: the best one in reach counts, so a second refinery beside the same depot is only insurance. Deliveries to the hq, deliveries to a depot with no refinery in reach, and an unfinished or destroyed refinery pay the plain load. Mast income is unaffected.
- The refinery has no weapon and does not shoot. It is a target (structure armour class): killing it, or the depot beside it, ends the bonus at once.
- `observe().available.build` lists `refinery` once a barracks is finished and fewer than 3 stand. `build_spots["2x2"]` still lists the turret's spots; a refinery placement error says how far the nearest depot is allowed to be.
- The rules prompt grows by one rule line, one cost entry and one building line (see docs/ai.md for the token count); `tools_v2.json` gains the id.

## 16. Seats and teams (#121)

Two to four seats, everyone alone or with allies: [seats.md](seats.md) is the contract. v2 only; a match of two seats without allies is unchanged in every hash, observation, prompt and record, and `harness/v1_lock.py check --set v2` proves it.

- **Config:** `players` has 2 to 4 entries; optional `team` (text) and `start` (index) on each. Without a `map`, three and four seats take the first of `rules.seat_maps[<seats>]` (`"2v2"` for two against two), and `"pool"` draws from that list.
- **Maps:** `frames` (one per start) and `layouts` (who starts where), docs/maps.md.
- **`winner()`** is the number of seats for a draw (2 of two, as before). `winners()`, `places()`, `team_of(p)`, `is_foe(a, b)`, `out_since(p)`, `multi`.
- **Command `surrender`** (no arguments): the seat leaves the match. Every v2 match takes it; the tool schema has it only where the observation has `seats` (`game/ai/tools_v2_seats.json`).
- **§9 becomes:** each ending takes out seats, and the match is over when one team or none is left. `win_reason()` gains `"surrender"`.
- **§6 masts:** units of two *teams* contest; a majority counts per team; `masts[].owner` and `capturing` may be `"ally"`; `mast_hold.enemy` is the highest among the enemies.
- **Observation, only when `multi`:** `seats` after `map`, `allies` after `own` (seats with allies only), `owner` in `known_enemy_buildings`, `available.expansions[].taken` may be `"ally"`.
- **Events:** `seat_out {owner, reason, teams_left}`, `scuttled {to, unit_type, owner, kind}`.

## 17. Overpressure (docs/pressure.md)

Match config `"pressure": true`, v2 only, off by default; with it off, every hash, observation, prompt, tool schema and record is as before. The runner rejects it in a v1 match; CLI `--pressure`.

- **Abilities** (`use_ability`) include `open_valve` and `close_valve` with `unit` = an own finished machine of a type in `data/v2/pressure.json` `machines`. For `vent`, `unit` is an own worker and `target` is a machine under pressure owned by the same player. Errors include `no_ability` (no valve, or not a worker), `requires_building` (a construction site), `on_cooldown` (opening one that has burst) and `bad_args`.
- **State** per machine: valve, pressure (0 to `full`), the tick until which its gun counts as at work, the tick until which it stands still, the enemy whose hit filled it. All of it is in `state_hash` when the option is on. The only draw is for an open valve in the red, every `red_every` ticks, in id order, from the sim's `rng`.
- **Order in a tick:** the pressure moves after shots, flights and lights and before the dead are cleared; all bursts of a tick are resolved after every pressure has moved, so a neighbour that a burst fills goes a tick later.
- **Observation, events, records:** the table in docs/pressure.md.
