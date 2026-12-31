# Microscenarios

A microscenario (or drill) is a small tactical situation that a bot is dropped into and scored on: a few units on a
small map, one goal, a tick limit, and one tactical skill under test. A full match takes minutes and mixes economy,
production and fighting, so it says little about any single decision. A drill ends in seconds, and its result says
whether the bot can do the one thing it tests. Drills are for comparing bots, checking a change to a bot, and making
focused training data. Issue #58.

```sh
python3 harness/scenarios.py --list                                    # the scenarios
python3 harness/scenarios.py --p0 scenario:naive --seeds 1-10          # one bot on all of them, per-scenario table
godot --headless --path game -s res://runner/cli_main.gd -- --scenario=focus_fire --seed=3 --p0=scripted   # one run
scripts/play.sh --spectate --scenario=hold_the_choke                   # watch one (baseline bot vs the scenario)
scripts/play.sh --play --scenario=retreat_wounded                      # play one yourself
godot --headless --path game -s res://sim/selftest_scenarios.gd        # the tests
```

## How a drill runs

- **Seat 0 is the side under test**; seat 1 is the scenario's opponent, which by default replays a fixed timeline
  from the file (`opponent.script`). Only seat 0 is scored.
- The scenario replaces the normal start (an HQ and four workers each). Its file sets the map, every unit and
  building on both sides, their hp, the brass each side has, and which workers start mining.
- The drill ends on the first tick when one of these is true, checked in this order: a **fail** condition
  (result `lose`), the **goal** (`win`), or the **tick limit** (`timeout`, or `win` for a survive goal). The usual
  endings (HQ destroyed, elimination, mast victory, the tick cap decided by HQ hp) are switched off.
- The result goes to `sim.scenario_result()`, the runner's summary line and the trace's `match_end` as
  `"scenario": {name, title, skill, goal, result, reason, score, tick_limit, ticks, progress, preserved}` (plus `held`
  for hold goals). `winner` is 0 for a win, 1 for a loss and 2 for a timeout; `end_reason` is `"scenario"`.
- Drills are deterministic like any match: the scenario's state is integer sim state updated inside `step()` and
  mixed into `state_hash()`. The runner writes the whole scenario into the match config, so traces and replays carry
  it and stay valid if the file is edited later. `--verify-replay` works as usual.
- A config without `"scenario"` (every normal match, v1 and v2) runs none of this code. `harness/v1_lock.py check`
  passes unchanged.

## File format (format 1)

One JSON file per scenario in `game/data/scenarios/<name>.json`; the file name is the scenario's name. A config can
also name a scenario by path, or give the whole object inline. `game/sim/scenario.gd` loads and validates it; a bad
file fails at load with a message that names each problem.

```json
{
  "format": 1,
  "name": "retreat_wounded",
  "title": "Pull back the wounded",
  "skill": "retreat a damaged unit",
  "brief": "Your Rattletrap tank is nearly dead ... Losing the tank loses the drill.",
  "ruleset": "v1",
  "tick_limit": 1400,
  "map": {"width": 28, "height": 14, "tiles": ["............................", "..."], "resources": []},
  "zones": {},
  "sides": [
    {"faction": "hackers", "brass": 0, "units": [
      {"type": "tank", "x": 10.5, "y": 6.5, "hp": 50, "tag": "wounded"},
      {"type": "infantry", "x": 6.5, "y": 4.5, "tag": "a1"}]},
    {"faction": "hackers", "brass": 0, "units": [
      {"type": "infantry", "x": 22.5, "y": 5.5, "tag": "e1"}]}
  ],
  "goal": {"type": "destroy"},
  "fail": [{"type": "protect", "tags": ["wounded"]}, {"type": "lose_all"}],
  "score": {"win": 60, "speed": 20, "preserve": 20, "progress": 40},
  "opponent": {"script": [{"tick": 60, "tool": "attack_move", "units": "all", "x": 8.5, "y": 6.5}]}
}
```

