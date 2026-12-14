extends RefCounted
## Friction self-test (issue #59, docs/friction.md), run by selftest_v2.gd: `t` is that SceneTree, which gives
## check/section and its map, bot and unit helpers. Rate checks set their knobs explicitly (one effect at a time), so
## retuning the presets in data/v2/friction.json does not break them; tolerances are about 3 standard deviations.

const SimScript := preload("res://sim/sim.gd")

var t


func run(tt) -> void:
	t = tt
	test_config()
	test_off_identical()
	test_latency()
	test_late_arrival()
	test_variance()
	test_unit_failure()
	test_building_failure()
	test_wear()
	test_determinism()
	test_hash_coverage()


func cfg(fr: Variant, seed: int = 7, map: Dictionary = {}) -> Dictionary:
	var c := {"ruleset": "v2", "seed": seed, "map": map if not map.is_empty() else t.std_map(),
		"players": [{"faction": "hackers"}, {"faction": "suits"}]}
	if fr != null:
		c["friction"] = fr
	return c


func sim(fr: Variant, seed: int = 7) -> SimScript:
	return SimScript.new(cfg(fr, seed))


## Friction with only one effect on: the "off" preset (all zero) plus that effect's knobs.
func only(eff: String, knobs: Dictionary) -> Dictionary:
	return {"level": "off", eff: knobs}


func fstat(s: SimScript, p: int) -> Dictionary:
	return s.stats()[p]["friction"]


func notes_with(s: SimScript, p: int, text: String) -> int:
	var n := 0
	for nt in s.players[p].notes:
		if String(nt[1]).contains(text):
			n += 1
	return n


func events_of(s: SimScript, type: String, since: int) -> Array:
	return s.events_since(since).filter(func(e): return e["type"] == type)


func test_config() -> void:
	t.section("friction: config and records")
	var s0 := sim(null)
	t.check(s0.friction_level() == "off" and s0.friction_info().is_empty() and not s0._fr_on, "no friction key -> off")
	t.check(not s0.observe(0).has("friction") and not s0.stats()[0].has("friction"), "off: no friction key in observe() or stats()")
	var zero := {"level": "low", "order_latency": {"chance_pct": 0}, "production_variance": {"pct": 0},
		"production_failure": {"unit_pct": 0, "building_pct": 0}, "building_wear": {"chance_pct": 0}}
	for spec in ["off", "", {"level": "off"}, zero, "extreme", {"level": "nope"}, 3]:
		var s := sim(spec)
		t.check(s.friction_level() == "off" and not s._fr_on and s.friction_info().is_empty(), "friction %s -> off" % [spec])
	var v1 := SimScript.new({"seed": 1, "map": "res://data/maps/test_small.json", "friction": "high"})
	t.check(v1.friction_level() == "off" and not v1._fr_on, "v1 ignores friction (v2 only)")
	var levels: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/v2/friction.json"))["levels"]
	for lv in ["low", "medium", "high"]:
		var s := sim(lv)
		var fi := s.friction_info()
		var same := true
		for eff in levels[lv]:
			for kn in levels[lv][eff]:
				if int(fi[eff][kn]) != int(levels[lv][eff][kn]):
					same = false
		t.check(s.friction_level() == lv and s._fr_on and same, "%s: on, knobs from data/v2/friction.json" % lv)
		t.check(s.observe(0).get("friction", {}) == fi and s.observe(1).get("friction", {}) == fi, "%s: observe().friction for both players" % lv)
		t.check(s.stats()[0]["friction"].keys() == SimScript.FR_COUNTERS, "%s: stats()[p].friction counters" % lv)
	var sc := sim({"level": "low", "order_latency": {"chance_pct": 80}})
	t.check(sc.friction_level() == "custom" and sc._fr_lat == 80 and sc._fr_var == int(levels["low"]["production_variance"]["pct"]),
		"an override -> level custom, the other knobs kept")
	t.check(sim({"level": "low", "order_latency": {"chance_pct": 15}}).friction_level() == "low", "an override equal to the preset keeps the level")
	var sw := sim(only("building_wear", {"chance_pct": 5, "damage_pct": 3}))
	t.check(sw._fr_on and sw._fr_wear == 5 and sw._fr_lat == 0 and sw._fr_var == 0 and sw._fr_fail_u == 0 and sw._fr_fail_b == 0,
		"off plus one effect -> only that effect")
	var cl := sim({"level": "high", "order_latency": {"chance_pct": 250, "min_ticks": 50, "max_ticks": 10}, "production_variance": {"pct": 500}})
	t.check(cl._fr_lat == 100 and cl._fr_lat_min == 50 and cl._fr_lat_max == 50 and cl._fr_var == 90, "knobs are clamped")


