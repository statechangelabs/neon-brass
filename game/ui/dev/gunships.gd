extends SceneTree
## Dev picture: both gunships over the real street, near enough to see their guns.
##   scripts/godot_offscreen.py --path game -s res://ui/dev/gunships.gd -- --look=foundry --out=/abs/folder [--lights=dusk,night] [--dist=13]
var world: WorldView
var out := ""
var dist := 13.0
var lights := ["night"]
var frames := 0
var shot := 0

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="): out = a.substr(6)
		elif a.begins_with("--dist="): dist = float(a.substr(7))
		elif a.begins_with("--lights="): lights = Array(a.substr(9).split(","))
	DirAccess.make_dir_recursive_absolute(out)
	var sim := Sim.new({"ruleset": "v2", "seed": 7, "map": "district_two", "players": [{"faction": "hackers"}, {"faction": "suits"}]})
	GameData.set_ruleset("v2")
	sim.debug_spawn(0, "barracks", 14, 5)
	world = WorldView.new()
	root.add_child(world)
	world.setup(sim._map_data, ["hackers", "suits"], -1, false)
	var v := sim.view(-1)
	v.entities = (v.entities as Array).filter(func(e: Dictionary) -> bool: return e.kind != "unit")
	world.sync(v)
	world.cam.edge_scroll = false
	world.cam.keys_enabled = false
	world.cam.dist = dist
	world.cam._target_dist = dist
	world.cam.focus(Vector2(14.0, 9.6))
	for s in [["airship_suits", Color(1.0, 0.22, 0.62), Vector3(15.6, Airship.ALT, 9.6), 205.0], ["airship_hackers", Color(0.15, 0.95, 1.0), Vector3(11.6, Airship.ALT, 12.6), -28.0]]:
		var a := Airship.make(s[0], s[1], world.vfx, world.marks)
		world.add_child(a)
		a.position = s[2]
		a.rotation.y = deg_to_rad(s[3])

func _process(_d: float) -> bool:
	frames += 1
	if frames == 120 + shot * 40 and shot < lights.size() and world.hours:
		world.hours.hold = lights[shot]
	if frames == 154 + shot * 40:
		root.get_viewport().get_texture().get_image().save_png("%s/gunships_%s.png" % [out, lights[shot]])
		shot += 1
		if shot >= lights.size():
			print("saved gunships")
			return true
	return false
