extends RefCounted
## The Lamplighters (docs/lamplighters.md): what only a match with them has, from data/v2/lamplighters.json. Their units,
## buildings and doctrines stand beside the others' in units.json, buildings.json and tech.json. Read by the sim, the AI side
## and the UI.

const PATH := "res://data/v2/lamplighters.json"
const FACTION := "lamplighters"
const LAMP := "lamp"

static var _data: Dictionary = {}


## The parsed lamplighters.json. Read-only: callers must not modify it.
static func data() -> Dictionary:
	if _data.is_empty():
		_data = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	return _data


static func lamp() -> Dictionary:
	return data().lamp
