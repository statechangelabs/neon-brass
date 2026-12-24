extends RefCounted
## Maps made for the match (docs/generated-maps.md) on the AI side: a model is told the ground and not the map's name, the
## scripted bot knows no brass it has not seen and finds some, and nothing changes on the hand-made maps.

const Prompt = preload("res://ai/prompt.gd")
const Rules = preload("res://ai/game_rules.gd")
const BotV2 = preload("res://ai/scripted_bot_v2.gd")
const SimScript = preload("res://sim/sim.gd")

const STATE_BUDGET := 3000      # tokens (characters / 4) for the whole state text at the start of a match, on any size


static func sim(map: String, n: int = 2, teams: bool = false) -> SimScript:
	var pl := []
	for i in n:
		pl.append({"faction": "hackers" if i % 2 == 0 else "suits"})
		if teams:
			pl[i]["team"] = "ab"[i / 2]
	return SimScript.new({"ruleset": "v2", "seed": 765432, "map": map, "players": pl})


func run(t) -> bool:
	_state(t)
	await _bot(t)
	return true


func _state(t) -> void:
	var s := sim("new-medium-canals")
	var name: String = s.map_name
	var text := Prompt.state_text_v2(s.observe(0))
	t.check(not text.contains(name) and not text.contains("canals") and not text.contains("765432"), "the text has neither the map's name nor its seed")
	t.check(text.contains("Ground plan") and text.contains("~") and text.contains("H") and text.contains("E"), "it has the plan with water and both headquarters")
	t.check(text.contains("ways in:") and text.contains("On foot from your hq: the enemy hq"), "the gates and the way to the enemy")
	t.check(text.contains("nobody has looked at yet"), "and where to look for brass")
	for site in s._map_data.sites:
		if site.kind != "home":
			t.check(not text.contains("(%d,%d)" % [site.x, site.y]), "but not the %s at (%d,%d)" % [site.kind, site.x, site.y])
	for k in [["new-huge", 2, false], ["new-large", 4, true], ["new-medium", 3, false]]:
		var many := Prompt.state_text_v2(sim(k[0], k[1], k[2]).observe(0))
		t.check(many.length() / 4 < STATE_BUDGET, "%s: %d tokens" % [k[0], many.length() / 4])
		t.check(k[1] == 2 or many.contains("the hq of seat 1"), "every seat's way is named")
	var old := Prompt.state_text_v2(sim("district_two").observe(0))
	t.check(old.begins_with("Map district_two, 72x72 tiles.") and not old.contains("Ground plan"), "a hand-made map is told as before")


func _bot(t) -> void:
	var s := sim("new-medium-common")
	var bot := BotV2.new(0, {"type": "scripted", "level": "hard"}, "hackers")
	var ready := 0
	var sites: Array = s._map_data.sites
	while s.tick < 3600 and s.winner() == -1:
		if s.tick >= ready:
			var r: Dictionary = await bot.decide(s.observe(0), {"tick": s.tick, "player": 0})
			if s.tick == 0:
				t.eq(bot._map_sites.filter(func(q): return q.kind != "home"), [], "at the start the bot knows no brass but its own")
				t.check(not bot._terrain.is_empty(), "it does know the streets")
			for c in r.commands:
				if String(c.get("tool", "")) in ["wait", "note"]:
					continue
				s.submit(0, c)
			ready = s.tick + 20
		s.step()
	var found: Array = bot._map_sites.filter(func(q): return q.kind != "home")
	t.check(found.any(func(q): return q.kind == "natural"), "after three minutes it has found its natural: %s" % [found])
	for q in bot._map_sites:
		t.check(sites.any(func(w): return w.x == q.x and w.y == q.y), "what it knows is on the map")
	t.check(s.observe(0).own.buildings.any(func(b): return b.type == "depot"), "and stands there or is on its way")
