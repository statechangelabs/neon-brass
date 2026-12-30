extends RefCounted
## Overpressure self-test (docs/pressure.md), run by selftest_v2.gd: `t` is that SceneTree, which gives check
## and section and its map.

const SimScript := preload("res://sim/sim.gd")
const Pressure := preload("res://sim/pressure.gd")
const Bot := preload("res://ai/scripted_bot.gd")

var t


func run(tt) -> void:
	t = tt
	test_off()
	test_faster()
	test_climbs_and_cools()
	test_red_and_burst()
	test_hits()
	test_chain()
	test_vent()
	test_on_its_legs()
	test_orders()
	test_seen()
	test_match()


func sim(on := true, seed_v := 7, more := {}) -> SimScript:
	var c := {"ruleset": "v2", "seed": seed_v, "map": t.std_map(), "players": [{"faction": "hackers"}, {"faction": "suits"}],
		"rules": {"start_brass": 5000}}
	if on:
		c["pressure"] = true
	c.merge(more, true)
	return SimScript.new(c)


func steps(s: SimScript, n: int) -> void:
	for i in n:
		s.step()


func events(s: SimScript, type: String) -> Array:
	return s.events_since(-1).filter(func(e): return e.type == type)


func valve(s: SimScript, p: int, id: int, open := true) -> Dictionary:
	return s.submit(p, {"tool": "use_ability", "unit": id, "ability": Pressure.OPEN if open else Pressure.CLOSE})


func test_off() -> void:
	t.section("overpressure: off by default")
	var s := sim(false)
	var shop := s.debug_spawn(0, "barracks", 20, 20)
	t.check(not s.observe(0).has("pressure") and not s.debug_ent(shop).valved, "without the setting nothing has a valve")
	t.check(valve(s, 0, shop).get("error") == "no_ability", "and nobody can open one")
	t.check(not s.view(0).entities.any(func(e): return e.has("pressure")) and not s.stats()[0].has("pressure"), "nothing of it is shown or counted")
	var v1 := SimScript.new({"seed": 3, "pressure": true})
	t.check(not v1.pressure, "Rush (v1) does not know it")


func test_faster() -> void:
	t.section("overpressure: a third faster")
	var s := sim()
	var a := s.debug_spawn(0, "barracks", 20, 20)
	var b := s.debug_spawn(0, "barracks", 30, 20)
	for id in [a, b]:
		s.submit(0, {"tool": "train", "building": id, "unit": "infantry"})
	valve(s, 0, a)
	steps(s, 121)
	var pa: int = s.debug_ent(a).qprog
	var pb: int = s.debug_ent(b).qprog
	t.check(pb >= 119 and absi(pa * 3 - pb * 4) <= 6, "a shop trains a third faster (%d against %d ticks)" % [pa, pb])
	var g := sim()
	var hot := g.debug_spawn(0, "tank", 20.5, 40.5)
	var cold := g.debug_spawn(0, "tank", 20.5, 30.5)
	for y in [40.5, 30.5]:
		var w := g.debug_spawn(1, "depot", 23, int(y))
		g.debug_ent(w).hp = 100000
		g.debug_ent(w).max_hp = 100000
	valve(g, 0, hot)
	steps(g, 400)
	var shots := {hot: 0, cold: 0}
	for e in events(g, "shot"):
		if shots.has(int(e.from)):
			shots[int(e.from)] += 1
	t.check(shots[cold] >= 9 and shots[hot] >= shots[cold] * 5 / 4 and shots[hot] <= shots[cold] * 3 / 2, "a tank fires a third faster (%d shots against %d)" % [shots[hot], shots[cold]])


func test_climbs_and_cools() -> void:
	t.section("overpressure: climbs while it works, falls when shut or idle")
	var s := sim()
	var shop := s.debug_spawn(0, "barracks", 20, 20)
	var e = s.debug_ent(shop)
	valve(s, 0, shop)
	steps(s, 100)
	t.check(e.valve and e.press == 0, "an idle shop with an open valve stays cold")
	for i in 4:
		s.submit(0, {"tool": "train", "building": shop, "unit": "infantry"})
	steps(s, 101)
	t.check(e.press >= 198 and e.press <= 204, "at work it climbs two a tick (%d)" % e.press)
	var o: Dictionary = s.observe(0).own.buildings.filter(func(b): return int(b.id) == shop)[0]
	t.check(int(o.pressure) == e.press / 10 and o.valve == true, "the owner is told, in percent")
	valve(s, 0, shop, false)
	steps(s, 51)
	t.check(not e.valve and e.press >= 98 and e.press <= 104, "shut, it falls as fast (%d)" % e.press)
	steps(s, 60)
	t.check(e.press == 0 and not s.observe(0).own.buildings.any(func(b): return b.has("pressure")), "and a cold machine is not worth a word")


