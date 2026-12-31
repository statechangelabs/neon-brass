# First shift

A guided first match for #31. The city gives you one street to hold until morning. Start it from the optional invitation on the title screen, the permanent **Night shifts** entry, or `--shift`. Leave through the match menu at any time.

## The ten minutes

| Beat | Your move | What you see | If you take another route |
|---|---|---|---|
| [Night shift](screens/first-shift/01-dig.webp) | Box the Tinkers and right-click brass. | Loads reach the Den and the brass tally climbs. | Idle hands start digging after a minute. |
| [More hands](screens/first-shift/02-hands.webp) | Hire a Tinker at the Den. | A new worker heads for the brass. | Skip the hire and the shift goes on. |
| [A shop](screens/first-shift/03-shop.webp) | Pick a Tinker and place a Rig Shop. | The frame fills in and the shop lights up. | The crew finishes an abandoned site or buys a shop with the brass on hand. |
| [A crew](screens/first-shift/04-crew.webp) | Queue Cutouts at the shop. | Boots on the ground count toward the crew. | Neighbors fill the gaps. |
| [The street](screens/first-shift/05-street.webp) | Select the crew and right-click the gold ring on the minimap. | The first fighter inside the ring brings the riders. | Stay home and the riders still come. |
| [Engines](screens/first-shift/06-hold.webp) | Meet the scouts together. | The bar fills as riders fall or withdraw. | Survivors turn back. You can hire again. |
| [Something hisses](screens/first-shift/07-brace.webp) | Hire before the boiler goes. A Tinker can also put a Spark Coil by the Den. | The clock runs down as the boiler strains. | The next attack comes on schedule. |
| [The boiler](screens/first-shift/08-boiler.webp) | The shop fails. Fall back to the Den or fight in the street. | The Den fires and the second wave thins. | The Den fights even if the crew is gone. |
| [Make do](screens/first-shift/09-mend.webp) | Restore production and replace the fallen. | A working shop and a fresh crew buy one more stand. | A spare shop counts. Neighbors can help again. |
| [Last of them](screens/first-shift/10-dawn.webp) | Keep the Den standing through the final rush. | Morning, a tally, and a choice to play again or face the Suits in a full match. | Lose the Den at any time and you can retry immediately. |

The shift uses the Depth rules and the [scenario runner](scenarios.md). Each beat reads the state of the street, so early orders count. Each has a deadline. A crew with no workers and no money to hire gets two volunteers. Even an untouched shift reaches an ending.

[The street in the first look](screens/first-shift/first-look.webp) · [Morning](screens/first-shift/11-morning.webp) · [Lights out](screens/first-shift/lost.webp)

## Playing and testing it

First Shift uses a human seat and the scripted attackers in [the shift file](../game/data/shifts/first_shift.json). The [title screen](screens/first-shift/00-menu.webp) remembers an answer when you take the shift, choose **Not now**, or start another match. Settings and credits leave the invitation alone.

The oldest working shop takes the boiler failure. In the original rules the shop collapses and refunds its queue. With Overpressure installed, the launch config enables it. Selecting the shop during the warning shows how to work faster, close the valve and vent it. The scripted pipe failure uses the same burst, blast and temporary shutdown as other machines. If the shop is gone already, a pipe under the Den gives way instead. A replay carries its original choice of rules.

```sh
godot --path game -- --shift
godot --headless --path game -s res://sim/selftest_scenarios.gd
python3 scripts/godot_offscreen.py --audio-driver Dummy --path game --resolution 1600x900 -s res://ui/dev/shift_check.gd -- --look=foundry
python3 scripts/godot_offscreen.py --audio-driver Dummy --path game --resolution 1280x720 -s res://ui/dev/shift_check.gd -- --look=first --invite
```

The input check starts from the menu, plays through the viewport, verifies the replay checkpoints and picks the next match. Use `--invite` to accept the invitation and right-click the minimap. Otherwise it declines, uses the permanent entry and orders an attack-move with a left click. Add `--loss` for a last-hit attack on the Den and the retry button, or `--out=/absolute/folder` to keep pictures.

Each human command is written immediately with zero step reward. There is no open decision to receive the terminal reward. The trace records it once in `match_end.returns`, which the validator checks against the outcome for that seat. The same applies to a remote peer on the immediate command path. The scripted opponent still has decision intervals and a terminal reward on its last decision.
