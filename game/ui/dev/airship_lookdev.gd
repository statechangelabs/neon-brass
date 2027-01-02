extends SceneTree
## Fixed, repeatable Godot view of the three playable airships.
##   scripts/godot_offscreen.py --path game -s res://ui/dev/airship_lookdev.gd -- --out=/abs/folder

const SHIPS := [
	["airship_suits", Color(1.0, 0.22, 0.62), Vector3(13.0, Airship.ALT, 11.5)],
	["airship_hackers", Color(0.15, 0.95, 1.0), Vector3(19.5, Airship.ALT, 11.5)],
	["airship_caravan", Color(0.96, 1.0, 0.10), Vector3(26.0, Airship.ALT, 11.5)],
]

var out := ""
var world: WorldView
var ships: Array[Airship] = []

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out = arg.trim_prefix("--out=")
	if out.is_empty():
		printerr("missing --out=/absolute/folder")
		quit(2)
		return
	DirAccess.make_dir_recursive_absolute(out)
	var sim := Sim.new({"ruleset": "v2", "airships": true, "seed": 7, "map": "district_two",
		"players": [{"faction": "hackers"}, {"faction": "suits"}]})
	GameData.set_ruleset("v2")
	GameData.set_airships(true)
	world = WorldView.new()
	root.add_child(world)
	world.setup(sim._map_data, ["hackers", "suits"], -1, false)
	world.hours.hold = "night"
	world.cam.edge_scroll = false
	world.cam.keys_enabled = false
	var view := sim.view(-1)
	view.entities = (view.entities as Array).filter(func(e: Dictionary) -> bool: return e.kind != "unit")
	world.sync(view)
	for spec in SHIPS:
		var ship := Airship.make(spec[0], spec[1], world.vfx, world.marks)
		ship.position = spec[2]
		ship.rotation.y = 0.0
		world.add_child(ship)
		ships.append(ship)

	world.cam.dist = 22.0
	world.cam._target_dist = 22.0
	world.cam.focus(Vector2(19.5, 11.5))
	await _settle()
	_save("gameplay.jpg")

	world.cam.dist = 11.0
	world.cam._target_dist = 11.0
	for i in SHIPS.size():
		for j in ships.size():
			ships[j].visible = i == j
		var spec: Array = SHIPS[i]
		world.cam.focus(Vector2(spec[2].x, spec[2].z))
		await _settle()
		_save("close_%s.jpg" % spec[0].trim_prefix("airship_"))
	print("saved gameplay and three faction close-ups at ", out)
	world.free()
	ships.clear()
	quit(0)

func _settle() -> void:
	for i in 16:
		await process_frame
		RenderingServer.force_draw(false)
	RenderingServer.force_draw(false)

func _save(name: String) -> void:
	var path := out.path_join(name)
	var err := root.get_texture().get_image().save_jpg(path, 0.94)
	if err != OK:
		printerr("could not save ", path, ": ", err)
		quit(1)
	else:
		print("saved ", path)
