extends SceneTree
## Calibrate a microscenario (docs/scenarios.md): play it through the real match runner over several seeds with the
## baselines and with the hand-written reference tactic, and print wins and mean score per policy.
##   godot --headless --path game -s res://ai/dev/scenario_calibrate.gd -- --scenario=focus_fire --seeds=30
##   ... -- --file=/abs/path/draft.json --pols=idle,naive,ref --every=40
## --pols: idle | naive (the scenario controller), scripted (the full-match bot, normal), ref (the tactic in
##   res://sim/selftest_scenarios.gd ref_policy, keyed by scenario name). --every=N: ticks between the reference
##   tactic's decisions (default 5; 20 = 1 s, 40 = 2 s, about an LLM's pace at real latency).
## A good drill: idle and naive rarely win, ref wins nearly always, also at --every=20.

const Scn := preload("res://sim/scenario.gd")
const Ref := preload("res://sim/selftest_scenarios.gd")
const Runner := preload("res://runner/match_runner.gd")


## Seat 0 playing the reference tactic, every `every` ticks.
class RefController extends "res://ai/controller.gd":
	var scenario := ""
	var every := 5
	var mem := {}

	func decide(obs: Dictionary, _ctx: Dictionary) -> Dictionary:
		var cmds: Array = Ref.ref_policy(scenario, obs, int(obs.get("tick", 0)), mem)
		cmds.append({"tool": "wait", "ticks": every})
		return make_decision(cmds, "", 0)


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var name := ""
	var file := ""
	var seeds := 10
	var every := 5
	var pols: Array = ["idle", "naive", "scripted", "ref"]
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--scenario="):
			name = a.substr(11)
		elif a.begins_with("--file="):
			file = a.substr(7)
		elif a.begins_with("--seeds="):
			seeds = int(a.substr(8))
		elif a.begins_with("--every="):
			every = maxi(1, int(a.substr(8)))
		elif a.begins_with("--pols="):
			pols = Array(a.substr(7).split(","))
	var ld := Scn.load_spec(file if file != "" else name)
	if ld.error != "" or (name == "" and file == ""):
		print("scenario_calibrate: ", ld.error if ld.error != "" else "give --scenario=<name> or --file=<path>")
		quit(1)
		return
	var spec: Dictionary = ld.spec
	var key: String = name if name != "" else String(spec.name)
	for pol in pols:
		var counts := {"win": 0, "lose": 0, "timeout": 0}
		var total := 0
		var per: PackedStringArray = []
		for sd in range(1, seeds + 1):
			var c0: Dictionary = {"type": "scenario", "policy": "idle" if pol == "ref" else pol}
			if pol == "scripted":
				c0 = {"type": "scripted", "level": "normal"}
			var cfg := Scn.match_config(spec, {"seed": sd, "time_mode": "fast", "trace_path": "", "replay_path": "",
				"players": [{"controller": c0}, {}]})
			var r = Runner.new()
			var err: String = r.setup(cfg)
			if err != "":
				print("scenario_calibrate: ", err)
				quit(1)
				return
			if pol == "ref":
				var rc := RefController.new(0, c0, String(spec.sides[0].get("faction", "hackers")))
				rc.scenario = key
				rc.every = every
				r.agents[0]["controller"] = rc
			var summ: Dictionary = await r.run_headless()
			var sr: Dictionary = summ.get("scenario", {})
			counts[String(sr.result)] += 1
			total += int(sr.score)
			per.append("%s%d" % [String(sr.result).substr(0, 1), int(sr.score)])
		var label: String = pol + ("@%d" % every if pol == "ref" else "")
		print("%-18s %-9s win %2d lose %2d timeout %2d  mean score %5.1f   %s" % [key, label, counts.win, counts.lose, counts.timeout,
			float(total) / seeds, " ".join(per)])
	quit(0)
