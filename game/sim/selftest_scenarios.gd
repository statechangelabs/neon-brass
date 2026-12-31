extends SceneTree
## Microscenario self-test (docs/scenarios.md, #58). Run:
##   godot --headless --path game -s res://sim/selftest_scenarios.gd
## Exit code 0 = all checks passed. Covers loading and validation, every goal and fail condition (win, lose and
## timeout endings), scores, determinism and replay, the observation block, that a config without "scenario"
## is untouched, and that each shipped scenario can be won by a reference tactic while doing nothing does not.

const SimScript := preload("res://sim/sim.gd")
const Scn := preload("res://sim/scenario.gd")
const Bot := preload("res://ai/scenario_bot.gd")

const SHIPPED := ["focus_fire", "hold_the_choke", "mining_under_raid", "retreat_wounded"]

var fails := 0
var checks := 0


func _init() -> void:
	var t0 := Time.get_ticks_msec()
	test_shipped_load()
	test_validation()
	test_configs()
	test_destroy_win()
	test_lose_all()
	test_timeout()
	test_survive()
	test_hold()
	test_gather()
	test_protect()
	test_enemy_in_zone()
	test_lose_all_types()
	test_no_elimination()
	test_observation()
	test_v2_scenario()
	test_full_match_untouched()
	test_determinism_and_replay()
	test_shipped_solvable()
	test_first_shift()
	test_last_ferry()
	test_nights_three_to_five()
	print("")
	print("SELFTEST_SCENARIOS %s: %d checks, %d failed (%.1fs)" % ["PASS" if fails == 0 and checks > 0 else "FAIL", checks, fails, (Time.get_ticks_msec() - t0) / 1000.0])
	quit(0 if fails == 0 and checks > 0 else 1)


func check(cond: bool, what: String) -> void:
	checks += 1
	if not cond:
		fails += 1
		print("  FAIL: ", what)


func in_zone_milli(x: int, y: int, z: Dictionary) -> bool:
	var dx := x - int(roundf(float(z.x) * SimScript.MT))
	var dy := y - int(roundf(float(z.y) * SimScript.MT))
	var r := int(roundf(float(z.r) * SimScript.MT))
	return dx * dx + dy * dy <= r * r


func section(name: String) -> void:
	print("[%s]" % name)


# ------------------------------------------------------------------ helpers

## An open w x h inline map (no walls).
static func open_map(w: int = 16, h: int = 10, resources: Array = []) -> Dictionary:
	var rows: Array = []
	for y in h:
		rows.append(".".repeat(w))
	return {"width": w, "height": h, "tiles": rows, "resources": resources}


## A minimal valid spec: hackers vs hackers on an open 16x10 map.
static func spec_with(units0: Array, units1: Array, goal: Dictionary = {"type": "destroy"}, fail: Variant = null,
		limit: int = 400, zones: Dictionary = {}) -> Dictionary:
	var s := {"name": "t", "map": open_map(), "tick_limit": limit, "zones": zones, "goal": goal,
		"sides": [{"faction": "hackers", "units": units0}, {"faction": "hackers", "units": units1}]}
	if fail != null:
		s["fail"] = fail
	return s


static func u(type: String, x: float, y: float, extra: Dictionary = {}) -> Dictionary:
	var d := {"type": type, "x": x, "y": y}
	d.merge(extra, true)
	return d


## A sim for `spec` (dict or name), stepped with no commands until it ends or `cap` ticks.
func run_spec(spec: Variant, seed: int = 1, cap: int = 100000) -> SimScript:
	var s := SimScript.new({"seed": seed, "scenario": spec})
	check(s.scenario_error == "", "scenario loads: %s" % s.scenario_error)
	while s.winner() == -1 and s.tick < cap:
		s.step()
	return s


func ids_of(s: SimScript, p: int, type: String) -> Array:
	var out: Array = []
	for u in s.observe(p).own.units:
		if type == "" or u.type == type:
			out.append(int(u.id))
	return out


## Score a win must have, from the run's own numbers (DEFAULT_SCORE weights for the goal type).
static func win_score(r, spec_score: Dictionary) -> int:
	return clampi(int(spec_score.win) + int(spec_score.speed) * maxi(0, r.limit - r.end_tick) / maxi(1, r.limit)
		+ int(spec_score.preserve) * r.preserve_pm / 1000, 0, 100)


# ------------------------------------------------------------------ loading

func test_shipped_load() -> void:
	section("shipped scenarios load")
	var names := Scn.list_names()
	for n in SHIPPED:
		check(names.has(n), "list_names has %s (%s)" % [n, str(names)])
		var ld := Scn.load_spec(n)
		check(ld.error == "", "%s validates: %s" % [n, ld.error])
		var sp: Dictionary = ld.spec
		check(sp.name == n and sp.title != "" and sp.skill != "" and sp.brief != "", "%s has name, title, skill and brief" % n)
		check(int(sp.tick_limit) >= 20 and Scn.GOALS.has(str(sp.goal.type)), "%s has a tick limit and a known goal" % n)
		check(not sp.opponent.script.is_empty(), "%s has an opponent timeline" % n)
		var s := SimScript.new({"seed": 1, "scenario": n})
		check(s.scenario_error == "" and s.max_ticks == int(sp.tick_limit), "%s starts a sim with max_ticks = tick_limit" % n)
		check(String(s.config.map.name) == "scenario:" + n, "%s inline map is named scenario:<name>" % n)
	check(Scn.path_of("focus_fire") == "res://data/scenarios/focus_fire.json", "a bare name lives in data/scenarios")
	check(Scn.path_of("res://x/y.json") == "res://x/y.json", "a res:// path is used as is")
	check(Scn.load_spec("res://data/scenarios/focus_fire.json").error == "", "a scenario loads by path")
	check(Scn.load_spec("no_such_drill").error.contains("not found"), "a missing scenario is an error")
	check(Scn.load_spec(42).error != "", "a number is not a scenario")
	var s2 := SimScript.new({"seed": 1, "scenario": "no_such_drill"})
	check(s2.scenario_error.contains("not found"), "Sim reports scenario_error for a missing scenario")
	# defaults
	var n := Scn.normalize({"name": "x", "goal": {"type": "survive"}})
	check(n.format == 1 and n.ruleset == "v1" and n.tick_limit == 1200, "defaults: format 1, ruleset v1, 1200 ticks")
	check(n.fail == [{"type": "lose_all"}], "default fail is lose_all")
	check(n.score == Scn.DEFAULT_SCORE.survive, "default score weights follow the goal type")
	check(n.opponent.script == [], "default opponent script is empty")
	var n2 := Scn.normalize({"fail": {"type": "protect", "tags": ["a"]}, "score": {"win": 50}, "tick_limit": 300.0})
	check(n2.fail is Array and n2.fail.size() == 1, "a single fail object becomes a list")
	check(n2.score.win == 50 and n2.score.speed == 20, "score overrides merge into the defaults")
	check(typeof(n2.tick_limit) == TYPE_INT, "integral JSON floats become ints")


