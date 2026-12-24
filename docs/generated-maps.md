# Maps made from a seed

Every match can have ground nobody has played on: `"map": "new"`. People have something to discover, and a model has to think where on a known map it could recite. No side of such a map is the mirror image of another, and the sides are still meant to be equally good. This page says what "equally good" is taken to be, how that is tested, how a map is made, and what a match records.

Code: `game/sim/mapgen.gd` (the maker, the numbers), `game/ui/map_card.gd` and `map_picture.gd` (match setup), `harness/map_fairness.py` (the test of the measure), `game/data/maps/check_maps.py` (checks a map by its own reading of the rules). The map format is in [maps.md](maps.md). Depth (v2) only.

## Ask for one

| In a match config or `--map=` | What you get |
|---|---|
| `new` | a map of its own for every match, made from the match's seed |
| `new-large`, `new-canals`, `new-small-basin` | the same, of this size or kind |
| `new-canals-5531` | this map seed, whatever the match's seed |
| `gen1-2-medium-canals-5531` | exactly this map: version of the maker, seats (`2`, `3`, `4`, `2v2`), size, kind, map seed |

```sh
scripts/play.sh --play --map=new-basin
godot --headless --path game -s res://runner/cli_main.gd -- --match=default --ruleset=v2 --map=new --seed=7
python3 harness/profiles.py match qwen3-rusher scripted:hard --ruleset v2 --map new --seeds 5    # both factions, both sides
godot --headless --path game -s res://sim/dev/make_maps.gd -- --seeds=1..12 --pictures=/tmp/maps.png
```

In match setup the first map in the list is a new one, with its picture: a size, a kind of ground, a seed, and "Another".

**Kinds.** Each map has one large thing that decides how it is played.

| Kind | What it is |
|---|---|
| `square` | a great open square with a landmark in the middle, narrow streets round it |
| `railway` | a rail yard right across the map: long lanes between trains, and few crossings that do not lie opposite each other |
| `harbour` | one side is water, with piers that hold rich brass and have one way out (not for four alone) |
| `avenue` | wide avenues at a slant across the grid, meeting in a round place |
| `basin` | round water in the middle: everybody goes round it, or two or three bridges lead to an island |
| `river` | a winding river between the sides, with two or three bridges |
| `canals` | a net of canals with many bridges |
| `oldtown` | small blocks, three-wide streets, some of them dead ends |
| `common` | open ground with ponds and few houses |

Homes come in four kinds, the same for all sides of one map: walled with gates (`walled`), walled with home and natural in one yard (`court`), behind water with bridges (`moat`), or with nothing round them (`open`).

## What everybody knows

Streets, houses, water, walls, masts and where the others start are known from the first second, to people, bots and models alike, as on a city plan. **Brass has to be found**: a field is shown, listed and told once somebody of the side has seen it. The scripted bot follows this rule too: on the hand-made maps it knows every field from the map file, here it sends a worker to look.

