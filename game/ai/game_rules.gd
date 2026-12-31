class_name AiGameRules
extends RefCounted
## Static game knowledge the AI may use (costs, footprints, map terrain).
## This is *rules* knowledge, the same a human reads in the manual; it never
## exposes hidden state. Values come from game/data/*.json (SIM lane) when present,
## with defaults so the AI lane works before the sim data lands.
##
## Rulesets (docs/spec-v2.md §1): every lookup takes an optional `ruleset` ("v1" default, or "v2"). v1 reads
## res://data/{units,buildings,rules}.json, v2 reads res://data/v2/{units,buildings,rules,tech}.json. v1 callers
## pass nothing and get exactly the old values and text.

const DEFAULT_COSTS := {
	"hackers": {"worker": 50, "infantry": 50, "tank": 125, "barracks": 150, "factory": 200},
	"suits": {"worker": 50, "infantry": 75, "tank": 175, "barracks": 150, "factory": 200},
}
const DEFAULT_FOOTPRINT := {"hq": Vector2i(3, 3), "barracks": Vector2i(3, 3), "factory": Vector2i(3, 3)}
const DEFAULT_POP := {"worker": 1, "infantry": 1, "tank": 3}

const RULESETS := ["v1", "v2"]
const _Mechs = preload("res://sim/mechs.gd")
const _Decoys = preload("res://sim/decoys.gd")
const _Airships = preload("res://sim/airships.gd")
const _Pressure = preload("res://sim/pressure.gd")
const _Breakers = preload("res://sim/breakers.gd")
const _OwnRules = preload("res://sim/own_rules.gd")
const _MapGen = preload("res://sim/mapgen.gd")
const _Lamplighters = preload("res://sim/lamplighters.gd")
const _Caravan = preload("res://sim/caravan.gd")

static var _cache: Dictionary = {}


## Every v2 faction's id, and what menus and prompts call it ("title").
static func factions() -> Array:
	return _faction_data().keys().filter(func(k): return not String(k).begins_with("_"))


static func faction_title(f: String) -> String:
	return String(_faction_data().get(f, {}).get("title", f.to_upper()))


static func _faction_data() -> Dictionary:
	var d: Variant = _load_json("res://data/v2/factions.json")
	return d if typeof(d) == TYPE_DICTIONARY else {}


## Who sits where (docs/seats.md): only a v2 match with more than two seats, or with allies, says so. [] otherwise.
static func seats_of(obs: Variant) -> Array:
	return obs.seats if typeof(obs) == TYPE_DICTIONARY and typeof(obs.get("seats", null)) == TYPE_ARRAY else []


## True when an observation comes from a v2 match with the mechs setting on (docs/mechs.md): it has a "mechs" key.
static func mechs_of(obs: Variant) -> bool:
	return typeof(obs) == TYPE_DICTIONARY and obs.has("mechs") and ruleset_of(obs) == "v2"


## The ruleset of an observation (spec-v2 §1: v1 observations have no "ruleset" key), else `fallback`.
## Unknown values read as v1.
static func ruleset_of(obs: Variant, fallback: String = "v1") -> String:
	var r: String = fallback
	if typeof(obs) == TYPE_DICTIONARY and obs.has("ruleset"):
		r = String(obs.ruleset)
	return r if r in RULESETS else "v1"


## res://data/<file> (v1) or res://data/v2/<file> (v2).
static func data_path(file: String, ruleset: String = "v1") -> String:
	return ("res://data/v2/" if ruleset == "v2" else "res://data/") + file


## rules.json of a ruleset as a Dictionary ({} if missing), with a match's own rules (own_rules_of) put over it.
static func rules(ruleset: String = "v1", own: Dictionary = {}) -> Dictionary:
	var r: Variant = _load_json(data_path("rules.json", ruleset))
	var base: Dictionary = r if typeof(r) == TYPE_DICTIONARY else {}
	return base if own.is_empty() else _OwnRules.merged(base, own)


## The rules this match changed for itself, from its observation (v2 observe().rules); {} for a usual match.
static func own_rules_of(obs: Variant) -> Dictionary:
	return obs.rules if typeof(obs) == TYPE_DICTIONARY and typeof(obs.get("rules", null)) == TYPE_DICTIONARY else {}


## tech.json (v2 only): {tech_id: {...}} without the "_doc" key; {} for v1.
static func techs(ruleset: String = "v2") -> Dictionary:
	if ruleset != "v2":
		return {}
	var t: Variant = _load_json(data_path("tech.json", ruleset))
	var out := {}
	if typeof(t) == TYPE_DICTIONARY:
		for k in t:
			if not String(k).begins_with("_") and typeof(t[k]) == TYPE_DICTIONARY:
				out[k] = t[k]
	return out


static func tech(id: String, ruleset: String = "v2") -> Dictionary:
	return techs(ruleset).get(id, {})


## Type ids defined in units.json / buildings.json of a ruleset, in file order ("_doc" skipped).
static func type_ids(file: String, ruleset: String = "v1") -> Array:
	var d: Variant = _load_json(data_path(file, ruleset))
	var out: Array = []
	if typeof(d) == TYPE_DICTIONARY:
		for k in d:
			if not String(k).begins_with("_") and typeof(d[k]) == TYPE_DICTIONARY:
				out.append(String(k))
	return out


## True when the faction has an entry for this type (v2: e.g. sensor is Hackers only, drone Suits only).
static func has_type(id: String, faction: String, ruleset: String = "v1") -> bool:
	for f in ["units.json", "buildings.json"]:
		var d: Variant = _load_json(data_path(f, ruleset))
		if typeof(d) == TYPE_DICTIONARY and typeof(d.get(id)) == TYPE_DICTIONARY:
			var e: Dictionary = d[id]
			return not (e.has("hackers") or e.has("suits")) or e.has(faction)
	return false


static func _load_json(path: String) -> Variant:
	if _cache.has(path):
		return _cache[path]
	var v: Variant = null
	if FileAccess.file_exists(path):
		var j := JSON.new()
		if j.parse(FileAccess.get_file_as_string(path)) == OK:
			v = j.data
	_cache[path] = v
	return v


