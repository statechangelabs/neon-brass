extends RefCounted
## Mechs prototype (docs/mechs.md, issue #60) on the AI side: the train tool's loadout, its validation, the MECHS
## section of the v2 rules prompt (byte-identical prompts with the setting off, within the 3,000-token budget with
## it on, alone and with friction at every level), the state text, the LLM controller plumbing and the scripted bot's
## mech_loadout knob.

const Prompt = preload("res://ai/prompt.gd")
const Rules = preload("res://ai/game_rules.gd")
const Tools = preload("res://ai/tools.gd")
const BotV2 = preload("res://ai/scripted_bot_v2.gd")
const SimScript = preload("res://sim/sim.gd")
const Mechs = preload("res://sim/mechs.gd")
const Fixtures = preload("res://ai/dev/fixtures.gd")
const Budget = preload("res://ai/tests/prompt_budget.gd")   # the v2 rules-prompt budget, characters / 4

const CTX := {"tick": 0, "last_cost": {"ms": 0, "ticks": 0}, "time_mode": "fixed"}


static func sim(mechs: bool, seed: int = 3) -> SimScript:
	var cfg := {"ruleset": "v2", "seed": seed, "players": [{"faction": "hackers"}, {"faction": "suits"}]}
	if mechs:
		cfg["mechs"] = true
	return SimScript.new(cfg)


func run(t) -> bool:
	_tools(t)
	_validate(t)
	_prompts(t)
	_state(t)
	_controller(t)
	await _bot(t)
	return true


func _tools(t) -> void:
	t.check(FileAccess.get_file_as_string("res://ai/tools_v2_mechs.json") == Tools.tools_json("v2", true),
		"ai/tools_v2_mechs.json matches the table (regenerate: -s res://ai/dev/export_tools.gd)")
	t.eq(Tools.tools_json("v2", false), Tools.tools_json("v2"), "mechs off: the v2 schema is the plain v2 schema")
	t.check(FileAccess.get_file_as_string("res://ai/tools_v2.json") == Tools.tools_json("v2"), "tools_v2.json unchanged")
	t.eq(Tools.tools_json("v1", true), Tools.tools_json("v1"), "mechs is a v2 setting: v1 ignores it")
	t.check(not Tools.tools_json("v2").contains("loadout") and not Tools.tools_json("v2").contains("\"mech\""),
		"plain v2 schema has no loadout and no mech")
	var tr: Dictionary = Tools.spec_for("train", "v2", true)
	var props: Dictionary = {}
	for f in Tools.openai_tools(PackedStringArray(), "v2", true):
		if f.function.name == "train":
			props = f.function.parameters.properties
	t.check(Array(props.get("unit", {}).get("enum", [])).has("mech"), "mechs on: train unit enum has mech")
	t.eq(props.get("loadout", {}).get("items", {}).get("enum", []), Mechs.part_ids(), "loadout items are the part ids")
	t.eq(int(props.get("loadout", {}).get("maxItems", 0)), 3, "loadout holds at most 1 weapon + 2 systems")
	t.check(String(tr.get("desc", "")).contains("1 weapon (gatling or lance) and up to 2 systems (plating, servos)"),
		"train description states the loadout rule: " + String(tr.get("desc", "")))
	t.check(Tools.tool_list_text("v2", true).contains("loadout") and not Tools.tool_list_text("v2").contains("loadout"),
		"text tool list: loadout only with mechs")
	t.eq(Tools.tool_names(true, "v2", true), Tools.tool_names(true, "v2"), "same tools; only train changes")


