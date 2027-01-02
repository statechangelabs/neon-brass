extends RefCounted
## repair.gd against an observation shaped like the real sim's (game/sim/sim.gd observe()).

const Ctl = preload("res://ai/llm_controller.gd")
const Repair = preload("res://ai/repair.gd")

const OBS := {
	"tick": 900, "faction": "hackers",
	"own": {
		"hq": {"id": 1, "x": 10.0, "y": 10.0, "queue": []},
		"buildings": [{"id": 26, "type": "barracks", "x": 13.5, "y": 10.5, "done": true, "queue": []}],
		"units": [
			{"id": 3, "type": "worker", "x": 12.0, "y": 8.0, "state": "gathering"},
			{"id": 4, "type": "worker", "x": 11.0, "y": 9.0, "state": "idle"},
		],
	},
	"visible_resources": [{"id": 11, "x": 14.0, "y": 6.0, "amount": 900}],
	"available": {"train": {"1": ["worker"], "26": ["infantry"]}, "build": ["barracks", "factory"],
		"build_spots": {"3x3": [[16, 9], [9, 14]]}},
}


func _fix(name: String, args: Dictionary) -> Dictionary:
	return Repair.repair({"name": name, "arguments": args}, OBS)


func run(t) -> bool:
	# Flat call (no arguments wrapper): repair keeps the arguments that sit beside the name.
	var fl := Repair.repair({"name": "train", "building": 26, "unit": "worker"}, OBS)
	t.eq(fl.call.arguments.building, 1, "flat call: worker at a barracks -> hq")
	var r := _fix("train", {"building": 26, "unit": "worker"})
	t.eq(r.call.arguments.building, 1, "worker at a barracks -> hq")
	t.eq(r.repairs, ["train.building 26 cannot train worker -> 1"], "train redirect logged")
	r = _fix("train", {"building": 26, "unit": "infantry"})
	t.eq(r.repairs, [], "valid train untouched")
	r = _fix("train", {"building": "barracks", "unit": "infantry"})
	t.eq(r.call.arguments.building, 26, "type name -> barracks id")

	r = _fix("build", {"unit": 4, "building": "barracks", "x": 11, "y": 9})
	t.eq([r.call.arguments.x, r.call.arguments.y], [16, 9], "off-list spot snaps to nearest suggested spot")
	t.eq(r.repairs, ["build (11,9) -> suggested spot (16,9)"], "snap logged")
	r = _fix("build", {"unit": 4, "building": "factory", "x": 16, "y": 9})
	t.eq(r.repairs, [], "suggested spot untouched")
	var no_spots: Dictionary = OBS.duplicate(true)
	no_spots.available.erase("build_spots")
	r = Repair.repair({"name": "build", "arguments": {"unit": 4, "building": "barracks", "x": 30, "y": 30}}, no_spots)
	t.eq([r.call.arguments.x, r.call.arguments.y], [30, 30], "no spots given -> coordinates left alone")
	_sites(t)
	_workers(t)
	_attack_hq(t)
	return true


func _sites(t) -> void:
	var obs := OBS.duplicate(true)
	obs["ruleset"] = "v2"
	obs.own.buildings = [{"id": 55, "type": "barracks", "x": 14.5, "y": 10.5, "tile": [13, 9], "done": false,
		"progress": 30, "builder": null, "queue": []}]
	obs.available.build_spots = {"3x3": [[16, 9], [9, 14]]}
	var r := Repair.repair({"name": "build", "arguments": {"unit": 4, "building": "barracks", "x": 13, "y": 9}}, obs)
	t.eq([r.call.arguments.x, r.call.arguments.y, r.repairs], [13, 9, []],
		"v2 build at an own unfinished site's top-left is not snapped to a build spot (#176)")
	r = Repair.repair({"name": "build", "arguments": {"unit": 4, "building": "barracks", "x": 14, "y": 10}}, obs)
	t.eq([r.call.arguments.x, r.call.arguments.y, r.repairs], [13, 9, ["build (14,10) -> own unfinished barracks 55 at (13,9)"]],
		"v2 build at the listed position resumes that same site (#176)")
	r = Repair.repair({"name": "build", "arguments": {"unit": 4, "building": "factory", "x": 13, "y": 9}}, obs)
	t.eq([r.call.arguments.x, r.call.arguments.y], [16, 9], "another type on that tile still snaps to a spot")
	obs.own.buildings[0].done = true
	r = Repair.repair({"name": "build", "arguments": {"unit": 4, "building": "barracks", "x": 13, "y": 9}}, obs)
	t.eq([r.call.arguments.x, r.call.arguments.y], [16, 9], "a finished building does not hold its tile")


