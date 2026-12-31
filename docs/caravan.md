# The Caravan

The fifth side ([factions.md](factions.md)), faction id `caravan`, ruleset v2 only. Their whole base walks: every building
can get up on its legs, go through the streets and settle again. Their units, buildings and doctrines stand beside the
others' in `units.json`, `buildings.json` and `tech.json`, the Skiff in `airships.json`; what only a match with them has is in
`game/data/v2/caravan.json`. A match without them is bit for bit what it was.

```sh
scripts/play.sh --play --f0=caravan
godot --headless --path game -s res://runner/cli_main.gd -- --match=default --ruleset=v2 --f0=caravan --p0=scripted:hard --p1=scripted:hard
```

In the first look they wear the Suits' models, on legs; in the new look they have their own ([new-look.md](new-look.md)). How
their numbers were found: [factions.md](factions.md), "What was changed, and why". Two things are simpler than the plan says:
their workers build as everybody's do, buildings are not bought at the Flagship; and the base walks, it does not fly.

## Rules

- **Walk** (`use_ability` with `ability: "walk"`, the building's id as `unit`, and `x`, `y`, the tile where its top-left corner
  settles). The ground must be explored and free, its own ground counting as free, and **a street as wide as the building
  must lead there**: the Flagship needs four tiles, most others three. It never goes through a wall or a house. The Flagship
  walks 0.9 tiles a second, a Deck Gun 1.5. Ten seconds after it settled it may get up again. Sent elsewhere on the way, it
  turns.
- **On its legs it does nothing else:** no training, no research, no guns, no brass taken in. What is in production waits.
  Workers who have nowhere to unload stop, and go back to work when a drop-off settles.
- **On its legs it is a machine and no longer a house:** it counts as armoured, so tank hunters hurt it most, and turrets
  and headquarters shoot at it as they do at units.
- **If something is built in its way** it looks for another way. If its place is taken when it arrives, it settles on the
  nearest free ground within 6 tiles, else it waits there.
- **Outrider** (`infantry`): fires while it drives, also under a plain move order.
- **Harpooner** (`antiarmor`): what it hits drives 40 % slower for 2.5 seconds.
- **Skiff** (`airship`, in matches with airships): the cheapest of the three.
- **Doctrines:** `long_strides`, buildings walk 60 % faster and may get up again at once; `iron_knees`, they take 35 % less
  damage on the road.
- They have no bastion, no refinery and no sensor.

## For code that reads a match

| Where | What |
|---|---|
| `observe()` | on a building of theirs on the road: `walking`, `settles_at` (top-left tile); `ability: "walk"` and `ability_ready_in` when it stands |
| `view()` | `walking`, `facing` |
| events | `rise` with `tx`, `ty` (the middle of where it is going), `settle` |
| tools | `caravan` in `AiTools.EXTRAS`, exported as `tools_v2_caravan.json` |

The rules a model reads are written from the same files (`AiGameRules.caravan_reference`).

## On the screen

Select a building, press `J` and click where it settles. It stands up on its legs, two to four pairs by size (`EntityVisual._walk`: a foot stands on the street while the building passes over it, then steps ahead), and they go away
under it when it settles.

## Bot

`scripted_bot_v2.gd`, section "Caravan". When the field around a drop-off is nearly dug out, that building walks to the next
free field, one at a time and only when no enemy waits there. A Hold built at home for its population has no field at all, so
it walks out to one as well. The bot checks a street wide enough for that particular building before giving the order.
It tries a nearby spot or the next field if the way is blocked. The Warlord makes the same check for shops and guns going
to the front. A base on the road cannot anchor a new turret or accept deliveries until it settles.

The bot plans from public terrain, known brass, its own buildings and building orders, and remembered enemy buildings.
An unseen obstruction can still cause a refusal. When that happens on a trip to a field, the bot leaves that destination
alone for two minutes.

## Checks

`godot --headless --path game -s res://sim/selftest_v2.gd` has a section "Caravan", the AI tests have `test_caravan.gd`, and
`res://ui/dev/new_sides_check.gd` has a part that plays them with clicks and keys.