## With friction off (missing, "off" or {"level": "off"}) a match is the same: hashes, log, observe, stats, rng.
## (Byte identity with the code before friction is checked across revisions by harness/prompt_identity.py --matches.)
func test_off_identical() -> void:
	t.section("friction: off is identical")
	var h0: Array = []
	var s0 = t.play2(cfg(null, 42), 4000, h0)
	for spec in ["off", {"level": "off"}]:
		var h: Array = []
		var s = t.play2(cfg(spec, 42), 4000, h)
		t.check(h == h0 and JSON.stringify(s.action_log()) == JSON.stringify(s0.action_log()), "friction %s: same hashes and action log as no key" % [spec])
		t.check(JSON.stringify(s.observe(0)) == JSON.stringify(s0.observe(0)) and JSON.stringify(s.view(1)) == JSON.stringify(s0.view(1))
			and JSON.stringify(s.stats()) == JSON.stringify(s0.stats()), "friction %s: same observe(), view() and stats()" % [spec])
		t.check(s.rng.state == s0.rng.state and s.events_since(0) == s0.events_since(0), "friction %s: no extra rng draw, same events" % [spec])


func test_latency() -> void:
	t.section("friction: order latency")
	var s := sim(only("order_latency", {"chance_pct": 40, "min_ticks": 10, "max_ticks": 30}), 11)
	var w: int = t.first_of(s, 0, "worker")
	var n := 400
	for i in n:
		s.submit(0, {"tool": "move", "units": [w], "x": 10.0 + (i % 5), "y": 10.0})
		s.step()
	var fr := fstat(s, 0)
	t.check(fr["orders"] == n, "every due order rolls once (%d)" % fr["orders"])
	var rate: float = float(fr["late_orders"]) / int(fr["orders"])
	t.check(absf(rate - 0.40) < 0.075, "late rate %.3f ~ chance_pct 40" % rate)
	var lates: Array = s.action_log().filter(func(a): return a.has("late"))
	t.check(lates.size() == fr["late_orders"], "each late order is in the action log with its delay (%d)" % lates.size())
	t.check(lates.all(func(a): return int(a["late"]) >= 10 and int(a["late"]) <= 30), "delays within min_ticks..max_ticks")
	var mean: float = float(fr["late_ticks"]) / maxi(1, int(fr["late_orders"]))
	t.check(absf(mean - 20.0) < 2.5, "mean delay %.1f ~ 20 ticks" % mean)
	t.check(notes_with(s, 0, "delayed: move +") > 0 and notes_with(s, 1, "delayed") == 0, "the player's events say which orders were delayed (and only theirs)")
	var oe := events_of(s, "order_late", s.tick - 400)
	t.check(not oe.is_empty() and oe.all(func(e): return int(e["owner"]) == 0 and e["tool"] == "move" and int(e["arrive"]) == int(e["tick"]) + int(e["delay"])),
		"order_late events: owner, tool, delay, arrive")
	var ev_note := false
	for e in s.observe(0)["events"]:
		if String(e).begins_with("friction: "):
			ev_note = true
	t.check(ev_note, "observe().events carries the friction notes")
	var s1 := sim(only("order_latency", {"chance_pct": 40, "min_ticks": 10, "max_ticks": 30}), 11)
	s1.submit(0, {"tool": "move", "units": [999], "x": 5.0, "y": 5.0})   # rejected at submit: never rolls
	s1.step()
	t.check(fstat(s1, 0)["orders"] == 0 and s1.rng.state == sim(null, 11).rng.state, "a rejected command makes no draw")


