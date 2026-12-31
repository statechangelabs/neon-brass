extends RefCounted
## Microscenarios (docs/scenarios.md, issue #58): small tactical drills that start from a scenario file
## instead of the usual HQ + four workers, and end by the scenario's goal, a fail condition or its tick limit,
## with a result ("win" | "lose" | "timeout") and a score 0-100 for seat 0, the side under test.
##
## A match config selects one with "scenario": a name (res://data/scenarios/<name>.json), a path, or the spec
## dictionary itself. Sim._init then calls sim_config() for the effective config (the scenario's ruleset, rules,
## map, tick limit and factions) and Run.setup() in place of the normal start. Without "scenario" nothing here
## runs, so full matches, v1 and v2 alike, are unchanged.
##
## Determinism: everything here reads and writes integer sim state only, inside Sim.step() (Run.update), so a
## scenario replays to the same state_hash like any match. Run's own state is mixed into state_hash.

const DIR := "res://data/scenarios/"
const FORMAT := 1
const MT := 1000
const Shift := preload("res://sim/shift.gd")   # goal "steps": a guided scenario (docs/first-shift.md)
const Breakers := preload("res://sim/breakers.gd")
const Airships := preload("res://sim/airships.gd")
const GOALS := ["destroy", "survive", "hold", "gather", "steps"]
const FAILS := ["lose_all", "protect", "enemy_in_zone"]
const RESULTS := ["win", "lose", "timeout"]
const MAX_TICKS := 72000
## Score weights by goal type (a spec's "score" overrides any of them). A win scores win + speed x the share of
## the tick limit left + preserve x the share of seat 0's starting unit value (hp-weighted) still alive; a loss or
## timeout scores progress x the goal progress. Survive goals always run to the limit, so speed is 0 there.
const DEFAULT_SCORE := {
	"destroy": {"win": 60, "speed": 20, "preserve": 20, "progress": 40},
	"survive": {"win": 60, "speed": 0, "preserve": 40, "progress": 40},
	"hold": {"win": 60, "speed": 20, "preserve": 20, "progress": 40},
	"gather": {"win": 60, "speed": 20, "preserve": 20, "progress": 40},
	"steps": {"win": 100, "speed": 0, "preserve": 0, "progress": 40},
}
const UNIT_TYPES_V1 := ["worker", "infantry", "tank"]
const UNIT_TYPES_V2 := ["worker", "infantry", "antiarmor", "tank", "siege", "drone"]
const BUILD_TYPES_V1 := ["hq", "barracks", "factory"]
const BUILD_TYPES_V2 := ["hq", "barracks", "factory", "depot", "turret", "lab", "sensor", "bastion", "refinery"]
const FACTIONS := ["hackers", "suits"]


# ---------------------------------------------------------------- files

## Scenario names in res://data/scenarios/, sorted.
static func list_names() -> Array:
	var out: Array = []
	var d := DirAccess.open(DIR)
	if d == null:
		return out
	for f in d.get_files():
		var fn := String(f).trim_suffix(".remap")
		if fn.ends_with(".json") and not fn.begins_with("_"):
			out.append(fn.get_basename())
	out.sort()
	return out


## The file path a scenario value names: a bare name or file name lives in res://data/scenarios/.
static func path_of(v: String) -> String:
	if v.begins_with("res://") or v.begins_with("user://") or v.begins_with("/"):
		return v
	return DIR + v + ("" if v.ends_with(".json") else ".json")


## Resolve a "scenario" config value (name, file name, path or spec dict) and validate it.
## Returns {"spec": Dictionary (normalised, defaults filled), "error": String ("" when ok)}.
static func load_spec(v: Variant) -> Dictionary:
	var raw: Variant = v
	if v is String:
		var p := path_of(v)
		if not FileAccess.file_exists(p):
			return {"spec": {}, "error": "scenario '%s' not found (%s)" % [v, p]}
		raw = JSON.parse_string(FileAccess.get_file_as_string(p))
		if not (raw is Dictionary):
			return {"spec": {}, "error": "scenario %s is not a JSON object" % p}
		if not raw.has("name"):
			raw["name"] = p.get_file().get_basename()
	if not (raw is Dictionary):
		return {"spec": {}, "error": "scenario must be a name, a path or an object"}
	var spec := normalize(raw)
	var errs := validate(spec)
	if not errs.is_empty():
		return {"spec": spec, "error": "scenario %s: %s" % [str(spec.get("name", "?")), "; ".join(errs)]}
	return {"spec": spec, "error": ""}


