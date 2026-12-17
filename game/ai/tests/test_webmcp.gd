extends RefCounted
## The WebMCP agent seat without a browser (#86, docs/webmcp.md): tools -> session -> LlmController -> runner.
## scripts/webmcp_check.mjs runs a whole match through a real browser's WebMCP.

const Session := preload("res://ui/webmcp/webmcp_session.gd")
const MatchRunnerScript := preload("res://runner/match_runner.gd")
const Llm := preload("res://ai/llm_controller.gd")
const Cli := preload("res://runner/cli.gd")

var _runner: Object
var _s: RefCounted
var _got: Dictionary = {}
var _next := 0


func run(t: Object) -> bool:
	await _turns(t, "v1")
	await _turns(t, "v2")
	await _late_and_two_seats(t)
	return true


func _setup(ruleset: String, c0: Dictionary, c1: Dictionary) -> String:
	_runner = MatchRunnerScript.new()
	var cfg := {"seed": 7, "max_ticks": 72000, "time_mode": "realtime", "speed": 4.0,
		"players": [{"faction": "hackers", "controller": c0}, {"faction": "suits", "controller": c1}]}
	if ruleset == "v2":
		cfg["ruleset"] = "v2"
		cfg["map"] = "district_two"
	var err: String = _runner.setup(cfg)
	_s = Session.new()
	_s.setup(_runner)
	_got = {}
	_s.replied.connect(func(id: String, r: Dictionary) -> void: _got[id] = r)
	return err


## Call a tool and run the match until it answers.
func _call(tool: String, args: Dictionary = {}) -> Dictionary:
	_next += 1
	var id := str(_next)
	_s.call_tool(id, Session.PREFIX + tool, args)
	var tree := Engine.get_main_loop() as SceneTree
	var t0 := Time.get_ticks_msec()
	var last := Time.get_ticks_usec()
	while not _got.has(id) and Time.get_ticks_msec() - t0 < 10000:
		var now := Time.get_ticks_usec()
		if _s.is_joined:
			await _runner.advance_realtime((now - last) / 1000000.0)
		last = now
		_s.poll()
		await tree.process_frame
	return _got.get(id, {"error": "no reply"})


func _turns(t: Object, ruleset: String) -> void:
	t.eq(_setup(ruleset, {"type": "webmcp"}, {"type": "scripted", "level": "normal"}), "", ruleset + " setup")
	t.eq(_s.seats, [0], ruleset + " one agent seat")

	var how: Dictionary = await _call("how_to_play")
	var obs: Dictionary = _runner.sim.observe(0)
	var seat := Llm.new(0, {"type": "webmcp"}, "hackers", _s.client(0))
	var system := String(seat.build_messages(obs, {})[0].content)
	t.check(String(how.how_to_play).ends_with(system), ruleset + " how_to_play carries the model seats' system prompt")
	t.eq(how.ruleset, ruleset, ruleset + " ruleset")
	t.check(how.commands.any(func(c): return c.tool == "gather"), ruleset + " command list")
	t.check(not _s.is_joined, ruleset + " reading the rules does not start the match")
	var st: Dictionary = await _call("match_status")
	t.eq(st.phase, "waiting_to_start", ruleset + " status before the first look")

	st = await _call("get_state")
	t.eq(st.get("turn", -1), 1, ruleset + " first turn")
	t.check(String(st.state).contains("STATE\n") and String(st.state).begins_with("Tick " if ruleset == "v1" else "You play the HACKERS."),
		ruleset + " state is the model seats' message")
	t.check(not st.has("obs") and not st.has("observation"), ruleset + " no raw observation")

	var bad: Dictionary = await _call("give_orders", {"turn": 99, "commands": []})
	t.check(String(bad.get("error", "")).contains("the open turn is 1"), ruleset + " a stale turn is refused: " + str(bad))
	bad = await _call("give_orders", {"turn": 1, "commands": ["gather"]})
	t.check(bad.has("error") and bad.has("not_commands"), ruleset + " a command without a tool is refused")

	var workers: Array = []
	for u in obs.own.units:
		if u.type == "worker":
			workers.append(float(u.id))   # as JSON numbers arrive
	var node := -1
	for n in obs.get("visible_resources", []):
		node = int(n.id)
		break
	var r: Dictionary = await _call("give_orders", {"turn": 1.0, "plan": "Mine brass.", "commands": [
		{"tool": "gather", "units": workers, "node": float(node)}, {"tool": "fly", "units": workers}, {"tool": "wait", "ticks": 10.0}]})
	var o: Dictionary = r.get("orders", {})
	t.check(o.get("accepted", []).any(func(c): return c.tool == "gather"), ruleset + " gather accepted: " + str(o))
	t.eq(o.get("rejected", []).size(), 1, ruleset + " the unknown command is rejected with a reason")
	t.check(int(o.get("think_ticks", 0)) >= 1, ruleset + " thinking is charged as game time")
	t.eq(r.get("turn", -1), 2, ruleset + " give_orders returns the next turn")
	t.check(String(r.get("state", "")).contains("Last turn:"), ruleset + " the next state reports the last turn")
	t.check(String(r.get("state", "")).contains("Mine brass."), ruleset + " the plan comes back as a note")
	_s.close()
	_runner.finish()


func _late_and_two_seats(t: Object) -> void:
	_setup("v1", {"type": "webmcp", "max_think_ms": 400}, {"type": "scripted", "level": "normal"})
	await _call("get_state")
	var tree := Engine.get_main_loop() as SceneTree
	var t0 := Time.get_ticks_msec()
	var last := Time.get_ticks_usec()
	while Time.get_ticks_msec() - t0 < 1500:   # a silent agent: turns run out, the match goes on
		var now := Time.get_ticks_usec()
		await _runner.advance_realtime((now - last) / 1000000.0)
		last = now
		await tree.process_frame
	t.check(int(_runner.sim.tick) > 60, "the match runs on with a silent agent (tick %d)" % int(_runner.sim.tick))
	t.check(int(_runner.agents[0].n_decisions) >= 1, "expired turns are decisions with no orders")
	var late: Dictionary = await _call("give_orders", {"turn": 1, "commands": []})
	t.check(late.has("error"), "orders for an expired turn are refused")
	_runner.finish()
	var over: Dictionary = await _call("match_status")
	t.eq(over.phase, "over", "status after the end")
	t.check(String(over.get("result", "")) != "", "a result")
	_s.close()
	var closed: Dictionary = await _call("get_state")
	t.check(closed.has("error"), "a closed session answers with an error")

	_setup("v1", {"type": "webmcp"}, {"type": "webmcp"})
	var none: Dictionary = await _call("get_state")
	t.check(String(none.get("error", "")).contains("seat"), "two agent seats need the seat named")
	var two: Dictionary = await _call("get_state", {"seat": 2})
	t.eq(two.get("seat", 0), 2, "seat 2")
	t.check(String(two.get("state", "")) != "", "seat 2 gets its state")
	t.eq(Cli.controller_from_shorthand("webmcp").type, "webmcp", "--p0=webmcp")
	_s.close()
	_runner.finish()
