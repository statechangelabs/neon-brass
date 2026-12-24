extends SceneTree
## What does the dark line round people and machines cost? One picture full of units, the line switched on and off every
## twelve frames, so that whatever else the computer does hits both alike.
##   scripts/godot_offscreen.py --path game -s res://ui/dev/line_cost.gd -- --look=foundry
const EACH := 12
var world: WorldView
var n := 0
var last := 0
var times := [[], []]

func _initialize() -> void:
	var sim := Sim.new({"ruleset": "v2", "seed": 7, "map": "district_two", "players": [{"faction": "hackers"}, {"faction": "suits"}]})
	GameData.set_ruleset("v2")
	for i in 100:
		sim.debug_spawn(i % 2, ["infantry", "antiarmor", "tank", "raider", "siege"][(i / 2) % 5], 5.0 + (i % 14) * 1.7, 12.0 + (i / 14) * 1.6)
	world = WorldView.new()
	root.add_child(world)
	world.setup(sim._map_data, ["hackers", "suits"], -1, false)
	world.cam.edge_scroll = false
	world.cam.keys_enabled = false
	world.cam.dist = 24.0
	world.cam._target_dist = 24.0
	world.cam.focus(Vector2(16.0, 16.0))
	world.sync(sim.view(-1))
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0

func _process(_d: float) -> bool:
	n += 1
	var now := Time.get_ticks_usec()
	if n > 120:
		var on := ((n - 1) / EACH) % 2
		if (n - 1) % EACH >= 4:                  # the first frames after a switch belong to neither
			times[on].append((now - last) / 1000.0)
		if n % EACH == 0:
			var next := (n / EACH) % 2
			for m: ShaderMaterial in Foundry._mats.values():
				if float(m.get_shader_parameter("calm") if m.get_shader_parameter("calm") != null else 0.0) > 0.0 and not str(m.get_shader_parameter("color_tex").resource_path).contains("rifle"):
					m.next_pass = Foundry._line if next == 1 else null
	last = now
	if n >= 120 + EACH * 160:
		for i in 2:
			times[i].sort()
			print("line %s: median %.2f ms, quarter %.2f ms, %d frames" % ["on" if i == 1 else "off", times[i][times[i].size() / 2], times[i][times[i].size() / 4], times[i].size()])
		print("draw calls %d, triangles %d" % [RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME), RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)])
		return true
	return false
