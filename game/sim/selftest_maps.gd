extends SceneTree
## Self-test of maps made from a seed (sim/mapgen.gd, docs/generated-maps.md). Run:
##   godot --headless --path game -s res://sim/selftest_maps.gd [-- --record]
## Exit code 0 = all checks passed. --record writes the digests of LOCK anew: only together with a new MapGen.VERSION,
## because a name like gen1-2-medium-canals-5 stands for one map for ever.

const SimScript := preload("res://sim/sim.gd")
const MapGen := preload("res://sim/mapgen.gd")
const LOCK := "res://sim/made_maps_lock.json"
const LOCKED := [[2, false, "small", "oldtown", 1], [2, false, "medium", "canals", 5531], [2, false, "medium", "common", 999999999], [2, false, "large", "railway", 77],
	[2, false, "medium", "harbour", 6], [2, false, "small", "basin", 2], [3, false, "medium", "square", 3], [4, false, "medium", "avenue", 4], [4, true, "medium", "river", 0]]

var fails := 0
var checks := 0


func _init() -> void:
	var t0 := Time.get_ticks_msec()
	if "--record" in OS.get_cmdline_user_args():
		record()
		quit()
		return
	test_same_map()
	test_wishes()
	test_match()
	test_walks()
	test_equal_homes()
	test_fog()
	test_water()
	print("")
	print("SELFTEST_MAPS %s: %d checks, %d failed (%.1fs)" % ["PASS" if fails == 0 else "FAIL", checks, fails, (Time.get_ticks_msec() - t0) / 1000.0])
	quit(0 if fails == 0 else 1)


func check(cond: bool, what: String) -> void:
	checks += 1
	if not cond:
		fails += 1
		print("  FAIL: ", what)


func section(name: String) -> void:
	print("[%s]" % name)


func made(l: Array) -> Dictionary:
	return MapGen.make({"seats": l[0], "teams": l[1], "size": l[2], "character": l[3], "seed": l[4]})


static func digest(m: Dictionary) -> String:
	return JSON.stringify(m).md5_text()


func record() -> void:
	var d := {"_doc": "What sim/mapgen.gd makes of a few recipes (md5 of the map as JSON). Written by sim/selftest_maps.gd --record; a change needs a new MapGen.VERSION.",
		"version": MapGen.VERSION, "maps": {}}
	for l in LOCKED:
		var r := made(l)
		d.maps[r.map.name] = digest(r.map)
	var f := FileAccess.open(LOCK, FileAccess.WRITE)
	f.store_string(JSON.stringify(d, " ") + "\n")
	print("recorded ", LOCK)


func test_same_map() -> void:
	section("the same map for the same seed")
	var lock: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(LOCK))
	check(int(lock.version) == MapGen.VERSION, "%s is of version %s, MapGen.VERSION is %d: record it" % [LOCK, lock.version, MapGen.VERSION])
	var slow := 0
	for l in LOCKED:
		var t0 := Time.get_ticks_msec()
		var r := made(l)
		slow = maxi(slow, Time.get_ticks_msec() - t0)
		check(not r.has("error"), "%s: %s" % [l, r.get("error", "")])
		if r.has("map"):
			check(lock.maps.get(r.map.name, "") == digest(r.map), "%s is another map than recorded: a changed generator needs a new VERSION" % r.map.name)
			check(MapGen.known.is_empty() or not MapGen.known.has(r.map.name), "making a map does not make it known")
	print("  slowest: %d ms" % slow)
	var a := made([2, false, "small", "oldtown", 1])
	var b := made([2, false, "small", "oldtown", 2])
	check(a.map.tiles != b.map.tiles, "another seed is another map")
	var turned := []
	for row in a.map.tiles:
		turned.push_front(String(row).reverse())
	check(a.map.tiles != turned, "no side is the other one turned round")


