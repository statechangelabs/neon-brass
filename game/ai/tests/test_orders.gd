extends RefCounted
## Player orders (docs/orders.md, #51): the strategy form, the ORDERS block, the prompt invariants (the system prompt
## never changes; benchmark prompts are byte-identical to before) and the runner's order delivery and wake-up.

const Orders = preload("res://ai/orders.gd")
const Prompt = preload("res://ai/prompt.gd")
const Ctl = preload("res://ai/llm_controller.gd")
const Factory = preload("res://ai/controller_factory.gd")
const Runner = preload("res://runner/match_runner.gd")
const Fixtures = preload("res://ai/dev/fixtures.gd")


## A client that answers instantly: a PLAN line and wait(200). Records the messages it was sent.
class StubClient extends RefCounted:
	var backend := "stub"
	var model := "stub"
	var native_tools := true
	var hybrid_prompt := false
	var extra := {}
	var calls: Array = []

	func probe() -> Dictionary:
		return {"ok": true}

	func chat(messages: Array, _tools: Array, _opts: Dictionary) -> Dictionary:
		calls.append(messages.duplicate(true))
		return {"ok": true, "content": "PLAN: holding.", "thinking": "",
			"tool_calls": [{"name": "wait", "arguments": {"ticks": 200}}], "tokens": {}}


## A client whose call stays in flight until the test releases it, so an order can arrive mid-flight.
class SlowClient extends RefCounted:
	signal release()
	var backend := "stub"
	var model := "stub"
	var native_tools := true
	var hybrid_prompt := false
	var extra := {}
	var calls: Array = []
	var hold := false

	func probe() -> Dictionary:
		return {"ok": true}

	func chat(messages: Array, _tools: Array, _opts: Dictionary) -> Dictionary:
		calls.append(messages.duplicate(true))
		if hold:
			hold = false
			await release
		return {"ok": true, "content": "PLAN: holding.", "thinking": "",
			"tool_calls": [{"name": "wait", "arguments": {"ticks": 200}}], "tokens": {}}


func _ctl(cfg: Dictionary, faction: String = "hackers", client: RefCounted = null) -> Object:
	var base := {"type": "llm", "backend": "ollama", "model": "stub"}
	base.merge(cfg, true)
	var c = Ctl.new(0, base, faction, client if client != null else StubClient.new())
	return c


## Run decide() in the background and hand its result to `out` when it finishes.
func _decide_into(out: Dictionary, ctl: Object, obs: Dictionary, ctx: Dictionary) -> void:
	out["d"] = await ctl.decide(obs, ctx)


## Start a decision and return once its model call is in flight (the client is holding the answer).
func _start_in_flight(ctl: Object, client: SlowClient, obs: Dictionary, ctx: Dictionary, out: Dictionary) -> void:
	client.hold = true
	var before: int = client.calls.size()
	_decide_into(out, ctl, obs, ctx)
	while client.calls.size() == before:
		await Engine.get_main_loop().process_frame


## Let a held model call finish and return the decision record.
func _finish_in_flight(client: SlowClient, out: Dictionary) -> Dictionary:
	client.release.emit()
	while not out.has("d"):
		await Engine.get_main_loop().process_frame
	return out["d"]


