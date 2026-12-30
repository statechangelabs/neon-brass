# False reports

Select **False reports** in the offline Depth match setup. A grey outline with a clock marks where the enemy was last seen. The time beside it is the age of the sighting. A solid, team-coloured unit is in sight now, though its appearance can be misleading. On the minimap a little grey clock marks a unit report and an empty grey rectangle marks a remembered building.

An old sighting tells you where to send a scout. A unit could already have moved or died behind the fog. Its drawing fades over one minute, disappearing sooner if your side sees that spot or finds the unit again. Allies share sight. Buildings keep their age until checked, with no one-minute limit.

The option starts off. Use `"ruleset": "v2", "false_reports": true` in a local match config or pass `--ruleset=v2 --false-reports` to the game or runner. A replay carries that setting. Rush and online matches do not offer it.

## Reading a fight

The pink tank is firing. The grey Brassback on the right was last seen 27 seconds ago. Its dashed ring and clock mark the sighting. The empty square above its clock on the minimap is the remembered Security Lobby. The names belong to the side that was seen.

| [Foundry](reports/foundry.webp) | [First look](reports/first.webp) |
|---|---|
| ![Foundry fight with a tank report in the fog and a dated barracks](reports/foundry.webp) | ![The same fight and sightings in the first look](reports/first.webp) |

The pictures use a staged fight on `district_two`. To reproduce them, run `scripts/godot_offscreen.py --path game --audio-driver Dummy --fixed-fps 30 -s res://ui/dev/report_shots.gd -- --look=foundry --out=/absolute/folder --no-prewarm` and repeat with `--look=first`.

## A bluff beside a mast

Select a worker and place a sheet-metal tank or factory on explored ground. Both use the ordinary build command. One side can have six in all, including sites and queued builds.

| Build | Footprint | Brass | Construction |
|---|---|---:|---:|
| `decoy_tank` | 1×1 | 25 | 4 seconds |
| `decoy_factory` | 3×3 | 45 | 8 seconds |

Here the real machines stand on the left. A sweep shows what looks like another factory and a second Brassback on the right. The worker gets within three tiles, and the whole team sees the metal shells. Look for the amber crosses on the roofs and minimap.

| During the sweep | After inspection |
|---|---|
| [![Two Brassbacks and two factories in Foundry](decoys/foundry-before.webp)](decoys/foundry-before.webp) | [![The right pair exposed by a worker](decoys/foundry-after.webp)](decoys/foundry-after.webp) |
| [![The same pair in the first look](decoys/first-before.webp)](decoys/first-before.webp) | [![The metal shells and amber crosses in the first look](decoys/first-after.webp)](decoys/first-after.webp) |

Lamplighter light also exposes a disguise. One hit reveals it to the attacker and knocks it down. A shell cannot drive, fire, train, grant population or vision, light territory, capture a mast or keep a defeated side in play. It leaves no wreck and gives no kill or value credit. A neutral mast staying neutral beside an apparent tank is a clue.

New tanks and tank shells face the map centre from their starting ground. A passing unit can push either one aside without changing its heading. Watch for a tank turning to engage, chasing or firing. Those are [fair tells](false-reports.md#fair-tells).

Your worker can leave the factory shell after eight seconds. Until the other side inspects it, the health, construction bar and completion cue they see follow the ordinary factory's build time. A worker still standing idle at the site appears to finish that job.

## What players know

The [observation contract](spec-v2.md#7-observation-additions-v2-only-v1-unchanged) separates current enemies, remembered buildings and unit reports. A report carries the unit's id, type, owner, last coordinates and the tick of that sighting. The state text can say “Reports, not in sight now: tank 41 at (30,22) 25 s ago.” A report gives no current health, orders or evidence of survival.

Scripted commanders use reported army units at full value for the first 20 seconds and half value for the remaining 40. The estimate follows the report even if the bot was between decisions when the enemy went by. A reported id cannot be targeted. The recorded observation keeps the same information a seat received. Comparisons to actual positions and deaths belong in a separate world file reconstructed after the match.

When affordable, a scripted commander can put a decoy beside a guarded mast. On approach it can send a rifleman to check a suspected tank or factory. This uses the same visible contacts and reports that a human or a model gets. A rival's live orders would give a bluff away, so opposing thinking cards stay hidden in this mode.

## Checks

Run `godot --headless --path game -s res://sim/selftest_reports.gd` for visibility, shared vision, hidden movement and death, command results, bot estimates, expiry and state hashes. To compare disabled play with an older build, run the same `game/sim/dev/report_bytes.gd` script on both builds with an absolute output filename after `--`. Compare the files with `cmp`. The optional second argument `off` sets the option explicitly to false.

Run `res://sim/selftest_decoys.gd` the same way for the paired real and imitation checks. The UI fixture `res://ui/dev/decoy_shots.gd` takes the same flags as the report pictures above and also exercises the worker buttons and placement. The headless fixture `res://sim/dev/decoy_match.gd -- /absolute/output` makes a replay and trace from two worker orders and a scripted sweep.