func test_validation() -> void:
	section("validation")
	var ok := spec_with([u("infantry", 2.5, 2.5, {"tag": "a"})], [u("infantry", 12.5, 7.5, {"tag": "e"})])
	check(Scn.validate(Scn.normalize(ok)).is_empty(), "a minimal spec is valid")
	var cases := [
		[{"format": 2}, "format"],
		[{"ruleset": "v3"}, "ruleset"],
		[{"tick_limit": 5}, "tick_limit"],
		[{"map": null}, "map is required"],
		[{"map": "no_such_map"}, "not found"],
		[{"goal": {"type": "capture"}}, "goal.type"],
		[{"goal": {"type": "destroy", "tags": ["a"]}}, "belongs to side 0"],
		[{"goal": {"type": "destroy", "tags": ["zz"]}}, "unknown tag"],
		[{"goal": {"type": "hold", "zone": "nope", "ticks": 10}}, "goal hold needs zone"],
		[{"goal": {"type": "hold", "zone": "z", "ticks": 0}, "zones": {"z": {"x": 3, "y": 3, "r": 2}}}, "ticks >= 1"],
		[{"goal": {"type": "gather"}}, "brass >= 1"],
		[{"fail": [{"type": "protect", "tags": ["e"]}]}, "belongs to side 1"],
		[{"fail": [{"type": "enemy_in_zone", "zone": "nope"}]}, "enemy_in_zone needs zone"],
		[{"fail": [{"type": "explode"}]}, "fail entries need type"],
		[{"zones": {"z": {"x": 3, "y": 3}}}, "zone z needs"],
		[{"opponent": {"script": [{"tool": "attack_move"}]}}, "opponent.script entries"],
	]
	for c in cases:
		var sp: Dictionary = ok.duplicate(true)
		sp.merge(c[0], true)
		var e := Scn.validate(Scn.normalize(sp))
		check(" ".join(e).contains(c[1]), "%s -> error mentioning '%s' (got %s)" % [str(c[0]), c[1], str(e)])
	# sides and units
	var sp3: Dictionary = ok.duplicate(true)
	sp3.sides.append({"units": []})
	check(" ".join(Scn.validate(Scn.normalize(sp3))).contains("exactly 2 sides"), "three sides rejected")
	var bad_units := [
		[u("drone", 2.5, 2.5), "unit type"],
		[u("infantry", 22.5, 2.5), "outside the map"],
		[u("infantry", 2.5, 2.5, {"hp": 0}), "hp must be"],
		[u("infantry", 3.5, 3.5, {"tag": "e"}), "used twice"],
	]
	for c in bad_units:
		var sp4: Dictionary = ok.duplicate(true)
		sp4.sides[0].units.append(c[0])
		check(" ".join(Scn.validate(Scn.normalize(sp4))).contains(c[1]), "unit %s -> '%s'" % [str(c[0]), c[1]])
	var walled: Dictionary = ok.duplicate(true)
	walled.map.tiles[2] = "..#............."
	walled.sides[0].units[0].x = 2.5
	check(" ".join(Scn.validate(Scn.normalize(walled))).contains("blocked tile"), "a unit on a wall is rejected")
	var empty0: Dictionary = ok.duplicate(true)
	empty0.sides[0].units = []
	check(" ".join(Scn.validate(Scn.normalize(empty0))).contains("side 0 needs"), "side 0 must have something")
	var badf: Dictionary = ok.duplicate(true)
	badf.sides[1]["faction"] = "pirates"
	check(" ".join(Scn.validate(Scn.normalize(badf))).contains("faction"), "unknown faction rejected")
	var badb: Dictionary = ok.duplicate(true)
	badb.sides[0]["buildings"] = [{"type": "lab", "tx": 1, "ty": 1}]
	check(" ".join(Scn.validate(Scn.normalize(badb))).contains("building type"), "a v2 building in a v1 scenario is rejected")
	var ld := Scn.load_spec(walled)
	check(ld.error.begins_with("scenario t:"), "load_spec error names the scenario")


func test_configs() -> void:
	section("configs")
	var sp: Dictionary = Scn.load_spec("focus_fire").spec
	var c := Scn.match_config(sp, {"seed": 3, "map": "test_small", "ruleset": "v2",
		"players": [{"controller": {"type": "scripted"}}, {"controller": {"type": "llm"}}]})
	check(c.scenario == sp and not c.has("map") and not c.has("ruleset"), "match_config inlines the spec, drops map and ruleset")
	check(c.max_ticks == int(sp.tick_limit), "match_config sets max_ticks")
	check(c.players[0].controller == {"type": "scripted"}, "seat 0 keeps its controller")
	check(c.players[1].controller.type == "scenario" and c.players[1].controller.policy == "script", "seat 1 becomes the scenario opponent")
	check(c.players[1].controller.script == sp.opponent.script, "with the scenario's timeline")
	var c2 := Scn.match_config(sp, {"players": [{}, {"controller": {"type": "llm"}}]}, true)
	check(c2.players[1].controller == {"type": "llm"}, "keep_p1 keeps a chosen seat-1 controller")
	check(c2.players[0].controller == {"type": "scenario", "policy": "naive"}, "seat 0 defaults to the naive baseline")
	check(c2.players[0].faction == "hackers" and c2.players[1].faction == "suits", "factions come from the spec")
	var sc := Scn.sim_config(sp, {"seed": 1, "rules": {"tick_rate": 20}})
	check(sc.rules == {"tick_rate": 20}, "match rules pass through")
	check(sc.map is Dictionary and sc.max_ticks == int(sp.tick_limit), "sim_config sets the map and tick limit")
	var sp_op: Dictionary = sp.duplicate(true)
	sp_op.opponent["controller"] = {"type": "scripted", "level": "hard"}
	check(Scn.opponent_controller(sp_op) == {"type": "scripted", "level": "hard"}, "opponent.controller replaces the timeline")