## Finds the stats dict for `id` in a data file of unknown-but-reasonable shape:
## {id:{...}}, {"units":{id:{...}}}, [{"id":id,...}], with optional per-faction nesting.
static func _find_entry(data: Variant, id: String, faction: String) -> Dictionary:
	if typeof(data) == TYPE_DICTIONARY:
		var d: Dictionary = data
		if d.has(faction) and typeof(d[faction]) == TYPE_DICTIONARY:
			var f := _find_entry(d[faction], id, faction)
			if not f.is_empty():
				return f
		if d.has(id) and typeof(d[id]) == TYPE_DICTIONARY:
			var e: Dictionary = d[id]
			if e.has(faction) and typeof(e[faction]) == TYPE_DICTIONARY:
				var merged := e.duplicate()
				merged.merge(e[faction], true)
				return merged
			if e.has("factions") and typeof(e.factions) == TYPE_DICTIONARY and e.factions.has(faction):
				var merged2 := e.duplicate()
				merged2.merge(e.factions[faction], true)
				return merged2
			return e
		for k in ["units", "buildings", "entities", "types"]:
			if d.has(k):
				var r := _find_entry(d[k], id, faction)
				if not r.is_empty():
					return r
	elif typeof(data) == TYPE_ARRAY:
		for e in data:
			if typeof(e) == TYPE_DICTIONARY and String(e.get("id", e.get("type", ""))) == id:
				var f2 := String(e.get("faction", faction))
				if f2 == faction or f2 == "" or f2 == "any":
					return e
	return {}


static func _entry(id: String, faction: String, ruleset: String = "v1") -> Dictionary:
	if ruleset == "v2" and id in _Decoys.TYPES:
		var b := _Decoys.building(id, [faction])
		return b.merged(b[faction])
	for p in [data_path("units.json", ruleset), data_path("buildings.json", ruleset)]:
		var e := _find_entry(_load_json(p), id, faction)
		if not e.is_empty():
			return e
	return {}


## The merged stats dict (type level + faction entry) for a unit or building.
static func entry(id: String, faction: String, ruleset: String = "v1") -> Dictionary:
	return _entry(id, faction, ruleset)


static func cost(id: String, faction: String, ruleset: String = "v1") -> int:
	var e := _entry(id, faction, ruleset)
	var c: Variant = e.get("cost", e.get("brass", null))
	if typeof(c) == TYPE_DICTIONARY:
		c = c.get("brass", null)
	if typeof(c) in [TYPE_INT, TYPE_FLOAT]:
		return int(c)
	return int(DEFAULT_COSTS.get(faction, DEFAULT_COSTS.hackers).get(id, 100))


static func pop(id: String, faction: String, ruleset: String = "v1") -> int:
	var e := _entry(id, faction, ruleset)
	var p: Variant = e.get("pop", e.get("supply", null))
	if typeof(p) in [TYPE_INT, TYPE_FLOAT]:
		return int(p)
	return int(DEFAULT_POP.get(id, 1))


## A numeric stat from units/buildings data (per faction), or `default`.
static func stat(id: String, faction: String, key: String, default: float = 0.0, ruleset: String = "v1") -> float:
	var v: Variant = _entry(id, faction, ruleset).get(key, null)
	return float(v) if typeof(v) in [TYPE_INT, TYPE_FLOAT] else default


## False only when the data says the unit deals no damage (e.g. workers with "dmg": 0).
static func can_attack(id: String, faction: String, ruleset: String = "v1") -> bool:
	var e := _entry(id, faction, ruleset)
	for k in ["dmg", "damage", "attack"]:
		var v: Variant = e.get(k, null)
		if typeof(v) in [TYPE_INT, TYPE_FLOAT]:
			return float(v) > 0.0
	return true


static func footprint(id: String, faction: String = "hackers", ruleset: String = "v1") -> Vector2i:
	var e := _entry(id, faction, ruleset)
	if e.has("w") and e.has("h"):
		return Vector2i(int(e.w), int(e.h))
	for k in ["footprint", "size"]:
		var f: Variant = e.get(k, null)
		if typeof(f) == TYPE_ARRAY and f.size() >= 2:
			return Vector2i(int(f[0]), int(f[1]))
		if typeof(f) in [TYPE_INT, TYPE_FLOAT]:
			return Vector2i(int(f), int(f))
		if typeof(f) == TYPE_DICTIONARY:
			return Vector2i(int(f.get("w", f.get("x", 3))), int(f.get("h", f.get("y", 3))))
	return DEFAULT_FOOTPRINT.get(id, Vector2i(3, 3))


## Map terrain (public knowledge). Returns {"w","h","tiles":PackedStringArray} or {}.
static func map_terrain(map_name: String) -> Dictionary:
	var m := map_data(map_name)
	if not m.has("tiles"):
		return {}
	return {"w": int(m.get("width", 64)), "h": int(m.get("height", 64)),
		"tiles": PackedStringArray(m.tiles), "starts": m.get("starts", [])}


## The raw map file (public map layout: tiles, starts, resources, and in v2 masts and expansion sites), or {}.
static func map_data(map_name: String) -> Dictionary:
	if map_name == "":
		return {}
	if _MapGen.known.has(map_name):   # made from a seed: it has no file
		return _MapGen.known[map_name]
	var path := map_name if map_name.begins_with("res://") else "res://data/maps/%s.json" % map_name
	var m: Variant = _load_json(path)
	return m if typeof(m) == TYPE_DICTIONARY else {}


static func tile_blocked(terrain: Dictionary, x: int, y: int) -> bool:
	if terrain.is_empty():
		return x < 0 or y < 0 or x > 63 or y > 63
	if x < 0 or y < 0 or x >= terrain.w or y >= terrain.h:
		return true
	var rows: PackedStringArray = terrain.tiles
	if y >= rows.size() or x >= rows[y].length():
		return true
	return rows[y][x] == "#" or rows[y][x] == "="


## Short rules text for LLM prompts.
static func rules_text(faction: String, ruleset: String = "v1") -> String:
	var f := faction if faction in ["hackers", "suits"] else "hackers"
	if ruleset == "v2":
		return _rules_text_v2(f)
	return ("Costs (brass): worker %d, infantry %d, tank %d, barracks %d, factory %d (factory needs a finished barracks). "
		+ "Population: worker %d, infantry %d, tank %d.") % [
		cost("worker", f), cost("infantry", f), cost("tank", f), cost("barracks", f), cost("factory", f),
		pop("worker", f), pop("infantry", f), pop("tank", f)]


static func _tiles(milli: float) -> String:
	var t := milli / 1000.0
	return ("%d" % int(t)) if is_equal_approx(t, roundf(t)) else ("%.1f" % t)


