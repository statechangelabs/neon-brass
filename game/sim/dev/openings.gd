extends SceneTree
## Where does one start get its early lead in brass from? (docs/generated-maps.md, "What gives the lead")
## Plays the first minutes of a match and books every worker's time, per start, so that the difference in brass can be taken
## apart: fewer workers, workers with something else to do, or longer trips. Three ways, from the ground alone to the whole:
##   mine: nobody decides anything; the first workers mine at home            -> what the home itself gives
##   solo: the bot opens from one start, the other side stands still          -> and what the opening makes of the ground
##   both: the ordinary match                                                 -> and what the enemy does to it
##
##   godot --headless --path game -s res://sim/dev/openings.gd -- --maps=/abs/maps.jsonl [--way=mine,solo,both] [--minutes=3]
##         [--factions=hackers,suits] [--preset=] [--first=0] [--count=1000] [--out=/abs/o.jsonl] [--log]
## One JSON line for each map, way and faction: made: brass per start at every half minute; spent: worker ticks per start by
## what they did; trips; done: [tick, what] per start. --log prints done for people. --every as in map_matches.gd.
## --tune=look_first:1 sets the bot's numbers; look_first (1: along its own x, 2: along its own y) and look_knows (1) are there
## for this only.

const Sim := preload("res://sim/sim.gd")
const Factory := preload("res://runner/factory.gd")
const U := preload("res://runner/rutil.gd")
const DOING := ["to_node", "mining", "to_drop", "waiting", "building", "moving", "idle"]


func _initialize() -> void:
	_main.call_deferred()


func _main() -> void:
	var o := {}
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		o[kv[0]] = kv[1] if kv.size() > 1 else "true"
	var f: FileAccess = FileAccess.open(str(o.out), FileAccess.WRITE) if o.has("out") else null
	var lines := FileAccess.get_file_as_string(str(o.maps)).split("\n", false)
	var first := int(o.get("first", "0"))
	for i in range(first, mini(lines.size(), first + int(o.get("count", "1000")))):
		var d: Variant = JSON.parse_string(lines[i])
		var m: Dictionary = d.map if d.has("map") else d
		for way in str(o.get("way", "mine,solo,both")).split(","):
			for fac in str(o.get("factions", "hackers,suits")).split(","):
				var r := {}
				if way == "solo":           # one match per start, put together
					for s in m.starts.size():
						var one: Dictionary = await _play(m, fac, [s], o)
						for k in ["made", "spent", "trips", "done"]:
							r.get_or_add(k, []).append(one[k][s])
				else:
					r = await _play(m, fac, [] if way == "mine" else range(m.starts.size()), o)
				r.merge({"map": m.name, "way": way, "faction": fac, "preset": str(o.get("preset", "")), "tune": str(o.get("tune", ""))})
				if f != null:
					f.store_line(JSON.stringify(r))
					f.flush()
				else:
					print(JSON.stringify(r))
				if o.has("log"):
					for s in m.starts.size():
						print("  %s %s %s start %d: " % [m.name, way, fac, s], "  ".join(r.done[s].map(func(e): return "%.1fs %s" % [e[0] / 20.0, e[1]])))
	quit()


