extends SceneTree
## Dev clip of an airship's end (docs/new-look.md): it crosses the Hackers' base of foundry_shots.gd, drops two
## bombs, is set alight by rifle fire, burns, breaks, sinks and crashes. Real WorldView, real sim underneath;
## only the airship itself is moved by this script. Frames go to a folder, for ffmpeg.
##   scripts/godot_offscreen.py --fixed-fps 24 --path game -s res://ui/dev/airship_show.gd -- --look=foundry \
##       --out=/abs/folder [--ship=airship_suits] [--seconds=11] [--every=1] [--three]
## --three lets three ships burn at once, --every=8 saves only every eighth frame.
const FPS := 24.0
var sim: Sim
var world: WorldView
var out := ""
var ships: Array = []             # [Airship, start Vector2, direction, delay, crash point]
var ship_id := "airship_suits"
var seconds := 14.0
var every := 1
var three := false
var frame := 0
var t := 0.0
var seen := 0
var bombs := [[2.5, Vector2(17.6, 9.2)], [2.9, Vector2(16.0, 9.5)], [3.3, Vector2(14.4, 9.8)]]
const ALIGHT := 4.0                 # when the riflemen have it burning, and when it can no longer stay up
const DOWN := 7.6

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="): out = a.substr(6)
		elif a.begins_with("--ship="): ship_id = a.substr(7)
		elif a.begins_with("--seconds="): seconds = float(a.substr(10))
		elif a.begins_with("--every="): every = int(a.substr(8))
		elif a == "--three": three = true
	DirAccess.make_dir_recursive_absolute(out)
	sim = Sim.new({"ruleset": "v2", "seed": 7, "map": "district_two", "players": [{"faction": "hackers"}, {"faction": "suits"}]})
	GameData.set_ruleset("v2")
	sim.debug_spawn(0, "barracks", 14, 5)
	for p in [[9.0, 13.9], [10.4, 13.5], [11.6, 14.4], [12.9, 13.6], [9.9, 15.3], [11.1, 16.2], [12.7, 15.7], [14.3, 14.6], [15.2, 12.9], [14.6, 16.4]]:
		sim.debug_spawn(0, "infantry", p[0], p[1])
	sim.debug_spawn(0, "tank", 8.0, 16.6)
	for i in 6:
		sim.step()
	world = WorldView.new()
	root.add_child(world)
	world.setup(sim._map_data, ["hackers", "suits"], -1, false)
	world.cam.edge_scroll = false
	world.cam.keys_enabled = false
	_look()
	seen = sim.tick
	ships.append([null, Vector2(25.5, 8.9), Vector2(-1.0, 0.10).normalized(), 0.0, Vector2(9.6, 15.4)])
	if three:
		ships.append([null, Vector2(23.0, 4.5), Vector2(-1.0, 0.05).normalized(), 0.8, Vector2(14.8, 17.0)])
		ships.append([null, Vector2(25.0, 14.0), Vector2(-1.0, -0.05).normalized(), 1.5, Vector2(5.0, 7.0)])

## Close while it comes over the roofs, wider when it falls.
func _look() -> void:
	var k := smoothstep(0.6, 7.2, t)
	var d := lerpf(12.5, 17.5, smoothstep(2.5, 7.5, t))
	world.cam.dist = d
	world.cam._target_dist = d
	world.cam.focus(Vector2(21.6, 9.2).lerp(Vector2(11.6, 12.4), k))

func _place(s: Array, at: float) -> Vector3:
	var p: Vector2 = s[1] + s[2] * 1.95 * at
	return Vector3(p.x, Airship.ALT, p.y)

func _process(delta: float) -> bool:
	frame += 1
	if frame < 12:                       # let shaders and textures arrive
		world.sync(sim.view(-1))
		return false
	t += 1.0 / FPS
	_look()
	if frame % 2 == 0:
		sim.step()
	world.sync(sim.view(-1))
	world.play_events(sim.events_since(seen), 1.0)      # stamped with the tick that has just passed
	seen = sim.tick
	world.alpha = 1.0
	for s in ships:
		var at: float = t - s[3]
		if at < 0.0:
			continue
		if s[0] == null:
			s[0] = Airship.make(ship_id, Art.team_color(1), world.vfx, world.marks)
			world.add_child(s[0])
			s[0].rotation.y = -(s[2] as Vector2).angle()
		var a: Airship = s[0]
		if not is_instance_valid(a):
			continue
		if a._fall.is_empty():
			a.global_position = _place(s, at)
		if at > ALIGHT and not a.burning():
			a.ignite()
		if a.burning() and a._fall.is_empty() and at < DOWN + 0.2:
			a.front = minf(a.front + 0.055 * delta, 0.42)     # the clip shows in 3 seconds what a match shows in 12
		if at >= DOWN and a._fall.is_empty():
			var c: Vector2 = s[4]
			a.fall(Vector3(c.x, 0, c.y), 3.3, _crush.bind(Vector2(c.x, c.y)))
	for b in bombs:
		if b[0] > 0.0 and t >= float(b[0]):
			b[0] = -1.0
			var from := _place(ships[0], t)
			Airship.bomb(world.vfx, world.marks, from - Vector3(0, 0.8, 0), Vector3(b[1].x, 0, b[1].y), 0.6)
	if t > 1.4 and t < DOWN - 0.2 and frame % 5 == 0:                # rifles fire up at it
		var target := _place(ships[0], t) if ships[0][0]._fall.is_empty() else (ships[0][0] as Node3D).global_position
		for e in sim.view(-1).entities:
			if e.kind == "unit" and e.type == "infantry" and (int(e.id) * 7 + frame / 5) % 5 == 0 and world.visuals.has(int(e.id)):
				var v: EntityVisual = world.visuals[int(e.id)]
				v._model_root.rotation.y = -atan2(target.z - v.global_position.z, target.x - v.global_position.x)
				v.on_fire()
				Foundry.volley(world.vfx, v.muzzle_world() + Vector3(0, 0.35, 0), target + Vector3(randf_range(-1.8, 1.8), -0.1, randf_range(-0.3, 0.3)), Art.team_color(0))
	if frame % every == 0:
		root.get_viewport().get_texture().get_image().save_jpg("%s/%04d.jpg" % [out, frame], 0.92)
	if t >= seconds:
		print("clip done, %d frames, %d effects alive" % [frame, world.vfx.get_child_count()])
		return true
	return false

## What the rules of airships do at a crash (docs/airships.md on rhdeck/breakers): everything within 2.5 tiles is hurt, in the
## inner half fully. This branch's sim has no airships yet, so the clip does it.
func _crush(at: Vector2) -> void:
	for e in sim.view(-1).entities:
		if e.kind == "unit":
			var far := at.distance_to(Vector2(float(e.x), float(e.y)))
			if far < 2.5:
				var ent = sim.debug_ent(int(e.id))
				sim._damage(ent, 400 if far < 1.25 else 200, -1, -1)