static func _secs(ticks: float) -> String:
	var s := ticks / 20.0
	return ("%d" % int(s)) if is_equal_approx(s, roundf(s)) else ("%.1f" % s)


## Full rules reference for the rules-only prompt: every unit and building of both factions, from
## units.json / buildings.json / rules.json. Facts only (what things cost and do), no advice.
## `facs` (v2 only): the factions to describe; a match that says who sits where (docs/seats.md) lists those in it.
## `own` (v2 only): the rules the match changed for itself (own_rules_of).
static func rules_reference(ruleset: String = "v1", facs: Array = CLASSIC, own: Dictionary = {}) -> PackedStringArray:
	if ruleset == "v2":
		return _reference_v2(facs, own)
	var L := PackedStringArray()
	var rules: Variant = _load_json("res://data/rules.json")
	var rd: Dictionary = rules if typeof(rules) == TYPE_DICTIONARY else {}
	L.append("ECONOMY")
	L.append("- One resource: brass. Each side starts with %d brass, %d workers and an hq. Population cap %d." % [
		int(rd.get("start_brass", 500)), int(rd.get("start_workers", 4)), int(rd.get("pop_cap", 40))])
	L.append("- Workers gather from brass nodes (each holds a finite amount; the state shows what is left) and carry each load back to the hq automatically.")
	L.append("- Brass is paid when a unit is queued or a building is placed; cancel refunds a queued unit.")
	L.append("- The hq trains workers, a barracks trains infantry, a factory trains tanks. A factory can only be placed once you have a finished barracks. Each building queues up to %d units." % int(rd.get("max_queue", 5)))
	L.append("- A worker builds a barracks or factory with its top-left corner on a listed valid spot; construction only progresses while a worker is next to it building.")
	L.append("")
	L.append("UNITS (hp, armour, damage per hit, seconds between hits, range in tiles, speed in tiles/s, vision in tiles, population, cost, train time in s)")
	for f in ["hackers", "suits"]:
		L.append("%s:" % f.capitalize())
		for id in ["worker", "infantry", "tank"]:
			var e := _entry(id, f)
			var s := "- %s (%s): hp %d, armour %d" % [id, String(e.get("name", id)), int(e.get("hp", 0)), int(e.get("armor", 0))]
			if float(e.get("dmg", 0)) > 0:
				s += ", damage %d every %s s, range %s" % [int(e.dmg), _secs(float(e.get("cooldown", 20))), _tiles(float(e.get("range", 0)))]
			else:
				s += ", cannot attack"
			s += ", speed %s, vision %s, pop %d, cost %d, train %s s" % [
				_tiles(float(e.get("speed", 0)) * 20.0), _tiles(float(e.get("vision", 0))), int(e.get("pop", 1)),
				int(e.get("cost", 0)), _secs(float(e.get("train_ticks", 0)))]
			if e.has("carry"):
				s += "; carries %d brass per trip, %s s to fill at a node" % [int(e.carry), _secs(float(e.get("gather_ticks", 120)))]
			if float(e.get("splash", 0)) > 0:
				s += "; each hit also deals %d%% damage to others within %s tiles; %d%% damage against buildings" % [
					int(e.get("splash_pct", 0)), _tiles(float(e.splash)), int(e.get("building_pct", 100))]
			if float(e.get("slow_pct", 0)) > 0:
				s += "; hits slow the target by %d%% for %s s" % [int(e.slow_pct), _secs(float(e.get("slow_ticks", 0)))]
			if String(e.get("ability", "")) == "hijack":
				s += "; ability hijack (use_ability): turns one visible enemy worker within %s tiles into your worker. Each Cutout can hijack once per %s s, and after any hijack none of your Cutouts can hijack for %s s" % [
					_tiles(float(e.get("ability_range", 5000))), _secs(float(e.get("ability_cooldown", 1200))), _secs(float(e.get("ability_player_cooldown", 900)))]
			L.append(s + ".")
	L.append("")
	L.append("BUILDINGS (hp, armour, cost, build time in s, footprint)")
	for f in ["hackers", "suits"]:
		var parts := PackedStringArray()
		for id in ["hq", "barracks", "factory"]:
			var e := _entry(id, f)
			var fp := footprint(id, f)
			var s := "%s (%s): hp %d, armour %d" % [id, String(e.get("name", id)), int(e.get("hp", 0)), int(e.get("armor", 0))]
			if id != "hq":
				s += ", cost %d, build %s s" % [int(e.get("cost", 0)), _secs(float(e.get("build_ticks", 0)))]
			s += ", %dx%d" % [fp.x, fp.y]
			if float(e.get("dmg", 0)) > 0:
				s += ", shoots enemy units within %s tiles of its centre for %d damage every %s s" % [
					_tiles(float(e.get("range", 0))), int(e.dmg), _secs(float(e.get("cooldown", 20)))]
			parts.append(s)
		L.append("%s: %s." % [f.capitalize(), "; ".join(parts)])
	L.append("")
	L.append("COMBAT")
	L.append("- Damage per hit = damage minus the target's armour (at least 1), varied randomly by up to %d%%." % int(rd.get("damage_jitter_pct", 25)))
	L.append("- move: go to a point and ignore enemies on the way (units on a move order do not shoot).")
	L.append("- attack_move: go to a point and fight any enemy seen on the way. attack: chase and fight one enemy.")
	L.append("- Armed units with no order shoot enemies that come within their range plus 1.5 tiles.")
	return L


## v2 one-line costs and population (full / JSON prompt).
static func _rules_text_v2(f: String) -> String:
	var parts := PackedStringArray()
	for id in ["worker", "infantry", "antiarmor", "tank", "siege", "drone", "raider", "barracks", "factory", "depot", "turret", "lab", "sensor", "bastion", "refinery"]:
		if has_type(id, f, "v2"):
			parts.append("%s %d" % [id, cost(id, f, "v2")])
	var pops := PackedStringArray()
	for id in ["worker", "infantry", "antiarmor", "tank", "siege", "drone", "raider"]:
		if has_type(id, f, "v2"):
			pops.append("%s %d" % [id, pop(id, f, "v2")])
	return ("Costs (brass): %s (factory, turret, lab and refinery need a finished barracks, bastion a finished lab). Population: %s; "
		+ "your cap is %d per finished hq plus %d per finished depot, at most %d.") % [", ".join(parts), ", ".join(pops),
		int(stat("hq", f, "pop_provided", 15, "v2")), int(stat("depot", f, "pop_provided", 10, "v2")), int(rules("v2").get("pop_max", 60))]


