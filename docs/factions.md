# Five factions, and airships

Neon Brass gets three more sides, each with a way of living of its own. This page says how each one plays and in what
order they come. The matches of two to four they are played in are in [seats.md](seats.md). Today the game has the first
two; the pictures show the idea, not the final art.

| Side | Lives by | Wins when | Loses when | Flies |
|---|---|---|---|---|
| **Hackers** (in the game) | speed and tricks: stolen workers, jammed guns, hidden sensors | the enemy is always a step behind | it comes to one big fight in the open | the Moonshiner |
| **Suits** (in the game) | weight: dear units, walls of guns, the longer purse | they have the time to grow | they are hit early and in many places | the Dividend |
| **Breakers** | wrecks: whatever dies is their brass | there is much fighting, whoever started it | nobody fights, or their smelter is hunted down | nobody; they eat what falls |
| **Lamplighters** | light: strong inside it, weak outside | the light reaches your door | one lamp in the chain falls and all beyond it goes dark | nobody; they see them first |
| **Caravan** | moving: the whole base travels | the blow lands where they no longer are | they are caught on the road | the base itself |

**Order.** 1. Airships for Hackers and Suits. 2. The Breakers. 3. The Lamplighters. 4. The Caravan. Each is finished
before the next begins: rules, bots that can play it, what a model is told, the picture, and the balance.

**Balance** is a table of every side against every other, measured by many matches of the same bots with the sides
exchanged. The aim is 40 to 60 percent for every pairing, and 45 to 55 for a side over all of them. When a pairing may
stop early is fixed before its first match and counted into the uncertainty. The table says how these bots play the
sides, not how people or models would. `harness/faction_table.py` writes the plan, plays it and prints the table.

**The first whole table, its rules written before its first match** (2026-12-30). All ten pairings, the hard scripted bot on both
sides, the five hand-made maps for two, airships on as in a new Depth match, 24,000 ticks (20 minutes) at most; a match
nobody has won by then goes to the higher share of headquarters strength, as always at the limit.

- **Before:** `harness/batches/sides_before.json`, seeds 50000 to 50009. At most 100 matches for each pairing in two looks of
  50 (it has to describe, the "after" has to prove, with four looks and at most 200); a pairing stops early only by the bounds
  in that file.
- **After, round 1:** `harness/batches/sides_after1.json`, seeds 59000 to 59019, the game at the commit that adds the plan.
  **Not met.** It was ended after the first look of every pairing, 500 matches, when two faults were found that change every
  match with airships ("What was changed, and why", 1 and 9). At that point it missed the aim: Hackers 60, Caravan 59, Breakers 49, Lamplighters 45, Suits 37, each ± 8.
- **The intervals of the tables before round 2 are too narrow.** Both bots decided every 20 ticks from tick 0, so the seed changed nothing before
  the first shots: in all 100 combinations of pairing, map and seating of round 1 the first contact fell on the same tick for all five
  seeds, and in 28 of them all five matches ended alike (fair coins: about 6). A pairing of 50 matches is known to about 10 points
  (standard error), not to the 7 that 50 separate matches would give, and more seeds would hardly have helped.
- From round 2 on every seed has a decision wait of its own, from 12 to 31 ticks and the same for both bots, and every look goes over the
  whole range (`waits` in the plan).
- A second round takes seeds from 60000, a third from 61000, each with a plan of its own.
- **Trials** while looking for causes use seeds from 51000 to 58999 and nothing else. **After** uses seeds from 59000, which no
  trial has touched, with a plan of its own.
- **Trial 16** (`sides_trial16*.json`, seeds 51028 to 51033, 60 matches a pairing) tries three ways for the Lamplighters' bot on the same
  matches. In trial 15 they won 36 percent, and 20 against Suits, although equal armies in the open go their way: their soldiers walk
  one by one to the lamp furthest forward, 18 tiles from the enemy's start, and die there with 6 places of friends around them
  against 12. `door` is the bot as it was, `half` gathers in its own half, `calm` also stays there when an enemy passes a lamp. Taken
  is the way whose four pairings lie nearest to 50 percent (root mean square); within 3 points of each other, the simpler one, in the
  order door, half, calm. Building the lamps only once an army stands was tried first and is out: it lost sooner in five of six matches.
  Result (1,080 matches): root mean square 12.4 points off for `door`, 10.9 for `half`, 21.8 for `calm`. So the bot stays as it was.
  With `door` the table reads Hackers 57, Suits 55, Breakers 56, Caravan 44, Lamplighters 38 percent, each ± 7 or 8.
