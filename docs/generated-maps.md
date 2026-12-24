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

## What "fair" is taken to mean

A map is fair when two equal players win equally often from either side of it. That cannot be read off a map, so the maker reads numbers that should decide it, compares them between the sides, and throws a map away when they are too far apart. On a mirrored map these numbers are equal by themselves; here each side has its own, and what one lacks in one place it may have in another, within limits.

All walks are real ones, on foot, round houses and over bridges, measured the way the simulation's units walk. (`game/sim/selftest_maps.gd` sends infantry and tanks: they took at most 3.6 tiles longer or shorter than the number says, on walks of 12 to 35 tiles.)

| Number, per seat | What it says | Worth, in tiles of walking |
|---|---|---|
| `natural`, `thirds`, `centre`, `remotes` | the walk from the headquarters to each of its own brass fields | 1, 0.7 and 0.2 per tile; remotes 0 |
| `risk` | the nearest enemy's walk to the same fields: how exposed they are | 0.15 per tile, natural and thirds |
| `gates` | how wide home and natural are open together: the sum of their gates, or without walls the free tiles on the narrowest line round both. More than 24 counts as 24, since nobody holds such a line | 0.6 per tile |
| `land` | the share of the open ground it reaches before any other seat | 0.1 per percent |
| `mast_lead` | for every mast the nearest enemy's walk less its own | 0.3 per tile, on average |
| `foes`, `ally` | the walks to the other headquarters | not weighed; the maker keeps them within 12 % of each other |
| `open` | how much of the ground round each third is free | not weighed |

The mining itself needs no number: every home is one of eight turns of the same plan, and every other field one of two plans with the same walk, so workers earn the same everywhere (the self-test lets every seat of three maps gather for two minutes: within 4 %).

The column on the right adds the numbers up to one `score`. Between allies the mean counts, and with three or four sides the best and the worst are compared. A map is thrown away when two sides differ by more than 3 tiles in the score, or by more than `LIMITS` in one number alone: 3 tiles to the natural or on average to the thirds, 6 to the centre field, 3 tiles of gates, 18 % of the land. So no single way of playing should find a great advantage on one side, even if the weights are wrong for it.

