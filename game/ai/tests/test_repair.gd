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
	obs.own.hq = {"id": 1, "x": 50.0, "y": 50.0, "queue": []}
	obs.own.units = [
		{"id": 4, "type": "infantry", "x": 11.0, "y": 9.0, "state": "idle"},
		{"id": 5, "type": "infantry", "x": 5.0, "y": 9.0, "state": "idle"},
	]
	obs["visible_enemies"] = [
		{"id": 71, "type": "hq", "x": 49.0, "y": 50.0},  # first, nearest our hq
		{"id": 70, "type": "hq", "x": 12.0, "y": 9.0},   # last, nearest the attacker
	]
	var r := Repair.repair({"name": "attack", "arguments": {"units": [4], "target": "hq"}}, obs)
	t.eq(r.call.arguments.target, 70, "attack 'hq' -> nearest visible enemy hq (last in list, not home's nearest)")
	t.eq(r.repairs, ["attack.target 'hq' -> 70"], "attack hq repair logged")
	obs.visible_enemies = []
	obs["known_enemy_buildings"] = [
		{"id": 81, "type": "hq", "x": 50.0, "y": 50.0},
		{"id": 80, "type": "hq", "x": 11.0, "y": 9.0},
	]
	r = Repair.repair({"name": "attack", "arguments": {"units": [4], "target": "enemy hq"}}, obs)
	t.eq(r.call.arguments.target, 80, "attack 'enemy hq' -> nearest known enemy hq (last in list)")

	# v2 answer-level path uses the same repair and keeps only surviving attacker ids.
	var v2 := obs.duplicate(true)
	v2["ruleset"] = "v2"
	v2["visible_enemies"] = [
		{"id": 71, "type": "hq", "x": 49.0, "y": 50.0},
		{"id": 70, "type": "hq", "x": 12.0, "y": 9.0},
	]
	v2["known_enemy_buildings"] = [
		{"id": 81, "type": "hq", "x": 50.0, "y": 50.0},
		{"id": 80, "type": "hq", "x": 11.0, "y": 9.0},
	]
	var ans: Dictionary = Ctl.commands_from_reply("", "", [{"name": "attack", "arguments": {"units": [4, -1], "target": "hq"}}],
		v2, {}, true, 12, "v2")
	t.eq(ans.batch.commands[0].target, 70, "v2 answer: [4, -1] uses surviving attacker and picks nearest enemy hq")
	t.eq(ans.batch.commands[0].units, [4], "v2 answer: cleanup drops invalid attacker id")
	t.check(ans.repairs.has("attack.target 'hq' -> 70"), "v2 answer: attack hq repair logged")

	# Scalar/aliased attackers use that unit's position, not home hq.
	r = Repair.repair({"name": "attack", "arguments": {"unit_ids": "4", "target": "hq"}}, obs)
	t.eq(r.call.arguments.target, 80, "aliased scalar attacker coordinates are used (nearest known hq last)")
	r = Repair.repair({"name": "attack", "arguments": {"units": [4, -1], "target": "hq"}}, obs)
	t.eq(r.call.arguments.target, 80, "invalid attacker id does not discard surviving attacker or fall back home")
	# Duplicate ids are deduplicated before averaging.
	var dup := obs.duplicate(true)
	dup.own.units = [
		{"id": 4, "type": "infantry", "x": 0.0, "y": 0.0},
		{"id": 5, "type": "infantry", "x": 100.0, "y": 0.0},
	]
	dup["known_enemy_buildings"] = [
		{"id": 70, "type": "hq", "x": 20.0, "y": 0.0},
		{"id": 71, "type": "hq", "x": 60.0, "y": 0.0},
	]
	r = Repair.repair({"name": "attack", "arguments": {"units": [4, 4, 4, 5], "target": "hq"}}, dup)
	t.eq(r.call.arguments.target, 71, "duplicate attacker ids are not double-counted (nearest last)")
	# "#5" is read as unit 5 by validation and cleanup, so it counts for targeting too.
	r = Repair.repair({"name": "attack", "arguments": {"units": [4, "#5"], "target": "hq"}}, dup)
	t.eq(r.call.arguments.target, 71, "[4, \"#5\"] counts unit 5 for targeting (unit 4 alone favors hq 70)")
	var hashed: Dictionary = Ctl.commands_from_reply("", "", [{"name": "attack", "arguments": {"units": [4, "#5"], "target": "hq"}}],
		dup, {}, true, 12, "v2")
	t.eq(hashed.batch.commands[0].target, 71, "v2 answer: \"#5\" target matches the surviving command units")
	t.eq(hashed.batch.commands[0].units, [4, 5], "v2 answer: \"#5\" survives cleanup as unit 5")
	hashed = Ctl.commands_from_reply("", "", [{"name": "attack", "arguments": {"units": [4, "#5"], "target": "hq"}}],
		dup, {}, true, 12, "v1")
	t.eq([hashed.batch.commands[0].target, hashed.batch.commands[0].units], [71, [4, 5]],
		"v1 answer: \"#5\" target matches the surviving command units")
	r = Repair.repair({"name": "attack", "arguments": {"units": [4, "#5", "#99"], "target": "hq"}}, dup)
	t.eq([r.call.arguments.target, r.call.arguments.units], [71, [4, 5]], "[4, \"#5\", \"#99\"] drops foreign #99 from both targeting and cleanup")
	r = Repair.repair({"name": "attack", "arguments": {"unit_ids": [4, "#5", "#99"], "target": "hq"}}, dup)
	t.eq([r.call.arguments.target, r.call.arguments.unit_ids], [71, [4, 5]], "aliased unit_ids=[4, \"#5\", \"#99\"] rewrites the same key")
	r = Repair.repair({"name": "attack", "arguments": {"units": "4,#5,#99", "target": "hq"}}, dup)
	t.eq([r.call.arguments.target, r.call.arguments.units], [71, [4, 5]], "string units=\"4,#5,#99\" is cleaned under the same key")
	for rs in ["v1", "v2"]:
		var alias_ans: Dictionary = Ctl.commands_from_reply("", "", [{"name": "attack", "arguments": {"unit_ids": [4, "#5", "#99"], "target": "hq"}}],
			dup, {}, true, 12, rs)
		t.eq([alias_ans.batch.commands[0].target, alias_ans.batch.commands[0].units], [71, [4, 5]],
			"%s answer: aliased unit_ids drops #99 and target matches the surviving units" % rs)
		var string_ans: Dictionary = Ctl.commands_from_reply("", "", [{"name": "attack", "arguments": {"units": "4,#5,#99", "target": "hq"}}],
			dup, {}, true, 12, rs)
		t.eq([string_ans.batch.commands[0].target, string_ans.batch.commands[0].units], [71, [4, 5]],
			"%s answer: string units drops #99 and target matches the surviving units" % rs)
	# Grouped own units resolve at their shared centre.
	var grp := obs.duplicate(true)
	grp.own.units = [{"ids": [8, 9], "type": "infantry", "center": [11.0, 9.0], "states": {"idle": 2}}]
	r = Repair.repair({"name": "attack", "arguments": {"units": [9], "target": "hq"}}, grp)
	t.eq(r.call.arguments.target, 80, "grouped attacker uses its group centre (nearest known hq last)")

	# No valid attacker coordinates -> fall back to our hq.
	var fb := obs.duplicate(true)
	fb["known_enemy_buildings"] = [
		{"id": 80, "type": "hq", "x": 11.0, "y": 9.0},
		{"id": 81, "type": "hq", "x": 50.0, "y": 50.0},
	]
	r = Repair.repair({"name": "attack", "arguments": {"units": [999], "target": "hq"}}, fb)
	t.eq(r.call.arguments.target, 81, "fallback to own hq when attackers are not ours (nearest last)")
	fb.own.units.append({"id": 9, "type": "infantry"})
	r = Repair.repair({"name": "attack", "arguments": {"units": [9], "target": "hq"}}, fb)
	t.eq(r.call.arguments.target, 81, "fallback to own hq when attackers have no coordinates (nearest last)")

	# Invalid candidate ids are skipped; missing candidate coords do not act as (0,0); ties are deterministic.
	var inv := obs.duplicate(true)
	inv.own.units = [{"id": 4, "type": "infantry", "x": 49.0, "y": 50.0}]
	inv.visible_enemies = [
		{"type": "hq", "x": 50.0, "y": 50.0},
		{"id": -5, "type": "hq", "x": 50.0, "y": 50.0},
		{"id": 85, "type": "hq", "x": 50.0, "y": 50.0},
	]
	r = Repair.repair({"name": "attack", "arguments": {"units": [4], "target": "hq"}}, inv)
	t.eq(r.call.arguments.target, 85, "invalid candidate ids are skipped (valid hq last)")
	var inv_only := inv.duplicate(true)
	inv_only["known_enemy_buildings"] = [
		{"id": 91, "type": "hq", "x": 11.0, "y": 9.0},
		{"id": 92, "type": "hq", "x": 50.0, "y": 50.0},
	]
	inv_only.visible_enemies = [
		{"type": "hq", "x": 50.0, "y": 50.0},
		{"id": -5, "type": "hq", "x": 50.0, "y": 50.0},
	]
	r = Repair.repair({"name": "attack", "arguments": {"units": [4], "target": "hq"}}, inv_only)
	t.eq(r.call.arguments.target, 92, "invalid-only visible hqs fall back to valid known hqs (nearest last)")
	var miss := inv.duplicate(true)
	miss.own.units = [{"id": 4, "type": "infantry", "x": 1.0, "y": 1.0}]
	miss.visible_enemies = [
		{"id": 70, "type": "hq"},                       # missing coords, would look like (0,0)
		{"id": 71, "type": "hq", "x": 49.0, "y": 50.0},
	]
	r = Repair.repair({"name": "attack", "arguments": {"units": [4], "target": "hq"}}, miss)
	t.eq(r.call.arguments.target, 71, "missing candidate coordinates are not treated as (0,0) (valid last wins)")
	var tie := obs.duplicate(true)
	tie.own.units = [{"id": 4, "type": "infantry", "x": 20.0, "y": 20.0}]
	tie.visible_enemies = [
		{"id": 80, "type": "hq", "x": 10.0, "y": 20.0},
		{"id": 90, "type": "hq", "x": 30.0, "y": 20.0},
	]
	r = Repair.repair({"name": "attack", "arguments": {"units": [4], "target": "hq"}}, tie)
	t.eq(r.call.arguments.target, 80, "equidistant enemy hqs tie-break to smallest id (80 before 90)")
	tie.visible_enemies = [
		{"id": 90, "type": "hq", "x": 30.0, "y": 20.0},
		{"id": 80, "type": "hq", "x": 10.0, "y": 20.0},
	]
	r = Repair.repair({"name": "attack", "arguments": {"units": [4], "target": "hq"}}, tie)
	t.eq(r.call.arguments.target, 80, "equidistant enemy hqs tie-break to smallest id (80 after 90)")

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
	t.eq(Repair.VERSION, 5, "repair version includes distinct workers, multi-seat hq targets and unit id conversion")
