extends RefCounted
## Observation-aware repair of common small-model tool-call mistakes, applied
## before §5 validation. Every repair is reported (goes to the trace "raw.repairs"),
## so training data can tell repaired calls apart. Disable with config "repair": false.
##   train   building:"barracks" (a type)   -> id of own done building of that type with shortest queue
##   build   missing/invalid unit            -> an own worker (idle first)
##   gather  missing node                    -> visible brass node nearest to the units
##   gather/attack/move: unit ids that are not ours are dropped (if any remain)
##   attack  target:"hq"/"enemy hq"          -> visible or last-known enemy hq id, nearest the attackers if several
##   train   building that cannot train unit -> a building whose available.train lists it
##   build   x,y not in available.build_spots -> nearest suggested spot of that footprint
## Ruleset v2 only (obs.ruleset "v2"; docs/spec-v2.md), on top of the above:
##   build   footprints from the v2 data (turret 2x2 -> "2x2" spots); a depot snaps to the nearest 3x3 spot or free
##           expansion site; a sensor (1x1, any explored open tile) is never moved; the tile of an own unfinished
##           building of that type stays, because there the order means "go on with it" (spec-v2 §8, #176)
##   research building:"lab" (a type) or a building that cannot start the tech -> a lab whose
##           available.research lists it (else any own finished lab)
##   use_ability sweep: unit -> own hq; a target id instead of x,y -> that entity's position
##   use_ability jam/hijack: unit that lacks the ability -> the own unit with it (ready first) nearest the target

const _Rules = preload("res://ai/game_rules.gd")

## Goes up whenever the same answer of a model would come out as different commands. A trace names it (match_start and
## raw "repair_version"; a trace without one is version 1), so that games from before and after are told apart.
##   2  2026-12-29  v2: a build on an own unfinished building goes on with it instead of starting another (#176),
##                  also when it names the building's centre tile
##   3  v2: reserve workers for explicit orders before assigning distinct workers to repaired builds (#183)
##   4  multi-seat: attack target "hq"/"enemy hq" picks the enemy hq nearest the attackers (visible first)
##   5  unit lists: ids validation reads (e.g. "#5") count for attack hq targeting and survive cleanup alike
const VERSION := 5
const _Tools := preload("res://ai/tools.gd")


static func _own_units(obs: Dictionary) -> Array:
	var out: Array = []
	for u in obs.get("own", {}).get("units", []):
		if u.has("ids"):
			for id in u.ids:
				out.append({"id": int(id), "type": u.get("type", ""), "x": float(u.center[0]), "y": float(u.center[1]), "state": "unknown"})
		else:
			out.append(u)
	return out


static func _own_buildings(obs: Dictionary) -> Array:
	var own: Dictionary = obs.get("own", {})
	var out: Array = []
	if typeof(own.get("hq")) == TYPE_DICTIONARY:
		var h: Dictionary = own.hq.duplicate()
		h["type"] = "hq"
		out.append(h)
	out.append_array(own.get("buildings", []))
	return out


static func _num(v: Variant) -> bool:
	return typeof(v) in [TYPE_INT, TYPE_FLOAT] or (typeof(v) == TYPE_STRING and String(v).is_valid_float())


## Explicit commands in either direction take priority. Reserve only within
## this answer. A later gather must not silently cancel a build we repaired.
static func repair_batch(calls: Array, obs: Dictionary, rs: String) -> Dictionary:
	var rows := calls.map(func(c): return repair(c, obs, rs, rs == "v2"))
	if rows.any(func(r): return r.has("builder")):
		var used := {}
		var units := _own_units(obs)
		var map: Dictionary = obs.get("map", {})
		var check := func(c): return _Tools.validate(c, int(map.get("w", 64)), int(map.get("h", 64)), rs,
			_Rules.mechs_of(obs), not _Rules.seats_of(obs).is_empty(), _Rules.extras_of(obs))
		for r in rows:
			if r.has("builder"):
				continue
			var v: Dictionary = check.call(r.call)
			if v.ok:
				match v.cmd.tool:
					"build", "use_ability":
						used[v.cmd.unit] = true
					"move", "attack", "attack_move", "stop", "gather":
						for id in v.cmd.units:
							used[id] = true
		for r in rows:
			if r.has("builder"):
				var id := _assign_worker(r.builder, units, used, r.repairs, rs)
				if id >= 0 and check.call(r.call).ok:
					used[id] = true
	var repairs := []
	for r in rows:
		repairs.append_array(r.repairs)
	return {"calls": rows.map(func(r): return r.call), "repairs": repairs}


