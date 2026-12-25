extends RefCounted
## The Caravan (docs/caravan.md): what only a match with them has, from data/v2/caravan.json. Their units, buildings and
## doctrines stand beside the others' in units.json, buildings.json and tech.json. Read by the sim, the AI side and the UI.

const PATH := "res://data/v2/caravan.json"
const FACTION := "caravan"

static var _data: Dictionary = {}


## The parsed caravan.json. Read-only: callers must not modify it.
static func data() -> Dictionary:
	if _data.is_empty():
		_data = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	return _data
