extends SceneTree
## Seats and teams self-test (docs/seats.md): two to four seats, allies, who is out, places, equal sides. Run:
##   godot --headless --path game -s res://sim/selftest_seats.gd
## Exit code 0 = all checks passed.

const SimScript := preload("res://sim/sim.gd")
const Clone := preload("res://runner/state_clone.gd")
const FAIR_MAPS := {"turbine": 4, "both_banks": 4, "roundhouse": 2, "tripod": 3}

var fails := 0
var checks := 0


func _init() -> void:
	var t0 := Time.get_ticks_msec()
	test_setup()
	test_frames()
	test_equal_sides()
	test_allies()
	test_shared_sight()
	test_seat_out()
	test_team_endings()
	test_ending_by_health()
	test_surrender()
	test_masts()
	test_elimination()
	test_observation()
	test_determinism()
	print("")
	print("SELFTEST_SEATS %s: %d checks, %d failed (%.1fs)" % ["PASS" if fails == 0 and checks > 0 else "FAIL", checks, fails, (Time.get_ticks_msec() - t0) / 1000.0])
	quit(0 if fails == 0 and checks > 0 else 1)


func check(cond: bool, what: String) -> void:
	checks += 1
	if not cond:
		fails += 1
		print("  FAIL: ", what)


func eq(got: Variant, want: Variant, what: String) -> void:
	check(got == want, "%s: got %s, want %s" % [what, str(got), str(want)])


func section(name: String) -> void:
	print("[%s]" % name)


# ------------------------------------------------------------------ helpers

func seats(n: int, map: Variant = "", teams: Array = [], factions: Array = [], rules: Dictionary = {"damage_jitter_pct": 0}, seed: int = 1, starts: Array = []) -> SimScript:
	var pl := []
	for i in n:
		var p := {"faction": factions[i] if i < factions.size() else ("hackers" if i % 2 == 0 else "suits")}
		if i < teams.size() and str(teams[i]) != "":
			p["team"] = teams[i]
		if i < starts.size():
			p["start"] = starts[i]
		pl.append(p)
	var cfg := {"ruleset": "v2", "seed": seed, "players": pl, "rules": rules}
	if not (map is String and map == ""):
		cfg["map"] = map
	return SimScript.new(cfg)


func run(s: SimScript, n: int) -> void:
	for i in n:
		s.step()


func hq(s: SimScript, p: int) -> int:
	for e in s._order:
		if e.alive and e.owner == p and e.type == "hq":
			return e.id
	return -1


func raze(s: SimScript, p: int) -> void:
	s._damage(s.debug_ent(hq(s, p)), 1000000, -1, -1)


func own(s: SimScript, p: int) -> int:
	return s._order.filter(func(e): return e.alive and e.owner == p).size()


func events(s: SimScript, type: String) -> Array:
	return s.events_since(0).filter(func(e): return e.type == type)


# ------------------------------------------------------------------ tests

func test_setup() -> void:
	section("setup: how many, on which map, who with whom")
	for n in [2, 3, 4]:
		var s := seats(n)
		eq([s.players.size(), s.setup_error, s.multi], [n, "", n > 2], "%d seats" % n)
	eq(seats(3).map_name, "tripod", "three seats get a map with three starts")
	eq(seats(4).map_name, "turbine", "four seats get one with four")
	eq(seats(4, "", ["a", "a", "b", "b"]).map_name, "both_banks", "two against two gets the one with two banks")
	eq([0, 1].map(func(sd): return seats(4, "pool", [], [], {}, sd).map_name), ["turbine", "both_banks"], "pool draws from the maps for four")
	eq(seats(2, "pool", [], [], {}, 1).map_name, "canal_cross", "two seats keep their pool")
	check(seats(4, "district_two").setup_error.contains("2 starts"), "four seats do not fit on a map for two")
	check(seats(4, "", ["x", "x", "x", "x"]).setup_error != "", "everybody on one team is refused")
	var t := seats(4, "", ["red", "blue", "red", "blue"])
	eq(range(4).map(func(p): return t.team_of(p)), [0, 1, 0, 1], "a team is named by its lowest seat")
	check(t.is_foe(0, 1) and not t.is_foe(0, 2) and not t.is_foe(0, 0) and not t.is_foe(0, -1), "who is a foe")
	eq([[t.players[0].start_x, t.players[0].start_y], [t.players[2].start_x, t.players[2].start_y]], [[12, 12], [12, 72]], "partners share a bank whatever their seat numbers")
	var own_start := SimScript.new({"ruleset": "v2", "map": "turbine", "players": [{"start": 2}, {"start": 0}, {"start": 3}, {"start": 1}]})
	eq([own_start.players[0].start_x, own_start.players[1].start_x], [84, 12], "a config may say who starts where")
	var v1 := SimScript.new({"players": [{}, {}, {}]})
	eq([v1.players.size(), v1.multi], [2, false], "v1 always has two seats")
	var plain := SimScript.new({"ruleset": "v2", "players": [{"team": "a"}, {"team": "b"}]})
	eq(plain.multi, false, "two seats on two teams are an ordinary match")