## A late order applies when it arrives (charged then), is checked again then, and still reserves while in transit.
func test_late_arrival() -> void:
	t.section("friction: late orders arrive and are checked again")
	var fr := only("order_latency", {"chance_pct": 100, "min_ticks": 20, "max_ticks": 20})
	var s := sim(fr, 3)
	var hq: int = t.first_of(s, 0, "hq")
	s.debug_set_brass(0, 60)
	t.check(s.submit(0, {"tool": "train", "building": hq, "unit": "worker"})["ok"], "train accepted at submit")
	s.step()
	var spent0: int = s.players[0].brass_spent
	t.check(s._late.size() == 1 and s.debug_ent(hq).queue.is_empty() and s.players[0].brass == 60, "the order is in transit: not queued, not charged")
	t.check(t.err(s.submit(0, {"tool": "train", "building": hq, "unit": "worker"})) == "cant_afford", "an order in transit still reserves its brass at submit")
	t.run(s, 19)
	t.check(s.debug_ent(hq).queue.is_empty() and s._late.size() == 1, "not applied before it arrives")
	t.run(s, 1)
	t.check(s.debug_ent(hq).queue.size() == 1 and s.players[0].brass_spent == spent0 + 45 and s._late.is_empty(), "applied when it arrives, 20 ticks late (charged then)")
	var s2 := sim(fr, 3)
	var hq2: int = t.first_of(s2, 0, "hq")
	s2.debug_set_brass(0, 60)
	s2.submit(0, {"tool": "train", "building": hq2, "unit": "worker"})
	s2.step()
	s2.debug_set_brass(0, 10)
	t.run(s2, 20)
	t.check(s2.debug_ent(hq2).queue.is_empty() and fstat(s2, 0)["late_rejected"] == 1 and notes_with(s2, 0, "late train rejected at apply: cant_afford") == 1,
		"a late order that no longer fits is rejected on arrival, with a note")


func test_variance() -> void:
	t.section("friction: production time variance")
	var s := sim(only("production_variance", {"pct": 30}), 5)
	var hq: int = t.first_of(s, 0, "hq")
	s.debug_set_brass(0, 100000)
	var listed: int = s._train_ticks(0, "hackers", "worker")
	var times: Array = []
	var left_ok := true
	for i in 40:
		var t0: int = s.tick
		s.submit(0, {"tool": "train", "building": hq, "unit": "worker"})
		s.step()
		var lt := int(t.bld_obs(s.observe(0), hq)["queue"][0]["left_ticks"])
		while not s.debug_ent(hq).queue.is_empty() and s.tick - t0 < listed * 2:
			s.step()
		times.append(s.tick - t0)
		left_ok = left_ok and lt == s.tick - t0 - 1
		for e in events_of(s, "train_done", t0):
			t.kill(s, int(e["to"]))
	var lo: int = times.min()
	var hi: int = times.max()
	var mean := float(times.reduce(func(a, b): return a + b, 0)) / times.size()
	var distinct := {}
	for x in times:
		distinct[x] = true
	t.check(lo >= listed * 70 / 100 and hi <= (listed * 130 + 99) / 100, "train times %d..%d within listed %d +-30%%" % [lo, hi, listed])
	t.check(distinct.size() >= 10 and absf(mean / listed - 1.0) < 0.06, "train times vary around the listed time (mean %.1f, %d values)" % [mean, distinct.size()])
	t.check(left_ok, "observe() left_ticks counts down the drawn time")
	# construction: the build time is drawn when the site is placed
	var spot: Array = s.observe(0)["available"]["build_spots"]["3x3"][0]
	var w: int = t.first_of(s, 0, "worker")
	var bt: int = int(s.bdata["barracks"]["hackers"]["build_ticks"])
	var tot: Array = []
	for i in 20:
		s.submit(0, {"tool": "build", "unit": w, "building": "barracks", "x": spot[0], "y": spot[1]})
		s.step()
		var site: int = t.first_of(s, 0, "barracks")
		tot.append(s.debug_ent(site).btotal)
		t.kill(s, site)
	var dt := {}
	for x in tot:
		dt[x] = true
	t.check(tot.min() >= bt * 70 / 100 and tot.max() <= (bt * 130 + 99) / 100 and dt.size() >= 8,
		"build times %d..%d within listed %d +-30%% (%d values)" % [tot.min(), tot.max(), bt, dt.size()])


