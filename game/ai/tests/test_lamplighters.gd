extends RefCounted
## The Lamplighters (docs/lamplighters.md) on the AI side: tools, rules text, state text, and the bot that plays them.

const Tools = preload("res://ai/tools.gd")
const Prompt = preload("res://ai/prompt.gd")
const Rules = preload("res://ai/game_rules.gd")
const BotV2 = preload("res://ai/scripted_bot_v2.gd")
const SimScript = preload("res://sim/sim.gd")


func run(t) -> bool:
	var x := ["lamplighters"]
	t.eq(FileAccess.get_file_as_string(Tools.tools_path("v2", false, false, x)), Tools.tools_json("v2", false, false, x), "the exported tools are what the table says")
	t.check(not JSON.stringify(Tools.table("v2")).contains("lamp"), "plain v2 tools do not mention them")
	for c in [{"tool": "build", "unit": 5, "building": "lamp", "x": 3, "y": 4}, {"tool": "research", "building": 5, "tech": "limelight"}]:
		t.check(Tools.validate(c, 64, 64, "v2", false, true, x).ok and not Tools.validate(c, 64, 64, "v2").ok, "%s only in a match with Lamplighters" % c.tool)
	var s := SimScript.new({"ruleset": "v2", "seed": 3, "map": "canal_cross", "players": [{"faction": "lamplighters"}, {"faction": "suits"}]})
	var o: Dictionary = s.observe(0)
	t.eq([Rules.extras_of(o), Rules.extras_of(s.observe(1))], [x, x], "both seats are told that Lamplighters play")
	var sys: String = Prompt.system_prompt_rules(false, false, 6, true, "v2", false, {}, false, Rules.seats_of(o), x)
	for part in ["LAMPS AND LIGHT", "within 6 tiles of a finished hq", "15% more damage", "25% less", "every lamp beyond it goes dark", "Lampman", "Moth", "long_chain", "limelight", "2 tiles further apart"]:
		t.check(sys.contains(part), "the rules say: %s" % part)
	t.check(sys.contains("Enforcer") and not sys.contains("Cutout"), "only the two sides in the match are described")
	t.check(not Prompt.system_prompt_rules(false, false, 6, true, "v2").contains("amplighter"), "a match of Hackers and Suits is not told of them")
	s.debug_spawn(0, "infantry", 32.5, 32.5)
	var far := s.debug_spawn(0, "lamp", 34, 34)
	for i in 6:
		s.step()
	o = s.observe(0)
	var user: String = Prompt.user_message_rules(o, {}, [], "lamplighters")
	t.check(user.begins_with("You play the LAMPLIGHTERS."), "the state names the side")
	t.check(user.contains("Your light: 1 lamps, dark: %d." % far), "it says which lamps are out")
	t.check(user.contains("Outside your light: 1 units"), "and who stands outside")
	t.check(user.contains("1x1 ("), "and where the next lamp may go")
	t.check(not Prompt.user_message_rules(s.observe(1), {}, [], "suits").contains("Your light"), "the other side's state does not")

	# the bot: a chain of lamps toward the enemy, and the army in its light
	var bot = BotV2.new(0, {"level": "hard"}, "lamplighters")
	var m := SimScript.new({"ruleset": "v2", "seed": 3, "map": "canal_cross", "players": [{"faction": "lamplighters"}, {"faction": "suits"}]})
	var refused := {}
	var n := 0
	for i in 6000:
		if i % 20 == 0:
			for c in bot.decide(m.observe(0), {"tick": m.tick}).commands:
				if c.tool in ["wait", "note"]:
					continue
				var r: Dictionary = m.submit(0, c)
				if not r.ok:
					n += 1
					refused[str([c.tool, c.get("building", ""), r.get("error")])] = true
		if i == 4500:   # somebody cuts the chain
			var lamps := m._order.filter(func(e): return e.type == "lamp" and e.done)
			t.check(lamps.size() >= 4, "it puts up lamps (%d)" % lamps.size())
			if lamps.size() >= 4:
				m._damage(lamps[1], 9999, 1, -1)
		m.step()
	var ours := m._order.filter(func(e): return e.type == "lamp" and e.done)
	var hq: Array = m._order.filter(func(e): return e.type == "hq")
	var far_out := 0.0
	for e in ours:
		if e.lit:
			far_out = maxf(far_out, Vector2(e.x - hq[0].x, e.y - hq[0].y).length() / 1000.0)
	t.check(ours.all(func(e): return e.lit), "it mends the chain when it is cut (%d of %d burn)" % [ours.filter(func(e): return e.lit).size(), ours.size()])
	t.check(far_out > 20.0, "and carries the light far out (%.0f tiles)" % far_out)
	t.check(n <= 3, "its commands are accepted (%d refused: %s)" % [n, str(refused.keys())])
	# dearer lamps left their house the last to fill when the first attack came (docs/factions.md, "Balance")
	t.check(5 * Rules.lamp_stat("cost") <= Rules.cost("depot", "lamplighters", "v2"), "five lamps cost no more than a Gasholder")
	var place := ["lamplighters", "hackers"].map(func(f): return float(Rules.cost("infantry", f, "v2")) / Rules.pop("infantry", f, "v2"))
	t.check(place[0] <= 1.1 * place[1], "a place costs a Lampman's side %.0f brass, at most a tenth more than Hackers (%.0f)" % place)
	_leaves_a_shot_lamp(t)
	return true


