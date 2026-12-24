# Maps made from a seed

Every match can have ground nobody has played on: `"map": "new"`. People have something to discover, and a model has to think where on a known map it could recite. No side of such a map is the mirror image of another, and the sides are still meant to be equally good. This page says what "equally good" is taken to be, how that is tested, how a map is made, and what a match records.

Code: `game/sim/mapgen.gd` (the maker, the numbers), `game/ui/map_card.gd` and `map_picture.gd` (match setup), `harness/map_fairness.py` (the test of the measure), `game/data/maps/check_maps.py` (checks a map by its own reading of the rules). The map format is in [maps.md](maps.md). Depth (v2) only.

## Ask for one

| In a match config or `--map=` | What you get |
|---|---|
| `new` | a map of its own for every match, made from the match's seed |
| `new-large`, `new-canals`, `new-small-basin` | the same, of this size or kind |
| `new-canals-5531` | this map seed, whatever the match's seed |
| `gen2-2-medium-canals-5531` | exactly this map: version of the maker, seats (`2`, `3`, `4`, `2v2`), size, kind, map seed |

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

| Number, per seat | What it says | Two sides may differ by |
|---|---|---|
| `natural` | the walk from the headquarters to the natural | 1.5 tiles |
| `thirds` | the walks to its thirds: the nearest one, and all on average | 1 and 2 tiles |
| `centre` | the walk to its rich field near the middle | 4 tiles |
| `risk` | the nearest enemy's walk to the natural, and to the thirds on average: how exposed they are | 12 and 4 tiles |
| `gates` | how wide home and natural are open together: the sum of their gates, or without walls the free tiles on the narrowest line round both. More than 24 counts as 24, since nobody holds such a line | 2 tiles |
| `land` | the share of the open ground it reaches before any other seat | 14 % |
| `mast_lead` | for every mast the nearest enemy's walk less its own, on average | 3 tiles |
| `foes`, `ally` | the walks to the other headquarters | 12 % |
| `remotes`, `open` | the walk to far fields; how much of the ground round each third is free | not compared |

Allies count as their mean. Between three or four sides alone the best and the worst are compared, and the limits are half as wide again. A map that breaks one limit is thrown away.

The mining itself needs no number: every home is one of eight turns of the same plan, and every other field one of two plans with the same walk, so workers earn the same everywhere (the self-test lets every seat of three maps gather for two minutes: within 4 %).

Every number has to be close **by itself**. Version 1 of the maker added them up with weights, so that a wide gate could make up for a near field. Those weights failed their test (next section), and nobody has better ones yet. Until then nothing is traded for anything.

## Does the measure predict who wins?

**The first one does not.** It added the numbers up, with weights that were a guess, written down before the first match (`GUESS` in `harness/map_fairness.py`, 2026-12-23). To test it, 90 small maps were made without any regard for fairness, and the 20 that the measure called most uneven, by 6 to 15 tiles, were played from both sides: 40 matches of two equal scripted bots, both factions, four ways of playing, up to 15 game minutes.

| | |
|---|---|
| Matches decided | 32 of 40 |
| Won by the side the measure favours | 14 of 32 (44 %; a coin gives 50 %) |
| Maps with both matches decided on which the same start won both | 14 of 15 (by luck 1 in 2,000) |
| of those, the favoured start | 6 |
| Favoured side had more brass after six minutes | 23 of 40 |

So the ground decides a great deal, and the measure does not see to whose good. What the same 40 matches still tell:

- **They were decided in fights, not by brass.** After five and six minutes the later winner was ahead in brass gathered in 20 and 18 of 32 matches, hardly more than half; 16 of the 32 were over before minute nine. The measure weighs mostly the walk to brass.
- **One number stands out, and it is not to be trusted yet**: on 11 of 13 maps the winner had the shorter walk to its *nearest* third (rank correlation 0.60 over 20 maps). It is the best of 25 numbers that were tried, and the best of 25 looks this good by luck in 13 % of cases. It also named the winner in 10 of 10 rush matches, in which nobody ever takes a third, so it must stand for something else.
- Width and number of gates, room to build, distance of the masts, the land, and the place where the bot gathers its army on the way of the enemy do not tell winners from losers on these maps (0.3 or less).

**The bias.** Homes whose back corner lies at the lower right had 10 % less brass than their opponents by the fifth minute, those at the upper left 5 % more, no matter which seat played there. That is not the ground. `game/sim/dev/turned.gd` plays one map turned and mirrored in all eight ways, which must come out the same each time.

<!-- BIAS -->

