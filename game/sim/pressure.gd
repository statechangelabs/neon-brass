extends RefCounted
## Overpressure (docs/pressure.md): the numbers of data/v2/pressure.json, shared by the sim, the AI side and the screen. It
## exists only in a ruleset v2 match whose config has "pressure": true; every other match stays bit for bit what it was.

const PATH := "res://data/v2/pressure.json"
const OPEN := "open_valve"
const CLOSE := "close_valve"
const VENT := "vent"
const ABILITIES := [OPEN, CLOSE, VENT]

static var _data: Dictionary = {}


## The parsed pressure.json. Read-only: callers must not modify it.
static func data() -> Dictionary:
	if _data.is_empty():
		_data = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	return _data


static func rule(key: String) -> int:
	return int(data().rules[key])


static func has_valve(type: String) -> bool:
	return Array(data().machines).has(type)


## Where the red begins, in percent of full.
static func red_pct() -> int:
	return rule("red") * 100 / rule("full")
