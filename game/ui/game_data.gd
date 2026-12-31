class_name GameData
extends RefCounted
## UI-side view of unit/building content: display names, costs, footprints, what
## trains what. Reads SIM lane's res://data/units.json + buildings.json when they
## exist (tolerant of key names), else falls back to the spec §3 defaults.
## Ruleset v2 (docs/spec-v2.md): set_ruleset("v2") switches every lookup to
## res://data/v2/{units,buildings,tech,rules}.json; v1 answers are unchanged.

const NAMES := {
	"hackers": {"hq": "Signal Den", "barracks": "Rig Shop", "factory": "Boiler Garage",
		"worker": "Tinker", "infantry": "Cutout", "tank": "Rattletrap"},
	"suits": {"hq": "Corporate Tower", "barracks": "Security Lobby", "factory": "Armour Works",
		"worker": "Clerk-Unit", "infantry": "Enforcer", "tank": "Brassback"},
}
const FALLBACK_UNITS := {
	"worker": {"cost": 50, "pop": 1, "time": 200},
	"infantry": {"cost": 90, "pop": 1, "time": 280},
	"tank": {"cost": 260, "pop": 3, "time": 520},
}
const FALLBACK_BUILDINGS := {
	"hq": {"cost": 400, "size": 3, "trains": ["worker"]},
	"barracks": {"cost": 150, "size": 3, "trains": ["infantry"]},
	"factory": {"cost": 250, "size": 3, "trains": ["tank"], "requires": "barracks"},
}
const BLURB := {
	"worker": "Gathers brass, builds structures.",
	"infantry": "Ranged trooper. Hackers' Cutouts can HIJACK enemy workers.",
	"tank": "Heavy steam-armour with splash damage.",
	"hq": "Command hub. Trains workers, accepts brass. Lose it, lose the match.",
	"barracks": "Trains infantry.",
	"factory": "Trains tanks. Requires a barracks.",
	"brass_node": "Brass deposit. Right-click with workers to gather.",
}

static var _units: Dictionary = {}
static var _buildings: Dictionary = {}
static var _loaded := false
## "v1" | "v2". Static: every match start sets it (GameScreen._begin), so a v1 match after a
## v2 one reads v1 data again.
static var ruleset := "v1"
static var _tech: Dictionary = {}
static var _rules: Dictionary = {}
static var _own_rules: Dictionary = {}
## The v2 mechs prototype (docs/mechs.md): set by set_mechs; chassis join the unit table and their building's trains.
static var mechs := false
const Decoys := preload("res://sim/decoys.gd")
static var false_reports := false
const _Mechs = preload("res://sim/mechs.gd")
## Airships (docs/airships.md): set by set_airships; the ship joins the unit table and its building's trains.
static var airships := false
static var pressure := false      # docs/pressure.md: set by set_pressure
const _Pressure = preload("res://sim/pressure.gd")
const _Airships = preload("res://sim/airships.gd")
const _OwnRules = preload("res://sim/own_rules.gd")
const _Sides = preload("res://sim/sides.gd")
static var sides_version := _Sides.VERSION   # set by set_sides: an old recording shows the numbers it was played by
const _Breakers = preload("res://sim/breakers.gd")
const _Lamplighters = preload("res://sim/lamplighters.gd")

static func set_ruleset(r: String) -> void:
	var want := "v2" if r == "v2" else "v1"
	if want == ruleset and _loaded:
		return
	ruleset = want
	_loaded = false
	_units = {}
	_buildings = {}
	_tech = {}
	_rules = {}

static func is_v2() -> bool:
	return ruleset == "v2"

## Mechs on/off (v2 only; call after set_ruleset). Off leaves every lookup as plain v2.
static func set_mechs(on: bool) -> void:
	var want := on and ruleset == "v2"
	if want == mechs:
		return
	mechs = want
	_loaded = false

static func set_false_reports(on: bool) -> void:
	var want := on and is_v2()
	if want != false_reports:
		false_reports = want
		_loaded = false


static func airship_rule(key: String) -> int:
	return _Airships.rule(key)

## Airships on/off (v2 only; call after set_ruleset).
static func set_airships(on: bool) -> void:
	var want := on and ruleset == "v2"
	if want != airships:
		airships = want
		_loaded = false

static func set_sides(version: int) -> void:
	if version != sides_version:
		sides_version = version
		_loaded = false

static func set_pressure(on: bool) -> void:
	pressure = on and ruleset == "v2"