func test_frames() -> void:
	section("frames: every start sees the map as start 0 does")
	for name in FAIR_MAPS:
		var s := seats(FAIR_MAPS[name], name)
		var bad := 0
		for p in s.players.size():
			for idx in s.W * s.H:
				if s._abs_idx(p, s._midx(p, idx)) != idx:
					bad += 1
		eq(bad, 0, "%s: a tile's index in a frame leads back to the tile" % name)
		if name == "tripod":
			continue   # its three corners are moved as well as turned, and the ground between them is laid by hand
		var ents0: Array = s._order.filter(func(e): return e.kind == s.K_BUILDING)
		for p in s.players.size():
			var a := s._rel_corner(s._frame[0], ents0[0].tx, ents0[0].ty, 4, 4)
			eq(s._rel_corner(s._frame[p], ents0[p].tx, ents0[p].ty, 4, 4), a, "%s: seat %d's headquarters stands where seat 0's does" % [name, p])


## The same orders from every seat, each in its own frame, must earn the same and see the same.
func test_equal_sides() -> void:
	section("equal sides: the same orders bring the same result in every seat")
	for case in [["turbine", []], ["both_banks", []], ["roundhouse", []], ["turbine", [2, 0, 3, 1]]]:
		var name: String = case[0]
		var n: int = FAIR_MAPS[name]
		var s := seats(n, name, [], ["suits", "suits", "suits", "suits"], {"damage_jitter_pct": 0}, 1, case[1])
		for p in n:
			var o := s.observe(p)
			var here := Vector2(o.own.hq.x, o.own.hq.y)
			var nodes: Array = o.visible_resources
			# nearest first; ties in the seat's own frame
			nodes.sort_custom(func(a, b):
				var da := snappedf(here.distance_to(Vector2(a.x, a.y)), 0.01)
				var db := snappedf(here.distance_to(Vector2(b.x, b.y)), 0.01)
				return da < db or (da == db and s._midx(p, int(a.y) * s.W + int(a.x)) < s._midx(p, int(b.y) * s.W + int(b.x))))
			var ws: Array = o.own.units.map(func(u): return u.id)
			for i in ws.size():
				s.submit(p, {"tool": "gather", "units": [ws[i]], "node": nodes[i].id})
			s.submit(p, {"tool": "train", "building": o.own.hq.id, "unit": "worker", "count": 3})
		var spots := range(n).map(func(p): return s.observe(p).available.build_spots["3x3"].map(func(t): return s._rel_corner(s._frame[p], t[0], t[1], 3, 3)))
		for p in range(1, n):
			eq(spots[p], spots[0], "%s: seat %d is offered the image of seat 0's building spots" % [name, p])
		run(s, 1500)
		var got := range(n).map(func(p): return s.stats()[p].resources_gathered)
		check(got[0] > 200, "%s: brass is mined (%s)" % [name, str(got)])
		for p in range(1, n):
			eq(got[p], got[0], "%s: seat %d mined as much as seat 0 in 75 seconds" % [name, p])


