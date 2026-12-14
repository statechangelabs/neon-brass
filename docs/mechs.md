# Mechs built from parts (issue #60)

A mech is a unit you design: a **chassis** (frame) plus a **loadout** of parts in its slots. This document is the
design and the record of the prototype that ships behind an opt-in setting on top of ruleset v2. It covers the
chassis and slots, how parts map onto v2's armour classes and damage table, cost and build time, how mechs fit the
factions, tech and doctrines, how the rules prompt describes them within its 3,000-token budget, and how the depth
scorecard would show that they add depth.

![Hackers walkers (brass) fight Suits walkers (steel, plated) on district_two](screens/mechs_fight.jpg)

*Scripted normal vs scripted normal, seed 7, `--mechs`, tick 8232 (the command is in §1). The Hackers alternate
lance+plating and gatling+servos walkers; the Suits alternate gatling+plating+plating and lance+servos.*

![Two Exec Walkers at the Suits staging point: a lance walker with servos and a plated walker](screens/mechs_closeup.jpg)

*The same match at tick 7182: two Suits Exec Walkers holding at their staging point among Enforcers. Left: the
lance+servos walker, with the long lance's coil rings and a cyan servo piston on the leg. Right: a plated walker,
with its armour pauldron.*

## 1. The setting

- Match config `"mechs": true`, **ruleset v2 only**. The runner refuses `"mechs": true` without `"ruleset": "v2"`.
  The sim itself ignores the flag on v1 and prints a warning.
- CLI: `--ruleset=v2 --mechs` works for `runner/cli_main.gd` and `scripts/play.sh` (`--play` / `--spectate`).
  For example, two scripted bots that field mechs:

  ```sh
  scripts/play.sh --spectate --ruleset=v2 --mechs --speed=8 \
    --p0='{"type":"scripted","level":"normal","mech_loadout":[["lance","plating"],["gatling","servos"]]}' \
    --p1='{"type":"scripted","level":"normal","mech_loadout":[["gatling","plating","plating"],["lance","servos"]]}'
  ```

  `scripts/play.sh --play --ruleset=v2 --mechs` puts a human against a scripted bot.
- **Off means unchanged.** Without the key, or with `"mechs": false`:
  - the sim, its hashes, observations, events and replays are exactly plain v2;
  - so are the tool schema (`tools_v2.json`), the rules prompt (byte-identical), the scripted bots and the trace format.
  - v1 is not touched (`harness/v1_lock.py check`).
- The match start and summary record `"mechs": true` only when the setting is on. The same goes for an LLM seat's
  `prompt_meta`. Traces and datasets made with mechs can always be told apart and never mix with plain v2.

## 2. Chassis and part slots

The data is `game/data/v2/mechs.json`, read by `game/sim/mechs.gd`. The prototype has one chassis and four parts.

| | slot | what it is | brass |
|---|---|---|---|
| **mech** frame | weapon 1, system 2 | light; hp 200, armour 0, speed 2.5 t/s, vision 7.5, pop 3; trains at the factory in 16 s | 90 |
| **gatling** | weapon | rifle, 7 damage every 0.6 s, range 5 | +40 |
| **lance** | weapon | charge, 32 damage every 2.5 s, range 4.5 | +60 |
| **plating** | system | armour class becomes armoured; +1 armour; −20 % speed | +45 |
| **servos** | system | +40 % speed | +30 |

- **Loadout rule:** exactly one weapon and zero to two systems. Repeats are allowed, so 2× plating and 2× servos are
  both legal. That gives 2 × 6 = 12 designs.
- The sim stores a loadout in catalogue order, so `["plating", "lance"]` becomes `["lance", "plating"]` and every
  observation, hash and replay sees one spelling.
- Both factions share the frame's numbers in the prototype. Their names differ: the Hackers' Scrap Walker and the
  Suits' Exec Walker. The data and the prompt generator already allow per-faction frames (§5).
