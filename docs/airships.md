# Airships

A v2 match whose config has `"airships": true` has one more unit, `airship`, for the Suits (the Dividend) and the Hackers
(the Moonshiner). Every number is in `game/data/v2/airships.json`. A match without the setting is bit for bit what it was:
same hashes, observations, prompts and tools.

```sh
scripts/play.sh --play --airships
godot --headless --path game -s res://runner/cli_main.gd -- --match=default --ruleset=v2 --airships --p0=scripted:hard --p1=scripted:hard
```

## Rules

- **Built** at the factory, once a lab stands. It flies in a straight line over houses, walls and units, does not capture
  masts and is not pushed aside.
- **Bombs** what is within 1.2 tiles below it, guns first, then other buildings, then units. Bombs do 250 % to
  buildings.
- **What hits it:** rifles (infantry, raiders, Gyro Drones) do full damage, turrets and headquarters half, everything
  else a quarter. Whoever hardly reaches it shoots at everything else first.
- **Fire:** at half its strength it burns. Nothing puts the fire out; what is left burns away in 12 seconds, faster under
  fire. Until then it flies and bombs on.
- **Fall:** when its strength is gone it sinks for 3.5 seconds, up to 2 tiles further in the direction it was flying, and
  crashes. Everything on the ground within 2.5 tiles is hurt, whoever owns it: full damage in the inner half, half of it
  outside. Another airship there catches fire. Losses of the other side count for the airship's owner, own losses for
  nobody.
- **`crash`** (`use_ability`, Moonshiner only): the crew lets it fall on what is right below.

## For code that reads a match

| Where | What |
|---|---|
| `observe()` | `airships: true`; units have `flying`, and `burning` once alight |
| `view()` | the same two flags |
| events | `shot` with `weapon: "bomb"`; `ignite`; `death` with `fall_ticks`, `crash_x`, `crash_y`, `facing`; `crash` with `radius` and `damage` at the tick it hits the ground |
| trace `match_start`, summary | `airships: true` |
| tools | `airships` in `AiTools.EXTRAS`, exported as `tools_v2_airships.json`: `train` takes `airship`, `use_ability` takes `crash` |

The rules a model reads are written from the same file (`AiGameRules.airships_reference`).

A new match with airships records `sides_version`: at the time limit the share of a headquarters that is left is then counted of
its real strength, also under Fortress ([sim.md](sim.md)). A recording without the mark keeps the winner it had.

## On the screen

![On fire, going down over its ring, the crash, the wreck, in the new look](screens/airships/new_look.jpg)

The same in the first look: [picture](screens/airships/fall_and_crash.jpg).

In the new look (docs/new-look.md) each side has a ship of its own, drawn by `render/foundry/airship.gd`, and the match's ticks tell it how far it has fallen. In the first look the model is a stand-in. There the fire rides with the ship (`EntityVisual.burning`): the skin chars, the ribs glow through,
smoke stays behind. While it falls the simulation no longer has it; `WorldView._sink` draws it down from its `death` event
in game time, over a ring that shows where it will hit and how far the crash reaches; it fills like a clock. The wreck lies glowing for 15 seconds
and is only a picture.

For the faction-specific armored silhouettes and the in-engine before/after comparison, see [airship lookdev](airships-lookdev.md).

By hand: the ship is the factory's third unit (`C`). A right click on a gun or a house sends it there to bomb; `J` lets a
Moonshiner fall.

```sh
godot --headless --path game -s res://ui/dev/new_sides_check.gd   # orders one, bombs, burns and falls, all by clicks and keys
```

## Bots

`scripted_bot_v2.gd`, section "Airships". The knobs `airships` (how many at a time: easy 0, normal 1, hard 2) and
`airship_at` (from when). A bot puts brass aside for one once its army stands, sends it to what is worth the way and
badly guarded, or behind its attacking army against the guns. One that burns goes for the best thing it still reaches. A
Moonshiner that will not live long is let fall on what it is over. The nearest rifles shoot at an enemy airship near the
base or the army.