# ---------------------------------------------------------------------------
# Ruleset v2 rules reference (docs/spec-v2.md). Every number comes from game/data/v2/*.json; the words state rules
# only (what things cost and do), never advice.
# ---------------------------------------------------------------------------

const V2_UNITS := ["worker", "infantry", "antiarmor", "tank", "siege", "drone", "raider"]
const V2_BUILDINGS := ["hq", "barracks", "factory", "depot", "turret", "lab", "sensor", "bastion", "refinery"]
const V2_UPGRADES := ["weapons", "armor", "logistics", "mobility"]
## The two factions every ruleset has; v2 may have more (data/v2/factions.json).
const CLASSIC := ["hackers", "suits"]
const V2_DOCTRINES := {"hackers": ["swarm", "overclock"], "suits": ["fortress", "drone_wing"], "breakers": ["strip_crews", "patchwork"],
	"lamplighters": ["long_chain", "limelight"], "caravan": ["long_strides", "iron_knees"]}


static func _pct(v: float) -> String:
	return "%d%%" % int(v)


## "army units" / "infantry and antiarmor" for an effect's `types`.
static func _types_text(types: Variant) -> String:
	if typeof(types) == TYPE_STRING:
		return "army units" if String(types) == "army" else String(types)
	var parts := PackedStringArray()
	for t in types:
		parts.append(String(t) + ("s" if String(t) in ["tank", "turret", "worker", "drone", "depot"] else ""))
	return " and ".join(parts)


## One tech's effects in words, from tech.json (vocabulary: docs/spec-v2.md §C2), plus what it unlocks.
static func effects_text(tid: String) -> String:
	var t := tech(tid, "v2")
	var parts := PackedStringArray()
	for e in t.get("effects", []):
		var v := float(e.get("value", 0))
		var who := _types_text(e.get("types", "army"))
		match String(e.get("key", "")):
			"dmg_pct": parts.append("%s +%s damage" % [who, _pct(v)])
			"armor_add": parts.append("%s +%d armour" % [who, int(v)])
			"speed_pct": parts.append("%s +%s speed" % [who, _pct(v)])
			"carry_add": parts.append("%s carry +%d brass" % [who, int(v)])
			"train_pct": parts.append("%s train %s faster" % [who, _pct(v)])
			"hp_pct": parts.append("%s +%s hp" % [who, _pct(v)])
			"range_add": parts.append("%s +%s range" % [who, _tiles(v)])
			"slow_ticks_pct": parts.append("%s slow lasts +%s" % [who, _pct(v)])
			"ability_range_add": parts.append("%s ability range +%s" % [who, _tiles(v)])
	# Unlocks are data on the gated thing (spec-v2 §C2): a unit's requires_tech, an ability's ability_requires_tech.
	for f in ["hackers", "suits"]:
		for id in V2_UNITS:
			if not has_type(id, f, "v2"):
				continue
			var u := entry(id, f, "v2")
			if String(u.get("requires_tech", "")) == tid:
				var at := ""
				for b in V2_BUILDINGS:
					if has_type(b, f, "v2") and Array(entry(b, f, "v2").get("trains", [])).has(id):
						at = b
				parts.append("unlocks %ss%s" % [id, (" at the " + at) if at != "" else ""])
			if String(u.get("ability_requires_tech", "")) == tid:
				parts.append("%ss gain %s" % [id, String(u.get("ability", ""))])
	if t.has("text"):
		parts.append(String(t.text))
	return ", ".join(parts)


## True when an observation comes from a match with airships (docs/airships.md).
static func airships_of(obs: Variant) -> bool:
	return typeof(obs) == TYPE_DICTIONARY and bool(obs.get("airships", false))


## Which of AiTools.EXTRAS the match of this observation has.
static func extras_of(obs: Variant) -> Array:
	var out := ["airships"] if airships_of(obs) else []
	if obs is Dictionary and obs.has("reports"):
		out.append("false_reports")
	if seats_of(obs).any(func(s): return String(s.get("faction", "")) == _Breakers.FACTION):
		out.append("breakers")
	if seats_of(obs).any(func(s): return String(s.get("faction", "")) == _Lamplighters.FACTION):
		out.append("lamplighters")
	if seats_of(obs).any(func(s): return String(s.get("faction", "")) == _Caravan.FACTION):
		out.append("caravan")
	if pressure_of(obs):
		out.append("pressure")
	return out


## True when an observation comes from a match with overpressure (docs/pressure.md).
static func pressure_of(obs: Variant) -> bool:
	return typeof(obs) == TYPE_DICTIONARY and bool(obs.get("pressure", false))


## The OVERPRESSURE section of the v2 rules prompt, every number from data/v2/pressure.json.
static func pressure_reference() -> PackedStringArray:
	var L := PackedStringArray()
	var full := float(_Pressure.rule("full"))
	var red := _Pressure.red_pct()
	L.append("OVERPRESSURE (use_ability; valve on: %s)" % ", ".join(PackedStringArray(_Pressure.data().machines)))
	L.append("- open_valve: it trains, researches or fires 1/%d faster. While it works its pressure climbs %d%% a second; shut or idle it falls %d%%. close_valve shuts it." % [
		_Pressure.rule("boost_every"), int(_Pressure.rule("rise") * 2000 / full), int(_Pressure.rule("cool") * 2000 / full)])
	L.append("- From %d%% an open one may burst any second, at 100%% it does. From %d%% each hit adds pressure, also with the valve shut: fire at hot enemy machines, shut yours in time." % [red, red])
	L.append("- A burst machine loses %d%% of its hp and stands still for %s s; everything within %s tiles takes %d damage, yours too." % [
		_Pressure.rule("own_pct"), _secs(float(_Pressure.rule("still_ticks"))), _tiles(float(_Pressure.rule("radius"))), _Pressure.rule("blast")])
	L.append("- vent: a worker walks to it, shuts the valve and lets off %d%% a second." % int(_Pressure.rule("vent") * 2000 / full))
	return L


## A number of a faction's airship ("cost", "pop", ...), 0 when it has none.
static func airship_stat(f: String, key: String) -> int:
	return int(_Airships.unit()[f].get(key, 0)) if _Airships.flown_by(f) else 0


