extends SceneTree
## Dev picture: four seats side by side on the real street, both factions in every seat's color and without
## rings, at the size the game is played at. Can one tell sides and types apart in a second?
##   scripts/godot_offscreen.py --path game -s res://ui/dev/lineup.gd -- --look=foundry --out=/abs/file.png [--dist=21]
const SEATS := [Color(0.15, 0.95, 1.0), Color(1.0, 0.22, 0.62), Color(0.96, 1.0, 0.10), Color(0.52, 0.30, 1.0)]
const ROW := [["infantry_hackers", "idle", 45.0], ["infantry_hackers", "shoot", 100.0], ["infantry_suits", "idle", -30.0], ["infantry_suits", "shoot", 80.0],
	["worker_hackers", "walk", 20.0], ["worker_hackers", "work", 200.0], ["tank_suits", "", 120.0], ["tank_suits", "", 20.0]]
var world: WorldView
var out := ""
var dist := 21.0
var frames := 0

func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="): out = a.substr(6)
		elif a.begins_with("--dist="): dist = float(a.substr(7))
	var sim := Sim.new({"ruleset": "v2", "seed": 7, "map": "district_two", "players": [{"faction": "hackers"}, {"faction": "suits"}]})
	GameData.set_ruleset("v2")
	world = WorldView.new()
	root.add_child(world)
	world.setup(sim._map_data, ["hackers", "suits"], -1, false)
	world.cam.edge_scroll = false
	world.cam.keys_enabled = false
	world.cam.dist = dist
	world.cam._target_dist = dist
	world.cam.focus(Vector2(28, 9.6))
	for seat in 4:
		for i in ROW.size():
			var id: String = ROW[i][0]
			if not Foundry.has(id):
				continue
			var tank := id.begins_with("tank")
			var kind := id.get_slice("_", 0)
			var n := Foundry.thing(id, SEATS[seat], EntityVisual.FOUNDRY_LONG.get(kind, 0.0), EntityVisual.FOUNDRY_TALL.get(kind, 0.0), ROW[i][2])
			n.position = Vector3(18.0 + i * 2.1 + (1.0 if i == 7 else 0.0) + (0.4 if seat % 2 == 1 else 0.0), 0, 4.0 + seat * 3.6)
			world.add_child(n)
			var shade := MeshInstance3D.new()
			var pm := PlaneMesh.new()
			pm.size = Vector2.ONE * (3.0 if tank else 1.5)
			shade.mesh = pm
			shade.material_override = Mats.unit_base(SEATS[seat], 0.0, 0.6)
			shade.position = n.position + Vector3(0, 0.03, 0)
			world.add_child(shade)
			for ap: AnimationPlayer in n.find_children("*", "AnimationPlayer", true, false):
				ap.play(ROW[i][1])
				ap.seek(0.2 + seat * 0.1, true)
				ap.pause()
			var sk := n.find_children("*", "Skeleton3D", true, false)
			var gun := "rifle_" + id.get_slice("_", 1)
			if kind == "infantry" and Foundry.has(gun) and not sk.is_empty():
				EntityVisual.arm(sk[0], id, gun, SEATS[seat])

func _process(_d: float) -> bool:
	frames += 1
	if frames == 40:
		root.get_viewport().get_texture().get_image().save_png(out)
		print("saved lineup")
		return true
	return false