# ------------------------------------------------------------------ endings

func test_destroy_win() -> void:
	section("destroy -> win")
	var sp := spec_with([u("tank", 4.5, 5.5), u("tank", 4.5, 4.0), u("tank", 4.5, 7.0)], [u("infantry", 7.5, 5.5, {"hp": 5})])
	var s := run_spec(sp)
	var r: Dictionary = s.scenario_result()
	check(r.result == "win" and s.winner() == 0, "three tanks destroy one weak infantry: win (%s)" % str(r))
	check(s.win_reason() == "scenario" and r.reason == "every target destroyed", "win_reason scenario, reason names the goal")
	check(r.ticks < 200 and r.ticks == s.tick, "the match ends the tick the goal is met (%d)" % r.ticks)
	check(r.score == win_score(s._scn, Scn.DEFAULT_SCORE.destroy) and r.score > 60 and r.score <= 100, "win score = win + speed + preserve (%d)" % r.score)
	check(r.progress == 100, "progress 100%")
	var n := s.events_since(0).filter(func(e): return e.get("type", "") == "scenario_end")
	check(n.size() == 1 and n[0].get("result", "") == "win", "one scenario_end event")


func test_lose_all() -> void:
	section("lose_all -> lose")
	var sp := spec_with([u("infantry", 4.5, 5.5, {"hp": 5})], [u("tank", 7.5, 5.5), u("tank", 7.5, 4.0), u("tank", 7.5, 7.0)])
	var s := run_spec(sp)
	var r: Dictionary = s.scenario_result()
	check(r.result == "lose" and s.winner() == 1, "a lone weak infantry dies: lose (%s)" % str(r))
	check(r.reason == "lost every unit", "reason: lost every unit")
	check(r.score >= 0 and r.score <= int(Scn.DEFAULT_SCORE.destroy.progress), "a loss scores at most the progress weight (%d)" % r.score)
	check(r.preserved == 0, "nothing preserved")


func test_timeout() -> void:
	section("tick limit -> timeout")
	var sp := spec_with([u("infantry", 1.5, 1.5)], [u("infantry", 14.5, 8.5)], {"type": "destroy"}, null, 60)
	var s := run_spec(sp)
	var r: Dictionary = s.scenario_result()
	check(r.result == "timeout" and s.winner() == 2, "nobody moves: timeout (%s)" % str(r))
	check(s.tick == 60 and r.ticks == 60, "it ends at the tick limit exactly (%d)" % s.tick)
	check(r.score == 0 and r.progress == 0, "no progress, score 0")
	check(s.win_reason() == "scenario", "win_reason scenario, not tick_cap")


func test_survive() -> void:
	section("survive -> win at the limit")
	var sp := spec_with([u("infantry", 1.5, 1.5)], [u("infantry", 14.5, 8.5)], {"type": "survive"}, null, 60)
	var s := run_spec(sp)
	var r: Dictionary = s.scenario_result()
	check(r.result == "win" and s.tick == 60, "survived to the limit: win at tick 60 (%s)" % str(r))
	check(r.score == 100, "win 60 + preserve 40, no speed for survive (%d)" % r.score)
	var s2 := run_spec(spec_with([u("infantry", 4.5, 5.5, {"hp": 5})], [u("tank", 7.5, 5.5), u("tank", 7.5, 4.0)], {"type": "survive"}, null, 400))
	var r2: Dictionary = s2.scenario_result()
	check(r2.result == "lose" and r2.score == int(40 * s2._scn.progress_pm / 1000), "dying early loses; progress = share of the limit survived (%s)" % str(r2))


func test_hold() -> void:
	section("hold")
	var zones := {"z": {"x": 3.5, "y": 5.5, "r": 2}}
	var sp := spec_with([u("infantry", 3.5, 5.5)], [u("infantry", 14.5, 8.5)], {"type": "hold", "zone": "z", "ticks": 30}, null, 200, zones)
	var s := run_spec(sp)
	var r: Dictionary = s.scenario_result()
	check(r.result == "win" and r.held == 30 and s.tick == 30, "an army unit in the zone holds it for 30 ticks (%s)" % str(r))
	check(r.reason.contains("held z"), "reason names the zone")
	# a worker does not hold a zone
	var sp2 := spec_with([u("worker", 3.5, 5.5)], [u("infantry", 14.5, 8.5)], {"type": "hold", "zone": "z", "ticks": 30}, null, 50, zones)
	var s2 := run_spec(sp2)
	var r2: Dictionary = s2.scenario_result()
	check(r2.result == "timeout" and r2.held == 0, "a worker alone holds nothing: timeout (%s)" % str(r2))
	# an enemy in the zone contests it
	var sp3 := spec_with([u("infantry", 3.5, 5.5)], [u("worker", 4.0, 6.5, {"hp": 40})], {"type": "hold", "zone": "z", "ticks": 30}, null, 400, zones)
	var s3 := SimScript.new({"seed": 1, "scenario": sp3})
	for i in 30:
		s3.step()
	check(s3._scn.held == 0 and s3.winner() == -1, "an enemy unit in the zone contests it (held %d)" % s3._scn.held)
	while s3.winner() == -1:
		s3.step()
	check(s3.scenario_result().result == "win", "after the enemy worker dies the zone is held: win (%s)" % str(s3.scenario_result()))
	var obs: Dictionary = s3.observe(0).scenario
	check(obs.hold == "z" and obs.status.need == 30, "observation names the zone to hold and the ticks needed")


