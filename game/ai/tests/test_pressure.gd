extends RefCounted
## Overpressure (docs/pressure.md): tools, rules text, state text and the bots of a match that has it, and nothing of it without.

const Tools = preload("res://ai/tools.gd")
const Prompt = preload("res://ai/prompt.gd")
const Rules = preload("res://ai/game_rules.gd")
const Bot = preload("res://ai/scripted_bot.gd")
const SimScript = preload("res://sim/sim.gd")


func sim(on: bool) -> SimScript:
	var cfg := {"ruleset": "v2", "seed": 3, "map": "canal_cross", "players": [{"faction": "suits"}, {"faction": "hackers"}]}
	if on:
		cfg["pressure"] = true
	return SimScript.new(cfg)


func run(t) -> bool:
	var x := ["pressure"]
	t.eq(FileAccess.get_file_as_string(Tools.tools_path("v2", false, false, x)), Tools.tools_json("v2", false, false, x), "the exported tools are what the table says")
	t.check(not JSON.stringify(Tools.table("v2")).contains("valve"), "plain v2 tools do not mention it")
	var open := {"tool": "use_ability", "unit": 5, "ability": "open_valve"}
	t.eq(Tools.validate(open, 64, 64, "v2").ok, false, "refused in a match without it")
	t.eq(Tools.validate(open, 64, 64, "v2", false, false, x).ok, true, "accepted with it")
	t.eq(Tools.validate({"tool": "use_ability", "unit": 5, "ability": "vent", "target": 9}, 64, 64, "v2", false, true, x).ok, true, "vent too, with seats as well")

	var on := sim(true)
	var shop := on.debug_spawn(0, "factory", 30, 30)
	var tank := on.debug_spawn(0, "tank", 36.5, 30.5)
	var foe := on.debug_spawn(1, "tank", 38.5, 30.5)
	on.debug_ent(shop).press = 820
	on.debug_ent(shop).valve = true
	on.debug_ent(tank).still_until = 120
	on.debug_ent(foe).press = 710
	on._update_fog()
	var o: Dictionary = on.observe(0)
	t.check(Rules.pressure_of(o) and not Rules.pressure_of(sim(false).observe(0)), "the observation says whether there is overpressure")
	t.eq(Rules.extras_of(o), x, "and so the prompt and the tools know")
	var sys: String = Prompt.system_prompt_rules(true, false, 6, true, "v2", false, {}, false, [], x)
	var off: String = Prompt.system_prompt_rules(true, false, 6, true, "v2")
	t.check(sys.contains("OVERPRESSURE") and sys.contains("From 70% an open one may burst any second"), "the rules tell when it bursts")
	t.check(not off.contains("valve") and not off.contains("OVERPRESSURE"), "without it the prompt does not mention it")
	t.check(sys.length() - off.length() < 1100, "the section stays short (%d characters)" % (sys.length() - off.length()))
	t.check(sys.length() / 4 <= 3000, "the prompt stays within its 3,000 tokens (%d)" % (sys.length() / 4))
	var user: String = Prompt.user_message_rules(o, {}, [], "suits")
	t.check(user.contains("factory %d" % shop) and user.contains("pressure 82% open"), "the state tells the pressure of an own shop")
	t.check(user.contains("pressure: %d burst, still 120 ticks" % tank), "an own tank that stands still")
	t.check(user.contains("pressure: %d 71%%" % foe), "and that an enemy's tank is hot")
	var plain := sim(false)
	t.check(not Prompt.user_message_rules(plain.observe(0), {}, [], "suits").contains("ressure"), "without it the state does not mention it")

	# the bots: a hot shop is shut and vented, a cold one at work is opened, a bot that is told not to touches nothing
	on.debug_spawn(0, "worker", 33.5, 32.5)
	var bot := Bot.new(0, {"level": "normal"})
	var cmds: Array = bot.decide(on.observe(0), {"tick": 0}).commands
	t.check(cmds.any(func(c): return c.get("ability", "") == "close_valve" and int(c.unit) == shop), "the bot shuts a valve at 82%")
	t.check(cmds.any(func(c): return c.get("ability", "") == "vent" and int(c.target) == shop) == false, "with an enemy tank beside it nobody is sent to vent")
	on.debug_ent(foe).x = 60500
	on.debug_ent(foe).ox = 60500
	on._update_fog()
	cmds = Bot.new(0, {"level": "normal"}).decide(on.observe(0), {"tick": 0}).commands
	t.check(cmds.any(func(c): return c.get("ability", "") == "vent" and int(c.target) == shop), "without one a worker lets the steam off")
	on.debug_ent(shop).press = 0
	on.debug_ent(shop).valve = false
	on.players[0].brass = 2000
	on.submit(0, {"tool": "train", "building": shop, "unit": "tank"})
	on.step()
	cmds = Bot.new(0, {"level": "normal"}).decide(on.observe(0), {"tick": 1}).commands
	t.check(cmds.any(func(c): return c.get("ability", "") == "open_valve" and int(c.unit) == shop), "a cold shop at work is opened")
	cmds = Bot.new(0, {"level": "normal", "tune": {"valve": 0}}).decide(on.observe(0), {"tick": 1}).commands
	t.check(not cmds.any(func(c): return str(c.get("ability", "")).contains("valve")), "a bot tuned not to use it does not")
	return true
