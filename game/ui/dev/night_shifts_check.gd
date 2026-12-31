extends SceneTree
## Walk the Wednesday-to-Friday entries through the rendered HUD and save a small proof set.
## python3 scripts/godot_offscreen.py --audio-driver Dummy --path game --resolution 1600x900 \
##   -s res://ui/dev/night_shifts_check.gd -- --out=/absolute/folder

class Hand extends "res://ui/dev/ui_selftest.gd":
	func _ready() -> void:
		pass

var hand := Hand.new()
var menu: MainMenu
var game: GameScreen
var output := ""
var checks := 0
var failures: Array = []
var started := {}


func _initialize() -> void:
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		failures.append(what)
		printerr("FAIL ", what)


func button(parent: Node, label: String) -> Button:
	for node: Button in parent.find_children("*", "Button", true, false):
		if node.text == label and node.is_visible_in_tree():
			return node
	return null


func shot(label: String) -> void:
	await hand._frames(4)
	if output != "":
		await RenderingServer.frame_post_draw
		var path := output.path_join(label + ".webp")
		check(root.get_texture().get_image().save_webp(path, true, 0.88) == OK, "save " + label)


func elapse(ticks: int) -> void:
	while ticks > 0 and game and not game._ended:
		var dt := mini(100, ticks)
		await game.driver._process(float(dt) / Sim.TICKS_PER_SEC)
		game.driver.alpha = 1.0
		ticks -= dt
		await hand._frames(2)
	if game and game.shift:
		game.shift.refresh()


func check_words() -> void:
	var spec: Dictionary = game.config.scenario
	for s: Dictionary in spec.steps:
		var lines: Array = [s.get("title", ""), s.get("say", ""), s.get("help", "")]
		for hint: Dictionary in s.get("now", []):
			lines.append(hint.get("text", ""))
			lines.append(hint.get("later", ""))
		for line: String in lines:
			var spoken := game.shift.fill(line, s, {})
			check("{" not in spoken and "?" not in spoken, "%s words resolve: %s" % [spec.name, spoken])


