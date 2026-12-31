extends SceneTree
## Play the first match through the menu and the viewport. --out=/absolute/folder saves each beat.
## godot --path game -s res://ui/dev/shift_check.gd -- --look=first [--invite] [--loss]
## --ferry plays Tuesday. --island builds the tank, --clumsy misses targets and abandons a site.
## --continue uses Monday's result to start Tuesday, including after a loss.
## Use the ordinary match clock in bounded increments between moves. No player settings are written.

class Hand extends "res://ui/dev/ui_selftest.gd":
	func _ready() -> void:
		pass

	# Keep the desktop pointer where the user left it.
	func _move(pos: Vector2, btn_mask := 0) -> void:
		var e := InputEventMouseMotion.new()
		e.position = pos
		e.global_position = pos
		e.button_mask = btn_mask
		get_viewport().push_input(e, true)

var hand := Hand.new()
var game: GameScreen
var out := ""
var checks := 0
var errors: Array = []
var chosen := {}
var answers := 0
var orders: Array = []

func _initialize() -> void:
	_run.call_deferred()

func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		errors.append(what)
		printerr("FAIL ", what)

func button(parent: Node, label: String) -> Button:
	for node: Button in parent.find_children("*", "Button", true, false):
		if node.text == label and node.is_visible_in_tree():
			return node
	return null

func press(parent: Node, label: String) -> void:
	var b := button(parent, label)
	check(b != null, "visible button " + label)
	if b:
		var rect := b.get_global_rect()
		check(root.get_visible_rect().encloses(rect), "button fits " + label)
		await hand._click(rect.get_center())

func shot(label: String) -> void:
	if game and game.shift and not game._ended:
		game.shift.refresh()
		print(label, " ", game.sim.tick, " ", game.shift._do.text, " camera ", game.world.cam.focus_tile())
		check(step_id() == label.get_slice("-", 1), "reached " + label)
	await hand._frames(3)
	if out != "":
		await RenderingServer.frame_post_draw
		var path := out.path_join(label + ".webp")
		check(root.get_texture().get_image().save_webp(path, true, 0.88) == OK, "save " + label)

func step_id() -> String:
	return str(game.sim.scenario_result().shift.id)

func elapse(ticks: int) -> void:
	while ticks > 0 and not game._ended:
		var dt := mini(100, ticks)
		await game.driver._process(float(dt) / Sim.TICKS_PER_SEC)
		game.driver.alpha = 1.0  # draw this tick, with no previous-frame interpolation across a large jump
		ticks -= dt
		await hand._frames(2)
	game.shift.refresh()

func advance(id: String) -> void:
	for i in 50:
		if game._ended or step_id() != id:
			break
		await elapse(60)
	check(step_id() != id, "left " + id)
	print("after ", id, " -> ", step_id(), " tick ", game.sim.tick)

func point(kind: String) -> Vector2:
	for v: EntityVisual in game.world.visuals.values():
		if v.kind == kind or (v.owner_id == 0 and v.type == kind):
			var p := hand._sp(v.id) - Vector2(0, 6)
			if Rect2(20, 85, 1560, 555).has_point(p) and game.world.entity_at_screen(p) == v.id:
				return p
	check(false, kind + " in reach")
	return Vector2.ZERO

func box(kind: String) -> void:
	var ids := hand._own(kind)
	check(not ids.is_empty(), "have " + kind)
	if ids.is_empty():
		return
	var r := Rect2(hand._sp(ids[0]), Vector2.ZERO)
	for id in ids:
		r = r.expand(hand._sp(id))
	r = r.grow(24)
	hand._move(r.position)
	hand._mouse(MOUSE_BUTTON_LEFT, r.position, true)
	hand._move(r.end, MOUSE_BUTTON_MASK_LEFT)
	hand._mouse(MOUSE_BUTTON_LEFT, r.end, false)
	await hand._frames(2)
	check(ids.all(func(id): return id in game.selection), "box " + kind)

func build_shop() -> void:
	await hand._click(point("worker"))
	await hand._key(KEY_B)
	check(game.mode == "build", "B enters placement")
	await hand._click(game.world.cam.tile_to_screen(Vector2(14.5, 21.5)))
	await elapse(80)
	check(not hand._own("barracks").is_empty(), "shop started")

func hire(n: int) -> void:
	await hand._click(point("barracks"))
	for i in n:
		for j in 12:
			if game._brass() >= GameData.cost("infantry", "hackers"):
				break
			await elapse(40)
		await hand._key(KEY_Q)
		await elapse(10)