func _validate(t) -> void:
	var ok := func(raw: Dictionary, mechs: bool = true) -> Dictionary:
		var v: Dictionary = Tools.validate(raw, 64, 64, "v2", mechs)
		return v.cmd if v.ok else {"error": v.error, "detail": v.detail}
	var c: Dictionary = ok.call({"tool": "train", "building": 52, "unit": "mech", "loadout": ["Plating", "lance"]})
	t.eq(c.get("loadout"), ["plating", "lance"], "loadout ids lower-cased (the sim puts them in catalogue order)")
	t.eq(ok.call({"tool": "train", "building": 52, "unit": "mech", "loadout": "lance, plate"}).get("loadout"), ["lance", "plating"],
		"comma string and alias (plate -> plating)")
	t.eq(ok.call({"tool": "train", "building": 52, "unit": "mech", "loadout": "[\"gatling\",\"servo\"]"}).get("loadout"),
		["gatling", "servos"], "JSON string and singular servo")
	t.eq(ok.call({"tool": "train", "building": 52, "unit": "mech"}).get("error"), "bad_args", "mech without loadout")
	t.eq(ok.call({"tool": "train", "building": 52, "unit": "mech", "loadout": []}).get("error"), "bad_args", "empty loadout")
	t.eq(ok.call({"tool": "train", "building": 52, "unit": "mech", "loadout": ["laser"]}).get("error"), "bad_args", "unknown part")
	t.eq(ok.call({"tool": "train", "building": 52, "unit": "mech", "loadout": ["lance", "plating", "plating", "servos"]}).get("error"),
		"bad_args", "more parts than slots")
	t.check(not ok.call({"tool": "train", "building": 52, "unit": "tank", "loadout": ["lance"]}).has("loadout"),
		"a loadout on another unit is dropped")
	# Setting off: exactly the plain v2 validation.
	for raw in [{"tool": "train", "building": 52, "unit": "tank", "count": 2}, {"tool": "train", "building": 52, "unit": "tank", "loadout": ["lance"]},
			{"tool": "train", "building": 52, "unit": "mech", "loadout": ["lance"]}]:
		t.eq(Tools.validate(raw, 64, 64, "v2", false), Tools.validate(raw, 64, 64, "v2"), "mechs off validates as plain v2: %s" % [raw])
	t.eq(ok.call({"tool": "train", "building": 52, "unit": "mech", "loadout": ["lance"]}, false).get("error"), "bad_args",
		"mechs off: no mech unit")
	# The slot rule (one weapon, two systems) is the sim's: the tool accepts the shape, the sim answers bad_args.
	var s := sim(true)
	s.debug_set_brass(0, 2000)
	var fac := s.debug_spawn(0, "factory", 12, 30)
	var r: Dictionary = s.submit(0, ok.call({"tool": "train", "building": fac, "unit": "mech", "loadout": ["lance", "gatling"]}))
	t.check(not bool(r.get("ok", true)) and String(r.get("error", "")) == "bad_args", "two weapons: the sim rejects it (%s)" % [r])


func _prompts(t) -> void:
	# Off: byte-identical, every variant.
	for pl in [true, false]:
		for jo in [false, true]:
			for nat in [true, false]:
				t.eq(Prompt.system_prompt_rules(nat, not nat, 12, pl, "v2", jo, {}, false), Prompt.system_prompt_rules(nat, not nat, 12, pl, "v2", jo),
					"mechs off: rules prompt unchanged (plan %s, json %s, native %s)" % [pl, jo, nat])
	t.eq(Prompt.system_prompt("suits", true, false, "v2", {}, false), Prompt.system_prompt("suits", true, false, "v2"), "mechs off: v2 full prompt unchanged")
	t.eq(Prompt.system_prompt_rules(true, false, 12, true, "v1", false, {}, true), Prompt.system_prompt_rules(true, false, 12, true, "v1"),
		"mechs is ignored on v1")
	var off := Prompt.system_prompt_rules(true, false, 12, true, "v2")
	var on := Prompt.system_prompt_rules(true, false, 12, true, "v2", false, {}, true)
	var sec := "\n".join(Rules.mechs_reference())
	t.check(not off.contains("MECHS") and on.contains("\n\n" + sec + "\n\nEACH TURN"), "MECHS section after the rules, before EACH TURN")
	t.eq(on.replace("\n\n" + sec, ""), off, "removing the section gives the prompt without mechs")
	# Within the budget: the rules prompt (plan or not) and the full v2 prompt, the ones the seats use.
	_within_budget(t, {}, "mechs on")
	# Facts from the data, no strategy words.
	for want in ["MECHS: factory trains mech, a light frame (hp 200, speed 2.5, vision 7.5, pop 3, cost 90, train 16 s)",
			"gatling: rifle 7 every 0.6 s, range 5 (+40)", "lance: charge 32 every 2.5 s, range 4.5 (+60)",
			"plating: armoured, +1 armour, -20% speed (+45)", "servos: +40% speed (+30)"]:
		t.check(sec.contains(want), "MECHS states: %s\n%s" % [want, sec])
	for bad in ["should", "recommend", "best ", "counter", "strong against", "weak against", "beats"]:
		t.check(not sec.to_lower().contains(bad), "MECHS section has no strategy text (%s)" % bad)
	var txt := Prompt.system_prompt_rules(false, true, 12, true, "v2", false, {}, true)
	t.check(txt.contains("MECHS") and txt.contains("loadout"), "text-tools prompt: MECHS section and the loadout argument")
	# With friction (#59) too: MECHS after the rules, then FRICTION, then EACH TURN, and the same prompts within the budget
	# at every level (docs/mechs.md §7).
	var levels: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/v2/friction.json"))["levels"]
	for lv in ["low", "medium", "high"]:
		var fr := {"level": lv}
		for eff in levels[lv]:
			var sub := {}
			for kn in levels[lv][eff]:
				sub[kn] = int(levels[lv][eff][kn])
			fr[eff] = sub
		var both := Prompt.system_prompt_rules(true, false, 12, true, "v2", false, fr, true)
		var fl := "\n".join(Prompt.friction_lines(fr))
		t.check(both.contains("\n\n" + sec + "\n" + fl + "\n\nEACH TURN"), "%s friction + mechs: MECHS, then FRICTION, then EACH TURN" % lv)
		t.eq(both.replace("\n\n" + sec, ""), Prompt.system_prompt_rules(true, false, 12, true, "v2", false, fr), "%s friction + mechs: removing MECHS gives the friction prompt" % lv)
		_within_budget(t, fr, "mechs + %s friction" % lv)