func play_night(path: String, id: String, weekday: String) -> void:
	started = {}
	var picker: Button = button(menu, id)
	check(picker != null, "%s entry exists on Night shifts" % id)
	if picker == null:
		return
	picker.pressed.emit()
	var chosen: Dictionary = started.get("config", {})
	var chosen_scenario: Variant = chosen.get("scenario", null)
	var chosen_name := str(chosen_scenario.get("name", "")) if chosen_scenario is Dictionary else \
		str(preload("res://sim/scenario.gd").load_spec(str(chosen_scenario)).spec.get("name", ""))
	check(chosen_name == path.get_file().get_basename(), "%s opens its scenario" % id)
	if chosen.is_empty():
		return
	chosen.seed = 641927
	menu.hide()    # main.gd clears the title screen before it installs a match
	game = GameScreen.new()
	root.add_child(game)
	game.start(chosen)
	game.driver.set_process(false)
	await hand._frames(15)
	check(game.shift != null and not game.hud.thinking_visible(), "%s uses the guided panel" % id)
	check(game.sim.scenario_error == "" and game.sim.scenario_result().shift.index == 0, "%s loads at its opening beat" % id)
	check_words()
	await shot(weekday + "-opening")
	var seen := {}
	while not game._ended and game.sim.tick < int(game.config.scenario.tick_limit):
		var beat: String = str(game.sim.scenario_result().shift.id)
		seen[beat] = true
		await elapse(100)
	var result: Dictionary = game.sim.scenario_result()
	check(game._ended and result.get("result", "") == "win", "%s reaches its result cleanly (%s)" % [id, result.get("result", "")])
	check(int(result.get("shift", {}).get("index", 0)) == game.config.scenario.steps.size(), "%s advances every beat" % id)
	check(seen.size() >= 2, "%s advances beyond the opening" % id)
	await create_timer(Hud.END_WAIT + 1.1).timeout
	check(game.hud._end_panel.visible, "%s shows the morning page" % id)
	check(game.hud.end_shift == ShiftPanel.title_for(ShiftPanel.next_id(str(game.config.scenario.name))), "%s offers the next night" % id)
	await shot(weekday + "-morning")
	if str(game.config.scenario.name) == "falling_due":
		var full_box := {}
		game.full_match_setup_requested.connect(func(faction: String): full_box["faction"] = faction)
		var full := button(game.hud, "A real match")
		check(full != null, "Friday offers the full match setup")
		if full:
			full.pressed.emit()
		var faction := str(full_box.get("faction", ""))
		check(faction == "suits", "the full match setup starts on the side just led")
		menu.show()
		menu.open_match_setup(faction)
		await hand._frames(12)
		var setups := menu.find_children("*", "MatchSetup", true, false)
		var setup := setups[0] as MatchSetup if not setups.is_empty() else null
		check(setup != null and not setup._slots.is_empty() and str(setup._slots[0].faction.get_selected_metadata()) == "suits",
			"the full setup shows the chosen faction and match options")
		menu._build_main()
		menu.hide()
	else:
		var next_box := {}
		game.rematch_requested.connect(func(cfg: Dictionary): next_box["config"] = cfg)
		var next_button := button(game.hud, game.hud.end_shift)
		check(next_button != null, "%s offers its next shift" % id)
		if next_button:
			next_button.pressed.emit()
		var next_cfg: Dictionary = next_box.get("config", {})
		var next_spec_value: Variant = next_cfg.get("scenario", null)
		var next_spec_result: Dictionary = preload("res://sim/scenario.gd").load_spec(next_spec_value)
		var expected_next := ShiftPanel.next_id(str(game.config.scenario.name))
		check(next_spec_result.get("error", "") == "" and str(next_spec_result.spec.get("name", "")) == expected_next,
			"%s continues to %s" % [id, expected_next])
		if next_spec_result.get("error", "") == "":
			var base_next: Dictionary = preload("res://sim/scenario.gd").load_spec(ShiftPanel.path_for(expected_next)).spec
			var extra := 2 if (expected_next == "moving_day" and bool(game.hud.shift_favor.get("crew", false))) or \
				(expected_next == "falling_due" and bool(game.hud.shift_favor.get("outriders", false))) else 0
			check(next_spec_result.spec.sides[0].units.size() == base_next.sides[0].units.size() + extra,
				"%s carries only the favor it earned" % id)
	var retry_box := {}
	game.rematch_requested.connect(func(cfg: Dictionary): retry_box["config"] = cfg)
	var again := button(game.hud, "Once more")
	check(again != null, "%s offers a retry" % id)
	if again:
		again.pressed.emit()
	var retry: Dictionary = retry_box.get("config", {})
	check(retry.get("scenario") is Dictionary and str(retry.scenario.get("name", "")) == str(game.config.scenario.name),
		"%s retry launches the same night" % id)
	if retry.get("scenario") is Dictionary:
		var restarted := GameScreen.new()
		root.add_child(restarted)
		restarted.start(retry)
		restarted.driver.set_process(false)
		await hand._frames(12)
		check(restarted.sim.winner() == -1 and restarted.sim.tick == 0 and restarted.sim.scenario_result().shift.index == 0,
			"%s retry resets the scenario" % id)
		restarted.queue_free()
	game.queue_free()
	game = null
	menu.show()
	await hand._frames(5)


func _run() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			output = arg.trim_prefix("--out=")
	if output != "":
		DirAccess.make_dir_recursive_absolute(output)
	AudioManager.install(root)
	Settings.apply()
	root.add_child(hand)
	menu = MainMenu.new()
	menu.start.connect(func(cfg: Dictionary): started["config"] = cfg)
	root.add_child(menu)
	await hand._frames(15)
	var night_entry := button(menu, "Night shifts")
	check(night_entry != null, "the title screen has the Night shifts entry")
	if night_entry:
		night_entry.pressed.emit()
	await hand._frames(5)
	for name in ["Scrap Rate", "Moving Day", "Falling Due"]:
		var b := button(menu, name)
		check(b != null and root.get_visible_rect().encloses(b.get_global_rect()), "%s fits in the picker" % name)
	for item in [[ShiftPanel.SCRAP, "Scrap Rate", "wednesday"], [ShiftPanel.MOVING, "Moving Day", "thursday"],
			[ShiftPanel.DUES, "Falling Due", "friday"]]:
		await play_night(str(item[0]), str(item[1]), str(item[2]))
	print("NIGHT_SHIFTS_CHECK ", "PASS" if failures.is_empty() else "FAIL", " ", checks, " checks ", failures)
	menu.queue_free()
	await hand._frames(4)
	hand.queue_free()
	await process_frame
	quit(0 if failures.is_empty() else 1)