- A chassis is a unit type with no weapon of its own. `Mechs.stats(chassis, faction, loadout)` builds the unit's
  stats: the frame, then the weapon part's weapon fields, then each system's effects summed. The result becomes the
  unit's base (`Ent.base`). Research applies on top of it through the sim's normal `_recompute`.

## 3. Parts are v2's armour classes and damage table

There is no parallel combat system. Each part reuses a v2 mechanism:

- **A weapon part is a weapon row of `rules.damage_table`.** It carries the same fields as an armed unit's entry
  (`weapon`, `dmg`, `cooldown`, `range`, `projectile_ticks`, and optionally splash, slow and min range). The gatling
  fires `rifle`, the lance fires `charge`, so a mech hits light, armoured and structure targets exactly as the
  infantry and anti-armour of v2 do.
- **A system part is a list of tech effects plus an optional `armor_class`.** It uses the effect vocabulary of
  `tech.json` (`dmg_pct`, `armor_add`, `speed_pct`, `hp_pct`, `range_add`), applied once at spawn. Plating is the part
  that **changes the armour class**, from light to armoured. That flips which column of the damage table hits the
  mech.

Damage per hit is `dmg × table % − armour`, at least 1, before the ±25 % jitter. These are the sim's numbers; the
sim tests pin the first five:

| attacker → target | bare mech (light, armour 0) | plated mech (armoured, armour 1) | Hackers tank (armoured, armour 1) | Suits infantry (light, armour 1) |
|---|---|---|---|---|
| gatling (rifle 7, every 0.6 s) | **7** | **2** | 2 | 6 |
| lance (charge 32, every 2.5 s) | **12** | **63** | **63** | **11** |
| Hackers infantry (rifle 6) | 6 | 2 | 2 | 5 |
| Suits anti-armour (charge 28) | 11 | 55 | 55 | 10 |

So plating is a real trade-off (P1 in `docs/depth.md`), not an upgrade. Against rifles it turns 7 damage a hit into
2. Against charges it turns 12 into 63. It also costs brass and speed. The weapon choice mirrors that: the gatling
shreds light units (infantry, drones, bare mechs, siege) and barely scratches armour, while the lance does the
reverse.

## 4. Cost and build time

- **Brass:** frame plus parts, paid when the mech is queued (the normal v2 rule). Cancel refunds the whole mech.
  A pending train reserves the full cost, so a batch cannot overspend.
- **Designs range from 130 to 240 brass.** A bare gatling mech is 130, lance+plating is 195, and the dearest is
  lance with two platings (90 + 60 + 2 × 45 = 240). For comparison, a Hackers tank is 145 and a Suits tank 210.
- **Build time:** 16 s for every design in the prototype; parts add brass only. Big designs therefore cost brass
  and pop but not factory time. The data supports a per-part `train_ticks`, which the sim, the stats and the prompt
  already handle, but no prototype part uses one because of the prompt budget (§7).
