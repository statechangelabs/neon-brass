# The Breakers

The third side ([factions.md](factions.md)), faction id `breakers`, ruleset v2 only. They live off wrecks and have no
depot: their drop-off is a unit that rolls. Their units, buildings and doctrines stand beside the others' in
`units.json`, `buildings.json` and `tech.json`; what only a match with them has is in `game/data/v2/breakers.json`. A
match without them is bit for bit what it was.

```sh
scripts/play.sh --spectate --f0=breakers
godot --headless --path game -s res://runner/cli_main.gd -- --match=default --ruleset=v2 --f0=breakers --p0=scripted:hard --p1=scripted:hard
```

## Rules

- **Wrecks.** Every unit and building that dies, whoever owned it, leaves a wreck for 60 seconds where it stood: 40 % of a
  unit's cost, 30 % of a building's. An airship's lies where it crashes. It blocks nobody.
- **Only the Breakers' workers can use one,** with the same `gather` command. Three cut at one wreck, a load takes 2.2
  seconds instead of 7 at a brass node. When a wreck is used up they go for the next one in sight, else back to digging.
- **Crawler** (`crawler`, trained at the headquarters and the factory, at most 4): workers unload into the nearest
  drop-off, it gives 10 population, and turrets and bastions may stand near it as near a headquarters. It is slow and has
  no gun.
- **Close combat:** the Cutter's torch reaches 2 tiles, the Can Opener's shears 1.8, the Crusher's jaws 2.2. A touch of the
  torch sets an airship alight.
- **Magpie** (`raider`): a hit on a loaded worker takes its load.
- **Doctrines:** `strip_crews`, a load from a wreck is worth half as much again; `patchwork`, units within 5 tiles of a
  Crawler mend 2 strength a second.

## For code that reads a match

| Where | What |
|---|---|
| `observe()` | A match with them always has the `seats` block, also with two seats: it tells the enemy's faction. Their own observation has `wrecks`: id, `of` (what it was), place, `amount`, `gone_in` (ticks). Crawlers stand under `own.units` and `bases` |
| `view()` | a wreck is a `resource` of type `wreck` with `of`, `facing`, `amount` |
| events | `grab` with the brass taken in `damage` |
| tools | `breakers` in `AiTools.EXTRAS`, exported as `tools_v2_breakers.json` |

The rules a model reads come from the same files (`AiGameRules.breakers_reference`).

## Bots

`scripted_bot_v2.gd`, section "Breakers": it sends a Crawler where the others would build a depot, lets one follow the
attacking army, brings it home when an army comes for it, and sends up to half of its workers to wrecks that are worth the
walk and not under fire.