## The three native-tools prompts an LLM seat uses with mechs on (rules prompt with and without the plan line, full v2
## prompt), with the friction knobs `fr` ({} = off), each within the shared budget.
func _within_budget(t, fr: Dictionary, what: String) -> void:
	for pr in [[Prompt.system_prompt_rules(true, false, 12, true, "v2", false, fr, true), "rules, plan"],
			[Prompt.system_prompt_rules(true, false, 12, false, "v2", false, fr, true), "rules, no plan"],
			[Prompt.system_prompt("hackers", true, false, "v2", fr, true), "full v2 prompt"]]:
		var tok := Budget.tokens(String(pr[0]))
		t.check(tok <= Budget.TOKENS, "%s: %s within %d tokens (%d)" % [what, pr[1], Budget.TOKENS, tok])


func _state(t) -> void:
	var s := sim(true)
	s.debug_spawn(0, "mech", 14.5, 30.5, ["lance", "plating"])
	s.debug_spawn(0, "mech", 15.5, 30.5, ["lance", "plating"])
	s.debug_spawn(0, "mech", 16.5, 30.5, ["gatling"])
	var em := s.debug_spawn(1, "mech", 17.5, 31.5, ["gatling", "servos", "servos"])
	s.step()
	var o: Dictionary = s.observe(0)
	t.check(Rules.mechs_of(o) and not Rules.mechs_of(sim(false).observe(0)), "mechs_of reads obs.mechs")
	var st := Prompt.state_text(o)
	t.check(st.contains("Your mech: 3 [ids ") and st.contains("; lance+plating 2, gatling 1."), "own mechs with loadouts: " + st)
	t.check(st.contains("1 mech [ids %d] near " % em) and st.contains("(gatling+servos+servos 1)"), "enemy mech with its loadout: " + st)
	# Off: the same state text as before (no mech line, no loadouts anywhere).
	var so := sim(false)
	so.step()
	t.check(not Prompt.state_text(so.observe(0)).contains("mech"), "mechs off: no mech in the state text")
	# A grouped row (more than obs_group_over own units) carries a loadouts tally.
	var grouped := {"ruleset": "v2", "mechs": {"parts": Mechs.part_ids()}, "own": {"units": [
		{"type": "mech", "count": 3, "ids": [7, 8, 9], "center": [10.0, 10.0], "hp_pct": 90, "states": {"idle": 3},
			"loadouts": {"gatling": 1, "lance+plating": 2}}]}}
	t.check(Prompt.state_text(grouped).contains("Your mech: 3 [ids 7,8,9] around (10,10); lance+plating 2, gatling 1."),
		"grouped mechs: " + Prompt.state_text(grouped))


