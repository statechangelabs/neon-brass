extends SceneTree
## Dev picture: the five sides next to each other on the real street, at the size the game is played at: of each its
## headquarters, its war machine and its soldiers. Do they stand at one bar, and is each known by its outline?
##   scripts/godot_offscreen.py --path game -s res://ui/dev/five.gd -- --look=foundry --out=/abs/folder \
##       [--dist=25] [--lights=dusk,night,grey] [--plain]      --plain: everything in one gray, to judge the outlines
const SIDES := [["hackers", Color(0.15, 0.95, 1.0)], ["suits", Color(1.0, 0.22, 0.62)], ["breakers", Color(0.96, 1.0, 0.10)],
	["lamplighters", Color(0.52, 0.30, 1.0)], ["caravan", Color(0.15, 0.95, 1.0)]]
var world: WorldView
var out := ""
var dist := 25.0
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
	world = WorldView.new()
	root.add_child(world)
	world.setup(sim._map_data, ["hackers", "suits"], -1, false)
	world.cam.edge_scroll = false
	world.cam.keys_enabled = false
	world.cam.dist = dist
	world.cam._target_dist = dist
	world.cam.focus(Vector2(48.0, 6.6))
	for i in SIDES.size():
		var side: String = SIDES[i][0]
		var team: Color = SIDES[i][1]
		var x := 37.9 + i * 5.05
		_put("hq_" + side, team, Vector3(x, 0, 3.0), 0.0, 3.92, 0.0)
		_unit("tank_" + side, team, Vector3(x - 0.3, 0, 7.5), 62.0 if i % 2 == 0 else -62.0)
		_unit("infantry_" + side, team, Vector3(x - 1.5, 0, 10.0), 20.0, "idle")
		_unit("infantry_" + side, team, Vector3(x + 0.0, 0, 10.5), 75.0, "shoot")
		_unit("infantry_" + side, team, Vector3(x + 1.5, 0, 9.9), 200.0, "walk")

func _unit(id: String, team: Color, at: Vector3, turn: float, clip := "") -> void:
	if not Foundry.has(id):
		return
	var s := EntityVisual.foundry_size(id)
	var n := _put(id, team, at, turn, s.x, s.y)
	var shade := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2.ONE * (3.0 if id.begins_with("tank") else 1.5)
	shade.mesh = pm
	shade.material_override = Mats.unit_base(team, 0.0, 0.6)
	shade.position = at + Vector3(0, 0.03, 0)
	world.add_child(shade)
	for ap: AnimationPlayer in n.find_children("*", "AnimationPlayer", true, false):
		if ap.has_animation(clip):
			ap.play(clip)
			ap.seek(0.25, true)
			ap.pause()
	var sk := n.find_children("*", "Skeleton3D", true, false)
	var gun := "rifle_" + id.get_slice("_", 1)
	if Foundry.has(gun) and not sk.is_empty():
		EntityVisual.arm(sk[0], id, gun, team)

func _put(id: String, team: Color, at: Vector3, turn: float, wide: float, tall: float) -> Node3D:
	if not Foundry.has(id):
		return null
	var n := Foundry.thing(id, team, wide, tall, turn)
	n.position = at
	world.add_child(n)
	return n

func _process(_d: float) -> bool:
	frames += 1
	if frames == 12 + shot * 14 and shot < lights.size() and world.hours:
		world.hours.hold = lights[shot]
	if frames == 24 + shot * 14:
		root.get_viewport().get_texture().get_image().save_png("%s/five_%s.png" % [out, lights[shot]])
		shot += 1
		if shot >= lights.size():
			print("saved five sides, %d draw calls" % RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))
			return true
	return false
