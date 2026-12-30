extends RefCounted
## The optional build values, seat-facing rules and two scripted tactics use only the same observation.
const Tools = preload("res://ai/tools.gd")
const Rules = preload("res://ai/game_rules.gd")
const Prompt = preload("res://ai/prompt.gd")
const Bot = preload("res://ai/scripted_bot_v2.gd")
const Repair = preload("res://ai/repair.gd")
const D = preload("res://sim/decoys.gd")
const Controller = preload("res://ai/llm_controller.gd")


func run(t) -> bool:
	var cfg := {"ruleset":"v2","map":"district_two","seed":7,"rules":{"start_brass":3000},"players":[{"faction":"hackers"},{"faction":"suits"}]}
	var plain := Sim.new(cfg.duplicate(true))
	cfg.false_reports = true
	var sim := Sim.new(cfg)
	var old := plain.observe(0)
	var obs := sim.observe(0)
	var extras := Rules.extras_of(obs)
	t.eq(Rules.extras_of(old), [], "feature off")
	t.eq(extras, ["false_reports"], "feature on")
	t.eq(FileAccess.get_file_as_string(Tools.tools_path("v2", false, false, extras)), Tools.tools_json("v2",false,false,extras), "exported schema")
	var text := Prompt.system_prompt("hackers",true,false,"v2",{},false,[],extras)
	t.check(text.contains("decoy_factory") and text.contains("3 tiles"), "inspection rule and ids")
	t.check(not Prompt.system_prompt("hackers",true,false,"v2").contains("decoy"), "plain Depth prompt")
	var worker: int = obs.own.units[0].id
	for bt in D.TYPES:
		var cmd := {"tool":"build", "unit":worker, "building":bt, "x":28, "y":43}
		t.check(Tools.validate(cmd,72,72,"v2",false,false,extras).ok, "conditional build " + bt)
		t.check(not Tools.validate(cmd,72,72,"v2").ok, "absent in default schema " + bt)
		t.eq(Rules.cost(bt,"hackers","v2"), D.COST[bt], "price matches")
		var repaired := Repair.repair({"name":"build", "arguments":{"unit":worker,"building":bt,"x":28,"y":43}},obs)
		t.eq([repaired.call.arguments.x, repaired.call.arguments.y], [28,43], "a bluff stays where ordered")
	_build_and_vent(t, obs)
	var bot := Bot.new(0, {"level":"hard"}, "hackers")
	sim.masts[0].owner = 0
	var guard := sim.debug_spawn(0,"infantry",28.5,44.5)
	sim.debug_spawn(0,"worker",29.5,45.5)
	obs = sim.observe(0)
	bot._begin(obs,{})
	bot._guarded_decoy()
	var orders := bot._cmds.filter(func(q): return q.c.get("building","") == D.TANK)
	t.check(orders.size() == 1, "one tank beside a guarded mast")
	if not orders.is_empty():
		var cmd: Dictionary = orders[0].c
		t.check(sim.submit(0,cmd).ok, "the chosen spot accepts the command")
		t.check(Vector2(cmd.x, cmd.y).distance_to(Vector2(27,44)) <= 4, "close to the guard")
	bot._guarded_decoy()
	t.eq(bot._cmds.filter(func(q): return q.c.get("building","") == D.TANK).size(),1,"pending build counted")
	bot._begin(obs,{})
	var group := [{"id":guard,"type":"infantry","x":28.5,"y":44.5},{"id":999,"type":"tank","x":28,"y":45}]
	obs.reports = [{"id":87,"owner":1,"type":"tank","x":38.0,"y":44.0,"last_seen_tick":0}]
	bot._inspect_ahead(group, Vector2(28,44), Vector2(48,44))
	t.check(group.size() == 1 and bot._cmds.size() == 1 and bot._cmds[0].c.tool == "move" and bot._cmds[0].c.units == [guard], "one rifle ahead of the group")
	return true


## A worker named in a later vent order must remain free when the same answer
## asks for two decoys without naming builders.
func _build_and_vent(t, source: Dictionary) -> void:
	var obs := source.duplicate(true)
	obs.pressure = true
	obs.own.units = [{"type": "worker", "ids": [3, 4, 5], "center": [8, 8]}]
	var calls := [
		{"name": "build", "arguments": {"building": "decoy_tank", "x": 33, "y": 34}},
		{"name": "build", "arguments": {"building": "decoy_factory", "x": 31, "y": 23}},
		{"name": "use_ability", "arguments": {"unit": 3, "ability": "vent", "target": 26}},
	]
	var answer := Controller.commands_from_reply("", "", calls, obs, {}, true, 12, "v2")
	var commands: Array = answer.batch.commands
	t.eq(answer.batch.rejected, [], "both decoys and vent are legal together")
	t.eq(commands.map(func(c): return c.get("unit")), [4, 5, 3], "vent keeps its worker")
	t.eq(commands.slice(0, 2).map(func(c): return [c.get("x"), c.get("y")]), [[33, 34], [31, 23]], "each decoy keeps its spot")
	t.check(not answer.ex.calls.is_empty() and not answer.ex.calls[0].arguments.has("unit"), "the recorded answer keeps the missing worker")
