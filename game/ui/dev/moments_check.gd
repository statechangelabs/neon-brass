extends SceneTree
## godot --headless --path game -s res://ui/dev/moments_check.gd
## Optional -- <replay> <trace> also runs the real end-screen job and each selected replay.
const Select := preload("res://runner/moments.gd")
const Review := preload("res://ui/moment_review.gd")
const Job := preload("res://runner/moment_job.gd")
const U := preload("res://runner/rutil.gd")
var failed := 0
var passed := 0

class Online extends RefCounted:
	var over := false
	var client := {"end_msg": {}}
	func is_over() -> bool:
		return over

func _check(ok: bool, label: String) -> void:
	if ok:
		passed += 1
	else:
		printerr("FAIL ", label)
		failed += 1

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var d := MatchDriver.new()
	_check(not Review.allowed(d), "running match")
	d.online = Online.new()
	d.finished = true
	_check(not Review.allowed(d), "local end, peer still playing")
	d.online.over = true
	_check(not Review.allowed(d), "no online result")
	d.online_result = {"winner": 1}
	_check(not Review.allowed(d), "waiting for server confirmation")
	d.config = {"players": [{}, {}, {}, {}]}
	d.online.client.end_msg = {"t": "end", "reason": "forfeit", "winner": -1}
	_check(not Review.allowed(d), "local four-seat forfeit must not lift fog")
	d.online.client.end_msg = {"t": "end", "reason": "finished", "winner": 1}
	_check(Review.allowed(d), "completed online match")
	d.free()
	var world := [{"type": "event", "event": "build_done", "tick": 135, "to": 9, "x": 7, "y": 8},
		{"type": "event", "event": "mast_capture", "tick": 680, "to": 4, "x": 12, "y": 11, "owner": 2, "prev_owner": 3},
		{"type": "event", "event": "death", "tick": 1100, "to": 1, "x": 52, "y": 13, "unit_type": "hq", "owner": 1},
		{"type": "world_end", "tick": 1101, "ok": true}]
	var orders := [
		{"id": "s2.d1.c0", "seat": 2, "decision": "s2.d1", "tick": 34, "decided_tick": 19, "ok": true,
		"cmd": {"tool": "build", "building": "barracks"}, "facts": [{"what": "site_placed", "entity": 9},
		{"what": "finished", "entity": 9, "entity_type": "barracks"}]},
		{"id": "s2.d2.c0", "seat": 2, "decision": "s2.d2", "tick": 149, "decided_tick": 144, "ok": true,
		"cmd": {"tool": "move"}, "facts": [{"what": "mast_taken", "mast": 4}, {"what": "mast_held", "mast": 4}]},
		{"id": "s0.d5.c0", "seat": 0, "decision": "s0.d5", "tick": 740, "decided_tick": 740, "ok": true,
		"cmd": {"tool": "attack"}, "facts": [{"what": "hit_on_death", "tick": 1100, "entity": 1, "unit": 14, "entity_type": "hq", "link": "while"}]}]
	var notes := {"s2.d2": {"reply": "Cross the river.", "coach": "Take a mast."}}
	var chosen := Select.new().choose(world, orders, notes)
	_check(chosen.size() == 3, "three supported scenes")
	_check(chosen.map(func(m): return m.tick) == [135, 680, 1100], "chronological")
	_check(chosen[1].issued == 144 and chosen[1].order == "s2.d2.c0", "decision tick distinct from application")
	_check(chosen[1].coach == notes["s2.d2"].coach and chosen[1].reply == notes["s2.d2"].reply, "coach and model follow decision")
	var words := preload("res://ui/moment_words.gd").new(["hackers", "suits", "breakers", "lamplighters"], 2,
		{"width": 64, "height": 64}, [0, 1, 2, 3])
	words.describe(chosen)
	_check(chosen[1].x == 12 and chosen[1].y == 11 and "from the Lamplighters" in chosen[1].text, "changed hands, third and fourth seats")
	_check("You took" in chosen[1].text and "northwest" in chosen[1].text, "player and location")
	_check("Corporate Tower" in chosen[2].text and not "tick" in chosen[2].text, "faction building instead of ids")
	_check("ordered at 0:07" in chosen[1].reference, "observation time of the actual decision")
	_check(Select.new().choose(world, orders.slice(0, 2)).is_empty(), "ordinary short result")
	var clock_end := world.duplicate(true)
	clock_end.remove_at(2)
	clock_end.back().merge({"winner": 4, "winners": [], "win_reason": "tick_cap"})
	var timed := orders.duplicate(true)
	timed[2].merge({"n": 3, "cmd": {"tool": "move", "x": 8, "y": 9}, "facts": []}, true)
	var ending := Select.new().choose(clock_end, timed)
	_check(ending.size() == 3 and ending.back().kind == "finish" and ending.back().tick == 1101, "clock finish kept")
	_armies()
	world.back().ok = false
	_check(Select.new().choose(world, orders).is_empty(), "failed replay")
	var args := OS.get_cmdline_user_args()
	if args.size() == 2:
		_real(U.resolve_path(args[0]), U.resolve_path(args[1]))
	print("Moment checks: %d passed, %d failed" % [passed, failed])
	quit(1 if failed else 0)