static func _assign_worker(args: Dictionary, units: Array, used: Dictionary, reps: Array, rs: String) -> int:
	var pick := -1
	for w in units:
		if w.get("type") == "worker" and not used.has(int(w.id)) and (pick < 0 or w.get("state") == "idle"):
			pick = int(w.id)
			if w.get("state") == "idle":
				break
	if rs == "v2":
		for key in ["worker", "worker_id", "builder", "unit"]:
			args.erase(key)
	if pick >= 0:
		args.erase("worker")
		args["unit"] = pick
		reps.append("build.unit -> worker %d" % pick)
	elif rs == "v2":
		# Validation records a missing worker. The trace still has the original call.
		reps.append("build.unit: no unassigned worker")
	return pick


## call: {"name", "arguments"} or {"tool", ...}. Returns {"call": fixed, "repairs": [String]}.
static func repair(call: Variant, obs: Dictionary, ruleset: String = "", defer_worker := false) -> Dictionary:
	if typeof(call) != TYPE_DICTIONARY:
		return {"call": call, "repairs": []}
	var rs := ruleset if ruleset in _Rules.RULESETS else _Rules.ruleset_of(obs)
	var c: Dictionary = call.duplicate(true)
	var args: Dictionary
	var name := ""
	var wrapped := false
	if c.has("tool"):
		name = String(c.tool)
		args = c
	else:
		var f: Dictionary = c.get("function", c) if typeof(c.get("function")) == TYPE_DICTIONARY else c
		name = String(f.get("name", ""))
		for k in ["tool_call", "function", "action", "command", "tool_name"]:
			if name == "" and typeof(f.get(k)) == TYPE_STRING:
				name = String(f[k])
		var a: Variant = f.get("arguments", f.get("parameters", null))
		if a == null and rs == "v2" and name == "build":
			a = f.get("args", f.get("input"))
		if a == null:
			a = {}   # flat form: the arguments sit beside the name
			for k in f:
				if not (k in ["name", "tool_call", "function", "action", "command", "tool_name"]):
					a[k] = f[k]
		if typeof(a) == TYPE_STRING:
			var j := JSON.new()
			a = j.data if j.parse(a) == OK else {}
		if typeof(a) != TYPE_DICTIONARY:
			return {"call": call, "repairs": []}
		args = a
		wrapped = true
	var reps: Array = []
	var needs_worker := false
	var units := _own_units(obs)
	var own_ids := {}
	for u in units:
		own_ids[int(u.id)] = u
	var buildings := _own_buildings(obs)
	match name:
		"train":
			var b: Variant = args.get("building", null)
			if typeof(b) == TYPE_STRING and not String(b).is_valid_int():
				var want := String(b).to_lower().strip_edges()
				var best: Dictionary = {}
				for bd in buildings:
					if String(bd.get("type", "")) == want and bd.get("done", true):
						if best.is_empty() or bd.get("queue", []).size() < best.get("queue", []).size():
							best = bd
				if not best.is_empty():
					args["building"] = int(best.id)
					reps.append("train.building '%s' -> %d" % [want, int(best.id)])
			_fix_train_building(args, obs, buildings, reps)
		"build":
			_snap_build_spot(args, obs, reps, rs)
			var u: Variant = args.get("unit", args.get("worker", null))
			if rs == "v2":
				u = _Tools._to_int(args.get("unit", args.get("worker", args.get("builder", args.get("worker_id")))))
			if u == null or not (_num(u) and own_ids.has(int(float(u))) and own_ids[int(float(u))].get("type", "") == "worker"):
				if defer_worker:
					needs_worker = true
				else:
					_assign_worker(args, units, {}, reps, rs)
		"gather":
			if not args.has("node") and not args.has("node_id"):
				var c0 := Vector2.ZERO
				var n := 0
				for id in args.get("units", []):
					if _num(id) and own_ids.has(int(float(id))):
						var uu: Dictionary = own_ids[int(float(id))]
						c0 += Vector2(float(uu.x), float(uu.y))
						n += 1
				if n > 0:
					c0 /= n
					var best_id := -1
					var bd2 := INF
					for r in obs.get("visible_resources", []):
						var d := Vector2(float(r.x), float(r.y)).distance_to(c0)
						if int(r.get("amount", 1)) > 0 and d < bd2:
							bd2 = d
							best_id = int(r.id)
					if best_id >= 0:
						args["node"] = best_id
						reps.append("gather.node -> nearest %d" % best_id)
			# only workers gather
			var us: Variant = args.get("units", null)
			if typeof(us) == TYPE_ARRAY:
				var ws: Array = us.filter(func(id): return _num(id) and own_ids.has(int(float(id))) and own_ids[int(float(id))].get("type", "") == "worker")
				if not ws.is_empty() and ws.size() < us.size():
					args["units"] = ws
					reps.append("gather.units: dropped %d non-workers" % (us.size() - ws.size()))
		"attack":
			var t: Variant = args.get("target", null)
			if typeof(t) == TYPE_STRING and not String(t).is_valid_int() and String(t).to_lower().contains("hq"):
				var hid := _pick_enemy_hq(args, obs, own_ids)
				if hid >= 0:
					args["target"] = hid
					reps.append("attack.target '%s' -> %d" % [t, hid])
	if rs == "v2":
		_repair_v2(name, args, obs, units, buildings, reps)
	# Drop foreign ids from unit lists (keep the call if any own id remains), resolving the same argument key
	# (canonical, aliased or string) and filtering it the same way as attack targeting.
	if name in ["move", "attack", "attack_move", "stop", "gather"]:
		var ukey := _unit_arg_key(args)
		if ukey != "":
			var raw: Variant = args[ukey]
			# The v1 golden records stop strings left as written; keep that legacy case frozen.
			var frozen_v1_stop := rs == "v1" and name == "stop" and typeof(raw) == TYPE_STRING
			if not frozen_v1_stop:
				var mine := _own_unit_ids(raw, own_ids)
				var dropped := 0
				for e in _raw_unit_entries(raw):
					if _own_id(e, own_ids) < 0:
						dropped += 1
				if dropped > 0 and not mine.is_empty():
					reps.append("%s.units: dropped %d unknown ids" % [name, dropped])
					args[ukey] = mine
	if wrapped:
		c = {"name": name, "arguments": args}
	else:
		c = args
	var out := {"call": c, "repairs": reps}
	if needs_worker:
		out["builder"] = args
	return out