static func has_valve(type: String) -> bool:
	return pressure and _Pressure.has_valve(type)

static func pressure_rule(key: String) -> int:
	return _Pressure.rule(key)

## Where the red begins, 0 .. 100.
static func pressure_red() -> int:
	return _Pressure.red_pct()

## The rules this match changed for itself (sim.own_rules, docs/spec-v2.md §1); call after set_ruleset.
static func set_own_rules(own: Dictionary) -> void:
	_own_rules = own

static func is_mech(type: String) -> bool:
	return mechs and _Mechs.is_chassis(type)

## A mech's brass with its loadout (the chassis alone for anything else).
static func mech_cost(type: String, faction: String, loadout: Array) -> int:
	return _Mechs.cost(type, faction, loadout) if is_mech(type) else cost(type, faction)

static func _load() -> void:
	if _loaded:
		return
	_loaded = true
	if ruleset == "v2":
		_units = _Sides.numbers(_read("res://data/v2/units.json"), "units", sides_version)
		_buildings = _read("res://data/v2/buildings.json")
		if false_reports:
			var sides: Array = _buildings.hq.keys().filter(func(k): return _buildings.hq[k] is Dictionary)
			for bt in Decoys.TYPES:
				_buildings[bt] = Decoys.building(bt, sides)
		_tech = _read("res://data/v2/tech.json")
		_rules = _read("res://data/v2/rules.json")
		if mechs:
			_units = _units.duplicate(true)
			_buildings = _buildings.duplicate(true)
			for cid in _Mechs.chassis_ids():
				_units[cid] = _Mechs.chassis(cid).duplicate(true)
				var at := _Mechs.built_at(cid)
				if _buildings.get(at) is Dictionary:
					_buildings[at]["trains"] = Array(_buildings[at].get("trains", [])) + [cid]
		_units = _Sides.numbers(_units.merged({_Breakers.CRAWLER: _Breakers.crawler()}), "units", sides_version)
		_buildings = _Sides.numbers(_buildings.merged({_Lamplighters.LAMP: _Lamplighters.lamp()}), "buildings", sides_version)
		if airships:
			var ship := _Airships.unit()
			_units = _units.duplicate(true)
			_buildings = _buildings.duplicate(true)
			_units[_Airships.TYPE] = ship
			_units = _Sides.numbers(_units, "units", sides_version)
			_buildings[ship.trained_at]["trains"] = Array(_buildings[ship.trained_at].trains) + [_Airships.TYPE]
		return
	_units = _read("res://data/units.json")
	_buildings = _read("res://data/buildings.json")

static func _read(p: String) -> Dictionary:
	if not FileAccess.file_exists(p):
		return {}
	var d = JSON.parse_string(FileAccess.get_file_as_string(p))
	if d is Dictionary:
		# accept {"units": {...}} or {"worker": {...}} or [{id:..}]
		for k in ["units", "buildings", "types"]:
			if d.has(k):
				d = d[k]
				break
		if d is Array:
			var out := {}
			for e in d:
				if e is Dictionary and e.has("id"):
					out[str(e.id)] = e
			return out
		return d
	return {}

static func _faction_val(entry: Dictionary, key: String, faction: String, fallback: Variant) -> Variant:
	if entry.has(faction) and entry[faction] is Dictionary and entry[faction].has(key):
		return entry[faction][key]
	for fk in ["factions", "by_faction"]:
		if entry.has(fk) and entry[fk] is Dictionary and entry[fk].has(faction) and entry[fk][faction].has(key):
			return entry[fk][faction][key]
	return entry.get(key, fallback)

static func display_name(type: String, faction: String) -> String:
	if ruleset == "v2":
		return _v2_name(type, faction)
	return NAMES.get(faction, NAMES.hackers).get(type, type.capitalize().replace("_", " "))

## v2: the data's per-faction `name` (spec-v2 §2 display names); a type the faction can't
## field (drone for Hackers, sensor for Suits) uses the other faction's name.
static func _v2_name(type: String, faction: String) -> String:
	if type == "mast":
		return "Neon Mast"
	_load()
	var e: Dictionary = _units.get(type, _buildings.get(type, {}))
	for f in [faction, "hackers", "suits"]:
		if e.get(f) is Dictionary and e[f].has("name"):
			return str(e[f].name)
	return NAMES.get(faction, NAMES.hackers).get(type, type.capitalize().replace("_", " "))