func _real(path: String, trace: String) -> void:
	var rep: Dictionary = U.read_json(path)
	var j := Job.new()
	j.run(path, trace, rep.ticks, "wrong")
	_check(j.result.is_empty(), "stale replay rejected")
	j.run(path, trace, rep.ticks, rep.final_hash_hex)
	_check(not j.result.is_empty(), "verified reconstruction")
	if j.result.is_empty():
		return
	for m in j.result.moments:
		var d := MatchDriver.new()
		d.start_excerpt(rep.config, j.result.actions, m)
		var baseline: int = m.state.state_hash()
		_check(d.sim.tick == maxi(0, m.tick - Job.LEAD), "camera lead")
		# Compare a fresh seek against the cached simulation, including the final replay hash.
		var reference := MatchDriver.new()
		_check(reference.start_replay(path), "read original replay")
		reference.seek(d.sim.tick)
		_check(reference.sim.state_hash() == d.sim.state_hash(), "seek state")
		while not d.finished:
			d._replay_process(0.1)
		reference.seek(d.sim.tick)
		if d.sim.tick == rep.ticks:
			reference._replay_process(0.05)
		_check(d.sim.tick == m.until and d.sim.state_hash() == reference.sim.state_hash(), "excerpt reaches same state")
		_check(m.state.state_hash() == baseline, "second viewing still starts from the same state")
		d.free()
		reference.free()

func _sample(t: int, a: int, b: int) -> Dictionary:
	var entities := []
	for i in a:
		entities.append({"seat": 0, "id": i, "cost": 100, "type": "tank", "order": "move"})
	for i in b:
		entities.append({"seat": 1, "id": i+10, "cost": 100, "type": "tank", "order": "idle"})
	return {"tick": t, "entities": entities}

func _armies() -> void:
	var lead := preload("res://runner/army_lead.gd").new()
	var losses := [{"owner": 0, "to": 2, "tick": 103, "x": 12, "y": 20},
		{"owner": 0, "to": 3, "tick": 136, "x": 21, "y": 20},
		{"owner": 0, "to": 4, "tick": 806, "x": 50, "y": 9}]
	var orders := {2: {}, 3: {}, 4: {}}
	for s in [_sample(0, 5, 5), _sample(900, 2, 5), _sample(1500, 3, 5), _sample(2100, 3, 5)]:
		lead.add(s, [0, 1])
	var swing := lead.find(losses, orders)
	_check(swing.get("change") == 300 and swing.get("held") == 200, "scattered casualties, partial recovery")
	_check(swing.anchor.to in [2, 3], "camera seeks the largest concentration")
	for same in [true, false]:
		var other := preload("res://runner/army_lead.gd").new()
		other.add(_sample(0, 5, 5), [0, 1])
		other.add(_sample(900, 2, 2 if same else 5), [0, 1])
		other.add(_sample(1200, 5, 5), [0, 1])
		_check(other.find(losses, orders).is_empty(), "equal exchange or fully recovered")
