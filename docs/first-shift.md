# First shift

A guided first match for #31. The city gives you one street to hold until morning. Start it from the optional invitation on the title screen, the permanent First Shift entry, or `--shift`. Leave through the match menu at any time.

## The ten minutes

| Beat | Your move | What you see | If you take another route |
|---|---|---|---|
| Night shift | Box the Tinkers and right-click brass. | Loads reach the Den and the brass tally climbs. | Idle hands start digging after a minute. |
| More hands | Hire a Tinker at the Den. | A new worker heads for the brass. | Skip the hire and the shift goes on. |
| A shop | Pick a Tinker and place a Rig Shop. | The frame fills in and the doors open. | The crew finishes an abandoned site or buys a shop with the brass on hand. |
| A crew | Queue Cutouts at the shop. | Boots on the ground count toward the crew. | Neighbors fill the gaps. |
| The street | Send the crew into the marked gap between the houses. | The first fighter inside the ring brings the riders. | Stay home and the riders still come. |
| Engines | Meet the scouts together. | The rider count falls with each kill. | Survivors turn back. You can hire again. |
| Something hisses | Reinforce or put a Spark Coil by the Den. | The clock runs down as the boiler strains. | The next attack comes on schedule. |
| The boiler | The shop fails. Fall back to the Den or fight in the street. | The Den fires and the second wave thins. | The Den fights even if the crew is gone. |
| Make do | Restore production and replace the fallen. | A working shop and a fresh crew buy one more stand. | A spare shop counts. Neighbors can help again. |
| Last of them | Keep the Den standing through the final rush. | Morning, a tally, and a choice to play again or face the Suits in a full match. | Lose the Den at any time and you can retry immediately. |

The shift uses the Depth rules and the [scenario runner](scenarios.md). Each beat reads the state of the street, so early orders count. Each has a deadline. A crew with no workers and no money to hire gets two volunteers. Even an untouched shift reaches an ending.

## Playing and testing it

First Shift uses a human seat and the scripted attackers in [the shift file](../game/data/shifts/first_shift.json). The title screen remembers an answer when you take the shift, choose **Not now**, or start another match. Settings and credits leave the invitation alone.

The oldest working shop takes the boiler failure. In the original rules the shop collapses and refunds its queue. With Overpressure installed, the launch config enables it. Selecting the shop during the warning shows how to work faster, close the valve and vent it. The scripted pipe failure uses the same burst, blast and temporary shutdown as other machines. If the shop is gone already, a pipe under the Den gives way instead. A replay carries its original choice of rules.

```sh
godot --path game -- --shift
godot --headless --path game -s res://sim/selftest_scenarios.gd
python3 scripts/godot_offscreen.py --audio-driver Dummy --path game --resolution 1600x900 -s res://ui/dev/shift_check.gd -- --look=foundry
python3 scripts/godot_offscreen.py --audio-driver Dummy --path game --resolution 1280x720 -s res://ui/dev/shift_check.gd -- --look=first --invite
```

The input check starts from the menu, plays through the viewport, verifies the replay checkpoints and picks the next match. Use `--invite` to accept the invitation directly and target the street from the minimap. Otherwise it declines the invitation and uses the permanent entry. Add `--loss` for a last-hit attack on the Den and the retry button, or `--out=/absolute/folder` to keep pictures.
