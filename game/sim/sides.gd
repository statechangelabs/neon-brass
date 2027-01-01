extends RefCounted
## Which numbers the Breakers, the Lamplighters and the Caravan are played by. Their first ones were a guess, made before any
## side had been measured against the others (docs/factions.md, "Balance"). A new match with one of them records its version;
## a recording without that mark was played by the first numbers, which are kept in data/v2/sides_1.json, and plays back by them.
## A match with airships has the mark too, whoever plays: from version 2 on, the time limit asks for the share of a headquarters
## that is really left, also when Fortress has made it stronger. Hackers against Suits without airships is as it always was.

const VERSION := 2
const NEW := ["breakers", "lamplighters", "caravan"]
const KEY := "sides_version"
const FIRST := "res://data/v2/sides_1.json"

static var _first: Dictionary = {}


## Whether a match is one of those that carry the mark.
static func plays(cfg: Dictionary) -> bool:
	return str(cfg.get("ruleset", "v1")) == "v2" and (bool(cfg.get("airships", false)) or (cfg.get("players", []) as Array).any(
		func(p): return p is Dictionary and NEW.has(str(p.get("faction", "")))))


## The config of a new match: with the mark, when it is one of those.
static func stamp(cfg: Dictionary) -> void:
	if plays(cfg) and not cfg.has(KEY):
		cfg[KEY] = VERSION


## The config of a recording: one that has no mark is from before.
static func recorded_config(cfg: Dictionary) -> Dictionary:
	if cfg.has(KEY) or not plays(cfg):
		return cfg
	var old := cfg.duplicate()
	old[KEY] = 1
	return old


static func of(cfg: Dictionary) -> int:
	return int(cfg.get(KEY, VERSION))


static func _load() -> Dictionary:
	if _first.is_empty():
		_first = JSON.parse_string(FileAccess.get_file_as_string(FIRST))
	return _first


## One number of a side's own file, for instance lamplighters.json inside.dmg_pct: `now`, or what it was in `version`.
static func number(file: String, group: String, key: String, now: int, version: int) -> int:
	return now if version >= 2 else int(_load().get(file, {}).get(group, {}).get(key, now))


## `table` (units.json as read) as it was in `version`: a copy with the first numbers put back, or the table itself.
static func numbers(table: Dictionary, file: String, version: int) -> Dictionary:
	if version >= 2:
		return table
	_load()
	var out := table.duplicate(true)
	for type in _first.get(file, {}):
		if out.has(type):          # the Crawler is only in the table of a match with Breakers
			for side in _first[file][type]:
				out[type][side].merge(_first[file][type][side], true)
	return out
