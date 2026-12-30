extends SceneTree
## Exercise Play with pointer and keyboard input. Intercept the match request before
## a game starts. No model is launched and no preferences are written.
## scripts/godot_offscreen.py --audio-driver Dummy --path game --resolution 1280x720 -s res://ui/dev/setup_input.gd -- --look=foundry

var bad := []
var checks := 0
var requests := []

func _initialize() -> void:
	root.gui_embed_subwindows = true
	_run.call_deferred()

func _check(ok: bool, name: String) -> void:
	checks += 1
	if not ok:
		bad.append(name)

func _frames() -> void:
	await process_frame
	await process_frame

func _click(b: Control) -> void:
	var pos := b.get_global_rect().get_center()
	var mv := InputEventMouseMotion.new()
	mv.position = pos
	mv.global_position = pos
	root.push_input(mv, true)
	await _frames()
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.position = pos
		e.global_position = pos
		e.pressed = down
		root.push_input(e, true)
		await _frames()

func _key(k: Key) -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.keycode = k
		e.physical_keycode = k
		e.pressed = down
		Input.parse_input_event(e)
		await _frames()

func _choose(button: MenuButton, index: int) -> void:
	await _click(button)
	var popup := button.get_popup()
	_check(popup.visible, "open " + button.name)
	if popup.visible:
		popup.set_focused_item(index)
		await _key(KEY_ENTER)
		_check(not popup.visible, "accept " + button.name)

func _run() -> void:
	AudioManager.install(root)
	var menu := MainMenu.new()
	menu.start.connect(func(c): requests.append(c))
	root.add_child(menu)
	await _frames()
	var play: Button
	for b in menu.find_children("*", "Button", true, false):
		if b.text == "Play":
			play = b
	await _click(play)
	var setup: MatchSetup = menu._pages.find_children("*", "MatchSetup", true, false)[0]
	var desk = setup._pages
	_check(desk._go.has_focus(), "initial focus")
	await _key(KEY_ENTER)
	_check(requests.size() == 1 and requests[0].players[0].controller.type == "human" and requests[0].players[1].controller.level == "normal", "default Enter")
	_check(requests.size() == 1 and not requests[0].has("false_reports") and not requests[0].has("pressure"), "default start leaves optional rules out")
	_check("3 of 4" in desk._objective.text and "4 minutes" in desk._objective.text, "District Two")
	await _choose(desk._tiles[0].choose, 2)
	_check(setup.slot_faction(setup._slots[0]) == "breakers" and "Experiment" in desk._tiles[0].number.text, "portrait")
	await _choose(desk._tiles[1].role, 1)
	_check(setup.build_config().players[1].controller.level == "easy", "opponent")
	await _click(desk._rules)
	_check(setup._reports.is_visible_in_tree() and not setup._reports.button_pressed, "False reports starts off")
	await _click(setup._reports)
	var reports := setup.build_config()
	_check(reports.get("false_reports", false) and not reports.has("pressure"), "reports alone")
	await _click(setup._press)
	await _click(setup._war)
	_check(setup._reports.get_global_rect().end.y < desk._go.get_global_rect().position.y, "last option clears the footer")
	await _key(KEY_ESCAPE)
	_check(desk._rules.has_focus() and desk._page == desk.MATCH, "escape returns to launcher")
	_check("At war" in desk._active.text and "Overpressure" in desk._active.text, "active options")
	_check("False reports" in desk._active.text and desk._active.get_global_rect().end.y <= desk._objective.get_global_rect().position.y, "all rules fit above the objective")
	await _click(desk._players)
	setup._sides.select(3)
	setup._sides.item_selected.emit(3)
	await _frames()
	for c in setup._cards:
		_check(c.get_global_rect().end.y < desk._go.position.y, "seat above footer")
	await _click(desk._back)
	_check("5 of 8" in desk._objective.text, "Both Banks")
	_check(desk._tiles[0].panel.position.x == desk._tiles[1].panel.position.x and desk._tiles[2].panel.position.x > desk._tiles[0].panel.position.x, "teams in columns")
	await _click(desk._map)
	_check(setup._card.maps.has_focus(), "map keyboard focus")
	await _key(KEY_ESCAPE)
	_check(desk._map.has_focus(), "leave map by keyboard")
	await _click(desk._go)
	_check(requests.size() == 2 and requests[1].players.size() == 4 and requests[1].get("pressure", false) and requests[1].get("false_reports", false), "four players with both optional rules")
	_check(AudioManager._inst.stats.played.get("music.menu", 0) == 1, "music continuity")
	menu._open_setup(true, 3, true, true)
	await _frames()
	var preset: MatchSetup = menu._pages.find_children("*", "MatchSetup", true, false)[0]
	_check(preset._pages._tiles[3].panel.visible and preset.in_teams(), "four-seat preset on first draw")
	_check("At war" in preset._pages._active.text, "preset options")
	_check(not preset.build_config().has("false_reports"), "new setup does not inherit reports")
	menu.queue_free()
	await _frames()
	print(JSON.stringify({"setup_input": "pass" if bad.is_empty() else "fail", "checks": checks, "bad": bad}))
	quit(0 if bad.is_empty() else 1)