## Integral floats -> int (JSON numbers are floats), recursively; positions stay as they are.
static func _norm(v: Variant) -> Variant:
	match typeof(v):
		TYPE_FLOAT:
			var f: float = v
			return int(f) if f == floorf(f) and absf(f) < 1.0e15 else f
		TYPE_DICTIONARY:
			var out := {}
			for k in v:
				out[k] = _norm(v[k])
			return out
		TYPE_ARRAY:
			var arr: Array = []
			for x in v:
				arr.append(_norm(x))
			return arr
	return v


## A copy with defaults filled in: format, title, ruleset, fail list, score weights, opponent script.
static func normalize(raw: Dictionary) -> Dictionary:
	var s: Dictionary = _norm(raw.duplicate(true))
	s["format"] = int(s.get("format", FORMAT))
	s["name"] = str(s.get("name", "scenario"))
	s["title"] = str(s.get("title", s["name"]))
	s["skill"] = str(s.get("skill", ""))
	s["brief"] = str(s.get("brief", ""))
	var rs := str(s.get("ruleset", "v1"))
	s["ruleset"] = "v1" if rs == "" else rs
	s["tick_limit"] = int(s.get("tick_limit", 1200))
	if not (s.get("zones") is Dictionary):
		s["zones"] = {}
	if not (s.get("goal") is Dictionary):
		s["goal"] = {"type": "destroy"}
	if not s.has("fail"):
		s["fail"] = [{"type": "lose_all"}]
	elif s["fail"] is Dictionary:
		s["fail"] = [s["fail"]]
	var gt := str(s["goal"].get("type", ""))
	var sc: Dictionary = DEFAULT_SCORE.get(gt, DEFAULT_SCORE["destroy"]).duplicate()
	if s.get("score") is Dictionary:
		for k in sc:
			if s["score"].has(k):
				sc[k] = int(s["score"][k])
	s["score"] = sc
	if not (s.get("opponent") is Dictionary):
		s["opponent"] = {}
	if not (s["opponent"].get("script") is Array):
		s["opponent"]["script"] = []
	return s