## attack target "hq" with several enemy seats: the enemy hq nearest the attacking units (visible ones first,
## ties to the smallest id).
static func _pick_enemy_hq(args: Dictionary, obs: Dictionary, own_ids: Dictionary) -> int:
	var valid: Array = _hq_candidates(obs.get("visible_enemies", []))
	if valid.is_empty():
		valid = _hq_candidates(obs.get("known_enemy_buildings", []))
	if valid.is_empty():
		return -1
	var origin: Variant = _attack_origin(args, obs, own_ids)
	var best := -1
	var best_d := INF
	for c in valid:
		var d := INF
		if origin != null and c.p != null:
			d = (c.p as Vector2).distance_to(origin)
		if best < 0 or d < best_d or (d == best_d and int(c.id) < best):
			best_d = d
			best = int(c.id)
	return best


static func _hq_candidates(entries: Variant) -> Array:
	var out: Array = []
	if typeof(entries) != TYPE_ARRAY:
		return out
	for e in entries:
		if typeof(e) != TYPE_DICTIONARY or String(e.get("type", "")) != "hq":
			continue
		var id: Variant = _Tools._to_int(e.get("id", null))
		if id == null or int(id) < 0:
			continue
		out.append({"id": int(id), "p": _xy(e)})
	return out


static func _xy(e: Dictionary) -> Variant:
	var x: Variant = _Tools._to_num(e.get("x", null))
	var y: Variant = _Tools._to_num(e.get("y", null))
	if x == null or y == null:
		return null
	var f := Vector2(float(x), float(y))
	if is_nan(f.x) or is_inf(f.x) or is_nan(f.y) or is_inf(f.y):
		return null
	return f


