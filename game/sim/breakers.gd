extends RefCounted
## The Breakers (docs/breakers.md): what only a match with them has, from data/v2/breakers.json. Their units, buildings and
## doctrines stand beside the others' in units.json, buildings.json and tech.json. Read by the sim, the AI side and the UI.

const PATH := "res://data/v2/breakers.json"
const FACTION := "breakers"
const CRAWLER := "crawler"

static var _data: Dictionary = {}


## The parsed breakers.json. Read-only: callers must not modify it.
static func data() -> Dictionary:
	if _data.is_empty():
		_data = JSON.parse_string(FileAccess.get_file_as_string(PATH))
	return _data


static func wreck(key: String) -> int:
	return int(data().wrecks[key])


static func crawler() -> Dictionary:
	return data().crawler


## How many Crawlers a side may have: enough to feed the largest army the match allows (docs/warlord.md); 5 with the usual 60.
## By the first numbers (sides.gd) it was rounded down, to 4, and the Breakers never had room for more than 55.
static func most(pop_max: int, version: int = 2) -> int:
	var each := int(crawler()[FACTION].pop_provided)
	return maxi(int(crawler()[FACTION].max_count), (pop_max - 15 + (each - 1 if version >= 2 else 0)) / each)