func test_gather() -> void:
	section("gather")
	var sp := {"name": "g", "tick_limit": 1200, "goal": {"type": "gather", "brass": 16},
		"map": open_map(16, 10, [{"type": "brass_node", "x": 8, "y": 4, "amount": 1500}]),
		"sides": [{"faction": "hackers", "brass": 50, "buildings": [{"type": "hq", "tx": 1, "ty": 3, "tag": "hq"}],
			"units": [u("worker", 7.5, 3.5, {"gather": true}), u("worker", 7.5, 5.5, {"gather": true})]},
			{"faction": "hackers", "units": [u("infantry", 14.5, 8.5)]}]}
	var s := run_spec(sp)
	var r: Dictionary = s.scenario_result()
	check(r.result == "win" and r.reason.begins_with("gathered"), "two workers that start mining gather 16 brass (%s)" % str(r))
	check(s.observe(0).resources.brass >= 50 + 16, "brass starts from the side's amount and grows")
	check(s.observe(0).own.hq != null, "the HQ was placed")
	var sp2: Dictionary = sp.duplicate(true)
	for w in sp2.sides[0].units:
		w.erase("gather")
	var s2 := run_spec(sp2, 1, 400)
	check(s2.winner() == -1 and s2._scn.progress_pm == 0 and s2.players[0].resources_gathered == 0, "workers without gather stay idle")


func test_protect() -> void:
	section("protect -> lose")
	var sp := spec_with([u("infantry", 4.5, 5.5, {"hp": 3, "tag": "vip"}), u("tank", 1.5, 1.5)], [u("tank", 7.5, 5.5), u("tank", 7.5, 4.0)],
		{"type": "destroy"}, [{"type": "protect", "tags": ["vip"]}, {"type": "lose_all"}])
	var s := run_spec(sp)
	var r: Dictionary = s.scenario_result()
	check(r.result == "lose" and r.reason.contains("vip"), "the protected unit dies: lose, reason names its tag (%s)" % str(r))
	check(r.preserved > 0, "the other unit is still alive (preserved %d%%)" % r.preserved)


func test_enemy_in_zone() -> void:
	section("enemy_in_zone -> lose")
	var zones := {"base": {"x": 2, "y": 5, "r": 2}}
	var sp := spec_with([u("worker", 15.5, 0.5)], [u("infantry", 12.5, 5.5, {"tag": "e"})], {"type": "survive"},
		[{"type": "enemy_in_zone", "zone": "base"}], 400, zones)
	var s := SimScript.new({"seed": 1, "scenario": sp})
	var e := int(s.observe(1).scenario.tags.e)
	check(s.submit(1, {"tool": "move", "units": [e], "x": 2.0, "y": 5.0}).get("ok", false), "seat 1 can be ordered")
	while s.winner() == -1:
		s.step()
	var r: Dictionary = s.scenario_result()
	check(r.result == "lose" and r.reason == "an enemy unit reached base", "an enemy walks into the zone: lose (%s)" % str(r))
	check(r.ticks < 100, "as soon as it is inside (%d)" % r.ticks)
	var o: Dictionary = s.observe(0).scenario
	check(o.defend == ["base"] and o.zones.base.r == 2.0, "observation names the zone to defend")


func test_lose_all_types() -> void:
	section("lose_all with unit_types")
	var sp := spec_with([u("worker", 4.5, 5.5, {"hp": 1}), u("infantry", 1.5, 9.5)], [u("tank", 7.5, 5.5)],
		{"type": "survive"}, [{"type": "lose_all", "unit_types": ["worker"]}])
	var s := run_spec(sp)
	var r: Dictionary = s.scenario_result()
	check(r.result == "lose" and r.reason == "lost every worker", "losing every worker loses though infantry lives (%s)" % str(r))


func test_no_elimination() -> void:
	section("no elimination or HQ win in scenarios")
	var sp := spec_with([u("infantry", 3.5, 3.5)], [], {"type": "survive"}, null, 250)
	var s := run_spec(sp)
	check(s.tick == 250 and s.scenario_result().result == "win", "seat 1 with nothing does not end a survive drill early (%d)" % s.tick)
	var sp2 := spec_with([u("infantry", 3.5, 3.5)], [], {"type": "destroy"}, null, 250)
	var s2 := run_spec(sp2)
	check(s2.tick == 1 and s2.scenario_result().result == "win", "a destroy drill with no targets is won at once")
	# a side-1 HQ dying does not decide the match unless it is a target
	var sp3 := {"name": "h", "tick_limit": 600, "map": open_map(), "goal": {"type": "destroy", "tags": ["inf"]},
		"sides": [{"faction": "hackers", "units": [u("tank", 3.5, 2.5), u("tank", 3.5, 4.5), u("tank", 3.5, 6.5)]},
			{"faction": "hackers", "buildings": [{"type": "hq", "tx": 6, "ty": 3, "hp": 5}], "units": [u("infantry", 14.5, 8.5, {"tag": "inf"})]}]}
	var s3 := run_spec(sp3)
	check(s3.scenario_result().result == "timeout", "killing an HQ that is not a target wins nothing (%s)" % str(s3.scenario_result()))


func test_observation() -> void:
	section("observation")
	var s := SimScript.new({"seed": 1, "scenario": "retreat_wounded"})
	var o0: Dictionary = s.observe(0)
	var o1: Dictionary = s.observe(1)
	var b0: Dictionary = o0.get("scenario", {})
	var b1: Dictionary = o1.get("scenario", {})
	check(b0.role == "player" and b1.role == "opponent", "roles: seat 0 player, seat 1 opponent")
	for k in ["name", "title", "skill", "brief", "goal", "fail", "goal_type", "zones", "status", "targets", "protect", "tags", "tick_limit", "ticks_left"]:
		check(b0.has(k), "seat 0 block has %s" % k)
	for k in ["brief", "goal", "fail", "targets"]:
		check(not b1.has(k), "seat 1 block has no %s" % k)
	check(b0.tags.has("wounded") and b0.protect == [int(b0.tags.wounded)], "protect lists the tagged unit's id")
	check(b0.goal.begins_with("Destroy") and b0.fail.size() == 3, "goal sentence and fail sentences (protect, lose_all, limit)")
	check(b0.ticks_left == int(b0.tick_limit), "ticks_left at the start")
	check(o0.own.hq == null, "no HQ in this drill")
	for i in 20:
		s.step()
	check(int(s.observe(0).scenario.ticks_left) == int(b0.tick_limit) - 20, "ticks_left counts down")
	var sr: Dictionary = s.scenario_result()
	check(sr.result == "" and sr.ticks == 20, "scenario_result while running: no result yet")


