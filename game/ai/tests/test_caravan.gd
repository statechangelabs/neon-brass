extends RefCounted
## The Caravan (docs/caravan.md) on the AI side: tools, rules text, state text, and the bot that plays them.

const Tools = preload("res://ai/tools.gd")
const Prompt = preload("res://ai/prompt.gd")
const Rules = preload("res://ai/game_rules.gd")
const BotV2 = preload("res://ai/scripted_bot_v2.gd")
const War = preload("res://ai/scripted_bot_war.gd")
const SimScript = preload("res://sim/sim.gd")


func sim() -> SimScript:
	return SimScript.new({"ruleset": "v2", "seed": 3, "map": "canal_cross", "players": [{"faction": "caravan"}, {"faction": "suits"}]})


func run(t) -> bool:
	_streets(t)
	_place_for_place(t)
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

	var walking := BotV2.new(0, {"level": "hard"}, "caravan")
	walking._begin(s.observe(0), {})
	t.check(walking._defence_base("turret", 1).is_empty(), "a walking Flagship cannot anchor a turret")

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
	_full_house(t)
	return true


## With every place taken and brass left over, a place goes to a Land Barge and not to the next bike, and a second Wheelwright
## goes up for them (docs/factions.md, "Balance").
func _full_house(t) -> void:
	for f in ["caravan", "suits"]:
		var m := SimScript.new({"ruleset": "v2", "seed": 3, "map": "canal_cross", "players": [{"faction": f}, {"faction": "hackers"}]})
		var h := Vector2(m.players[0].start_x, m.players[0].start_y)
		m.players[0].explored.fill(1)
		for b in [["barracks", 8, 0], ["factory", 8, 6], ["lab", 0, 8], ["depot", 12, 3], ["depot", 4, 12], ["depot", 12, 8], ["depot", 8, 12], ["depot", 14, 12]]:
			m.debug_spawn(0, b[0], h.x + b[1], h.y + b[2])
		for i in 24:
			m.debug_spawn(0, "infantry", h.x + 10 + i % 6, h.y + 16 + i / 6)
		m.players[0].brass = 1500
		m.step()
		var o: Dictionary = m.observe(0)
		o.tick = 9000
		var bot = BotV2.new(0, {"level": "hard"}, f)
		bot.decide(o, {"tick": 9000})
		var places: int = o.resources.pop_max - o.resources.pop
		t.check(places >= 0 and places <= 8, "%s: the house is nearly full (%d of %d)" % [f, o.resources.pop, o.resources.pop_max])
		var got: Array = bot._cmds.filter(func(r): return r.c.tool == "train" and BotV2.ARMY.has(r.c.unit)).map(func(r): return r.c.unit)
		var c := bot._counts()
		var more: bool = bot._build_plan(c[0], c[1]).any(func(it): return it[0] == "factory")
		if f == "caravan":
			t.check(not got.is_empty() and not got.has("infantry") and more, "it trains %s, and wants another factory: %s" % [str(got), more])
		t.check((float(bot._comp_weights().tank) > 0.4) == (f == "caravan"), "%s: the share of tanks is %.2f" % [f, bot._comp_weights().tank])
		t.check(not more or f == "caravan", "%s keeps to its one factory" % f)



## Both sides of the wall are explored. A house fits at the post in every
## case. Only the gap and the size of the house decide whether it can go.
func _streets(t) -> void:
	for test in [["turret",1,false], ["turret",2,true], ["factory",2,false], ["factory",3,true], ["hq",3,false], ["hq",4,true]]:
		var rows := []
		for y in 64:
			var gap: bool = y >= 9 and y < 9 + test[1]
			rows.append(".".repeat(17) + ("." if gap else "#") + ".".repeat(46))
		var map := {"name":"street_test","width":64,"height":64,"tiles":rows,"resources":[],
			"starts":[{"x":7,"y":12},{"x":57,"y":52}]}
		var s := SimScript.new({"ruleset":"v2","seed":7,"map":map,"players":[{"faction":"caravan"},{"faction":"suits"}]})
		var base: bool = test[0] == "hq"
		var bot = BotV2.new(0, {}, "caravan") if base else War.new(0, {}, "caravan")
		var lead := s.debug_spawn(0, "infantry", 42, 12)
		if not base:
			s.debug_spawn(0, test[0], 10, 16)
			if test[0] == "factory":
				s.debug_spawn(0, "factory", 5, 20)
		s.players[0].explored.fill(1)
		var obs := s.observe(0)
		obs.tick = 2105
		obs.available.expansions = [{"x":23,"y":12,"kind":"natural"}, {"x":7,"y":26,"kind":"third"}]
		bot._begin(obs, {})
		bot._terrain = {"w":64,"h":64,"tiles":PackedStringArray(rows)}
		bot._explored.fill(1)
		if test[0] == "turret":
			var gun: Dictionary = bot._bld.filter(func(b): return b.type == "turret")[0]
			var post := {"x":34, "y":12}
			if test[1] == 2:
				bot._pending.append({"type":"turret", "tl":Vector2i(16,9)})
				t.check(bot._settle_at(post, gun).x < 0, "a queued site closes the way")
				bot._pending.clear()
				bot._map_nodes.append(Vector2i(17,9))
				t.check(bot._settle_at(post, gun).x < 0, "one known brass tile closes the way")
				bot._map_nodes.clear()
			else:
				var nearby: Vector2i = bot._settle_at({"x":18,"y":12}, gun)
				t.check(nearby.x >= 0 and nearby.x < 17, "choose a nearby reachable spot on this side of the wall")
		if not base:
			bot._defending = true   # exercise the Warlord's front, not the base move
			bot._fronts = [{"ids":[lead]}]
			bot._staging = Vector2(42,12)
		bot._travel()
		var walks: Array = bot._cmds.filter(func(row): return row.c.get("ability") == "walk")
		t.eq(walks.size(), 1 if base or test[2] else 0, "walk orders for %s with gap %d" % [test[0], test[1]])
		for row in walks:
			var answer := s.submit(0,row.c)
			t.check(answer.ok, "the simulation accepts %s via gap %d: %s" % [test[0], test[1], answer])
			if base:
				t.eq(row.c.x > 17, test[2], "the flagship chooses a reachable field")


## Its people drive faster, so a place of theirs may be worth a little less in a standing fight than a place of the Suits, not much:
## since they dig at the common rate nothing else makes up for it (docs/factions.md, "Balance"). An Outrider with 80 hp was a little too good
## for them. Worth: root of strength times damage per tick.
func _place_for_place(t) -> void:
	for row in [["infantry", 0.81, 0.83], ["antiarmor", 0.90, 1.0], ["tank", 0.96, 1.0]]:
		var worth := ["caravan", "suits"].map(func(f): return sqrt(Rules.stat(row[0], f, "hp", 0.0, "v2") * Rules.stat(row[0], f, "dmg", 0.0, "v2")
			/ Rules.stat(row[0], f, "cooldown", 1.0, "v2")) / Rules.stat(row[0], f, "pop", 1.0, "v2"))
		t.check(worth[0] >= row[1] * worth[1] and worth[0] <= row[2] * worth[1], "a place of %s: %.3f of the Suits', from %.2f to %.2f" % [row[0], worth[0] / worth[1], row[1], row[2]])