| Field | Default | Meaning |
|---|---|---|
| `format` | 1 | File format version. This build reads 1. |
| `name` | file name | Short id: the CLI's `--scenario=` value and the trace's `scenario.name`. |
| `title`, `skill` | name, "" | Shown in the game and in harness tables; `skill` names the one thing tested. |
| `brief` | "" | What the side under test is told: the situation and what a good player would do. Goes into the LLM prompt and the in-game card. |
| `ruleset` | `"v1"` | `"v1"` or `"v2"` (docs/spec-v2.md): unit and building types, stats and rules. |
| `rules` | none | Overrides on the ruleset's `rules.json` (as the match config's `rules`; the config's own values win). |
| `tick_limit` | 1200 | The drill ends at this tick at the latest (20 ticks = 1 s). 20 to 72000. |
| `map` | required | An inline map `{width, height, tiles, resources}` in the format of spec §6 (8 to 128 tiles a side; `starts` is not needed), or the name of a map in `game/data/maps/`. |
| `zones` | `{}` | Named circles `{"x", "y", "r"}` in tiles, used by hold goals and `enemy_in_zone`. |
| `sides` | required | Exactly two: side 0 is the side under test (seat 0), side 1 the opponent. |
| `goal` | `{"type": "destroy"}` | What side 0 must do. |
| `fail` | `[{"type": "lose_all"}]` | How side 0 loses before the limit (a list; a single object is accepted). |
| `score` | by goal type | Score weights, see Scoring. |
| `opponent` | `{"script": []}` | Seat 1's default controller. |

Keys starting with `_` (such as `_doc`) are ignored.

**Coordinates** are tiles, as in commands and observations. A unit's `x, y` is its centre (use `.5` to put it in the
middle of a tile); a building's `tx, ty` is its top-left tile. Units may not start on a blocked (`#`) tile.

### Sides

```json
{"faction": "hackers", "brass": 150, "start": [3, 8],
 "buildings": [{"type": "hq", "tx": 2, "ty": 7, "hp": 900, "done": true, "tag": "hq"}],
 "units": [{"type": "worker", "x": 11.5, "y": 6.5, "gather": true, "tag": "w1"},
           {"type": "tank", "x": 10.5, "y": 6.5, "hp": 50, "facing": [-1, 0], "tag": "wounded"}]}
```

- `faction`: `hackers` or `suits` (default hackers for side 0, suits for side 1). Each type must exist for that
  faction in the ruleset (in v2 the drone is Suits-only and the sensor Hackers-only).
- `brass`: starting brass (default 0).
- `buildings`: types from the ruleset (v1 `hq | barracks | factory`; v2 adds `depot | turret | lab | sensor`), with
  optional `hp` (clamped to 1..max), `done` (default true; false places an unbuilt site) and `tag`. An HQ has its
  turret, as in a match.
- `units`: v1 `worker | infantry | tank`; v2 adds `antiarmor | siege | drone`. Optional `hp`, `facing` (`[dx, dy]`),
  `tag`, and `gather: true` for a worker that starts mining the nearest brass node (it needs an HQ or depot to drop
  off at).
- `start`: the tile reported as this side's start in observations (`map.enemy_start` for the other side). Default:
  its HQ, else the centre of its units.
- A `tag` names one entity so the goal, the fail conditions and the opponent script can refer to it. Tags are unique
  across both sides. The observation's `scenario.tags` maps each living tagged entity to its id.

Ids follow file order: side 0's buildings then units, then side 1's, then the map's resources.

### Goals

| `goal.type` | Won when | Fields |
|---|---|---|
| `destroy` | every target is dead | `tags`: side-1 targets (default: every side-1 unit present at the start; buildings only when tagged) |
| `survive` | the tick limit is reached | none: a survive drill always runs to the limit |
| `hold` | side 0 has held the zone for `ticks` ticks in total | `zone`, `ticks`. A tick counts when at least one side-0 army unit (not a worker) is inside and no side-1 unit is |
| `gather` | side 0 has gathered `brass` since the start | `brass`: delivered brass, counted like `resources_gathered` |
| `steps` | the last step is complete | `steps` in the spec, Depth only. See [First shift](first-shift.md). |

### Guided matches

A guided match uses the same fail checks, action log, trace and replay as a drill. It lives in `game/data/shifts/` and stays out of the drill baselines. Seat 0 gets `scenario.step` with the current step, counts, clock, help and waves. The result carries that block as `shift`. The screen reads the words from the saved spec. Only the match state decides when to advance.