static func _attack_origin(args: Dictionary, obs: Dictionary, own_ids: Dictionary) -> Variant:
	var sum := Vector2.ZERO
	var n := 0
	for id in _own_unit_ids(_unit_arg(args), own_ids):
		var u: Dictionary = own_ids[int(id)]
		var p: Variant = _xy(u)
		if p == null:
			continue
		sum += (p as Vector2)
		n += 1
	if n > 0:
		return sum / float(n)
	var hq: Variant = obs.get("own", {}).get("hq", null)
	if typeof(hq) == TYPE_DICTIONARY:
		return _xy(hq)
	return null


static func _unit_arg_key(args: Dictionary) -> String:
	for k in args:
		var key := String(k).strip_edges().to_lower()
		if key == "units" or String(_Tools.ARG_ALIASES.get(key, "")) == "units":
			return String(k)
	return ""


static func _unit_arg(args: Dictionary) -> Variant:
	var key := _unit_arg_key(args)
	return args[key] if key != "" else null


## Raw entries from a possibly scalar/string/JSON/comma unit list.
static func _raw_unit_entries(raw: Variant) -> Array:
	if raw == null:
		return []
	if typeof(raw) == TYPE_STRING:
		var s: String = raw.strip_edges()
		if s.begins_with("["):
			var j := JSON.new()
			if j.parse(s) == OK:
				raw = j.data
		elif s.contains(","):
			raw = Array(s.split(",", false))
	if typeof(raw) in [TYPE_ARRAY, TYPE_PACKED_INT32_ARRAY, TYPE_PACKED_INT64_ARRAY, TYPE_PACKED_FLOAT32_ARRAY, TYPE_PACKED_FLOAT64_ARRAY]:
		var out: Array = []
		for e in raw:
			out.append(e)
		return out
	return [raw]


## Convert one id as validation reads it ("#5", "5" and 5 mean unit 5); -1 if not an own unit.
static func _own_id(e: Variant, own_ids: Dictionary) -> int:
	var id: Variant = _Tools._to_int(e)
	if id == null or int(id) < 0 or not own_ids.has(int(id)):
		return -1
	return int(id)


## Own unit ids from a possibly aliased/scalar/string list, converted as validation reads them (so "#5", "5" and
## 5 all mean unit 5), skipping unusable entries so one bad id does not discard the survivors. Used both for attack
## targeting and final command cleanup so the two always agree.
static func _own_unit_ids(raw: Variant, own_ids: Dictionary) -> Array:
	var out: Array = []
	for e in _raw_unit_entries(raw):
		var id := _own_id(e, own_ids)
		if id >= 0 and not out.has(id):
			out.append(id)
	return out


## train at a building that cannot make that unit (e.g. worker at a barracks) ->
## the building whose obs.available.train lists the unit (shortest queue).
static func _fix_train_building(args: Dictionary, obs: Dictionary, buildings: Array, reps: Array) -> void:
	var avail: Variant = obs.get("available", {}).get("train", null)
	var b: Variant = args.get("building", null)
	var unit := String(args.get("unit", args.get("type", "")))
	if typeof(avail) != TYPE_DICTIONARY or avail.is_empty() or not _num(b) or unit == "":
		return
	var bid := int(float(b))
	var lst: Variant = avail.get(str(bid), null)
	if typeof(lst) == TYPE_ARRAY and lst.has(unit):
		return
	var known := false
	for bd in buildings:
		if int(bd.get("id", -1)) == bid:
			known = true
	if not known:
		return
	var best := -1
	var best_q := 1 << 30
	for k in avail:
		if typeof(avail[k]) == TYPE_ARRAY and avail[k].has(unit):
			var q := 0
			for bd in buildings:
				if int(bd.get("id", -1)) == int(k):
					q = bd.get("queue", []).size()
			if q < best_q:
				best_q = q
				best = int(k)
	if best >= 0 and best != bid:
		args["building"] = best
		reps.append("train.building %d cannot train %s -> %d" % [bid, unit, best])