func check_words() -> void:
	var spec: Dictionary = game.config.scenario
	var extra: Array = spec.hints.build + spec.hints.hire if spec.has("hints") else []
	for s: Dictionary in spec.steps + [{"now": extra}]:
		var lines := [s.get("title", ""), s.get("say", ""), s.get("say_hq", ""), s.get("say_stall", ""), s.get("help", "")]
		for n in s.now:
			lines.append(n.text)
			if n.has("later"):
				lines.append(n.later)
		for line in lines:
			if "{key:valve}" in line and not game.config.get("pressure", false):
				continue
			var text := game.shift.fill(line, s, {})
			check(not "{" in text and not "?" in text, "words " + text)

func play() -> void:
	await shot("01-dig")
	await elapse(300)
	await box("worker")
	await hand._click(point("resource"), MOUSE_BUTTON_RIGHT)
	await elapse(80)
	check(game.shift.holds("digging", {}), "workers digging")
	await advance("dig")
	await shot("02-hands")
	await elapse(220)
	await hand._click(point("hq"))
	await hand._key(KEY_Q)
	await elapse(60)
	check(game.shift.holds("training worker", {}), "worker queued")
	await advance("hands")
	await elapse(420)
	await build_shop()
	await shot("03-shop")
	await advance("shop")
	await elapse(200)
	await hire(4)
	await elapse(200)
	await shot("04-crew")
	await advance("crew")
	await elapse(280)
	await box("infantry")
	var ring: Dictionary = game.config.scenario.zones.street
	var street := Vector2(ring.x, ring.y)
	var mini := game.hud.minimap
	var direct := OS.get_cmdline_user_args().has("--invite")
	var target := mini.global_position + mini._to_mini(street)
	if direct:
		await shot("05-street")
		await hand._click(target, MOUSE_BUTTON_RIGHT)
		await hand._click(target)
	else:
		await hand._click(target)
		await hand._key(KEY_A)
		check(game.mode == "attack_move", "aiming")
		await shot("05-street")
		await hand._click(game.world.cam.tile_to_screen(street))
	await advance("street")
	await elapse(65)
	await shot("06-hold")
	await advance("hold")
	await hand._key(KEY_HOME)
	await elapse(240)
	await shot("07-brace")
	if game.config.get("pressure", false):
		await hand._click(point("barracks"))
		game.shift.refresh()
		var key := OS.find_keycode_from_string(ShiftPanel.key_of("valve", "hackers"))
		check(OS.get_keycode_string(key) in game.shift._do.text, "valve key shown")
		await hand._key(key)
		await elapse(20)
		check(game.shift.holds("open", {}), "open the valve")
		await hire(3)
		await hand._key(key)
		await elapse(20)
		check(not game.shift.holds("open", {}), "shut the valve")
	else:
		await hire(3)
	await advance("brace")
	await shot("08-boiler")
	await advance("boiler")
	await elapse(260)
	if hand._own("barracks").is_empty():
		await build_shop()
	await shot("09-mend")
	await elapse(500)
	if step_id() == "mend":
		await hire(maxi(0, 5 - hand._own("infantry").size()))
	await advance("mend")
	await elapse(215)
	await shot("10-dawn")
	await advance("dawn")
	var result: Dictionary = game.sim.scenario_result()
	check(result.result == "win" and result.shift.index == 10, "morning")
	check(result.shift.ran_out == 0 and result.shift.helped == 0, "no missed step or emergency help")
	check(result.shift.burst == "barracks", "shop failed")
	check(orders.has("move" if direct else "attack_move") and orders.has("build") and orders.has("gather") and orders.has("train"), "accepted orders")
	var replay := preload("res://runner/replay_io.gd").verify(game.driver.runner.replay_path)
	print("replay ", replay)
	check(replay.ok and replay.first_divergence == -1 and replay.rejected_on_replay == 0, "all replay checkpoints")

func ferry_build(zone: String, depot := false) -> void:
	await hand._key(KEY_HOME)
	await hand._click(point("worker"))
	if step_id() == "outage":
		await shot("06b-outage")
	await hand._key(KEY_E if depot else KEY_N)
	check(game.mode == "build" and game.build_type == ("depot" if depot else "lamp"), "place the supply at " + zone)
	var z: Dictionary = game.config.scenario.zones[zone]
	await hand._click(game.world.cam.tile_to_screen(Vector2(z.x, z.y)))
	await elapse(20)
	check(game.mode == "", "accepted placement " + zone)

