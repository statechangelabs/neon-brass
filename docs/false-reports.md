# False reports

A report tells you where an enemy was. Even a fresh sighting can be a bluff. A worker can put up a sheet-metal tank beside a mast or make a street look like the start of a factory district.

This is the [original design](https://github.com/statechangelabs/neon-brass/pull/185) updated with the rules and tests. See the [player guide and pictures](reports.md) for both looks. The option starts off and applies only to offline Depth. In an [online game](online.md) both computers run the full simulation and know every order, including the name of a disguise.

## Rules

| What happens | What a seat knows |
|---|---|
| Lose sight of a unit | Its last position and age stay on the map for 60 seconds. Seeing the unit again or checking the spot clears the report. Remembered buildings have ages but no time limit. |
| Build | A worker can build a tank shell for 25 brass in four seconds or a factory shell for 45 in eight. The six per seat include sites and queued orders. The builder and allies know the truth. |
| Inspect | A unit with sight within three tiles or Lamplighter light exposes the shell to its team. A Suits sweep gives sight alone. |
| Hit | A single hit exposes and destroys the shell. It leaves no wreck and grants no kill or value credit. |
| Count forces | A shell gives no population, sight or light. It cannot capture a mast or keep a defeated seat in play. |

## Fair tells

**Watch what happens when a target comes close.** A real tank can turn to aim, chase and fire. A shell cannot do any of those things. A real tank can survive a hit and smoke when badly damaged. A shell falls on the first hit. A factory shell never turns out a unit. A mast can stay neutral next to a supposed tank. These are clues a player can act on. Only inspection, light or a hit changes what the game calls the object.

**Stillness alone tells you little.** A newly spawned tank and a new shell face the map centre from their starting ground. They keep that angle when nudged. A parked tank has no idle turret sweep or damage smoke at full health. A distant enemy in sight can be outside the range where it starts to engage. The same idle model runs in both cases.

**Try walking past it.** While the worker builds, the site stays fixed. Once finished, the shell yields to traffic like a parked tank. The worker passing it also feels the same push. Gathering workers pass through both. A shell cannot drive under its own power. The simulation uses the same integer positions for the screen, model observations and replay.

## What a decoy must not give away

The watching seat gets the apparent type in its visible enemies, known buildings, reports, threats and events. It gets the same health, progress, cold Overpressure gauge, minimap symbol, sound, selection panel and command replies as for the real thing. This extends to the path of an attacking unit and the priority an airship gives a bombing target. The public construction clock for a factory follows its faction's ordinary factory even after the builder has finished the shell.

[The simulation checks](../game/sim/selftest_decoys.gd) compare a real object with its imitation for each faction. The idle pair runs for 2,400 ticks through sight, fog, report expiry and renewed sight. Then a worker crosses in front of both tanks, followed by a target coming into range. [The screen checks](../game/ui/dev/decoy_shots.gd) exercise two minutes of idle animation, selection and inspection in each look.

## What a model sees

The [observation contract](spec-v2.md#7-observation-additions-v2-only-v1-unchanged) adds `reports` and one line of last sightings. Each report carries the id, apparent type, owner, last position and tick. The two new values on the build tool are `decoy_tank` and `decoy_factory`. Scripted commanders count reported forces at full strength for 20 seconds, then half strength for 40. They can post a shell by a guarded mast or send a rifleman to inspect a contact.

## The match record

The trace contains the observation the seat received. The separate world record reconstructs what was true after the game using the replay. An id survives in a report even when the unit has died. The simulation never reuses an id. Reports and discoveries change in `step()` and count in the state hash. The `found_out` event records the seat, id and tick of discovery.

New matches with the option on record `false_reports_version: 2`. Earlier recordings without the version keep their fixed shells. Ordinary games add no field.

The one-minute lifetime and the cost of bluffing beside a mast remain balance questions for all five factions.