func run(t) -> bool:
	# --- form -> strategy text --------------------------------------------------------------------------------------
	t.eq(Orders.mode_of({}), "benchmark", "no mode -> benchmark")
	t.eq(Orders.mode_of({"mode": "Coached"}), "coached", "mode is case-insensitive")
	t.eq(Orders.mode_of({"mode": "cheat"}), "benchmark", "unknown mode -> benchmark")
	t.eq(Orders.fields_for("v1"), ["opening", "army", "attack"], "v1 form has no doctrine or masts")
	t.eq(Orders.fields_for("v2"), ["opening", "army", "doctrine", "masts", "attack"], "v2 form fields")
	var s := Orders.compile({"opening": "boom", "doctrine": "overclock", "masts": "contest"}, "  Keep two turrets\nat the natural. ", "hackers", "v2")
	t.eq(s, "Expand early: take a second base before building a big army. Research the Overclock doctrine. Contest the masts for their income and vision. Keep two turrets at the natural.",
		"fields in form order, then notes, whitespace collapsed")
	t.eq(Orders.compile({}, "", "hackers", "v2"), "", "empty form -> no strategy")
	t.eq(Orders.compile({"army": "drone", "doctrine": "fortress"}, "", "hackers", "v2"), "", "Suits-only options are dropped for Hackers")
	t.eq(Orders.warnings({"army": "drone"}, "hackers", "v2").size(), 1, "and named by warnings()")
	t.eq(Orders.compile({"masts": "win"}, "", "suits", "v1"), "", "v2-only fields are dropped in v1")
	t.check(Orders.compile({}, "x ".repeat(400), "suits", "v2").length() <= Orders.NOTES_MAX_CHARS, "notes capped")
	var long := Orders.strategy_text("word ".repeat(300), "suits", "v2")
	t.check(long.length() <= Orders.STRATEGY_MAX_CHARS and long.ends_with("…"), "strategy text capped with an ellipsis")
	t.eq(Orders.strategy_text({"fields": {"opening": "rush"}, "notes": ""}, "suits", "v1"),
		"Open aggressively: build an army early and attack before they are set up.", "strategy dict compiled")
	for pz in Orders.presets_for("v2"):
		for f in pz[1]:
			t.check(Orders.options(f, "", "v2").any(func(o): return o[0] == pz[1][f]), "v2 preset %s sets a valid %s" % [pz[0], f])
	for pz in Orders.presets_for("v1"):
		for f in pz[1]:
			t.check(Orders.options(f, "", "v1").any(func(o): return o[0] == pz[1][f]), "v1 preset %s sets a valid %s" % [pz[0], f])
	t.eq(Orders.schedule({"orders": [{"tick": 90, "text": "b"}, {"tick": 10, "text": "a"}, "junk"]}),
		[{"tick": 10, "text": "a"}, {"tick": 90, "text": "b"}], "scheduled orders sorted, junk dropped")

	# --- the ORDERS block -------------------------------------------------------------------------------------------
	t.eq(Orders.block("", "", -1, 100), "", "nothing to say -> no block")
	var b := Orders.block("Rush them.", "Defend the natural.", 6420, 6660)
	t.eq(b, Orders.HEADER + "\n- Strategy: Rush them.\n- Latest order (given at tick 6420, 12 s ago): Defend the natural.", "block format")
	t.check(Orders.block("", "Go.", 0, 1500).contains("1 min 15 s ago"), "order age in minutes")
	t.check(Orders.approx_tokens(Orders.block(Orders.compile({"opening": "boom", "army": "counter", "doctrine": "overclock", "masts": "win", "attack": "big_army"},
		"x".repeat(Orders.NOTES_MAX_CHARS), "hackers", "v2"), "y".repeat(Orders.ORDER_MAX_CHARS), 0, 10)) <= 260, "a full block stays near its ~200 token cap")

	# --- prompt invariants: the system prompt never changes; no orders = byte-identical user message ----------------
	var obs: Dictionary = Fixtures.load_fixture("v2_mid_game")
	var ctx := {"tick": int(obs.get("tick", 0)), "max_ticks": 24000}
	var opts := {"native_tools": true, "plan": true, "ruleset": "v2"}
	var plain: Dictionary = Ctl.lite_messages(obs, ctx, "hackers", [], opts)
	var o2 := opts.duplicate()
	o2["orders"] = ""
	t.eq(Ctl.lite_messages(obs, ctx, "hackers", [], o2).user, plain.user, "empty orders -> user message unchanged")
	o2["orders"] = b
	var with: Dictionary = Ctl.lite_messages(obs, ctx, "hackers", [], o2)
	t.eq(with.system, plain.system, "v2: ORDERS never touch the system prompt")
	var head: String = plain.user.get_slice("\n", 0)
	t.check(head.begins_with("You play the HACKERS."), "v2 user message opens with the side line: " + head)
	t.eq(with.user, head + "\n" + b + plain.user.substr(head.length()), "v2: block sits between the side line and the tick")
	var v1obs: Dictionary = Fixtures.load_fixture("mid_game")
	var r1: Dictionary = Ctl.lite_messages(v1obs, ctx, "suits", [], {"rules": true})
	var r1o: Dictionary = Ctl.lite_messages(v1obs, ctx, "suits", [], {"rules": true, "orders": b})
	t.eq(r1o.system, r1.system, "v1 rules: system prompt unchanged")
	t.check(r1o.user.find(Orders.HEADER) > 0 and r1o.user.find(Orders.HEADER) < r1o.user.find("\nTick "), "v1 rules: block before the tick line")
	var l1: Dictionary = Ctl.lite_messages(v1obs, ctx, "suits", [], {"orders": b})
	t.eq(l1.system, Ctl.lite_messages(v1obs, ctx, "suits", [], {}).system, "v1 lite: system prompt unchanged")
	t.check(l1.user.begins_with(Orders.HEADER), "v1 lite: block opens the user message")

	# --- controller modes ---------------------------------------------------------------------------------------------
	var strat := {"fields": {"opening": "boom", "doctrine": "overclock"}, "notes": "Scout at 3:00."}
	var bench = _ctl({"strategy": strat, "orders": [{"tick": 1, "text": "x"}]})
	var bm: Array = bench.build_messages(obs, ctx)
	t.eq(bm[1].content, Ctl.lite_messages(obs, ctx, "hackers", [], {"native_tools": true, "hybrid_prompt": false, "max_commands": 6,
		"advisor": false, "advisor_pick": false, "plan": true, "rules": false, "ruleset": "v2"}).user, "benchmark ignores a configured strategy")
	t.check(not bench.set_order("Attack.", 10), "benchmark takes no live orders")
	t.check(not bench.prompt_meta().has("orders_mode"), "benchmark prompt_meta unchanged")
	var st = _ctl({"mode": "strategy", "strategy": strat})
	var sm: Array = st.build_messages(obs, ctx)
	t.eq(sm[0].content, bm[0].content, "strategy mode: same system prompt as benchmark")
	t.check(sm[1].content.contains("- Strategy: Expand early") and sm[1].content.contains("Overclock") and sm[1].content.contains("Scout at 3:00."), "strategy in the user message")
	t.check(not st.set_order("Attack.", 10), "strategy mode is locked: no live orders")
	t.eq(st.prompt_meta().get("orders_mode", ""), "strategy", "strategy prompt_meta records the mode")
	var co = _ctl({"mode": "coached", "strategy": "Rush."})
	t.check(co.set_order("  Pull back\nto the turrets. ", int(obs.get("tick", 0)) - 40), "coached takes a live order")
	var cm: Array = co.build_messages(obs, ctx)
	t.eq(cm[0].content, bm[0].content, "coached mode: same system prompt as benchmark")
	t.check(cm[1].content.contains("- Strategy: Rush.\n- Latest order (given at tick %d, 2 s ago): Pull back to the turrets." % (int(obs.get("tick", 0)) - 40)), "order with its age: " + cm[1].content.substr(0, 400))
	var cpm: Dictionary = co.prompt_meta()
	t.eq(cpm.get("order", ""), "Pull back to the turrets.", "prompt_meta records the order")
	t.check(String(cpm.get("orders_block", "")).begins_with(Orders.HEADER), "prompt_meta records the block")
	co.set_order("", 99)
	t.check(not co.build_messages(obs, ctx)[1].content.contains("Latest order"), "empty order clears it")
	var none = _ctl({"mode": "coached"})
	t.eq(none.build_messages(obs, ctx)[1].content, bm[1].content, "coached with no strategy and no order = benchmark prompt")

	# --- runner: scheduled orders wake a waiting seat; prompt_meta carries them ---------------------------------------
	var talk_dir := OS.get_temp_dir().path_join("nb_talk_%d/" % OS.get_process_id())
	# Consecutive ticks below need the previous call due by the next tick, even on a busy host.
	var cfg := {"seed": 7, "ruleset": "v2", "time_mode": "fixed", "fixed_latency_ticks": 1,
		"max_ticks": 400, "trace_path": talk_dir + "talk.jsonl", "replay_path": "",
		"players": [
			{"faction": "hackers", "controller": {"type": "llm", "backend": "ollama", "model": "stub", "mode": "coached",
				"strategy": {"fields": {"army": "drone"}, "notes": "Rush."}, "orders": [{"tick": 50, "text": "Attack now."}]}},
			{"faction": "suits", "controller": {"type": "scripted", "level": "normal"}}]}
	var r = Runner.new()
	t.eq(r.setup(cfg), "", "runner setup with a coached seat")
	var stub := StubClient.new()
	r.agents[0]["controller"].client = stub
	var ticks: Array = []
	r.decision_made.connect(func(p, info) -> void:
		if p == 0:
			ticks.append(int(info.tick)))
	for i in 60:
		await r.tick_once()
	t.eq(ticks, [0, 50], "the order at tick 50 woke the seat out of its wait(200)")
	var last_user: String = stub.calls.back()[1].content if not stub.calls.is_empty() else ""
	t.check(last_user.contains("- Latest order (given at tick 50, 0 s ago): Attack now."), "the woken decision saw the order")
	t.check(not String(stub.calls[0][1].content).contains("Latest order"), "the first decision had no order yet")
	t.eq(String(stub.calls[0][0].content), Prompt.system_prompt_rules(true, false, 6, true, "v2"), "runner seat system prompt = the rules-only prompt")
	t.eq(r.agents[0]["last_rec"]["prompt_meta"].get("order", ""), "Attack now.", "decision record carries the order")
	t.eq(r.submit_order(1, "Attack."), {"ok": false, "error": "not_coached"}, "a scripted seat takes no orders")
	var res: Dictionary = r.submit_order(0, "Defend.")
	t.check(res.get("ok", false) and int(res.get("tick", -1)) == int(r.sim.tick), "live order accepted at the current tick")
	await r.tick_once()
	t.eq(ticks.back(), 60, "a live order wakes the seat on the next tick")
	r.submit_order(0, "Retreat.")
	r.submit_order(0, "Retreat.")
	await r.tick_once()
	r.submit_order(0, "")
	r.submit_order(0, "Wait.")
	await r.tick_once()
	r.submit_order(0, "")
	await r.tick_once()
	t.eq(ticks, [0, 50, 60, 61, 62, 63], "each final revision reached the expected decision")
	r.submit_order(0, "Too late.")
	var summ: Dictionary = r.finish()
	t.eq(summ.players[0].get("orders", -1), 8, "summary counts the coached seat's orders")
	t.check(not summ.players[1].has("orders"), "benchmark seat summary keeps its shape")
	# --- the conversation beside the trace (docs/training-record.md) -----------------------------------------------------
	var talk: Array = []
	for l in FileAccess.get_file_as_string(talk_dir + "talk.talk.ndjson").strip_edges().split("\n"):
		talk.append(JSON.parse_string(l))
	t.eq(talk.filter(func(x): return x.type == "say").size(), 9, "keep even the words superseded or never seen")
	t.eq(talk.filter(func(x): return x.type == "seen").map(func(x): return x.say),
		["t0", "t1", "t2", "t4", "t6", "t7"], "only the last revision reaches each prompt, including withdrawals")
	t.eq(talk.back().final_hash_hex, summ.final_hash_hex, "talk is bound to this match")
	t.eq([talk[1].kind, talk[1].text, talk[2].decision], ["strategy", "Rush.", "s0.d0"], "the strategy is seen by the first decision")
	t.check(stub.calls[0][1].content.contains("- Strategy: " + talk[1].text + "\n"), "strategy on disk matches faction-filtered prompt")
	t.eq([talk[3].text, int(talk[3].tick), talk[4].say, talk[4].decision], ["Attack now.", 50, talk[3].id, "s0.d1"], "an order, and the decision that saw it")
	t.eq([talk[3].heard_by, talk[3].from], [[0.0], "coach:0"], "who spoke and who could hear it")
	for f in DirAccess.get_files_at(talk_dir):
		DirAccess.remove_absolute(talk_dir + f)
	DirAccess.remove_absolute(talk_dir)
	# An order that comes while the model thinks belongs to the next decision (#177).
	var late = _ctl({"mode": "coached"})
	late.set_order("First.", 10)
	late.build_messages(obs, ctx)
	late.set_order("Second.", 20)
	t.eq([late.prompt_meta().order, late.prompt_meta().order_tick], ["First.", 10], "the stamp names the order that was in the prompt")
	late.build_messages(obs, ctx)
	t.eq(late.prompt_meta().order, "Second.", "and the next decision's names the new one")
	# Direct decide() regressions for #177: an order that arrives while the model thinks is not stamped on the
	# in-flight decision, and is stamped on the next decision that actually sees it.
	var slow := SlowClient.new()
	var live = _ctl({"mode": "coached", "strategy": "Rush."}, "hackers", slow)
	live.set_order("First.", 10)
	var out1 := {}
	await _start_in_flight(live, slow, obs, ctx, out1)
	live.set_order("Second.", 20)
	slow.native_tools = false   # a client can learn mid-call that its endpoint has no tools; the prompt was built with them
	var d1: Dictionary = await _finish_in_flight(slow, out1)
	t.eq([d1.prompt_meta.order, d1.prompt_meta.order_tick], ["First.", 10], "mid-flight replacement: in-flight decision keeps the order its prompt carried")
	t.eq(d1.prompt_meta.native_tools, true, "mid-flight: native_tools is the prompt's value, not the client's later one")
	t.check(String(d1.prompt_meta.orders_block).contains("First.") and not String(d1.prompt_meta.orders_block).contains("Second."), "mid-flight replacement: orders_block is the in-flight prompt's block")
	t.check(String(d1.prompt_meta.user_prompt).contains("First.") and not String(d1.prompt_meta.user_prompt).contains("Second."), "mid-flight replacement: user_prompt does not contain the new order")
	t.check(d1.prompt_meta.has("system_prompt") and d1.prompt_meta.has("tools_hash") and int(d1.prompt_meta.order_tick) == 10, "mid-flight replacement: existing record fields stay compatible")
	t.eq([live.order_text, live.order_tick], ["Second.", 20], "mid-flight replacement: the live order did change")
	t.eq([live.prompt_meta().order, live.prompt_meta().order_tick], ["First.", 10], "mid-flight replacement: prompt_meta stays the in-flight prompt snapshot until the next prompt is built")
	t.eq(live.prompt_meta().native_tools, true, "mid-flight: prompt_meta keeps the prompt's native_tools too")
	slow.native_tools = true
	var d2: Dictionary = await live.decide(obs, ctx)
	t.eq([d2.prompt_meta.order, d2.prompt_meta.order_tick], ["Second.", 20], "mid-flight replacement: next decision is stamped with the order it saw")
	t.check(String(d2.prompt_meta.user_prompt).contains("Second.") and not String(d2.prompt_meta.user_prompt).contains("First."), "mid-flight replacement: next prompt carries the new order")
	# A first order arriving while a no-order prompt is in flight must not appear on that decision.
	var slow2 := SlowClient.new()
	var live2 = _ctl({"mode": "coached", "strategy": "Rush."}, "hackers", slow2)
	var out2 := {}
	await _start_in_flight(live2, slow2, obs, ctx, out2)
	live2.set_order("Late arrival.", 30)
	var d3: Dictionary = await _finish_in_flight(slow2, out2)
	t.check(not d3.prompt_meta.has("order") and not d3.prompt_meta.has("order_tick"), "mid-flight first order: no order stamp on a decision whose prompt had none")
	t.check(String(d3.prompt_meta.orders_block).contains("Strategy: Rush.") and not String(d3.prompt_meta.orders_block).contains("Latest order"), "mid-flight first order: orders_block has only the in-flight strategy")
	t.check(not String(d3.prompt_meta.user_prompt).contains("Late arrival."), "mid-flight first order: user_prompt has no order")
	var d4: Dictionary = await live2.decide(obs, ctx)
	t.eq([d4.prompt_meta.order, d4.prompt_meta.order_tick], ["Late arrival.", 30], "mid-flight first order: next decision is stamped with it")
	# A withdrawal arriving mid-flight must not erase the order the in-flight prompt carried.
	var slow3 := SlowClient.new()
	var live3 = _ctl({"mode": "coached", "strategy": "Rush."}, "hackers", slow3)
	live3.set_order("Hold.", 40)
	var out3 := {}
	await _start_in_flight(live3, slow3, obs, ctx, out3)
	live3.set_order("", 50)
	var d5: Dictionary = await _finish_in_flight(slow3, out3)
	t.eq([d5.prompt_meta.order, d5.prompt_meta.order_tick], ["Hold.", 40], "mid-flight withdrawal: in-flight decision keeps the order its prompt carried")
	t.check(String(d5.prompt_meta.user_prompt).contains("Hold."), "mid-flight withdrawal: user_prompt still has the order")
	var d6: Dictionary = await live3.decide(obs, ctx)
	t.check(not d6.prompt_meta.has("order") and not d6.prompt_meta.has("order_tick"), "mid-flight withdrawal: next decision has no order stamp")
	t.check(not String(d6.prompt_meta.orders_block).contains("Latest order"), "mid-flight withdrawal: next prompt has no live order")
	# A bot that takes over a model's seat is recorded as a bot.
	var r2 = Runner.new()
	r2.setup({"seed": 7, "ruleset": "v2", "time_mode": "fast", "max_ticks": 60, "trace_path": "", "replay_path": "", "players": [
		{"faction": "hackers", "controller": {"type": "llm", "backend": "ollama", "model": "stub"}}, {"faction": "suits", "controller": {"type": "scripted"}}]})
	r2.agents[0]["controller"].client = stub
	var model: Dictionary = r2.seat_to(0, {"type": "scripted", "level": "hard"})
	await r2.tick_once()
	t.eq(r2.agents[0]["last_rec"]["controller"], "scripted", "the bot's turn carries the bot's name")
	r2.seat_to(0, model.cfg, model.controller)
	r2.agents[0]["ready_tick"] = 0
	await r2.tick_once()
	t.eq([r2.agents[0]["last_rec"]["controller"], r2.agents[0]["last_rec"]["prompt_meta"].model], ["llm", stub.model], "and the model's the model's")
	r2.finish()
	return true
