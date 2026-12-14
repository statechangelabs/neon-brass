extends RefCounted
## Mechs (docs/mechs.md, issue #60): the rules of chassis + parts, read from res://data/v2/mechs.json and shared
## by the sim (sim.gd), the AI side (game_rules.gd, tools.gd, prompt.gd) and the UI (ui/game_data.gd), so a
## loadout costs, trains and fights the same everywhere. Pure functions, integers only (the sim stays
## deterministic). Mechs exist only in a ruleset v2 match whose config has "mechs": true.
##
## A chassis is a unit type with no weapon of its own and named slots ({"weapon": 1, "system": 2}). A loadout is a
## list of part ids: at least one weapon, at most slots[kind] parts of each kind, repeats allowed. The canonical
## form lists parts in catalogue order, so one design has one spelling (["plating", "lance"] -> ["lance", "plating"]).
## Mech stats = chassis + the weapon part's weapon fields + the system parts' effects (tech effect vocabulary,
## docs/spec-v2.md §C2). Research effects then apply on top, as for every unit (the sim's _recompute).

const PATH := "res://data/v2/mechs.json"
const SLOTS := ["weapon", "system"]
## Weapon fields a weapon part gives the mech (an armed unit's faction entry in units.json).
const WEAPON_KEYS := ["weapon", "dmg", "cooldown", "range", "projectile_ticks", "splash", "splash_pct", "min_range",
	"slow_pct", "slow_ticks"]

static var _data: Dictionary = {}


## The parsed mechs.json ({} when missing). Read-only: callers must not modify it.
static func data() -> Dictionary:
	if _data.is_empty():
		var txt := FileAccess.get_file_as_string(PATH)
		var d: Variant = JSON.parse_string(txt) if txt != "" else null
		_data = d if d is Dictionary else {}
	return _data


static func chassis_ids() -> Array:
	return _keys(data().get("chassis", {}))


static func chassis(id: String) -> Dictionary:
	var c: Variant = data().get("chassis", {}).get(id, {})
	return c if c is Dictionary else {}


static func is_chassis(id: String) -> bool:
	return not chassis(id).is_empty()


## Part ids in catalogue order.
static func part_ids() -> Array:
	return _keys(data().get("parts", {}))


static func part(id: String) -> Dictionary:
	var p: Variant = data().get("parts", {}).get(id, {})
	return p if p is Dictionary else {}


## Part ids of one slot kind ("weapon" | "system"), in catalogue order.
static func parts_of(slot: String) -> Array:
	return part_ids().filter(func(id): return String(part(id).get("slot", "")) == slot)


## Slots of a chassis: {"weapon": 1, "system": 2}.
static func slots(chassis_id: String) -> Dictionary:
	var s: Variant = chassis(chassis_id).get("slots", {})
	return s if s is Dictionary else {}


## The building type that trains this chassis ("factory").
static func built_at(chassis_id: String) -> String:
	return String(chassis(chassis_id).get("built_at", ""))


## Canonical loadout: part ids as strings in catalogue order (ids that are not parts go last, in input order).
static func canon(loadout: Array) -> Array:
	var ids := part_ids()
	var known: Array = []
	var rest: Array = []
	for v in loadout:
		var s := String(v)
		if ids.has(s):
			known.append(s)
		else:
			rest.append(s)
	known.sort_custom(func(a, b): return ids.find(a) < ids.find(b))
	return known + rest


## "" when `loadout` fits `chassis_id`, else a message that says why and what would fit.
static func loadout_error(chassis_id: String, loadout: Array) -> String:
	var sl := slots(chassis_id)
	if sl.is_empty():
		return "%s is not a mech chassis" % chassis_id
	var counts := {}
	for v in loadout:
		var p := part(String(v))
		if p.is_empty():
			return "unknown part '%s': parts are %s" % [str(v), ", ".join(PackedStringArray(part_ids()))]
		var k := String(p.get("slot", ""))
		counts[k] = int(counts.get(k, 0)) + 1
	if int(counts.get("weapon", 0)) < 1:
		return "a %s needs a loadout with 1 weapon (%s) and up to %d systems (%s)" % [chassis_id,
			" or ".join(PackedStringArray(parts_of("weapon"))), int(sl.get("system", 0)), ", ".join(PackedStringArray(parts_of("system")))]
	for k in counts:
		if int(counts[k]) > int(sl.get(k, 0)):
			return "a %s has %s; this loadout has %d %s parts" % [chassis_id, slots_text(chassis_id), int(counts[k]), k]
	return ""


