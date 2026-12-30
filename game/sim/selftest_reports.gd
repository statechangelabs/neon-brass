extends SceneTree
## Headless contracts for offline Depth reports. Run with -s res://sim/selftest_reports.gd.
const S = preload("res://sim/sim.gd")
const Bot = preload("res://ai/scripted_bot_v2.gd")
const Prompt = preload("res://ai/prompt.gd")
const Online = preload("res://runner/online_match.gd")
const Clone = preload("res://runner/state_clone.gd")
var checks := 0
var failed := 0

func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		failed += 1
		print("FAIL ", what)

func _initialize() -> void:
	run.call_deferred()

func fixture(team: bool = false) -> S:
	var rows := []
	rows.resize(64)
	rows.fill(".".repeat(64))
	var map := {"name":"reports_test", "width":64, "height":64, "tiles":rows, "resources":[],
		"starts":[{"x":7,"y":7},{"x":57,"y":57},{"x":57,"y":7},{"x":7,"y":57}]}
	var pl := [{"faction":"hackers"},{"faction":"suits"}]
	if team:
		pl = [{"team":"a"},{"team":"b"},{"team":"a"},{"team":"b"}]
	return S.new({"ruleset":"v2","map":map,"seed":37,"players":pl,"false_reports":true,"rules":{"fog_interval":1}})

func put(s: S, id: int, x: int, y: int) -> void:
	s.ents[id].x = x * 1000 + 500
	s.ents[id].y = y * 1000 + 500

func run() -> void:
	var cfg := {"ruleset":"v2","false_reports":true,"online":{}}
	check(not S.new(cfg).reports_on, "online cannot enable reports")
	check(not Online.match_config({"rules":cfg},{},cfg).has("false_reports"), "online discards a local setting")
	check(not S.new({"false_reports":true}).observe(0).has("reports"), "Rush ignores the option")
	check(not S.new({"ruleset":"v2"}).observe(0).has("reports"), "Depth defaults off")
	var s := fixture()
	var scout := s.debug_spawn(0,"worker",30.5,28.5)
	var tank := s.debug_spawn(1,"tank",30.5,32.5)
	var building := s.debug_spawn(1,"barracks",32,29)
	var gun := s.debug_spawn(0,"infantry",8.5,10.5)
	s.step()
	check(s.observe(0).reports == [], "visible enemies are not reports")
	check(s.is_visible_to(0,tank) and s.is_visible_to(0,building), "the scout sees both")
	var seen := s.tick
	put(s,scout,10,10)
	s.step()
	var obs := s.observe(0)
	var report := {"id":tank,"type":"tank","x":30.5,"y":32.5,"last_seen_tick":seen,"owner":1}
	check(obs.reports == [report] and obs.visible_enemies.is_empty(), "lost unit has only last-seen data")
	check(obs.known_enemy_buildings.size() == 1 and obs.known_enemy_buildings[0].last_seen_tick == seen, "building age")
	check(s.view(0).reports == [report] and not s.view(-1).has("reports"), "seat and neutral views")
	check(s.observe_full(0).reports.is_empty() and s.observe_full(0).visible_enemies.any(func(e): return e.id == tank), "omniscient view has live units")
	var before := s.state_hash()
	obs.reports[0].x = 1
	check(s.state_hash() == before and s.observe(0).reports == [report], "readers do not change memory")
	var copy: S = Clone.copy(s, {})
	check(copy.state_hash() == before, "copied reports")
	copy.players[0].sightings[tank][4] -= 1
	check(copy.state_hash() != before and s.state_hash() == before, "unit time counts in the hash")
	copy.players[0].sightings[tank][4] += 1
	copy.players[0].known[building][5] -= 1
	check(copy.state_hash() != before, "building time counts in the hash")
	var moved: S = Clone.copy(s, {})
	var gone: S = Clone.copy(s, {})
	put(moved,tank,44,42)
	gone._damage(gone.ents[tank],100000,-1,-1)
	moved.step()
	gone.step()
	check(not gone.ents.has(tank) and moved.ents.has(tank), "different hidden outcomes")
	check(moved.observe(0) == gone.observe(0) and moved.view(0) == gone.view(0), "hidden death and movement look identical")
	var cmd := {"tool":"attack","units":[gun],"target":tank}
	var err := moved.submit(0,cmd)
	check(err == gone.submit(0,cmd) and err.get("error") == "not_visible", "command cannot distinguish moved from dead")
	put(moved,scout,30,28)
	moved.step()
	check(moved.observe(0).reports.is_empty(), "rechecked spot clears immediately")
	put(s,scout,30,28)
	s.step()
	check(s.observe(0).reports.is_empty() and s.is_visible_to(0,tank), "reacquisition yields only a live unit")
	var bot := Bot.new(0,{"level":"hard"},"hackers")
	for age in [399,400,500,1199,1200]:
		while gone.tick < seen + age:
			gone.step()
		var o := gone.observe(0)
		check(o.reports.size() == (1 if age < 1200 else 0), "expiry at age %d" % age)
		check(o.known_enemy_buildings.size() == 1, "building survives age %d" % age)
		bot._begin(o, {})
		bot._update_intel()
		var weight := 1.0 if age < 400 else (0.5 if age < 1200 else 0.0)
		check(bot._e_val_est == bot._ecost("tank") * weight, "army estimate at age %d" % age)
		check(bot._enemies.is_empty(), "report never becomes a live target")
		if age == 500:
			var line := Prompt.state_text_v2(o)
			check(line.contains("Reports, not in sight now: tank %d at (30,32) 25 s ago." % tank), "25 second state line")
			check(line.contains("barracks %d at " % building) and line.count("25 s ago") == 2, "building also dated")
	var team := fixture(true)
	var ally := team.debug_spawn(2,"worker",30.5,28.5)
	var enemy := team.debug_spawn(3,"infantry",30.5,32.5)
	team.step()
	put(team,ally,51,8)
	team.step()
	var shared := team.observe(0)
	check(shared.reports == team.observe(2).reports and shared.reports.size() == 1 and shared.reports[0].id == enemy and shared.reports[0].owner == 3, "shared vision and correct owner")
	check(team.observe(3).reports.all(func(r): return r.owner != 3 and r.owner != 1), "no reports of allies")
	var multi := Bot.new(0,{"level":"hard"},"hackers")
	multi._begin(shared, {})
	check(multi._seen_army(3) > 0.0 and multi._seen_army(1) == 0.0, "count only the reported foe")
	put(team,ally,30,28)
	team.step()
	check(team.observe(0).reports.is_empty() and team.observe(2).reports.is_empty(), "ally clears both seats")
	var captured := fixture()
	var spotter := captured.debug_spawn(0, "worker", 30.5, 28.5)
	var worker := captured.debug_spawn(1, "worker", 30.5, 32.5)
	captured.step()
	put(captured, spotter, 10, 10)
	captured.step()
	check(captured.observe(0).reports.size() == 1, "worker reported before a change of ownership")
	put(captured, worker, 42, 40)
	captured.ents[worker].owner = 0
	captured.step()
	check(captured.observe(0).reports.is_empty() and captured.submit(0, {"tool":"stop","units":[worker]}).ok, "an acquired worker is ours to order")
	print("REPORT CHECKS ", checks, " failed ", failed)
	quit(int(failed > 0))