- **Trial 17** (`sides_trial17_*.json`, seeds 51034 to 51039, 60 matches a pairing) measures two sizes of step for each of the two
  weak sides on the same matches. The Lamplighters have 41 of 60 places filled at minute five, the others 46 to 54, and in 90 of 150
  lost matches they never attacked: a tenth of their early brass goes into lamps, and a Lampman costs 52 brass a place where the
  others pay 37 to 44. The Caravan's soldiers are the weakest of all at equal places and at equal brass; digging too fast had paid
  for that, and since it digs like everybody else nothing does. `lamps_1` and `cars_1` are played at the commit that adds this
  text: a lamp 20 brass as at first (from 27), a Harpooner 25 damage and a Land Barge 400 hp as at first (from 22 and 360). `lamps_2` and
  `cars_2` at the next commit: also a Lampman 46 brass (from 52), an Outrider 80 hp and 10 damage (from 72 and 9).
  For each side its mean over the pairings with Hackers, Suits and Breakers decides. Step 1 if it lies between 47 and 53. If step 1 lies
  below 47: step 2, or, if that lies above 53, half way (a Lampman 49; an Outrider 80 hp and 9 damage). If step 1 lies above 53: half of step 1
  (a lamp 23; only the Harpooner).
  Result (840 matches): Lamplighters 50 percent with step 1 and 53 with step 2, so step 1. Caravan 45 and 59, so half way.
- **Trial 18** (`sides_trial18_door.json`, `_front.json`, seeds 51040 to 51045, 60 matches a pairing, only the Lamplighters, at the numbers trial 17
  chose). Against the Caravan they won 30 and 42 percent in trial 17, and by map they win 60 of 96 matches on `canal_cross` and 62 on `roundhouse`,
  but 24 on `district_two` and 20 on `long_haul`. There the enemy walks past the army, which gathers at a lamp in the middle of the map, into the natural. In
  `front` the army gathers in front of its foremost base, as that of every other side does, at a lamp when one burns there, and the lamps
  further out are no base to defend. In eight matches played both ways it lived longer on the two bad maps and lost three it had won on the others. `front`
  is taken if its four pairings lie nearer to 50 percent than those of `door` by more than 3 points (root mean square). Whatever is
  taken, the numbers stay for the table of round 2.
  Result (480 matches): 12.0 points off for `door`, 10.6 for `front`, the same 42 percent for both, so the bot stays as it was. In `front` they win more on the
  two bad maps (29 percent on each, not 10 and 19) and less on `canal_cross` (44, not 69).
- **The last sentence of trial 18 was set aside before the table of round 2,** and this is said here because it is a rule changed after a look. With the numbers of step 1 the Lamplighters
  won 45 percent in trial 17 and 42 in both ways of trial 18, 35 against Suits and against the Caravan. The table would have spent its matches on
  a side known to be too weak. With step 2 of trial 17 (a Lampman 46 brass) they won 48, 52, 57 and 42 percent, so that is taken. The table itself
  is not touched by this: its seeds have not been played by anybody.
- **After, round 2:** `harness/batches/sides_after2.json`, seeds 60000 to 60019, the game at the commit that adds the plan. All ten pairings, at most 200
  matches each in four looks of 50, stopped early only by the bounds in the file.
  **Not met** (2,000 matches). Three of ten pairings lie outside: Hackers 64 against Breakers, Suits 64 against Lamplighters, Breakers 62 against Suits. Two more lie a hair outside
  (the Caravan 60.2 against Breakers and 60.5 against Lamplighters). So does one side, the Caravan at 56; the Breakers lie at 45, the edge.

  | Win rate of the row, percent | Hackers | Suits | Breakers | Lamplighters | Caravan | all |
  |---|---:|---:|---:|---:|---:|---:|
  | Hackers | · | 43 ± 8 | 64 ± 6 | 53 ± 5 | 52 ± 7 | 53 ± 3 |
  | Suits | 57 ± 8 | · | 38 ± 9 | 64 ± 6 | 44 ± 7 | 51 ± 4 |
  | Breakers | 36 ± 6 | 62 ± 9 | · | 40 ± 7 | 40 ± 8 | 45 ± 3 |
  | Lamplighters | 47 ± 5 | 36 ± 6 | 60 ± 7 | · | 40 ± 6 | 46 ± 3 |
  | Caravan | 48 ± 7 | 56 ± 7 | 60 ± 8 | 60 ± 6 | · | 56 ± 4 |

  The intervals take the ten matches of one seed together.
