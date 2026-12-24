extends SceneTree
## Pictures or a film of a recorded match, without the interface: the simulation plays the replay again and this only looks.
##   scripts/godot_offscreen.py --fixed-fps 60 --path game -s res://ui/dev/match_film.gd -- --look=foundry --replay=/abs/x.replay.json \
##       --from=2900 --out=/abs/folder [--seconds=8] [--at=1,3,6] [--runup=8] [--fps=60] [--hours=rain] [--path=0,20,14,18;8,24,16,15]
## --list prints the great moments of the match instead (gunships that fall, headquarters, works, heavy machines), with ticks.
## --at: single pictures at these seconds after --from; else every frame becomes a picture. --runup: seconds before --from that
## are drawn but not kept, so that wrecks and fires lie where they should. --path: second,x,y,distance of the camera, as many
## as you like; without it the camera of "watch two bots" follows the fight. --hold=x,y,distance keeps it still.
var sim: Sim
var world: WorldView
var director: Director
var acts: Array = []
var next_act := 0
var out := ""
var from := 0
var seconds := 8.0
var fps := 60.0
var at: Array = []
var runup := 8.0
var way: Array = []
var t := 0.0
var acc := 0.0
var seen := 0
var frame := 0
var saved := 0

func _initialize() -> void:
	var replay := ""
	var listing := false
	for a in OS.get_cmdline_user_args():
		var v := a.get_slice("=", 1)
		if a.begins_with("--replay="): replay = a.substr(9)
		elif a.begins_with("--out="): out = a.substr(6)
		elif a.begins_with("--from="): from = int(v)
		elif a.begins_with("--seconds="): seconds = float(v)
		elif a.begins_with("--fps="): fps = float(v)
		elif a.begins_with("--runup="): runup = float(v)
		elif a.begins_with("--at="): at = Array(v.split_floats(","))
		elif a.begins_with("--hold="): way = [Array(("0," + v).split_floats(","))]
		elif a.begins_with("--path="): way = Array(v.split(";")).map(func(p: String) -> Array: return Array(p.split_floats(",")))
		elif a == "--list": listing = true
	var rep: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(replay))
	acts = rep.actions
	var cfg: Dictionary = rep.config
	GameData.set_ruleset(str(cfg.get("ruleset", "v1")))
	sim = RunnerFactory.make_sim(cfg)
	if listing:
		_list(int(rep.ticks))
		quit()
		return
	DirAccess.make_dir_recursive_absolute(out)
	while sim.tick < from - int(runup * Sim.TICKS_PER_SEC):
		_step()
	seen = sim.tick
	world = WorldView.new()
	root.add_child(world)
	world.setup(sim._map_data, cfg.players.map(func(p: Dictionary) -> String: return str(p.faction)), -1, false)
	world.cam.edge_scroll = false
	world.cam.keys_enabled = false
	director = Director.new()
	root.add_child(director)
	director.setup(world, "follow")
	director.free_center = root.get_visible_rect().size * 0.5
	t = -runup

func _step() -> void:
	while next_act < acts.size() and int(acts[next_act].tick) <= sim.tick:
		sim.submit(int(acts[next_act].player), ReplayIO.U.canon_cmd(acts[next_act].cmd), -1)
		next_act += 1
	sim.step()

func _list(ticks: int) -> void:
	var last := -1
	while sim.tick < ticks:
		var before := sim.tick
		_step()
		if sim.tick == before:
			break
		for e in sim.events_since(before):
			var ut := str(e.get("unit_type", ""))
			var ty: String = str(e.type)
			if ty in ["ignite", "crash", "hq_destroyed", "rise", "settle"] or (ty == "lamp" and last != sim.tick) or (ty == "death" and ut in ["airship", "tank", "siege", "crawler", "hq", "factory", "barracks", "lab", "bastion", "turret", "lamp"]):
				print("%d %.0fs %s %s of %s at %.0f,%.0f" % [sim.tick, sim.tick / float(Sim.TICKS_PER_SEC), ty, ut, str(e.get("owner", "")), float(e.get("x", 0)), float(e.get("y", 0))])
				last = sim.tick
	print("list done, tick %d" % sim.tick)

func _look(delta: float) -> void:
	if way.is_empty():
		director.update(delta, sim.tick)
		return
	var i := 0
	while i < way.size() - 1 and t > float(way[i + 1][0]):
		i += 1
	var a: Array = way[i]
	var b: Array = way[mini(i + 1, way.size() - 1)]
	var k := smoothstep(0.0, 1.0, clampf((t - float(a[0])) / maxf(float(b[0]) - float(a[0]), 0.01), 0.0, 1.0))
	world.cam.dist = lerpf(float(a[3]), float(b[3]), k)
	world.cam._target_dist = world.cam.dist
	world.cam.focus(Vector2(float(a[1]), float(a[2])).lerp(Vector2(float(b[1]), float(b[2])), k))

func _process(_d: float) -> bool:
	if world == null:
		return true
	frame += 1
	if frame == 1:
		world.sync(sim.view(-1))
	if frame < 12:
		_look(0.1)
		return false
	var dt := 1.0 / fps
	t += dt
	acc += dt
	while acc >= 1.0 / Sim.TICKS_PER_SEC:
		acc -= 1.0 / Sim.TICKS_PER_SEC
		_step()
		var evs: Array = sim.events_since(seen)
		var view := sim.view(-1)
		var pt := Perf.t0()
		world.sync(view)
		Perf.add("sync", pt)
		world.play_events(evs, 1.0)
		director.on_events(evs, sim.tick)
		seen = sim.tick
	world.alpha = acc * Sim.TICKS_PER_SEC
	_look(dt)
	if t < 0.0:
		return false
	if at.is_empty():
		root.get_viewport().get_texture().get_image().save_jpg("%s/%05d.jpg" % [out, saved], 0.94)
		saved += 1
		if t < seconds:
			return false
	else:
		if t < float(at[0]):
			return false
		root.get_viewport().get_texture().get_image().save_jpg("%s/%05.1f.jpg" % [out, float(at.pop_front())], 0.94)
		if not at.is_empty():
			return false
	print("film done, tick %d, camera %s at %.1f" % [sim.tick, world.cam.focus_tile(), world.cam.dist])
	return true