func test_wishes() -> void:
	section("asking for a map")
	for w in ["new", "new-large", "new-canals-5531", "gen1-2-medium-canals-5531"]:
		check(MapGen.asks(w), "%s asks for a made map" % w)
	for w in ["district_two", "pool", "newtown", "generator", "res://data/maps/gen.json", ""]:
		check(not MapGen.asks(w), "%s does not" % w)
	var a := MapGen.grant("new-small-canals", 1234, 2, false)
	var b := MapGen.grant("gen%d-2-small-canals-1234" % MapGen.VERSION, 99, 2, false)
	check(a.map.name == b.map.name and digest(a.map) == digest(b.map), "the match's seed and the full name give the same map")
	check(MapGen.grant("gen999-2-small-canals-1", 1, 2, false).has("error"), "a map of another version of the generator is refused, not replaced")
	check(MapGen.grant("gen%d-4-small-canals-1" % MapGen.VERSION, 1, 2, false).has("error"), "a map for four is refused in a match of two")
	check(MapGen.grant("new-tiny", 1, 2, false).has("error"), "an unknown word is refused")
	var s := SimScript.new({"ruleset": "v2", "seed": 1, "map": "new-tiny", "players": [{}, {}]})
	check(s.setup_error.contains("tiny"), "and the match says so: " + s.setup_error)
	# a kind without even places is neither drawn nor made after a hundred tries: it is refused at once, with the others named
	for n in [[2, false], [3, false], [4, false], [4, true]]:
		for sz in MapGen.SIZES:
			var fit := MapGen.kinds(n[0], n[1], sz)
			check(fit.size() >= (1 if n[1] and sz == "small" else 3), "%s %s: there are kinds to choose from: %s" % [n, sz, fit])
			var strays := range(400).filter(func(sd): return not MapGen.recipe("new-" + sz, sd, n[0], n[1]).character in fit)
			check(strays.is_empty(), "%s %s: a seed draws only from these, not %s" % [n, sz, strays])
	var no := MapGen.grant("new-canals", 5, 4, false)
	check(str(no.get("error", "")).contains("avenue"), "canals for four alone are refused, and the message says what there is: " + str(no.get("error", "")))


func players(n: int, teams: bool = false) -> Array:
	var out := []
	for i in n:
		out.append({"faction": "hackers"})
		if teams:
			out[i]["team"] = "ab"[i / 2]
	return out


func test_match() -> void:
	section("in a match")
	var cfg := {"ruleset": "v2", "seed": 31, "map": "new-small", "players": players(2)}
	var s := SimScript.new(cfg)
	check(cfg.map is Dictionary and cfg.map.gen.seed == 31, "the config then holds the map itself, for the records")
	var again := SimScript.new({"ruleset": "v2", "seed": 31, "map": JSON.parse_string(JSON.stringify(cfg.map)), "players": players(2)})
	for t in 400:
		s.step()
		again.step()
	check(s.state_hash() == again.state_hash(), "played from its record, the match is the same")
	for n in [[3, false], [4, false], [4, true]]:
		var m := SimScript.new({"ruleset": "v2", "seed": 5, "map": "new", "players": players(n[0], n[1])})
		check(m.setup_error == "" and m.players.size() == n[0] and bool(m._map_data.gen.teams) == n[1], "%d seats%s" % [n[0], " in teams" if n[1] else ""])


## The numbers say how long a walk is; a worker and a tank are sent to see.
func test_walks() -> void:
	section("walks take as long as the numbers say")
	var r := made([2, false, "medium", "canals", 5531])
	var s := SimScript.new({"ruleset": "v2", "seed": 1, "map": r.map, "players": players(2), "rules": {"damage_jitter_pct": 0}})
	var worst := 0.0
	for p in 2:
		for k in [1, 2, 3]:        # the seat's natural and its two thirds: site k * seats + seat
			var site: Dictionary = r.map.sites[k * 2 + p]
			var said: float = (r.report.numbers[p].natural if k == 1 else r.report.numbers[p].thirds[k - 2]) / 10.0
			for type in ["infantry", "tank"]:
				var id: int = s.debug_spawn(p, type, r.map.starts[p].x, r.map.starts[p].y + (3 if r.map.starts[p].y < r.map.height / 2 else -3))
				var u = s.debug_ent(id)
				s.submit(p, {"tool": "move", "units": [id], "x": site.x + 1.5, "y": site.y + 1.5})
				var t0: int = s.tick
				while s.tick - t0 < 4000 and (absi(u.x - site.x * 1000 - 1500) > 2500 or absi(u.y - site.y * 1000 - 1500) > 2500):
					s.step()
				var took: float = (s.tick - t0) * u.speed / 1000.0
				worst = maxf(worst, absf(took - said))
				check(absf(took - said) < 7.0, "%s of start %d to its %s: %.1f tiles walked, the numbers say %.1f" % [type, p, site.kind, took, said])
	print("  furthest off: %.1f tiles" % worst)


