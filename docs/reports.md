# Reports

Select **Reports** in the offline Depth match setup. A grey outline with a clock marks where the enemy was last seen. The time beside it is the age of the sighting. A solid, team-coloured unit is in sight now. On the minimap a little grey clock marks a unit report and an empty grey rectangle marks a remembered building.

An old sighting tells you where to send a scout. A unit could already have moved or died behind the fog. Its drawing fades over one minute, disappearing sooner if your side sees that spot or finds the unit again. Allies share sight. Buildings keep their age until checked, with no one-minute limit.

The option starts off. Use `"ruleset": "v2", "false_reports": true` in a local match config or pass `--ruleset=v2 --false-reports` to the game or runner. A replay carries that setting. Rush and online matches do not offer it.

## Reading a fight

The pink tank is firing. The grey Brassback on the right was last seen 27 seconds ago. Its dashed ring and clock mark the sighting. The empty square above its clock on the minimap is the remembered Security Lobby. The names belong to the side that was seen.

| [Foundry](reports/foundry.webp) | [First look](reports/first.webp) |
|---|---|
| ![Foundry fight with a tank report in the fog and a dated barracks](reports/foundry.webp) | ![The same fight and sightings in the first look](reports/first.webp) |

The pictures use a staged fight on `district_two`. To reproduce them, run `scripts/godot_offscreen.py --path game --audio-driver Dummy --fixed-fps 30 -s res://ui/dev/report_shots.gd -- --look=foundry --out=/absolute/folder --no-prewarm` and repeat with `--look=first`.

## What players know

The [observation contract](spec-v2.md#7-observation-additions-v2-only-v1-unchanged) separates current enemies, remembered buildings and unit reports. A report carries the unit's id, type, owner, last coordinates and the tick of that sighting. The state text can say “Reports, not in sight now: tank 41 at (30,22) 25 s ago.” A report gives no current health, orders or evidence of survival.

Scripted commanders use reported army units at full value for the first 20 seconds and half value for the remaining 40. The estimate follows the report even if the bot was between decisions when the enemy went by. A reported id cannot be targeted. The recorded observation keeps the same information a seat received. Comparisons to actual positions and deaths belong in a separate world file reconstructed after the match.

## Checks

Run `godot --headless --path game -s res://sim/selftest_reports.gd` for visibility, shared vision, hidden movement and death, command results, bot estimates, expiry and state hashes. To compare disabled play with an older build, run the same `game/sim/dev/report_bytes.gd` script on both builds with an absolute output filename after `--`. Compare the files with `cmp`. The optional second argument `off` sets the option explicitly to false.