## build at x,y that the sim did not suggest -> nearest obs.available.build_spots entry
## for that footprint (only when spots are given; otherwise the call is left alone).
static func _snap_build_spot(args: Dictionary, obs: Dictionary, reps: Array, rs: String = "v1") -> void:
	var spots: Variant = obs.get("available", {}).get("build_spots", null)
	var bt := String(args.get("building", ""))
	if typeof(spots) != TYPE_DICTIONARY or bt == "" or not _num(args.get("x")) or not _num(args.get("y")):
		return
	if rs == "v2" and obs.has("reports") and bt in ["decoy_tank", "decoy_factory"]:
		return   # the location of a bluff is deliberate, including away from home
	if rs == "v2" and (bt == "sensor" or bt == "refinery"):
		return   # sensor: valid on any explored open tile; refinery: needs a depot within 6 tiles, no listed spots
	if rs == "v2" and _on_own_site(args, obs, bt, reps):
		return
	var fp := _Rules.footprint(bt, String(obs.get("faction", "hackers"))) if rs != "v2" \
		else _Rules.footprint(bt, String(obs.get("faction", "hackers")), "v2")
	var lst: Variant = spots.get("%dx%d" % [fp.x, fp.y], null)
	if rs == "v2" and bt == "depot":
		# A depot also belongs on a free expansion site (its x,y is a valid depot top-left).
		lst = (lst.duplicate() if typeof(lst) == TYPE_ARRAY else [])
		for e in obs.get("available", {}).get("expansions", []):
			if typeof(e) == TYPE_DICTIONARY and (e.get("taken", null) == null or String(e.taken) == ""):
				lst.append([int(e.get("x", 0)), int(e.get("y", 0))])
	if typeof(lst) != TYPE_ARRAY or lst.is_empty():
		return
	var x := int(float(args.x))
	var y := int(float(args.y))
	var best: Array = []
	var bd := INF
	for s in lst:
		if typeof(s) != TYPE_ARRAY or s.size() < 2:
			continue
		if int(s[0]) == x and int(s[1]) == y:
			return
		var d := Vector2(x, y).distance_to(Vector2(float(s[0]), float(s[1])))
		if d < bd:
			bd = d
			best = s
	if not best.is_empty():
		args["x"] = int(best[0])
		args["y"] = int(best[1])
		reps.append("build (%d,%d) -> suggested spot (%d,%d)" % [x, y, int(best[0]), int(best[1])])


## Whether a build names an own unfinished building of its type: then it resumes that building. Its top-left tile is
## what the tool takes; the centre tile is what the state prints first ("barracks 55 at (14,10) (... top-left 13,9 ...)"),
## so a build there is sent to the same building.
static func _on_own_site(args: Dictionary, obs: Dictionary, bt: String, reps: Array) -> bool:
	var at := Vector2i(int(float(args.x)), int(float(args.y)))
	var sites: Array = _own_buildings(obs).filter(func(b): return String(b.get("type", "")) == bt and not b.get("done", true) and b.has("tile"))
	for b in sites:
		if at == Vector2i(int(b.tile[0]), int(b.tile[1])):
			return true
	for b in sites:
		if at == Vector2i(int(b.x), int(b.y)):
			args["x"] = int(b.tile[0])
			args["y"] = int(b.tile[1])
			reps.append("build (%d,%d) -> own unfinished %s %d at (%d,%d)" % [at.x, at.y, bt, int(b.id), args.x, args.y])
			return true
	return false


# ---------------------------------------------------------------------------
# Ruleset v2 repairs (research, use_ability variants). Never runs for v1 observations.
# ---------------------------------------------------------------------------

static func _repair_v2(name: String, args: Dictionary, obs: Dictionary, units: Array, buildings: Array, reps: Array) -> void:
	match name:
		"research":
			_fix_research_building(args, obs, buildings, reps)
		"use_ability":
			var ab := String(args.get("ability", args.get("name", args.get("ability_name", "")))).strip_edges().to_lower()
			if ab == "sweep":
				_fix_sweep(args, obs, buildings, reps)
			elif ab in ["jam", "hijack"]:
				_fix_caster(args, obs, units, ab, reps)


