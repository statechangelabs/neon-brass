# Overpressure

A v2 match whose config has `"pressure": true` gives every workshop, tank and gun tower a valve. Open it and the machine works
a third faster, but its pressure climbs where everybody can see it, and in the end it bursts. Every number is in
`game/data/v2/pressure.json`. A match without the setting is bit for bit what it was, and the prompt of an AI player is word
for word the same.

```sh
scripts/play.sh --play --pressure
scripts/play.sh --spectate --p0=scripted:warlord --p1=scripted:warlord --war --pressure
godot --headless --path game -s res://runner/cli_main.gd -- --match=default --ruleset=v2 --pressure --p0=scripted:hard --p1=scripted:hard
```

In the match setup it is the box **Overpressure**, off. Online matches do not have it yet.

Numbers are a first guess: how it moves the balance between the five sides has not been measured.

## Rules

- **Who has a valve:** barracks, factory, lab, turret, bastion, tank and siege gun, of every side. Not the headquarters: a
  burst there would end matches by accident.
- **Open** (`open_valve`): it trains, researches or fires a third faster. Its pressure climbs 4 % a second while it works, so
  a shop that starts cold is in the red after 17 seconds and full after 25. A gun counts as at work for three seconds after
  each shot. Idle, or shut (`close_valve`), it falls as fast.
- **The red** begins at 70 %. An open valve there may burst the machine in any second, the likelier the higher it stands; at
  100 % it does. Shut in time, it never bursts by itself.
- **Hits:** in the red every hit adds pressure, by the share of its strength that the hit took, with the valve open or shut.
  So fire at what steams.
- **A burst** costs the machine a quarter of its strength, never its last point. It stands still for 10 seconds, and everything
  on the ground within 2.5 tiles takes 45 damage, half of it in the outer half: friends too. A hot neighbour can go with it.
  Whom it takes along counts for the side whose fire did it.
- **Letting off steam** (`vent`): a worker walks to the machine, shuts the valve and takes 20 % a second off. Then it goes back
  to its brass.

It differs from [friction](friction.md) in who decides: friction is dice that nobody sees coming, here a machine fails only
where somebody took the risk, or stood in the fire with a hot one.

## Playing it

**O** opens the valves of what is selected; when all are open, it shuts them. A worker selected and a right click on a hot
machine of one's own lets the steam off. The gauge beside a machine shows its pressure. A green lamp means the valve is
open. Teammates can see the lamp, but only the owner controls the valve. Steam thickens with the pressure and glows in the red, a whistle blows when a machine
gets there, and a boiler is heard near one that is hot.

![A factory in the red: its gauge, the steam, the line in the panel and the button that shuts the valve](screens/pressure/red.jpg)

![The same factory bursts](screens/pressure/burst.jpg)

[Ten seconds of film](screens/pressure/burst.mp4), staged with `game/ui/dev/pressure_show.gd`: from half full to the burst.

## For code that reads a match

| Where | What |
|---|---|
| command | `use_ability` with `unit` (the machine) and `ability` `open_valve` or `close_valve`; `unit` (a worker), `ability` `vent`, `target` (the machine) |
| `observe()` | `pressure: true`; on an own machine that is open or hot `pressure` (percent) and `valve`; `burst`: ticks it still stands still; on a visible enemy `pressure` and `burst` (true); a row of grouped units has `hot`, the ids in the red |
| `view()` | `pressure` (0 to 100), `valve`, `burst` on every machine that has a valve. For enemies `valve` reads false even when open. |
| events | `red` and `burst`, with `to`, `unit_type`, `owner`; `burst` also `radius` and `damage` |
| `stats()` | `pressure`: `opened`, `bursts` |
| trace `match_start`, summary | `pressure: true` |
| tools | `pressure` in `AiTools.EXTRAS`, exported as `tools_v2_pressure.json` |

The rules a model reads are written from the same file (`AiGameRules.pressure_reference`).

## The bots

`scripted_bot_v2.gd`, section "Overpressure". A bot opens what is cool and has work, and shuts it at the pressure in its knob
`valve` (easy 86, normal 72, hard 69, Warlord 78; 0: never opens one). So easy bots burst their own shops now and then, and the
Warlord goes to the edge. With `valve_vent` it sends a worker near by to a shop that got hot. Under fire it shuts a shop
earlier and opens none.

## Tests

`game/sim/selftest_pressure.gd` (run by `selftest_v2.gd`) and `game/ai/tests/test_pressure.gd`; by keys and clicks
`game/ui/dev/new_sides_check.gd -- --only=pressure`, the box in `game/ui/dev/seats_ui_check.gd -- --only=setup`.
