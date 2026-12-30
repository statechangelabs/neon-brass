extends SceneTree
## A short replayable fixture. Two actual worker orders, and a scripted Suits sweep.
## Pass an empty output directory after --. Reuse its replay for the post-match record.
func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty() or not args[0].is_absolute_path():
		quit(2)
		return
	var out := str(args[0])
	DirAccess.make_dir_recursive_absolute(out)
	var runner := MatchRunner.new()
	var error := runner.setup({"ruleset":"v2", "false_reports":true,"seed":13,"map":"district_two",
		"match_id":"decoy-check","time_mode":"fixed","fixed_latency_ticks":1,"max_ticks":800,
		"trace_path":out.path_join("check.jsonl"),"replay_path":out.path_join("check.replay.json"),
		"players":[{"faction":"hackers","controller":{"type":"human"}},
			{"faction":"suits","controller":{"type":"scripted","level":"hard","tune":{"scout_at":20,"sweeps":true}}}]})
	if error != "":
		printerr(error)
		quit(1)
		return
	var workers: Array = runner.sim.observe(0).own.units
	for c in [{"tool":"build","unit":workers[0].id,"building":"decoy_tank","x":13,"y":10},
			{"tool":"build","unit":workers[1].id,"building":"decoy_factory","x":11,"y":12}]:
		var answer := runner.submit_human(0,c)
		if not answer.ok:
			printerr(answer)
			quit(1)
			return
	var result := await runner.run_headless()
	print(JSON.stringify(result))
	quit(int(result.ticks != 800))
