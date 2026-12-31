extends SceneTree
## Plays scripted bots against each other on many maps in one process, to see whether a map favours a start
## (docs/generated-maps.md). Every seat has the same faction and the same bot, and every match is played once for each way
## round the table. Turns of a pair use different seeds. The original schedule reuses them across maps.
## --seed-base=N gives each game in the input list a distinct seed, independent of the number of parts and resume position.
## One JSON line to a match. Run again with the same settings to go on where it stopped.
##
##   godot --headless --path game -s res://sim/dev/map_matches.gd -- --maps=/abs/maps.jsonl --out=/abs/won.jsonl \
##         [--seeds=2] [--first=0] [--level=hard] [--presets=boom,rush: in turn, map by map] [--factions=hackers,suits] [--part=0/2] [--minutes=20] [--max=28800] [--every=60] [--stagger=60]
##
## --stagger: each bot makes its first decision at a tick below this, drawn from the match's seed (default 0: both at once).
## Without it two matches that differ only in their seed run alike until the first hits.
## --align-first: ask both bots at the earlier tick, then return to the original schedule from decision two.
## --every: requested wait after a decision (60 means another decision 61 ticks later). Their thinking is most of the
## cost of a match, so 60 makes one about half as dear.
## --vary=40..76: instead of --every, a wait of its own for each of a map's games, spread evenly over that range and the same for both
## bots. At one wait the games of a map are copies of each other up to the first shots, whatever their seeds.
## maps.jsonl: one map to a line, or {"map": .., "report": ..} as make_maps.gd writes it, or a map's name.
## --contact: reproduce an opening up to first damage, recording where the shooting started and who was in reach.
## Use a separate output path. Compare met and made with the original run before joining a contact to its winner.
## A line out: {map, k, turn, faction, preset, won: start or -1, starts, ticks, reason, met: first tick after damage,
## made: [[brass gathered by the start at minute 1, 2, ..] per start], army: the same for what its army cost}

const Sim := preload("res://sim/sim.gd")
const Factory := preload("res://runner/factory.gd")
const U := preload("res://runner/rutil.gd")


func _initialize() -> void:
	_main.call_deferred()


func _main() -> void:
	var o := {}
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		o[kv[0]] = kv[1] if kv.size() > 1 else "true"
	var part := str(o.get("part", "0/1")).split("/")
	var path := str(o.out) + ("" if int(part[1]) == 1 else ".%s" % part[0])
	var done := {}
	if FileAccess.file_exists(path):
		for l in FileAccess.get_file_as_string(path).split("\n", false):
			var d: Variant = JSON.parse_string(l)
			if d is Dictionary:
				done["%s/%d/%d" % [d.map, d.k, d.turn]] = true
	var f := FileAccess.open(path, FileAccess.READ_WRITE if not done.is_empty() else FileAccess.WRITE)
	f.seek_end()
	var stop := Time.get_ticks_msec() + int(float(o.get("minutes", "100000")) * 60000)
	var facs := str(o.get("factions", "hackers,suits")).split(",")
	var pres := str(o.get("presets", "")).split(",")
	var maps := []
	for l in FileAccess.get_file_as_string(str(o.maps)).split("\n", false):
		var d: Variant = JSON.parse_string(l)
		maps.append(d.map if d is Dictionary and d.has("map") else (d if d is Dictionary else l.strip_edges()))
	var job := -1
	for k in range(int(o.get("first", "0")), int(o.get("first", "0")) + int(o.get("seeds", "2"))):
		for mi in maps.size():
			var m = maps[mi]
			var name: String = m.name if m is Dictionary else str(m)
			var n: int = m.starts.size() if m is Dictionary else JSON.parse_string(FileAccess.get_file_as_string("res://data/maps/%s.json" % m)).starts.size()
			for turn in n:
				job += 1
				if job % int(part[1]) != int(part[0]) or done.has("%s/%d/%d" % [name, k, turn]):
					continue
				if Time.get_ticks_msec() > stop:
					quit()
					return
				var sd := int(o["seed-base"]) + job if o.has("seed-base") else 5000 + k * n + turn
				var every := int(o.get("every", "0"))
				if o.has("vary"):   # round k turns the table the other way in every second round, so no seating gets the short waits
					var ends := str(o.vary).split("..")
					every = int(ends[0]) + (int(ends[1]) - int(ends[0])) * (k * n + (turn + k) % n) / maxi(1, int(o.get("seeds", "2")) * n - 1)
				var r: Dictionary = await _play(m, n, sd, turn, every, int(o.get("stagger", "0")),
					facs[(k + mi / pres.size()) % facs.size()], pres[(mi + k / facs.size()) % pres.size()],
					str(o.get("level", "hard")), int(o.get("max", "28800")), o.has("contact"), o.has("seed-base"), o.has("align-first"))
				if r.is_empty():
					return
				r.merge({"map": name, "k": k, "turn": turn})
				f.store_line(JSON.stringify(r))
				f.flush()
	quit()