## The AIRSHIPS section of the v2 rules prompt, every number from data/v2/airships.json. `facs`: whose ships to describe.
static func airships_reference(facs: Array = CLASSIC) -> PackedStringArray:
	var L := PackedStringArray()
	var u := _Airships.unit()
	var dm: Dictionary = _Airships.data().damage
	var radius := float(_Airships.rule("crash_radius"))
	L.append("AIRSHIPS (unit airship, trained at the %s once you have a %s)" % [String(u.trained_at), String(u[CLASSIC[0]].requires_building)])
	for f in facs:
		if _Airships.flown_by(f):
			var e: Dictionary = u[f]
			L.append("- %s: %s; hp %d, armour %d, speed %s, vision %s, pop %d, cost %d, train %s s; a bomb every %s s: %d damage to units, %d to buildings; crash: %d to light units, %d to buildings." % [
				f.capitalize(), String(e.name), int(e.hp), int(e.armor), _tiles(float(e.speed) * 20.0), _tiles(float(e.vision)), int(e.pop), int(e.cost),
				_secs(float(e.train_ticks)), _secs(float(e.cooldown)), int(e.dmg), int(e.dmg) * int(_Airships.data().bomb.structure) / 100,
				int(e.crash_dmg) * int(_Airships.data().crash.light) / 100, int(e.crash_dmg) * int(_Airships.data().crash.structure) / 100])
	L.append("- An airship flies over everything and bombs only what is within %s tiles below it. It does not capture masts." % _tiles(float(u[CLASSIC[0]].range)))
	L.append("- What hits it: rifles (infantry, raiders, drones) do %d%% damage, turrets and hqs %d%%, everything else %d%%." % [int(dm.rifle), int(dm.bolt), int(dm.cannon)])
	L.append("- At %d%% of its hp it catches fire. Nothing puts the fire out: it is down within %s s. Until then it flies and bombs on." % [
		_Airships.rule("alight_pct"), _secs(float(_Airships.rule("burn_ticks")))])
	L.append("- A fallen airship crashes after %s s, up to %s tiles further on, and hurts everything on the ground within %s tiles, yours too: full damage inside %s tiles, half outside." % [
		_secs(float(_Airships.rule("fall_ticks"))), _tiles(float(_Airships.rule("glide"))), _tiles(radius), _tiles(radius / 2.0)])
	if facs.has("hackers"):
		L.append("- crash (Hackers airship, use_ability): the crew lets it fall on what is right below it.")
	return L


static func _weapon_text(e: Dictionary) -> String:
	return "%s %d every %s s, range %s" % [String(e.get("weapon", "?")), int(e.get("dmg", 0)),
		_secs(float(e.get("cooldown", 20))), _tiles(float(e.get("range", 0)))]


## A number of the Breakers' Crawler ("cost", "max_count", ...).
static func breakers_stat(key: String) -> int:
	return int(_Breakers.crawler()[_Breakers.FACTION].get(key, 0))


## The WRECKS section, for a match one of whose sides is the Breakers: every number from data/v2/breakers.json.
static func breakers_reference(own: Dictionary = {}) -> PackedStringArray:
	var L := PackedStringArray()
	var w: Dictionary = _Breakers.data().wrecks
	var c: Dictionary = _Breakers.crawler()[_Breakers.FACTION].duplicate()
	c["armor_class"] = _Breakers.crawler().armor_class
	var t: Dictionary = _Breakers.data().weapons.torch
	var p := entry("worker", _Breakers.FACTION, "v2")
	L.append("WRECKS AND CRAWLERS (Breakers only)")
	L.append("- Whatever dies, whoever owned it, leaves a wreck for %s s: %d%% of a unit's cost, %d%% of a building's. Breakers' workers gather it like brass, up to %d at one wreck, a load in %s s instead of %s s at a node. The others cannot use wrecks." % [
		_secs(float(w.ticks)), int(w.unit_pct), int(w.building_pct), int(w.miners), _secs(float(p.wreck_ticks)), _secs(float(p.gather_ticks))])
	L.append(_unit_text("crawler", c) + " Trained at the hq and the factory, at most %d. Workers deliver to the nearest crawler or hq; each crawler gives +%d pop, and turrets and bastions may stand near it as near an hq. Breakers have no depot and no refinery." % [
		_Breakers.most(int(rules("v2", own).get("pop_max", 60))), int(c.pop_provided)])
	L.append("- A raider of the Breakers that hits a loaded worker takes its load. Their infantry's torch does %d%% damage to light, %d%% to armoured, %d%% to structures, and sets an airship on fire at once." % [
		int(t.light), int(t.armoured), int(t.structure)])
	return L


## A number of the Lamplighters' lamp ("cost", "hp", ...).
static func lamp_stat(key: String) -> int:
	return int(_Lamplighters.lamp()[_Lamplighters.FACTION].get(key, 0))


## The LIGHT section, for a match one of whose sides is the Lamplighters: every number from data/v2/lamplighters.json.
static func lamplighters_reference() -> PackedStringArray:
	var L := PackedStringArray()
	var d := _Lamplighters.data()
	var r: Dictionary = d.light
	var l := _Lamplighters.lamp()
	L.append("LAMPS AND LIGHT (Lamplighters only)")
	L.append("- lamp (building, 1x1, hp %d, cost %d, build %s s, at most %d): may stand within %s tiles of a finished hq, depot or lamp of theirs, centre to centre. It burns while the chain of lamps behind it reaches a finished hq or depot. Destroy one in the middle and every lamp beyond it goes dark." % [
		lamp_stat("hp"), lamp_stat("cost"), _secs(float(lamp_stat("build_ticks"))), int(l.max_count), _tiles(float(l.anchor_radius))])
	L.append("- Light reaches %s tiles around an hq, %s around a depot, %s around a burning lamp, %s around a tank, %s around a raider. An ally's light counts as one's own." % [
		_tiles(float(r.hq)), _tiles(float(r.depot)), _tiles(float(r.lamp)), _tiles(float(r.tank)), _tiles(float(r.raider))])
	L.append("- In the light their units do %d%% more damage and mend %d hp every %s s. Outside it they do %d%% less. Buildings do the same damage everywhere. A sensor standing in the light is found." % [
		int(d.inside.dmg_pct), int(d.inside.mend_hp), _secs(float(d.inside.mend_ticks)), -int(d.outside.dmg_pct)])
	L.append("- Where a shell of their siege lands, the ground within %s tiles is lit for %s s, and enemy units on it lose %d hp every %s s. Their turret finds airships from %s tiles." % [
		_tiles(float(d.flare.radius)), _secs(float(d.flare.ticks)), int(d.flare.burn_hp), _secs(float(d.flare.burn_ticks)), _tiles(float(d.air_sight))])
	return L