func test_red_and_burst() -> void:
	t.section("overpressure: the red, and the burst")
	var first := []
	for k in 12:
		var s := sim(true, 100 + k)
		var shop := s.debug_spawn(0, "factory", 20, 20)
		var own := s.debug_spawn(0, "infantry", 24.0, 21.0)
		var foe := s.debug_spawn(1, "infantry", 24.0, 22.0)
		var far := s.debug_spawn(0, "infantry", 29.0, 21.0)
		for id in [own, foe, far]:
			s.debug_ent(id).dmg = 0
		for i in 4:
			s.submit(0, {"tool": "train", "building": shop, "unit": "tank"})
		valve(s, 0, shop)
		var hp0: int = s.debug_ent(shop).hp
		var n := 0
		while events(s, "burst").is_empty() and n < 600:
			s.step()
			n += 1
		first.append(n)
		if k > 0:
			continue
		var e = s.debug_ent(shop)
		t.check(events(s, "red").size() == 1 and int(events(s, "red")[0].to) == shop, "it is announced when it reaches the red")
		t.check(e.hp == hp0 - hp0 / 4 and e.press == 0 and not e.valve, "a burst costs it a quarter of its strength, the valve is shut, the steam is gone")
		s.step()
		t.check((s.debug_ent(own) == null or s.debug_ent(own).hp < 50) and (s.debug_ent(foe) == null or s.debug_ent(foe).hp < 50), "whoever stands beside it is hurt, friend and enemy")
		t.check(s.debug_ent(far).hp == s.debug_ent(far).max_hp, "seven tiles away nobody is")
		var q: int = e.qprog
		steps(s, 150)
		t.check(e.qprog == q and int(s.observe(0).own.buildings.filter(func(b): return int(b.id) == shop)[0].burst) > 0, "it stands still, and its owner is told how long")
		t.check(valve(s, 0, shop).get("error") == "on_cooldown", "and cannot be opened meanwhile")
		steps(s, 60)
		t.check(e.qprog > q and valve(s, 0, shop).ok, "after ten seconds it goes on")
		t.check(int(s.stats()[0].pressure.bursts) == 1 and int(s.stats()[0].pressure.opened) == 1, "opened and burst are counted")
	first.sort()
	t.check(first[0] > 350 and first[-1] <= 502, "never before the red, at the latest when it is full (%s)" % [first])
	t.check(first[0] < first[-1], "and not always at the same moment")
	var shut := sim()
	var m := shut.debug_spawn(0, "factory", 20, 20)
	shut.debug_ent(m).press = 990
	steps(shut, 500)
	t.check(events(shut, "burst").is_empty() and shut.debug_ent(m).press == 0, "shut in time, it does not burst by itself")


func test_hits() -> void:
	t.section("overpressure: a hit on a hot machine")
	var s := sim()
	var tank := s.debug_spawn(0, "tank", 30.5, 30.5)
	var e = s.debug_ent(tank)
	e.press = 600
	s._damage(e, 23, 1, -1)
	t.check(e.press == 600, "below the red a hit does nothing to the pressure")
	e.press = 800
	var d: int = s._damage(e, 23, 1, -1)
	t.check(e.press == 800 + d * 1000 / e.max_hp, "in the red it jumps by the share of its strength (%d for %d)" % [e.press, d])
	e.press = 990
	var by := s.debug_spawn(0, "infantry", 31.5, 30.5)
	s.debug_ent(by).hp = 10
	s.debug_ent(by).dmg = 0
	s._damage(e, 23, 1, -1)
	steps(s, 2)
	t.check(events(s, "burst").size() == 1 and s.debug_ent(tank) != null and e.hp >= 1, "a hit can burst it, valve open or shut, and the burst alone does not kill it")
	t.check(s.debug_ent(by) == null and int(s.stats()[1].kills) == 1, "whom it takes along counts for the one who fired")
	s.submit(0, {"tool": "move", "units": [tank], "x": 40.5, "y": 30.5})
	var x: int = e.x
	steps(s, 100)
	t.check(e.x == x, "a burst tank does not drive")
	steps(s, 200)
	t.check(e.x > x, "later it follows the order it was given")
	e.hp = 1
	e.press = 1000
	steps(s, 2)
	t.check(s.debug_ent(tank) != null and e.hp == 1, "its last point of strength stays")


