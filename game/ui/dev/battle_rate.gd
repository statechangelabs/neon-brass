extends SceneTree
## The frame rate of a battle, live: 24 against 24 with two houses, everything burning, from the fifth second on for fifteen seconds,
## without a limit. Worth something only on a computer that has nothing else to do.
##   scripts/godot_offscreen.py --path game -s res://ui/dev/battle_rate.gd -- [--look=first] [--hours=rain]
var sim: Sim
var world: WorldView
var n := 0
var last := 0
var t := 0.0
var acc := 0.0
var seen := 0
var times: Array = []

func _initialize() -> void:
	sim = Sim.new({"ruleset": "v2", "seed": 7, "map": "district_two", "players": [{"faction": "hackers"}, {"faction": "suits"}]})
	GameData.set_ruleset("v2")
	var kinds := ["infantry", "antiarmor", "tank", "infantry", "raider", "siege", "infantry", "tank"]
	var men := [[], []]
	for i in 48:
		var side := i % 2
		var k := i / 2
		men[side].append(sim.debug_spawn(side, kinds[k % 8], 9.0 + (k % 4) * 1.3 + side * 8.0, 9.0 + (k / 4) * 1.4))
	sim.debug_spawn(1, "factory", 16, 6)
	sim.debug_spawn(0, "barracks", 12, 5)
	for side in 2:
		for i in 24:
			sim.submit(side, {"tool": "attack_move", "units": [men[side][i]], "x": 11.0 if side == 1 else 19.0, "y": 8.0 + (i % 10)})
	world = WorldView.new()
	root.add_child(world)
	world.setup(sim._map_data, ["hackers", "suits"], -1, false)
	world.cam.edge_scroll = false
	world.cam.keys_enabled = false
	world.cam.dist = 21.0
	world.cam._target_dist = 21.0
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0

func _process(_d: float) -> bool:
	n += 1
	world.cam.focus(Vector2(15.0, 12.0))
	var now := Time.get_ticks_usec()
	if n < 30:
		if n == 1:
			world.sync(sim.view(-1))
		seen = sim.tick
		last = now
		return false
	var dt := minf((now - last) / 1e6, 0.1)
	last = now
	t += dt
	acc += dt
	while acc >= 1.0 / Sim.TICKS_PER_SEC:
		acc -= 1.0 / Sim.TICKS_PER_SEC
		sim.step()
		world.sync(sim.view(-1))
		world.play_events(sim.events_since(seen), 1.0)
		seen = sim.tick
	world.alpha = acc * Sim.TICKS_PER_SEC
	if t > 5.0:
		times.append(dt * 1000.0)
	if t < 20.0:
		return false
	times.sort()
	var units := world.visuals.values().filter(func(v): return v.kind == "unit").size()
	print("battle in the %s look: %.0f frames a second, middle %.1f ms, one in a hundred slower than %.1f ms, slowest %.1f; %d units left, %d draw calls, %s" % ["new" if Look.on("foundry") else "first",
		times.size() / 15.0, times[times.size() / 2], times[times.size() * 99 / 100], times[-1], units, RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME), root.size])
	return true
