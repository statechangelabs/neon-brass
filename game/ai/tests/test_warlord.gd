extends RefCounted
## The Warlord (docs/warlord.md): which bot plays under which rules, that every side fights with it early, in a mix and at
## several places, and that the Depth bot beside it is the one it was.

const Factory = preload("res://ai/controller_factory.gd")
const War = preload("res://ai/scripted_bot_war.gd")
const BotV2 = preload("res://ai/scripted_bot_v2.gd")
const WarStart = preload("res://runner/war_start.gd")
const SimScript = preload("res://sim/sim.gd")
const Ctl = preload("res://ai/llm_controller.gd")
const Data = preload("res://ui/game_data.gd")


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

	_told(t)
	for pair in [["breakers", "suits"], ["suits", "hackers"]]:
		_fight(t, pair)
	return true


## Whoever plays at war is told its real numbers: a model in its prompt, a person on the screen. A usual match says nothing new.
func _told(t) -> void:
	var cfg := {"ruleset": "v2", "seed": 1, "map": "district_two", "players": [{"faction": "breakers"}, {"faction": "suits"}]}
	var usual := SimScript.new(cfg.duplicate(true))
	var war := SimScript.new(WarStart.apply(cfg.duplicate(true)))
	t.check(not usual.observe(0).has("rules"), "a usual match has no rules of its own to tell")
	t.eq(war.observe(1).rules, WarStart.RULES, "a match at war tells what it changed")
	var same := cfg.duplicate(true)
	same["rules"] = {"start_brass": usual.rules.start_brass, "mast": {"income": float(usual.rules.mast.income)}}
	t.check(not SimScript.new(same).observe(0).has("rules"), "a rule set to its usual number is no change")
	same["rules"] = {"start_brass": 750.0}
	t.eq(JSON.stringify(SimScript.new(same).observe(0).rules), '{"start_brass":750}', "a number from a JSON file comes back whole")

	var read := func(s, opts: Dictionary) -> String: return Ctl.lite_messages(s.observe(0), {"tick": 0}, "breakers", [], opts).system
	var before: String = read.call(usual, {})
	var after: String = read.call(war, {})
	var o: Dictionary = war.observe(0)
	var mast: Dictionary = war.rules.mast
	for line in ["Each side starts with %d brass, %d workers" % [o.resources.brass, o.own.units.size()], "per finished depot, at most %d." % o.resources.pop_max,
			"Only %d workers at a time can mine a node." % war.rules.node_miners, "after %d s it becomes theirs" % (mast.capture_ticks / 20),
			"pays its owner %d brass every %d s" % [mast.income, mast.income_ticks / 20], "at most %d. Workers deliver to the nearest crawler" % war.udata.crawler.breakers.max_count]:
		t.check(after.contains(line) and not before.contains(line), "a model at war reads: %s" % line)
	t.eq(after.split("\n").size(), before.split("\n").size(), "the same lines, with other numbers")

	Data.set_ruleset("v2")
	Data.set_own_rules(war.own_rules)
	t.eq([Data.pop_max(), int(Data.mast_rules().income), int(Data.mast_rules().capture_radius)], [100, 20, int(usual.rules.mast.capture_radius)], "the screen counts with the same numbers")
	t.check(Data.blurb("depot").contains("(max 100)") and Data.blurb("crawler").contains("at most %d." % war.udata.crawler.breakers.max_count), "and its texts name them")
	Data.set_own_rules({})
	t.check(Data.blurb("depot").contains("(max 60)") and Data.blurb("crawler").contains("at most 4."), "a usual match keeps its own")
	Data.set_ruleset("v1")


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