## The WALKING BUILDINGS section, for a match one of whose sides is the Caravan: numbers from the data files.
static func caravan_reference() -> PackedStringArray:
	var L := PackedStringArray()
	var hq := entry("hq", _Caravan.FACTION, "v2")
	var gun := entry("turret", _Caravan.FACTION, "v2")
	L.append("WALKING BUILDINGS (Caravan only)")
	L.append("- Every finished building of the Caravan can walk: use_ability with its id as unit, ability walk and x,y, the tile where its top-left corner settles. The ground must be explored and free, and a street as wide as the building must lead there. It walks %s tiles/s (hq) to %s (turret), and may get up again %s s after it settled." % [
		_tiles(float(hq.walk_speed) * 20.0), _tiles(float(gun.walk_speed) * 20.0), _secs(float(hq.ability_cooldown))])
	L.append("- On its legs it does nothing else: it does not train, shoot, research or take brass, and it counts as armoured, so anti-armour weapons hurt it most. Turrets and hqs shoot at it as at a unit.")
	L.append("- If the place is taken when it arrives, it settles on the nearest free ground within %d tiles." % int(_Caravan.data().walk.settle))
	L.append("- Their infantry fires while it moves, also under a plain move order. Their antiarmor slows what it hits.")
	return L


static func _unit_line_v2(id: String, f: String) -> String:
	return _unit_text(id, entry(id, f, "v2"))


static func _unit_text(id: String, e: Dictionary) -> String:
	var s := "- %s (%s): %s, hp %d, armour %d" % [id, String(e.get("name", id)), String(e.get("armor_class", "light")),
		int(e.get("hp", 0)), int(e.get("armor", 0))]
	if bool(e.get("flying", false)):
		s += ", flying"
	if float(e.get("dmg", 0)) > 0:
		s += ", " + _weapon_text(e)
		if float(e.get("min_range", 0)) > 0:
			s += " (min %s)" % _tiles(float(e.min_range))
	else:
		s += ", cannot attack"
	s += ", speed %s, vision %s, pop %d, cost %d, train %s s" % [_tiles(float(e.get("speed", 0)) * 20.0),
		_tiles(float(e.get("vision", 0))), int(e.get("pop", 1)), int(e.get("cost", 0)), _secs(float(e.get("train_ticks", 0)))]
	if e.has("carry"):
		s += "; carries %d brass per trip, %s s to fill at a node" % [int(e.carry), _secs(float(e.get("gather_ticks", 120)))]
	if float(e.get("splash", 0)) > 0:
		s += "; splash %d%% within %s tiles" % [int(e.get("splash_pct", 0)), _tiles(float(e.splash))]
	if float(e.get("slow_pct", 0)) > 0:
		s += "; hits slow the target by %d%% for %s s" % [int(e.slow_pct), _secs(float(e.get("slow_ticks", 0)))]
	if float(e.get("projectile_ticks", 0)) >= 10:
		s += "; shells land %s s after firing" % _secs(float(e.projectile_ticks))
	if String(e.get("ability", "")) != "":
		s += "; ability %s" % String(e.ability)
		if String(e.get("ability_requires_tech", "")) != "":
			s += " (needs %s)" % String(e.ability_requires_tech)
	if String(e.get("requires_tech", "")) != "":
		s += "; needs %s" % String(e.requires_tech)
	return s + "."


static func _building_part_v2(id: String, f: String) -> String:
	var e := entry(id, f, "v2")
	var fp := footprint(id, f, "v2")
	var s := "%s (%s): hp %d, armour %d" % [id, String(e.get("name", id)), int(e.get("hp", 0)), int(e.get("armor", 0))]
	if id != "hq":
		s += ", cost %d, build %s s" % [int(e.get("cost", 0)), _secs(float(e.get("build_ticks", 0)))]
	s += ", %dx%d, vision %s" % [fp.x, fp.y, _tiles(float(e.get("vision", 0)))]
	if String(e.get("requires", "")) != "":
		s += ", needs %s" % String(e.requires)
	if bool(e.get("dropoff", false)):
		s += ", drop-off"
	if int(e.get("pop_provided", 0)) > 0:
		s += ", +%d pop" % int(e.pop_provided)
	if int(e.get("refine_pct", 0)) > 0:
		s += ", refines"
	var tr: Array = e.get("trains", [])
	if not tr.is_empty():
		s += ", trains %s" % ", ".join(PackedStringArray(tr))
	if not Array(e.get("researches", [])).is_empty():
		s += ", researches"
	if float(e.get("dmg", 0)) > 0:
		s += ", shoots units: " + _weapon_text(e)
	if String(e.get("ability", "")) != "":
		s += ", ability %s" % String(e.ability)
	return s


## The factions of a seats block, in the order of data/v2/factions.json.
static func factions_in(seats: Array) -> Array:
	return factions().filter(func(f): return seats.any(func(s): return String(s.get("faction", "")) == f))


## The SEATS section of the v2 rules prompt, only for a match whose observation has a seats block (docs/seats.md).
static func seats_reference(seats: Array) -> PackedStringArray:
	var L := PackedStringArray()
	var allied := seats.any(func(s): return String(s.get("side", "")) == "ally")
	L.append("SEATS")
	L.append("- %d players are in this match%s. The state lists every seat: its faction, its start, and whether it is still in." % [seats.size(),
		", in teams: \"ally\" is on your side, \"enemy\" is not" if seats.any(func(s): return int(s.get("team", -1)) != int(s.get("seat", -2))) else ", everyone for themselves"])
	L.append("- A player whose hq falls, or who surrenders, is out and everything they own leaves the map. The others play on; the last side standing wins.")
	if allied:
		L.append("- Allies share what they see and cannot hurt each other. Each has their own brass, units and buildings; you command only yours. You win and lose together.")
	L.append("- With several enemies, whoever fights first often pays for the third. Visible enemies and known buildings name their owner's seat.")
	return L


