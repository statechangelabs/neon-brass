extends RefCounted
## Shared construction data for the optional False reports rules. The base tables stay untouched.
const TANK := "decoy_tank"
const FACTORY := "decoy_factory"
const TYPES := [TANK, FACTORY]
const LIMIT := 6
const REVEAL := 3000
const COVER := {TANK: "tank", FACTORY: "factory"}
const COST := {TANK: 25, FACTORY: 45}
const TICKS := {TANK: 80, FACTORY: 160}
const NAMES := {TANK: "Sheet-metal tank", FACTORY: "Sheet-metal factory"}

static func building(bt: String, factions: Array) -> Dictionary:
	var n := 1 if bt == TANK else 3
	var data := {"w":n, "h":n, "requires":"", "trains":[], "buildable":true}
	for f in factions:
		data[f] = {"name":NAMES[bt], "cost":COST[bt], "build_ticks":TICKS[bt], "hp":1, "vision":0, "dmg":0, "pop":0}
	return data
