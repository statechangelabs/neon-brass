extends RefCounted
## The Warlord (docs/warlord.md): which bot plays under which rules, that every side fights with it early, in a mix and at
## several places, and that the Depth bot beside it is the one it was.

const Factory = preload("res://ai/controller_factory.gd")
const War = preload("res://ai/scripted_bot_war.gd")
const BotV2 = preload("res://ai/scripted_bot_v2.gd")
const WarStart = preload("res://runner/war_start.gd")
const SimScript = preload("res://sim/sim.gd")


func run(t) -> bool:
	t.eq(Factory.parse_shorthand("scripted:warlord"), {"type": "scripted", "level": "warlord"}, "scripted:warlord on the command line")
	var c = Factory.create({"type": "scripted", "level": "warlord"}, 0)
	t.eq([c.describe(), Factory.create({"type": "scripted", "level": "hard"}, 0).describe()], ["scripted:warlord", "scripted:hard"], "each says who it is")
	var rush = SimScript.new({"seed": 1, "players": [{"faction": "hackers"}, {"faction": "suits"}]})
	c.decide(rush.observe(0), {"tick": 0})
	t.check(c._v2 == null and c.level == "hard", "under Rush it plays as the hard bot does")
	t.eq(BotV2.new(0, {"level": "hard"}, "suits").P.get("max_factory"), 1, "the Depth bot keeps its own numbers")
	t.eq([War.new(0, {"tune": {"workers": 9}}, "suits").P.workers, War.new(0, {}, "suits").P.workers], [9, War.WAR.workers], "a setting asked for goes before its own")
	t.eq(WarStart.apply({"rules": {"start_brass": 7}}).rules.start_brass, 7, "the start at war leaves a rule that is asked for")
	t.eq(WarStart.apply({}).rules.pop_max, WarStart.RULES.pop_max, "and sets the rest")

	var four := SimScript.new({"ruleset": "v2", "seed": 1, "players": [{"faction": "hackers"}, {"faction": "suits"}, {"faction": "breakers"}, {"faction": "hackers"}]})
	var waits := range(4).map(func(p):
		var b = Factory.create({"type": "scripted", "level": "warlord"}, p)
		return range(2).map(func(_k): return int(b.decide(four.observe(p), {"tick": 0}).commands[-1].ticks)))
	t.eq(waits, [[20, 20], [25, 20], [30, 20], [35, 20]], "four of them take turns and do not think in the same moment")

	for pair in [["breakers", "suits"], ["suits", "hackers"]]:
		_fight(t, pair)
	return true


## Not quite three minutes of war: heavy units and airships are there, groups have goals apart from each other, and hardly an
## order is refused.
func _fight(t, pair: Array) -> void:
	var s := SimScript.new(WarStart.apply({"ruleset": "v2", "airships": true, "seed": 6, "map": "canal_cross", "players": [{"faction": pair[0]}, {"faction": pair[1]}]}))
	var bots := [Factory.create({"type": "scripted", "level": "warlord"}, 0), Factory.create({"type": "scripted", "level": "warlord"}, 1)]
	var results := [[], []]
	var refused := [{}, {}]
	var orders := [0, 0]
	var made := [{}, {}]
	var apart := [false, false]
	for i in 3400:          # the Suits' ship, the largest thing a factory builds, is up at about 2:20
		for p in 2:
			if (i + 10 * p) % 20 == 0:
				var d: Dictionary = bots[p].decide(s.observe(p), {"tick": s.tick, "last_results": results[p]})
				results[p] = []
				for c in d.commands:
					if c.tool in ["wait", "note"]:
						continue
					var r: Dictionary = s.submit(p, c)
					orders[p] += 1
					results[p].append({"cmd": c, "result": r})
					if not r.ok and r.error != "pop_cap":
						refused[p][str([i, c.tool, r.get("detail", "")])] = true
				var g: Array = bots[p]._v2._fronts
				for a in g:
					for b in g:
						apart[p] = apart[p] or (a.what != "" and b.what != "" and Vector2(a.goal).distance_to(b.goal) >= War.APART)
		s.step()
		for e in s.events_since(s.tick - 1):
			if e.type == "train_done" and e.unit_type != "worker":
				made[int(e.owner)][String(e.unit_type)] = int(made[int(e.owner)].get(String(e.unit_type), 0)) + 1
	for p in 2:
		var kinds: Dictionary = made[p]
		var name: String = pair[p]
		t.check(int(kinds.get("tank", 0)) + int(kinds.get("siege", 0)) >= 1 and kinds.size() >= 4, "%s fight with a mix after two minutes: %s" % [name, kinds])
		t.check(apart[p], "%s go for two places at once" % name)
		t.check(refused[p].size() <= 4, "%s: hardly an order of %d is refused: %s" % [name, orders[p], refused[p].keys()])
		if name in ["hackers", "suits"]:
			t.check(int(kinds.get("airship", 0)) >= 1, "%s have an airship up" % name)