## Where a lamp was shot it stays dark for a while, though nobody sees the guns any more, unless the army stands there: on the maps they
## lost most, a third of their lamps went up beside one just shot, for the same guns (docs/factions.md, "Balance").
func _leaves_a_shot_lamp(t) -> void:
	for guarded in [false, true]:
		var m := SimScript.new({"ruleset": "v2", "seed": 3, "map": "canal_cross", "players": [{"faction": "lamplighters"}, {"faction": "suits"}]})
		var home := Vector2(m.players[0].start_x, m.players[0].start_y)
		var dir := (Vector2(m.W, m.H) / 2.0 - home).normalized()
		m.debug_spawn(0, "barracks", home.x + 1.0, home.y + 7.0)
		var bot = BotV2.new(0, {"level": "hard"}, "lamplighters")
		var asked := []
		var shot := Vector2.ZERO
		for i in 2000:
			if i % 20 == 0:
				for c in bot.decide(m.observe(0), {"tick": m.tick}).commands:
					if c.tool == "build" and c.building == "lamp":
						var at := Vector2(c.x + 0.5, c.y + 0.5)
						if shot != Vector2.ZERO and at.distance_to(shot) < 9.0:
							asked.append(m.tick)
						elif shot == Vector2.ZERO:
							shot = at
							var id := m.debug_spawn(0, "lamp", int(c.x), int(c.y))
							bot.decide(m.observe(0), {"tick": m.tick + 1})
							m._damage(m.debug_ent(id), 9999, 1, -1)
							if guarded:
								for k in 5:
									m.debug_spawn(0, "infantry", at.x - dir.x * 2.0 + k * 0.7, at.y - dir.y * 2.0)
					elif shot != Vector2.ZERO and guarded and c.has("units"):
						continue   # the army stays where it stands
					m.submit(0, c)
			m.step()
		t.check(shot != Vector2.ZERO, "it asks for a lamp")
		if guarded:
			t.check(not asked.is_empty() and asked[0] < 700, "with the army there the next one goes up at once (%s)" % str(asked.slice(0, 3)))
		else:
			t.check(asked.is_empty() or asked[0] >= 900, "a lamp that was shot is left for 45 seconds (%s)" % str(asked.slice(0, 3)))
			t.check(not asked.is_empty(), "and put up again after them")