- **Trial 19** (`sides_trial19_*.json`, seeds 51046 to 51057, 60 matches a pairing) measures the changes of round 3, the last, in two sizes on the same matches: for the Breakers
  against everybody (`breakers`) and for the Lamplighters against everybody (`lamps`). Causes 10 to 12 below. Step 1, the commit that adds this text: a Crawler takes its
  headquarters 5.5 seconds, not 11; a Cutter has 85 hp and armour 2 (from 100 and 1); a lamp that was shot is left dark for 45 seconds. Step 2, the next commit: also a Crawler 120 brass (from 140) and a
  Lampman 44 brass (from 46).
  For each of the two sides the step is taken whose pairings with Hackers, Suits and Caravan lie nearer to 50 percent (root mean square); within 3 points of each other, step 1.
  The Caravan is counted from its pairings with both at the steps taken, and from round 2 against Hackers and Suits (48 and 56): above 55, an Outrider gets 77 hp, not 80. Then the table of
  round 3 is played, whatever the trial says about single pairings.
  Result (960 matches): the Breakers won 40, 66 and 35 percent against Hackers, Suits and the Caravan with step 1 (13.9 off) and 43, 65 and 40 with step 2 (11.1 off): within 3 points, so step 1. The
  Lamplighters won 57, 45 and 43 percent with step 1 (6.5 off) and 72, 50 and 42 with step 2 (13.4 off), so step 1. The Caravan comes to 56, so an Outrider has 77 hp.
  The trial does not show that the Breakers' two changes brought them nearer to the aim: against Suits and the Caravan both steps together lie where round 2 lay (65 and 38 percent, then 62 and 40).
- **After, round 3, the last:** `harness/batches/sides_after3.json`, seeds 63000 to 63019, the game at the commit that adds the plan. All ten pairings, at most 200 matches each in
  four looks of 50, stopped early only by the bounds in the file. This table stands, whatever it says.
  **Not met** (2,000 matches). One side lies outside, the Caravan at 58; the other four lie between 46 and 51. Six of ten pairings lie outside, by 1 to 4 points: Suits 64 against Lamplighters, Lamplighters 63
  against Hackers and 63 against Breakers, Breakers 61 against Suits, the Caravan 61 against Suits and against Breakers. Hackers against Suits, at 52, is the one pairing shown to be fair.

  | Win rate of the row, percent | Hackers | Suits | Breakers | Lamplighters | Caravan | all |
  |---|---:|---:|---:|---:|---:|---:|
  | Hackers | · | 52 ± 8 | 55 ± 6 | 37 ± 6 | 48 ± 6 | 48 ± 3 |
  | Suits | 48 ± 8 | · | 39 ± 7 | 64 ± 9 | 39 ± 8 | 48 ± 3 |
  | Breakers | 45 ± 6 | 61 ± 7 | · | 37 ± 5 | 39 ± 7 | 46 ± 3 |
  | Lamplighters | 63 ± 6 | 36 ± 9 | 63 ± 5 | · | 43 ± 7 | 51 ± 3 |
  | Caravan | 52 ± 6 | 61 ± 8 | 61 ± 7 | 57 ± 7 | · | 58 ± 4 |

  The intervals take the ten matches of one seed together.
- **From before to after.** The sides lay 22 points from 50 (root mean square) and lie 4 from it; the pairings lay 30 and lie 10. Chance alone would show 2 and 4. Nearly all of that
  came with rounds 1 and 2: round 3 moved single pairings and brought the whole no nearer (10 points in both tables).

  | Win rate over all four others, percent | Before | Round 2 | Round 3 |
  |---|---:|---:|---:|
  | Hackers | 66 ± 7 | 53 ± 3 | 48 ± 3 |
  | Suits | 45 ± 6 | 51 ± 4 | 48 ± 3 |
  | Breakers | 15 ± 4 | 45 ± 3 | 46 ± 3 |
  | Lamplighters | 81 ± 5 | 46 ± 3 | 51 ± 3 |
  | Caravan | 43 ± 7 | 56 ± 4 | 58 ± 4 |
