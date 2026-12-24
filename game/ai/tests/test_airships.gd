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
	for air in [false, true]:
		for seats in [false, true]:
			var path := Tools.tools_path("v2", false, seats, air)
			t.eq(FileAccess.get_file_as_string(path), Tools.tools_json("v2", false, seats, air), "%s is what the table says" % path)
	var train: Dictionary = Tools.spec_for("train", "v2", false, false, true)
	t.check(train.args.any(func(a): return a.name == "unit" and a["values"].has("airship")) and String(train.desc).contains("airship"), "train takes an airship")
	t.check(not JSON.stringify(plain).contains("airship") and not JSON.stringify(plain).contains("crash"), "plain v2 tools do not mention it")
	t.eq(Tools.validate({"tool": "train", "building": 5, "unit": "airship"}, 64, 64, "v2").ok, false, "refused in a match without airships")
	t.eq(Tools.validate({"tool": "train", "building": 5, "unit": "airship"}, 64, 64, "v2", false, false, true).ok, true, "accepted with them")
	t.eq(Tools.validate({"tool": "use_ability", "unit": 5, "ability": "crash"}, 64, 64, "v2", false, true, true).ok, true, "crash too, with seats as well")

	var on := sim(true)
	var ship := on.debug_spawn(0, "airship", 30.5, 30.5)
	var foe := on.debug_spawn(1, "airship", 33.5, 30.5)
	on.debug_ent(ship).hp = 100
	on._ignite(on.debug_ent(ship), 1)
	on._update_fog()
	var o: Dictionary = on.observe(0)
	t.check(Rules.airships_of(o) and not Rules.airships_of(sim(false).observe(0)), "the observation says whether there are airships")
	var sys: String = Prompt.system_prompt_rules(false, false, 6, true, "v2", false, {}, false, [], true)
	var off: String = Prompt.system_prompt_rules(false, false, 6, true, "v2")
	t.check(sys.contains("AIRSHIPS (unit airship, trained at the factory once you have a lab)") and sys.contains("Dividend") and sys.contains("Moonshiner"), "the rules describe both ships")
	t.check(sys.contains("At 50% of its hp it catches fire") and sys.contains("yours too"), "the fire and the crash are told in plain words")
	t.check(not off.contains("irship"), "without airships the prompt does not mention them")
	t.check(sys.length() - off.length() < 1700, "the section stays short (%d characters with its tools)" % (sys.length() - off.length()))
	var user: String = Prompt.user_message_rules(o, {}, [], "suits")
	t.check(user.contains("Your airship: 1 [ids %d]" % ship) and user.contains("on fire, falling soon: %d" % ship), "the state lists an own airship and that it burns")
	t.check(user.contains("1 airship [ids %d]" % foe), "and the enemy's")
	return true
