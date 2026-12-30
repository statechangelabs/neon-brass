extends SceneTree
## Run this file unchanged on both revisions. Compare the output files with cmp.
## godot --headless --path game -s res://sim/dev/report_bytes.gd -- /absolute/output [off]
const S = preload("res://sim/sim.gd")
const Prompt = preload("res://ai/prompt.gd")
const Tools = preload("res://ai/tools.gd")
const Bot = preload("res://ai/scripted_bot_v2.gd")

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		quit(2)
		return
	var f := FileAccess.open(args[0], FileAccess.WRITE)
	if f == null:
		quit(2)
		return
	var count := 0
	for kind in ["v1", "v2", "3", "2v2"]:
		var rs := "v1" if kind == "v1" else "v2"
		var pl := []
		for p in (4 if kind == "2v2" else 3 if kind == "3" else 2):
			var player := {"faction": "suits" if p%2 else "hackers"}
			if kind == "2v2":
				player.team = "ab"[p/2]
			pl.append(player)
		var cfg := {"seed": 7, "players": pl}
		if rs == "v2":
			cfg.ruleset = rs
		if args.has("off"):
			cfg.false_reports = false
		var sim := S.new(cfg)
		var bots := []
		for p in pl.size():
			bots.append(Bot.new(p, {"level":"hard"}, pl[p].faction))
		var h = sim._map_data.starts[0]
		var u := sim.debug_spawn(1, "tank", h.x+4, h.y+1)
		sim.debug_spawn(1, "barracks", h.x+4,h.y+3)
		for k in 41:
			if k == 10:
				sim.ents[u].x = int(sim._map_data.starts[1].x) * 1000
				sim.ents[u].y = int(sim._map_data.starts[1].y) * 1000
			if k % 5 == 0:
				for p in pl.size():
					var obs := sim.observe(p)
					var decision = (await bots[p].decide(obs, {"tick":sim.tick,"player":p})).commands if rs == "v2" else []
					var row := [kind, k, p, sim.state_hash(), sim.view(p), obs, sim.observe_full(p), Prompt.state_text(obs),
						Prompt.system_prompt(pl[p].faction,true,false,rs), Tools.tools_json(rs,false,pl.size()>2),Tools.tool_list_text(rs,false,pl.size()>2),decision]
					f.store_line(JSON.stringify(row,"",false))
					count += 1
			sim.step()
	f.close()
	print("BYTE-SAMPLES ", count)
	quit()
