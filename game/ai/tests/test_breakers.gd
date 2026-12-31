extends RefCounted
## The Breakers (docs/breakers.md) on the AI side: tools, rules text, state text, and the bot that plays them.

const Tools = preload("res://ai/tools.gd")
const Prompt = preload("res://ai/prompt.gd")
const Rules = preload("res://ai/game_rules.gd")
const BotV2 = preload("res://ai/scripted_bot_v2.gd")
const SimScript = preload("res://sim/sim.gd")
const Runner = preload("res://runner/match_runner.gd")


func sim(f1: String = "suits") -> SimScript:
	return SimScript.new({"ruleset": "v2", "seed": 3, "map": "canal_cross", "players": [{"faction": "breakers"}, {"faction": f1}]})


## The runner's price of a unit type in a match of these two sides.
func price(factions: Array, type: String) -> int:
	var r = Runner.new()
	r.ruleset = "v2"
	r.config = {"players": factions.map(func(f): return {"faction": f})}
	r._load_values()
	return int(r._values.get(type, 0))


func run(t) -> bool:
	t.eq([price(["hackers", "suits"], "infantry"), price(["suits", "suits"], "tank")], [64, 177], "the Breakers' prices stay out of matches they are not in")
	t.eq([price(["breakers", "suits"], "infantry"), price(["breakers", "suits"], "crawler")], [68, 140], "and count in theirs")
	var x := ["breakers"]
	t.eq(FileAccess.get_file_as_string(Tools.tools_path("v2", false, false, x)), Tools.tools_json("v2", false, false, x), "the exported tools are what the table says")
	t.check(not JSON.stringify(Tools.table("v2")).contains("crawler"), "plain v2 tools do not mention them")
	for c in [{"tool": "train", "building": 5, "unit": "crawler"}, {"tool": "research", "building": 5, "tech": "patchwork"}]:
		t.check(Tools.validate(c, 64, 64, "v2", false, true, x).ok and not Tools.validate(c, 64, 64, "v2").ok, "%s only in a match with Breakers" % c.tool)

	var s := sim()
	var o: Dictionary = s.observe(0)
	t.eq([Rules.extras_of(o), Rules.extras_of(s.observe(1))], [x, x], "both seats are told that Breakers play")
	var sys: String = Prompt.system_prompt_rules(false, false, 6, true, "v2", false, {}, false, Rules.seats_of(o), x)
	for part in ["WRECKS AND CRAWLERS", "Breakers' workers gather it like brass", "at most 5", "Cutter", "Magpie", "strip_crews", "patchwork", "50% more brass"]:
		t.check(sys.contains(part), "the rules say: %s" % part)
	t.check(sys.contains("Enforcer") and not sys.contains("Cutout"), "only the two sides in the match are described")
	var classic: String = Prompt.system_prompt_rules(false, false, 6, true, "v2")
	t.check(not classic.contains("Breaker") and not classic.contains("torch"), "a match of Hackers and Suits is not told of them")
	s.debug_spawn(0, "infantry", 30.5, 30.5)
	s.debug_spawn(0, "crawler", 26.5, 30.5)
	s._leave_wreck("tank", 210, 40, 31500, 31500)
	s._update_fog()
	o = s.observe(0)
	var user: String = Prompt.user_message_rules(o, {}, [], "breakers")
	t.check(user.begins_with("You play the BREAKERS."), "the state names the side")
	t.check(user.contains("Wrecks you can gather: tank %d at (31,31), 84 brass, gone in 1200 ticks." % int(o.wrecks[0].id)), "it lists the wrecks")
	t.check(user.contains("Your crawler: 1"), "and the Crawlers")
	t.check(not Prompt.user_message_rules(s.observe(1), {}, [], "suits").contains("Wrecks"), "the other side's state has no wrecks")

	# the bot: no depot, a Crawler instead, and workers on a wreck beside its base
	var bot = BotV2.new(0, {"level": "hard"}, "breakers")
	var m := sim()
	var built := {}
	var salvaged := false
	var refused := 0
	for i in 4200:
		if i % 20 == 0:
			for c in bot.decide(m.observe(0), {"tick": m.tick}).commands:
				if c.tool in ["wait", "note"]:
					continue
				var r: Dictionary = m.submit(0, c)
				refused += 0 if r.ok else 1
				if c.tool == "train":
					built[c.unit] = true
				elif c.tool == "build":
					built[c.building] = true
		if i == 2000:
			var h: Array = m.observe(0).map.your_start
			m._leave_wreck("tank", 210, 40, int(float(h[0]) * 1000) + 5000, int(float(h[1]) * 1000) + 5000)
		if i == 2900:   # sent there, or gone there by themselves when their node was taken
			salvaged = m._order.all(func(e): return e.type != "wreck" or e.amount < 84)
		m.step()
	t.check(built.has("crawler") and built.has("barracks") and built.has("infantry") and not built.has("depot"), "the bot builds Crawlers and no depot: %s" % str(built.keys()))
	t.check(salvaged, "its Pickers cut up a wreck near its base")
	t.check(refused <= 3, "its commands are accepted (%d refused)" % refused)
	_no_picker_under_fire(t)
	_gathers_at_a_field(t)
	# the headquarters trains Pickers and Crawlers one after the other: at 220 ticks each its Crawlers cost it two or three Pickers in
	# the first three minutes, where the other sides' headquarters trained without a pause (docs/factions.md, "Balance")
	t.check(2 * int(Rules.breakers_stat("train_ticks")) <= int(Rules.entry("worker", "breakers", "v2").train_ticks), "a Crawler keeps the headquarters from training for half a Picker at most")
	# plates against many small shots, not against few heavy ones: they lost to Hackers and won from Suits
	var cutter: Dictionary = Rules.entry("infantry", "breakers", "v2")
	var rifle := func(f): return float(Rules.entry("infantry", f, "v2").dmg)
	t.check(cutter.armor / rifle.call("hackers") >= 0.3 and cutter.armor / rifle.call("suits") < 0.2, "a Cutter's plates stop a third of a Cutout's shot and less than a fifth of an Enforcer's")
	t.check(ceilf(cutter.hp / (rifle.call("suits") - cutter.armor)) <= 10.0, "ten shots of an Enforcer bring one down, as before")
	return true


