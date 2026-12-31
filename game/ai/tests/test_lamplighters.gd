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
	_lamps_are_no_base(t)
	_it_gathers_in_its_own_half(t)
	return true


## A match in which the first seat has a barracks and its workers; `men` soldiers stand 8 tiles out.
func _camp(men: int) -> Variant:
	var m := SimScript.new({"ruleset": "v2", "seed": 3, "map": "canal_cross", "players": [{"faction": "lamplighters"}, {"faction": "suits"}]})
	var h := _home(m)
	m.players[0].explored.fill(1)
	m.players[0].brass = 400
	m.debug_spawn(0, "barracks", h.x + 8, h.y)
	for i in 20:
		m.debug_spawn(0, "worker", h.x + 5 + i % 6, h.y + 5 + i / 6)
	for i in men:
		m.debug_spawn(0, "infantry", h.x + 8 + i % 6, h.y + 8 + i / 6)
	return m


func _chain(m: Variant, n: int) -> void:
	for i in n:
		m.debug_spawn(0, "lamp", _home(m).x + 3 + 4 * i, _home(m).y + 3 + 4 * i)


func _home(m: Variant) -> Vector2:
	return Vector2(m.players[0].start_x, m.players[0].start_y)


func _ask(m: Variant) -> Variant:
	for i in 6:   # until the lamps burn
		m.step()
	var o: Dictionary = m.observe(0)
	o.tick = 6000
	var bot = BotV2.new(0, {"level": "hard"}, "lamplighters")
	bot.decide(o, {"tick": 6000})
	return bot


## The chain runs through the middle of the map, where somebody always passes: that is no attack on the base, and the wave goes on.
func _lamps_are_no_base(t) -> void:
	for at_home in [false, true]:
		var m = _camp(12)
		var h := _home(m)
		var out := Vector2(4, 6) if at_home else Vector2(17, 17)
		_chain(m, 4)
		for i in 2:
			m.debug_spawn(1, "infantry", h.x + out.x + i, h.y + out.y)
		var bot = _ask(m)
		t.check(not bot._enemies.is_empty(), "it sees them")
		t.eq(bot._defending, at_home, "Enforcers %s" % ("at the Gasworks are an attack" if at_home else "beside a lamp far out are none"))


## Recruits come one by one. At the lamp furthest forward, 18 tiles from the enemy's start, they met his army that way; now
## they gather at the furthest lamp of their own half.
func _it_gathers_in_its_own_half(t) -> void:
	var m = _camp(12)
	_chain(m, 9)
	var bot = _ask(m)
	var way: float = bot._home.distance_to(bot._estart)
	t.check(bot._front_light(18.0).distance_to(bot._home) > 0.55 * way, "the chain reaches beyond the middle")
	t.check(bot._staging.distance_to(bot._home) <= 0.5 * way, "and the army gathers on this side of it (%.0f of %.0f tiles)" % [bot._staging.distance_to(bot._home), way])
