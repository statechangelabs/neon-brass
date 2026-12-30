extends SceneTree
## Puts every unit and building of every side on a map, through the sim and the WorldView as in a match, and names those that
## still wear an old model. A model in the folder is not yet a model in the game: on December 24 six kinds of building took
## a way through EntityVisual of their own and stayed as they were. Names on the command buttons are measured too.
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
	_names()
	_next()

## Every name that can stand on a command button, with its price or with what is missing for it, on the high and on the low
## button: nothing may be cut off or stand out of it.
func _names() -> void:
	var n := 0
	for side: String in sides:
		var names := {}                                  # name -> true if it is a research, which needs no building but its own
		for file in ["units", "buildings"]:
			var all: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/v2/%s.json" % file))
			for k: String in all:
				if all[k] is Dictionary and all[k].has(side):
					names[GameData.display_name(k, side)] = false
		for b in ["lab", "barracks", "factory", "depot", "hq"]:
			for t in GameData.researches(b, side):
				names[GameData.tech_name(str(t))] = true
		var needs := ["", "queue full", "pop 199/200", "max 12"]      # the reasons of GameScreen's _build_block, _train_block, _research_block
		for k in ["barracks", "factory", "lab", "depot"]:
			needs.append("needs " + GameData.display_name(k, side))
		for t in GameData.researches("lab", side):
			if bool(GameData.tech(str(t)).get("doctrine", false)):
				needs.append("needs " + GameData.tech_name(str(t)))
		for called: String in names:
			for tall in [47.0, 58.0]:
				for need: String in (["", "✓ done", "99%", "locked", "lab busy"] if names[called] else needs):
					var b := Button.new()
					b.theme = UiTheme.get_theme()
					root.add_child(b)
					MatchPanels.command(b, {"id": "train", "arg": "infantry", "label": called + "\n" + (need if need != "" else "200◆"), "enabled": need == ""}, side, Color.WHITE, tall)
					var high := 0.0
					for l: Label in b.find_children("*", "Label", true, false):
						var f := l.get_theme_font("font")
						high += l.custom_minimum_size.y - 2.0
						for line in l.text.split("\n"):
							if f.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, l.get_theme_font_size("font_size")).x > 141.0 - tall - 12.0:
								bad += 1
								print("cut off on a button of %d: %s (%s, %s)" % [int(tall), line, called, need])
					if high > tall:
						bad += 1
						print("too high for a button of %d: %s, %s (%.0f)" % [int(tall), called, need, high])
					n += 1
					b.free()
	print("%d buttons measured" % n)

## The streak of a shot is where the shot is and points along its way (#131).
func _shot(vfx: Vfx) -> void:
	for way: Vector3 in [Vector3(4, 0, 3), Vector3(-2, 0.4, 5), Vector3(0, -3, 0)]:
		var a := Vector3(20, 1, 12)
		vfx.bolt(a, a + way, Color.WHITE, "laser")
		var shot: Node3D = vfx.get_child(-1)
		var streak: Node3D = shot.get_child(0)
		if streak.global_position.distance_to(a) > 0.01 or streak.global_basis.x.normalized().distance_to(way.normalized()) > 0.01:
			bad += 1
			print("the streak of a shot is %.1f tiles away from it, or lies across its way" % streak.global_position.distance_to(a))
		shot.free()

## A house that hides somebody turns see-through, and the shop sign on its roof with it (#172). A sign that a battle has torn
## off lies in the street and stays as it is.
func _sign(world: WorldView) -> void:
	var with_sign := world._blocks.filter(func(b: Dictionary) -> bool: return b.has("sign"))
	if with_sign.is_empty():
		bad += 1
		print("no house on this map has a shop sign")
		return
	var b: Dictionary = with_sign[0]
	var box: AABB = b.box
	var who: EntityVisual = world.visuals.values().filter(func(v: EntityVisual) -> bool: return v.kind == "unit")[0]
	var was := who.global_position
	var behind := Vector3(box.get_center().x, 0, box.position.z - 0.4)
	world.cam.focus(Vector2(behind.x, behind.z))
	var faded := func() -> Array: return b.sign.map(func(m: MeshInstance3D) -> bool: return m.material_override in world._fade_mats.values())
	for torn in [false, true]:
		if torn:
			b.sign[0].reparent(world.vfx)
		who.global_position = behind
		world._update_tower_fade(0.1)
		var want := [not torn, true, true]
		if not b.faded or faded.call() != want:
			bad += 1
			print("a house turned see-through (%s): its sign and the two posts are see-through %s instead of %s" % [b.faded, faded.call(), want])
		who.global_position = Vector3(-50, 0, -50)
		world._update_tower_fade(WorldView.FADE_HOLD + 0.1)
		if b.faded or faded.call() != [false, false, false]:
			bad += 1
			print("the house stands again (%s), and its sign and posts are still see-through: %s" % [not b.faded, faded.call()])
	b.sign[0].reparent(world)
	who.global_position = was
	world.cam.focus(Vector2(19.0, 9.0))

func _next() -> void:
	if not worlds.is_empty():
		worlds[-1].queue_free()
	if worlds.size() >= sides.size():
		print("new look: %s" % ("every unit and building has its new model" if bad == 0 else "%d things are not right, see above" % bad))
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
	if frames == 2:
		_shot((worlds[-1] as WorldView).vfx)
		_sign(worlds[-1])
	if frames == (50 if out != "" else 3):
		if out != "":
			DirAccess.make_dir_recursive_absolute(out)
			root.get_viewport().get_texture().get_image().save_png("%s/all_%s.png" % [out, sides[worlds.size() - 1]])
		_next()
	return false
