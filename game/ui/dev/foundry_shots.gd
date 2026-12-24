extends SceneTree
## Dev viewer of the new look (docs/new-look.md): one Hackers base and one fight in a corner of a
## real map, drawn by the real WorldView from the real sim, photographed at given moments.
##   scripts/godot_offscreen.py --path game -s res://ui/dev/foundry_shots.gd -- --look=foundry \
##       --out=/abs/folder [--shots=base:30,fight:150] [--map=district_two] [--set=streak_energy:1.4]
## A shot is name:frame; the names and their cameras are in SHOTS. Leave out --look=foundry for the old look.
const SHOTS := {"base": [Vector2(12.0, 9.5), 15.0], "fight": [Vector2(13.5, 13.5), 21.0], "close": [Vector2(13.0, 15.5), 11.0],
	"wide": [Vector2(20, 18), 40.0], "town": [Vector2(23, 17), 20.0], "building": [Vector2(14.5, 8.5), 9.0]}
var sim: Sim
var world: WorldView
var out := ""
var shots: Array = []
var frames := 0
var seen := 0
var fight_from := 60

func _initialize() -> void:
	var want := "base:30,fight:150,close:165"
	var map_name := "district_two"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="): out = a.substr(6)
		elif a.begins_with("--shots="): want = a.substr(8)
		elif a.begins_with("--map="): map_name = a.substr(6)
	for w in want.split(","):
		shots.append([w.get_slice(":", 0), int(w.get_slice(":", 1))])
	DirAccess.make_dir_recursive_absolute(out)
	sim = Sim.new({"ruleset": "v2", "seed": 7, "map": map_name, "players": [{"faction": "hackers"}, {"faction": "suits"}]})
	GameData.set_ruleset("v2")
	sim.debug_spawn(0, "barracks", 14, 5)
	sim.debug_spawn(0, "barracks", 14, 9)
	for i in 7:
		sim.debug_spawn(0, "infantry", 9.5 + (i % 4) * 1.1, 13.4 + (i / 4) * 1.1)
	for i in 10:
		sim.debug_spawn(1, "infantry", 13.2 + (i % 4) * 1.1, 16.2 + (i / 4) * 1.1)
	sim.debug_spawn(1, "tank", 15.8, 14.6)
	sim.debug_spawn(1, "tank", 11.0, 18.2)
	world = WorldView.new()
	root.add_child(world)
	world.setup(sim._map_data, ["hackers", "suits"], -1, false)
	world.cam.edge_scroll = false      # the mouse rests somewhere, nobody holds it
	world.cam.keys_enabled = false
	_aim(shots[0][0])
	seen = sim.tick

func _aim(name: String) -> void:
	var s: Array = SHOTS.get(name.get_slice("_", 0), SHOTS.fight)
	world.cam.dist = s[1]
	world.cam._target_dist = s[1]
	world.cam.focus(s[0])

func _process(_delta: float) -> bool:
	frames += 1
	if frames >= fight_from and frames % 3 == 0:
		sim.step()
	world.sync(sim.view(-1))
	world.play_events(sim.events_since(seen), 1.0)
	seen = sim.tick
	world.alpha = 1.0
	for i in shots.size():
		if frames == shots[i][1]:
			root.get_viewport().get_texture().get_image().save_png("%s/%s_%d.png" % [out, shots[i][0], frames])
			print("saved ", shots[i][0])
			if i + 1 < shots.size():
				_aim(shots[i + 1][0])
			else:
				return true
	return false