## Problems with a normalised spec ([] = valid). Checks what Run.setup relies on, so a bad file fails at load
## time with a readable message instead of mid-match.
static func validate(s: Dictionary) -> Array:
	var e: Array = []
	if int(s.get("format", FORMAT)) != FORMAT:
		e.append("format %s is not supported (this build reads format %d)" % [str(s.get("format")), FORMAT])
	var rs := str(s.get("ruleset", "v1"))
	if not rs in ["v1", "v2"]:
		e.append("ruleset must be v1 or v2")
	var v2 := rs == "v2"
	var lim := int(s.get("tick_limit", 0))
	if lim < 20 or lim > MAX_TICKS:
		e.append("tick_limit must be 20..%d" % MAX_TICKS)
	# map
	var W := 0
	var H := 0
	var rows: Array = []
	var m: Variant = s.get("map", null)
	if m is Dictionary:
		W = int(m.get("width", 0))
		H = int(m.get("height", 0))
		rows = m.get("tiles", []) if m.get("tiles") is Array else []
		if W < 8 or H < 8 or W > 128 or H > 128:
			e.append("map width/height must be 8..128")
		for r in m.get("resources", []):
			if not (r is Dictionary) or not _in_map(float(r.get("x", -1)), float(r.get("y", -1)), W, H):
				e.append("map resource outside the map: %s" % str(r))
	elif m is String and m != "":
		var mp := String(m)
		if not mp.begins_with("res://") and not mp.begins_with("user://") and not mp.begins_with("/"):
			mp = "res://data/maps/" + mp + ("" if mp.ends_with(".json") else ".json")
		var md: Variant = JSON.parse_string(FileAccess.get_file_as_string(mp)) if FileAccess.file_exists(mp) else null
		if not (md is Dictionary):
			e.append("map file %s not found" % mp)
		else:
			W = int(md.get("width", 64))
			H = int(md.get("height", 64))
			rows = md.get("tiles", [])
	else:
		e.append("map is required (an inline {width, height, tiles, resources} or a map name)")
	# sides
	var tags := {}
	var sides: Variant = s.get("sides", null)
	if not (sides is Array) or sides.size() != 2:
		e.append("sides must list exactly 2 sides")
		sides = []
	var utypes: Array = UNIT_TYPES_V2 if v2 else UNIT_TYPES_V1
	var btypes: Array = BUILD_TYPES_V2 if v2 else BUILD_TYPES_V1
	utypes = utypes.duplicate()
	var udata := _data(v2, "units")
	var bdata := _data(v2, "buildings")
	# Guided shifts use the Lamplighters' actual buildings. Existing drill rosters stay the same.
	var guided: bool = v2 and s.get("goal", {}).get("type") == "steps"
	var lamps: bool = guided
	if lamps:
		bdata["lamp"] = preload("res://sim/lamplighters.gd").lamp()
		btypes = btypes + ["lamp"]
	var side_list: Variant = s.get("sides", [])
	var breakers: bool = guided and side_list is Array and side_list.any(func(sd): return sd is Dictionary and str(sd.get("faction", "")) == "breakers")
	if breakers:
		udata[Breakers.CRAWLER] = Breakers.crawler()
		utypes.append(Breakers.CRAWLER)
	var airships := guided and bool(s.get("airships", false))
	if airships:
		udata[Airships.TYPE] = Airships.unit()
		utypes.append(Airships.TYPE)
	for i in sides.size():
		var sd: Variant = sides[i]
		if not (sd is Dictionary):
			e.append("side %d must be an object" % i)
			continue
		var guided_faction := guided and str(sd.get("faction", "")) in ["lamplighters", "breakers", "caravan"]
		if sd.has("faction") and not str(sd["faction"]) in FACTIONS and not guided_faction:
			e.append("side %d: unsupported faction" % i)
		var fac := str(sd.get("faction", "hackers" if i == 0 else "suits"))
		var n := 0
		for u in sd.get("units", []):
			n += 1
			if not (u is Dictionary) or not str(u.get("type", "")) in utypes:
				e.append("side %d: unit type must be one of %s: %s" % [i, ", ".join(utypes), str(u)])
				continue
			if not _has_faction(udata, str(u["type"]), fac):
				e.append("side %d: %s have no %s" % [i, fac, str(u["type"])])
				continue
			var ux := float(u.get("x", -1))
			var uy := float(u.get("y", -1))
			if W > 0 and not _in_map(ux, uy, W, H):
				e.append("side %d: unit outside the map: %s" % [i, str(u)])
			elif W > 0 and _blocked(rows, int(ux), int(uy)) and not (v2 and str(u.get("type")) == "drone"):
				e.append("side %d: unit on a blocked tile: %s" % [i, str(u)])
			if u.has("hp") and int(u["hp"]) < 1:
				e.append("side %d: unit hp must be >= 1: %s" % [i, str(u)])
			if bool(u.get("burning", false)) and (not airships or str(u.get("type", "")) != Airships.TYPE):
				e.append("side %d: only a configured airship can start burning: %s" % [i, str(u)])
			_tag(e, tags, u, i)
		for b in sd.get("buildings", []):
			n += 1
			if not (b is Dictionary) or not str(b.get("type", "")) in btypes:
				e.append("side %d: building type must be one of %s: %s" % [i, ", ".join(btypes), str(b)])
				continue
			if not _has_faction(bdata, str(b["type"]), fac):
				e.append("side %d: %s have no %s" % [i, fac, str(b["type"])])
				continue
			if W > 0 and not _in_map(float(b.get("tx", -1)), float(b.get("ty", -1)), W, H):
				e.append("side %d: building outside the map: %s" % [i, str(b)])
			_tag(e, tags, b, i)
		if i == 0 and n == 0:
			e.append("side 0 needs at least one unit or building")
	# zones
	var zones: Dictionary = s.get("zones", {})
	for zn in zones:
		var z: Variant = zones[zn]
		if not (z is Dictionary) or not z.has("x") or not z.has("y") or float(z.get("r", 0)) <= 0.0:
			e.append("zone %s needs x, y and r > 0" % zn)
	# goal
	var g: Dictionary = s.get("goal", {})
	var gt := str(g.get("type", ""))
	if not gt in GOALS:
		e.append("goal.type must be one of %s" % ", ".join(GOALS))
	if gt == "destroy" and g.has("tags"):
		_check_tags(e, tags, g.get("tags"), 1, "goal.tags")
	if gt == "hold":
		if not zones.has(str(g.get("zone", ""))):
			e.append("goal hold needs zone, one of the scenario's zones")
		if int(g.get("ticks", 0)) < 1:
			e.append("goal hold needs ticks >= 1")
	if gt == "gather" and int(g.get("brass", 0)) < 1:
		e.append("goal gather needs brass >= 1")
	if gt == "steps":
		if not v2:
			e.append("steps require ruleset v2")
		if s.has("quay") and not zones.has(s.quay):
			e.append("quay must name a zone")
		e.append_array(Shift.validate(s.get("steps"), zones, udata, bdata, sides, W, H))
	# fail
	for f in s.get("fail", []):
		if not (f is Dictionary) or not str(f.get("type", "")) in FAILS:
			e.append("fail entries need type, one of %s: %s" % [", ".join(FAILS), str(f)])
			continue
		match str(f["type"]):
			"protect":
				_check_tags(e, tags, f.get("tags"), 0, "fail protect tags")
			"enemy_in_zone":
				if not zones.has(str(f.get("zone", ""))):
					e.append("fail enemy_in_zone needs zone, one of the scenario's zones")
			"lose_all":
				if f.has("unit_types") and not (f["unit_types"] is Array):
					e.append("fail lose_all unit_types must be a list")
	# opponent script
	for c in s.get("opponent", {}).get("script", []):
		if not (c is Dictionary) or not c.has("tool") or int(c.get("tick", -1)) < 0:
			e.append("opponent.script entries need tick >= 0 and tool: %s" % str(c))
	return e