func test_v2_scenario() -> void:
	section("ruleset v2 scenario")
	var sp := spec_with([u("antiarmor", 4.5, 4.5), u("antiarmor", 4.5, 6.5), u("drone", 3.5, 5.5)], [u("tank", 8.5, 5.5, {"hp": 30})])
	sp["ruleset"] = "v2"
	sp.sides[0]["faction"] = "suits"
	var bad := Scn.load_spec(sp.duplicate(true).merged({"ruleset": "v1"}, true))
	check(bad.error.contains("unit type"), "v2 unit types are rejected in a v1 scenario")
	var hd: Dictionary = sp.duplicate(true)
	hd.sides[0]["faction"] = "hackers"
	check(Scn.load_spec(hd).error.contains("hackers have no drone"), "a unit the faction lacks is rejected (%s)" % Scn.load_spec(hd).error)
	var s := run_spec(sp)
	check(s.ruleset == "v2" and s.config.get("ruleset", "") == "v2", "the scenario's ruleset selects v2")
	check(s.scenario_result().result == "win", "two anti-armor kill a weak tank (%s)" % str(s.scenario_result()))
	check(s.observe(0).get("ruleset", "") == "v2" and s.observe(0).has("scenario"), "v2 observation carries the scenario block")


func test_full_match_untouched() -> void:
	section("configs without a scenario are untouched")
	var cfg := {"seed": 9, "map": "test_small", "players": [{"faction": "hackers"}, {"faction": "suits"}]}
	var a := SimScript.new(cfg)
	var cfg2: Dictionary = cfg.duplicate(true)
	cfg2["scenario"] = ""
	var b := SimScript.new(cfg2)
	for i in 300:
		a.step()
		b.step()
	check(a.state_hash() == b.state_hash(), "an empty scenario value is ignored")
	check(a.scenario_result() == {} and not a.observe(0).has("scenario"), "no scenario result or observation block")
	check(a.observe(0).own.hq != null and a.observe(0).own.units.size() == 4, "the normal start: HQ + 4 workers")
	var v2 := SimScript.new({"seed": 9, "ruleset": "v2", "map": "test_small", "players": [{"faction": "hackers"}, {"faction": "suits"}]})
	check(v2.scenario_result() == {} and not v2.observe(0).has("scenario"), "v2 match: no scenario block")


# ------------------------------------------------------------------ determinism

## Plays `name` with the opponent timeline and the naive baseline for seat 0, recording a hash every 50 ticks.
func play_bots(cfg: Dictionary, hashes: Array) -> SimScript:
	var s := SimScript.new(cfg)
	var sp: Dictionary = s.config.scenario
	var bots := [Bot.new(0, {"type": "scenario", "policy": "naive"}), Bot.new(1, Scn.opponent_controller(sp))]
	while s.winner() == -1:
		if s.tick % 10 == 0:
			for p in 2:
				for c in bots[p].decide(s.observe(p), {"tick": s.tick}).commands:
					if c.tool != "wait":
						s.submit(p, c)
		s.step()
		if s.tick % 50 == 0:
			hashes.append(s.state_hash())
	return s


func test_determinism_and_replay() -> void:
	section("determinism / replay")
	var cfg := {"seed": 5, "scenario": Scn.load_spec("focus_fire").spec}
	var h1: Array = []
	var h2: Array = []
	var s1 := play_bots(cfg, h1)
	var s2 := play_bots(cfg.duplicate(true), h2)
	check(h1.size() > 3 and h1 == h2, "same seed -> identical hashes (%d samples)" % h1.size())
	check(s1.scenario_result() == s2.scenario_result(), "and the same result")
	var fh := SimScript.replay_hash(cfg, s1.action_log(), s1.tick)
	check(fh == s1.state_hash(), "replay from action_log reproduces the final hash")
	var back: Dictionary = JSON.parse_string(JSON.stringify(cfg))
	var fh2 := SimScript.replay_hash(back, JSON.parse_string(JSON.stringify(s1.action_log())), s1.tick)
	check(fh2 == s1.state_hash(), "replay survives a JSON round trip of config and log (as replay files do)")
	var by_name := SimScript.replay_hash({"seed": 5, "scenario": "focus_fire"}, s1.action_log(), s1.tick)
	check(by_name == s1.state_hash(), "the scenario by name and inlined give the same match")
	var h3: Array = []
	var cfg3: Dictionary = cfg.duplicate(true)
	cfg3["seed"] = 6
	play_bots(cfg3, h3)
	check(h3 != h1, "different seed -> different trajectory")
	# the scenario's own state is in the hash
	var a := SimScript.new({"seed": 1, "scenario": spec_with([u("infantry", 3.5, 5.5)], [u("infantry", 14.5, 8.5)],
		{"type": "hold", "zone": "z", "ticks": 300}, null, 400, {"z": {"x": 3.5, "y": 5.5, "r": 2}})})
	var h_before := a.state_hash()
	a._scn.held += 1
	check(a.state_hash() != h_before, "held ticks are part of state_hash")


# ------------------------------------------------------------------ shipped scenarios: solvable, not free

## Seat 0 plays `pol` ("idle" or "ref", a hand-written tactic per scenario); seat 1 plays the timeline.
func play_shipped(name: String, seed: int, pol: String) -> Dictionary:
	var s := SimScript.new({"seed": seed, "scenario": name})
	var sp: Dictionary = s.config.scenario
	var opp := Bot.new(1, Scn.opponent_controller(sp))
	var mem := {}
	while s.winner() == -1:
		var t: int = s.tick
		if t % 10 == 0:
			for c in opp.decide(s.observe(1), {"tick": t}).commands:
				if c.tool != "wait":
					s.submit(1, c)
		if pol == "ref" and t % 5 == 0:
			for c in ref_policy(name, s.observe(0), t, mem):
				s.submit(0, c)
		s.step()
	return s.scenario_result()


static func army(o: Dictionary) -> Array:
	return o.own.units.filter(func(x): return x.type != "worker")


