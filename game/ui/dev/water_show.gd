extends SceneTree
## Dev pictures of canals and basins (docs/new-look.md): a made map with a few units at the bank, in several lights.
##   scripts/godot_offscreen.py --fixed-fps 30 --path game -s res://ui/dev/water_show.gd -- --look=foundry --out=/abs/folder \
##       --map=new-canals-5531 [--view=x,y,distance]... [--lights=night,rain,grey]
## Without --view it goes to the middle of the largest water, near and far.
var out := ""
var map_name := "new-canals-5531"
var views: Array = []
var lights: PackedStringArray = ["rain"]
var sim: Sim
var world: WorldView
var n := 0
var shot := 0

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="): out = a.substr(6)
		elif a.begins_with("--map="): map_name = a.substr(6)
		elif a.begins_with("--lights="): lights = a.substr(9).split(",")
		elif a.begins_with("--view="):
			var f := a.substr(7).split_floats(",")
			views.append(Vector3(f[0], f[1], f[2]))
	DirAccess.make_dir_recursive_absolute(out)
	sim = Sim.new({"ruleset": "v2", "seed": 7, "map": map_name, "players": [{"faction": "hackers"}, {"faction": "suits"}]})
	GameData.set_ruleset("v2")
	var rows: Array = sim._map_data.tiles
	var best := Vector2(10, 10)
	var most := -1
	for y in range(8, rows.size() - 8, 2):
		for x in range(8, (rows[0] as String).length() - 8, 2):
			var c := 0
			for j in range(-7, 8):
				c += (rows[y + j] as String).substr(x - 7, 15).count("=")
			if c > most:
				most = c
				best = Vector2(x, y)
	if views.is_empty():
		views = [Vector3(best.x, best.y, 15.0), Vector3(best.x, best.y + 4.0, 30.0)]
	var placed := 0
	for r in range(2, 14):                    # some who stand at the bank and cannot cross
		for d in 16:
			var p: Vector2 = (Vector2(best.x, best.y) + Vector2.from_angle(TAU * d / 16.0) * r).floor()
			if placed < 14 and str(rows[int(p.y)])[int(p.x)] == "." and "=" in str(rows[int(p.y)]).substr(maxi(int(p.x) - 1, 0), 3):
				sim.debug_spawn(placed % 2, ["infantry", "tank", "antiarmor"][placed % 3], p.x + 0.5, p.y + 0.5)
				placed += 1
	print("water: ", most, " tiles near ", best, ", ", placed, " units at the bank")
	world = WorldView.new()
	root.add_child(world)
	world.setup(sim._map_data, ["hackers", "suits"], -1, false)
	world.cam.edge_scroll = false
	world.cam.keys_enabled = false
	world.sync(sim.view(-1))

func _process(_d: float) -> bool:
	n += 1
	if shot >= views.size() * lights.size():
		return true
	var v: Vector3 = views[shot / lights.size()]
	world.cam.dist = v.z
	world.cam._target_dist = v.z
	world.cam.focus(Vector2(v.x, v.y))
	if world.hours:
		world.hours.hold = lights[shot % lights.size()]
	if n > 50 and (n - 50) % 14 == 0:
		root.get_viewport().get_texture().get_image().save_jpg("%s/%s_%d_%s.jpg" % [out, map_name, shot / lights.size(), lights[shot % lights.size()]], 0.9)
		shot += 1
	return false