Until this is settled, a made map is *even by construction* (each side's fields, enemies and masts are about equally far, number by number) and not *shown to be fair*.

**The new measure, and how it can fail** (written down on 2026-12-23, before any further match). A map is called fair when every number in the table above is within its limit; no weights. If that is true, a start that won one match wins the other one on about half of the maps, against 14 of 15 on the uneven ones. The test is 20 maps that the maker lets through, by the first 20 seeds from 4000 on and not picked by hand, played in exactly the same way: 40 matches. If the same start wins both on 12 or more of 15 maps, the new measure has failed too, since luck alone does that in 1 of 57 cases; on 10 or fewer it stands for now; between the two the test says nothing. It waits for the project owner's word. Which numbers matter is a question for later, and needs maps at random and many more matches, about 60 maps and 240 matches.

**What such a match can show, and what not.** Both sides are played by the same scripted bot, with the same faction and the same plan, once from each side, so what is left between them is the ground. That makes a small advantage visible: two equal machines repeat it every time, where two people would not. But the bot has fixed habits. It attacks along the shortest way, seldom uses a gate to hold a larger army, never sets an ambush on a bridge, and takes brass in a fixed order. A number that only matters to a player who does these things (how open a third is, how wide a gate) may look worthless here and still decide between people or models. So the matches can show that the measure is wrong; they cannot show that it is complete.

**Not tested:** maps for three and four seats and for teams. There the same numbers are compared, with the walks between the homes kept even, but no match has been counted. Nor has it been shown that a map which passes the limits is fair, only whether maps that fail them badly are not.

## How a map is made

`MapGen.make({seed, seats, teams, size, character})`, integers only, with its own random numbers (xorshift32), no clock and no files:

1. **Homes.** Places on a ring, evenly spread and then pushed, drawn again until everybody is about as far from the others. Each home gets its yard, the natural beside it, and gates. On large maps the ring lies further in, with land behind the homes.
2. **The large thing** of the map's kind.
3. **Streets and houses.** The ground is cut in two by a street, the halves again, until plots are left; a plot is built up or stays a square, more or less often by the kind of district.
4. **Brass fields**, picked together for all seats: of all places where one fits, a set that is about as far from each home and from each home's enemies. Then the masts the same way, one of them nobody's.
5. **Narrow gaps are closed**, and it is checked that a square of three by three tiles, the room an army needs, can go from everywhere to everywhere.
6. **The numbers** are taken from the finished ground, and the map is kept or thrown away.

A thrown-away map costs only time: the next attempt goes on from the same seed. `make_maps.gd` prints how many attempts a map took and why the others went.

`check_maps.py` reads finished maps with code of its own (format, brass, reach, gates against the narrowest cut, room to build, the pathfinder's steps). `game/sim/made_maps_lock.json` holds digests of nine maps; a change to what the maker makes needs a new `MapGen.VERSION`, because a map's name stands for one map for ever.

## Sizes

<!-- SIZES -->

## What a match records

**The wish is short, the record is whole.** A config, an online match or a match file of The Circuit asks for a map by a few words or a seed. When the simulation has made it, it puts the map itself into the config, so the trace's first line and the replay hold every tile (10 to 60 KB).

Why not the seed and the maker's version alone? Then every replay ever saved would need every version of the maker to stay in the game, unchanged, and a mistake in one could never be put right. With the map inside, a replay plays without the maker. Why not the whole map in the wish as well? Because then nobody could write it down, say it, or type it in to play it again. A full name (`gen2-...`) is refused by a game with another version of the maker, with a message, and never answered with a different map.

Online, both machines make the map from the same name; the first exchange compares the state of the match at tick 0, so a difference shows before anybody moves.

## Models

A model that plays a made map is told, each turn, in its state text: the size; a plan in letters, at most 26 across, with water, headquarters and masts; the ways into its base and how wide they are; the length of the walk to every other headquarters with points on the way; and open ground near its base that nobody has looked at yet. It is not told the map's name or seed: they say nothing about the ground, and a model that had met the same seed in training could only recite by them.

**What still knows the hand-made maps by name:** the scripted bot, which reads their fields, streets and sites from the map file (`game_rules.gd` `map_data`), and any model trained on `district_two`, `canal_cross`, `long_haul` or `district_one`, whose state text begins with that name. On made maps neither helps.

**Maps kept for testing.** Map seeds 900000 to 909999 are never used in training: `run_batch.py` skips them unless a batch says `"purpose": "eval"`, whatever the match's own seed is, and `halo_export.py` drops matches played on them. The game does not offer them by itself. `python3 harness/map_sets.py list` shows the sets, `new` opens the next one. A set is spent once results on it have steered a choice; from then on a claim about new ground needs a new set.

```sh
python3 harness/profiles.py match qwen3-rusher scripted:hard --ruleset v2 --held-out --seeds 10    # 10 unseen maps, both factions, both sides
```