Each step has a unique `id`, a list of conditions in `need`, and a deadline in `end` (ticks since entry). All conditions must hold after `min` ticks, or the deadline advances the step. The conditions are brass delivered (`gathered`), units standing (`have`), finished buildings (`built`), an army in a zone (`in_zone`), attackers dead or withdrawn (`gone`) and elapsed ticks (`wait`).

Entry effects in `do` and help in `late.do` run once, the latter after `late.ticks`. They can send or withdraw a named wave, start idle miners, finish a shop, recruit reinforcements, strain a building or burst its boiler. State changes happen inside the simulation. The HUD points to a position while the player gives the orders.

[Last Ferry](last-ferry.md) also uses `during` for effects at a positive `tick` relative to entry. Its `lit` condition tests the center of a zone against the team's light. A `cut` removes lamps in a zone and the usual light chain decides what goes dark. A `raise` with a zone considers only sites in that neighborhood. Other goals and the original shifts without these fields take their existing paths.

### Fail conditions

| `fail[].type` | Side 0 loses when | Fields |
|---|---|---|
| `lose_all` | it has no units left (of `unit_types`, if given) | `unit_types` (optional list, e.g. `["worker"]`) |
| `protect` | any tagged side-0 entity dies | `tags` |
| `enemy_in_zone` | any side-1 unit is inside the zone | `zone` |

Fail conditions are checked before the goal, so a tick on which both happen is a loss.

### Scoring

Each run gets a score from 0 to 100 for side 0, from integer arithmetic on sim state:

- **win**: `win + speed × (ticks left of the limit ÷ limit) + preserve × (side 0's unit value kept)`. Unit value is
  the sum of cost × hp ÷ max hp over side 0's units, compared with the start. A quick win that keeps the army scores
  near 100.
- **lose or timeout**: `progress × goal progress`, where progress is the share of the targets' starting hp destroyed
  (destroy), of the limit survived (survive), of the hold ticks held (hold) or of the brass gathered (gather).

Default weights: `{"win": 60, "speed": 20, "preserve": 20, "progress": 40}`, except survive
`{"win": 60, "speed": 0, "preserve": 40, "progress": 40}`. A file's `score` object overrides any of them. Every win
scores at least `win`, and every loss or timeout at most `progress`, so with the defaults any win scores more than any
non-win.

### The opponent

Seat 1 runs the `scenario` controller with policy `script`, which plays `opponent.script`: a list of commands, each
issued once at its `tick` (or the first decision after it). An entry is a §5 command plus `tick`; `units` may be
`"all"`, `"army"` (all but workers) or a list of tags or ids, and `target` may be a tag. Commands whose units or
target are dead are skipped. The script runs at zero think cost, so it lands on the same ticks in every run.

`opponent.controller` replaces the script with any controller config, for example
`{"type": "scripted", "level": "hard"}`. The harness's `--p1` does the same for one run.

## Controllers for drills

`{"type": "scenario", "policy": ...}`, shorthand `scenario:<policy>` (game/ai/scenario_bot.gd):