func test_unit_failure() -> void:
	t.section("friction: production failure (units)")
	var s := sim(only("production_failure", {"unit_pct": 25, "refund_pct": 40}), 9)
	var hq: int = t.first_of(s, 0, "hq")
	s.debug_set_brass(0, 100000)
	var cost := int(s.udata["worker"]["hackers"]["cost"])
	var refund := cost * 40 / 100
	var n := 160
	var fails := 0
	var ok := true
	for i in n:
		var t0: int = s.tick
		s.submit(0, {"tool": "train", "building": hq, "unit": "worker"})
		s.step()
		var b = s.debug_ent(hq)
		b.qprog = s._head_ticks(b) - 1
		var pop0: int = s._pop_used(0)
		var brass0: int = s.players[0].brass
		s.step()
		var done := events_of(s, "train_done", t0)
		var failed := events_of(s, "train_failed", t0)
		if not failed.is_empty():
			fails += 1
			ok = ok and done.is_empty() and int(failed[0]["refund"]) == refund and s.players[0].brass >= brass0 + refund \
				and s._pop_used(0) == pop0 - 1 and b.queue.is_empty()
		else:
			ok = ok and done.size() == 1
			t.kill(s, int(done[0]["to"]))
	var fr := fstat(s, 0)
	var rate := float(fails) / n
	t.check(absf(rate - 0.25) < 0.1, "unit failure rate %.3f ~ unit_pct 25 (%d of %d)" % [rate, fails, n])
	t.check(ok, "a failed unit never appears, frees its pop and refunds refund_pct of its cost (%d)" % refund)
	t.check(fr["units_finished"] == n and fr["units_failed"] == fails and fr["refunded"] == fails * refund
		and s.players[0].units_built == n - fails, "counters: units_finished, units_failed, refunded; units_built counts real units")
	t.check(notes_with(s, 0, "failed in production at hq") > 0, "the player's events report the failure")


func test_building_failure() -> void:
	t.section("friction: production failure (buildings)")
	var s := sim(only("production_failure", {"building_pct": 30, "refund_pct": 50}), 21)
	s.debug_set_brass(0, 100000)
	var spot: Array = s.observe(0)["available"]["build_spots"]["3x3"][0]
	var w: int = t.first_of(s, 0, "worker")
	var cost := int(s.bdata["barracks"]["hackers"]["cost"])
	var n := 100
	var fails := 0
	var ok := true
	for i in n:
		var t0: int = s.tick
		s.submit(0, {"tool": "build", "unit": w, "building": "barracks", "x": spot[0], "y": spot[1]})
		s.step()
		var site: int = t.first_of(s, 0, "barracks")
		var b = s.debug_ent(site)
		b.bprog = b.btotal - 1
		t.place(s, w, spot[0] - 0.5, spot[1] + 0.5)
		var brass0: int = s.players[0].brass
		var lost0: int = s.players[0].buildings_lost
		s.step()
		var failed := events_of(s, "build_failed", t0)
		if not failed.is_empty():
			fails += 1
			ok = ok and not s.ents.has(site) and not s.is_blocked(spot[0] + 1, spot[1] + 1) and int(failed[0]["refund"]) == cost / 2 \
				and s.players[0].brass >= brass0 + cost / 2 and events_of(s, "build_done", t0).is_empty() \
				and events_of(s, "death", t0).filter(func(e): return int(e["to"]) == site).is_empty() \
				and s.debug_ent(w).order == SimScript.O_IDLE and s.players[0].buildings_lost == lost0
		else:
			ok = ok and b.done and events_of(s, "build_done", t0).size() == 1
			t.kill(s, site)
	var fr := fstat(s, 0)
	var rate := float(fails) / n
	t.check(absf(rate - 0.30) < 0.14, "building failure rate %.3f ~ building_pct 30 (%d of %d)" % [rate, fails, n])
	t.check(ok, "a failed site is removed (tiles freed, no death event, not a building loss), half its cost refunded, builder idle")
	t.check(fr["sites_finished"] == n and fr["buildings_failed"] == fails, "counters: sites_finished, buildings_failed")
	t.check(notes_with(s, 0, "failed to complete") > 0, "the player's events report the failure")


