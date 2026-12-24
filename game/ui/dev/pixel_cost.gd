extends SceneTree
## What would a weak graphics card make of it? There is none here, so the same burning battle, stopped in time, is drawn at growing
## sizes until this one is busy with pixels and nothing else. The growth tells what a million pixels cost, and the comparison with
## the first look how much more is asked of any card.
##   scripts/godot_offscreen.py --path game -s res://ui/dev/pixel_cost.gd -- [--look=foundry --hours=rain]
const SIZES := [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(3840, 2160), Vector2i(5760, 3240), Vector2i(7680, 4320)]
const EACH := 14
var sim: Sim
var world: WorldView
var view: SubViewport
var cam: Camera3D
var n := 0
var last := 0
var times := {}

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
	if n < 200:                              # 24 against 24, ten seconds in: wrecks, fires, a broken house
		if n > 12:
			var before := sim.tick
			sim.step()
			world.sync(sim.view(-1))
			world.play_events(sim.events_since(before), 1.0)
			world.alpha = 1.0
		return false
	if view == null:
		view = SubViewport.new()
		view.world_3d = root.world_3d
		view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		view.msaa_3d = root.msaa_3d
		root.add_child(view)
		cam = Camera3D.new()
		view.add_child(cam)
		cam.global_transform = world.cam.camera.global_transform
		cam.fov = world.cam.camera.fov
		cam.far = world.cam.camera.far
		cam.make_current()
		root.disable_3d = true
	var i := (n - 200) / EACH
	var now := Time.get_ticks_usec()
	if (n - 200) % EACH > 4:                 # the first frames of a size still carry the last one
		var key: Vector2i = view.size
		if not times.has(key):
			times[key] = []
		times[key].append((now - last) / 1000.0)
	last = now
	if (n - 200) % EACH == 0:
		view.size = SIZES[i % SIZES.size()]
	if i < SIZES.size() * 7:
		return false
	for s: Vector2i in SIZES:
		var l: Array = times[s]
		l.sort()
		print("pixels %s, %.1f million: tenth %.2f ms, middle %.2f ms" % [s, s.x * s.y / 1e6, l[l.size() / 10], l[l.size() / 2]])
	return true