func test_chain() -> void:
	t.section("overpressure: one takes the other along")
	var s := sim()
	var a := s.debug_spawn(0, "turret", 30, 30)
	var b := s.debug_spawn(0, "turret", 33, 30)
	s.debug_ent(a).press = 1000
	s.debug_ent(b).press = 960
	steps(s, 1)
	t.check(events(s, "burst").size() == 1, "first the one")
	steps(s, 2)
	t.check(events(s, "burst").size() == 2, "then its hot neighbour")


func test_vent() -> void:
	t.section("overpressure: a worker lets the steam off")
	var s := sim()
	var shop := s.debug_spawn(0, "factory", 20, 20)
	var w := s.debug_spawn(0, "worker", 26.5, 21.5)
	var e = s.debug_ent(shop)
	t.check(s.submit(0, {"tool": "use_ability", "unit": w, "ability": "vent", "target": shop}).get("error") == "bad_args", "not from a cold machine")
	e.press = 600      # below the red, or it may burst while the worker walks, and take it along
	e.valve = true
	s.submit(0, {"tool": "train", "building": shop, "unit": "tank"})
	t.check(s.submit(0, {"tool": "use_ability", "unit": shop, "ability": "vent", "target": shop}).get("error") == "no_ability", "only a worker can")
	t.check(s.submit(1, {"tool": "use_ability", "unit": w, "ability": "vent", "target": shop}).get("error") == "not_owner", "only its own side")
	t.check(s.submit(0, {"tool": "use_ability", "unit": w, "ability": "vent", "target": shop}).ok, "a worker is sent")
	steps(s, 5)
	t.check(e.valve, "the valve is open until it is there")
	var n := 0
	while e.press > 0 and n < 200:
		s.step()
		n += 1
	t.check(n < 170 and not e.valve, "it shuts the valve and empties it in seconds (%d ticks with the walk)" % n)
	steps(s, 3)
	t.check(s.ORDER_NAMES[s.debug_ent(w).order] == "idle", "then it is free")
	var node: int = s._order.filter(func(x): return x.kind == s.K_RESOURCE)[0].id
	s.submit(0, {"tool": "gather", "units": [w], "node": node})
	steps(s, 5)
	e.press = 300
	s.submit(0, {"tool": "use_ability", "unit": w, "ability": "vent", "target": shop})
	n = 0
	while e.press > 0 and n < 400:
		s.step()
		n += 1
	steps(s, 3)
	t.check(s.ORDER_NAMES[s.debug_ent(w).order] == "gather" and s.debug_ent(w).gnode == node, "one that was digging goes back to its brass")
	var tank := s.debug_spawn(0, "tank", 30.5, 30.5)
	s.debug_ent(tank).press = 500
	s.submit(0, {"tool": "use_ability", "unit": w, "ability": "vent", "target": tank})
	s.submit(0, {"tool": "move", "units": [tank], "x": 34.5, "y": 30.5})
	n = 0
	while s.debug_ent(tank).press > 0 and n < 600:
		s.step()
		n += 1
	t.check(s.debug_ent(tank).press == 0, "it follows a tank that moves")


func test_on_its_legs() -> void:
	t.section("overpressure: a Caravan building that bursts on the way")
	var s := sim(true, 7, {"map": t.open_map(), "players": [{"faction": "caravan"}, {"faction": "suits"}]})
	var shop := s.debug_spawn(0, "factory", 20, 20)
	s._update_fog()
	s.players[0].explored.fill(1)
	t.check(s.submit(0, {"tool": "use_ability", "unit": shop, "ability": "walk", "x": 30, "y": 20}).ok, "it gets up")
	steps(s, 30)
	var e = s.debug_ent(shop)
	var x: int = e.x
	t.check(e.walking and x > 21500, "and is on its way")
	e.press = 1000
	steps(s, 2)
	x = e.x
	steps(s, 150)
	t.check(events(s, "burst").size() == 1 and e.x == x, "a burst one stands in the street")
	steps(s, 100)
	t.check(e.x > x, "and walks on afterwards")


