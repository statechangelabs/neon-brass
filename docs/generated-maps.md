# Maps made from a seed

Every match can have ground nobody has played on: `"map": "new"`. People have something to discover, and a model has to think where on a known map it could recite. No side of such a map is the mirror image of another; between two players the homes, the brass and each side's own masts lie the same way, turned by half ([why](#series-b-two-causes-hold-and-a-third-was-hidden-2026-12-31)); streets, houses and water are each side's own. The sides are meant to be equally good, but **the proof on 400 unused maps was played and not passed** ([what came out](#the-proof-not-passed-2026-12-31)), so new maps are an experiment that one has to choose. This page says what "equally good" is taken to be, how that is tested, how a map is made, and what a match records.

Code: `game/sim/mapgen.gd` (the maker, the numbers), `game/ui/map_card.gd` and `map_picture.gd` (match setup), `harness/map_fairness.py` (the test of the measure), `game/data/maps/check_maps.py` (checks a map by its own reading of the rules). The map format is in [maps.md](maps.md). Depth (v2) only.

## Ask for one

| In a match config or `--map=` | What you get |
|---|---|
| `new` | a map of its own for every match, made from the match's seed |
| `new-large`, `new-canals`, `new-small-basin` | the same, of this size or kind |
| `new-canals-5531` | this map seed, whatever the match's seed |
| `gen6-2-medium-canals-5531` | exactly this map: version of the maker, seats (`2`, `3`, `4`, `2v2`), size, kind, map seed |

```sh
scripts/play.sh --play --map=new-basin
godot --headless --path game -s res://runner/cli_main.gd -- --match=default --ruleset=v2 --map=new --seed=7
python3 harness/profiles.py match qwen3-rusher scripted:hard --ruleset v2 --map new --seeds 5    # both factions, both sides
godot --headless --path game -s res://sim/dev/make_maps.gd -- --seeds=1..12 --pictures=/tmp/maps.png
```

In match setup "New map (experiment)" is the last in the list. It comes with its picture, a size, a kind of ground, a seed, and "Another".

**Kinds.** Each map has one large thing that decides how it is played.

| Kind | What it is |
|---|---|
| `square` | a great open square with a landmark in the middle, narrow streets round it |
| `railway` | a rail yard right across the map: long lanes between trains, and few crossings that do not lie opposite each other |
| `harbour` | one side is water, with piers that hold rich brass and have one way out |
| `avenue` | wide avenues at a slant across the grid, meeting in a round place |
| `basin` | round water in the middle: everybody goes round it, or bridges lead to an island (two or three; for three or four alone a bridge from every side) |
| `river` | a winding river between the sides, with two or three bridges (five with more than two players) |
| `canals` | a net of canals with many bridges |
| `oldtown` | small blocks, three-wide streets, some of them dead ends |
| `common` | open ground with ponds and few houses |

Homes come in four kinds, the same for all sides of one map: walled with gates (`walled`), walled with home and natural in one yard (`court`), behind water with bridges (`moat`), or with nothing round them (`open`).

## Play a fresh map twice

Set `"fresh_maps": true` in a Depth batch, or add `--fresh-maps` after its file name. Save this example as `fresh.json` and run `python3 harness/run_batch.py fresh.json --verify`.

```json
{
  "batch_id": "fresh",
  "base_config": {"ruleset": "v2"},
  "fresh_maps": true,
  "seeds": {"start": 1, "count": 50},
  "pairings": [{"name": "hard_easy", "p0": {"type": "scripted", "level": "hard"}, "p1": {"type": "scripted", "level": "easy"}}]
}
```

This plays 100 matches on 50 maps. On each map the hard bot plays Hackers and the easy bot plays Suits. They swap starts for the return match and keep their factions. The match seed changes too, since equal bots with the same seed can repeat the same fight. For a comparison across factions, add `"factions": [["hackers", "suits"], ["suits", "hackers"]]` for four matches per map.

Choose unused seeds for new ground. Training skips held-out seeds. To narrow the draw, use `"fresh_maps": "new-large"` or `"fresh_maps": "new-canals"`. Leave `starts` out. With three or four seats, give one faction per seat as usual. Each player takes every start once and in two against two the allies stay together.

In `traces/fresh/stats.json`, `by_pair` averages player 0's score (one for a win, half for a draw) on each complete map, then across maps. `plus_minus` is an approximate 95% margin across maps, unavailable with fewer than two. A missing or failed match excludes its whole map. For two seats, `same_start_won_both` counts pairs where one start won twice out of `decided_pairs`, the pairs with two winners. Playing both starts balances exposure to the ground. It does not establish that the ground is even.

## What everybody knows

Streets, houses, water, walls, masts and where the others start are known from the first second, to people, bots and models alike, as on a city plan. **Brass has to be found**: a field is shown, listed and told once somebody of the side has seen it. The scripted bot follows this rule too: on the hand-made maps it knows every field from the map file, here it sends a worker to look.

## Places

An alert can now say “Under attack at the clock tower!” or “Under attack in Tallow Row!” The name above the minimap follows the centre of the view. Point at the minimap to read another place's name. The brass rectangles mark landmarks, including in the fog.

In the Foundry look, a clock tower, a station, a crane or a gasholder stands on its own block. Districts have their own mix of buildings and signs. Look for rows of shops in the market, glass roofs in the works and fewer signs in the yards.

| [Clock tower on the avenue, seed 104](generated-maps/clock.webp) | [Station in the rail yard, seed 102](generated-maps/station.webp) |
|---|---|
| ![A clock tower with lit dials and an alert in Tarpaulin Row](generated-maps/clock.webp) | ![The glass roof and lit platforms of the station](generated-maps/station.webp) |
| [Crane by the canals, seed 105](generated-maps/crane.webp) | [Gasholder on the same map](generated-maps/gasholder.webp) |
| ![A hoist above a canal-side block](generated-maps/crane.webp) | ![Ring of lights on the gasholder beside a mast](generated-maps/gasholder.webp) |

`game/sim/places.gd` derives names from the seed and the district and landmark rectangles already in the map. Older replays with this information get the same names. The map record, simulation, bot decisions and model observations do not change. Hand-made maps keep their existing labels.

## What "fair" is taken to mean

A map is fair when two equal players win equally often from either side of it. That cannot be read off a map, so the maker reads numbers that should decide it, compares them between the sides, and throws a map away when they are too far apart. On a mirrored map these numbers are equal by themselves; here each side has its own, and what one lacks in one place it may have in another, within limits.

All walks are real ones, on foot, round houses and over bridges, measured the way the simulation's units walk. (`game/sim/selftest_maps.gd` sends infantry and tanks: they took at most 4 tiles longer or shorter than the number says, on walks of 12 to 35 tiles.)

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

The mining itself needs no number: every home is one of eight turns of the same plan, and every other field one of two plans with the same walk, so workers earn the same everywhere (the self-test lets every seat of three maps gather for two minutes: within 4 %). That holds until a depot at home reaches brass of the next field. So **between two players** (since version 5):

- Home and natural of the second start are those of the first turned by half, with walls, gates, depot site and brass.
- No other brass lies within 22 tiles of a headquarters in a straight line: a depot twelve tiles out serves ten more, wall or not.
- The middle mast is as near to both starts in a straight line too (1.5 tiles), a start's own masts are at least 3 tiles nearer to it, and the enemy's shortest way in stays as far from the workers at home (1 tile).
- Since version 6 the thirds, the rich and the far fields and a start's own masts lie from its home as the other's do, turned by half (rich fields out on
  a harbour's piers excepted). The walks to them still differ, for the streets do. Closer limits hold than in the table: `risk` 4 and 1.5
  tiles, `centre` 2, `land` 7 %, `mast_lead` 1.

Every number has to be close **by itself**. Version 1 of the maker added them up with weights, so that a wide gate could make up for a near field. Those weights failed their test (next section), and nobody has better ones yet. Until then nothing is traded for anything.

## Does the measure predict who wins?

**The first one does not.** It added the numbers up, with weights that were a guess, written down before the first match (`GUESS` in `harness/map_fairness.py`, 2026-12-23). To test it, 90 small maps were made without any regard for fairness, and the 20 that the measure called most uneven, by 6 to 15 tiles, were played by two equal scripted bots, both factions, four ways of playing, up to 15 game minutes. On 7 maps the start won that the measure favoured, on 9 the other one, on 4 neither. A coin does as well; a measure that is right three times in four would have managed at least 10 of 16 nine times in ten.

**What this run cannot say, because it was laid out wrongly.** Each map was played twice with the seats exchanged, 40 matches in all, but with the same seed. The seat number changes next to nothing, so the second match was a copy of the first: exactly alike for 2 to 15 minutes. That the same start won both on 14 of 15 maps looks like a strong effect of the ground and is none; it is one match counted twice. There are 20 observations and not 40, and whether these uneven maps are lopsided at all is **not known**. `map_matches.gd` now gives every match a seed of its own.

| Two matches on one map, same bots, same plan | exactly alike for |
|---|---|
| one seed, seats exchanged (20 maps) | 71 % of the match on average, 5 of 20 to the end |
| different seeds (one map, 4 matches) | 2 to 5 of 15 minutes, the opening; all results different |
| different seeds, and each bot starts to decide at a tick drawn from the seed (`--stagger=60`; one map, 3 matches) | not one minute |

`python3 harness/map_fairness.py copies won.jsonl` shows this for any batch. Look there first.

**Looking for a better measure in these 20 matches** led nowhere, and that is worth knowing before somebody tries again. 31 numbers were compared with who won, among them the walks to every field, width and number of gates, room to build, masts, land, where the bot gathers its army, and the free ground at the place where the armies meet halfway. The best, the walk to the nearest third, looks as good as that by luck in 13 % of cases, and it also named the winner of rush matches, in which nobody takes a third. The matches were decided in fights: after five and six minutes the later winner was ahead in brass about as often as not.

**A bias that was not the ground, found and removed.** In the same matches homes whose back corner lies at the lower right had 10 % less brass than their opponents by the fifth minute, those at the upper left 5 % more. The bot looked for places to build, for unseen ground and for a spot for its sensor in an order that starts at the map's upper left corner, or took player 2 to sit half turned from player 1. On made maps it now sees everything from its own home's corner. `game/sim/dev/turned.gd` plays one map turned and mirrored in up to eight ways: before the last of these fixes the matches parted when the first sensor was set, now every start gathers the same brass to the unit in every way (two maps, five and six ways, five minutes, two plans). `test_new_maps.gd` keeps it so. The 20 matches above were played with the bias in them.

So what differs between two starts now is the ground, and it is not nothing: on the two maps, both let through by the maker, one start had 5 and 11 % more brass after five minutes than the other.

Until the measure has passed a test, a made map is *even by construction* (each side's fields, enemies and masts are about equally far, number by number) and not *shown to be fair*.

**The new measure, and how it can fail** (written down on 2026-12-24, before any further match). A map is called fair when every number in the table above is within its limit; no weights. The test: 20 maps that the maker lets through, by the first 20 seeds from 4000 on and not picked by hand, and beside them 20 uneven ones made with `--loose` from the same seeds; every map four times, with four seeds, staggered bots and the seats taken in turn; 160 matches, about half an hour of one processor. On a fair map all four matches go to the same start in one case of eight, so on 2 or 3 of 20 maps.

- If one start wins all four on 6 or more of the 20 maps that passed, the measure has failed (luck alone does that in 3 % of cases).
- If that does not happen, and does happen on the uneven ones, the measure stands for now.
- If it happens on neither, scripted bots do not feel the ground, and such matches cannot settle the question at all.

The project owner gave the word on 2026-12-24. Written down that morning, before the first match was played:

- **Which maps.** The normal size, two players, each kind in turn; both bots with the same faction and the same plan, 15 minutes at most. The maps and the game are those of commit 2a38680. The maker makes the same maps for two since. The path search was changed after that commit (goals nobody can reach, "Sizes" below), and that changes single matches: of two played in both states, one took another course. The change treats both starts alike, so the test speaks for the ground, but it is not a test of the released game to the letter.
- **What four matches on a map can see.** If the better start won 75 % of the matches on every map, the limit of 6 would be reached in 2 of 3 such tests, at 80 % in 9 of 10, at 65 % in only 1 of 5. So a pass means "not grossly lopsided", and not "exactly even".
- **The figure beside it** is how far the win rates of the maps lie from 50 %, beyond what luck does with four matches each, with the most it can be at 95 % (`map_fairness.py groups`). That is the figure to quote.
- A match that nobody has won after 15 minutes counts for neither start, and its map cannot be won by one start alone.

**What such a match can show, and what not.** Both sides are played by the same scripted bot, with the same faction and the same plan, so what is left between them is the ground, and luck: once armies have met, the smallest difference grows. But the bot has fixed habits. It attacks along the shortest way, seldom uses a gate to hold a larger army, never sets an ambush on a bridge, and takes brass in a fixed order. A number that only matters to a player who does these things (how open a third is, how wide a gate) may look worthless here and still decide between people or models. So the matches can show that the measure is wrong; they cannot show that it is complete.

### What came out (160 matches, 2026-12-24)

**The maps are not shown to be fair, and there are signs that they are not.**

| | 20 maps the maker let through | 20 made without looking at fairness |
|---|---|---|
| One start won all four matches (limit: 6 maps) | 3 | 4 |
| Matches without a winner after 15 minutes | 17 of 80 | 19 of 80 |
| Win rates of the maps lie from 50 % by | 26 points, at most 38 | 31 points, at most 41 |
| Same faction twice on a map: the same start won both | 21 of 28 | 21 of 27 |
| One match with each faction: the same start won both | 25 of 53 | 30 of 49 |

- **By the rule written down beforehand the test settles nothing.** Neither group reached the limit, and that was the case in which "such matches cannot settle the question". So many matches without a winner made it blunter than planned.
- **Repeat wins suggested a start advantage.** This was noticed after looking at the results. With the same faction both matches went to the same start 42 times in 55, where luck gives half. Shuffling maps among those seeds gave this many pairs in less than 1 % of cases. The [follow-up on new maps](#terrain-result-2026-12-30) did not confirm the rush and timing result.
- **Which start is the better one depends on the faction.** With the other faction on the same map it was 55 of 102, which is luck. So no map has a good and a bad side as such, and one list of numbers for both factions cannot find it.
- **The maker's limits do not help against it.** The maps it let through are no better in this than the others.

**Two effects, and no cause yet** (corrected on 2026-12-29). This page said that a small lead in brass, early in the match, tips it. Whoever led in brass at minute 3 won only 61 of 109 decided games with a lead. The frequencies of repeated leads and repeated wins differed between bot plans.

| | plans that take a second field early (boom, plain) | plans that do not (timing, rush) |
|---|---|---|
| Lead in brass at minute 3, half of the matches above | 5.7 % (one in ten above 19 %) | 2.4 % |
| Same faction twice on a map: the same start led at minute 3 | 36 of 38 | 26 of 28 |
| and won both | 14 of 16 (most pairs had an undecided match) | 28 of 39 |

The home itself is not the reason: without a bot, the first workers of both starts mine the same brass in two minutes to within one load for the Hackers and two for the Suits, on all 20 maps that the maker had let through (`game/sim/dev/openings.gd --way=mine`). No single number of the map explains the winner either. The best was the width of the gates (the wider side won 60 of 91), and among 36 comparisons one like that comes up by luck in one case of three. What is being tested next is in [What gives a start its edge](#what-gives-a-start-its-edge).

**How far this goes.** Two equal scripted bots open the same way every time, so a small difference in the ground always falls the same way. People and models vary more, and for them nothing was counted. Three seats, four seats and teams were not counted either.

**What gives both sides the same chance anyway:**

- **Play in pairs.** The same map twice with changed starts, and count the two together: what one start is worth, both get once. With two different factions the map may still suit one of them better, so a comparison that has to be clean takes four matches, both factions from both starts (`harness/profiles.py` plays them so). It costs only matches, and it is the way for anything that counts.
- **Draw the starts by lot.** On a map nobody knows this is nearly the case already: the maker sets the homes down at random, and of the maps it let through start 1 won 35 matches and start 2 won 28. On the 20 others it was 20 and 41, which luck gives in 1 % of cases, so the lot is worth having where a new map is played only once. It makes the chance equal before the match, not the match itself.

So a new map is an **experiment** in the game: last in the list of match setup, never chosen by itself, never in "Pool by seed", not in quick matches, and called an experiment under its picture and beside its name during the match.

`python3 harness/map_fairness.py pairs won.jsonl` counts the pairs, `sweeps` and `groups` the first and third row.

### What gives a start its edge

Two experiments, with their rules written down before the first match (`harness/map_edge.py`, 2026-12-29). Both run on 20 new maps, seeds 4200 to 4219, with scripted bots.

1. **The search for the second field.** Brass has to be found on a made map. Both starts have equally far to walk to their second field, but it lies on another side of each home, and the bot's worker looks at the ground round its home spot by spot. So one start may find it after 40 seconds and the other after two minutes. The test turns the order in which the worker looks. If the lead in brass moves to the other start with it, the search is the reason. On half of the maps the two fields lie on the same side as each home sees it; there the order must not matter.
2. **What makes the same start win without an early second field.** Play the same matches on whole maps, without the walls and water round the homes, without the city between them, and without both. If the advantage survives all four, the positions of the homes, masts and brass, the bot and the simulation are still possible explanations.

The original counts and thresholds are in `harness/map_edge.py` at commit `3d345d7a`. There are 320 four-minute openings for the search question and 320 matches of up to 15 minutes for the terrain question. The reader also checks two ways these counts can mislead.

- The search test has four observations on the same ground, from two factions and two plans. It keeps the original count (27 of 40 on the maps with different sides) and also adds the four changes on each map to count the direction once per map. A change in the search order can affect the discovery of later fields too. Compare the absolute lead with the second field known in advance to isolate that part.
- In the terrain test, a version with more draws can lose the signal even when the ground has the same effect. Among pairs decided in both versions, count how many went from two wins for the same start to a split and how many went the other way. The one-sided paired comparison uses just those changes. Its percentages describe each comparison separately, with two factions sharing a map.

```sh
python3 harness/map_edge.py run look  --out DIR --jobs 8     # and: run parts
python3 harness/map_edge.py read look --out DIR
```

#### Search result, 2026-12-29

**The search for the second field did not pass its test.** All 320 openings completed at `3d345d7a`. On the ten maps where the fields lay along different axes, changing the search order moved the minute-four lead in the predicted direction in **24 of 40** cases. The minimum set in advance was 27. The same-side control moved in the designated direction in **19 of 40** cases. Each count covers two plans and two factions on ten maps.

| Search order | Mean absolute brass gap at minute four, 80 openings each |
|---|---:|
| Ordinary | 195 |
| Local x axis first | 196 |
| Local y axis first | 173 |
| Second field known from the start | 147 |

Knowing that field reduced the gap by 24.4% using the unrounded totals. The test for a main cause required at least half. The bot keeps its ordinary search and starting knowledge. No change to the maker follows from this result.

#### How to read the terrain test, before the matches

Each of the four versions gets 40 pairs on the same 20 seeds (320 matches in all). A pair must have two winners to count. The original signal is 26 or more same-start wins in 40 pairs, or a one-sided binomial tail at most 5% against one half for fewer decided pairs. Report the denominators and the paired changes described above. A smaller number of decided games alone cannot identify a cause.

| Result | Interpretation |
|---|---|
| No signal on whole maps | The December hint fails to replicate. The other arms cannot explain an effect missing from this sample. |
| Signal on whole maps and with only the home obstacles left | If it disappears both when home obstacles are removed and when both parts are removed, investigate the exits, approaches and bridges at home. |
| Signal on whole maps and with only the city left | If it disappears both when the city is removed and when both parts are removed, investigate the routes and meeting places between homes. |
| Signal only on whole maps | The two parts may interact. Neither alone reproduces it. |
| Signal persists with either part alone, disappears only with both removed | Both may contribute. Removing either alone is insufficient. |
| Signal survives removal of both | Examine the remaining geography, bot choices and simulation ordering. The test has not isolated an obstacle. |

When the direct paired comparison disagrees with a threshold crossing, leave the cause open. Check when the first damage occurs and which side reaches the fight first separately from who has more brass. Building height in the renderer is cosmetic. The two factions in these runs can fire across obstacles that force a detour on foot.

#### Terrain result, 2026-12-30

**The December hint failed to replicate by the rule above.** On whole maps the same start won both games in 25 of 39 decided pairs. The cutoff was 26. With independent fair pairs the chance of at least 25 repeats is 5.406%, just above 5%. All 320 matches finished at `3d345d7a` on seeds 4200 through 4219. Of these, 314 had a winner.

| Terrain | Repeat wins / decided pairs | One-sided tail | Pairs also decided on whole maps | Repeat to split | Split to repeat | Paired tail for fewer repeats |
|---|---:|---:|---:|---:|---:|---:|
| Whole | 25/39 | 5.41% | — | — | — | — |
| Home obstacles removed | 25/38 | 3.65% | 38 | 7 | 8 | 69.64% |
| City removed | 25/39 | 5.41% | 38 | 7 | 6 | 50.00% |
| Both removed | 25/39 | 5.41% | 38 | 9 | 9 | 59.27% |

The home-removal row crossed the threshold with one fewer decided pair. Its matched changes went slightly **toward** repeats. Removing both changed which start won in 36 of 77 individual games decided in both versions. In seven pairs one start won twice on the whole map and the opposite start won twice on bare ground. The identical totals hide substantial changes in both directions. Neither the walls nor the city was shown to cause a repeat advantage. The data also cannot rule out their influence on individual maps.

On whole maps start 0 won 42 of 79 decided games and seat 0 won 36. The 25 repeats split 14 to 11 between starts. The other 14 complete pairs split 5 to 9 between seats winning twice. A fixed seat advantage can actually **reduce** repeats when the seats exchange starts.

**An opening schedule shared across maps.** Reconstructing the first decision ticks with Godot 4.7.2 exposed another complication. The two seats drew (0, 19), (30, 2), (41, 36) and (23, 34) on seeds 5000 to 5003 respectively. After swapping seats, start 0 got the first decision twice in the first pair and start 1 twice in the second, on every map. On whole maps the earlier start swept 15 pairs and the later one 10. Without either set of obstacles the earlier start swept nine and the later one 16. This exploratory check gives no consistent explanation. The next test varies the timing across pairs.

**What could still be hidden?** Under the original independent-pair calculation, the exact two-sided 95% interval for the repeat rate is 47.2% to 78.8%. With independent games on a given map, a fixed win chance `p` for start 0 on that map and no seat effect, the repeat probability is `0.5 + 2 × (p − 0.5)²`. Even a 75% favourite gives only 62.5% repeats. Under that model the upper limit would allow a root-mean-square deviation of about 38 percentage points from even. This illustrates the test's limited resolution. Two factions shared each map and the schedule reused match seeds 5000 through 5003 across maps. The interval has no guarantee for arbitrary maps or bots. The label **experiment** stays.

#### Mirror and hand-made controls, fixed before play

Use **108 pairs on mirrored bare ground first**, then **108 pairs on the hand-made originals**. Each arm has 216 games. Use the three ordinary Depth pool layouts in order (`district_two`, `canal_cross`, `long_haul`), with nine pairs per layout, faction (Hackers, Suits) and plan (rush, timing). Use identical hard scripted opponents in each match, the same decision setting of 60 ticks, initial stagger below 60 ticks, the same 18,000-tick cap and swapped starts. Each arm uses 216 distinct game seeds, 24000 through 24215, matched between arms. No replacements for draws, no stopping early. These layouts are outside the final 400 pairs.

The bare copies have fully open ground. A half turn exchanges the headquarters, every brass node with its amount and yield, every 3×3 depot site and every mast. Use the made-map path with the bot's usual limited field knowledge. On the original maps use the normal map file, including the bot's ordinary field knowledge. Differences between arms can reflect both the obstacles and those code paths. This comparison cannot isolate either.

**Primary test on the mirror.** Count only pairs with two winners. Use the exact two-sided binomial test against one half at 5%. For 108 decided pairs, **65 or more** repeats point to a start or direction effect even on symmetric ground. **43 or fewer** mean the same seat wins twice unusually often. Recompute both tails for the actual denominator. Report numbered starts, seats and first decision times separately. A positive result shows that asymmetric geography is unnecessary for such an effect. It cannot by itself identify the mechanism or clear every generated map.

With all pairs decided this has 82.9% power at a repeat probability of 25/39 under independent pairs. It is the first balanced multiple of 12 reaching 80% at that size. At 96 decided pairs power falls to 74.3%. Report the exact interval and inconclusive outcomes. The hand-made arm is a separate descriptive benchmark. A signal there alone does not rescue a failed primary test. If neither result identifies an edge, leave the maker unchanged and reserve the 400 fresh pairs for the separate decision about the label.

The numbered map files and game results stay in the chosen output directory. The runner resumes by layout, round and turn. The reader checks the saved ground, both turns, all seeds, factions, plans, settings and starting ticks. It reports the earlier decision separately from seat and physical start.

```sh
python3 harness/map_edge.py run mirror --out DIR --jobs 2
python3 harness/map_edge.py run hand   --out DIR --jobs 2
python3 harness/map_edge.py read mirror --out DIR
python3 harness/map_edge.py read hand   --out DIR
```

#### Mirror result, 2026-12-30

**The bot that decided earlier won 133 of 213 games (62.4%). A longer head start brought more brass, but no steady rise in wins.** These were identical scripted opponents on three bare half-turn layouts. The timing result alone cannot establish why they won or settle the fairness of generated maps.

All 216 games finished at `3b5917d7`, one per seed from 24000 to 24215. Two draws left 106 complete pairs. The same physical start won both games in **40/106** pairs, below the pre-set cutoff of 42 or fewer. The two-sided binomial tail is 0.0148 and the exact 95% repeat interval is 28.5%–47.7%.

That means the same **seat** won twice unusually often, 66/106. It does not say that one particular seat was favoured. Seat 0 swept 36 pairs and seat 1 swept 30. Start 0 and start 1 swept 20 each. Across all 214 decided games, start 0 won 108 and seat 0 won 114. A seat is a player slot. It moves to the opposite physical start in the second game.

##### How much earlier?

One decided game had simultaneous opening decisions. In the other 213 the median gap was 16 ticks (0.8 seconds). The earlier bot's exact 95% win interval is 55.6%–69.0%. A fair independent coin gives an outcome at least this far from half about once in 2,900 trials of 213 games (two-sided p = 0.00034). This was an exploratory finding after looking at the games. The original test was on repeat wins.

| Opening gap, 20 ticks per second | Earlier bot won | Win rate | Mean brass lead at minute one |
|---|---:|---:|---:|
| 1–10 ticks | 42/69 | 60.9% | 3.7 |
| 11–20 | 32/50 | 64.0% | 7.4 |
| 21–30 | 32/42 | 76.2% | 11.5 |
| 31–59 | 27/52 | 51.9% | 18.9 |

The fitted change across all gaps was **−0.67 percentage points per ten ticks** (one-sided test for a positive linear trend, normal approximation p = 0.61). Comparing within each layout, faction and plan gave −0.50 points. The table and trend were specified after seeing the overall win count but before inspecting individual gaps. The shortest gaps alone are inconclusive. The exact 95% interval for 42/69 runs from 48.4% to 72.4%.

- First damage always came after minute one. At that minute the earlier bot won 84/139 games where it had gathered more brass and 49/74 where brass was tied. Its army cost was level in 194 games, of which it won 124. A bigger early economy does not explain this pattern by itself.
- The earlier bot won from either seat (71/108 and 62/105) and either start (67/106 and 66/107). Hackers had 66/106 and Suits 67/107. Rush had 61/108 and timing 72/105. The three bare layouts gave 46/72 on District Two, 39/71 on Canal Cross and 48/70 on Long Haul.
- A start won twice in **19/54** complete pairs where the same start acted first both times, and **21/51** where the first decision changed starts. One more complete pair had the tied opening. The low repeat count persists in both groups.

**Could timing account for December?** The old physical start with both first decisions won only 42/79 games, sweeping 15 pairs to the other start's 13. Even if the mirror rate transferred unchanged, independent games with a fixed 62.4% chance for the earlier bot would give `0.624² + 0.376² ≈ 53.1%` repeat wins when the same start acts first twice. That predicts about **21 of 39** pairs, well short of the observed 28. Varying advantages and dependence between games could change that calculation. The old schedule was a poor control. We still cannot assign all the old results to that schedule or to geography.

##### Which clock moves first?

| Where | What happens |
|---|---|
| [Map experiment](../game/sim/dev/map_matches.gd) | Only this diagnostic gave each scripted bot an opening tick drawn from 0–59. Both decide from the state before that tick's orders execute. A wait of 60 schedules the next call 61 ticks later. The opening offset persists throughout play. |
| [Ordinary matches](../game/runner/match_runner.gd) | Every AI is ready at tick 0. Scripted orders cost zero ticks. The Warlord offsets its **second** decision by seat. A model's orders pay the fixed latency in fixed mode or its response time rounded up to 50 ms ticks in fast and realtime modes. A realtime order cannot arrive before the reply. Humans act when they give input. Online orders wait for a free synchronized tick. No random opening delay from this experiment applies to any of them. |
| [Same-tick orders](../game/sim/sim.gd) | For every controller, the simulation orders commands by due tick and then submission sequence. The local runner queues simultaneous scripted decisions in seat order. A human's input or an asynchronous reply can enter the queue in a different order. Online lockstep submits in seat order. Two legal requests for the same empty site can conflict when applied. In a probe, reversing submission order reversed who got the site. |
| Inside a step | The same simulation handles all players. Entities act in id order using the other units' starting positions. Projectiles resolve after all have acted. In a probe two infantry with one hit point each killed each other on the same tick. The engine does not simply let one whole seat finish its turn first. |

These clocks can disagree. In all 52 games with gaps over 30 ticks, the **later** opener got the first scheduled call at or after tick 1800, when the rush attack or timing factory can become eligible. Eligibility does not guarantee an order. Also, the experiment seeds the stagger and the separate combat random generator with the same number. The games do not isolate the first call from later decision times or the seed. They give no direct estimate for people or language models.

#### What the hand-made games must show

After seeing the mirror total of 133 early wins in 213 games with a head start and a winner, and before seeing any hand-made results, I expect the earlier bot to win more than half on the originals, with a smaller advantage. Count one result per decided game with unequal opening ticks. A repeat of the direction needs an exact one-sided binomial tail of at most 5% against one half (119 or more wins if 213 qualify). Report the estimate whether it crosses that threshold or not. Compare matched seeds as well. The games share their opening draws with the mirror, so this checks transfer to the original maps. The primary repeat-start test above stays as written.

#### Isolate the first decision

The delay also changes every later decision tick. To test the opening alone, repeat the 216 mirror games once, keeping the same maps, seats, plans, factions and game seeds. Move **only the later bot's first decision** up to the earlier tick. Keep both second decisions on their original ticks, then continue the normal schedule. For example, first decisions at 7 and 24 become 7 and 7. The next decisions stay at 68 and 85. The already tied game on seed 24142 must keep its hash.

Compare the winner on each seed to the archived mirror, omitting the tied opening and games drawn in either run. The prediction is that the original early bot loses more wins than it gains. Use the one-sided exact sign test at 5% on games whose winner changed, and report all exclusions. For example, with 106 changes, 62 or more losses would pass. With that many changes the test has about 83% power if 62.4% of changes are losses. Fewer changes can leave this unresolved. Failure to pass leaves the first decision unproven. Passing would show an opening effect for these bots, with their later decision times fixed. Neither result alone settles map fairness.

For the matched test run `python3 harness/map_edge.py run aligned --out DIR --jobs 2`. Read it with `python3 harness/map_edge.py read aligned --out DIR --mirror MIRROR_DIR`. Use the same `--mirror` argument when reading the hand-made arm for a paired comparison.

#### Before spending the 400 fresh pairs

**Give both hard bots their first decision at tick 0.** The normal batch runner already does this. In a separate paired setup check, both decided and put in orders at ticks 0, 61 and 122 in each seating. For a new series using the diagnostic runner, omit `--stagger` or set it to zero. Keep the recorded control settings for reproducing earlier work. The special `--align-first` test above deliberately leaves the later offset in place. It is only for isolating the first decision.

Use [fresh maps in pairs](https://github.com/statechangelabs/neon-brass/pull/187) on 400 previously unused held-out medium maps. Play each map twice with starts exchanged and independent match seeds, 800 distinct seeds in all. Use identical hard opponents with the same 60-tick wait, ordinary Depth rules and a 24-minute cap. Give each combination of Hackers or Suits and plain, boom, rush or timing 50 maps. Verify both first decisions and applications at tick 0, map identity within each pair, distinct games and matching replay hashes. Report results per plan and faction. No replacement games, selection by outcome or tuning on this set.

I would recommend dropping **experiment** for this two-player setting only if all three checks pass.

1. Among pairs with two winners, the upper end of the exact two-sided 95% interval for repeat wins is below 55%. Recompute with the actual number of complete pairs. With 400 decided pairs, 199 repeats gives 54.76% and 200 gives 55.01%. A borderline result leaves the label in place.
2. Score a win as one, a draw as half and a loss as zero. Average the two scores for start 0 within each map. Require the 95% interval across the 400 map averages (mean ± 1.96 sample standard errors) to lie inside 45%–55%. Show the corresponding seat 0 interval too.
3. As a safeguard prompted by the mirror, check for excess same-seat wins too. Require the seat score interval to lie inside 45%–55% and the chance of as few or fewer start repeats under a fair coin to be at least 2.5%. That takes at least 180 start repeats if all 400 pairs are decided. A strong seat bias could mask uneven starts. Missing or invalid games leave the test unresolved.

Even a 55% repeat bound can accommodate about 16 percentage points of root-mean-square per-map advantage under the independent model. A pass would support these aggregate margins for the tested bots. It would give no assurance about every map, human or model play, or larger tables.

**How it is played was changed on 2026-12-31, before any of these maps was made or played.** The three checks and their limits stay as they
are. Series A, V and M below showed two faults:

- *Two games at the same decision wait are one game up to the first shots*, seats exchanged or not, so one fight counted twice. Now the two
  games of a pair have different waits (between 40 and 76 ticks), the same for both bots of a game.
- *Even maps would mostly have failed.* About a quarter of the pairs end without two winners. With 400 pairs, 304 are left and at most 149
  repeats allowed: maps whose starts are truly even pass check 1 in 39 % of cases. Now every map is played with all four plans, 1,600 pairs
  and 3,200 games, Hackers and Suits by turns from map to map. Even maps then pass check 1 in 93 % of cases, maps with 16 points of advantage
  still in 2 %.

The pairs of one map are not quite separate, so the upper end is also drawn by maps, and both have to lie below 55 %. The maps are seeds 905000 to 905399. They
are played once, with the maker as it then is, and only after series C or D allows it (below). They were played on 2026-12-31: [not passed](#the-proof-not-passed-2026-12-31).

```sh
GAME_JOBS=4 python3 harness/map_spread.py play P --out DIR      # once; goes on where it stopped
python3 harness/map_spread.py proof P --out DIR
```

#### Many games to a map: the rules, before the first game

Two games to a map can say how often one start wins both, and little about which map is uneven or why. The next series plays
**each map ten times**, five from each seating, so that every map has a win rate of its own (`harness/map_spread.py`). Every game has
its own seed, both bots decide from tick 0 and then every 60 ticks, the limit is 24 minutes, and nothing is staggered.

- **Series A finds.** 48 maps the maker lets through, map seeds 6000 to 6047, normal size, two players. Hackers and Suits with the plans
  plain, boom, rush and timing take the maps in turn, six maps to each. 480 games, all of them counted, no replacements.
- **How unequal the starts are** is the root mean square of a start's advantage over the 48 maps with the luck of ten games taken
  off, and its 95 % interval over maps. Even starts would show this much in some share of cases, which is printed beside it. Below 16
  points at the upper end the maps are already as even as the test of the 400 pairs can ask for (its 55 % of repeats is a
  root mean square of 16 points).
- **What goes with winning.** 32 numbers of a start, in the order in which a bot needs them: the way to its natural and thirds, where
  the army gathers and how far that is for the enemy, masts, room to build, gates, the enemy's way in. Each is compared with the win rates.
  With so many looks the best one always looks good, so the tool says how often the best of all would look as good by luck.
- **Series B tests**, on 48 maps nobody has played (6100 to 6147): at most three numbers from A, each with its sign, written down here
  before B begins. A number is confirmed when it goes with winning on B in the same direction with at most 5 % by luck, one-sided, divided
  by how many are tested. Only a confirmed number may change the maker or its measure.
- Series C (6200 to 6247) and D (6300 to 6347) are for the maker after a change. No series touches the 400 held-out maps.
- *B, C and D were laid out anew after series M and before their first game:* see "Series V and M" below.

```sh
GAME_JOBS=12 python3 harness/map_spread.py play A --out DIR     # the same command goes on where it stopped
python3 harness/map_spread.py fit A --out DIR
```

#### Series A: very uneven, and ten games that begin as one (2026-12-31)

480 games on 48 maps, 410 with a winner, 15.8 minutes on average. **A start's advantage is 32 points** root mean square beyond luck (95 %
interval 27 to 36). Start 0 and seat 0 each won 198 of 410, so it is the map and not the seat.

**No number of the start explains it.** The best of the 32 (how far the enemy walks to where the army gathers) looks this good by luck in 48 %
of cases. The brass a start gathers does not name the winner either: the ground gives one start a lead of 400 brass by minute five on
a typical map (root mean square), and that lead goes with winning at +0.01.

**The ten games of a map begin as one game.** Both bots decide at tick 0 and then every 60 ticks, so the seed changes nothing until
somebody shoots. On all 48 maps the first damage fell on the same tick in all ten games, with the seats
exchanged too. A start that comes out of that one first fight ahead is then ahead ten times. "Ten of ten" can mean a better start, or one
event counted ten times. The proof with the 400 pairs plays its two games in the same way, so it cannot tell the two apart either.

**Series V and M tell them apart** (written before their first game). They use the 48 maps of A once more, with new game seeds:

- **V**: the same side and plan on each map, ten games, each with a decision wait of its own from 40 to 76 ticks. Both bots of a game have the
  same wait, so neither is the better player. 480 games.
- **M**: every map with all eight ways of playing, two games each, the waits varied too. 768 games. What is left there is an advantage of the
  ground whatever is played on it.
- **V's advantage has its upper end below 16 points:** the maps are as even as the proof can ask for, A's 32 points were mostly copies, and
  there is no cause in the ground to look for. **Its lower end above 16:** the starts are unequal, and the cause is looked for in the games of A,
  V and M together. In between, both are said and the search goes on.
- **How much of A's advantage comes again** is the product of a map's two advantages over A's own mean square: 100 % when the same starts are
  better by as much, 0 when A only counted one game ten times.
- At most three numbers go on to series B, as before. **B, C and D are played with varied waits like V.**

```sh
GAME_JOBS=12 python3 harness/map_spread.py play V --out DIR     # DIR holds spread-A; then the same with M
python3 harness/map_spread.py again V --out DIR
python3 harness/map_spread.py fit A --with V --out DIR
```

#### Series V and M: a start suits a plan (2026-12-31)

480 and 768 games on the 48 maps of A, 51 and 134 of them without a winner.

**With the same side and plan the starts really are unequal, by less than A said.** V finds 22 points (95 % interval 15.7 to 27) where A found 32. About
half of A's advantage came again (48 %, 30 to 67), and the better start of A was the better one again on 32 of 38 maps. V's lower end is
just under the 16 of the rule, so the rule's answer is: both are said, and the search goes on.

**No start is better whatever is played on it.** In M the advantage of a map over all eight ways of playing is 7 points (-7 to 13). Two games on one map
tell where it goes:

| Two games of M on one map, played with | A start's advantage | One start won both |
|---|---:|---:|
| the same plan and side | 21 points (15 to 25) | 179 of 292, 61 % |
| the same plan, the other side | 16 (8 to 21) | 316 of 552, 57 % |
| another plan, the same side | none (-12 to 9) | 764 of 1,557, 49 % |
| another plan and side | none (-12 to 8) | 746 of 1,538, 49 % |

A start that is better for a rush is no better for a boom. That is why no number explained series A, which mixed the plans: a cause that helps
one plan and hurts another cancels out. The proof with the 400 pairs gives both games of a pair the same plan, so it does see this.

**Plan by plan there are causes** (`fit A --with V,M`; the correlation, and how often the best of 32 numbers looks this good by luck):

- *Plain and boom, the long games:* the start with more masts on its own side wins (+0.44, luck under 1 %). With one more it won 70 % of 362
  games. The two starts have unequal masts on 32 of the 48 maps. On the other 16 the advantage left is 6 points (-17 to 19).
- *Rush:* the start whose diggers stand far from the enemy's way in wins (+0.48; the best of 32, whose home faces the enemy, looks as good by
  luck in 1 % of cases and says the same).
- *Timing:* the start whose second field lies less toward the enemy (-0.41, luck 15 %), and with plain and boom the same way (-0.28 for the three).

These were found by looking, so they are only guesses until other maps say the same.

**Series B: the rules, before its first game.** 96 maps nobody has played (6100 to 6195), each in all eight ways like M, two games each, waits
varied: 1,536 games. This differs from the first plan (48 maps, one way each), for the cause is looked for plan by plan now, and
48 maps would miss an effect like the third one about half the time. Three numbers are tested, with their signs and plans:

1. `+own_masts@plain+boom`
2. `+way_past_diggers@rush`
3. `-natural_forward@plain+boom+timing`

Each is confirmed when it goes with winning in this direction with at most 1.67 % by luck (5 % shared among three), one-sided, the starts of a map
renamed together. Only confirmed numbers change the maker. **Series C** (6200 to 6295, played like B) then measures the new maker. The 400
pairs are spent only if in C the advantage of a start with the same plan and side has its upper end below 16 points. If it has not, one more change
and series D (6300 to 6395) follow, and after D it is said how it stands.

```sh
GAME_JOBS=4 python3 harness/map_spread.py play B --out DIR
python3 harness/map_spread.py check B --out DIR --by=+own_masts@plain+boom,+way_past_diggers@rush,-natural_forward@plain+boom+timing
```

#### Series B: two causes hold, and a third was hidden (2026-12-31)

1,536 games on 96 new maps, 1,220 with a winner. With the same plan and side a start's advantage is 23 points (20 to 26; one start won both of 360 in
558), so these maps are as uneven as the first 48.

| Fixed before the first game | Goes with winning | By luck | |
|---|---:|---:|---|
| `+own_masts@plain+boom` | +0.27 | 0.04 % | confirmed |
| `+way_past_diggers@rush` | +0.24 | 1.60 % | confirmed |
| `-natural_forward@plain+boom+timing` | +0.07 in this direction | 17.64 % | not confirmed: the maker does not look at it |

These two are not enough. Taken out of the 144 maps' results, they leave most of the advantage, and timing, the most uneven plan (28 points), has
neither. So openings were watched instead of trying more numbers.

**The start that digs more wins a timing match, and the ground decides who digs more.** Read in one game of a pair against the winner of the other, the
lead in brass at minutes five to seven goes with the ground's advantage at +0.65 to +0.80, noise taken off. On the maps with the largest leads one start was
15 to 30 % behind by minute four, again and again. Its workers stood in line at home, twelve for five nodes, while the other's already dug at the natural, without a base
there: a drop-off serves all brass within ten tiles, and a supply depot at home had come to stand on that side. The maker had made the *walk to the site* of the two
naturals equal, but their brass lay before the site for one and behind it for the other, 1.8 tiles nearer in the median and up to 8.

| How near the next brass lies in a straight line, against winning | First 48 maps | The 96 of B |
|---|---:|---:|
| timing | -0.44 | -0.51 |
| rush (on foot, the nearest three) | -0.33 | -0.37 |

Luck gives this in fewer than one of 4,000 cases. It was found by looking, but it says the same on both sets of maps, so it changes the maker without a series of its own.
On the 20 of the 144 maps that happen to be equal in all three things (masts, way in, near brass) one start won both games in 66 of 122 pairs, on the
others in 473 of 728.

**What the maker did about it (version 5, two players).** Equal distances alone would leave to chance where a depot finds room. So the second start gets the first one's
home and natural turned by half, a home without walls has five free tiles round it, and every other field lies out of reach of a
depot at home. The rest of the map is as different as before, and maps for three and four are the same as in version 4. In six-minute openings on 16 new maps the part of the
lead in brass that comes again in the second game fell from 191 and 149 (timing, Hackers and Suits, minute five) to 28 and none; on most maps both
bots open exactly alike. This says how digging starts, not who wins: series C does.

**Series C** is played by the rule above: 96 maps of the new maker (6200 to 6295), all eight ways, two games each. The 400 pairs are spent only if a start's
advantage with the same plan and side has its upper end below 16 points.

```sh
GAME_JOBS=4 python3 harness/map_spread.py play C --out DIR
python3 harness/map_spread.py read C --out DIR
```

#### Series C: half of the way (2026-12-31)

1,536 games on 96 maps of version 5, 1,238 with a winner.

| Two games on one map, played with | Series B, version 4 | Series C, version 5 |
|---|---:|---:|
| the same plan and side: a start's advantage | 23 points (20 to 26) | 14 (5 to 18) |
| one start won both | 360 of 558, 65 % | 314 of 571, 55 % |
| plain, boom, rush, timing | 21, 12, 27, 28 | 9, 14, 17, 13 |
| all eight ways together | 17 (13 to 21) | 7 (-4 to 11) |

**Better, and not enough by the rule:** the upper end is 18 points and had to be below 16. The 400 pairs stay unspent.

**No number of the start names the winner any more.** The best of 24 looks as good by luck in 8 to 90 % of cases, plan by plan. The lead in brass that comes again is close to none
until minute five in plain, rush and timing. In boom games it begins at minute three to four, when the bots look for their third fields, and there it goes with winning
(+0.45 to +0.6, noise taken off). The maker made the walks to those fields alike, not their places, and brass has to be found first.

**Version 6** is the one more change: all fields and a start's own masts lie as the other's do, turned by half, and the closer limits above hold. The limits are
tighter because that costs next to nothing here, not because each was shown to matter. In seven-minute boom openings on 12 new maps the lead that comes again was still 354 and 165 brass at
minute five (Hackers and Suits), from 454 and 241. What is left there is which street the scouting worker takes. Making that alike too would mean the same streets on
both sides, mirrored maps, and that is not what these maps are for.

**Series D: the rule, before its first game.** 96 maps of version 6 (6300 to 6395), played like C. The 400 pairs are spent only if a start's advantage with the same plan and side
has its upper end below 16 points in D. If not, they stay unspent, and it is said how it stands. There is no series after D.

```sh
GAME_JOBS=4 python3 harness/map_spread.py play D --out DIR
python3 harness/map_spread.py read D --out DIR
```

#### Series D: even enough to spend the 400 pairs (2026-12-31)

1,536 games on 96 maps of version 6, 1,223 with a winner.

| Two games on one map, played with | Series B, version 4 | Series C, version 5 | Series D, version 6 |
|---|---:|---:|---:|
| the same plan and side: a start's advantage | 23 points (20 to 26) | 14 (5 to 18) | 8 (-10 to 15) |
| one start won both | 360 of 558, 65 % | 314 of 571, 55 % | 290 of 560, 52 % |
| plain, boom, rush, timing | 21, 12, 27, 28 | 9, 14, 17, 13 | 22, -10, -12, 5 |
| all eight ways together | 17 (13 to 21) | 7 (-4 to 11) | 5 (-5 to 9) |

A minus means that one start won both less often than by luck.

**The upper end is 15 points, below the 16 of the rule, so the 400 pairs are played**, with version 6 as it is. No number of the start names the winner: plan by plan the best of 32 looks
as good by luck in 14 to 97 % of cases.

**One doubt goes along: plain games.** There one start won both 82 of 128 times, 64 %. The largest of four plans lies that far out by luck in about 1 % of cases or fewer. In
series C it was 74 of 142, and nothing measured at the start explains it.

**Written down before the first game of the proof:**

- The three checks decide as they stand, over all four plans together.
- The pairs of plain games are counted by themselves as well. If the exact two-sided 95 % interval of their repeats lies wholly above 50 %, these maps are called uneven for plain games, also when all three
  checks pass. The other three plans were not singled out before, so each of them is called uneven only when its 98.3 % interval lies above 50 %.
- What to expect: with about 1,170 of the 1,600 pairs decided, truly even maps pass check 1 in 92 % of cases, maps with the 52 % of series D in 57 %. A miss would not
  show that the maps are as uneven as before.

#### The proof: not passed (2026-12-31)

3,200 games on the 400 held-out maps, made and played once with version 6 (`4156cc23`). Nothing missing, no game played again, both bots of every game decided at tick 0.

| Check | Came out | Asked for | |
|---|---:|---:|---|
| 1. One start won both games | 637 of 1,162 pairs, 54.8 % (51.9 to 57.7; counted by maps up to 57.8) | at most 605, upper end below 55 % | **not passed** |
| 2. Start 0's share of the points | 51.1 % (49.4 to 52.7) | inside 45 to 55 % | passed |
| 3. Seat 0's share of the points | 50.5 % (49.0 to 52.0), no lack of repeats | inside 45 to 55 % | passed |

**So by the rule written down before play, "experiment" stays.** The maps are better than they were: one start won both in 65 % of pairs with version 4 and in 55 % now, and a start's
advantage fell from 23 points (20 to 26) to 13 (8 to 17). They are not even.

| Plan | One start won both | Interval fixed before play | Called |
|---|---:|---:|---|
| plain | 159 of 266, 59.8 % | 53.6 to 65.7 (95 %) | uneven |
| boom | 67 of 99, 67.7 % | 55.3 to 78.5 (98.3 %) | uneven |
| rush | 215 of 399, 53.9 % | 47.8 to 59.9 (98.3 %) | not shown to be uneven |
| timing | 196 of 398, 49.2 % | 43.2 to 55.4 (98.3 %) | not shown to be uneven |

Boom has few pairs because 471 of its 800 games reached the time limit without a winner. What is left sits in the long games.

**No cause was found for what is left.** The maps were searched only after the proof was read, so this is a hint and no result:

- None of the 32 numbers of a start names the winner on the 400 maps, and neither does the side of the map on which it lies. Plan by plan the best of them looks as good by luck in 21 to 78 % of cases.
- In plain games one start gathers more brass in both games of a pair (correlation 0.34 at minute five, 0.35 at minute eight; in series D 0.09 and 0.27). The start that leads in one game
  at minute five won the *other* game in 60 % of cases. None of the 32 numbers explains that lead either (the best correlates at 0.11).
- In boom games one start gathers more as well (0.43), but there the lead does not name the winner (51 %).

**What it would take.** Streets, houses and water are still each start's own, and nearly all that still differs by design. Turning them by half too would make both starts the same place. On three
bare layouts made that way one start won both in only [40 of 106 pairs](#mirror-result-2026-12-30). The price is what this maker was built for, ground on which no side is the other's mirror image. Until somebody
decides that, a map that counts is played twice with the starts exchanged.

The 400 maps are used up. Another proof needs other held-out seeds and a new version of the maker. All of this is about scripted bots in fast matches, where thinking costs nothing. It says nothing
about people, or about AI commanders who have to use their time.

#### When did the fighting start in December?

In **75 of the 80** rush and timing games the first damage came before the three-minute brass count. The median was 109 seconds for rush and 139 for timing. Within a pair the two first-damage times differed by just 0.65 seconds at the median. One game ended in a draw.

| At the last whole minute before first damage, 79 decided games | Eventual winner ahead | Level | Behind |
|---|---:|---:|---:|
| Brass gathered | 25 | 23 | 31 |
| Cost of surviving army units | 11 | 61 | 7 |

The time limit cannot account for the repeat wins on its own. In the 23 pairs where both games ended before the limit, the same start won both 18 times. Among the other 16 pairs with two winners it did so 10 times. The limit awards a win for a higher fraction of headquarters health, so reaching it need not mean a draw.

#### Who got to the fight first? (2026-12-30)

**The first side there won 25 of 55 games with a clear arrival order.** Arriving first was a much better indication of whose headquarters was closer than of who would win. These games give little evidence that arrival or decision order explains December's repeat wins.

The 80 openings were reconstructed on their original engine (`2a38680f`) with the contact recorder from `a42db15a`. The two sets of maps matched the originals byte for byte. All 80 first-damage ticks and all 248 brass and 248 army totals at completed minutes matched before joining the openings to the winners.

At the first firing tick, look back at samples taken every half second. For each start count the first time any armed mobile unit came within eight tiles of any first shot's midpoint. A unit already guarding a base can qualify long before the opponent gets there.

| Plan | First arrival won | Median lead when distinct | Same sample | Only one side recorded | First shooter won | First decision won |
|---|---:|---:|---:|---:|---:|---:|
| Rush | 13/33 | 5 s | 3 | 4 | 9/26 | 23/40 |
| Timing | 12/22 | 64 s | 0 | 18 | 20/38 | 19/39 |
| Both | 25/55 | 20.5 s | 3 | 22 | 29/64 | 42/79 |

The arrival comparison was 15/28 on maps the maker accepted and 10/27 on maps made without its fairness check. All 22 one-sided records were Suits matches. The only side recorded nearby won 11 of 21 decided games, with one draw. Including those as first arrivals gives 36/76. The 15 simultaneous opening exchanges have no sole first shooter.

**Where the first shots fell.** Of the 55 clear arrivals, 49 had one headquarters at least a tile closer to the mean shot midpoint. That side arrived first in 45 of 49. The earlier side also fired first in 37 of 42 cases with a sole shooter. One loose Harbour game on seed 4002 had simultaneous opening shots 85 tiles apart. Their average falls between two fights. Leaving this game out gives 25/54 first-arrival wins.

**Decision order and repeat wins.** The [four reused game seeds](#terrain-result-2026-12-30) gave one physical start the first decision in both turns of every pair. It arrived first in 24 of the 55 clear cases and won 12 of those 24. When the other start arrived first, that start won 13 of 31. In the 28 pairs won twice by one start, the winner got the first decision twice in 15 and the loser in 13. The winner arrived first twice in seven pairs, the loser in eight. Arrival order reversed in four and was unresolved in nine. This is an exploratory comparison of repeated games on the same maps. It gives no basis for changing the maker.

To reproduce the comparison, run `python3 harness/map_fairness.py december-contacts ORIGINALS OPENINGS`. Both directories contain `even.jsonl` and `loose.jsonl`. The first has `won_even` and `won_loose`, the second the `contact-even` and `contact-loose` files split by part. The groups can share map names and must stay separate. For individual rows use `python3 harness/map_fairness.py contact maps.jsonl won.jsonl first.jsonl` once per group.

## How a map is made

`MapGen.make({seed, seats, teams, size, character})`, integers only, with its own random numbers, no clock and no files:

1. **Homes.** Places on a ring, evenly spread and then pushed, drawn again until everybody is about as far from the others. Each home gets its yard, the natural beside it, and gates; the second of two gets the first one's, turned by half, and so do its fields and masts later. On large maps the ring lies further in, with land behind the homes.
2. **The large thing** of the map's kind.
3. **Streets and houses.** The ground is cut in two by a street, the halves again, until plots are left; a plot is built up or stays a square, more or less often by the kind of district.
4. **Brass fields**, picked together for all seats: of all places where one fits, a set that is about as far from each home and from each home's enemies. Then the masts the same way, one of them nobody's.
5. **Narrow gaps are closed**, and it is checked that a square of three by three tiles, the room an army needs, can go from everywhere to everywhere.
6. **The numbers** are taken from the finished ground, and the map is kept or thrown away.

A thrown-away map costs only time: the next attempt goes on from the same seed. `make_maps.gd` prints how many attempts a map took and why the others went.

**How often a try is good enough, and what that rules out.** For two players between one try in ten and three in four pass, whatever the kind and size, and a map takes 0.1 to 3 seconds of processor time. With more players more has to be even at once. In the first version for four alone at the normal size canals passed in none of 60 tries and a rail yard in one of 68; a match on such a wish would have waited up to a minute and then had no map. Three things were behind that, and since version 4 the maker does them otherwise when there are more than two homes:

- **Gates.** Behind walls or water each home has its gates on other sides, so the ways out are not equally long: of tries with walled homes 2 of 11 were even, with open ones 20 of 24. Open homes are now among the kinds of home of every map for more than two.
- **Crossings.** A canal, a rail yard or a river had so few that a detour hit one home and not the other. Now they have about twice as many, and a city of canals two levels of them, not three.
- **Naturals.** The side of its home on which each natural lies was drawn home by home, so one looked to the middle and one lay behind its home. Now the sides are drawn together, from the sets in which all naturals are about as far from the nearest enemy.

At the normal size every kind now works for any number of players: for four alone between one try in six and one in two pass. A kind is offered only where at least one try in 40 passes and a map takes no more than about nine seconds of processor time (`MapGen.UNEVEN` lists the others). A seed never draws one of those, match setup shows them greyed out, and asking for one is refused at once with the kinds there are. In the game itself a map for four alone takes 0.8 seconds on average at the normal size, 1.9 at large and 3.5 at huge (four maps each, processor time).

| Players | small | medium | large | huge |
|---|---|---|---|---|
| two | all | all | all | all |
| three | not basin, harbour | all | all | all |
| two against two | not basin, harbour, river, canals | all | all | all |
| four alone | not basin, harbour, canals | all | all | not basin, oldtown |

What is left out is mostly small: there three or four homes with their naturals leave no room for a great basin or a harbour.

`check_maps.py` reads finished maps with code of its own (format, brass, reach, gates against the narrowest cut, room to build, the pathfinder's steps). `game/sim/made_maps_lock.json` holds digests of ten maps; a change to what the maker makes needs a new `MapGen.VERSION`, because a map's name stands for one map for ever.

## Sizes

| Size | Two seats | Three and four | Nearest enemy on foot |
|---|---|---|---|
| `small` | 80 × 80 | 100 × 100 | 35 s |
| `medium` | 104 × 104 | 128 × 128 | 35 to 55 s |
| `large` | 144 × 144 | 172 × 172 | 55 to 70 s |
| `huge` | 208 × 208 | 248 × 248 | 60 to 70 s |

Sides vary by up to a tenth, the area stays. Today's largest hand-made map, `frontier`, is 112 × 112, so `huge` has 3.4 times its area for two and 4.9 times for four. **The end is 256 × 256** (65,536 tiles): the pathfinder and the group orders number a tile in 16 bits. Going further means widening both, in a way that keeps the hashes of the hand-made maps.

**Pace.** On `large` and `huge` the homes do not stand at the edges but further in, with land and rich brass behind them. The nearest enemy is then about a minute away on foot whatever the size; with homes at the edges of a huge map it would be nearly two. In matches of two hard bots (one per size, the same seed) the first shots at each other fell after 1.9 minutes on `frontier`, 1.6 on medium, 2.6 on large and 2.7 on huge, and the first depot outside the home stood after 2.3 to 2.7 minutes on all of them.

**What size costs**, same matches, four game minutes, scripted bots, on a very busy machine (the times compare the sizes, they are not what a free machine needs):

| | frontier | medium | large | huge |
|---|---|---|---|---|
| Tiles | 12,544 | 10,716 | 20,736 | 43,008 |
| One simulation tick, on average (it may take 50 ms) | 2.4 ms | 3.1 ms | 2.4 ms | 2.9 ms |
| Tiles the pathfinder opens in one tick: average, 99 of 100 below, most | 2, 33, 815 | 3, 33, 975 | 5, 79, 2,400 | 8, 24, 4,000 |
| State text for a model, at minute four | 650 tokens | 900 | 960 | 990 |
| Making the map, processor time | – | 0.5 s | 1.7 s | 3.4 s |

So neither the simulation nor what a model reads stands in the way of size. Long path searches did: on a huge map one of them opened 25,805 tiles, a sixth of a second or more, and the game stood still for a moment. Two things were behind that, and both are changed on made maps (the hand-made ones keep their search, tick for tick):

- **The longest searches were for goals nobody could reach.** A worker was sent to a tile that had been built over meanwhile, three steps away, and the search opened three fifths of the map to walk four steps. Now it is seen first whether a goal can be reached, and the way leads to the nearest tile there is a way to.
- **A long search takes several ticks.** On canals a real way across the map can open 12,000 tiles. All searches of one tick together open at most 8,000 tiles, shared out evenly among the seats; a search that needs more goes on in the next tick, and finds the same way as if it had run at once. The unit stands and waits meanwhile, a few twentieths of a second. An army of 24 sent right across a huge map of canals was on its way after 7 ticks.

The most tiles in one tick, before and after, on the same matches: `huge` 25,805 and 4,000, `huge` with canals 11,730 and 4,451.

Frame rate has not been measured: the machine was too busy for a figure that means anything.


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
