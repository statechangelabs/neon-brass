extends SceneTree
## Dev pictures of houses that break in stages and fall (docs/new-look.md, "Fire and ruin"): a headquarters, a works and
## a gun tower of each side lose their health at an even rate, and shells burst at the wall of a city house.
##   scripts/godot_offscreen.py --fixed-fps 30 --path game -s res://ui/dev/ruin_show.gd -- --look=foundry \
##       --out=/abs/folder --at=2,5,8,10,14 [--sides=hackers,suits] [--view=x,y,distance] [--hours=rain] [--every=1]
const FPS := 30.0
var sim: Sim
var world: WorldView
var out := ""
var at: Array = []
var view := Vector3(14, 11, 21)
var sides := ["hackers", "suits"]
var every := 0
var t := 0.0
var acc := 0.0
var seen := 0
var frame := 0
var dying: Array = []
var house := Vector3.ZERO

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="): out = a.substr(6)
		elif a.begins_with("--at="): at = Array(a.substr(5).split_floats(","))
		elif a.begins_with("--sides="): sides = Array(a.substr(8).split(","))
		elif a.begins_with("--every="): every = int(a.substr(8))
		elif a.begins_with("--view="):
			var v := a.substr(7).split_floats(",")
			view = Vector3(v[0], v[1], v[2])
	DirAccess.make_dir_recursive_absolute(out)
	sim = Sim.new({"ruleset": "v2", "seed": 7, "map": "district_two", "players": [{"faction": sides[0]}, {"faction": sides[1]}]})
	GameData.set_ruleset("v2")
	for q in [["factory", 13, 5, 0], ["turret", 18, 7, 0], ["refinery", 8, 13, 0], ["barracks", 13, 11, 1], ["lab", 18, 11, 1], ["turret", 22, 8, 1]]:
		sim.debug_spawn(q[3], q[0], q[1], q[2])
	world = WorldView.new()
	root.add_child(world)
	world.setup(sim._map_data, sides, -1, false)
	world.cam.edge_scroll = false
	world.cam.keys_enabled = false
	world.sync(sim.view(-1))
	for e in sim.view(-1).entities:
		if e.kind == "building" and Vector2(e.x, e.y).distance_to(Vector2(view.x, view.y)) < 14.0:
			dying.append(int(e.id))
	var near := 1e9
	for b: Dictionary in world._blocks:
		var c: Vector3 = (b.box as AABB).get_center()
		var d := Vector2(c.x - view.x - 3.0, c.z - view.y - 4.0).length()
		if d < near:
			near = d
			house = Vector3(c.x + 0.6, 0, (b.box as AABB).position.z)
	seen = sim.tick
	print("falling: ", dying.size(), " buildings, and shells at the house at ", house)

func _process(_delta: float) -> bool:
	frame += 1
	world.cam.dist = view.z
	world.cam._target_dist = view.z
	world.cam.focus(Vector2(view.x, view.y))
	if frame < 12:
		return false
	t += 1.0 / FPS
	acc += 1.0 / FPS
	while acc >= 1.0 / Sim.TICKS_PER_SEC:
		acc -= 1.0 / Sim.TICKS_PER_SEC
		sim.step()
		for i in dying.size():
			var ent = sim.debug_ent(dying[i])
			if ent and t > 1.0 + 0.5 * i:
				sim._damage(ent, maxi(1, int(ent.max_hp / (7.5 * Sim.TICKS_PER_SEC))), -1, -1)
		world.sync(sim.view(-1))
		world.play_events(sim.events_since(seen), 1.0)
		seen = sim.tick
	world.alpha = acc * Sim.TICKS_PER_SEC
	if frame % 24 == 0 and t < 10.0:
		world.vfx.explosion(house + Vector3(randf_range(-0.8, 0.8), 0.1, -0.2), 1.0)
	if every > 0 and frame % every == 0:
		root.get_viewport().get_texture().get_image().save_jpg("%s/%04d.jpg" % [out, frame], 0.92)
	elif not at.is_empty() and t >= float(at[0]):
		root.get_viewport().get_texture().get_image().save_jpg("%s/%04.1f.jpg" % [out, float(at.pop_front())], 0.92)
	return at.is_empty() and (every == 0 or t > 16.0)
