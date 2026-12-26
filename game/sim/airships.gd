extends RefCounted
## Airships (docs/airships.md): the rules of data/v2/airships.json, shared by the sim, the AI side and the screen. They
## exist only in a ruleset v2 match whose config has "airships": true; every other match stays bit for bit what it was.

const PATH := "res://data/v2/airships.json"
const TYPE := "airship"

static var _data: Dictionary = {}


## The parsed airships.json. Read-only: callers must not modify it.
static func data() -> Dictionary:
	if _data.is_empty():
		_data = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	return _data


static func rule(key: String) -> int:
	return int(data().rules[key])


## The unit entry, laid out as in units.json: role, armor_class and one entry per faction that has the ship.
static func unit() -> Dictionary:
	return data().unit


static func flown_by(faction: String) -> bool:
	return unit().has(faction)
