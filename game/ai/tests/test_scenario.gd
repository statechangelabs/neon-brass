extends RefCounted
## Microscenarios (docs/scenarios.md, #58) on the AI side: the scenario controller (opponent timeline, naive and
## idle baselines), the factories, the SCENARIO prompt block (and its absence everywhere else), and a whole drill
## through the match runner with its result in the summary.

const Bot = preload("res://ai/scenario_bot.gd")
const Prompt = preload("res://ai/prompt.gd")
const Ctl = preload("res://ai/llm_controller.gd")
const AiFactory = preload("res://ai/controller_factory.gd")
const RunFactory = preload("res://runner/factory.gd")
const Runner = preload("res://runner/match_runner.gd")
const Scn = preload("res://sim/scenario.gd")
const SimScript = preload("res://sim/sim.gd")
const Fixtures = preload("res://ai/dev/fixtures.gd")
const Orders = preload("res://ai/orders.gd")


class StubClient extends RefCounted:
	var backend := "stub"
	var model := "stub"
	var native_tools := true
	var hybrid_prompt := false
	var extra := {}

	func probe() -> Dictionary:
		return {"ok": true}

	func chat(_messages: Array, _tools: Array, _opts: Dictionary) -> Dictionary:
		return {"ok": true, "content": "", "thinking": "", "tool_calls": [{"name": "wait", "arguments": {"ticks": 200}}], "tokens": {}}


func _tools(d: Dictionary) -> Array:
	return d.commands.map(func(c): return String(c.tool))