## Everyone fires at the weakest visible enemy unit (ties: nearest) within 9 tiles of the group.
static func focus_cmd(enemies: Array, us: Array) -> Array:
	if us.is_empty() or enemies.is_empty():
		return []
	var c := Vector2.ZERO
	for x in us:
		c += Vector2(x.x, x.y)
	c /= us.size()
	var best = null
	var bk := INF
	for e in enemies:
		if e.get("kind", "unit") == "building":
			continue
		var k: float = float(e.hp) * 1000.0 + c.distance_to(Vector2(e.x, e.y))
		if k < bk:
			bk = k
			best = e
	if best == null or c.distance_to(Vector2(best.x, best.y)) > 9.0:
		return []
	return [{"tool": "attack", "units": us.map(func(x): return int(x.id)), "target": int(best.id)}]


## The tactic each drill is about, written out by hand. If one of these stops winning, a rule or the scenario
## changed enough that the drill no longer tests its skill.
static func ref_policy(name: String, o: Dictionary, t: int, mem: Dictionary) -> Array:
	var sc: Dictionary = o.scenario
	match name:
		"focus_fire":
			return focus_cmd(o.visible_enemies, army(o))
		"retreat_wounded":
			var w := int(sc.tags.get("wounded", -1))
			var out: Array = []
			if not mem.has("back") and w >= 0:
				mem["back"] = true
				out.append({"tool": "move", "units": [w], "x": 3.5, "y": 7.0})
			return out + focus_cmd(o.visible_enemies, army(o).filter(func(x): return int(x.id) != w))
		"hold_the_choke":
			var a := army(o)
			if not mem.has("pos"):
				mem["pos"] = true
				var slots := [Vector2(9.0, 6.0), Vector2(8.5, 8.0), Vector2(8.5, 10.0), Vector2(9.0, 12.0)]
				var out: Array = []
				for i in mini(a.size(), slots.size()):
					out.append({"tool": "move", "units": [int(a[i].id)], "x": slots[i].x, "y": slots[i].y})
				return out
			if t < 120:
				return []
			return focus_cmd(o.visible_enemies.filter(func(e): return Vector2(e.x, e.y).distance_to(Vector2(12.5, 9.0)) < 4.5), a)
		"mining_under_raid":
			# Pull miners and guards behind the HQ when the raid shows up; fight only raiders that come for the HQ
			# (guards caught in the open die); mine again once nothing threatens the field.
			var out: Array = []
			var ws: Array = o.own.units.filter(func(x): return x.type == "worker")
			var hq = o.own.hq
			if hq == null:
				return out
			var home := Vector2(float(hq.x), float(hq.y))
			var field := Vector2(12.5, 9.0)
			var raiders: Array = o.visible_enemies.filter(func(e): return e.get("kind", "unit") != "building")
			var near_field := raiders.any(func(e): return Vector2(e.x, e.y).distance_to(field) < 11.0)
			var at_hq: Array = raiders.filter(func(e): return Vector2(e.x, e.y).distance_to(home) < 7.6)
			if near_field and not mem.get("pulled", false):
				mem["pulled"] = true
				if not ws.is_empty():
					out.append({"tool": "move", "units": ws.map(func(x): return int(x.id)), "x": home.x - 2.5, "y": home.y})
				if not army(o).is_empty() and at_hq.is_empty():
					out.append({"tool": "move", "units": army(o).map(func(x): return int(x.id)), "x": home.x - 1.0, "y": home.y + 2.5})
			if mem.get("pulled", false) and not near_field and not ws.is_empty():
				mem["pulled"] = false
				var best = null
				var bd := INF
				for r in o.visible_resources:
					var d := Vector2(r.x, r.y).distance_to(home)
					if d < bd:
						bd = d
						best = r
				if best != null:
					out.append({"tool": "gather", "units": ws.map(func(x): return int(x.id)), "node": int(best.id)})
			return out + focus_cmd(at_hq, army(o))
	return []


func test_shipped_solvable() -> void:
	section("shipped scenarios: the tactic wins, doing nothing does not")
	for name in SHIPPED:
		var ref_wins := 0
		var ref_score := 0
		var idle_wins := 0
		var idle_score := 0
		var seeds := [1, 2, 3, 4]
		for sd in seeds:
			var r := play_shipped(name, sd, "ref")
			ref_wins += 1 if r.result == "win" else 0
			ref_score += int(r.score)
			check(int(r.score) >= 0 and int(r.score) <= 100, "%s score in 0..100" % name)
			var r2 := play_shipped(name, sd, "idle")
			idle_wins += 1 if r2.result == "win" else 0
			idle_score += int(r2.score)
		print("  %-18s ref %d/%d wins, mean score %d   idle %d/%d wins, mean score %d" % [name, ref_wins, seeds.size(), ref_score / seeds.size(), idle_wins, seeds.size(), idle_score / seeds.size()])
		check(ref_wins == seeds.size(), "%s: the reference tactic wins every seed" % name)
		check(ref_score > idle_score, "%s: the tactic outscores doing nothing" % name)
		if name in ["hold_the_choke", "retreat_wounded"]:
			check(idle_wins == 0, "%s: doing nothing never wins" % name)
		else:   # focus_fire and mining_under_raid: units shoot back on their own and now and then that is enough
			check(idle_wins * 2 < seeds.size(), "%s: doing nothing rarely wins" % name)


# ------------------------------------------------------------------ guided match (kept out of the drill baselines)