func test_allies() -> void:
	section("allies: nobody can hurt a partner")
	var s := seats(4, "both_banks", ["a", "a", "b", "b"], ["hackers", "hackers", "suits", "suits"])
	var inf := s.debug_spawn(0, "infantry", 40, 10)
	var tank := s.debug_spawn(0, "tank", 40, 12)
	var friend := s.debug_spawn(1, "infantry", 42, 10)
	var friend_worker := s.debug_spawn(1, "worker", 42, 12)
	eq(s.submit(0, {"tool": "attack", "units": [inf], "target": friend}).get("error"), "bad_args", "an ally is no target")
	eq(s.submit(0, {"tool": "use_ability", "unit": inf, "ability": "hijack", "target": friend_worker}).get("error"), "bad_args", "an ally's worker cannot be hijacked")
	eq(s.submit(0, {"tool": "move", "units": [friend], "x": 5, "y": 5}).get("error"), "not_owner", "an ally's units take no orders from you")
	run(s, 100)
	eq([s.debug_ent(friend).hp, s.debug_ent(friend_worker).hp], [50, 40], "partners side by side do not fire at each other")
	var moved := s.debug_spawn(1, "worker", 41, 11)
	var pr: Object = s.Proj.new()   # fired at a worker that an ally has taken over since
	pr.owner = 0
	pr.src = tank
	pr.target = moved
	pr.dmg = 500
	pr.wpn = "cannon"
	s._impact(pr)
	eq([s.debug_ent(moved).hp, s.stats()[0].kills], [40, 0], "a shot on its way does no harm to a worker an ally took over")
	var foe := s.debug_spawn(2, "infantry", 43, 11)
	s.submit(0, {"tool": "attack", "units": [tank], "target": foe})
	run(s, 300)
	check(not s.ents.has(foe) or s.debug_ent(foe).hp < 105, "an enemy is fired at")
	eq(s.debug_ent(friend_worker) != null and s.debug_ent(friend_worker).hp == 40, true, "the splash of a partner's shell spares you")
	eq([s.stats()[0].kills + s.stats()[1].kills, s.stats()[2].kills], [s.stats()[2].units_lost, s.stats()[0].units_lost + s.stats()[1].units_lost], "every loss is the other side's doing")


func test_shared_sight() -> void:
	section("sight: partners share it, enemies do not")
	var s := seats(4, "both_banks", ["a", "a", "b", "b"])
	var scout := s.debug_spawn(1, "infantry", 90, 20)     # seat 1's scout beside seat 2's base
	run(s, 11)
	check(s.is_visible_to(0, hq(s, 2)), "seat 0 sees what its ally's scout sees")
	eq(s.players[0].visible, s.players[1].visible, "the same tiles are lit")
	check(s.observe(0).known_enemy_buildings.any(func(b): return b.type == "hq" and b.owner == 2), "and remembers whose building it saw")
	check(not s.is_visible_to(2, hq(s, 0)), "the enemy does not see seat 0's base")
	check(s.is_visible_to(3, scout), "the enemy's partner sees the scout beside the base")
	var tank := s.debug_spawn(0, "siege", 84, 20)
	eq(s.submit(0, {"tool": "attack", "units": [tank], "target": hq(s, 2)}).get("ok"), true, "what an ally sees can be fired at")
	var ffa := seats(4, "both_banks")
	ffa.debug_spawn(1, "infantry", 90, 20)
	run(ffa, 11)
	check(not ffa.is_visible_to(0, hq(ffa, 2)), "without a team nothing is shared")


func test_seat_out() -> void:
	section("out: a seat whose headquarters falls leaves the map, the others play on")
	var s := seats(4)
	s.debug_spawn(1, "infantry", 40, 40)
	var barracks := s.debug_spawn(1, "barracks", 60, 20)
	run(s, 5)
	var b := s.debug_ent(barracks)
	raze(s, 1)
	s.step()
	eq([s.winner(), s.out_since(1), own(s, 1)], [-1, 5, 0], "the match goes on without seat 1")
	check(not s.is_blocked(b.tx, b.ty), "its buildings no longer stand in the way")
	eq(s.stats()[1].units_lost, 0, "what leaves the map does not count as lost")
	eq([events(s, "seat_out").size(), events(s, "seat_out")[0].owner], [1, 1], "it is announced")
	eq(s.submit(1, {"tool": "stop", "units": [1]}).get("error"), "dead", "it gives no more orders")
	eq(s.places(), [], "no places while the match runs")
	run(s, 10)
	raze(s, 3)
	run(s, 10)
	raze(s, 0)
	s.step()
	eq([s.winner(), s.winners(), s.win_reason()], [2, [2], "hq"], "the last one standing wins")
	eq(s.places(), [2, 4, 1, 3], "places go by who held out longest")
	var both := seats(3)
	run(both, 3)
	raze(both, 0)
	raze(both, 1)
	both.step()
	eq([both.winner(), both.places()], [2, [2, 2, 1]], "two who fall together share a place")
	var all := seats(3)
	for p in 3:
		raze(all, p)
	all.step()
	eq([all.winner(), all.winners(), all.places()], [3, [], [1, 1, 1]], "all at once is a draw: the number of seats")
	var two := SimScript.new({"ruleset": "v2", "players": [{}, {}]})
	raze(two, 0)
	raze(two, 1)
	two.step()
	eq([two.winner(), two.win_reason()], [2, "hq"], "a draw between two is still 2")