func _attack_hq(t) -> void:
	var obs := OBS.duplicate(true)
	obs["visible_enemies"] = [
		{"id": 70, "type": "hq", "x": 40.0, "y": 10.0},
		{"id": 71, "type": "hq", "x": 12.0, "y": 9.0},
	]
	var r := Repair.repair({"name": "attack", "arguments": {"units": [4], "target": "hq"}}, obs)
	t.eq(r.call.arguments.target, 71, "attack 'hq' -> nearest visible enemy hq with several seats")
	t.eq(r.repairs, ["attack.target 'hq' -> 71"], "attack hq repair logged")
	obs.visible_enemies = []
	obs["known_enemy_buildings"] = [
		{"id": 80, "type": "hq", "x": 50.0, "y": 50.0},
		{"id": 81, "type": "hq", "x": 11.0, "y": 9.0},
	]
	r = Repair.repair({"name": "attack", "arguments": {"units": [4], "target": "enemy hq"}}, obs)
	t.eq(r.call.arguments.target, 81, "attack 'enemy hq' -> nearest known enemy hq with several seats")


func _workers(t) -> void:
	var obs := OBS.duplicate(true)
	obs["ruleset"] = "v2"
	obs.own.units.append({"id": 5, "type": "worker", "state": "idle"})
	var builds := []
	for i in 3:
		var id := 53 + 2 * i
		obs.own.buildings.append({"id": id, "type": "barracks", "tile": [15, 4 + 4 * i], "x": 16.5, "y": 5.5 + 4 * i, "done": false})
		builds.append({"name": "build", "arguments": {"unit": id, "building": "barracks", "x": 15, "y": 4 + 4 * i}})
	var answer := func(calls, enabled = true, rules = "v2"): return Ctl.commands_from_reply("", "", calls, obs, {}, enabled, 12, rules)
	var r: Dictionary = answer.call(builds)
	t.eq(r.batch.commands.map(func(c): return c.unit), [4, 5, 3], "three resumed sites, distinct workers, idle first")
	t.eq(r.batch.commands.map(func(c): return c.y), [4, 8, 12], "keep each original site")
	t.eq(r.ex.calls[0].arguments.unit, 53, "keep the original model call beside the repairs")
	t.eq(r.repairs, ["build.unit -> worker 4", "build.unit -> worker 5", "build.unit -> worker 3"], "repair log follows call order")
	var gather := {"name": "gather", "arguments": {"units": [4], "node": 11}}
	var explicit := {"name": "build", "arguments": {"builder": 3, "building": "sensor", "x": 15, "y": 1}}
	r = answer.call([builds[0], gather, explicit, builds[1]])
	t.eq(r.batch.commands.map(func(c): return c.get("unit", 0)), [5, 0, 3], "later explicit orders take priority")
	t.eq(r.batch.rejected.size(), 1, "reject surplus build instead of taking an assigned worker")
	t.eq(r.repairs.back(), "build.unit: no unassigned worker", "record why")
	r = answer.call([gather, builds[0], builds[1]])
	t.eq([r.batch.commands[1].unit, r.batch.commands[2].unit], [5, 3], "earlier gather protected")
	r = answer.call([explicit, explicit])
	t.eq(r.batch.commands.map(func(c): return c.unit), [3, 3], "explicit repeated ids remain explicit")
	var explicit_build := {"name": "build", "arguments": {"unit": 4, "building": "sensor", "x": 15, "y": 1}}
	r = answer.call([explicit_build, builds[0], builds[1]])
	t.eq(r.batch.commands.map(func(c): return c.unit), [4, 5, 3], "earlier explicit build keeps its worker; repairs take distinct others")
	r = answer.call([{"name": "build", "arguments": {"building": "barracks", "x": 15, "y": 4}}, builds[1]])
	t.eq(r.batch.commands.map(func(c): return c.unit), [4, 5], "missing unit on repaired builds still gets distinct workers")
	t.eq(answer.call(builds, false).batch.commands[0].unit, 53, "repair off")
	t.eq(answer.call(builds, true, "v1").batch.commands.map(func(c): return c.unit), [4, 4, 4], "v1 unchanged")
	obs.own.units = [{"ids": [6, 7], "type": "worker", "center": [5, 5]}]
	r = answer.call(builds)
	t.eq(r.batch.commands.map(func(c): return c.unit), [6, 7], "grouped workers, none idle")
	t.eq(Repair.VERSION, 3, "distinct worker repair version")