static func cost(type: String, faction: String) -> int:
	_load()
	if _units.has(type):
		return int(_cost_of(_faction_val(_units[type], "cost", faction, FALLBACK_UNITS.get(type, {}).get("cost", 0))))
	if _buildings.has(type):
		return int(_cost_of(_faction_val(_buildings[type], "cost", faction, FALLBACK_BUILDINGS.get(type, {}).get("cost", 0))))
	if FALLBACK_UNITS.has(type):
		return FALLBACK_UNITS[type].cost
	return FALLBACK_BUILDINGS.get(type, {}).get("cost", 0)

static func _cost_of(v: Variant) -> int:
	if v is Dictionary:
		return int(v.get("brass", 0))
	return int(v)

static func footprint(type: String) -> int:
	_load()
	if _buildings.has(type):
		var b: Dictionary = _buildings[type]
		for k in ["size", "footprint", "w", "width"]:
			if b.has(k):
				var v = b[k]
				if v is Array:
					return int(v[0])
				if v is Dictionary:
					return int(v.get("w", v.get("x", 3)))
				return int(v)
	return int(FALLBACK_BUILDINGS.get(type, {}).get("size", 3))

## `faction`: v2 lets a building's faction entry override the type-level list (the lab
## trains drones for Suits only); v1 data has no such override.
static func trains(btype: String, faction: String = "") -> Array:
	_load()
	if _buildings.has(btype):
		var t = _buildings[btype].get("trains", null)
		if faction != "" and _buildings[btype].get(faction) is Dictionary and _buildings[btype][faction].has("trains"):
			t = _buildings[btype][faction].trains
		if t is Array:
			return t
		if t is String:
			return [t]
	return FALLBACK_BUILDINGS.get(btype, {}).get("trains", [])

static func requires(btype: String) -> String:
	_load()
	if _buildings.has(btype):
		var r = _buildings[btype].get("requires", "")
		if r is Array:
			return str(r[0]) if r.size() > 0 else ""
		return str(r) if r != null else ""
	return str(FALLBACK_BUILDINGS.get(btype, {}).get("requires", ""))

static func blurb(type: String) -> String:
	if is_mech(type):
		return "Walker built from parts: 1 weapon (gatling or lance) and up to 2 systems (plating, servos). Pick the parts below."
	if ruleset == "v2":
		return str(BLURB_V2.get(type, BLURB.get(type, ""))).replace("{pop_max}", str(pop_max())).replace("{crawlers}", str(_Breakers.most(pop_max(), sides_version)))
	return BLURB.get(type, "")

# ------------------------------------------------------------------ ruleset v2
const BLURB_V2 := {
	"decoy_tank": "Stationary sheet-metal tank. Takes 4 seconds. A nearby unit, lamplight or a hit gives it away. Six decoys total.",
	"decoy_factory": "Empty sheet-metal factory. Takes 8 seconds. A nearby unit, lamplight or a hit gives it away. Six decoys total.",
	"worker": "Gathers brass, builds structures. One miner per brass node at a time.",
	"infantry": "Ranged trooper, good against light units. Hackers' Cutouts can HIJACK enemy workers.",
	"antiarmor": "Anti-armour infantry: strong against tanks and buildings, weak against light units.",
	"tank": "Heavy steam-armour with splash damage. Overclocked Hacker tanks can JAM turrets.",
	"siege": "Long-range artillery: outranges turrets, fragile, can't hit targets up close. Needs spotters.",
	"raider": "Fast light skirmisher: runs down workers, artillery and remote depots. Loses to massed infantry, tanks and turrets.",
	"drone": "Fast flying scout and raider. Flies over walls; every weapon can hit it.",
	"airship": "Slow bomber: wrecks guns and buildings right under it. Rifles bring it down. At half its strength it burns, and soon it falls on whatever is below, yours too.",
	"crawler": "Rolling smelter: workers bring brass and wrecks to it, +10 population, turrets may stand near it. Slow and unarmed; at most {crawlers}.",
	"wreck": "Lies for a minute. Breakers cut it up for brass; to the others it is scenery.",
	"hq": "Command hub. Trains workers, accepts brass, +15 population. Lose it, lose the match.",
	"barracks": "Trains infantry, anti-armour and raiders.",
	"factory": "Trains tanks and siege. Requires a barracks.",
	"depot": "Accepts brass (expansion) and adds +10 population (max {pop_max}).",
	"turret": "Static defence. Must stand within 8 tiles of your HQ or a depot. Requires a barracks.",
	"bastion": "Anti-armour static defence: charge rounds hit tanks and buildings twice as hard. Within 8 tiles of your HQ or a depot. Requires a lab; max 4.",
	"lab": "Researches upgrades and one doctrine per game. Requires a barracks.",
	"refinery": "Refines brass: +50% on every load delivered to a depot within 6 tiles. Must stand within 6 tiles of your depot (build one where you expand). Requires a barracks; max 3.",
	"sensor": "Hidden listening post: vision; enemies only see it up close. Max 4.",
	"lamp": "A link of your chain of light, within reach of the one before. Your units hit harder and mend in the light. Cut one, and all beyond it goes dark. Max 16.",
	"mast": "Neon Mast: army units beside it capture it (workers don't count). Hold most masts to win.",
	"brass_node": "Brass deposit. Right-click with workers to gather.",
}
## Build menu order (v2): the worker's buildable types, filtered per faction.
const V2_BUILD_ORDER := ["barracks", "factory", "depot", "turret", "lab", "sensor", "bastion", "refinery", "lamp"]

