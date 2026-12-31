# Last Ferry

[See the match in pictures.](last-ferry-pictures.md)

Tuesday on the [night shift](night-shifts.md). Pick **Night shifts → Last Ferry** on the title screen, or take the ferry straight from Monday’s result, win or lose. Both nights remain available. A first-time player can still take Monday’s invitation or walk past it.

One post is missing on the causeway. Build in the gap and the far lamp comes back on. Hire the watch at the Guildhall and send it down to the ferry steps. Lamplighters heal and shoot harder in their own light.

When the pipe breaks, a Wick has two ways to put the quay back on the mains. A replacement lamp is cheap. A Gasholder takes longer but makes its own light. Watch the signal when the yard shuts off. The boat follows the crossing clock. The jetty signal reads the light at the landing. Neither changes the simulation. The crew’s advantage comes from the [actual light rules](lamplighters.md).

## The handoff

A Rig Shop still standing when Monday ends sends over the price of one lamp. The title screen remembers that one fact. The game writes the brass and the line about the crate into Tuesday’s starting scenario, so replaying it does not depend on local progress. Starting Tuesday directly with no earlier result costs nothing.

## Running the preview

```sh
godot --headless --path game --import
godot --path game -- --shift=ferry
godot --headless --path game -s res://sim/selftest_scenarios.gd
python3 scripts/godot_offscreen.py --audio-driver Dummy --path game --resolution 1600x900 -s res://ui/dev/shift_check.gd -- --look=foundry --ferry --island
python3 scripts/godot_offscreen.py --audio-driver Dummy --path game --resolution 1280x720 -s res://ui/dev/shift_check.gd -- --look=first --ferry --clumsy
```

The input check uses the lamp unless given `--island`. Add `--out=/absolute/folder` for pictures. Use `--ferry --loss` for a one-hit Gasworks, or `--continue` without `--ferry` to play Monday and take the handoff.

## What the choice changes

On seed 7, we sent the watch to the same spot and gave the same hiring orders on both routes. The light went out after the first cut in both games. At the second cut the lamp route went dark again. The crew had to put the yard post back. The independent supply kept the far lamp burning.

| Route | Time at the tally | Accepted actions | Replay hash |
|---|---|---|---|
| Replace the post | 08:37 | 13 | `000000003ee30fb3` |
| Build a Gasholder | 08:44 | 12 | `0000000075d2ada0` |
| Miss the miners, abandon the frame, miss the landing and recover | 09:48 | 15 | `00000000f04b7131` |

The separate idle run reached morning at 12:00. A hurried player reached it at 08:01. The one-hit loss fixture starts the Gasworks on its last point of health, so the clock on that particular loss reads 00:00.
