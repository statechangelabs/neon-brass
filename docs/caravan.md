# The Caravan

The fifth side ([factions.md](factions.md)), faction id `caravan`, ruleset v2 only. Their whole base flies: every building
hangs under gas bags and can lift off, drift and set down again. Their units, buildings and doctrines stand beside the
others' in `units.json`, `buildings.json` and `tech.json`, the Skiff in `airships.json`; what only a match with them has is in
`game/data/v2/caravan.json`. A match without them is bit for bit what it was.

```sh
scripts/play.sh --spectate --f0=caravan
godot --headless --path game -s res://runner/cli_main.gd -- --match=default --ruleset=v2 --f0=caravan --p0=scripted:hard --p1=scripted:hard
```

Still to come: models of their own (they wear the Suits' for now) and the balance. Numbers are a first guess. One thing is
simpler than the plan says: their workers build as everybody's do, buildings are not bought at the Flagship.

![On the ground, in the air, on fire over its ring, the crash; the other one has set down](screens/caravan/base_in_the_air.jpg)

## Rules

- **Fly** (`use_ability` with `ability: "fly"`, the building's id as `unit`, and `x`, `y`, the tile where its top-left corner
  sets down). The ground must be explored and free; its own ground counts as free. It drifts there in a straight line over
  everything, 0.9 tiles a second for the Flagship and 1.5 for a Deck Gun. Ten seconds after it set down it may lift off again.
  Sent elsewhere while it is in the air, it turns.
- **In the air it does nothing:** no training, no research, no guns, no brass taken in. What is in production waits. Workers
  who have nowhere to unload stop, and go back to work when a drop-off sets down.
- **If the place is taken** when it arrives, it sets down on the nearest free ground within 6 tiles, else it hangs there and
  tries again.
- **It burns like an airship.** In the air it is a gasbag: rifles do full damage, turrets and headquarters half, everything
  else a quarter. At half its strength it catches fire and is down within 12 seconds. **Setting it down puts the fire out.** If
  it falls, it is lost and hurts whoever stands below, its own side too.
- **Outrider** (`infantry`): fires while it drives, also under a plain move order.
- **Harpooner** (`antiarmor`): what it hits drives 40 % slower for 2.5 seconds.
- **Skiff** (`airship`, in matches with airships): the cheapest of the three.
- **Doctrines:** `tailwind`, buildings fly 60 % faster and may lift off again at once; `fireproof`, buildings in the air and
  Skiffs catch fire at a quarter of their strength instead of half.
- They have no bastion, no refinery and no sensor.

## For code that reads a match

| Where | What |
|---|---|
| `observe()` | on a building of theirs in the air: `aloft`, `lands_at` (top-left tile), `burning`; `ability: "fly"` and `ability_ready_in` on the ground |
| `view()` | `aloft`, `flying`, `facing`, `burning` |
| events | `lift` with `tx`, `ty` (the middle of where it is going), `land`; `ignite`, `death` with `fall_ticks`, `crash` as for airships |
| tools | `caravan` in `AiTools.EXTRAS`, exported as `tools_v2_caravan.json` |

The rules a model reads are written from the same files (`AiGameRules.caravan_reference`).

## On the screen

Select a building, press `J` and click where it sets down. Its bag lies on the roof on the ground and fills when it lifts off
(`EntityVisual._settle`); shot down, it falls as an airship does, over the same ring.

## Bot

`scripted_bot_v2.gd`, section "Caravan". When the field around a drop-off is nearly dug out, that building flies to the next
free field, one at a time and only when no enemy waits there. A Hold built at home for its population has no field at all, so
it flies out to one as well. Everything else it plays like the others.

## Checks

`godot --headless --path game -s res://sim/selftest_v2.gd` has a section "Caravan", the AI tests have `test_caravan.gd`, and
`res://ui/dev/new_sides_check.gd` has a part that plays them with clicks and keys.