func test_team_endings() -> void:
	section("teams: they win and lose together")
	var s := seats(4, "", ["a", "a", "b", "b"])
	raze(s, 0)
	run(s, 20)
	eq([s.winner(), s.out_since(0)], [-1, 0], "one partner is out, the other plays on")
	check(s.players[0].visible == s.players[1].visible, "whoever is out still sees what the partner sees")
	raze(s, 2)
	run(s, 5)
	raze(s, 3)
	s.step()
	eq([s.winner(), s.winners(), s.places()], [0, [0, 1], [1, 1, 3, 3]], "the fallen partner wins with the team")
	var odd := seats(4, "turbine", ["a", "a", "", ""])
	raze(odd, 2)
	run(odd, 5)
	raze(odd, 3)
	odd.step()
	eq([odd.winners(), odd.places()], [[0, 1], [1, 1, 4, 3]], "a team against two who are alone")


func test_ending_by_health() -> void:
	section("time runs out: the healthier side wins")
	var mk := func(teams: Array, hurt: Dictionary) -> SimScript:
		var pl := range(4).map(func(i): return {"faction": "suits", "team": teams[i]} if not teams.is_empty() else {"faction": "suits"})
		var s := SimScript.new({"ruleset": "v2", "max_ticks": 5, "players": pl})
		for p in hurt:
			s.debug_ent(hq(s, p)).hp -= hurt[p]
		run(s, 5)
		return s
	var s: SimScript = mk.call([], {0: 500, 1: 100, 2: 900, 3: 100})
	eq([s.winner(), s.places()], [4, [3, 1, 4, 1]], "two equal at the top draw")
	s = mk.call([], {0: 500, 1: 100, 2: 900})
	eq([s.winner(), s.win_reason(), s.places()], [3, "tick_cap", [3, 2, 4, 1]], "places go by health")
	s = mk.call(["a", "b", "a", "b"], {0: 1000, 1: 400, 3: 400})
	eq([s.winner(), s.places()], [1, [3, 1, 3, 1]], "a team counts as the mean of its headquarters")


func test_surrender() -> void:
	section("surrender")
	var s := seats(4)
	eq(s.submit(2, {"tool": "surrender"}).get("ok"), true, "a seat may give up")
	s.submit(2, {"tool": "train", "building": hq(s, 2), "unit": "worker"})
	s.step()
	eq([s.winner(), s.out_since(2), own(s, 2)], [-1, 0, 0], "it is out and the rest play on")
	var two := SimScript.new({"ruleset": "v2", "players": [{}, {}]})
	two.submit(0, {"tool": "surrender"})
	two.step()
	eq([two.winner(), two.win_reason()], [1, "surrender"], "in a match of two the other one wins")
	eq(two.action_log().map(func(a): return a.cmd.tool), ["surrender"], "it is in the log, so a replay ends the same way")
	eq(SimScript.new({}).submit(0, {"tool": "surrender"}).get("error"), "bad_tool", "v1 has no such order")


func test_masts() -> void:
	section("masts: held by a seat, counted by the team")
	var rules := {"damage_jitter_pct": 0, "mast": {"capture_ticks": 20, "victory_ticks": 200}}
	var s := seats(4, "both_banks", ["a", "a", "b", "b"], [], rules)
	for i in s.masts.size():
		if i < 5:
			var m = s.masts[i]
			s.debug_spawn(i % 2, "infantry", m.tx + 1.5, m.ty + 0.5)
	run(s, 40)
	eq(range(4).map(func(p): return s._masts_owned()[p]), [5, 5, 0, 0], "a team's masts count together")
	check(s.stats()[0].mast_income >= 0 and s.masts[0].owner == 0 and s.masts[1].owner == 1, "each pays the seat that took it")
	run(s, 220)
	eq([s.winners(), s.win_reason()], [[0, 1], "mast"], "the team holds most of them long enough and wins")
	var c := seats(4, "both_banks", ["a", "a", "b", "b"], [], rules)
	var m0 = c.masts[0]
	c.debug_spawn(0, "infantry", m0.tx + 1.5, m0.ty + 0.5)
	c.debug_spawn(1, "infantry", m0.tx - 0.5, m0.ty + 0.5)
	c.debug_spawn(1, "infantry", m0.tx - 0.5, m0.ty - 0.5)
	c.step()
	eq([m0.contested, m0.capturer], [false, 1], "partners do not contest a mast; the one with more units there takes it")
	run(c, 20)
	eq(m0.owner, 1, "and it becomes theirs")
	c.submit(1, {"tool": "surrender"})
	run(c, 2)
	eq(m0.owner, -1, "a seat that leaves gives its masts back")