static func _reference_v2(facs: Array = CLASSIC, own: Dictionary = {}) -> PackedStringArray:
	var rd := rules("v2", own)
	var miners := int(rd.get("node_miners", 1))
	var L := PackedStringArray()
	var hq_pop := int(stat("hq", "hackers", "pop_provided", 15, "v2"))
	var depot_pop := int(stat("depot", "hackers", "pop_provided", 10, "v2"))
	L.append("ECONOMY")
	L.append("- One resource: brass. Each side starts with %d brass, %d workers and an hq." % [
		int(rd.get("start_brass", 500)), int(rd.get("start_workers", 4))])
	L.append("- Workers gather from brass nodes (each holds a finite amount; the state shows what is left) and carry each load to the nearest finished drop-off (hq or depot) automatically.")
	L.append("- Only %d worker%s at a time can mine a node. Another worker that arrives waits next to it (\"waiting\"); after %s s of waiting it moves to the nearest explored node with a free slot within %d tiles, if there is one." % [
		miners, "" if miners == 1 else "s", _secs(float(rd.get("miner_wait_switch_ticks", 20))), int(rd.get("node_search_tiles", 16))])
	L.append("- Population cap: %d per finished hq plus %d per finished depot, at most %d." % [hq_pop, depot_pop, int(rd.get("pop_max", 60))])
	L.append("- Brass is paid when a unit is queued, a building is placed or a research starts; cancel refunds a queued unit or a research.")
	L.append("- Each building queues up to %d units. A worker builds a structure with its top-left corner at tile x,y; construction only progresses while a worker is next to it building." % int(rd.get("max_queue", 5)))
	L.append("- A building's whole footprint must be inside the map, on tiles you have explored, with no terrain, building or brass node on them. The state lists some build spots that fit now, and expansion sites for depots; any other tiles that meet this rule work too.")
	L.append("- An unfinished building keeps its progress when its builder dies or leaves (its builder is then null). Build the same type at its x,y with another worker to resume it at no cost; one worker builds a site at a time.")
	var anchor := entry("turret", "hackers", "v2")
	L.append("- A turret's or bastion's centre must be within %s tiles (centre to centre) of your finished %s; at most %d bastions alive or being built." % [
		_tiles(float(anchor.get("anchor_radius", 8000))), " or ".join(PackedStringArray(anchor.get("anchor_types", ["hq", "depot"]))), int(entry("bastion", "hackers", "v2").get("max_count", 4))])
	var ref := entry("refinery", "hackers", "v2")
	L.append("- A refinery's centre must be within %s tiles of your finished depot; at most %d. Each load delivered to a depot with your finished refinery within %s tiles is worth %d%% more brass (refineries do not stack)." % [
		_tiles(float(ref.get("anchor_radius", 6000))), int(ref.get("max_count", 3)), _tiles(float(ref.get("refine_radius", 6000))), int(ref.get("refine_pct", 30))])
	var sen := entry("sensor", "hackers", "v2")
	if facs.has("hackers"):
		L.append("- Sensors (Hackers only) go on any explored open tile; at most %d alive or being built. Enemies see a sensor only while one of their units or buildings is within %s tiles of it." % [
			int(sen.get("max_count", 4)), _tiles(float(sen.get("stealth_radius", 1500)))])
	L.append("")
	L.append("UNITS (armour class, hp, armour, weapon damage per hit every N s, range in tiles, speed in tiles/s, vision in tiles, population, cost, train time)")
	for f in facs:
		L.append("%s:" % f.capitalize())
		for id in V2_UNITS:
			if has_type(id, f, "v2"):
				L.append(_unit_line_v2(id, f))
	L.append("")
	L.append("BUILDINGS (all armour class structure; hp, armour, cost, build time, footprint)")
	for f in facs:
		var parts := PackedStringArray()
		for id in V2_BUILDINGS:
			if has_type(id, f, "v2"):
				parts.append(_building_part_v2(id, f))
		L.append("%s: %s." % [f.capitalize(), "; ".join(parts)])
	L.append("")
	L.append("DAMAGE")
	var dt: Dictionary = rd.get("damage_table", {})
	var wp := PackedStringArray()
	for w in dt:
		if String(w).begins_with("_"):
			continue
		wp.append("%s %d/%d/%d" % [w, int(dt[w].get("light", 100)), int(dt[w].get("armoured", 100)), int(dt[w].get("structure", 100))])
	L.append("- Percent of a weapon's damage dealt to light/armoured/structure targets: %s." % ", ".join(wp))
	L.append("- Damage per hit = damage x percent - the target's armour (at least 1), varied randomly by up to %d%%. Splash hits others within the radius for that share of the damage, by each one's own class and armour." % int(rd.get("damage_jitter_pct", 25)))
	L.append("")
	L.append("RESEARCH (research tool at a finished lab; one research at a time per lab; each tech once; effects apply to existing and new units; army = every unit but workers)")
	var up := PackedStringArray()
	for tid in V2_UPGRADES:
		var t := tech(tid, "v2")
		up.append("%s (%s, %d brass, %s s): %s" % [tid, String(t.get("name", tid)), int(t.get("cost", 0)), _secs(float(t.get("ticks", 0))), effects_text(tid)])
	L.append("- Upgrades: " + "; ".join(up) + ".")
	var d0 := tech("swarm", "v2")
	L.append("- Doctrines (%d brass, %s s): one per player per game. While one is in progress or done, the others are refused; cancelling one in progress frees the choice. Enemies who see your lab see its doctrine from the moment it starts." % [
		int(d0.get("cost", 200)), _secs(float(d0.get("ticks", 1200)))])
	for f in facs:
		var dp := PackedStringArray()
		for tid in V2_DOCTRINES[f]:
			dp.append("%s: %s" % [tid, effects_text(tid)])
		L.append("- %s doctrines: %s." % [f.capitalize(), "; ".join(dp)])
	L.append("")
	L.append("ABILITIES (use_ability; the state shows when each is ready)")
	var inf := entry("infantry", "hackers", "v2")
	if facs.has("hackers"):
		L.append("- hijack (Hackers infantry): turns one visible enemy worker within %s tiles into your worker. Each Cutout can hijack once per %s s, and after any hijack none of your Cutouts can hijack for %s s." % [
			_tiles(float(inf.get("ability_range", 5000))), _secs(float(inf.get("ability_cooldown", 1200))), _secs(float(inf.get("ability_player_cooldown", 900)))])
	var tk := entry("tank", "hackers", "v2")
	if facs.has("hackers"):
		L.append("- jam (Hackers tank, needs %s): target a visible enemy building that shoots, within %s tiles; it cannot fire for %s s. Once per %s s per tank; a tank out of range walks there first." % [
			String(tk.get("ability_requires_tech", "overclock")), _tiles(float(tk.get("ability_range", 7000))), _secs(float(tk.get("jam_ticks", 200))), _secs(float(tk.get("ability_cooldown", 900)))])
	var sh := entry("hq", "suits", "v2")
	if facs.has("suits"):
		L.append("- sweep (Suits hq; give x,y anywhere on the map): you see a %s-tile circle there for %s s. Costs %d brass; once per %s s." % [
			_tiles(float(sh.get("sweep_radius", 10000))), _secs(float(sh.get("sweep_ticks", 160))), int(sh.get("ability_cost", 50)), _secs(float(sh.get("ability_cooldown", 900)))])
	L.append("")
	var m: Dictionary = rd.get("mast", {})
	L.append("NEON MASTS")
	L.append("- Neutral masts stand on the map (the state lists them). They cannot be attacked and block their tile.")
	L.append("- Units (not workers) within %s tiles of a mast are present. If only one player is present and does not own it, its capture rises; after %s s it becomes theirs, even from the enemy. If the other player starts capturing, progress restarts. With nobody present it falls back; with both present it is contested and holds." % [
		_tiles(float(m.get("capture_radius", 3000))), _secs(float(m.get("capture_ticks", 300)))])
	L.append("- An owned mast pays its owner %d brass every %s s and gives vision %s tiles around it." % [
		int(m.get("income", 5)), _secs(float(m.get("income_ticks", 100))), _tiles(float(m.get("vision", 6000)))])
	L.append("")
	L.append("COMBAT")
	L.append("- move: go to a point and ignore enemies on the way (units on a move order do not shoot).")
	L.append("- attack_move: go to a point and fight any enemy seen on the way. attack: chase and fight one enemy.")
	L.append("- Armed units with no order shoot enemies that come within their range plus 1.5 tiles. Hqs, turrets and bastions shoot units only, measuring range from their centre.")
	L.append("- A unit can fire at any enemy you can see, including enemies only your other units, buildings or masts see.")
	L.append("- Siege cannot fire at a target nearer than its minimum range (edge to edge); ordered to attack one, it holds position without firing.")
	L.append("- Flying units move straight over terrain and units, and every weapon can hit them.")
	return L