## The ruleset's units.json or buildings.json ({} if missing): which factions have which type.
static func _data(v2: bool, what: String) -> Dictionary:
	var p := "res://data/%s%s.json" % ["v2/" if v2 else "", what]
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(p)) if FileAccess.file_exists(p) else null
	return d if d is Dictionary else {}


static func _has_faction(data: Dictionary, type: String, fac: String) -> bool:
	return data.is_empty() or (data.get(type) is Dictionary and data[type].has(fac))


static func _in_map(x: float, y: float, W: int, H: int) -> bool:
	return x >= 0.0 and y >= 0.0 and x < float(W) and y < float(H)


static func _blocked(rows: Array, tx: int, ty: int) -> bool:
	if ty < 0 or ty >= rows.size():
		return false
	var r := String(rows[ty])
	return tx >= 0 and tx < r.length() and r[tx] == "#"


static func _tag(e: Array, tags: Dictionary, d: Dictionary, side: int) -> void:
	if not d.has("tag"):
		return
	var t := str(d["tag"])
	if t == "" or tags.has(t):
		e.append("tag '%s' is empty or used twice" % t)
	tags[t] = side


static func _check_tags(e: Array, tags: Dictionary, v: Variant, side: int, what: String) -> void:
	if not (v is Array) or v.is_empty():
		e.append("%s must be a non-empty list of tags" % what)
		return
	for t in v:
		if not tags.has(str(t)):
			e.append("%s: unknown tag '%s'" % [what, str(t)])
		elif int(tags[str(t)]) != side:
			e.append("%s: tag '%s' belongs to side %d" % [what, str(t), int(tags[str(t)])])


# ---------------------------------------------------------------- configs

## The effective Sim config for a scenario: the spec's ruleset, rules (the match config's own "rules" win),
## map, tick limit and factions on top of the match config. "scenario" stays the spec dict.
static func sim_config(spec: Dictionary, cfg: Dictionary) -> Dictionary:
	var c := cfg.duplicate()
	c["scenario"] = spec
	for k in ["airships", "pressure"]:
		if spec.has(k):
			c[k] = bool(spec[k])
	if spec["ruleset"] == "v2":
		c["ruleset"] = "v2"
	else:
		c.erase("ruleset")
	var rules: Dictionary = spec.get("rules", {}).duplicate(true) if spec.get("rules") is Dictionary else {}
	if cfg.get("rules") is Dictionary:
		rules.merge(cfg["rules"], true)
	if rules.is_empty():
		c.erase("rules")
	else:
		c["rules"] = rules
	var m: Variant = spec["map"]
	if m is Dictionary:
		m = m.duplicate(true)
		if not m.has("name"):
			m["name"] = "scenario:" + str(spec["name"])
	c["map"] = m
	c["max_ticks"] = int(spec["tick_limit"])
	var players: Array = []
	var pc: Array = cfg.get("players", []) if cfg.get("players") is Array else []
	for i in 2:
		var p: Dictionary = pc[i].duplicate() if i < pc.size() and pc[i] is Dictionary else {}
		p["faction"] = str(spec["sides"][i].get("faction", "hackers" if i == 0 else "suits"))
		players.append(p)
	c["players"] = players
	return c


