extends RefCounted
## Airships (docs/airships.md): tools, rules text and state text of a match that has them, and nothing of it without.

const Tools = preload("res://ai/tools.gd")
const Prompt = preload("res://ai/prompt.gd")
const Rules = preload("res://ai/game_rules.gd")
const SimScript = preload("res://sim/sim.gd")


func sim(on: bool) -> SimScript:
	var cfg := {"ruleset": "v2", "seed": 3, "map": "canal_cross", "players": [{"faction": "suits"}, {"faction": "hackers"}]}
	if on:
		cfg["airships"] = true
	return SimScript.new(cfg)


func run(t) -> bool:
	var plain: Array = Tools.table("v2")
	var x := ["airships"]
	t.eq(FileAccess.get_file_as_string(Tools.tools_path("v2", false, false, x)), Tools.tools_json("v2", false, false, x), "the exported tools are what the table says")
	var train: Dictionary = Tools.spec_for("train", "v2", false, false, x)
	t.check(train.args.any(func(a): return a.name == "unit" and a["values"].has("airship")) and String(train.desc).contains("airship"), "train takes an airship")
	t.check(not JSON.stringify(plain).contains("airship") and not JSON.stringify(plain).contains("crash"), "plain v2 tools do not mention it")
	t.eq(Tools.validate({"tool": "train", "building": 5, "unit": "airship"}, 64, 64, "v2").ok, false, "refused in a match without airships")
	t.eq(Tools.validate({"tool": "train", "building": 5, "unit": "airship"}, 64, 64, "v2", false, false, x).ok, true, "accepted with them")
	t.eq(Tools.validate({"tool": "use_ability", "unit": 5, "ability": "crash"}, 64, 64, "v2", false, true, x).ok, true, "crash too, with seats as well")

	var on := sim(true)
	var ship := on.debug_spawn(0, "airship", 30.5, 30.5)
	var foe := on.debug_spawn(1, "airship", 33.5, 30.5)
	on.debug_ent(ship).hp = 100
	on._ignite(on.debug_ent(ship), 1)
	on._update_fog()
	var o: Dictionary = on.observe(0)
	t.check(Rules.airships_of(o) and not Rules.airships_of(sim(false).observe(0)), "the observation says whether there are airships")
	var sys: String = Prompt.system_prompt_rules(false, false, 6, true, "v2", false, {}, false, [], x)
	var off: String = Prompt.system_prompt_rules(false, false, 6, true, "v2")
	t.check(sys.contains("AIRSHIPS (unit airship, trained at the factory once you have a lab)") and sys.contains("Dividend") and sys.contains("Moonshiner"), "the rules describe both ships")
	t.check(sys.contains("At 50% of its hp it catches fire") and sys.contains("yours too"), "the fire and the crash are told in plain words")
	t.check(not off.contains("irship"), "without airships the prompt does not mention them")
	t.check(sys.length() - off.length() < 1700, "the section stays short (%d characters with its tools)" % (sys.length() - off.length()))
	var user: String = Prompt.user_message_rules(o, {}, [], "suits")
	t.check(user.contains("Your airship: 1 [ids %d]" % ship) and user.contains("on fire, falling soon: %d" % ship), "the state lists an own airship and that it burns")
	t.check(user.contains("1 airship [ids %d]" % foe), "and the enemy's")
	_ships_fill_the_house(t)
	_a_wave_counts_places(t)
	_a_full_house_buys_by_places(t)
	return true


## Two Dividends hold ten of the sixty places. A house filled by workers, soldiers and ships is full, and a full house attacks:
## as long as the ships were not counted the Suits stayed at home for whole matches (docs/factions.md, "Balance").
func _ships_fill_the_house(t) -> void:
	const BotV2 = preload("res://ai/scripted_bot_v2.gd")
	for ships in [0, 2]:
		var m := sim(true)
		var h := Vector2(m.players[0].start_x, m.players[0].start_y)
		m.players[0].explored.fill(1)
		for b in [["barracks", 8, 0], ["factory", 8, 6], ["lab", 0, 8], ["depot", 12, 3], ["depot", 4, 12], ["depot", 12, 8], ["depot", 8, 12], ["depot", 14, 12]]:
			m.debug_spawn(0, b[0], h.x + b[1], h.y + b[2])
		for i in 24:
			m.debug_spawn(0, "worker", h.x + 5 + i % 6, h.y + 5 + i / 6)
		for i in 9:
			m.debug_spawn(0, "infantry", h.x + 14 + i % 6, h.y + 16 + i / 6)
		for i in ships:
			m.debug_spawn(0, "airship", h.x + 10 + 3 * i, h.y + 10)
		m.step()
		var o: Dictionary = m.observe(0)
		o.tick = 9000
		var bot = BotV2.new(0, {"level": "hard"}, "suits")
		bot.decide(o, {"tick": 9000})
		t.check(o.resources.pop == 46 + 5 * ships, "%d ships: %d places are taken" % [ships, o.resources.pop])
		t.eq(bot._attack_active, ships == 2, "9 Enforcers %s" % ("and 2 Dividends fill the house and go" if ships == 2 else "alone wait for more"))


## The house is nearly full and brass lies about: hard Suits then choose soldiers by what a place is worth. Not without
## airships: Hackers against Suits is played as before.
func _a_full_house_buys_by_places(t) -> void:
	const BotV2 = preload("res://ai/scripted_bot_v2.gd")
	for c in [[true, 600, true], [true, 300, false], [false, 600, false]]:
		var o: Dictionary = sim(c[0]).observe(0)
		o.tick = 9000
		var bot = BotV2.new(0, {"level": "hard"}, "suits")
		bot.decide(o, {"tick": 9000})
		bot._pop = 56
		bot._pop_max = 60
		bot._brass = c[1]
		t.eq(bot._crowded(), c[2], "56 of 60 places, %d brass, %s airships" % [c[1], "with" if c[0] else "without"])


## Fourteen soldiers make a first wave and three go for a mast, numbers tuned on Hackers, whose soldiers take 1.3 places each.
## Of fourteen Enforcers two go for a mast and one looks at the enemy: the eleven left take 22 places, as much as sixteen of
## those, so they go. Without airships Hackers against Suits is played as before, by heads.
func _a_wave_counts_places(t) -> void:
	const BotV2 = preload("res://ai/scripted_bot_v2.gd")
	for air in [true, false]:
		var m := sim(air)
		var h := Vector2(m.players[0].start_x, m.players[0].start_y)
		m.players[0].explored.fill(1)
		for i in 14:
			m.debug_spawn(0, "infantry", h.x + 14 + i % 6, h.y + 16 + i / 6)
		m.step()
		var o: Dictionary = m.observe(0)
		o.tick = 6000
		var bot = BotV2.new(0, {"level": "hard"}, "suits")
		bot.decide(o, {"tick": 6000})
		t.eq([bot._mast_ids.size(), bot._attack_active], [2 if air else 3, air], "14 Enforcers %s" % ("are a wave where places count" if air else "wait for more without airships"))
