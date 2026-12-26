extends SceneTree
## Puts every unit and building of every side on a map, through the sim and the WorldView as in a match, and names those that
## still wear an old model. A model in the folder is not yet a model in the game: on December 24 six kinds of building took
## a way through EntityVisual of their own and stayed as they were.
##   godot --headless --path game -s res://ui/dev/new_look_check.gd -- --look=foundry
##   scripts/godot_offscreen.py --path game -s res://ui/dev/new_look_check.gd -- --look=foundry --out=/abs/folder    (with a picture)
var out := ""
var sides: Array = []
var worlds: Array = []
var frames := 0
var bad := 0

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="): out = a.substr(6)
	GameData.set_ruleset("v2")
	var known := ["hackers", "suits"]
	for s in ["breakers", "lamplighters", "caravan"]:
		if FileAccess.get_file_as_string("res://data/v2/units.json").contains("\"%s\"" % s):
			known.append(s)
	sides = known
	for shape in UiTheme.POINTS:
		var c := load(UiTheme.BRASS_CURSORS + shape + ".png") as Texture2D
		if c == null or c.get_image() == null or c.get_size() != Vector2(40, 40):
			bad += 1
			print("mouse cursor missing or of the wrong size: ", shape)
	_next()

func _next() -> void:
	if not worlds.is_empty():
		worlds[-1].queue_free()
	if worlds.size() >= sides.size():
		print("new look: %s" % ("every unit and building has its new model" if bad == 0 else "%d still wear an old one" % bad))
		quit(0 if bad == 0 else 1)
		return
	var side: String = sides[worlds.size()]
	var sim := Sim.new({"ruleset": "v2", "seed": 7, "map": "district_two", "airships": true, "players": [{"faction": side}, {"faction": side}]})
	var units: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/v2/units.json"))
	var builds: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/v2/buildings.json"))
	var x := 16.0
	for k: String in units:
		if units[k] is Dictionary and units[k].has(side) and k != "_doc":
			sim.debug_spawn(0, k, x, 12.5)
			x += 2.2
	var bx := 14
	var by := 2
	for k: String in builds:
		if builds[k] is Dictionary and builds[k].has(side) and k != "hq":
			var w := int(builds[k].get("size", [3, 3])[0]) if builds[k].get("size") is Array else int(builds[k].get("size", 3))
			if bx + w > 33:
				bx = 14
				by += 4
			sim.debug_spawn(0, k, bx, by)
			bx += w + 1
	var world := WorldView.new()
	root.add_child(world)
	world.setup(sim._map_data, [side, side], -1, false)
	world.cam.edge_scroll = false
	world.cam.dist = 21.0
	world.cam._target_dist = 21.0
	world.cam.focus(Vector2(19.0, 9.0))
	world.sync(sim.view(-1))
	worlds.append(world)
	var old := []
	var n := 0
	for id in world.visuals:
		var v: EntityVisual = world.visuals[id]
		if v.owner_id != 0:
			continue
		n += 1
		if v._foundry == null and v.get("airship") == null:
			old.append(v.type)
	bad += old.size()
	print("%s: %d kinds, old: %s" % [side, n, ", ".join(old) if not old.is_empty() else "none"])
	frames = 0

func _process(_d: float) -> bool:
	frames += 1
	if frames == (50 if out != "" else 3):
		if out != "":
			DirAccess.make_dir_recursive_absolute(out)
			root.get_viewport().get_texture().get_image().save_png("%s/all_%s.png" % [out, sides[worlds.size() - 1]])
		_next()
	return false
