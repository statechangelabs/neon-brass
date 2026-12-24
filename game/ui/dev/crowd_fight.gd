extends SceneTree
## Do figures run into each other in a fight? Plays a recorded match again without a picture and measures at every fifth tick, for
## everybody within six tiles of a shot, how much of the room two figures need is missing between the nearest two:
## as the simulation has them, and as they are drawn.
##   godot --headless --path game -s res://ui/dev/crowd_fight.gd -- --look=foundry --replay=/abs/x.replay.json [--from=2400] [--to=6000]
##       [--room=1.0] [--rounds=3] [--glide=1.3] [--far=2.4]     other settings of Crowd, to compare
func _initialize() -> void:
	var replay := ""
	var from := 2400
	var to := 6000
	for a in OS.get_cmdline_user_args():
		var v := a.get_slice("=", 1)
		if a.begins_with("--replay="): replay = a.substr(9)
		elif a.begins_with("--from="): from = int(v)
		elif a.begins_with("--to="): to = int(v)
		elif a.begins_with("--room="):
			for k in Crowd.ROOM: Crowd.ROOM[k] *= float(v)
		elif a.begins_with("--rounds="): Crowd.ROUNDS = int(v)
		elif a.begins_with("--glide="): Crowd.GLIDE = float(v)
		elif a.begins_with("--far="): Crowd.FAR = float(v)
	var base := {"worker": 0.42, "infantry": 0.52, "antiarmor": 0.58, "raider": 0.75, "tank": 1.0, "siege": 1.0, "crawler": 1.35, "mech": 0.8}
	var rep: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(replay))
	GameData.set_ruleset(str(rep.config.get("ruleset", "v1")))
	var sim: Sim = RunnerFactory.make_sim(rep.config)
	var world := WorldView.new()
	root.add_child(world)
	world.setup(sim._map_data, rep.config.players.map(func(p: Dictionary) -> String: return str(p.faction)), -1, false)
	var next := 0
	var shots: Array = []
	var got := {"in the simulation": [], "as drawn": []}
	var off: Array = []
	var cost: Array = []
	while sim.tick < mini(to, int(rep.ticks)):
		while next < rep.actions.size() and int(rep.actions[next].tick) <= sim.tick:
			sim.submit(int(rep.actions[next].player), ReplayIO.U.canon_cmd(rep.actions[next].cmd), -1)
			next += 1
		var before := sim.tick
		sim.step()
		if sim.tick < from - 100:
			continue
		world.sync(sim.view(-1))
		var t := Time.get_ticks_usec()
		world.crowd.solve()
		cost.append((Time.get_ticks_usec() - t) / 1000.0)
		for id in world.visuals:
			if world.visuals[id].kind == "unit":
				world.crowd.glide(world.visuals[id], id, 1.0 / Sim.TICKS_PER_SEC)
		for e in sim.events_since(before):
			if str(e.type) == "shot":
				shots.append([sim.tick, Vector2(float(e.x), float(e.y))])
		shots = shots.filter(func(s: Array) -> bool: return sim.tick - int(s[0]) < 40)
		if sim.tick < from or sim.tick % 5 != 0:
			continue
		var men: Array = []
		for id in world.visuals:
			var v: EntityVisual = world.visuals[id]
			if v.kind == "unit" and not v.flying and base.has(v.type):
				var h := Vector2(v._cur.x, v._cur.z)
				if shots.any(func(s: Array) -> bool: return (s[1] as Vector2).distance_to(h) < 6.0):
					men.append([h, h + v.drift, float(base[v.type])])
					off.append(v.drift.length())
		for which in 2:
			for i in men.size():
				var miss := 0.0
				for j in men.size():
					if i != j:
						var d: Vector2 = men[i][which] - men[j][which]
						d.y *= Crowd.DEEP
						miss = maxf(miss, 1.0 - d.length() / (float(men[i][2]) + float(men[j][2])))
				got[got.keys()[which]].append(miss)
	for k: String in got:
		var l: Array = got[k]
		print("crowd %s: %d looks, half of the room or more is missing for %.0f%%, a quarter or more for %.0f%%, none for %.0f%%" % [k, l.size(),
			100.0 * l.filter(func(x): return x >= 0.5).size() / l.size(), 100.0 * l.filter(func(x): return x >= 0.25).size() / l.size(), 100.0 * l.filter(func(x): return x < 0.05).size() / l.size()])
	off.sort()
	cost.sort()
	print("crowd drawn away from its place: middle %.2f, one in twenty more than %.2f tiles; a tick costs %.2f ms in the middle" % [off[off.size() / 2], off[off.size() * 19 / 20], cost[cost.size() / 2]])
	quit()