func test_elimination() -> void:
	section("elimination")
	var wipe := func(s: SimScript, p: int) -> void:
		for e in s._order:
			if e.owner == p and e.kind == s.K_UNIT:
				s._damage(e, 100000, -1, -1)
		s.debug_set_brass(p, 0)
	var s := seats(3)
	wipe.call(s, 1)
	run(s, 101)
	eq([s.winner(), s.out_since(1) >= 0, s.out_since(0)], [-1, true, -1], "whoever can never act again is out")
	var t := seats(4, "", ["a", "a", "b", "b"])
	wipe.call(t, 2)
	run(t, 101)
	eq(t.out_since(2), -1, "but not while a partner can still act")
	wipe.call(t, 3)
	run(t, 100)
	eq([t.winners(), t.win_reason()], [[0, 1], "elimination"], "a side that cannot act has lost")


func test_observation() -> void:
	section("observation")
	var two := SimScript.new({"ruleset": "v2", "players": [{}, {}]}).observe(0)
	check(not two.has("seats") and not two.has("allies"), "a match of two is described as before")
	var s := seats(4, "", ["a", "a", "b", "b"])
	var army := s.debug_spawn(1, "infantry", 40, 60)
	s.submit(1, {"tool": "attack_move", "units": [army], "x": 80, "y": 60})
	run(s, 2)
	var o := s.observe(0)
	eq(o.seats.map(func(x): return [x.seat, x.side, x.team, x["in"]]), [[0, "you", 0, true], [1, "ally", 0, true], [2, "enemy", 2, true], [3, "enemy", 2, true]], "who sits where")
	eq(o.map.enemy_start, [96, 12], "enemy_start is the nearest enemy's")
	eq([o.allies.size(), o.allies[0].seat, o.allies[0].army, o.allies[0].attacking], [1, 1, {"infantry": 1}, [80.0, 60.0]], "how the ally stands and where it goes")
	check(o.visible_enemies.is_empty(), "an ally's units are not among the enemies")
	eq(s.observe(2).allies[0].seat, 3, "seen from the other side")
	var plain: Dictionary = JSON.parse_string(JSON.stringify(o))
	check(plain.seats.size() == 4 and plain.allies[0].army.infantry == 1, "it is plain JSON")
	var ghost: Array = s.view(0).entities.filter(func(e): return e.get("ghost", false))
	check(ghost.all(func(e): return e.owner in [2, 3]), "a remembered building names its owner")


func _play(cfg: Dictionary, ticks: int) -> SimScript:
	var s := SimScript.new(cfg)
	var r := RandomNumberGenerator.new()
	r.seed = 7
	for t in ticks:
		if t % 40 == 0 and s.winner() == -1:
			for p in s.players.size():
				if s.out_since(p) >= 0:
					continue
				var o := s.observe(p)
				if o.own.hq == null:
					continue
				s.submit(p, {"tool": "train", "building": o.own.hq.id, "unit": "worker"})
				var us: Array = o.own.units.map(func(u): return u.id)
				if not us.is_empty():
					s.submit(p, {"tool": "attack_move" if r.randi() % 2 == 0 else "move", "units": us, "x": r.randi_range(2, s.W - 3), "y": r.randi_range(2, s.H - 3)})
			if t == 800:
				s.submit(1, {"tool": "surrender"})
		s.step()
	return s


func test_determinism() -> void:
	section("determinism, replay and copies with four seats")
	var cfg := {"ruleset": "v2", "seed": 5, "players": [{"faction": "hackers", "team": "a"}, {"faction": "suits", "team": "b"}, {"faction": "suits", "team": "a"}, {"faction": "hackers", "team": "b"}]}
	var a := _play(cfg, 1200)
	var b := _play(cfg, 1200)
	eq(a.state_hash(), b.state_hash(), "the same orders give the same state")
	eq(a.out_since(1), 800, "a seat left on the way")
	var log: Array = JSON.parse_string(JSON.stringify(a.action_log()))
	eq(SimScript.replay_hash(JSON.parse_string(JSON.stringify(cfg)), log, 1200), a.state_hash(), "a replay of the log ends the same, also through JSON")
	var c = Clone.copy(a, {})
	eq(c.state_hash(), a.state_hash(), "a copy is the same match")
	run(a, 200)
	run(c, 200)
	eq(c.state_hash(), a.state_hash(), "and goes on the same")
	cfg["seed"] = 6
	check(_play(cfg, 1200).state_hash() != b.state_hash(), "another seed is another match")