- **Trial 20, a measurement and no change** (`sides_trial20_guns.json`, seeds 51058 to 51069, 120 matches of Suits against Breakers). The Breakers strike from two tiles and should lose to Suits who stay behind
  their guns ([below](#the-breakers)). The hard bot builds no guns: in the 800 matches of round 2 with Suits in them they put up none. The first wave of the Breakers comes at minute 4.8 on average and finds 39 of 60 places filled
  against their own 46. In ten matches of trial 19 played again with two guns a base from minute 2.3 Suits won 7, and 2.5 without. The trial plays that setting on new seeds, to say what a next change could bring. It is played after the last table and
  alters nothing in it: the bot stays without guns here, and what it says about the other pairings is unknown.
  Result: **guns do not help.** Suits won 32 ± 7 percent with them, and 39 ± 7 without in the last table. They built guns in all 120 matches, eleven a match and the first at minute 2.5, and paid for them with soldiers: 32 of 60 places
  filled at minute five, not 46. The ten matches that had suggested it were luck.
- **Round 4, after the terrain-aware wave and staging fix** (`harness/batches/sides_r4_base_full.json`, four looks, 2,000 matches). On `roundhouse`, no snapped wave or staging orders landed on blocked terrain. The five sides ranged from 45.38 to 53.62 percent (an 8.2-point spread); their mean absolute pairing distance from 50 was 7.4 points. Suits against Breakers, at 31/69, was the sole pairing outside 40–60. The separate `first_wave=10` trial (commit `da67e083` on `rhdeck/r4-wave-gate`) moved Suits against Breakers from 31 to 16 percent and widened mean pairing distance from 7.4 to 11.4 points; it was not carried forward. The terrain-aware orders were intentionally recorded in the v2 lock (15/15); v1 remains 36/36. These were fast scripted-bot games with zero thinking-time cost and say nothing about humans or real-time AI commanders.
- **The aim is met** when every pairing's win rate in the "after" table lies between 40 and 60 percent and every side's between
  45 and 55. A pairing counts as *shown* to be fair ("fine") only when its whole interval lies between 40 and 60; the
  others are reported as open, with their interval.
- At most three rounds of changes. After the third the table stands as it is, and what is still off is said.

**What was changed, and why.** Each cause was read from recorded matches first. A bot that plays a side badly is mended in the bot and
not paid for in prices. A recording made before these changes keeps its numbers (`game/data/v2/sides_1.json`, `sim/sides.gd`) and plays
back to its recorded end; Hackers against Suits without airships is unchanged, tick for tick.

*The bots.*

1. **A wave was counted by heads.** Fourteen soldiers go together, three to a mast: tuned on Hackers, whose soldiers take 1.3 places
   each. Those of Suits, Breakers and Caravan take two or three, so fourteen are more than the house holds beside its workers. In the
   recorded matches looked at, these three were short of heads all the time they waited, and never short of strength. In 200
   matches a side did not attack at all 62 times, and it won none of those. Now a soldier counts by its places, in matches with airships or a newer
   side. Airships' places also count towards a full house, which attacks: two Dividends hold ten.
2. **A full house with brass to spare.** Everybody is at 60 places by minute five to seven. From then on places are short and not
   brass, but the Caravan went on buying the cheapest soldiers and sat on 2,800 to 5,200 brass. Hard Caravan and Breakers now
   choose by what a place is worth (knob `dense`). So do hard Suits, who had 1,400 to 2,900 to spare at minutes ten to twelve: in trial 15 that moved them from 50 to 58
   percent, and from 30 to 58 against the Caravan.
3. **The Breakers' Pickers died at wrecks under fire,** 28 workers a match. They now leave a wreck that guns reach, and one too far
   from a drop-off. Their army gathers in front of a Crawler that stands on its field, no longer behind one that rolls (17 moves in
   eight minutes had strung it out).

*The rules.*

4. **What a place holds.** The Lampman had the strength of a two-place soldier for one place, the Limelighter too. The Lampman is
   now a one-place soldier (46 brass, 52 hp, 7 damage) and the Limelighter takes two. At 52 brass a place of theirs cost a fifth more than
   anybody else's, and their house was the last to fill (5).
5. **The Lamplighters' light went where the army went.** 71 to 86 percent of their shots fell inside their own light, so its bonus was
   simply theirs (25 to 15 percent, 30 with Limelight). A lamp cost 27 brass for a while, not 20: that weakened them more than any number
   of a soldier, while the other sides stood at home and waited (1). Once those attacked in time it was too much. Lamps took a tenth of the brass
   of the first five minutes, and their house was the last to fill, 41 of 60 places when the others had 46 to 54. A lamp costs 20 again.
6. **The Breakers strike from two tiles** and noticed an enemy at three and a half, so a waiting army was shot from five without moving.
   It now notices one at 7.5 tiles. A dead Crawler could not be replaced in a full house, and five Crawlers made room for only 55:
   a unit that takes no place can now always be ordered, and the house reaches 60. A Crawler blocks the Scrapworks for 11 seconds, not 21 (5.5 since round 3).
   In turn the Crusher and the Can Opener, which had been made strong to make up for all this, are weaker.
7. **Every node pays the same,** 1 brass in 12 ticks for Hackers and Suits ([depth.md](depth.md)). A Picker got 14 percent less, a
   Drover 29 percent more; both now get the same. What is left to the Caravan is faster workers and houses that walk to a fresh field.
8. **The Caravan** had a Skiff cheaper and sturdier than the Moonshiner; it is a little weaker now. Its soldiers are the weakest of all at equal places
   and at equal brass, and quick digging had paid for that. Since it digs like the others (7) its Harpooner and its Land Barge are as strong as
   at first, and an Outrider has 77 hp, not 72 (80 in round 2, which was a little too much).
9. **The time limit** goes to the higher share of headquarters strength. The Fortress doctrine's headquarters counted as 125 percent.
   With airships or a newer side it now counts as the share that is left.

*Round 3.*

10. **A headquarters does one thing at a time.** That of the Breakers trains Pickers and Crawlers, so in the first three minutes it spent 440 to 660 of 3,600 ticks on Crawlers. On the two large
   maps, where brass is not what is short, everybody else's headquarters trained workers without a pause: 16 to 21 workers there at minute three, the Breakers 15. On those two they won 9 of 80 matches against Hackers,
   on the other three 63 of 120. A Crawler now takes 5.5 seconds. That gave them one worker more at minute three, 16, and in trial 19 12 of 48 matches against Hackers on those two maps: a small part of the gap.
11. **Plates.** The Breakers beat Suits and lost to everybody else. Those others fire many small shots, Suits few heavy ones. A Cutter now stops 2 of each shot, not 1, and has 85 hp, not 100. In equal fights that
   costs it 15 points against Suits when both attack, and against the others between nothing and a little gained.
12. **Lamps for the enemy's guns.** The Lamplighters put up some 30 lamps in eight minutes and lost about 20. On the two maps where they win least, up to half went up beside one that had just been shot, with no
   army there: the light was what they had seen the guns by. The bot now leaves such a place dark for 45 seconds, unless its army stands there.

**What is still off, and what it would take.** Read after the last table, so nothing of it is in the game.

The sides are off by map more than by numbers. The two last tables agree on it, pairing by pairing and map by map (r = 0.90 once each pairing's own mean is taken out). In the last one 36 of the 50 pairings on a map lie outside
40 to 60 percent, and a number of a unit moves all five maps together.

| Win rate in round 3, percent | `canal_cross` | `district_two` | `frontier` | `long_haul` | `roundhouse` |
|---|---:|---:|---:|---:|---:|
| Hackers | 35 | 61 | 52 | 76 | 15 |
| Suits | 66 | 39 | 47 | 48 | 40 |
| Breakers | 20 | 69 | 29 | 47 | 62 |
| Lamplighters | 61 | 36 | 66 | 28 | 65 |
| Caravan | 68 | 44 | 57 | 51 | 68 |

- **The bot walks into walls.** A wave gathers at a fixed point, 14 tiles ahead of its foremost base, and goes on in straight steps of 8 tiles towards its target. On `roundhouse` both lie in the pit: in the 1,050 recorded matches of the
  "before" table and round 1, 84 percent of its steps there ended in a wall (7 to 14 percent on the other maps), and the army stood at the edge until the enemy came. That hurts most whoever lives by striking early. The Hackers won 42 of 320
  matches there in rounds 2 and 3, and their army first lost a quarter of its strength at minute 8, not 6. This was so in every round, and it was found only now: **the numbers were set with a fault of the bot on
  one map of five.** On the other four maps the Hackers won 56 percent in round 3 and the Breakers 41.
  *What it would take:* where the next step or the gathering point lies in a wall, walk to the target itself, and the search for a way goes round. Tried in a copy on eight matches on `roundhouse`: the Hackers' army came to blows at minute 6, and they won three. That is
  too few to say what it is worth. It makes the Hackers stronger, so it needs another round of numbers and a table on new seeds.
- **Suits against the Breakers** won 38 and 39 percent in the two tables, and no cause is found that would mend it. Two guns a base, which the [Breakers' page](#the-breakers) says should stop them, made it no better (trial 20).
- **Breakers on `canal_cross`** won 20 percent in both tables together. Its crossings are four tiles wide and a torch reaches two, so only the first rank of a wave would fight. That is a reading of the map and has not been tested.
- **Lamplighters on `long_haul` and `district_two`** won 27 and 31 percent in both tables together. The enemy walks past the army at its lamp into the second base (trial 18). Gathering in front of the base helped there and cost as much elsewhere, so the bot would have to choose by
  the ground.

## Airships

![The Dividend over a Hackers base: alight, and still flying](concept/look2/dividend_alight.jpg)

**The rule, the same for every airship.** It is slow and dear, flies over houses and walls, and bombs only what lies
under it. Guns and tanks hardly reach it; soldiers with rifles hit it well. **At half its strength it catches fire, and
nothing puts that fire out.** About twelve seconds later it comes down, and the crash hurts everything under it, its own
side too. Until then it flies and bombs on. Flames set it alight at once: a torch, or another airship crashing beside it.

So there is always something to decide, and to watch:

- **Whoever sends one** needs soldiers ahead of it to keep the riflemen away. Once it burns, they have twelve seconds to
  choose where it falls.
- **Whoever is bombed** needs soldiers at home, not only guns. They have to bring it down early: over their own factory
  is the worst place.

| | The Dividend, Suits | The Moonshiner, Hackers |
|---|---|---|
| What it is | a large bomber with the company's name in neon on its side | a patched balloon on bootleg gas |
| Why it fits them | weight and a long purse: one dear blow that breaks a line of guns | speed and tricks: their weak point becomes the weapon |
| Only this one | hits hardest, and comes home again if nobody stops it | the crew can let it crash on purpose, as a flying bomb |
| A waste when | eight riflemen stand where it arrives | it is shot down half way, over nothing |

**The other sides.** The Breakers have none, and that is their part in it: their torches set an airship alight at once, but
they have to stand under it, and what comes down is the largest wreck on the map, which only they can eat. The
Lamplighters find airships from far away with their light. The Caravan's whole base travels under airships.

Airships are a rule of the match, on for new ones. Matches recorded before stay what they were.

## The Breakers

![The Breakers: after a battle, their rolling smelter melts down the wrecks](concept/seats/breakers.jpg)

**Who.** The crews of the breaking yards, who take dead machines apart. They have stopped waiting for the machines to die.

**Only they can do this: live off wrecks.** Everything that dies, whoever it belonged to, leaves a wreck for a minute.
To the others it is scenery. To a Breaker it is brass.

**What they want on the map.** The ground where the last fight was. They dig brass slowly and build no depots. Instead
they have **Crawlers**, rolling smelters that workers unload into, so their base goes where the wrecks are.

**How they fight.** Up close: short range, heavy blows, thick plates. They have to win the ground, because the wrecks
lie on it.

| | They win when | They lose when |
|---|---|---|
| against Hackers | every failed rush pays for their next tank | fast Skimmers hunt the Crawler and Cutouts steal its workers |
| against Suits | they pull one Brassback out of its line and eat it | the Suits stay behind their guns: no fight, no wrecks, no brass |
| with three or four sides | two others wear each other down in the open | the two make them the first target, or fight under their own guns |

| Id | Name | What it is |
|---|---|---|
| `worker` | Picker | cuts wrecks fast, digs brass slowly |
| `infantry` | Cutter | torch at two tiles, tough |
| `antiarmor` | Can Opener | shears for tanks and walls |
| `raider` | Magpie | fast; grabs workers' loads |
| `tank` | Crusher | jaws on tracks, short reach, thickest plates in the game |
| `siege` | Slinger | throws scrap far, cheap to fire |
| `crawler` (new) | Crawler | rolling smelter: takes in brass, +10 population, at most 4, slow, worth hunting |

Buildings: Breaking Yard (headquarters), Cutting Shed, Crane Bay, Pattern Room (research), Magnet Post (gun), Ram
Post (anti-tank gun). No depot, no refinery. Two doctrines: **Strip Crews** (more brass from each wreck) or
**Patchwork** (units near a Crawler are repaired).

**To watch for.** Whoever wins fights gets richer from winning. The wreck's worth and the minute it lasts are the two
numbers that hold this back, and the batches have to show it.

## The Lamplighters

![The Lamplighters: a chain of street lamps carries their light to the front](concept/seats/lamplighters.jpg)

The old guild that lit the city before neon. **Only they can do this: hold ground by lighting it.** Lamps stand in a
chain, each within reach of the next, from the Gasworks outward. Inside the light their people see everything, hit harder
and mend; outside it they are weak. They win by moving the light to your door, and lose when one lamp in the middle falls
and everything beyond it goes dark. Very clear to watch: the light is the front line.

As built: [lamplighters.md](lamplighters.md). Models of their own and the balance follow.

| Id | Name | Radius or tiles | What it is |
|---|---|---|---|
| `worker` | Wick | 0.30, walks | carries a ladder on its back, digs brass and puts up lamps |
| `infantry` | Lampman | 0.32, walks | rifle and a lantern at the belt; good in the light, poor outside |
| `antiarmor` | Limelighter | 0.34, walks | a burning-lens on a tripod: a narrow white beam against tanks and walls |
| `raider` | Moth | 0.32, runs | carries a light of its own, three tiles wide: the only one who can hunt in the dark |
| `tank` | Floodlight | 0.55, wheels, turning lamp | a lamp on an armoured wagon; lights five tiles around itself wherever it goes |
| `siege` | Flare Mortar | 0.50, wheels, stands to fire | throws flares that light the ground for ten seconds and burn what stands there |
| `hq` | Gasworks | 4x4 | headquarters, first link of every chain; a round tank and a tall flame |
| `barracks`, `factory`, `lab` | Guildhall, Retort House, Observatory | 3x3 each | soldiers; wagons; research, with a glass dome |
| `depot` | Gasholder | 3x3 | takes in brass, and is a second start for a chain |
| `turret`, `bastion` | Searchlight, Arc Tower | 2x2 each, turn | the first finds airships and hidden things from twelve tiles away; the second stops tanks |
| `lamp` (new) | Lamp | 1x1 | a tall street lamp, cheap and quick; lit while the chain behind it stands, dark when it is cut |

## The Caravan

![The Caravan: the whole base on wheels, leaving an empty ore field](concept/seats/caravan.jpg)

People without a home. **Only they can do this: move the whole base.** Every building hangs under gas bags and can lift
off, drift and set down again; in the air it does nothing, and it burns like every airship. They strip a brass field and
leave before the enemy arrives. They win by never being where the blow lands, and lose when they are caught in the air.

As built, their base **walks** through the streets on legs instead of flying, by the wish of the project's owner:
[caravan.md](caravan.md). Models of their own and the balance follow. The rest of this section is the older plan.

| Id | Name | Radius or tiles | What it is |
|---|---|---|---|
| `worker` | Drover | 0.32, a small cart | digs fast, carries much, builds nothing: buildings are bought at the Flagship |
| `infantry` | Outrider | 0.34, a motorcycle | rifle, fires while it drives |
| `antiarmor` | Harpooner | 0.40, a three-wheeler | a harpoon with a line: slows what it hits |
| `raider` | Swallow | 0.30, a light glider on wheels | the fastest thing on the ground |
| `tank` | Land Barge | 0.65, six wheels, turning gun | long and heavy, two men on deck |
| `siege` | Trebuchet Wagon | 0.55, wheels, stands to fire | throws burning bales |
| `airship` | Skiff | hit radius 0.9, drawn 3 tiles long | a small bomber, the cheapest of the three |
| `hq` | Flagship | 4x4, flies | headquarters: a hull on struts, gas bags folded on top |
| `barracks`, `factory`, `lab`, `depot` | Bunk Car, Wheelwright, Chart Room, Hold | 3x3 each, fly | the same as with the others, but they can leave |
| `turret` | Deck Gun | 2x2, turns, flies | needs no neighbour; it goes where the base goes |

Ids, sizes and movement stay as they are here; numbers are settled when each side is built. They have no refinery and no
sensor; the Caravan has no bastion.