func test_wear() -> void:
	t.section("friction: building wear")
	var s := sim(only("building_wear", {"interval_ticks": 20, "chance_pct": 10, "damage_pct": 2, "floor_pct": 50}), 13)
	for p in 2:
		for k in 3:
			s.debug_spawn(p, "barracks", 18 + 4 * k if p == 0 else 26 - 4 * k, 12 if p == 0 else 33)
	t.run(s, 4001)
	var checks := 0
	var hits := 0
	for p in 2:
		checks += fstat(s, p)["wear_checks"]
		hits += fstat(s, p)["wear_hits"]
	var rate := float(hits) / checks
	t.check(checks == 200 * 8, "every finished building rolls every interval_ticks (%d)" % checks)
	t.check(absf(rate - 0.10) < 0.025, "wear rate %.3f ~ chance_pct 10" % rate)
	var floor_ok := true
	var worn := 0
	for e in s._order:
		if e.alive and e.kind == SimScript.K_BUILDING:
			floor_ok = floor_ok and e.hp >= e.max_hp / 2
			if e.hp < e.max_hp:
				worn += 1
	t.check(floor_ok and worn >= 6, "wear never goes below floor_pct (%d of 8 buildings worn)" % worn)
	var we := events_of(s, "wear", s.tick - 500)
	t.check(not we.is_empty() and we.all(func(e): return int(e["damage"]) > 0 and int(e["damage"]) <= 2200 * 2 / 100), "wear events with damage")
	t.check(notes_with(s, 0, "friction: wear on") > 0 and notes_with(s, 0, "under attack") == 0, "the owner's events report wear; no attack alert")


## Friction on: same seed -> same match, the action log and the deep copy replay it, other seeds diverge.
func test_determinism() -> void:
	t.section("friction: determinism and replay")
	var c := cfg("high", 42)
	c["rules"] = {"mast": {"victory_ticks": 2400}}
	var h1: Array = []
	var h2: Array = []
	var s1 = t.play2(c, 6000, h1)
	var s2 = t.play2(c, 6000, h2)
	t.check(h1.size() >= 50 and h1 == h2, "same seed -> identical state_hash every 100 ticks (%d samples)" % h1.size())
	var tot := {}
	for p in 2:
		for k in fstat(s1, p):
			tot[k] = int(tot.get(k, 0)) + int(fstat(s1, p)[k])
	print("  high friction, 6000 ticks: %s" % [tot])
	t.check(tot["late_orders"] > 0 and tot["wear_hits"] > 0 and tot["units_finished"] > 0, "late orders, wear and production happened")
	t.check(Sim_replay(c, s1) == s1.state_hash(), "replay from action_log reproduces the final hash")
	var back: Array = JSON.parse_string(JSON.stringify(s1.action_log()))
	var cb: Dictionary = JSON.parse_string(JSON.stringify(c))
	t.check(SimScript.replay_hash(cb, back, s1.tick) == s1.state_hash(), "replay survives a JSON round trip")
	var ho: Array = []
	var c0 := c.duplicate()
	c0.erase("friction")
	t.play2(c0, 3000, ho)
	t.check(ho != h1.slice(0, ho.size()), "friction high changes the match (same seed)")
	var h3: Array = []
	var c3 := c.duplicate()
	c3["seed"] = 43
	t.play2(c3, 3000, h3)
	t.check(h3 != h1.slice(0, h3.size()), "different seed -> different trajectory")
	if ResourceLoader.exists("res://runner/state_clone.gd"):
		var SC = load("res://runner/state_clone.gd")
		var hm: Array = []
		var sm = t.play2(c, 3000, hm)
		var cp = SC.copy(sm, {})
		t.check(cp.state_hash() == sm.state_hash() and cp._late.size() == sm._late.size(), "runner state_clone copy keeps the hash and the orders in transit")
		var hc: Array = []
		var hs: Array = []
		for i in 400:
			cp.step()
			hc.append(cp.state_hash())
		for i in 400:
			sm.step()
			hs.append(sm.state_hash())
		t.check(hc == hs, "a cloned friction sim evolves exactly like the original")


func Sim_replay(c: Dictionary, s) -> int:
	return SimScript.replay_hash(c, s.action_log(), s.tick)


func test_hash_coverage() -> void:
	t.section("friction: state_hash coverage")
	var s := sim("medium")
	var hq: int = t.first_of(s, 0, "hq")
	var h := s.state_hash()
	s._late.append([s.tick + 5, 1, 0, {"tool": "stop", "units": []}])
	t.check(s.state_hash() != h, "state_hash covers orders in transit")
	s._late.clear()
	s.debug_ent(hq).qvar = 7
	t.check(s.state_hash() != h, "state_hash covers the train-time draw")
	s.debug_ent(hq).qvar = 0
	s.debug_ent(hq).btotal += 1
	t.check(s.state_hash() != h, "state_hash covers the build-time draw")
	s.debug_ent(hq).btotal -= 1
	t.check(s.state_hash() == h, "state_hash restored")
	var so := sim(null)
	var ho := so.state_hash()
	so.debug_ent(hq).qvar = 7
	t.check(so.state_hash() == ho, "friction off: the hash formula is unchanged")