func _play(m: Variant, n: int, sd: int, turn: int, every: int, stagger: int, fac: String, preset: String,
		level: String, most: int, contact := false, record_schedule := false, align_first := false) -> Dictionary:
	var t0 := Time.get_ticks_msec()
	var teams := n == 4 and m is Dictionary and bool(m.get("gen", {}).get("teams", false))
	var pl := []
	for i in n:
		var c := {"type": "scripted", "level": level}
		if preset != "":
			c["preset"] = preset
		if every > 0:
			c["tune"] = {"every": every}
		var p := {"faction": fac, "controller": c, "start": (i + turn) % n}
		if teams:
			p["team"] = "ab"[((i + turn) % n) / 2]
		pl.append(p)
	var cfg := {"ruleset": "v2", "map": m, "seed": sd, "players": pl, "max_ticks": most, "time_mode": "fast"}
	var sim = Sim.new(cfg)
	if not sim.setup_error.is_empty():
		printerr(sim.setup_error)
		quit(1)
		return {}
	var ctl := []
	var ready := []
	var dice := RandomNumberGenerator.new()
	dice.seed = sd
	var last := []
	for i in n:
		ctl.append(Factory.make_controller(pl[i].controller, i, cfg).controller)
		ready.append(dice.randi_range(0, stagger - 1) if stagger > 0 else 0)
		last.append([])
	var drawn := ready.duplicate()
	if align_first:
		ready.fill(drawn.min())
	var first_ready := ready.duplicate()
	var second_ready := []
	second_ready.resize(n)
	var made := []
	var army := []
	for i in n:
		made.append([])
		army.append([])
	var met := -1
	var first := {}
	var approach := []
	while sim.winner() == -1 and sim.tick < most:
		var t: int = sim.tick
		var todo := []
		for i in n:
			if ready[i] > t or sim.out_since(i) >= 0:
				continue
			var obs: Dictionary = sim.observe(i)
			obs["last_decision"] = {"cost_ticks": 0, "cost_ms": 0, "thinking_tokens": 0}
			var res: Dictionary = await ctl[i].decide(obs, {"tick": t, "last_cost": {"ms": 0, "ticks": 0}, "time_mode": "fast", "player": i, "notes": [],
				"max_think_ms": 60000, "match_id": "", "last_results": last[i], "max_ticks": most})
			todo.append([i, res.get("commands", [])])
		for d in todo:
			var i: int = d[0]
			var wait := 0
			last[i] = []
			for raw in d[1]:
				var c: Dictionary = U.canon_cmd(raw)
				var ok := {"ok": true}
				if str(c.get("tool", "")) == "wait":
					wait = clampi(int(c.get("ticks", 1)), 1, 200)
				elif str(c.get("tool", "")) != "note":
					ok = sim.submit(i, c, -1)
				last[i].append({"cmd": c, "result": ok})
			# The matched test changes only the first call. Keep the clock of
			# the old second decision even for the bot called early this time.
			var base: int = drawn[i] if align_first and t == first_ready[i] else t
			ready[i] = maxi(base + 1 + wait, base + 10)
			if t == first_ready[i]:
				second_ready[i] = ready[i]
		sim.step()
		if contact and first.is_empty():
			if t % 10 == 0:   # where each side's armed units were, every half second
				for e in sim._order:
					if e.alive and e.owner >= 0 and e.kind == Sim.K_UNIT and e.dmg > 0:
						approach.append([t, pl[e.owner].start, Vector2(e.x, e.y) / 1000.0])
			var shots: Array = sim.events_since(t).filter(func(ev): return ev.type == "shot")
			if not shots.is_empty():
				first = _contact(sim, pl, shots, approach)
		if met < 0:
			for i in n:
				if sim.players[i].last_alert > 0:
					met = sim.tick
		if sim.tick % 1200 == 0:
			for i in n:
				var w := 0
				for e in sim._order:
					if e.alive and e.owner == i and e.kind == 0 and e.type != "worker":
						w += e.cost
				made[pl[i].start].append(sim.players[i].resources_gathered)
				army[pl[i].start].append(w)
		if contact and met >= 0:
			break
	if contact:
		return {"faction": fac, "preset": preset, "met": met, "made": made, "army": army, "first": first}
	var won := -1
	if sim.winner() >= 0 and sim.winner() < n:
		won = pl[sim.winner()].start
	var result := {"faction": fac, "preset": preset, "won": won, "starts": n, "teams": teams, "ticks": sim.tick,
		"reason": sim.win_reason(), "met": met, "made": made, "army": army, "ms": Time.get_ticks_msec() - t0}
	if record_schedule or align_first:
		result.merge({"seed": sd, "first_ready": first_ready, "level": level, "every": every, "stagger": stagger,
			"cap": most, "hash": U.hex64(sim.state_hash())})
	if align_first:
		result.merge({"drawn": drawn, "second_ready": second_ready})
	return result


## Keep simultaneous shots together. The shooter, target and nearby armed units are in map coordinates,
## so a later reading can measure distance from the front or the nearest choke without replaying the game.
func _contact(sim, pl: Array, shots: Array, approach: Array) -> Dictionary:
	var fired := []
	var nearby := []
	var arrived := []
	arrived.resize(pl.size())
	arrived.fill(-1)
	var centres := []
	for ev in shots:
		fired.append({"start": pl[ev.owner].start, "from": [ev.x, ev.y], "to": [ev.tx, ev.ty], "unit": ev.unit_type})
		centres.append(Vector2(ev.x + ev.tx, ev.y + ev.ty) * 0.5)
	for sample in approach:
		if arrived[sample[1]] < 0 and centres.any(func(c): return c.distance_to(sample[2]) <= 8.0):
			arrived[sample[1]] = sample[0]
	for e in sim._order:
		if not e.alive or e.owner < 0 or e.dmg <= 0:
			continue
		var pos := Vector2(e.x, e.y) / 1000.0
		if shots.any(func(ev): return pos.distance_to(Vector2(ev.x, ev.y)) <= 12.0 or pos.distance_to(Vector2(ev.tx, ev.ty)) <= 12.0):
			nearby.append({"start": pl[e.owner].start, "unit": e.type, "pos": [pos.x, pos.y], "range": e.rng / 1000.0, "cost": e.cost})
	return {"tick": shots[0].tick, "shots": fired, "nearby": nearby, "arrived": arrived}
