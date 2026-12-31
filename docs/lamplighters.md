# The Lamplighters

The fourth side ([factions.md](factions.md)), faction id `lamplighters`, ruleset v2 only. They are strong inside their own
light and weak outside it, and they carry the light forward from lamp to lamp. Their units, buildings and doctrines stand
beside the others' in `units.json`, `buildings.json` and `tech.json`; what only a match with them has is in
`game/data/v2/lamplighters.json`. A match without them is bit for bit what it was.

```sh
scripts/play.sh --play --f0=lamplighters
godot --headless --path game -s res://runner/cli_main.gd -- --match=default --ruleset=v2 --f0=lamplighters --p0=scripted:hard --p1=scripted:hard
```

In the first look they wear the Suits' models; in the new look they have their own ([new-look.md](new-look.md)). How their
numbers were found: [factions.md](factions.md), "What was changed, and why".

## Rules

- **The chain.** A `lamp` (27 brass, 4 seconds, 1x1, at most 16) may stand within 6 tiles of the Gasworks, a Gasholder or
  another lamp, measured from centre to centre. It burns while the chain behind it reaches a finished Gasworks or Gasholder.
  Cut one in the middle, and within a quarter of a second everything beyond it is dark and sees one tile.
- **The light** reaches 7 tiles from the Gasworks, 5.5 from a Gasholder, 3.5 from a lamp, 5 from a Floodlight and 3 from a
  Moth. The last two take it with them. An ally's light counts as one's own.
- **Inside it** their units do 15 % more damage and mend 1 strength a second. **Outside** they do 25 % less. Buildings do
  the same damage everywhere.
- **Nothing hides in it:** wiretaps standing in the light are found.
- **Flare Mortar** (`siege`): where its shell lands the ground is lit for 10 seconds, 2.5 tiles around. That is light like any
  other, it shows what is there, and enemies on it burn for 2 strength a second, whatever their plates.
- **Searchlight** (`turret`): finds airships from 12 tiles, long before it can shoot at them.
- **Doctrines:** `long_chain`, lamps may stand 8 tiles apart and light one tile more; `limelight`, 30 % instead of 15 % more
  damage in the light, and twice the mending.
- They have no refinery, no sensor and no airship.

## For code that reads a match

| Where | What |
|---|---|
| `observe()` | for them: `light` (`reach` in tiles, `lamps`, the ids of the `dark` ones), `in_light` on each of their units; for everybody: `lit` on a lamp |
| `available.build_spots` | `1x1`: places for the next lamp, from the newest link that burns |
| `view()` | `lit` on a lamp |
| tools | `lamplighters` in `AiTools.EXTRAS`, exported as `tools_v2_lamplighters.json`: `build` takes `lamp`, `research` the two doctrines |
| events | `lamp` with `on`, when one goes out or burns again; `flare` with `radius` and `ticks` |

## On the screen

![The chain of light, and the same chain with its middle lamp gone](screens/lamplighters/chain.jpg)

A worker puts up a lamp with `N`; the rings start from links that burn. Everything that gives light has a warm disc on the
ground with an edge (`EntityVisual._build_light`), for both sides to read; it goes out with the lamp, and the owner is told.

## Bot

`scripted_bot_v2.gd`, section "Lamplighters". It puts up one lamp at a time toward the enemy, closes a gap first, crosses the
middle of the map only when its army can come along, and stops 11 tiles before the enemy's start. Its army gathers at the
lamp furthest forward in its own half (`stage_lamp`), and an enemy who passes a lamp out there does not call it home (`lamp_alarm`).

## Checks

`godot --headless --path game -s res://sim/selftest_v2.gd` has a section "Lamplighters", `res://ui/dev/new_sides_check.gd` a part
that plays them with clicks and keys. The AI tests have `test_lamplighters.gd`.

The rules a model reads are written from the same file (`AiGameRules.lamplighters_reference`).