## A runnable match config for a scenario (CLI --scenario, the game's --play/--spectate --scenario, the harness):
## `base` with the scenario inlined (traces and replays then carry the exact spec, so editing the file later
## does not break an old replay), its tick limit as max_ticks, its ruleset and factions, and seat 1 set to the
## scenario's opponent unless `keep_p1` (the caller chose seat 1's controller). Seat 0 keeps its controller.
static func match_config(spec: Dictionary, base: Dictionary, keep_p1: bool = false) -> Dictionary:
	var c := base.duplicate(true)
	c["scenario"] = spec
	for k in ["airships", "pressure"]:
		if spec.has(k):
			c[k] = bool(spec[k])
	c["max_ticks"] = int(spec["tick_limit"])
	if spec["ruleset"] == "v2":
		c["ruleset"] = "v2"
	else:
		c.erase("ruleset")
	c.erase("map")
	var players: Array = c.get("players", []) if c.get("players") is Array else []
	while players.size() < 2:
		players.append({})
	for i in 2:
		var p: Dictionary = players[i] if players[i] is Dictionary else {}
		p["faction"] = str(spec["sides"][i].get("faction", "hackers" if i == 0 else "suits"))
		if not p.has("controller"):
			p["controller"] = {"type": "scenario", "policy": "naive"} if i == 0 else {}
		players[i] = p
	if not keep_p1 or not (players[1].get("controller") is Dictionary) or players[1]["controller"].is_empty():
		players[1]["controller"] = opponent_controller(spec)
	c["players"] = players
	return c


## Seat 1's controller: the spec's opponent.controller, else the scripted timeline in opponent.script.
static func opponent_controller(spec: Dictionary) -> Dictionary:
	var op: Dictionary = spec.get("opponent", {})
	if op.get("controller") is Dictionary and not op["controller"].is_empty():
		return op["controller"].duplicate(true)
	return {"type": "scenario", "policy": "script", "script": op.get("script", []).duplicate(true)}


# ---------------------------------------------------------------- live state

