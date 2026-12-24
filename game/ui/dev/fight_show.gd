extends SceneTree
## Dev clip of a real fight in the new look (docs/new-look.md): the Suits march on the Hackers' base of a real map.
## The sim plays it; this script only places the armies, gives the order to attack and moves the camera.
##   scripts/godot_offscreen.py --fixed-fps 30 --path game -s res://ui/dev/fight_show.gd -- --look=foundry \
##       --out=/abs/folder [--seconds=12] [--every=1] [--lapse=30] [--at=1.5,4,8] [--no-ship]
## --view=x,y,distance holds the camera there.
## --lights=night,rain,dusk takes each of the --at pictures once per light, in the same moment.
## --at saves single pictures at those seconds and nothing else. Without --look=foundry it is the fight in the first look.
## The gunship over them is only laid into the picture by this script: this branch's sim knows no airships yet.
## --lapse makes the hours of the match pass faster: 15 seconds at 24 go from dusk through the night to dawn.
const FPS := 30.0
var sim: Sim
var world: WorldView
var out := ""
var seconds := 15.0
var every := 1
var lapse := 1.0
var at: Array = []
var with_ship := true
var lights: PackedStringArray = []
var left: Array = []            # lights still to be taken at this moment
var wait := 0
var view: PackedFloat64Array = []
var frame := 0
var t := 0.0
var acc := 0.0
var seen := 0
var army: Array = []
var defenders: Array = []
var ship: Airship
var bombs := [[4.7, Vector2(16.4, 9.6)], [5.1, Vector2(15.4, 10.3)], [5.5, Vector2(14.6, 10.9)]]

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="): out = a.substr(6)
		elif a.begins_with("--seconds="): seconds = float(a.substr(10))
		elif a.begins_with("--every="): every = int(a.substr(8))
		elif a.begins_with("--lapse="): lapse = float(a.substr(8))
		elif a.begins_with("--at="): at = Array(a.substr(5).split_floats(","))
		elif a.begins_with("--view="): view = a.substr(7).split_floats(",")
		elif a.begins_with("--lights="): lights = a.substr(9).split(",")
		elif a == "--no-ship": with_ship = false
	with_ship = with_ship and Foundry.on()
	DirAccess.make_dir_recursive_absolute(out)
	sim = Sim.new({"ruleset": "v2", "seed": 7, "map": "district_two", "players": [{"faction": "hackers"}, {"faction": "suits"}]})
	GameData.set_ruleset("v2")
	sim.debug_set_brass(0, 3000)
	sim.debug_spawn(0, "barracks", 14, 5)
	for p in [[9.2, 13.6], [10.6, 14.3], [8.5, 15.0], [11.9, 13.3], [10.0, 15.6], [12.6, 14.6], [7.4, 13.8], [13.4, 13.2]]:
		defenders.append(sim.debug_spawn(0, "infantry", p[0], p[1]))
	for p in [[21.6, 11.6], [22.9, 12.4], [21.9, 10.2], [23.6, 11.2], [24.6, 12.2], [22.8, 9.0], [24.9, 10.3], [26.0, 11.4], [25.8, 9.2], [27.2, 12.4]]:
		army.append(sim.debug_spawn(1, "infantry", p[0], p[1]))
	for p in [["tank", 20.6, 9.0], ["tank", 23.9, 7.4], ["antiarmor", 22.2, 13.4], ["antiarmor", 24.2, 13.6], ["raider", 20.4, 12.9], ["raider", 21.2, 14.2], ["siege", 27.6, 8.0]]:
		army.append(sim.debug_spawn(1, p[0], p[1], p[2]))
	for p in [["tank", 13.2, 11.8], ["tank", 11.4, 16.6], ["antiarmor", 12.2, 15.8], ["antiarmor", 14.2, 14.2], ["siege", 7.8, 13.9], ["raider", 14.6, 12.4]]:
		defenders.append(sim.debug_spawn(0, p[0], p[1], p[2]))
	var hq := -1
	var works := -1
	for e in sim.view(-1).entities:
		if e.kind == "building" and int(e.owner) == 0:
			if e.type == "hq": hq = int(e.id)
			else: works = int(e.id)
	if works >= 0:
		sim.submit(0, {"tool": "train", "building": works, "unit_type": "infantry"})
	# both sides come on as a line and not as a heap: each one has its own place on it
	for i in army.size():
		sim.submit(1, {"tool": "attack_move", "units": [army[i]], "x": 14.0, "y": 6.4 + 9.6 * float((i * 7) % army.size()) / army.size()})
	for i in defenders.size():
		sim.submit(0, {"tool": "attack_move", "units": [defenders[i]], "x": 16.4, "y": 8.6 + 8.6 * float((i * 5) % defenders.size()) / defenders.size()})
	world = WorldView.new()
	root.add_child(world)
	world.setup(sim._map_data, ["hackers", "suits"], -1, false)
	world.cam.edge_scroll = false
	world.cam.keys_enabled = false
	if world.hours:
		world.hours.lapse = lapse
		_clear_sky()
	seen = sim.tick
	_look()