- **Production stays on the normal path.** `train` goes through the factory's queue with a parallel `qparts` list
  holding each entry's loadout, the normal pop check and the normal completion. Nothing about mechs bypasses
  production, so seeded friction (#59) applies to mechs as to any unit: production variance changes a mech's train time,
  and a failed mech refunds `refund_pct` of its whole cost (frame plus parts).
- **Elimination:** a player who can only afford a bare frame is not saved by it. The check counts the cheapest whole
  mech (frame plus the cheapest weapon, 130).

## 5. Factions, tech and doctrines

- **Factions.** The prototype's frame is shared, so mechs are a symmetric option on top of asymmetric factions.
  Hackers' cheap rifles and charges and Suits' heavy, slow units meet the same walker. The natural next step is a
  frame per faction, for example a light Hackers frame with three system slots and a heavier Suits frame with more hp
  and one system slot. Each `mechs.json` chassis can already hold per-faction entries, and the prompt prints one frame
  line per faction when they differ.
- **Tech.** A chassis is an army type, so the army upgrades apply to mechs on top of their parts: Weapons +15 %
  damage, Armour +1 and Mobility +12 % speed. Logistics (workers) does not. The sim tests check that Weapons and
  Armour stack on a loadout.
- **Doctrines.**
  - Fortress (Suits) gives the army +1 armour, so it reaches mechs.
  - Overclock (Hackers) targets tanks only, so it does not reach mechs. The same goes for Swarm (infantry and
    anti-armour) and Drone Wing (drones).
  - So in the prototype, mechs lean slightly towards the Suits' defensive doctrine. The designed extension is
    doctrine-gated parts: a part with `requires_tech`, such as an Overclock "arc coil" weapon or a Fortress
    "bulwark" system. The observation's `mechs.parts` is defined as *the parts a loadout can use now*, so it can
    filter by tech without a new key.
- **Abilities.** Mechs have none in the prototype; jam stays with the Hackers tank and hijack with Cutouts. An
  ability part (a system that grants `use_ability`) is the natural later extension, and it reuses the existing tool.

## 6. Commands and observation

Humans and models share one action space (AGENTS.md), so there is one command, its validation in the sim, its UI and
its tool:

- **Command:** `train {building, unit: "mech", loadout: ["lance", "plating"], count?}`.
  - Validation in the sim gives `bad_args` with a reason for: a missing or empty loadout, an unknown part, no weapon,
    or more weapon or system parts than the slots hold (e.g. "a mech has 1 weapon slot and 2 system slots; this
    loadout has 2 weapon parts").
  - A loadout on any other unit is dropped.
- **Tool schema:** `game/ai/tools_v2_mechs.json`, generated by `res://ai/dev/export_tools.gd` and compared by a test.
  It is the v2 schema with two changes:
  - `train.unit` gains `mech`, and its description adds "A mech needs loadout: 1 weapon (gatling or lance) and up to
    2 systems (plating, servos), repeats allowed."
  - a new `loadout` argument, an array of part enums with `maxItems` 3.
  - The validator lower-cases loadouts and accepts a comma string, a JSON string, plurals and a few aliases
    (`plate` → plating).
- **Observation**, only with the setting on:
  - `"mechs": {"parts": [...]}` right after `"ruleset"`;
  - `loadout` on your own mechs, on visible enemy mechs (you see what a mech carries) and on queue entries;
  - when own units are grouped (more than 60), a mech group carries a `loadouts` tally such as
    `{"lance+plating": 3}`;
  - `available.train` lists `mech` at a finished factory.
- **State text**, the rules prompt's user message:
  - "Your mech: 3 [ids …] around (x,y); lance+plating 2, gatling 1."
  - "1 mech [ids 140] near (31,22) (gatling+servos+servos 1)".
- **Events:** `train_done` carries the loadout.
- **Renderer:** `view()` gives each mech its `loadout` and each building its `queue_loadouts`.
- **Scripted bots** may ignore mechs, and by default they do: the v2 bot never trains one. The opt-in knob
  `mech_loadout` (one loadout, a `"lance+plating"` string, or a list of loadouts used in turn) makes the bot train
  mechs in place of tanks when the match has the setting. With the setting on, it counts every mech, its own and the
  enemy's, as a tank in its army bookkeeping. Without the setting the knob does nothing: a test plays the same match
  with and without it and gets the same hash.
- **UI:** the factory's command card shows the walker's button (it trains the current design), plus **Weapon** and
  **Systems** buttons that cycle the design. The selection panel and the queue show each mech's loadout.

  ![The Boiler Garage card: Scrap Walker 160 (gatling+servos), Weapon and Systems buttons, the queue with its loadout](screens/mechs_factory_card.jpg)

  *The Hackers factory card in `--play --ruleset=v2 --mechs`, after the real-input check cycled the design to
  gatling+servos (90 + 40 + 30 = 160 brass) and queued one.*

  The model is drawn from the loadout:
  - a lance or a rotary gatling on an aiming arm;
  - plating slabs and pauldrons;
  - glowing servo pistons;
  - a leg swing that follows the real speed.

## 7. The rules prompt within its 3,000-token budget

With the setting on, the rules-only system prompt gets one section between the rules and EACH TURN. It is generated
from `mechs.json` (`AiGameRules.mechs_reference`). Facts only:

```
MECHS: factory trains mech, a light frame (hp 200, speed 2.5, vision 7.5, pop 3, cost 90, train 16 s) plus parts adding their cost:
- gatling: rifle 7 every 0.6 s, range 5 (+40); lance: charge 32 every 2.5 s, range 4.5 (+60).
- plating: armoured, +1 armour, -20% speed (+45); servos: +40% speed (+30).
```

The budget is 3,000 tokens (2,500 until #71), counted like `test_prompt_v2` as characters / 4. Gemma's tokenizer
counts more: plain v2 is about 3,100 Gemma tokens (`docs/data-v2.md`).

| prompt | plain v2 | with mechs | mechs + friction (worst level) |
|---|---|---|---|
| rules prompt (LLM seats; plan line) | 9,683 chars = 2,420 tokens | 9,986 = **2,496** | **2,568** |
| rules prompt, no plan line | 2,402 | 2,478 | 2,550 |
| full v2 prompt (JSON observation) | 2,408 | 2,484 | 2,556 |

The section costs about 76 tokens. It was written for the 2,500 budget, when v2 had 80 left, so the prototype made
three choices to fit:

- **The loadout rule lives in the `train` tool's description, not in the system prompt.** "1 weapon (gatling or
  lance) and up to 2 systems (plating, servos), repeats allowed." A model sees it in both tool modes: in the native
  tool schema and in the TOOLS list of the text-tools prompt. The section above lists only what each part does.
- **Parts add brass, not time.** Per-part train time ("+3 s" on every part) cost about 25 characters.
- **Plating has no hp bonus.** The armour-class flip is the decision that matters; "+30% hp" was 9 more characters.

What this means for the owner:

- **Mechs plus friction (#59) fit.** Friction adds its own section after MECHS. Both together measure 2,568 tokens
  at low and medium friction and 2,567 at high. They work together (a mech's train time varies, and a failed mech
  refunds `refund_pct` of its whole cost). Under the old 2,500 budget that prompt was 68 tokens over.
- **The owner raised the budget to 3,000 tokens (#71)** rather than trim plain v2 or move parts into the state. That
  leaves about 430 tokens with mechs and friction both on, so the catalogue can grow. Past that, the options are
  still **trimming plain v2's prompt**, which changes the plain v2 `system_hash` and needs the same sign-off as any v2
  prompt change, or **listing parts in the state** (for example only while the player has a factory), which costs
  tokens every turn instead of once.
- `game/ai/tests/test_mechs.gd` checks the three prompts above against the shared budget (`tests/prompt_budget.gd`),
  with mechs alone and with friction at every level, and fails if any goes over.

## 8. How the depth scorecard would show mechs add depth

`docs/depth.md` §5 defines the scorecard (`harness/depth_report.py` on a league batch). Mechs add depth only if
**the loadout is a decision whose right answer depends on the opponent**. That needs a counter-pick, and the value of
information to read it. The plan:

1. **League with mech archetypes.** Add scripted presets that differ only in `mech_loadout` (a "plated lancer",
   a "gatling skirmisher", a "fast lancer" with servos) next to the v2 presets, in matches with `"mechs": true`.
   Run the same league with mechs off as the control.
2. **Scorecard rows that must move, with mechs on versus off:**
   - `nash_support`: at least one mech archetype holds at least 5 % equilibrium weight, and the number of
     archetypes at 5 % or more does not drop. Mechs should add strategies, not replace them.
   - `best_vs_field` and `uncountered`: no mech design ends up above 65 % against the field, and no mech design
     goes uncountered. If one design beats everything, the parts are mis-priced; that is a balance failure, not
     depth.
   - `counter_pick`: the value of picking the best counter to the opponent's drawn strategy rises with mechs on.
     Plating versus rifles and the lance versus armour are counters by construction (§3).
3. **New measurements for the loadout itself:**
   - **Loadout diversity:** the entropy of the loadout mix inside the equilibrium. It should be above one design's
     worth (more than 1 bit); a single dominant design means the slots add nothing.
   - **Loadout value of information:** an adaptive bot that scouts the enemy army and picks its next loadout from
     it (gatling against light and infantry, lance against tanks and plated mechs, plating against rifle-heavy
     armies) against the best fixed loadout. The bar is +10 points, the same as the scorecard's adaptive row.
     Because enemy mechs show their loadout when seen, this is the cleanest scouting test the game can have: the
     fog-versus-omniscient gap should widen with mechs on.
4. **Cost to learn (P5):** the prompt numbers in §7, and a small-model check later: the share of legal `train mech`
   calls an untuned 2B model makes from the rules prompt alone. `validate_traces.py` already checks mech commands
   against the mechs schema.

None of this was run for the prototype. A league is a separate request, because it costs machine time. The
prototype makes it possible:
- the bot knob drives presets;
- traces record the setting;
- `validate_traces.py` reads the mechs schema;
- the run is deterministic, with hashes and replays (a replay of a mechs match verifies with `--verify-replay`).

## 9. What was built, and the checks

| Area | Files |
|---|---|
| data, sim | `game/data/v2/mechs.json`, `game/sim/mechs.gd`, `game/sim/sim.gd` (setting, `train` loadout, stats, queue, observation, view, events, hash) |
| tools, prompts | `game/ai/tools.gd` (+ `tools_v2_mechs.json`), `game/ai/game_rules.gd` (`mechs_reference`), `game/ai/prompt.gd`, `game/ai/llm_controller.gd` |
| bot | `game/ai/scripted_bot_v2.gd` (`mech_loadout` knob) |
| runner, CLI | `game/runner/match_runner.gd`, `game/runner/cli.gd`, `game/main.gd`, `game/runner/branch_runner.gd` |
| UI, render | `game/ui/game_data.gd`, `game/ui/game_screen.gd`, `game/render/entity_visual.gd`, `game/render/world_view.gd` |
| harness | `harness/tool_schema.py`, `harness/validate_traces.py` |
| tests | `game/sim/selftest_v2.gd` (mechs sections), `game/ai/tests/test_mechs.gd`, `harness/tests/test_mechs.py`, the mechs step of `game/ui/dev/v2_ui_check.gd` |

The tests cover:
- **The setting off:** no mech type; train mech refused; no observation key; v1 plus mechs ignored; `mechs: false`
  identical to no key in hash and observation; prompts byte-identical in every variant; plain v2 tool schema; the
  bot knob without the setting gives the same match hash.
- **Loadout validation:** in the tool validator and in the sim (seven invalid loadouts take no brass).
- **Cost, time, stats and research:** cost, pending reservation, cancel refund, train time, stats, research on top.
- **Observation:** own, enemy, queue and grouped.
- **Combat and replay:** damage-table matchups, elimination, determinism, JSON replay, and a hash that covers
  loadouts.
- **Prompt and state:** the prompt within budget and the state text.
- **Controller and bot:** controller plumbing; the bot trains and rotates designs.
- **Real input:** the UI flow on both factions (`--play --ruleset=v2 --mechs --v2-ui-check`).

## 10. Not in the prototype

- A mechs toggle in the in-game match setup menu; the CLI flags cover it.
- Weapon-specific sounds: mech shots use the default rifle sound, while the VFX follow the weapon (a lance fires a
  charge bolt).
- A scripted bot that picks loadouts by itself. The knob is fixed; the adaptive loadout picker belongs with the
  depth experiment in §8.
- Faction frames, doctrine-gated parts and ability parts (§5), and anything that needs more prompt budget (§7).
