# Match setup

Play opens on a match you can start with Enter. Click either portrait to change sides or the name under it to change who plays. A model or bot profile opens its settings. The controller list comes from the seat picker, so another bot added to that list also appears on the matchup page.

- **Players & teams** sets the number of armies and who fights together. In a team game the two armies on the left fight the two on the right. The editor labels each player with their team.
- **Change map** shows the starts and, in Depth, the masts. A pool pick shows the battlefield for the current seed. A new map keeps its experiment label. The preview supplies the number of masts as soon as generation finishes.
- **Rules & speed** explains the available switches. The summary names the ones that are on and shows the speed. Switching to Rush hides Depth-only options and removes them from the match.
- **Done** or Escape returns to the summary. Tab and Shift-Tab move between controls. Use the arrow keys and Enter to pick from a list. Start Match is available on the detail pages too.

Online setup keeps its own path for creating, joining and finding a match. In particular the joining player does not choose the map or the other seat.

## Checking changes

The summary reads the controls on the detail pages. A shortcut selects the corresponding item and emits the same selection signal as the full picker. The map name displayed for a pool choice is a preview. The config still contains `pool`.

Run the pointer and keyboard check with a renderer in both looks. The config comparison needs a trusted earlier version of the setup script. The example compares against the joined 0.1.21 preview, including Overpressure.

```sh
scripts/godot_offscreen.py --audio-driver Dummy --path game --resolution 1280x720 -s res://ui/dev/setup_input.gd -- --look=foundry
scripts/godot_offscreen.py --audio-driver Dummy --path game --resolution 800x450 -s res://ui/dev/setup_input.gd -- --look=first
mkdir -p .graveyard
git show 16cb09fd7375aceaf033fc980d1dd28f70add07c:game/ui/match_setup.gd > .graveyard/previous-setup.gd
godot --headless --audio-driver Dummy --path game -s res://ui/dev/setup_parity.gd -- --look=first --baseline="$PWD/.graveyard/previous-setup.gd"
```

The comparison runs both scripts in memory with the same clock and seed, keeping the trace and replay names in the comparison. It checks serialized Variant bytes and unsorted JSON, and compares online rules and codes. The cases cover each control and the combinations of maps, seat counts, speeds and optional rules. They do not enumerate arbitrary text or all seeds.
