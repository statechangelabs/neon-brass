extends SceneTree
## Is a waiting crowd readable? Twenty four soldiers and four machines stand on a few tiles beside a house. Measured: how far
## each drawn figure is from its nearest neighbor and from its real place, whether one stands in a wall, how long a tick takes.
##   godot --headless --path game -s res://ui/dev/crowd_check.gd -- --look=foundry
##   scripts/godot_offscreen.py ... -- --look=foundry --out=/abs/folder      saves the heap as the sim has it, then the formation
var out := ""
var sim: Sim
var world: WorldView
var frames := 0
var before := ""

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="): out = a.substr(6)
	sim = Sim.new({"ruleset": "v2", "seed": 7, "map": "district_two", "players": [{"faction": "suits"}, {"faction": "hackers"}]})
	GameData.set_ruleset("v2")
	for s in 2:
		for i in 24:
			sim.debug_spawn(s, "infantry" if i % 4 else "antiarmor", 13.6 + s * 9.0 + (i % 5) * 0.45, 14.2 - s * 1.8 + (i / 5) * 0.45)
		for i in 4:
			sim.debug_spawn(s, "tank" if i % 2 else "siege", 14.0 + s * 9.0 + (i % 2) * 0.9, 13.4 - s * 1.8 + (i / 2) * 0.9)
	world = WorldView.new()
	root.add_child(world)
	world.setup(sim._map_data, ["suits", "hackers"], -1, false)
	world.cam.edge_scroll = false
	world.cam.dist = 19.0
	world.cam._target_dist = 19.0
	world.cam.focus(Vector2(19.0, 13.0))
	if world.hours:
		world.hours.hold = "night"
	world.sync(sim.view(-1))
	for id in world.visuals:
		world.visuals[id].drift = Vector2.ZERO

## `real`: where the sim has them, at the same moment.
func _measure(what: String, real := false) -> String:
	var at := []
	var far := 0.0
	var walls := 0
	for id in world.visuals:
		var v: EntityVisual = world.visuals[id]
		if v.kind == "unit" and v.type in ["infantry", "antiarmor"]:
			at.append(v._cur if real else v.position)
			far = maxf(far, v.drift.length())
			if not world.crowd._free(Vector2(v.position.x, v.position.z)) and v.drift != Vector2.ZERO:
				walls += 1
	var near := []
	for i in at.size():
		var best := 1e9
		for j in at.size():
			if i != j:
				best = minf(best, (at[i] as Vector3).distance_to(at[j]))
		near.append(best)
	near.sort()
	return "%s: nearest neighbor median %.2f, closest %.2f tiles; furthest from its place %.2f; in a wall %d" % [what, near[near.size() / 2], near[0], far, walls]

func _process(_d: float) -> bool:
	frames += 1
	if frames == 30:
		_save("heap")
	if frames >= 30 and frames % 3 == 0:
		sim.step()
		var t := Time.get_ticks_usec()
		world.sync(sim.view(-1))
		if frames == 60:
			print("a tick of drawing, all of it: %.2f ms with %d things" % [(Time.get_ticks_usec() - t) / 1000.0, world.visuals.size()])
		t = Time.get_ticks_usec()
		world.crowd.solve()
		if frames == 60:
			print("of it the crowd: %.2f ms" % ((Time.get_ticks_usec() - t) / 1000.0))
	if frames == 330:
		print(_measure("as the sim has them", true))
		print(_measure("as they are drawn"))
		_save("formation")
		return true
	return false

func _save(name: String) -> void:
	if out != "":
		DirAccess.make_dir_recursive_absolute(out)
		root.get_viewport().get_texture().get_image().save_png("%s/%s.png" % [out, name])