static func _entry(type: String) -> Dictionary:
	_load()
	return _units.get(type, _buildings.get(type, {}))

## True when `faction` can field `type` (data has a faction entry for it).
static func faction_has(type: String, faction: String) -> bool:
	var e := _entry(type)
	return e.is_empty() or e.get(faction) is Dictionary

## Per-faction stat with the type-level value as fallback.
static func stat(type: String, faction: String, key: String, fallback: Variant = null) -> Variant:
	var e := _entry(type)
	if e.is_empty():
		return fallback
	return _faction_val(e, key, faction, fallback)

## How far a thing of the Lamplighters lights the ground, in tiles (0: it does not). docs/lamplighters.md
static func light_radius(type: String, faction: String) -> float:
	return float(_Lamplighters.data().light.get(type, 0)) / 1000.0 if faction == _Lamplighters.FACTION else 0.0

## What gives a side population and takes in brass away from the headquarters: a depot, for the Breakers a Crawler.
static func supply_type(faction: String) -> String:
	return _Breakers.CRAWLER if faction == _Breakers.FACTION else "depot"

## Buildable building types for a faction, in menu order (v2) / v1 barracks + factory.
static func buildable(faction: String) -> Array:
	if ruleset != "v2":
		return ["barracks", "factory"]
	_load()
	var out: Array = []
	for t in (V2_BUILD_ORDER + Decoys.TYPES if false_reports else V2_BUILD_ORDER):
		var b: Dictionary = _buildings.get(t, {})
		if bool(b.get("buildable", false)) and b.get(faction) is Dictionary:
			out.append(t)
	return out

static func pop(type: String, faction: String) -> int:
	return int(stat(type, faction, "pop", FALLBACK_UNITS.get(type, {}).get("pop", 1)))

static func train_ticks(type: String, faction: String) -> int:
	return int(stat(type, faction, "train_ticks", FALLBACK_UNITS.get(type, {}).get("time", 300)))

## Tech a unit needs before it can be trained ("" if none), e.g. drone -> drone_wing.
static func unit_requires_tech(type: String, faction: String) -> String:
	return str(stat(type, faction, "requires_tech", ""))

## Building a unit needs before it can be trained ("" if none), e.g. airship -> lab.
static func unit_requires_building(type: String, faction: String) -> String:
	return str(stat(type, faction, "requires_building", ""))

static func max_count(type: String) -> int:
	return int(_entry(type).get("max_count", 0))

## Turret anchor: radius in tiles (0 = no anchor rule) and the anchor building types.
static func anchor_radius(type: String) -> float:
	return float(_entry(type).get("anchor_radius", 0)) / 1000.0

static func anchor_types(type: String, faction: String = "") -> Array:
	var a = stat(type, faction, "anchor_types", [])
	return a if a is Array else []

static func researches(btype: String, faction: String) -> Array:
	var r = stat(btype, faction, "researches", [])
	return r if r is Array else []

static func tech(id: String) -> Dictionary:
	_load()
	var t = _tech.get(id, {})
	return t if t is Dictionary else {}

static func tech_name(id: String) -> String:
	return str(tech(id).get("name", id.capitalize().replace("_", " ")))

static func doctrines(faction: String) -> Array:
	_load()
	var out: Array = []
	for id in _tech:
		var t = _tech[id]
		if t is Dictionary and bool(t.get("doctrine", false)) and str(t.get("faction", faction)) == faction:
			out.append(str(id))
	return out