## "1 weapon slot and 2 system slots"
static func slots_text(chassis_id: String) -> String:
	var sl := slots(chassis_id)
	var parts := PackedStringArray()
	for k in SLOTS:
		if sl.has(k):
			parts.append("%d %s slot%s" % [int(sl[k]), k, "" if int(sl[k]) == 1 else "s"])
	return " and ".join(parts)


## v * pct / 100 rounded half up, integers only (the sim's _pct_of).
static func pct_of(v: int, pct: int) -> int:
	return (v * pct + 50) / 100


## Brass cost of one mech with this loadout: chassis + every part.
static func cost(chassis_id: String, faction: String, loadout: Array) -> int:
	var c := int(chassis(chassis_id).get(faction, {}).get("cost", 0))
	for v in loadout:
		c += int(part(String(v)).get("cost", 0))
	return c


## Train time (ticks) of one mech with this loadout, before research: chassis + every part.
static func train_ticks(chassis_id: String, faction: String, loadout: Array) -> int:
	var t := int(chassis(chassis_id).get(faction, {}).get("train_ticks", 1))
	for v in loadout:
		t += int(part(String(v)).get("train_ticks", 0))
	return maxi(1, t)


## The cheapest mech of a chassis: the chassis with its cheapest weapon (elimination check, UI hints).
static func min_cost(chassis_id: String, faction: String) -> int:
	var best := -1
	for w in parts_of("weapon"):
		var c := int(part(String(w)).get("cost", 0))
		if best < 0 or c < best:
			best = c
	return int(chassis(chassis_id).get(faction, {}).get("cost", 0)) + maxi(0, best)


## The unit stats of one mech: a units.json-style faction entry (hp, armor, speed, vision, radius, pop, cost,
## train_ticks, weapon fields) plus "armor_class" and "loadout". A new dictionary every call.
static func stats(chassis_id: String, faction: String, loadout: Array) -> Dictionary:
	var ch := chassis(chassis_id)
	var base: Dictionary = ch.get(faction, {})
	var st := {}
	for k in base:
		st[k] = base[k] if base[k] is String else int(base[k])
	st["armor_class"] = String(ch.get("armor_class", "light"))
	st["dmg"] = 0
	st["range"] = 0
	st["cooldown"] = 0
	var fx := {}
	for v in loadout:
		var p := part(String(v))
		if String(p.get("slot", "")) == "weapon":
			for k in WEAPON_KEYS:
				if p.has(k):
					st[k] = p[k] if p[k] is String else int(p[k])
		if p.has("armor_class"):
			st["armor_class"] = String(p.armor_class)
		for ef in p.get("effects", []):
			var key := String(ef.get("key", ""))
			fx[key] = int(fx.get(key, 0)) + int(ef.get("value", 0))
	st["hp"] = maxi(1, pct_of(int(st.get("hp", 1)), 100 + int(fx.get("hp_pct", 0))))
	st["armor"] = int(st.get("armor", 0)) + int(fx.get("armor_add", 0))
	st["speed"] = maxi(1, pct_of(int(st.get("speed", 100)), 100 + int(fx.get("speed_pct", 0))))
	st["dmg"] = pct_of(int(st.get("dmg", 0)), 100 + int(fx.get("dmg_pct", 0)))
	st["range"] = int(st.get("range", 0)) + int(fx.get("range_add", 0))
	st["cost"] = cost(chassis_id, faction, loadout)
	st["train_ticks"] = train_ticks(chassis_id, faction, loadout)
	st["loadout"] = loadout.duplicate()
	return st


## "lance+plating" (UI labels, notes).
static func label(loadout: Array) -> String:
	return "+".join(PackedStringArray(loadout.map(func(v): return String(v))))


static func _keys(d: Variant) -> Array:
	var out: Array = []
	if d is Dictionary:
		for k in d:
			if not String(k).begins_with("_"):
				out.append(String(k))
	return out
