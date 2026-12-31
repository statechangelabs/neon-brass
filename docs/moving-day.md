# Moving Day

Thursday in the [night shifts](night-shifts.md). Pick **Night shifts → Moving Day** or start it directly with `--shift=thursday`.

The Caravan is on a seeded Avenue, map `gen4-2-small-avenue-641927`. Its complete generated map is embedded in the shift spec, so the replay carries the ground the player saw. A surviving Crawler leaves Wednesday a pair of Outriders near the starting yard.

Walk the Hold to the fresh brass, or send the Flagship first to bring its gun across while the Hold keeps taking deliveries. Then settle both buildings at the new field. Caravan buildings follow their real street-width, path and settling rules; the shift checks their actual positions, not which key was pressed. The later beat brings guns to the roundabout and lets the Flagship cover the last delivery.

If the player waits or takes the other order, the deadlines move the course along. Losing the Flagship ends the shift with an immediate retry. A Hold settled at the new field sends Friday two Outriders.

```sh
godot --path game -- --shift=thursday
godot --headless --path game -s res://sim/selftest_scenarios.gd
```