func play_ferry(island: bool) -> void:
	var clumsy := OS.get_cmdline_user_args().has("--clumsy")
	var mini := game.hud.minimap
	var quay: Dictionary = game.config.scenario.zones.quay
	var target := mini.global_position + mini._to_mini(Vector2(quay.x, quay.y))
	check(game.factions[0] == "lamplighters" and game.sim.lamplighters, "Lamplighters on duty")
	var plain := preload("res://sim/scenario.gd").load_spec(ShiftPanel.FERRY)
	var with_crate := ShiftPanel.config(ShiftPanel.FERRY, true)
	check(with_crate.scenario.sides[0].brass == plain.spec.sides[0].brass + GameData.cost("lamp", "lamplighters"), "credit in saved starting state")
	check(with_crate.scenario.steps[0].say == plain.spec.crate, "the porter acknowledges the crate")
	check(game.shift._mine("lamp").any(func(v): return not v.data.lit), "far end starts dark")
	await shot("01-wages")
	if clumsy:
		await hand._click(point("hq"))
		await elapse(540)
		await hand._click(game.world.cam.tile_to_screen(Vector2(14, 16)))
		await elapse(460)
		check(game.shift.holds("digging", {}), "the day crew covered the missed miners")
	else:
		await elapse(340)
		await box("worker")
		await hand._click(point("resource"), MOUSE_BUTTON_RIGHT)
	await advance("wages")
	await elapse(280)
	await hand._click(point("worker"))
	await shot("02-link")
	if clumsy:
		await hand._key(KEY_N)
		await hand._click(game.world.cam.tile_to_screen(game.start_of(0)))
		check(game.mode == "build", "occupied ground keeps the post in hand")
		await hand._key(KEY_ESCAPE)
		await elapse(140)
	await ferry_build("joint")
	if clumsy:
		await hand._key(KEY_S)
		await elapse(340)
		check(game.shift.holds("left lamp", {}), "abandoned post gets a repair cue")
		var site := game.shift._site("lamp")
		if site:
			await hand._click(point("worker"))
			await hand._click(hand._sp(site.id), MOUSE_BUTTON_RIGHT)
			await elapse(40)
			check(not game.shift.holds("left lamp", {}), "work resumed on the same post")
	await advance("link")
	check(game.shift._mine("lamp").all(func(v): return v.data.lit), "joined the line")
	await elapse(180)
	await hire(4)
	await elapse(150)
	await shot("03-watch")
	await advance("watch")
	await elapse(240)
	await box("infantry")
	await shot("04-quay")
	if clumsy:
		await hand._click(target - mini._to_mini(Vector2(6, 0)), MOUSE_BUTTON_RIGHT)
		await elapse(360)
		check(step_id() == "quay", "a move short of the quay does not count")
	await hand._click(target, MOUSE_BUTTON_RIGHT)
	await hand._click(target)
	await advance("quay")
	await elapse(130)
	await shot("05-crossing")
	await advance("crossing")
	await elapse(90)
	check(game.sim.scenario_result().shift.have == 0, "first cut darkens the landing")
	await shot("06-outage")
	await elapse(290)
	await ferry_build("joint", island)
	await advance("outage")
	await elapse(150)
	await shot("07-warning")
	check(game.shift.holds("island", {}) == island, "which supply now feeds the quay")
	await hire(3)
	await advance("warning")
	await elapse(90)
	check((game.sim.scenario_result().shift.have > 0) == island, "independent supply survives second cut")
	await shot("08-isolate")
	if not island:
		await elapse(220)
		await ferry_build("yard")
	await advance("isolate")
	await hand._click(target)
	await elapse(135)
	await shot("09-morning")
	await advance("morning")
	var result: Dictionary = game.sim.scenario_result()
	check(result.result == "win" and result.shift.index == 9, "last ferry")
	check(result.shift.ran_out == 0 and result.shift.helped == (1 if clumsy else 0), "only the intended help")
	check(orders.has("move") and orders.has("build") and (clumsy or orders.has("gather")) and orders.has("train"), "crew orders")
	var replay := preload("res://runner/replay_io.gd").verify(game.driver.runner.replay_path)
	print("replay ", replay)
	check(replay.ok and replay.first_divergence == -1 and replay.rejected_on_replay == 0, "ferry replay")

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var ferry := args.has("--ferry")
	for a in args:
		if a.begins_with("--out="):
			out = a.trim_prefix("--out=")
			DirAccess.make_dir_recursive_absolute(out)
	AudioManager.install(root)
	Settings.apply()
	root.add_child(hand)
	var menu := MainMenu.new()
	menu.offer_shift = true
	menu.shift_answered.connect(func(): answers += 1)
	menu.start.connect(func(c): chosen = c)
	root.add_child(menu)
	await shot("00-menu")
	for item in menu._entries():
		var b := button(menu, item[0])
		check(b != null and root.get_visible_rect().encloses(b.get_global_rect()), "fits " + item[0])
	if ferry:
		await press(menu, "Night shifts")
		await shot("00-nights")
		check(button(menu, "First Shift") != null, "Monday available")
		await press(menu, "Last Ferry")
	elif args.has("--invite"):
		await press(menu, "Take the shift")
	else:
		await press(menu, "Not now")
		menu._build_main()
		await hand._frames(4)
		check(button(menu, "Take the shift") == null, "invitation dismissed")
		await press(menu, "Night shifts")
		check(button(menu, "Last Ferry") != null, "second night available")
		await press(menu, "First Shift")
	var spec_name: Variant = chosen.get("scenario")
	var selected: bool = spec_name == ShiftPanel.FIRST if not ferry else (spec_name is Dictionary and spec_name.name == "last_ferry") or (spec_name is String and spec_name == ShiftPanel.FERRY)
	check(answers == 1 and selected, "one answer and shift selected")
	menu.queue_free()
	await hand._frames(2)
	if not chosen.is_empty():
		chosen.seed = 7
		if args.has("--loss"):
			var spec: Dictionary = preload("res://sim/scenario.gd").load_spec(chosen.scenario).spec
			spec.sides[0].units = []  # the last Enforcer has a clear shot at the Den
			spec.sides[0].buildings[0].hp = 1
			spec.sides[1].units = [{"type": "infantry", "x": 8.5, "y": 12.5}]
			chosen.scenario = spec
		game = GameScreen.new()
		root.add_child(game)
		hand.g = game
		game.start(chosen)
		game.driver.set_process(false)
		game.driver.human_result.connect(func(cmd, r):
			if r.ok:
				orders.append(cmd.tool))
		await hand._frames(15)
		check(game.shift != null and not game.hud.thinking_visible(), "single guide")
		check(game.world.cam.focus_tile().distance_to(game.start_of(0)) < 4.0, "opens over Den")
		check_words()
		await hand._key(KEY_ESCAPE)
		check(game.hud._menu.visible, "escape opens menu")
		await press(game.hud, "Resume")
		check(not game.hud._menu.visible, "resumed")
		if args.has("--loss"):
			await elapse(100)
			check(game.sim.scenario_result().result == "lose", "lost Den")
		elif ferry:
			await play_ferry(args.has("--island"))
		else:
			await play()
		await create_timer(Hud.END_WAIT + 1.6).timeout
		await shot("lost" if args.has("--loss") else ("10-daylight" if ferry else "11-morning"))
		check(game.hud._end_panel.visible, "end page")
		check((button(game.hud, "Last Ferry") != null) == (not ferry), "tomorrow is offered after Monday")
		chosen = {}
		game.rematch_requested.connect(func(c): chosen = c)
		if args.has("--continue") and not ferry:
			await press(game.hud, "Last Ferry")
			var next := preload("res://sim/scenario.gd").load_spec(chosen.scenario)
			check(next.error == "" and next.spec.name == "last_ferry", "continued to Tuesday")
			var base := preload("res://sim/scenario.gd").load_spec(ShiftPanel.FERRY)
			var credit := GameData.cost("lamp", "lamplighters") if game.hud.shift_crate else 0
			check(next.spec.sides[0].brass == base.spec.sides[0].brass + credit, "one lamp from a surviving shop")
		elif args.has("--loss"):
			await press(game.hud, "Once more")
			check(chosen.has("scenario"), "retry")
		else:
			await press(game.hud, "A real match")
			check(not chosen.has("scenario") and chosen.get("ruleset") == "v2" and chosen.players[1].controller.level == "easy", "full match")
		game.queue_free()
		await hand._frames(3)
	print("SHIFT_CHECK ", "PASS" if errors.is_empty() else "FAIL", " ", checks, " checks ", errors, " ", root.size, " foundry=", Look.on("foundry"))
	quit(0 if errors.is_empty() else 1)
