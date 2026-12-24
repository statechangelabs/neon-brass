extends SceneTree
## Regenerates res://ai/tools.json (spec §15), res://ai/tools_v2.json (docs/spec-v2.md §8),
## res://ai/tools_v2_mechs.json (v2 with the mechs setting, docs/mechs.md), res://ai/tools_v2_seats.json (v2 with more
## than two seats or allies, docs/seats.md) and the two _air.json files (with airships, docs/airships.md) from the single
## table in ai/tools.gd.
##   godot --headless --path game -s res://ai/dev/export_tools.gd
## ai/tests/test_tools.gd, test_tools_v2.gd and test_mechs.gd fail if a checked-in file drifts from the table.

const Tools = preload("res://ai/tools.gd")


func _initialize() -> void:
	for v in [["v1", false, false, false], ["v2", false, false, false], ["v2", true, false, false], ["v2", false, true, false],
			["v2", false, false, true], ["v2", false, true, true]]:
		var f := FileAccess.open(Tools.tools_path.callv(v), FileAccess.WRITE)
		f.store_string(Tools.tools_json.callv(v))
		f.close()
		print("wrote %s (%d tools)" % [Tools.tools_path.callv(v), Tools.table.callv(v).size()])
	quit(0)
