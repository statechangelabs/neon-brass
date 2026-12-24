extends SceneTree
## What does a battle cost to draw? A hundred units and two houses fight for twenty seconds of the game. Written out: what
## the scripts take for the events of one tick and for one frame, by part, and the frame's own time with the weather switched on and
## off every twelve frames, so that whatever else the computer does hits both alike. On a busy computer trust the tenth.
##   scripts/godot_offscreen.py --path game -s res://ui/dev/fight_cost.gd -- --look=foundry [--hours=rain]
var sim: Sim
var world: WorldView
var t := 0.0
var acc := 0.0
var seen := 0
var n := 0
var began := 0
var last := 0
var tick_ms: Array = []
var with_ms: Array = []
var without_ms: Array = []
var parts := {}

func _initialize() -> void:
	sim = Sim.new({"ruleset": "v2", "seed": 7, "map": "district_two", "players": [{"faction": "hackers"}, {"faction": "suits"}]})
	GameData.set_ruleset("v2")
	var kinds := ["infantry", "antiarmor", "tank", "infantry", "raider", "siege", "infantry"]
	var men := [[], []]
	for i in 100:
		var side := i % 2
		var k := i / 2
		men[side].append(sim.debug_spawn(side, kinds[k % 7], 7.0 + (k % 5) * 1.2 + side * 11.0, 9.0 + (k / 5) * 1.1))
	sim.debug_spawn(1, "factory", 16, 6)
	sim.debug_spawn(0, "barracks", 12, 5)
	for side in 2:
		for i in men[side].size():
			sim.submit(side, {"tool": "attack_move", "units": [men[side][i]], "x": 9.0 if side == 1 else 21.0, "y": 8.0 + (i % 12)})
	world = WorldView.new()
	root.add_child(world)
	world.setup(sim._map_data, ["hackers", "suits"], -1, false)
	world.cam.edge_scroll = false
	world.cam.keys_enabled = false
	world.cam.dist = 22.0
	world.cam._target_dist = 22.0
	world.sync(sim.view(-1))
	seen = sim.tick
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0

func _process(d: float) -> bool:
	n += 1
	world.cam.focus(Vector2(15.0, 13.0))
	var now := Time.get_ticks_usec()
	if n < 60:
		began = now
		last = now
		Perf.enabled = n > 50
		Perf.take()
		return false
	var sky: Node3D = world.get("weather")
	if n % 12 >= 4:
		(with_ms if (n / 12) % 2 == 0 else without_ms).append((now - last) / 1000.0)
	if sky and n % 12 == 11:
		sky.visible = (n / 12) % 2 == 1
	last = now
	var p := Perf.take()
	for k in p:
		parts[k] = int(parts.get(k, 0)) + int(p[k])
	t += minf(d, 0.05)
	acc += minf(d, 0.05)
	while acc >= 1.0 / Sim.TICKS_PER_SEC:
		acc -= 1.0 / Sim.TICKS_PER_SEC
		sim.step()
		var a := Time.get_ticks_usec()
		world.play_events(sim.events_since(seen), 1.0)
		tick_ms.append((Time.get_ticks_usec() - a) / 1000.0)
		world.sync(sim.view(-1))
		seen = sim.tick
	world.alpha = acc * Sim.TICKS_PER_SEC
	if t < 20.0 and now - began < 25000000:
		return false
	for q: Array in [["events of a tick", tick_ms], ["frame with weather", with_ms], ["frame without", without_ms]]:
		var l: Array = q[1]
		l.sort()
		print("cost %s: tenth %.2f, middle %.2f, slowest twentieth %.2f ms" % [q[0], l[l.size() / 10], l[l.size() / 2], l[l.size() * 19 / 20]])
	var names := parts.keys()
	names.sort_custom(func(x, y): return parts[x] > parts[y])
	print("cost per second of battle, ms: ", ", ".join(names.slice(0, 9).map(func(k): return "%s %.1f" % [k, parts[k] / 1000.0 / t])))
	print("cost %.0f s of battle, %d frames, %d draw calls, %d nodes" % [t, n, RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME), get_node_count()])
	return true
