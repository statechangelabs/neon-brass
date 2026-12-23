extends SceneTree
## DEV: what the game screen shows of a Circuit match, as one JSON line (harness/tests/test_circuit.py). No window needed:
##   godot --headless --path game -s res://ui/dev/circuit_view_check.gd -- --config=<game_config.json> [--order=<text>]
## --order gives the coached seat a live order two seconds in, through the card, and ends the match five seconds later.

const U := preload("res://runner/rutil.gd")
const Cli := preload("res://runner/cli.gd")


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	load("res://ui/audio_manager.gd").install(root)
	var g: Node = load("res://ui/game_screen.gd").new()
	root.add_child(g)
	var opts := Cli.parse(OS.get_cmdline_user_args())
	g.start(U.read_json(str(opts.get("config", ""))))
	for i in 5:
		await process_frame
	var cards: Array = g.hud.thinking.cards.keys()
	cards.sort()
	var lbl: Variant = g.hud.thinking.cards[cards[-1]]._order_lbl
	print(JSON.stringify({"cards": cards, "seats": g.seats_shown(), "vision": g.vision, "follow": g.auto_cam, "coached": g.coached,
		"order": lbl.text if lbl != null else ""}))
	if opts.has("order"):
		while int(g.sim.tick) < 40:
			await process_frame
		g.hud.thinking.order.emit(int(g.coached[0]), str(opts.order))
		while int(g.sim.tick) < 140:
			await process_frame
		g.driver.end_match()
	quit()