## The army gathers ahead of a Crawler that stands on its field, not of one that rolls: it was strung out behind a point that
## moved 17 times in eight minutes, and met the Hackers one by one (docs/factions.md, "Balance").
func _gathers_at_a_field(t) -> void:
	var m := sim()
	var bot = BotV2.new(0, {"level": "hard"}, "breakers")
	bot._begin(m.observe(0), {"tick": 0})
	var at_home: Vector2 = bot._staging
	var site: Dictionary = bot._map_sites.filter(func(s): return s.kind == "natural" and Vector2(s.x, s.y).distance_to(bot._home) < 30.0)[0]
	var field := Vector2(site.x + 1.5, site.y + 1.5)
	var c := m.debug_spawn(0, "crawler", 32.0, 30.0)
	bot._post[c] = field
	bot._begin(m.observe(0), {"tick": 0})
	t.eq(bot._staging, at_home, "a Crawler on the road moves nobody")
	m.debug_ent(c).x = int(field.x * 1000)
	m.debug_ent(c).y = int(field.y * 1000)
	m._update_fog()
	bot._begin(m.observe(0), {"tick": 0})
	t.check(bot._staging.distance_to(field) < 8.0 and bot._staging != at_home, "one that stands on its field does: %s" % str(bot._staging))


## A wreck in the reach of enemy guns is left alone, and a Picker who is at one is called back; without the guns it is worth the
## walk. (docs/factions.md, "Balance": two in three of the Pickers a match cost them died at such wrecks.)
func _no_picker_under_fire(t) -> void:
	for guns in [false, true]:
		var m := sim()
		var home := Vector2(m.players[0].start_x, m.players[0].start_y)
		var to := home + (Vector2(m.W, m.H) / 2.0 - home).normalized() * 12.0
		m._leave_wreck("tank", 210, 40, int(to.x * 1000), int(to.y * 1000))
		var at_it := m.debug_spawn(0, "worker", to.x - 1.0, to.y)
		if guns:
			var far := to + (to - home).normalized() * 4.0
			for i in 3:
				m.debug_ent(m.debug_spawn(1, "infantry", far.x, far.y + i)).dmg = 0
		var wreck: int = m._order.filter(func(e): return e.type == "wreck")[0].id
		m.submit(0, {"tool": "gather", "units": [at_it], "node": wreck})
		for i in 11:
			m.step()
		var bot = BotV2.new(0, {"level": "hard"}, "breakers")
		var sent := []
		var back := []
		for c in bot.decide(m.observe(0), {"tick": m.tick}).commands:
			if c.tool == "gather" and int(c.node) == wreck:
				sent.append_array(c.units)
			elif c.tool in ["gather", "move"] and c.units.has(at_it):
				back.append(at_it)
		t.check(sent.is_empty() == guns, "Pickers %s a wreck %s (%s)" % ["leave alone" if guns else "are sent to", "under fire" if guns else "nobody guards", str(sent)])
		t.check(back.is_empty() != guns, "the one who cuts there %s" % ("is called back" if guns else "goes on"))