- `script`: plays a timeline (seat 1's default, above).
- `naive`: a baseline with no tactics. Idle army units attack-move at the goal (the visible destroy targets, the zone
  to hold or defend, else the enemy); idle workers mine. It never focuses fire, pulls a unit back or repositions.
- `idle`: issues nothing (units still return fire). The floor that any bot should beat.

Any other controller works in seat 0: `scripted` (the full-match bot), `llm`, `remote_api`, `human`. An LLM seat gets
a `SCENARIO` block at the top of its user message, where the ORDERS block goes (docs/orders.md): the title, brief,
goal, fail conditions, ticks left with progress, and every own and visible enemy unit with its hp. The system prompt
does not change, and a normal match's prompts are byte-identical to before. The observation's `scenario` object
carries the same facts for any controller:

```json
"scenario": {"name": "retreat_wounded", "title": "...", "role": "player", "skill": "...", "brief": "...",
  "goal": "Destroy every enemy unit: infantry 7 'e1', ...", "goal_type": "destroy",
  "fail": ["You lose if any of these dies: tank 1 'wounded'.", "You lose if all your units die.", "If the tick limit (1400) is reached first, the drill ends as a timeout."],
  "zones": {}, "tags": {"wounded": 1, "a1": 2, "e1": 7}, "targets": [7, 8, 9, 10], "protect": [1],
  "tick_limit": 1400, "ticks_left": 1340, "status": {"progress": 0}}
```

Seat 1 gets only `name`, `title`, `role: "opponent"`, `tags`, `tick_limit` and `ticks_left`. Hold drills add `hold`
(the zone) and `status.held`/`status.need`; gather drills `status.gathered`/`status.need`; drills with
`enemy_in_zone` list those zones in `defend`.

## Running drills

### Harness

`harness/scenarios.py` runs one bot on one, some or all drills over a list of seeds, one headless Godot process per
run, and reports per-scenario results:

```sh
python3 harness/scenarios.py --p0 scripted:hard --scenarios focus_fire,retreat_wounded --seeds 1-20 --verify
python3 harness/scenarios.py --p0 '{"type":"llm","backend":"llama_server","model":"m","base_url":"http://127.0.0.1:8080","prompt":"rules"}' --seeds 1-5
python3 harness/scenarios.py --compare traces/scenarios/scenario-naive/results.json traces/scenarios/scripted-hard/results.json
```

- `--p0`: the bot under test, as a CLI shorthand (`scripted[:level]`, `scenario:<policy>`, `llm:<backend>:<model>`,
  `profile:<name>` for a bot profile, [profiles.md](profiles.md)) or a JSON controller. `--p1` replaces the
  scenario's opponent. A profile's strategy prompt reaches the model as its ORDERS block, after the SCENARIO block.
- Output in `traces/scenarios/<label>/` (or `--out`): a trace and a replay per run, a log per run, `results.json`
  (per scenario: every run, win/lose/timeout counts, mean score, mean ticks, win rate; plus the mean over scenarios)
  and a table on stdout. `--compare` puts several `results.json` side by side.
- `--verify` re-runs every replay and checks its final hash. LLM seats run one game at a time unless `--parallel`
  says otherwise; `--time-mode`/`--fixed-latency` choose how think time is charged, as in `run_batch.py`.
- `remote_api` seats cost money: run them only when asked to.

The traces are ordinary traces (`validate_traces.py` accepts them, and `halo_export.py` can export them) with the
scenario inlined in `match_start.config` and its result in `match_end.scenario`.

### CLI

`--scenario=<name|path>` on `cli_main.gd` runs one drill headless and prints the usual summary line with
`"scenario"` added. `--p0` defaults to `scenario:naive`; seat 1 is the scenario's opponent unless `--p1` is given.
`--seed`, `--time-mode`, `--trace` and `--replay-out` work as for matches; the default trace and replay are
`traces/scenario_<name>.jsonl` and `recordings/scenario_<name>.replay.json`.

### In the game

`scripts/play.sh --spectate --scenario=<name>` watches the naive baseline play the drill (`--p0=<shorthand>`, e.g.
`--p0=profile:<name>`, seats another bot); `--play --scenario=<name>` puts you in seat 0. The camera frames the whole map, a card shows the brief, goal and fail conditions (F1 shows it
again), the strip at the top left shows the clock and progress, zones are drawn as rings on the ground (red for
zones to keep enemies out of) and protected units are marked. The end panel shows the result, the reason and the
score.

## The shipped drills

| Scenario | Skill | Setup | Goal / fail | Limit |
|---|---|---|---|---|
| `focus_fire` | focus fire | 8 Cutouts in a line against 4 Suits Enforcers (105 hp, 1 armor; one at 60 hp), which charge at tick 40 | destroy all / lose all | 1200 |
| `retreat_wounded` | retreat a damaged unit | a tank at 50/220 hp in front of 5 Cutouts; 4 enemy Cutouts attack at tick 60 | destroy all / the tank dies, or lose all | 1400 |
| `hold_the_choke` | defend a choke | a wall with a 2-tile corridor; 4 Cutouts each side; the enemy marches west through it at tick 100 | destroy all / any enemy within 9 tiles of (2, 9), or lose all | 1600 |
| `mining_under_raid` | mining vs raid trade-off | an HQ, 6 Tinkers mining, 2 Cutouts; 3 enemy Cutouts sweep the mining field from tick 200 and push on to the HQ at tick 450 | gather 300 brass / every Tinker dies | 2400 |

All four are ruleset v1. `focus_fire` is Hackers against Suits; the others are Hackers against Hackers.

### Baselines

Wins out of 30 runs (seeds 1-30) and mean score, all through the match runner, as the harness plays them. `idle`,
`naive` and `scripted` (the full-match bot at normal) are seat-0 controllers; `harness/scenarios.py` gives the same
numbers for the same seeds. `ref` is a tactic written out by hand for each drill: focus the weakest enemy in reach;
pull the tank back first, then focus; stand in an arc at the corridor mouth and focus what comes out; pull Tinkers
and Cutouts behind the HQ when the raid shows up, fight it when it comes for the HQ, then mine again. It lives in
`ref_policy` in `game/sim/selftest_scenarios.gd`, whose test fails if it stops winning, and it was run deciding every
0.25 s, 1 s and 2 s (5, 20 and 40 ticks), since an LLM at real latency decides about every 1-3 s.
`godot --headless --path game -s res://ai/dev/scenario_calibrate.gd -- --scenario=<name> --seeds=30 [--every=40]`
reproduces a row.

| Scenario | idle | naive | scripted | ref, 0.25 s | ref, 1 s | ref, 2 s |
|---|---|---|---|---|---|---|
| `focus_fire` | 3/30, 36.2 | 2/30, 35.9 | 3/30, 36.2 | 30/30, 79.4 | 30/30, 77.0 | 28/30, 73.5 |
| `retreat_wounded` | 0/30, 8.3 | 0/30, 19.8 | 0/30, 8.3 | 30/30, 88.6 | 30/30, 87.9 | 30/30, 87.9 |
| `hold_the_choke` | 0/30, 0.0 | 0/30, 0.0 | 0/30, 0.0 | 30/30, 78.6 | 30/30, 81.8 | 30/30, 81.2 |
| `mining_under_raid` | 0/30, 15.5 | 0/30, 14.1 | 5/30, 28.1 | 30/30, 77.4 | 24/30, 61.1 | 30/30, 75.2 |

What the numbers show:

- None of the baselines has the skills, and none passes a drill more than now and then. The full-match scripted bot
  plays these like idle: with no brass and no buildings, its opening has nothing to do.
- In `focus_fire`, a Cutout's shot does 5 to an Enforcer, so killing one takes about 21 shots. Spread over all four,
  the Enforcers outlast the Cutouts; concentrated, one dies every couple of seconds and their damage falls with each.
  The drill was tuned so that a 2 s decision cadence still wins: an earlier all-Cutout version could be won only by
  retargeting within half a second, which tests reaction time rather than focus fire.
- In `mining_under_raid`, a Cutout can shoot the HQ from just outside its turret's reach (5 tiles from the edge of a
  4×4 HQ against 6.5 tiles from its centre). If both defending Cutouts die, a single raider can then sit by the brass
  nodes shooting the HQ and the drill runs out of time; the six `ref` timeouts at 1 s are that. Keeping the Cutouts
  out of a 2-against-3 fight in the open is part of the drill.

## Writing a new drill

1. Copy a shipped file, keep it small (a map under about 40×20 and a dozen units), and balance the sides
   so that only the skill decides the result.
2. Write the `brief` as a coach would: the situation, the threat and its timing, and what to do.
3. Check that it loads: `godot --headless --path game -s res://runner/cli_main.gd -- --scenario=<name> --p0=scenario:idle`.
4. Write the tactic it tests as a `ref_policy` entry in `game/sim/selftest_scenarios.gd` and calibrate with
   `res://ai/dev/scenario_calibrate.gd` (or `--file=/abs/draft.json` for a draft): idle, naive and scripted should
   rarely win, and the tactic should win nearly always, also at `--every=20` and `--every=40`. A drill that nothing
   can win, that idling wins, or that only instant reactions win does not test its skill.
5. Add it to `SHIPPED` in the same file and to the tables above.