## research at a type name or at a building that cannot start the tech -> the lab whose available.research lists it.
static func _fix_research_building(args: Dictionary, obs: Dictionary, buildings: Array, reps: Array) -> void:
	var tech := String(args.get("tech", "")).strip_edges().to_lower()
	var avail: Variant = obs.get("available", {}).get("research", {})
	var b: Variant = args.get("building", args.get("lab", null))
	var labs: Array = buildings.filter(func(bd): return String(bd.get("type", "")) == "lab" and bd.get("done", true))
	if _num(b):
		var bid := int(float(b))
		if typeof(avail) == TYPE_DICTIONARY and typeof(avail.get(str(bid))) == TYPE_ARRAY and (tech == "" or avail[str(bid)].has(tech)):
			return
		if labs.any(func(l): return int(l.id) == bid) and (typeof(avail) != TYPE_DICTIONARY or avail.is_empty()):
			return
	var best := -1
	if typeof(avail) == TYPE_DICTIONARY:
		var keys: Array = avail.keys()
		keys.sort_custom(func(p, q): return int(p) < int(q))
		for k in keys:
			if typeof(avail[k]) == TYPE_ARRAY and (tech == "" or avail[k].has(tech)):
				best = int(k)
				break
	if best < 0 and not labs.is_empty() and not _num(b):
		best = int(labs[0].id)
	if best >= 0 and (not _num(b) or int(float(b)) != best):
		args.erase("lab")
		args["building"] = best
		reps.append("research.building %s -> lab %d" % [str(b), best])


## sweep is cast by the hq at x,y: fix the caster, and turn a target id into its position.
static func _fix_sweep(args: Dictionary, obs: Dictionary, buildings: Array, reps: Array) -> void:
	var hq: Dictionary = {}
	for bd in buildings:
		if String(bd.get("type", "")) == "hq":
			hq = bd
	var u: Variant = args.get("unit", null)
	if not hq.is_empty() and not (_num(u) and int(float(u)) == int(hq.id)):
		args["unit"] = int(hq.id)
		reps.append("use_ability.unit %s -> hq %d (sweep)" % [str(u), int(hq.id)])
	if not (_num(args.get("x")) and _num(args.get("y"))) and _num(args.get("target")):
		var tid := int(float(args.target))
		var lists: Array = [obs.get("visible_enemies", []), obs.get("known_enemy_buildings", []), obs.get("masts", []),
			obs.get("visible_resources", [])]
		for lst in lists:
			for e in lst:
				if typeof(e) == TYPE_DICTIONARY and int(e.get("id", -1)) == tid:
					args["x"] = float(e.get("x", 0))
					args["y"] = float(e.get("y", 0))
					args.erase("target")
					reps.append("sweep target %d -> x,y (%d,%d)" % [tid, int(args.x), int(args.y)])
					return


## jam/hijack from a unit that does not have that ability -> the own unit that has it (ready first), nearest the target.
static func _fix_caster(args: Dictionary, obs: Dictionary, units: Array, ab: String, reps: Array) -> void:
	var u: Variant = args.get("unit", null)
	var casters: Array = units.filter(func(x): return String(x.get("ability", "")) == ab)
	if casters.is_empty():
		return
	if _num(u) and casters.any(func(x): return int(x.id) == int(float(u))):
		return
	var tp := Vector2(-1, -1)
	if _num(args.get("target")):
		for e in obs.get("visible_enemies", []):
			if int(e.get("id", -1)) == int(float(args.target)):
				tp = Vector2(float(e.get("x", 0)), float(e.get("y", 0)))
	var best: Dictionary = {}
	var best_s := INF
	for c in casters:
		var s := (0.0 if int(c.get("ability_ready_in", 0)) <= 0 else 1000.0)
		if tp.x >= 0:
			s += Vector2(float(c.get("x", 0)), float(c.get("y", 0))).distance_to(tp)
		if s < best_s - 0.0001:
			best_s = s
			best = c
	args["unit"] = int(best.id)
	reps.append("use_ability.unit %s -> %s %d (%s)" % [str(u), String(best.get("type", "")), int(best.id), ab])