func test_equal_homes() -> void:
	section("every home earns the same")
	for l in [[2, false, "medium", "common", 999999999], [4, false, "medium", "avenue", 4], [3, false, "medium", "square", 3]]:
		var r := made(l)
		var s := SimScript.new({"ruleset": "v2", "seed": 1, "map": r.map, "players": players(l[0]), "rules": {"damage_jitter_pct": 0}})
		for p in l[0]:
			var o: Dictionary = s.observe(p)
			var nodes: Array = o.visible_resources
			nodes.sort_custom(func(a, b): return a.id < b.id)
			for i in o.own.units.size():
				s.submit(p, {"tool": "gather", "units": [o.own.units[i].id], "node": nodes[i % nodes.size()].id})
		for t in 2400:
			s.step()
		var got: Array = s.players.map(func(q): return q.resources_gathered)
		check(got.min() * 100 >= got.max() * 96, "%s: brass after two minutes %s" % [r.map.name, got])


func test_fog() -> void:
	section("streets are known, brass is not")
	var s := SimScript.new({"ruleset": "v2", "seed": 5531, "map": "new-medium-canals", "players": players(2)})
	var o: Dictionary = s.observe(0)
	check(o.map.has("new"), "the observation has the ground")
	var opened: int = s.pf.expansions_total
	s.observe(0)
	check(s.pf.expansions_total == opened, "which is worked out once, not for every look")
	var g: Dictionary = o.map.new
	check(g.plan.size() * g.cell >= s.H and String(g.plan[0]).length() * g.cell >= s.W, "the plan covers the map")
	check(g.gates.size() == 2 and g.base in ["walled", "moat"] and g.ways.size() == 1 and g.ways[0].tiles > 40, "gates %s, ways %s" % [g.gates, g.ways])
	check(o.available.expansions.all(func(e): return e.kind == "home"), "no brass field beyond home is listed before somebody saw it")
	check(not g.unseen.is_empty(), "it names ground to look at")
	var plain: Dictionary = SimScript.new({"ruleset": "v2", "seed": 1, "players": players(2)}).observe(0)
	check(not plain.map.has("new"), "the hand-made maps are told as before")


func test_water() -> void:
	section("water")
	var rows := []
	for y in 32:
		rows.append(".".repeat(15) + "==" + ".".repeat(15))
	rows[30] = ".".repeat(32)
	rows[31] = ".".repeat(32)
	rows[29] = ".".repeat(32)
	var m := {"name": "w", "width": 32, "height": 32, "starts": [{"x": 6, "y": 6}, {"x": 26, "y": 6}], "tiles": rows, "resources": [], "masts": [], "sites": [], "ruleset": "v2"}
	var s := SimScript.new({"ruleset": "v2", "seed": 1, "map": m, "players": [{"faction": "suits"}, {"faction": "suits"}]})
	var foot: int = s.debug_spawn(0, "infantry", 12, 16)
	var air: int = s.debug_spawn(0, "drone", 12, 18)
	s.submit(0, {"tool": "move", "units": [foot], "x": 19, "y": 16})
	s.submit(0, {"tool": "move", "units": [air], "x": 19, "y": 18})
	var wet := false
	for t in 60:
		s.step()
		wet = wet or s.block[(s.debug_ent(foot).y / 1000) * 32 + s.debug_ent(foot).x / 1000] != 0
	check(s.debug_ent(air).x > 18000, "a drone flies over it")
	check(not wet and s.debug_ent(foot).x < 17000, "infantry goes round")