## One-line plain-language summary of a tech's effects (tooltips).
static func tech_summary(id: String, faction: String) -> String:
	var t := tech(id)
	var words := {"dmg_pct": "+%s%% damage", "armor_add": "+%s armour", "speed_pct": "+%s%% speed",
		"carry_add": "+%s brass per trip", "train_pct": "-%s%% train time", "hp_pct": "+%s%% hp",
		"range_add": "+%s tiles range", "slow_ticks_pct": "+%s%% slow duration", "ability_range_add": "+%s tiles ability range"}
	var parts: PackedStringArray = []
	for ef in t.get("effects", []):
		if not (ef is Dictionary):
			continue
		var k := str(ef.get("key", ""))
		var v := int(ef.get("value", 0))
		var num := str(v)
		if k.ends_with("range_add"):
			num = str(snappedf(v / 1000.0, 0.1))
		var txt: String = str(words.get(k, k + " %s")) % num
		var ty = ef.get("types", [])
		var who := str(ty)
		if str(ty) == "army":
			who = "army"
		elif ty is Array:
			var names: PackedStringArray = []
			for x in ty:
				names.append(display_name(str(x), faction))
			who = ", ".join(names)
		parts.append("%s (%s)" % [txt, who])
	if id == "drone_wing":
		parts.append("unlocks the Gyro Drone at the R&D Floor")
	elif id == "overclock":
		parts.append("unlocks JAM on tanks")
	return "; ".join(parts)

static func rules() -> Dictionary:
	_load()
	return _rules if _own_rules.is_empty() else _OwnRules.merged(_rules, _own_rules)

## The largest army this match allows (v2).
static func pop_max() -> int:
	return int(rules().get("pop_max", 60))

## Mast rules (v2 rules.mast): capture_radius / vision in tiles, victory/capture in ticks.
static func mast_rules() -> Dictionary:
	var m = rules().get("mast", {})
	return m if m is Dictionary else {}

## Setup can preview Depth while the last game still has Rush loaded.
static func v2_mast_rules() -> Dictionary:
	return _read("res://data/v2/rules.json").get("mast", {})

## Map pool for v2 match setup ("pool" picks rules.map_pool[seed % n]).
static func v2_map_pool() -> Array:
	var d = JSON.parse_string(FileAccess.get_file_as_string("res://data/v2/rules.json")) if FileAccess.file_exists("res://data/v2/rules.json") else null
	if d is Dictionary and d.get("map_pool") is Array:
		return d.map_pool
	return ["district_two", "canal_cross", "long_haul"]

## Maps that match setup lists next to the pool but that "pool" never picks (so seed-to-map
## choices of existing batches stay put): the big frontier map (issue #89).
static func v2_extra_maps() -> Array:
	var d = JSON.parse_string(FileAccess.get_file_as_string("res://data/v2/rules.json")) if FileAccess.file_exists("res://data/v2/rules.json") else null
	if d is Dictionary and d.get("extra_maps") is Array:
		return d.extra_maps
	return []

## Faction ids of the current ruleset, in menu order (v2: data/v2/factions.json).
static func factions() -> Array:
	return faction_ids_v2() if is_v2() else ["hackers", "suits"]

static func faction_ids_v2() -> Array:
	return _read("res://data/v2/factions.json").keys().filter(func(k): return not str(k).begins_with("_"))

## A faction's entry in data/v2/factions.json: name, title, blurb, accent.
static func faction_info(f: String) -> Dictionary:
	return _read("res://data/v2/factions.json").get(f, {})

## The maps with room for three or four seats (rules.seat_maps, docs/seats.md), the default first.
static func v2_seat_maps(seats: int, teams: bool = false) -> Array:
	var d = JSON.parse_string(FileAccess.get_file_as_string("res://data/v2/rules.json"))
	var m: Dictionary = d.get("seat_maps", {}) if d is Dictionary else {}
	return m.get("2v2" if teams else str(seats), [])

static func v2_default_map() -> String:
	var d = JSON.parse_string(FileAccess.get_file_as_string("res://data/v2/rules.json")) if FileAccess.file_exists("res://data/v2/rules.json") else null
	return str(d.get("default_map", "district_two")) if d is Dictionary else "district_two"

## Unit and building type ids of the current ruleset (data key order), for pre-warming.
static func unit_types() -> Array:
	_load()
	return _units.keys().filter(func(k): return not str(k).begins_with("_"))

static func building_types() -> Array:
	_load()
	return _buildings.keys().filter(func(k): return not str(k).begins_with("_"))