func _controller(t) -> void:
	var Ctl = load("res://ai/llm_controller.gd")
	var s := sim(true)
	s.step()
	var o: Dictionary = s.observe(0)
	var lm: Dictionary = Ctl.lite_messages(o, CTX, "hackers", [], {"max_commands": 12})
	t.eq(lm.system, Prompt.system_prompt_rules(true, false, 12, true, "v2", false, {}, true), "lite_messages: obs.mechs -> MECHS section")
	var so := sim(false)
	so.step()
	t.eq(Ctl.lite_messages(so.observe(0), CTX, "hackers", [], {"max_commands": 12}).system, Prompt.system_prompt_rules(true, false, 12, true, "v2"),
		"lite_messages without obs.mechs: unchanged")
	var fac := s.debug_spawn(0, "factory", 12, 30)
	s.step()
	o = s.observe(0)
	var calls := [{"name": "train", "arguments": {"building": fac, "unit": "mech", "loadout": ["plate", "lance"]}}]
	var cr: Dictionary = Ctl.commands_from_reply("", "PLAN: a plated lance.", calls, o, {}, true, 12)
	t.check(cr.batch.commands.size() == 1 and cr.batch.commands[0].get("loadout") == ["plating", "lance"],
		"reply -> train mech with its loadout: %s %s" % [cr.batch.commands, cr.batch.rejected])
	var cr0: Dictionary = Ctl.commands_from_reply("", "", calls, so.observe(0), {}, true, 12)
	t.check(cr0.batch.commands.is_empty() and cr0.batch.rejected.size() == 1, "same reply without the setting: rejected")
	var ctl = Ctl.new(0, {"type": "llm", "prompt": "rules", "ruleset": "v2"}, "hackers", null)
	t.check(not ctl.prompt_meta().has("mechs"), "prompt_meta: no mechs key by default")


func _bot(t) -> void:
	t.eq(BotV2.mech_designs({}), [], "no knob: no mechs")
	t.eq(BotV2.mech_designs({"mech_loadout": "plating+lance"}), [["lance", "plating"]], "a '+' string, canonical order")
	t.eq(BotV2.mech_designs({"mech_loadout": ["lance", "plating"]}), [["lance", "plating"]], "a list of part ids")
	t.eq(BotV2.mech_designs({"mech_loadout": [["gatling"], "lance+plating", ["plating"]]}), [["gatling"], ["lance", "plating"]],
		"several loadouts; one without a weapon is left out")
	t.eq(BotV2.mech_designs({"tune": {"mech_loadout": "gatling+servos"}}), [["gatling", "servos"]], "tune.mech_loadout")
	# A whole match: the knob trains mechs with the setting on, and changes nothing without it.
	var designs := [["lance", "plating"], ["gatling", "servos"]]
	var with_knob := await _match(true, {"mech_loadout": designs})
	t.check(int(with_knob.mechs) >= 2, "mech_loadout + setting on: the bot trains mechs (%d) and fields them (%s)" % [with_knob.mechs, with_knob.loadouts])
	t.check(with_knob.loadouts.has("lance+plating") and with_knob.loadouts.has("gatling+servos"), "the bot rotates its loadouts: %s" % [with_knob.loadouts])
	t.eq(int(with_knob.rejected), 0, "no rejected bot commands with mechs")
	var plain := await _match(false, {})
	var knob_off := await _match(false, {"mech_loadout": designs})
	t.eq(knob_off.hash, plain.hash, "mech_loadout without the setting: the same match, hash for hash")
	t.eq(int(plain.mechs), 0, "no mechs without the setting")


## Two scripted v2 bots (P0 normal with `knob`, P1 easy) for 9000 ticks; every 20 ticks each decides on its observation.
func _match(mechs: bool, knob: Dictionary) -> Dictionary:
	var s := sim(mechs, 11)
	var bots := [BotV2.new(0, {"type": "scripted", "level": "normal"}.merged(knob), "hackers"),
		BotV2.new(1, {"type": "scripted", "level": "easy"}, "suits")]
	var rejected := 0
	var trained := 0
	var seen := {}
	var done_ids := {}
	while s.tick < 9000 and s.winner() == -1:
		if s.tick % 20 == 0:
			for p in 2:
				var d: Dictionary = await bots[p].decide(s.observe(p), {"tick": s.tick, "time_mode": "fixed"})
				rejected += int(d.get("raw", {}).get("rejected", []).size())
				for c in d.get("commands", []):
					if String(c.get("tool", "")) in ["wait", "note"]:
						continue
					s.submit(p, c)
		s.step()
		for e in s.events_since(s.tick - 1):
			if String(e.get("type", "")) == "train_done" and e.has("loadout") and int(e.get("owner", -1)) == 0 \
					and not done_ids.has(int(e.get("to", -1))):
				done_ids[int(e.get("to", -1))] = true
				trained += 1
				seen[Mechs.label(e.loadout)] = true
	return {"hash": s.state_hash(), "mechs": trained, "loadouts": seen.keys(), "rejected": rejected}