func test_first_shift() -> void:
	section("First shift: idle, early orders, no hands, lost Den, replays")
	var ld := Scn.load_spec("res://data/shifts/first_shift.json")
	check(ld.error == "", "First shift validates: %s" % ld.error)
	if ld.error != "":
		return
	var spec: Dictionary = ld.spec
	check(not Scn.list_names().has(spec.name), "shift is not a scored drill")
	var broken := spec.duplicate(true)
	broken.steps[0].end = 0
	broken.steps[5].do[0].units[0].type = "missing"
	broken.steps[8].need[1].erase("unit")
	check(Scn.validate(broken).size() >= 3, "reject missing deadline, wave type and hire target")
	var idle := SimScript.new({"seed": 1, "scenario": spec})
	var shops := {}
	while idle.winner() == -1 and idle.tick < spec.tick_limit:
		idle.step()
		var index: int = idle._scn.shift.at
		if not shops.has(index):
			shops[index] = idle.observe(0).own.buildings.filter(func(b): return b.type == "barracks" and b.done).map(func(b): return b.id)
	var result := idle.scenario_result()
	check(result.result == "win" and result.shift.index == spec.steps.size(), "an untouched shift reaches morning")
	check(result.shift.helped >= 3 and result.shift.burst == "barracks", "neighbors come and the boiler fails")
	check(idle.tick < spec.tick_limit, "deadlines fit before timeout")
	# The final attackers can destroy the replacement. Check each shop when it enters service.
	check(shops.get(3, []).size() == 1 and shops.get(8) == [] and shops.get(9, []).size() == 1 and shops[3] != shops[9],
		"old shop gone and a new one up: %s" % [shops])
	print("  idle: ", idle.tick, " ticks, shops by step ", shops, ", buildings lost ", idle.stats()[0].buildings_lost)
	check(SimScript.replay_hash({"seed": 1, "scenario": spec}, [], idle.tick) == idle.state_hash(), "idle hash")
	var early := spec.duplicate(true)
	early.sides[0].brass = 500
	var cfg := {"scenario": early, "seed": 7}
	var fast := SimScript.new(cfg)
	var workers := ids_of(fast, 0, "worker")
	var den: int = fast.observe(0).scenario.tags.den
	var node: int = fast._nearest_node(fast.ents[workers[0]], 8000, 16000).id
	for cmd in [{"tool": "gather", "units": workers.slice(1), "node": node},
			{"tool": "train", "building": den, "unit": "worker"},
			{"tool": "build", "unit": workers[0], "building": "barracks", "x": 13, "y": 20}]:
		check(fast.submit(0, cmd).ok, "accepted early " + cmd.tool)
	while fast.tick < 1100 and fast.scenario_result().shift.index < 3:
		fast.step()
	var step: Dictionary = fast.observe(0).scenario.step
	check(step.id == "crew" and step.helped == 0 and step.ran_out == 0, "early orders count")
	check(not fast.observe(1).scenario.has("step"), "opponent has no coaching")
	while fast.winner() == -1 and fast.tick < spec.tick_limit:
		fast.step()
	check(fast.winner() != -1, "early orders and walking away reach an ending")
	check(SimScript.replay_hash(cfg, fast.action_log(), fast.tick) == fast.state_hash(), "early orders replay")
	var stranded := spec.duplicate(true)
	stranded.sides[0].units = []
	var saved := run_spec(stranded, 1, 200)
	check(ids_of(saved, 0, "worker").size() == 2 and saved.scenario_result().shift.helped == 1, "two volunteers restore the economy")
	var lost := spec.duplicate(true)
	lost.sides[0].units = []
	lost.sides[0].buildings[0].hp = 1
	lost.sides[1].units = [u("infantry", 12.5, 16.5)]
	var beaten := run_spec(lost, 1, 100)
	check(beaten.winner() == 1 and beaten.scenario_result().result == "lose", "a fallen Den ends the shift")


func test_last_ferry() -> void:
	section("Last Ferry: light, two supplies, early orders, idle, loss and saved decisions")
	var ld := Scn.load_spec("res://data/shifts/last_ferry.json")
	check(ld.error == "", "Last Ferry validates: %s" % ld.error)
	if ld.error != "":
		return
	var spec: Dictionary = ld.spec
	check(not Scn.list_names().has(spec.name), "Tuesday stays out of drill baselines")
	var bad := spec.duplicate(true)
	bad.steps[4].during[0].tick = bad.steps[4].end
	bad.steps[5].need[0].zone = "nowhere"
	check(Scn.validate(bad).size() >= 2, "reject late attacks and missing light locations")
	var cfg := {"seed": 7, "pressure": true, "scenario": spec}
	var idle := SimScript.new(cfg)
	check(idle.lamplighters and idle.pressure and idle.observe(0).light.dark.size() == 1, "dark quay at the start")
	while idle.winner() == -1 and idle.tick < spec.tick_limit:
		idle.step()
	check(idle.winner() != -1 and idle.tick < spec.tick_limit, "even an idle shift has an ending")
	check(idle.scenario_result().shift.helped > 0, "idle hands get help")
	check(SimScript.replay_hash(cfg, [], idle.tick) == idle.state_hash(), "unattended ferry replays")
	var lost := spec.duplicate(true)
	lost.sides[0].buildings[0].hp = 1
	lost.sides[0].units = []
	lost.sides[1].units = [u("infantry", 8.5, 12.5)]
	var fallen := run_spec(lost, 7, 200)
	check(fallen.winner() == 1 and fallen.scenario_result().result == "lose", "Gasworks lost")
	for supply in ["lamp", "depot"]:
		# Isolate the choice from battle deaths. Issue both build orders before their prompts.
		var trial := spec.duplicate(true)
		trial.sides[0].brass = 500
		trial.steps = [trial.steps[1], trial.steps[5], trial.steps[7]]
		trial.steps[1].do = [{"type": "cut", "zone": "joint"}]
		trial.steps[2].do = [{"type": "cut", "zone": "yard"}]
		var early := {"seed": 7, "pressure": true, "scenario": trial}
		var s := SimScript.new(early)
		var w: int = ids_of(s, 0, "worker")[0]
		check(s.submit(0, {"tool": "build", "unit": w, "building": "lamp", "x": 18, "y": 14}).ok, "a hurried first link")
		while s._scn.shift.at == 0 and s.tick < 600:
			s.step()
		for i in 12:
			s.step()
		check(s._scn.shift.at == 1 and s.scenario_result().shift.have == 0, "a broken joint puts the quay out")
		var at := Vector2i(17, 13) if supply == "depot" else Vector2i(18, 14)
		check(s.submit(0, {"tool": "build", "unit": w, "building": supply, "x": at.x, "y": at.y}).ok, "restore with " + supply)
		while s._scn.shift.at == 1 and s.tick < 1450:
			s.step()
		for i in 12:
			s.step()
		check(s._scn.shift.at == 2 and s.scenario_result().shift.helped == 0, "both supplies work")
		check((s.scenario_result().shift.have == 1) == (supply == "depot"), "only the Gasholder outlasts the second cut")
		check(SimScript.replay_hash(early, s.action_log(), s.tick) == s.state_hash(), supply + " replays")