## A scenario attached to one Sim: spawns the start, tracks the goal and decides the end.
class Run:
	var spec: Dictionary = {}
	var name := ""
	var goal := ""                 # goal type
	var limit := 0
	var tags := {}                 # tag -> entity id (every tagged entity, both sides)
	var tag_of := {}               # entity id -> tag
	var targets: Array = []        # destroy: enemy entity ids to destroy
	var targets_hp0 := 0           # their summed hp at the start
	var protect: Array = []        # ids that must survive (fail protect)
	var zones := {}                # name -> [x_mt, y_mt, r_mt]
	var value0 := 0                # seat 0's starting unit value, cost x hp / max_hp summed
	var gathered0 := 0
	var held := 0                  # hold: ticks the zone was held so far
	var shift: Shift = null        # steps: the guided steps; null for every other goal
	var result := ""               # "" while running, then win | lose | timeout
	var reason := ""
	var end_tick := -1
	var score := 0
	var progress_pm := 0           # goal progress at the end, per mille
	var preserve_pm := 0           # seat 0's surviving value at the end, per mille

	func _init(p_spec: Dictionary = {}) -> void:
		spec = p_spec
		name = str(spec.get("name", ""))
		goal = str(spec.get("goal", {}).get("type", "destroy"))
		limit = int(spec.get("tick_limit", 1200))
		if goal == "steps":
			shift = Shift.new(spec["steps"])

	## In place of Sim._setup_start: brass, buildings, units (ids in side order: side 0 buildings, units, then
	## side 1), map resources, starts. Called once from Sim._init, before the first fog update.
	func setup(sim: Object) -> void:
		for zn in spec.get("zones", {}):
			var z: Dictionary = spec["zones"][zn]
			zones[str(zn)] = [_mt(z["x"]), _mt(z["y"]), _mt(z["r"])]
		var gather_units: Array = []
		for i in 2:
			var sd: Dictionary = spec["sides"][i]
			var pl: Object = sim.players[i]
			pl.brass = int(sd.get("brass", 0))
			for b in sd.get("buildings", []):
				var be: Object = sim._spawn_building(i, str(b["type"]), int(b["tx"]), int(b["ty"]), bool(b.get("done", true)))
				if b.has("hp"):
					be.hp = clampi(int(b["hp"]), 1, be.max_hp)
				_remember(be, b)
			for u in sd.get("units", []):
				var px := _mt(u["x"])
				var py := _mt(u["y"])
				var ue: Object = sim._spawn_unit(i, str(u["type"]), px, py)
				if u.has("hp"):
					ue.hp = clampi(int(u["hp"]), 1, ue.max_hp)
				if bool(u.get("burning", false)) and sim.airships and ue.type == Airships.TYPE:
					sim._ignite(ue, -1)
				if u.has("facing") and u["facing"] is Array and u["facing"].size() == 2:
					ue.fx = _mt(u["facing"][0])
					ue.fy = _mt(u["facing"][1])
				_remember(ue, u)
				if bool(u.get("gather", false)) and ue.carry_cap > 0:
					gather_units.append(ue)
		sim._setup_resources()
		# starts: the side's start, else its HQ, else the centre of its entities (whole tiles, like map starts)
		for i in 2:
			var sd: Dictionary = spec["sides"][i]
			var pl: Object = sim.players[i]
			if sd.get("start") is Array and sd["start"].size() == 2:
				pl.start_x = int(sd["start"][0])
				pl.start_y = int(sd["start"][1])
				continue
			var sx := 0
			var sy := 0
			var n := 0
			var hq_found := false
			for e in sim._order:
				if e.owner != i or hq_found:
					continue
				if e.type == "hq":
					sx = e.x
					sy = e.y
					n = 1
					hq_found = true
				else:
					sx += e.x
					sy += e.y
					n += 1
			if n > 0:
				pl.start_x = sx / n / MT
				pl.start_y = sy / n / MT
		# A generated map already contains its seat order and frame. A scenario replaces the normal HQ setup, so restore
		# that map metadata from the scenario's actual starting places before the generated-map observation is built.
		var map_spec: Variant = spec.get("map", null)
		if map_spec is Dictionary and map_spec.has("gen"):
			var map_starts: Array = map_spec.get("starts", [])
			if map_starts.size() >= 2:
				var where: Array = []
				for p in 2:
					var pl: Object = sim.players[p]
					var best := -1
					var best_distance := 1 << 60
					for i in map_starts.size():
						if where.has(i):
							continue
						var st: Dictionary = map_starts[i]
						var dx: int = int(st.get("x", 0)) - pl.start_x
						var dy: int = int(st.get("y", 0)) - pl.start_y
						var distance: int = dx * dx + dy * dy
						if distance < best_distance:
							best = i
							best_distance = distance
					where.append(best if best >= 0 else p)
				sim._where = where
				sim._init_frames(where)
		# workers that start mining: the nearest node (ties: lower id), no command involved
		for u in gather_units:
			var best: Object = null
			var bd := 1 << 62
			for e in sim._order:
				if e.alive and e.kind == 2 and e.amount > 0:
					var dx: int = e.x - u.x
					var dy: int = e.y - u.y
					if dx * dx + dy * dy < bd:
						bd = dx * dx + dy * dy
						best = e
			if best != null:
				sim._start_gather(u, best.id)
		# goal bookkeeping
		var g: Dictionary = spec["goal"]
		if goal == "destroy":
			if g.get("tags") is Array:
				for t in g["tags"]:
					targets.append(int(tags[str(t)]))
			else:
				for e in sim._order:
					if e.alive and e.owner == 1 and e.kind == 0:
						targets.append(e.id)
			targets.sort()
			for id in targets:
				targets_hp0 += int(sim.ents[id].hp)
		for f in spec.get("fail", []):
			if str(f.get("type", "")) == "protect":
				for t in f.get("tags", []):
					protect.append(int(tags[str(t)]))
		protect.sort()
		value0 = _value(sim)
		gathered0 = int(sim.players[0].resources_gathered)

	func _remember(e: Object, d: Dictionary) -> void:
		if d.has("tag"):
			tags[str(d["tag"])] = e.id
			tag_of[e.id] = str(d["tag"])

	static func _mt(v: Variant) -> int:
		return int(roundf(float(v) * MT))

	## Seat 0's alive unit value, cost x hp / max_hp summed (integer).
	func _value(sim: Object) -> int:
		var v := 0
		for e in sim._order:
			if e.alive and e.owner == 0 and e.kind == 0:
				v += e.cost * e.hp / maxi(1, e.max_hp)
		return v

	func _alive_owned(sim: Object, id: int, owner: int) -> bool:
		var e: Variant = sim.ents.get(id)
		return e != null and e.alive and e.owner == owner

	func _units_in(sim: Object, z: Array, owner: int, army_only: bool) -> int:
		var r2: int = z[2] * z[2]
		var n := 0
		for e in sim._order:
			if e.alive and e.kind == 0 and e.owner == owner and not (army_only and e.type == "worker"):
				var dx: int = e.x - z[0]
				var dy: int = e.y - z[1]
				if dx * dx + dy * dy <= r2:
					n += 1
		return n

	## Called by Sim.step() at the end of tick t (sim.tick == t until the step returns): hold counter, fail
	## conditions, then the goal, then the tick limit. Sets sim._winner (0 win, 1 lose, 2 timeout) and
	## sim._win_reason = "scenario".
	func update(sim: Object, t: int) -> void:
		if result != "":
			return
		var g: Dictionary = spec["goal"]
		if goal == "hold":
			var z: Array = zones[str(g["zone"])]
			if _units_in(sim, z, 0, true) > 0 and _units_in(sim, z, 1, false) == 0:
				held += 1
		for f in spec.get("fail", []):
			var why := _failed(sim, f)
			if why != "":
				_end(sim, t, "lose", why)
				return
		var met := ""
		if shift != null and shift.update(sim, self, t):
			met = "the shift is over"
		match goal:
			"destroy":
				var left := 0
				for id in targets:
					if _alive_owned(sim, id, 1):
						left += 1
				if left == 0:
					met = "every target destroyed"
			"hold":
				if held >= int(g["ticks"]):
					met = "held %s for %d ticks" % [str(g["zone"]), held]
			"gather":
				if int(sim.players[0].resources_gathered) - gathered0 >= int(g["brass"]):
					met = "gathered %d brass" % (int(sim.players[0].resources_gathered) - gathered0)
		if met != "":
			_end(sim, t, "win", met)
			return
		if t + 1 >= limit:
			if goal == "survive":
				_end(sim, t, "win", "survived to the tick limit")
			else:
				_end(sim, t, "timeout", "tick limit reached")

	func _failed(sim: Object, f: Dictionary) -> String:
		match str(f.get("type", "")):
			"lose_all":
				var types: Array = f.get("unit_types", []) if f.get("unit_types") is Array else []
				for e in sim._order:
					if e.alive and e.owner == 0 and e.kind == 0 and (types.is_empty() or types.has(e.type)):
						return ""
				return "lost every %s" % ("unit" if types.is_empty() else "/".join(types))
			"protect":
				for id in protect:
					if not _alive_owned(sim, id, 0):
						return "%s (%d) was lost" % [str(tag_of.get(id, "unit")), id]
			"enemy_in_zone":
				var zn := str(f.get("zone", ""))
				if _units_in(sim, zones[zn], 1, false) > 0:
					return "an enemy unit reached %s" % zn
		return ""

	func _end(sim: Object, t: int, res: String, why: String) -> void:
		result = res
		reason = why
		end_tick = t + 1
		progress_pm = _progress_pm(sim, t + 1)
		preserve_pm = mini(1000, _value(sim) * 1000 / value0) if value0 > 0 else 1000
		var w: Dictionary = spec["score"]
		var s := 0
		if res == "win":
			s = int(w["win"]) + int(w["speed"]) * maxi(0, limit - end_tick) / maxi(1, limit) + int(w["preserve"]) * preserve_pm / 1000
		else:
			s = int(w["progress"]) * progress_pm / 1000
		score = clampi(s, 0, 100)
		sim._winner = 0 if res == "win" else (1 if res == "lose" else 2)
		sim._win_reason = "scenario"
		sim._event("scenario_end", sim.W * MT / 2, sim.H * MT / 2, {"owner": -1, "result": res, "reason": why, "score": score})
		sim._note(0, "scenario %s: %s (score %d)" % [res, why, score])

	## Goal progress at tick `now`, per mille.
	func _progress_pm(sim: Object, now: int) -> int:
		var g: Dictionary = spec["goal"]
		match goal:
			"destroy":
				if targets_hp0 <= 0:
					return 1000
				var hp := 0
				for id in targets:
					if _alive_owned(sim, id, 1):
						hp += int(sim.ents[id].hp)
				return clampi((targets_hp0 - hp) * 1000 / targets_hp0, 0, 1000)
			"survive":
				return clampi(now * 1000 / maxi(1, limit), 0, 1000)
			"hold":
				return clampi(held * 1000 / maxi(1, int(g["ticks"])), 0, 1000)
			"gather":
				return clampi((int(sim.players[0].resources_gathered) - gathered0) * 1000 / maxi(1, int(g["brass"])), 0, 1000)
			"steps":
				return shift.at * 1000 / maxi(1, shift.steps.size())
		return 0

	## Mixed into Sim.state_hash() (scenario matches only).
	func hash_values() -> Array:
		return [held, RESULTS.find(result) + 1, end_tick, score] + (shift.hash_values() if shift != null else [])

	## The result for summaries, traces and the HUD (also while running: result "").
	func summary(sim: Object) -> Dictionary:
		var now: int = int(sim.tick)
		var d := {
			"name": name, "title": str(spec.get("title", name)), "skill": str(spec.get("skill", "")), "goal": goal,
			"result": result, "reason": reason, "score": score, "tick_limit": limit,
			"ticks": end_tick if end_tick >= 0 else now,
			"progress": (progress_pm if result != "" else _progress_pm(sim, now)) / 10,
			"preserved": (preserve_pm if result != "" else (mini(1000, _value(sim) * 1000 / value0) if value0 > 0 else 1000)) / 10,
		}
		if goal == "hold":
			d["held"] = held
		if shift != null:
			d["shift"] = shift.block(sim, self, now)
		return d

	## observe()["scenario"] for player p. Seat 0 (the side under test) gets the brief, goal, fail conditions,
	## zones, tags and live status; seat 1 (the scenario's opponent) only what its script needs.
	func obs_block(sim: Object, p: int) -> Dictionary:
		var now: int = int(sim.tick)
		var live_tags := {}
		for t in tags:
			var e: Variant = sim.ents.get(tags[t])
			if e != null and e.alive:
				live_tags[t] = int(tags[t])
		var d := {"name": name, "title": str(spec.get("title", name)), "tick_limit": limit,
			"ticks_left": maxi(0, limit - now), "tags": live_tags}
		if p != 0:
			d["role"] = "opponent"
			return d
		d["role"] = "player"
		d["skill"] = str(spec.get("skill", ""))
		d["brief"] = str(spec.get("brief", ""))
		d["goal"] = goal_text(sim)
		d["fail"] = fail_texts(sim)
		d["goal_type"] = goal
		if goal == "hold":
			d["hold"] = str(spec["goal"]["zone"])
		var defend: Array = []
		for f in spec.get("fail", []):
			if str(f.get("type", "")) == "enemy_in_zone":
				defend.append(str(f.get("zone", "")))
		if not defend.is_empty():
			d["defend"] = defend
		var zs := {}
		for zn in zones:
			var z: Array = zones[zn]
			zs[zn] = {"x": float(z[0]) / MT, "y": float(z[1]) / MT, "r": float(z[2]) / MT}
		d["zones"] = zs
		var st := summary(sim)
		d["status"] = {"progress": st["progress"]}
		if goal == "destroy":
			var left: Array = []
			for id in targets:
				if _alive_owned(sim, id, 1):
					left.append(id)
			d["targets"] = left
		elif goal == "hold":
			d["status"]["held"] = held
			d["status"]["need"] = int(spec["goal"]["ticks"])
		elif goal == "gather":
			d["status"]["gathered"] = int(sim.players[0].resources_gathered) - gathered0
			d["status"]["need"] = int(spec["goal"]["brass"])
		elif goal == "steps":
			d["step"] = st["shift"]
		if not protect.is_empty():
			d["protect"] = protect.duplicate()
		return d

	func _zone_text(zn: String) -> String:
		var z: Array = zones[zn]
		return "zone '%s' (centre (%s,%s), radius %s tiles)" % [zn, _num(z[0]), _num(z[1]), _num(z[2])]

	static func _num(v_mt: int) -> String:
		var f := float(v_mt) / MT
		return str(int(f)) if f == floorf(f) else "%.1f" % f

	func _ids_text(sim: Object, ids: Array) -> String:
		var parts: PackedStringArray = []
		for id in ids:
			var e: Variant = sim.ents.get(id)
			var ty: String = e.type if e != null else "?"
			parts.append("%s %d" % [ty, id] + (" '%s'" % tag_of[id] if tag_of.has(id) else ""))
		return ", ".join(parts)

	## One sentence: what seat 0 must do.
	func goal_text(sim: Object) -> String:
		var g: Dictionary = spec["goal"]
		match goal:
			"destroy":
				var left: Array = targets.filter(func(id): return _alive_owned(sim, id, 1))
				return "Destroy %s: %s." % ["every enemy unit" if not g.has("tags") else "these enemy targets", _ids_text(sim, left)]
			"survive":
				return "Survive until the tick limit (tick %d)." % limit
			"hold":
				return "Hold %s for %d ticks in total. You hold it while at least one of your army units is inside and no enemy unit is." % [_zone_text(str(g["zone"])), int(g["ticks"])]
			"gather":
				return "Gather %d brass before the tick limit." % int(g["brass"])
			"steps":
				return "Get through the shift, step by step."
		return ""

	## The ways seat 0 loses, one sentence each, plus the time limit.
	func fail_texts(sim: Object) -> Array:
		var out: Array = []
		for f in spec.get("fail", []):
			match str(f.get("type", "")):
				"lose_all":
					var types: Array = f.get("unit_types", []) if f.get("unit_types") is Array else []
					out.append("You lose if all your %s die." % ("units" if types.is_empty() else ("/".join(types) + " units")))
				"protect":
					out.append("You lose if any of these dies: %s." % _ids_text(sim, protect))
				"enemy_in_zone":
					out.append("You lose if any enemy unit enters %s." % _zone_text(str(f.get("zone", ""))))
		if goal == "survive":
			out.append("You win when the tick limit (%d) is reached." % limit)
		else:
			out.append("If the tick limit (%d) is reached first, the drill ends as a timeout." % limit)
		return out
