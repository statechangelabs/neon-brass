# Seats and teams: matches of two to four

Ruleset v2 (Depth) takes two, three or four seats (#121): everyone for themselves, or with allies. Rush (v1) and the
microscenarios keep two. A match of two without allies is exactly what it was: the same hashes, observations, prompts and
traces (`python3 harness/v1_lock.py check --set v2`).

## Start one

```sh
scripts/play.sh --spectate --seats=4                      # four bots, everyone alone
scripts/play.sh --play --seats=4 --teams=2v2              # you and a bot against two bots
godot --headless --path game -s res://runner/cli_main.gd -- --match=default --ruleset=v2 --map=turbine --seats=4 \
      --p2=scripted:hard --p3=llm:ollama:qwen3.5:4b
```

In match setup, "Players" offers 2, 3, 4 and 2 against 2. `--teams` takes `ffa`, `2v2` (seats 1 and 2 against 3 and 4) or
one name per seat: `--teams=a,b,a,b`.

**In a match config** `players` has two to four entries. An optional `team` (any short text) makes seats with the same one
allies. An optional `start` names the map's start for a seat; otherwise the map's `layouts` say it. Without a `map`, three
or four seats get the first of `rules.seat_maps`, and `"pool"` draws from all of them.

## Rules

- **Allies** share what they see and have seen. Nothing of theirs can be attacked, jammed or hijacked, and splash spares it.
  Each has their own brass, population, units and research, and takes orders from nobody else.
- **Out.** A seat is out when its headquarters falls, when it gives up (`surrender`), or when it can never act again; a
  seat with an ally still in stays in as long as the ally can act. Everything it owns leaves the map, its masts become
  neutral, and the others play on. Nothing of this counts as lost or destroyed.
- **The end.** The last side with a seat in the match wins, and allies who were out win with it. Masts are counted by
  side: a majority held for `mast.victory_ticks` wins. When time runs out, the side whose headquarters are healthiest (the
  mean of allies, a fallen one counting as 0) wins; equal at the top is a draw.
- **Masts.** Units of two sides contest a mast. Partners do not: the one with more units there takes it.
- **Places.** 1 is best. The winners come first, then whoever is still in by health, then the others by who held out
  longest. Allies share a place and so do equals, and the places they take up are skipped: 1, 1, 3, 3.

## For code that reads a match

| Where | What |
|---|---|
| `sim.winner()` | -1 running, the winning seat (of a team its lowest), or the number of seats for a draw: 2 of two, 4 of four |
| `sim.winners()`, `places()`, `team_of(p)`, `is_foe(a, b)`, `out_since(p)` | the same for every seat |
| `sim.multi` | more than two seats, or allies. Everything below exists only then |
| `observe()` | `seats`: who sits where, public. `allies`: the ally's brass, army, where it goes, whether it is under attack. `visible_enemies` and `known_enemy_buildings` name their `owner`. `map.enemy_start` is the nearest enemy still in |
| events | `seat_out` (`owner`, `reason`), and `scuttled` for each thing that leaves the map with a seat |
| summary, trace `match_end`, replay | `winners`, `places`, `teams`; the trace's `match_start` has `teams` |
| tools | plain v2 and `surrender` (`tools_v2_seats.json`) |
| prompt | the first lines, a SEATS section, and the state's seats, allies and owners |
| reward | +1 for every seat of the winning side, -1 for the others; in a draw 0 for those who share first place. `enemy_value_destroyed` is what the seat destroyed itself |

## Equal sides

Every tie in the simulation (which tile, which path, which spot) is broken in the seat's own view of the map, so that equal
sides play equally. A map's `frames` say, for each start, how its side lies on the map: `[swap, from the right, from the
bottom]`. `game/sim/selftest_seats.gd` gives every seat of a map the same orders and compares what they earn. In a tick
the seats' orders are applied in seat order, and units act in the order of their ids, as with two.

## Bots

`scripted_bot_v2.gd` goes for one enemy at a time. It takes the nearest, and among those about equally near the next one
round the table, so that not everybody has the same first choice. Whoever is about to win by the masts, whoever just
broke an attack on it and whoever looks weak moves up the list. With an ally it settles on the same enemy, sets out when
the ally does, comes to help when the ally's base is attacked and the two together can win, and leaves the ally's brass
fields and masts alone.

## Checks

```sh
godot --headless --path game -s res://sim/selftest_seats.gd
python3 harness/seats_balance.py gen --id seats_ffa --seats 4 --seeds 10 --out harness/batches/seats_ffa.json
python3 harness/run_batch.py harness/batches/seats_ffa.json && python3 harness/seats_balance.py report traces/seats_ffa
```
