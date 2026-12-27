extends SceneTree
## A click on the command card while the card changes: the numbers on it (seconds to the next Sweep, progress of a research)
## count on, and each time the card is built anew. Press, let it change, release: the order must have been given, once.
##   scripts/godot_offscreen.py --path game -s res://ui/dev/card_click_check.gd -- --look=foundry    (or --look=first)
var hud: Hud
var given := []

func _initialize() -> void:
	_run.call_deferred()

func _card(n: int) -> Array:
	var c := []
	for i in n:
		c.append({"id": "order%d" % i, "label": "Order %d\n200◆" % i, "hotkey": "", "enabled": true, "tooltip": ""})
	c.append({"id": "sweep", "label": "Sweep\n%d s" % (30 - given.size()), "hotkey": "", "enabled": false, "tooltip": ""})
	return c

func _mouse(at: Vector2, pressed: bool) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.position = at
	e.global_position = at
	e.pressed = pressed
	e.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
	root.push_input(e, true)

func _run() -> void:
	GameData.set_ruleset("v2")
	var sim := Sim.new({"ruleset": "v2", "seed": 7, "map": "district_two", "players": [{"faction": "suits"}, {"faction": "hackers"}]})
	var world := WorldView.new()
	root.add_child(world)
	world.setup(sim._map_data, ["suits", "hackers"], 0, false)
	world.cam.edge_scroll = false
	hud = Hud.new()
	root.add_child(hud)
	hud.build(world, false)
	hud.card_side = "suits"
	hud.action.connect(func(id, _arg): given.append(id))
	var bad := 0
	for n in [3, 8]:                                  # high buttons, low buttons
		for change in [false, true]:
			given.clear()
			hud.set_commands("COMMANDS", _card(n))
			for i in 4: await process_frame
			var b: Button = hud._cmd_grid.get_children().filter(func(x): return not x.is_queued_for_deletion())[1]
			var at := b.get_global_rect().get_center()
			var move := InputEventMouseMotion.new()
			move.position = at
			move.global_position = at
			root.push_input(move, true)
			await process_frame
			_mouse(at, true)
			await process_frame
			if change:
				hud.set_commands("COMMANDS", _card(n))
			for i in 2: await process_frame
			_mouse(at, false)
			for i in 2: await process_frame
			var ok := given == ["order1"]
			print("%d buttons, the card %s during the click: %s" % [n + 1, "changes" if change else "stays", "given once" if ok else "given %s" % [given]])
			bad += 0 if ok else 1
	print("card click check: %s" % ("pass" if bad == 0 else "%d of 4 fail" % bad))
	quit(0 if bad == 0 else 1)
