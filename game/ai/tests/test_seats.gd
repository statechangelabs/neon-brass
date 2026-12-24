extends RefCounted
## Seats and teams (docs/seats.md, #121) on the AI side: surrender in the tools, the SEATS section and the seats in the
## state text, unchanged prompts for a match of two, and which enemy the scripted bot goes for.

const Prompt = preload("res://ai/prompt.gd")
const Tools = preload("res://ai/tools.gd")
const Rules = preload("res://ai/game_rules.gd")
const Llm = preload("res://ai/llm_controller.gd")
const BotV2 = preload("res://ai/scripted_bot_v2.gd")
const SimScript = preload("res://sim/sim.gd")
const Budget = preload("res://ai/tests/prompt_budget.gd")

const CTX := {"tick": 0, "last_cost": {"ms": 0, "ticks": 0}, "time_mode": "fixed"}


static func sim(teams: Array = ["", "", "", ""], map: String = "") -> SimScript:
	var pl := []
	for i in teams.size():
		pl.append({"faction": "hackers" if i % 2 == 0 else "suits"})
		if str(teams[i]) != "":
			pl[i]["team"] = teams[i]
	var cfg := {"ruleset": "v2", "seed": 3, "players": pl}
	if map != "":
		cfg["map"] = map
	return SimScript.new(cfg)


func run(t) -> bool:
	_tools(t)
	_prompts(t)
	_state(t)
	await _bot(t)
	return true


func _tools(t) -> void:
	t.check(FileAccess.get_file_as_string("res://ai/tools_v2_seats.json") == Tools.tools_json("v2", false, true),
		"ai/tools_v2_seats.json matches the table (regenerate: -s res://ai/dev/export_tools.gd)")
	t.eq(Tools.tools_json("v2", false, false), Tools.tools_json("v2"), "a match of two has the plain v2 tools")
	t.eq(Tools.tools_json("v1", false, true), Tools.tools_json("v1"), "v1 has no seats")
	t.eq(Array(Tools.tool_names(true, "v2", false, true)), Array(Tools.tool_names(true, "v2")) + ["surrender"], "surrender is the one more")
	t.eq(Tools.validate({"tool": "surrender"}, 64, 64, "v2", false, true).ok, true, "surrender is a command")
	t.eq(Tools.validate({"tool": "surrender"}, 64, 64, "v2").get("error"), "bad_tool", "but not in a match of two")
	var o := sim().observe(0)
	var r: Dictionary = Llm.commands_from_reply("", "", [{"name": "surrender", "arguments": {}}], o, {}, true, 6)
	t.eq(r.batch.commands, [{"tool": "surrender"}], "a model's surrender reaches the sim")


func _prompts(t) -> void:
	var plain := Prompt.system_prompt_rules(true, false, 12, true, "v2")
	t.eq(Prompt.system_prompt_rules(true, false, 12, true, "v2", false, {}, false, []), plain, "no seats block: the prompt is unchanged")
	var two := SimScript.new({"ruleset": "v2", "players": [{}, {}]}).observe(0)
	t.eq(Llm.lite_messages(two, CTX, "hackers", [], {}).system, Prompt.system_prompt_rules(true, false, 6, true, "v2"), "a match of two gets the plain prompt")
	for teams in [["", "", "", ""], ["a", "a", "b", "b"]]:
		var p: String = Llm.lite_messages(sim(teams).observe(0), CTX, "hackers", [], {}).system
		t.check(p.contains("\nSEATS\n") and p.contains("Destroy every enemy hq") and not p.contains("1v1"), "the prompt speaks of several players (%s)" % [teams])
		t.eq(p.contains("Allies share what they see"), teams[0] != "", "and of allies only where there are some")
		t.check(Budget.tokens(p) <= Budget.TOKENS, "within the prompt budget: %d of %d" % [Budget.tokens(p), Budget.TOKENS])
	var s := sim(["a", "a", "b", "b"])
	var before: String = Llm.lite_messages(s.observe(0), CTX, "hackers", [], {}).system
	s.submit(2, {"tool": "surrender"})
	s.step()
	t.eq(Llm.lite_messages(s.observe(0), CTX, "hackers", [], {}).system, before, "the rules prompt does not change during a match")


func _state(t) -> void:
	var s := sim(["a", "a", "b", "b"], "both_banks")
	var a := s.debug_spawn(1, "infantry", 90, 20)
	s.debug_spawn(3, "infantry", 88, 22)
	s.submit(1, {"tool": "attack_move", "units": [a], "x": 80, "y": 14})
	for i in 12:
		s.step()
	var txt := Prompt.state_text_v2(s.observe(0))
	t.check(txt.contains("seat 0 YOU, hackers at (12,12)") and txt.contains("seat 1 ally suits at (12,72)") and txt.contains("seat 3 enemy suits at (96,72)"), "who sits where: " + txt.left(400))
	t.check(txt.contains("Your ally, seat 1: brass 500") and txt.contains("army 1 infantry") and txt.contains("attacking toward (80,14)"), "how the ally stands")
	t.check(txt.contains("infantry of seat 3") and txt.contains("(seat 2)"), "enemies are named by seat")
	t.check(not txt.contains("Enemy start position"), "there is no single enemy start")
	s.submit(3, {"tool": "surrender"})
	s.step()
	t.check(Prompt.state_text_v2(s.observe(0)).contains("seat 3 enemy suits at (96,72) OUT"), "who is out")


func _foe_of(s: SimScript, p: int) -> Object:
	var b := BotV2.new(p, {"type": "scripted", "level": "hard"}, s.players[p].faction)
	await b.decide(s.observe(p), CTX.merged({"tick": s.tick}, true))
	return b


func _bot(t) -> void:
	var s := sim()
	var first := []
	for p in 4:
		first.append((await _foe_of(s, p))._foe)
	t.eq(first, [1, 2, 3, 0], "alone on Turbine everybody first goes for the next one round the table")
	var tri := []
	var s3 := sim(["", "", ""])
	for p in 3:
		tri.append((await _foe_of(s3, p))._foe)
	t.eq(tri, [1, 2, 0], "and so do three on Tripod, whose walks differ a little")
	var team := sim(["a", "a", "b", "b"])
	var both := []
	for p in 4:
		both.append((await _foe_of(team, p))._foe)
	t.check(both[0] == both[1] and both[2] == both[3], "partners go for the same enemy (%s)" % [both])
	var b: Object = await _foe_of(s, 0)
	s.submit(1, {"tool": "surrender"})
	s.step()
	await b.decide(s.observe(0), CTX.merged({"tick": s.tick}, true))
	t.check(b._foe != 1 and b._estart == b._start_of(b._foe), "when that seat is out it turns to another (%d)" % b._foe)
	# help: the ally's base is attacked, ours is not
	var h := sim(["a", "a", "b", "b"], "both_banks")
	for i in 8:
		h.debug_spawn(0, "infantry", 22 + i % 4, 24 + i / 4)
	for i in 4:
		h.debug_spawn(2, "infantry", 18 + i, 66)
	for i in 25:
		h.step()
	var o := h.observe(0)
	t.check(o.allies[0].under_attack != null, "the ally is under attack")
	var helper := BotV2.new(0, {"type": "scripted", "level": "hard"}, "hackers")
	var d: Dictionary = await helper.decide(o, CTX.merged({"tick": h.tick}, true))
	t.check(d.commands.any(func(c): return c.tool == "attack_move" and c.units.size() >= 6 and float(c.y) > 55.0), "the army goes to help: %s" % [d.commands])