func _play(m: Dictionary, fac: String, bots: Array, o: Dictionary) -> Dictionary:
	var n: int = m.starts.size()
	var pl := []
	for i in n:
		var c := {"type": "scripted", "level": "hard"}
		if o.has("preset") and str(o.preset) != "":
			c["preset"] = str(o.preset)
		var tune := {}
		if o.has("every"):
			tune["every"] = int(o.every)
		for kv in str(o.get("tune", "")).split(",", false):
			tune[kv.get_slice(":", 0)] = int(kv.get_slice(":", 1))
		if not tune.is_empty():
			c["tune"] = tune
		pl.append({"faction": fac, "controller": c, "start": i})
	var most := int(float(o.get("minutes", "3")) * 1200)
	var cfg := {"ruleset": "v2", "map": m, "seed": int(o.get("seed", "5000")), "players": pl, "max_ticks": 28800, "time_mode": "fast"}
	var sim = Sim.new(cfg)
	var ctl := []
	var ready := []
	var last := []
	for i in n:
		ctl.append(Factory.make_controller(pl[i].controller, i, cfg).controller if i in bots else null)
		ready.append(0)
		last.append([])
	if bots.is_empty():
		for p in n:
			var ob: Dictionary = sim.observe(p)
			var nodes: Array = ob.visible_resources
			nodes.sort_custom(func(a, b): return a.id < b.id)
			for i in ob.own.units.size():
				sim.submit(p, {"tool": "gather", "units": [ob.own.units[i].id], "node": nodes[i % nodes.size()].id})
	var made := []
	var spent := []
	var trips := []
	var done := []
	for i in n:
		made.append([])
		spent.append({})
		for k in DOING:
			spent[i][k] = 0
		trips.append(0)
		done.append([])
	var known := {}          # entity -> [seat, type, finished, where it was last]
	while sim.winner() == -1 and sim.tick < most:
		var t: int = sim.tick
		for i in n:
			if ctl[i] == null or ready[i] > t:
				continue
			var obs: Dictionary = sim.observe(i)
			obs["last_decision"] = {"cost_ticks": 0, "cost_ms": 0, "thinking_tokens": 0}
			var res: Dictionary = await ctl[i].decide(obs, {"tick": t, "last_cost": {"ms": 0, "ticks": 0}, "time_mode": "fast", "player": i, "notes": [],
				"max_think_ms": 60000, "match_id": "", "last_results": last[i], "max_ticks": 28800})
			var wait := 0
			last[i] = []
			for raw in res.get("commands", []):
				var c: Dictionary = U.canon_cmd(raw)
				var ok := {"ok": true}
				if str(c.get("tool", "")) == "wait":
					wait = clampi(int(c.get("ticks", 1)), 1, 200)
				elif str(c.get("tool", "")) != "note":
					ok = sim.submit(i, c, -1)
				last[i].append({"cmd": c, "result": ok})
			ready[i] = maxi(t + 1 + wait, t + 10)
		var had := range(n).map(func(i): return sim.players[i].resources_gathered)
		sim.step()
		for i in n:
			if sim.players[i].resources_gathered > had[i]:
				trips[i] += 1
		_book(sim, spent, done, known, m)
		if sim.tick % 600 == 0:
			for i in n:
				made[i].append(sim.players[i].resources_gathered)
	return {"made": made, "spent": spent, "trips": trips, "done": done}


## Every worker's tick goes to one thing; what is new goes into `done`, places as steps from the headquarters' middle, seen
## from the home's own corner, so that two starts that do the same have the same lines.
func _book(sim, spent: Array, done: Array, known: Dictionary, m: Dictionary) -> void:
	for id in known.keys():
		if not sim.ents.has(id) or not sim.ents[id].alive:
			done[known[id][0]].append([sim.tick, "lost " + known[id][1] + known[id][3]])
			known.erase(id)
	for e in sim._order:
		if e.owner < 0 or not e.alive:
			continue
		var s: int = e.owner
		if not known.has(e.id):
			known[e.id] = [s, e.type, e.done or e.type == "hq", ""]
			if sim.tick > 1:
				done[s].append([sim.tick, ("+" if e.kind == Sim.K_UNIT else "site ") + e.type + ("" if e.kind == Sim.K_UNIT else _place(e, m, s))])
		elif e.kind == Sim.K_BUILDING and e.done and not known[e.id][2]:
			known[e.id][2] = true
			done[s].append([sim.tick, "done " + e.type])
		known[e.id][3] = _place(e, m, s)
		if e.kind != Sim.K_UNIT or e.type != "worker":
			continue
		var what := "moving"
		if e.order == Sim.O_GATHER:
			what = "waiting" if e.waiting else ["to_node", "mining", "to_drop"][e.gphase]
		elif e.order == Sim.O_BUILD:
			what = "building"
		elif e.order == Sim.O_IDLE:
			what = "idle"
		spent[s][what] += 1


func _place(e, m: Dictionary, s: int) -> String:
	var x: float = e.x / 1000.0 - m.starts[s].x
	var y: float = e.y / 1000.0 - m.starts[s].y
	var fr: Array = m.get("frames", [[0, 0, 0], [0, 1, 1]])[s]
	x = -x if fr[1] == 1 else x
	y = -y if fr[2] == 1 else y
	return " (%.1f, %.1f)" % ([y, x] if fr[0] == 1 else [x, y])