func run(t) -> bool:
	# --- factories ----------------------------------------------------------------------------------------------------
	t.eq(AiFactory.parse_shorthand("scenario"), {"type": "scenario", "policy": "naive"}, "shorthand scenario -> naive")
	t.eq(AiFactory.parse_shorthand("scenario:idle"), {"type": "scenario", "policy": "idle"}, "shorthand scenario:idle")
	var made = AiFactory.create({"type": "scenario", "policy": "script"}, 0, "hackers")
	t.check(made != null and made.describe() == "scenario:script", "factory creates the scenario controller")
	t.check(RunFactory.SCRIPTED_TYPES.has("scenario"), "the scenario controller thinks for free, like scripted bots")
	t.eq(Bot.new(0, {"policy": "bogus"}).policy, "idle", "unknown policy -> idle")
	t.eq(Bot.new(0, {"policy": "naive"}).prompt_meta().backend, "scenario", "prompt_meta names the backend")

	# --- script: tags resolve to ids, entries fire at their tick, wait until the next one ------------------------------
	var obs := {"tick": 0, "own": {"units": [{"id": 5, "type": "infantry"}, {"id": 6, "type": "infantry"}, {"id": 9, "type": "worker"}]},
		"scenario": {"tags": {"a": 5, "b": 6, "boss": 30}}}
	t.eq(Bot.resolve({"tick": 1, "tool": "attack", "units": ["a", "b"], "target": "boss"}, obs),
		{"tool": "attack", "units": [5, 6], "target": 30}, "tags become ids; tick dropped")
	t.eq(Bot.resolve({"tool": "move", "units": "all", "x": 3, "y": 4}, obs).units, [5, 6, 9], "units all")
	t.eq(Bot.resolve({"tool": "move", "units": "army", "x": 3, "y": 4}, obs).units, [5, 6], "units army skips workers")
	t.eq(Bot.resolve({"tool": "attack", "units": ["a"], "target": "gone"}, obs), {}, "a dead target -> nothing")
	t.eq(Bot.resolve({"tool": "move", "units": ["gone"], "x": 1, "y": 1}, obs), {}, "no live units -> nothing")
	t.eq(Bot.resolve({"tool": "stop", "units": [7]}, obs).units, [7], "plain ids pass through")
	var sb = Bot.new(1, {"type": "scenario", "policy": "script", "script": [
		{"tick": 100, "tool": "move", "units": "all", "x": 1, "y": 1},
		{"tick": 40, "tool": "attack_move", "units": ["a"], "x": 2, "y": 2}]})
	var d0: Dictionary = sb.decide(obs, {"tick": 0})
	t.eq(d0.commands, [{"tool": "wait", "ticks": 40}], "nothing due at tick 0: wait until the first entry")
	obs.tick = 40
	var d1: Dictionary = sb.decide(obs, {"tick": 40})
	t.eq(_tools(d1), ["attack_move", "wait"], "the tick-40 entry fires")
	t.eq(d1.commands[1].ticks, 60, "then waits until tick 100")
	t.check(String(d1.thinking).contains("attack_move"), "thinking names what it did")
	obs.tick = 250
	t.eq(_tools(sb.decide(obs, {"tick": 250})), ["move", "wait"], "a late call fires every overdue entry once")
	t.eq(sb.decide(obs, {"tick": 260}).commands, [{"tool": "wait", "ticks": 200}], "timeline done: long waits")
	t.eq(Bot.new(0, {"policy": "idle"}).decide(obs, {"tick": 0}).commands, [{"tool": "wait", "ticks": 200}], "idle never acts")

	# --- naive against real scenario observations ------------------------------------------------------------------------
	var s := SimScript.new({"seed": 1, "scenario": "focus_fire"})
	var o0: Dictionary = s.observe(0)
	var nb = Bot.new(0, {"type": "scenario", "policy": "naive"})
	var nd: Dictionary = nb.decide(o0, {"tick": 0})
	t.eq(_tools(nd), ["attack_move", "wait"], "naive: idle army attack-moves")
	t.eq(nd.commands[0].units.size(), 8, "with all eight units")
	var mine := SimScript.new({"seed": 1, "scenario": "mining_under_raid"})
	var md: Dictionary = nb.decide(mine.observe(0), {"tick": 0})
	t.check(not _tools(md).has("gather"), "naive leaves workers that already mine alone")
	var choke := SimScript.new({"seed": 1, "scenario": "hold_the_choke"})
	var cd: Dictionary = Bot.new(0, {"policy": "naive"}).decide(choke.observe(0), {"tick": 0})
	var z: Dictionary = choke.observe(0).scenario.zones.west
	t.check(cd.commands[0].x == snappedf(float(z.x), 0.1) and cd.commands[0].y == snappedf(float(z.y), 0.1), "naive guards the zone it must defend")

	# --- prompt: the SCENARIO block, only for the seat under test, only in drills ------------------------------------------
	t.eq(Prompt.scenario_block(Fixtures.load_fixture("mid_game")), "", "no scenario -> no block")
	t.eq(Prompt.scenario_block(s.observe(1)), "", "the opponent seat gets no block")
	var blk := Prompt.scenario_block(o0)
	t.check(blk.begins_with("SCENARIO: Focus fire."), "block opens with the title: " + blk.get_slice("\n", 0))
	t.check(blk.contains("\n- Goal: Destroy every enemy unit: infantry"), "goal line")
	t.check(blk.contains("You lose if all your units die."), "fail line")
	t.check(blk.contains("- Now: 1200 ticks left of 1200; 0% done."), "clock and progress")
	t.check(blk.contains("- Your units: infantry ") and blk.contains("hp 50/50"), "roster with hp")
	var gblk := Prompt.scenario_block(mine.observe(0))
	t.check(gblk.contains("gathered 0 of 300"), "gather progress: " + gblk)
	var hq_line := Prompt.state_text(o0)
	t.check(hq_line.contains("You have no hq in this drill.") and not hq_line.contains("Your hq is destroyed."), "state text: no hq is not a lost hq")
	t.check(Prompt.state_text(Fixtures.load_fixture("mid_game")) == Prompt.state_text(Fixtures.load_fixture("mid_game")), "state text deterministic")

	# --- the LLM controller puts it at the top of the user message; normal prompts unchanged --------------------------------
	var ctl = Ctl.new(0, {"type": "llm", "backend": "ollama", "model": "stub", "prompt": "rules"}, "hackers", StubClient.new())
	var ctx := {"tick": 0, "max_ticks": 1200}
	var m: Array = ctl.build_messages(o0, ctx)
	t.check(String(m[1].content).contains(blk), "the scenario block is in the user message")
	t.check(String(m[1].content).find("SCENARIO:") < String(m[1].content).find("\nTick "), "before the tick line")
	t.check(not String(m[0].content).contains("SCENARIO"), "the system prompt is untouched")
	# a strategy (a bot profile's prompt, docs/profiles.md) keeps its ORDERS block, right after the SCENARIO block
	var sctl = Ctl.new(0, {"type": "llm", "backend": "ollama", "model": "stub", "prompt": "rules", "mode": "strategy",
		"strategy": "Rush them."}, "hackers", StubClient.new())
	var su := String(sctl.build_messages(o0, ctx)[1].content)
	t.check(su.find("SCENARIO:") >= 0 and su.find(Orders.HEADER) > su.find("SCENARIO:") and su.contains("- Strategy: Rush them."),
		"a strategy's ORDERS block follows the SCENARIO block")
	var plain_obs: Dictionary = o0.duplicate(true)
	plain_obs.erase("scenario")
	var pm: Array = ctl.build_messages(plain_obs, ctx)
	t.eq(pm[0].content, m[0].content, "same system prompt with and without a scenario")
	t.check(not String(pm[1].content).contains("SCENARIO"), "no block without a scenario")
	var v1obs: Dictionary = Fixtures.load_fixture("mid_game")
	var v1ctx := {"tick": int(v1obs.get("tick", 0)), "max_ticks": 24000}
	t.eq(ctl.build_messages(v1obs, v1ctx)[1].content,
		Ctl.lite_messages(v1obs, v1ctx, "hackers", [], {"native_tools": true, "hybrid_prompt": false, "max_commands": 6,
			"advisor": false, "advisor_pick": false, "plan": true, "rules": true}).user, "benchmark user message unchanged")

	# --- a whole drill through the match runner -----------------------------------------------------------------------------
	var spec: Dictionary = Scn.load_spec("focus_fire").spec
	var cfg := Scn.match_config(spec, {"seed": 3, "time_mode": "fast", "trace_path": "", "replay_path": "",
		"players": [{"controller": {"type": "scenario", "policy": "naive"}}, {}]})
	var r = Runner.new()
	t.eq(r.setup(cfg), "", "runner setup with a scenario")
	var summ: Dictionary = await r.run_headless()
	var sr: Dictionary = summ.get("scenario", {})
	t.check(Scn.RESULTS.has(String(sr.get("result", ""))), "summary carries the scenario result: " + str(sr))
	t.eq(summ.get("end_reason", ""), "scenario", "end_reason scenario")
	t.eq(int(summ.winner), {"win": 0, "lose": 1, "timeout": 2}.get(String(sr.get("result", "")), -1), "winner follows the result")
	t.eq(int(sr.get("ticks", -1)), int(summ.ticks), "result ticks = match ticks")
	t.check(int(summ.ticks) <= int(spec.tick_limit), "within the tick limit")
	t.eq(summ.players[1].controller, "scenario", "seat 1 ran the opponent timeline")
	var r2 = Runner.new()
	t.eq(r2.setup({"seed": 3, "time_mode": "fast", "trace_path": "", "replay_path": "", "scenario": "focus_fire",
		"players": [{"controller": {"type": "scenario", "policy": "naive"}}, {}]}), "", "runner setup by scenario name")
	t.check(r2.config.scenario is Dictionary and r2.config.max_ticks == int(spec.tick_limit), "the runner inlines the spec")
	var summ2: Dictionary = await r2.run_headless()
	t.eq(summ2.final_hash_hex, summ.final_hash_hex, "by name and inlined: the same match")
	var r3 = Runner.new()
	t.check(r3.setup({"seed": 1, "scenario": "nope", "trace_path": "", "replay_path": ""}).contains("not found"), "a missing scenario fails setup")
	return true
