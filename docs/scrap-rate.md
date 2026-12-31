# Scrap Rate

Wednesday in the [night shifts](night-shifts.md). Pick **Night shifts → Scrap Rate** or start it directly with `--shift=wednesday`.

The map is Canal Cross. The first Crawler is caught in a breakdown; its wreck leaves brass where it stood. The other cart can go into the open and shorten the Pickers’ walk, or stay behind the wall while they carry the load farther. A Crawler still standing at daybreak sends road hands to Thursday.

The shift uses Breakers’ real Crawler, wreck and worker rules. The early cart has one point left so its failure is visible and deterministic. Right-click the wreck with the Pickers; the step counts brass they actually deposit from that Crawler wreck. If the wreck rusts away first, the prompt changes and the shift continues to daybreak. Losing the yard ends the shift with an immediate retry.

```sh
godot --path game -- --shift=wednesday
godot --headless --path game -s res://sim/selftest_scenarios.gd
```

The script and pictures for the other new nights are in [the five-night overview](night-shifts.md).