func test_orders() -> void:
	t.section("overpressure: who has a valve")
	var s := sim()
	for type in ["depot", "sensor"]:
		t.check(valve(s, 0, s.debug_spawn(0, type, 40 if type == "depot" else 45, 40)).get("error") == "no_ability", "a %s has none" % type)
	for type in ["infantry", "worker"]:
		t.check(valve(s, 0, s.debug_spawn(0, type, 38.5, 38.5)).get("error") == "no_ability", "%s has none" % type)
	var foe := s.debug_spawn(1, "tank", 30.5, 30.5)
	t.check(valve(s, 0, foe).get("error") == "not_owner", "the enemy's is not ours to open")
	var tank := s.debug_spawn(1, "siege", 28.5, 28.5)
	t.check(valve(s, 1, tank).ok and valve(s, 1, tank).ok, "opening twice is no error")
	var site := s._spawn_building(0, "turret", 20, 30, false)
	t.check(valve(s, 0, site.id).get("error") == "requires_building", "a construction site has to be finished first")


func test_seen() -> void:
	t.section("overpressure: everybody sees the steam")
	var s := sim()
	var tank := s.debug_spawn(1, "tank", 30.5, 30.5)
	var eye := s.debug_spawn(0, "infantry", 27.5, 30.5)
	for id in [tank, eye]:
		s.debug_ent(id).dmg = 0
	s.debug_ent(tank).press = 500
	s.debug_ent(tank).valve = true
	s._update_fog()
	var seen: Array = s.observe(0).visible_enemies.filter(func(e): return int(e.id) == tank)
	t.check(seen.size() == 1 and int(seen[0].pressure) == 50 and not seen[0].has("valve"), "an enemy sees the pressure, not the valve")
	var v: Array = s.view(0).entities.filter(func(e): return int(e.id) == tank)
	t.check(v.size() == 1 and is_equal_approx(float(v[0].pressure), 50.0) and v[0].valve == false and v[0].burst == false, "a visible enemy's pressure dial hides the open lamp")
	for viewer in [1, -1]:
		t.check(s.view(viewer).entities.any(func(e): return e.id == tank and e.valve), "the owner and spectators still see the open lamp (%d)" % viewer)
	var team := sim(true, 7, {"map": "both_banks", "players": [{"faction":"suits","team":"a"}, {"faction":"suits","team":"a"},
		{"faction":"hackers","team":"b"}, {"faction":"hackers","team":"b"}]})
	var w := team.debug_spawn(0, "worker", 27.5, 30.5)
	var ally := team.debug_spawn(1, "tank", 28.5, 30.5)
	team.debug_ent(ally).press = 740
	team.debug_ent(ally).valve = true
	team._update_fog()
	t.check(team.view(0).entities.any(func(e): return e.id == ally and e.valve), "a teammate sees the lamp")
	t.check(team.submit(0, {"tool": "use_ability", "unit": w, "ability": "vent", "target": ally}).get("error") == "bad_args", "a worker cannot shut a teammate's valve")


## Two bots who use it: the same match twice is the same, it is another one than without, and valves are used.
func play(on: bool, ticks: int, level := "hard") -> SimScript:
	var s := sim(on, 11, {"map": "canal_cross"})
	var bots := [Bot.new(0, {"level": level}), Bot.new(1, {"level": level})]
	for i in ticks:
		if i % 20 == 0:
			for p in 2:
				for c in bots[p].decide(s.observe(p), {"tick": i}).commands:
					s.submit(p, c)
		s.step()
	return s


func test_match() -> void:
	t.section("overpressure: a match")
	var a := play(true, 5000)
	var b := play(true, 5000)
	t.check(a.state_hash() == b.state_hash(), "the same match gives the same state")
	var st: Dictionary = a.stats()
	t.check(int(st[0].pressure.opened) > 3 and int(st[1].pressure.opened) > 3, "both bots open valves (%d and %d, burst %d and %d)" % [
		st[0].pressure.opened, st[1].pressure.opened, st[0].pressure.bursts, st[1].pressure.bursts])
	t.check(SimScript.replay_hash(a.config, a.action_log(), 5000) == a.state_hash(), "and its orders alone give it again")
	var h := sim()
	var tank = h.debug_ent(h.debug_spawn(0, "tank", 30.5, 30.5))
	var h0 := h.state_hash()
	for k in ["press", "still_until", "hot_until", "burst_by"]:
		var was: int = tank.get(k)
		tank.set(k, was + 1)
		t.check(h.state_hash() != h0, "the state hash covers %s" % k)
		tank.set(k, was)
	tank.valve = true
	t.check(h.state_hash() != h0, "the state hash covers the valve")
