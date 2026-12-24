extends RefCounted
## The Caravan (docs/caravan.md) on the AI side: tools, rules text, state text, and the bot that plays them.

const Tools = preload("res://ai/tools.gd")
const Prompt = preload("res://ai/prompt.gd")
const Rules = preload("res://ai/game_rules.gd")
const BotV2 = preload("res://ai/scripted_bot_v2.gd")
const SimScript = preload("res://sim/sim.gd")


func sim() -> SimScript:
	return SimScript.new({"ruleset": "v2", "seed": 3, "map": "canal_cross", "players": [{"faction": "caravan"}, {"faction": "suits"}]})


func run(t) -> bool:
	var x := ["caravan"]
	t.eq(FileAccess.get_file_as_string(Tools.tools_path("v2", false, false, x)), Tools.tools_json("v2", false, false, x), "the exported tools are what the table says")
	t.check(not JSON.stringify(Tools.table("v2")).contains("aravan"), "plain v2 tools do not mention them")
	for c in [{"tool": "use_ability", "unit": 5, "ability": "walk", "x": 3, "y": 4}, {"tool": "research", "building": 5, "tech": "long_strides"}]:
		t.check(Tools.validate(c, 64, 64, "v2", false, true, x).ok and not Tools.validate(c, 64, 64, "v2").ok, "%s only in a match with the Caravan" % c.tool)
	var s := sim()
	var o: Dictionary = s.observe(0)
	t.eq([Rules.extras_of(o), Rules.extras_of(s.observe(1))], [x, x], "both seats are told that the Caravan plays")
	var sys: String = Prompt.system_prompt_rules(false, false, 6, true, "v2", false, {}, false, Rules.seats_of(o), x)
	for part in ["WALKING BUILDINGS", "On its legs it does nothing else", "a street as wide as the building", "Outrider", "Harpooner", "long_strides", "iron_knees", "60% faster"]:
		t.check(sys.contains(part), "the rules say: %s" % part)
	t.check(not Prompt.system_prompt_rules(false, false, 6, true, "v2").contains("Caravan"), "a match of Hackers and Suits is not told of them")
	var hq = s._order.filter(func(e): return e.type == "hq")[0]
	t.check(s.submit(0, {"tool": "use_ability", "unit": hq.id, "ability": "walk", "x": hq.tx + 2, "y": hq.ty + 2}).ok, "the Flagship may overlap its own ground")
	for i in 4:
		s.step()
	var user: String = Prompt.user_message_rules(s.observe(0), {}, [], "caravan")
	t.check(user.begins_with("You play the CARAVAN.") and user.contains("Walking: hq %d" % hq.id), "the state says what is on its legs")

	# the bot: when its field is dug out, the base goes to the next
	var bot = BotV2.new(0, {"level": "hard"}, "caravan")
	var m := sim()
	var refused := {}
	var n := 0
	var walks := 0
	for i in 7000:
		if i == 4000:
			for e in m._order:   # the home field is nearly empty
				if e.kind == 2 and Vector2(e.x - m.players[0].start_x * 1000, e.y - m.players[0].start_y * 1000).length() < 11000.0:
					e.amount = mini(e.amount, 30)
		if i % 20 == 0:
			for c in bot.decide(m.observe(0), {"tick": m.tick}).commands:
				if c.tool in ["wait", "note"]:
					continue
				var r: Dictionary = m.submit(0, c)
				if not r.ok and r.error == "pop_cap":
					continue   # a match tells the bot what became of its orders; here nobody does
				if not r.ok:
					n += 1
					refused[str([i, c.tool, c.get("ability", c.get("building", "")), c.get("unit", ""), r.get("error"), r.get("detail", "")])] = true
				elif c.get("ability", "") == "walk":
					walks += 1
		m.step()
	t.check(walks >= 1, "a base whose field is dug out walks to the next (%d times)" % walks)
	t.check(m._order.any(func(e): return e.type == "barracks" and e.owner == 0) and m.players[0].units_built > 10, "it plays on (%d units)" % m.players[0].units_built)
	t.check(n <= 3, "its commands are accepted (%d refused: %s)" % [n, str(refused.keys()).left(700)])

	# a field no wide street leads to is asked for once, and then another
	var lost = BotV2.new(0, {"level": "hard"}, "caravan")
	var k := sim()
	for e in k._order:
		if e.kind == 2 and Vector2(e.x - k.players[0].start_x * 1000, e.y - k.players[0].start_y * 1000).length() < 11000.0:
			e.amount = 30
	k.players[0].explored.fill(1)
	var asked := []
	var told := []
	for i in 1600:
		if i % 20 == 0:
			var d: Dictionary = lost.decide(k.observe(0), {"tick": k.tick, "last_results": told})
			lost._explored.fill(1)     # late in a match it has been everywhere on its side
			told = []
			for c in d.commands:
				if c.tool == "use_ability" and c.ability == "walk":
					asked.append([c.unit, c.x, c.y])
					told.append({"cmd": c, "result": {"ok": false, "error": "bad_placement", "detail": "no street that leads there is wide enough"}})
				elif not c.tool in ["wait", "note"]:
					told.append({"cmd": c, "result": k.submit(0, c)})
		k.step()
	t.check(asked.size() >= 2, "refused one field, it tries another: %s" % [asked])
	t.check(range(asked.size()).all(func(a): return asked.find(asked[a]) == a), "and never the same one again soon: %s" % [asked])
	return true
