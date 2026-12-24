extends SceneTree
## Dev clip of a real fight in the new look (docs/new-look.md): the Suits march on the Hackers' base of a real map.
## The sim plays it; this script only places the armies, gives the order to attack and moves the camera.
##   scripts/godot_offscreen.py --fixed-fps 30 --path game -s res://ui/dev/fight_show.gd -- --look=foundry \
##       --out=/abs/folder [--seconds=12] [--every=1] [--lapse=30]
## --lapse makes the hours of the match pass faster: 12 seconds at 26 go from dusk through the night to dawn.
const FPS := 30.0
var sim: Sim
var world: WorldView
var out := ""
var seconds := 12.0
var every := 1
var lapse := 1.0
var frame := 0
var t := 0.0
var acc := 0.0
var seen := 0
var army: Array = []

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="): out = a.substr(6)
		elif a.begins_with("--seconds="): seconds = float(a.substr(10))
		elif a.begins_with("--every="): every = int(a.substr(8))
		elif a.begins_with("--lapse="): lapse = float(a.substr(8))
	DirAccess.make_dir_recursive_absolute(out)
	sim = Sim.new({"ruleset": "v2", "seed": 7, "map": "district_two", "players": [{"faction": "hackers"}, {"faction": "suits"}]})
	GameData.set_ruleset("v2")
	sim.debug_set_brass(0, 3000)
	sim.debug_spawn(0, "barracks", 14, 5)
	for p in [[9.2, 13.6], [10.6, 14.3], [8.5, 15.0], [11.9, 13.3], [10.0, 15.6], [12.6, 14.6], [7.4, 13.8], [13.4, 13.2]]:
		sim.debug_spawn(0, "infantry", p[0], p[1])
	for p in [[21.6, 11.6], [22.9, 12.4], [21.9, 10.2], [23.6, 11.2], [24.6, 12.2], [22.8, 9.0], [24.9, 10.3], [26.0, 11.4], [25.8, 9.2], [27.2, 12.4]]:
		army.append(sim.debug_spawn(1, "infantry", p[0], p[1]))
	for p in [[20.6, 9.0], [23.9, 7.4]]:
		army.append(sim.debug_spawn(1, "tank", p[0], p[1]))
	var hq := -1
	var works := -1
	for e in sim.view(-1).entities:
		if e.kind == "building" and int(e.owner) == 0:
			if e.type == "hq": hq = int(e.id)
			else: works = int(e.id)
	if works >= 0:
		sim.submit(0, {"tool": "train", "building": works, "unit_type": "infantry"})
	sim.submit(1, {"tool": "attack_move", "units": army, "x": 11.0, "y": 13.0})
	world = WorldView.new()
	root.add_child(world)
	world.setup(sim._map_data, ["hackers", "suits"], -1, false)
	world.cam.edge_scroll = false
	world.cam.keys_enabled = false
	if world.hours:
		world.hours.lapse = lapse
	seen = sim.tick + 1
	_look()

func _look() -> void:
	var k := smoothstep(0.0, 1.0, clampf(t / seconds, 0.0, 1.0))
	var d := lerpf(21.0, 16.5, k)
	world.cam.dist = d
	world.cam._target_dist = d
	world.cam.focus(Vector2(15.5, 9.8).lerp(Vector2(13.0, 12.6), k))

func _process(_delta: float) -> bool:
	frame += 1
	if frame < 12:
		world.sync(sim.view(-1))
		return false
	t += 1.0 / FPS
	acc += 1.0 / FPS
	while acc >= 1.0 / Sim.TICKS_PER_SEC:
		acc -= 1.0 / Sim.TICKS_PER_SEC
		sim.step()
		world.sync(sim.view(-1))
		world.play_events(sim.events_since(seen), 1.0)
		seen = sim.tick + 1
	world.alpha = acc * Sim.TICKS_PER_SEC
	_look()
	if frame % every == 0:
		root.get_viewport().get_texture().get_image().save_jpg("%s/%04d.jpg" % [out, frame], 0.92)
	if t >= seconds:
		print("clip done, tick %d, %d entities" % [sim.tick, world.visuals.size()])
		return true
	return false