func test_nights_three_to_five() -> void:
	section("Wednesday to Friday: real faction rules, state goals, endings and retry")
	var paths := ["res://data/shifts/scrap_rate.json", "res://data/shifts/moving_day.json", "res://data/shifts/falling_due.json"]
	for path in paths:
		var ld: Dictionary = Scn.load_spec(path)
		check(ld.error == "", "%s loads: %s" % [path.get_file(), ld.error])
		if ld.error != "":
			continue
		var spec: Dictionary = ld.spec
		check(spec.ruleset == "v2" and spec.goal.type == "steps" and spec.steps.size() >= 3,
			"%s is a guided v2 shift" % spec.name)
		var cfg := {"seed": 641927, "scenario": spec}
		var idle := SimScript.new(cfg)
		check(idle.scenario_error == "" and idle.scenario_result().shift.index == 0,
			"%s starts on its first beat" % spec.name)
		while idle.winner() == -1 and idle.tick < spec.tick_limit:
			idle.step()
		var result: Dictionary = idle.scenario_result()
		print("  %s: %s at %d ticks, beats %d/%d, crashes %s" % [spec.name, result.get("result", ""), idle.tick,
			int(result.get("shift", {}).get("index", 0)), spec.steps.size(), idle._scn.shift.crashes])
		check(idle.winner() != -1 and result.get("shift", {}).get("index", 0) == spec.steps.size(),
			"%s advances through every beat" % spec.name)
		check(result.get("result", "") == "win", "%s can be completed without orders (%s)" % [spec.name, result.get("result", "")])
		check(SimScript.replay_hash(cfg, [], idle.tick) == idle.state_hash(), "%s unattended replay" % spec.name)
		# A dead tagged HQ ends this run; a fresh launch starts from its opening state.
		var retry := SimScript.new(cfg)
		var protected: String = str(spec.fail[0].tags[0])
		var hq_id: int = int(retry._scn.tags[protected])
		retry.ents[hq_id].alive = false
		retry.step()
		check(retry.winner() == 1 and retry.scenario_result().result == "lose", "%s loss reaches the result page" % spec.name)
		var again := SimScript.new(cfg)
		check(again.winner() == -1 and again.tick == 0 and again._scn.shift.at == 0, "%s retry starts clean" % spec.name)

	var scrap_spec: Dictionary = Scn.load_spec(paths[0]).spec
	var scrap := SimScript.new({"seed": 641927, "scenario": scrap_spec})
	while scrap._scn.shift.at == 0 and scrap.tick < 1500:
		scrap.step()
	var crawler_wrecks: Array = scrap._order.filter(func(e): return e.alive and e.type == "wreck" and e.of == "crawler")
	check(scrap._scn.shift.at == 1 and not crawler_wrecks.is_empty(),
		"the first Crawler leaves a real Breakers wreck")
	var crawlers := ids_of(scrap, 0, "crawler")
	check(not crawlers.is_empty(), "the spare Crawler survives the breakdown")
	if crawlers.is_empty():
		return
	var spare: int = crawlers[0]
	var open: Dictionary = scrap_spec.zones.open
	check(scrap.submit(0, {"tool": "move", "units": [spare], "x": open.x, "y": open.y}).ok, "the spare Crawler takes an order")
	var pickers := ids_of(scrap, 0, "worker")
	if not crawler_wrecks.is_empty() and not pickers.is_empty():
		var gather := scrap.submit(0, {"tool": "gather", "units": pickers, "node": int(crawler_wrecks[0].id)})
		check(gather.get("ok", false), "the Pickers take the Crawler wreck for scrap (%s)" % str(gather))
	while scrap._scn.shift.at == 1 and scrap.tick < 3300:
		scrap.step()
	check(scrap._scn.shift.at == 2 and int(scrap._scn.shift.salvaged.get("crawler", 0)) >= 40,
		"a real Crawler-wreck load clears the scrap step")

	var moving_spec: Dictionary = Scn.load_spec(paths[1]).spec
	var moving := SimScript.new({"seed": 641927, "scenario": moving_spec})
	var depot: int = int(moving._scn.tags["hold"])
	var fresh: Dictionary = moving_spec.zones.fresh
	var walk := moving.submit(0, {"tool": "use_ability", "unit": depot, "ability": "walk", "x": fresh.x, "y": fresh.y})
	check(walk.get("ok", false), "the Hold takes a Caravan walk order (%s)" % str(walk))
	while moving._scn.shift.at == 0 and moving.tick < 3000:
		moving.step()
	check(moving._scn.shift.at == 1, "the Hold settles at the fresh field")

	var dues_spec: Dictionary = Scn.load_spec(paths[2]).spec
	var dues := SimScript.new({"seed": 641927, "scenario": dues_spec})
	check(dues.airships and ids_of(dues, 0, "airship").size() == 1, "the Tower starts with its Dividend")
	while dues._scn.shift.at == 0 and dues.tick < 700:
		dues.step()
	check(dues._scn.shift.at == 1 and dues._scn.shift.crashes.size() == 1, "the actual airship crash completes the first beat")
	var yard: Dictionary = dues_spec.zones.yard
	var yard_crash: Array = dues._scn.shift.crashes[0] if not dues._scn.shift.crashes.is_empty() else []
	check(not yard_crash.is_empty() and in_zone_milli(int(yard_crash[3]), int(yard_crash[4]), yard),
		"an unattended Dividend falls in the empty yard")
	var guns := SimScript.new({"seed": 641927, "scenario": dues_spec})
	var ship: int = ids_of(guns, 0, "airship")[0]
	var guns_zone: Dictionary = dues_spec.zones.guns
	var order := guns.submit(0, {"tool": "move", "units": [ship], "x": guns_zone.x, "y": guns_zone.y})
	check(order.get("ok", false), "the burning Dividend takes a gunward order")
	while guns._scn.shift.at == 0 and guns.tick < 700:
		guns.step()
	var guns_crash: Array = guns._scn.shift.crashes[0] if not guns._scn.shift.crashes.is_empty() else []
	check(guns._scn.shift.at == 1 and not guns_crash.is_empty() and in_zone_milli(int(guns_crash[3]), int(guns_crash[4]), guns_zone),
		"a gunward order puts the crash over the guns")