## A match's weather comes from its seed. For this clip: one with a clear dusk, some rain at night and a clear dawn.
func _clear_sky() -> void:
	var h: Hours = world.hours
	var best := 1e9
	var pick := h.seed
	for s in 600:
		h.seed = s
		var bad := 0.0
		for i in 15:
			var l := h.at(float(i))
			bad += (float(l.rain) + 0.7 * float(l.cloud)) if i < 4 or i > 9 else 0.4 * absf(float(l.rain) - 0.6)
		if bad < best:
			best = bad
			pick = s
	h.seed = pick
	print("weather of seed %d" % pick)

## The Dividend follows its soldiers, bombs the riflemen, burns through the night and falls before the sun is up.
func _ship(delta: float) -> void:
	var at := t - 1.8
	if at < 0.0:
		return
	if ship == null and at < 1.0:
		ship = Airship.make("airship_suits", Art.team_color(1), world.vfx, world.marks)
		world.add_child(ship)
		ship.rotation.y = PI - 0.42
	if not is_instance_valid(ship):
		return
	if ship._fall.is_empty():
		var p := Vector2(24.5, 5.8) + Vector2(-0.914, 0.407) * 2.0 * at
		ship.global_position = Vector3(p.x, Airship.ALT, p.y)
		if at > 3.8 and not ship.burning():
			ship.ignite()
		if ship.burning():
			ship.front = minf(ship.front + 0.055 * delta, 0.42)
		if at > 5.6:
			ship.fall(Vector3(11.8, 0, 14.4), 3.4, _crush.bind(Vector2(11.8, 14.4)))
	for b in bombs:
		if b[0] > 0.0 and t >= float(b[0]):
			b[0] = -1.0
			Airship.bomb(world.vfx, world.marks, ship.global_position - Vector3(0, 0.8, 0), Vector3(b[1].x, 0, b[1].y), 0.6)
	if at > 1.6 and at < 5.5 and frame % 8 == 0:
		for e in sim.view(-1).entities:
			if e.kind == "unit" and int(e.owner) == 0 and (int(e.id) + frame / 8) % 3 == 0 and world.visuals.has(int(e.id)):
				var from: Vector3 = (world.visuals[int(e.id)] as Node3D).global_position + Vector3(0, 1.0, 0)
				Foundry.volley(world.vfx, from, ship.global_position + Vector3(randf_range(-1.6, 1.6), -0.1, randf_range(-0.3, 0.3)), Art.team_color(0))

func _look() -> void:
	var k := smoothstep(0.0, 1.0, clampf(t / seconds, 0.0, 1.0))
	var d := lerpf(17.5, 15.5, k)
	world.cam.dist = d
	world.cam._target_dist = d
	if view.size() == 3:
		world.cam.dist = view[2]
		world.cam._target_dist = view[2]
		world.cam.focus(Vector2(view[0], view[1]))
		return
	world.cam.focus(Vector2(17.4, 10.6).lerp(Vector2(15.4, 12.6), k))

func _process(_delta: float) -> bool:
	frame += 1
	if frame < 12:
		world.sync(sim.view(-1))
		return false
	if not left.is_empty():
		wait += 1
		world.hours.hold = left[0]
		if wait > 4:
			wait = 0
			root.get_viewport().get_texture().get_image().save_jpg("%s/%s_%04.1f.jpg" % [out, left.pop_front(), t], 0.92)
			if left.is_empty():
				world.hours.hold = Hours.setting()
		return left.is_empty() and at.is_empty()
	t += 1.0 / FPS
	acc += 1.0 / FPS
	while acc >= 1.0 / Sim.TICKS_PER_SEC:
		acc -= 1.0 / Sim.TICKS_PER_SEC
		sim.step()
		world.sync(sim.view(-1))
		world.play_events(sim.events_since(seen), 1.0)      # stamped with the tick that has just passed
		seen = sim.tick
	world.alpha = acc * Sim.TICKS_PER_SEC
	if with_ship:
		_ship(1.0 / FPS)
	_look()
	if not at.is_empty():
		if t >= float(at[0]) and not lights.is_empty():
			at.pop_front()
			left = Array(lights)
			if at.is_empty():
				seconds = 1e9
		elif t >= float(at[0]):
			root.get_viewport().get_texture().get_image().save_jpg("%s/%04.1f.jpg" % [out, float(at.pop_front())], 0.92)
			if at.is_empty():
				seconds = t
	elif frame % every == 0:
		root.get_viewport().get_texture().get_image().save_jpg("%s/%04d.jpg" % [out, frame], 0.92)
	if t >= seconds:
		print("clip done, tick %d, %d entities" % [sim.tick, world.visuals.size()])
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