# ---------------------------------------------------------------------------
# Mechs prototype (docs/mechs.md): the MECHS section of the v2 rules prompt, only with the mechs setting on. Generated
# from data/v2/mechs.json; facts only. The whole prompt, with friction too, must stay within the 3,000-token budget
# (characters / 4, docs/depth.md P5; tests/prompt_budget.gd). The section was written for the earlier 2,500, which
# left about 320 characters, so it is stats only: the loadout rule (slots, repeats) is in the train tool's
# description, which the model sees in both tool modes. Units as in UNITS (tiles, tiles/s, s).
# ---------------------------------------------------------------------------

## "gatling: rifle 7 every 0.6 s, range 5 (+40)" / "plating: armoured, +1 armour, -20% speed (+45)": the part's
## weapon or effects, then the brass it adds (and its seconds, if it adds train time).
static func _mech_part_text(id: String) -> String:
	var p := _Mechs.part(id)
	var fx := PackedStringArray()
	if String(p.get("slot", "")) == "weapon":
		fx.append(_weapon_text(p))
	else:
		if p.has("armor_class"):
			fx.append(String(p.armor_class))
		for ef in p.get("effects", []):
			var v := int(ef.get("value", 0))
			var sign := "+" if v >= 0 else "-"
			match String(ef.get("key", "")):
				"armor_add": fx.append("%s%d armour" % [sign, absi(v)])
				"hp_pct": fx.append("%s%d%% hp" % [sign, absi(v)])
				"speed_pct": fx.append("%s%d%% speed" % [sign, absi(v)])
				"dmg_pct": fx.append("%s%d%% damage" % [sign, absi(v)])
				"range_add": fx.append("%s%s range" % [sign, _tiles(float(absi(v)))])
	var add := "+%d" % int(p.get("cost", 0))
	if int(p.get("train_ticks", 0)) > 0:
		add += ", +%s s" % _secs(float(p.train_ticks))
	return "%s: %s (%s)" % [id, ", ".join(fx), add]


## The MECHS section (no leading blank line): where the chassis trains and its frame stats (on one line when both
## factions share them, as in the prototype), then one line of weapon parts and one of system parts.
static func mechs_reference() -> PackedStringArray:
	var L := PackedStringArray()
	var timed := false
	for id in _Mechs.part_ids():
		timed = timed or int(_Mechs.part(String(id)).get("train_ticks", 0)) > 0
	var adds := "adding their cost%s" % (" and time" if timed else "")
	for cid in _Mechs.chassis_ids():
		var ch := _Mechs.chassis(cid)
		var fr := {}
		for f in ["hackers", "suits"]:
			var e: Dictionary = ch.get(f, {})
			var t := "hp %d" % int(e.get("hp", 0))
			if int(e.get("armor", 0)) != 0:
				t += ", armour %d" % int(e.armor)
			t += ", speed %s, vision %s, pop %d, cost %d, train %s s" % [_tiles(float(e.get("speed", 0)) * 20.0),
				_tiles(float(e.get("vision", 0))), int(e.get("pop", 1)), int(e.get("cost", 0)), _secs(float(e.get("train_ticks", 0)))]
			fr[f] = t
		var head := "MECHS: %s trains %s, a %s frame" % [_Mechs.built_at(cid), cid, String(ch.get("armor_class", "light"))]
		if fr.hackers == fr.suits:
			L.append("%s (%s) plus parts %s:" % [head, fr.hackers, adds])
		else:
			L.append("%s plus parts %s:" % [head, adds])
			for f in ["hackers", "suits"]:
				L.append("- %s frame: %s." % [f.capitalize(), fr[f]])
	for slot in _Mechs.SLOTS:
		var ps := PackedStringArray()
		for id in _Mechs.parts_of(slot):
			ps.append(_mech_part_text(String(id)))
		if not ps.is_empty():
			L.append("- %s." % "; ".join(ps))
	return L
