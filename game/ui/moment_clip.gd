extends Control
## An isolated replay view keeps the result, fog and final battlefield intact.
signal closed

const Select := preload("res://runner/moments.gd")
var driver: MatchDriver
var world: WorldView
var _clock: Label
var _progress: ProgressBar
var _pause: Button
var _play: Button
var _game: Node
var _moment: Dictionary
var _actions: Array
var _curtain: ColorRect

static func words(m: Dictionary) -> String:
	var coach := str(m.get("coach", "")).trim_prefix("- ")
	var quote := str(m.get("plan", ""))
	if quote.is_empty():
		quote = str(m.get("reply", ""))
	# A short verbatim excerpt here. The replay has the whole recorded answer.
	if quote.length() > 106:
		var end := quote.rfind(" ", 105)
		quote = quote.left(end if end > 60 else 105) + "…"
	return ("Coach   ·   " + coach + "\n" if not coach.is_empty() else "") + "“" + quote + "”"

func open(m: Dictionary, actions: Array, game: Node) -> void:
	name = "MomentReplay"
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	_game = game
	_moment = m
	_actions = actions
	var frame := SubViewportContainer.new()
	frame.stretch = true
	frame.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(frame)
	var vp := SubViewport.new()
	vp.own_world_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	frame.add_child(vp)
	world = WorldView.new()
	vp.add_child(world)
	world.teams = game.world.teams
	world.setup(game.world.map, game.factions, -1, false)
	world.cam.edge_scroll = false
	world.cam.keys_enabled = false
	world.cam.dist = 18 if m.kind in ["swing", "fight"] else 14
	world.cam._target_dist = world.cam.dist
	world.cam.focus(Vector2(m.x, m.y + 1.4))
	_curtain = ColorRect.new()
	_curtain.color = Color("090d16")
	_curtain.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_curtain)
	var top := PanelContainer.new()
	top.add_theme_stylebox_override("panel", UiTheme.panel(Art.BRASS))
	top.set_anchors_preset(Control.PRESET_TOP_WIDE)
	top.offset_left = 42
	top.offset_right = -42
	top.offset_top = 30
	add_child(top)
	var controls := HBoxContainer.new()
	controls.add_theme_constant_override("separation", 18)
	top.add_child(controls)
	controls.add_child(UiTheme.neon_label("REPLAY", 19, Art.AMBER))
	_clock = UiTheme.label("", 19, Art.TEXT)
	_clock.custom_minimum_size.x = 72
	_clock.add_theme_font_override("font", UiTheme.mono_font())
	controls.add_child(_clock)
	_progress = ProgressBar.new()
	_progress.show_percentage = false
	_progress.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_progress.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_progress.custom_minimum_size.y = 6
	_progress.add_theme_stylebox_override("fill", UiTheme.box(Art.AMBER, Art.AMBER, 0, 2, 0))
	_progress.add_theme_stylebox_override("background", UiTheme.box(Art.BRASS_DARK, Art.BRASS_DARK, 0, 2, 0))
	controls.add_child(_progress)
	_pause = UiTheme.button("Pause", _toggle)
	_play = UiTheme.button("Play again", _restart)
	for b in [_pause, _play, UiTheme.button("Back to result", _close)]:
		b.focus_mode = Control.FOCUS_ALL
		controls.add_child(b)
	var bottom := PanelContainer.new()
	bottom.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	bottom.grow_vertical = Control.GROW_DIRECTION_BEGIN
	bottom.offset_left = 110
	bottom.offset_right = -110
	bottom.offset_bottom = -32
	bottom.offset_top = -32
	bottom.add_theme_stylebox_override("panel", BrassPlate.panel())
	add_child(bottom)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	bottom.add_child(box)
	var heading := "%s   ·   %s" % [Select.clock(m.tick), m.text]
	box.add_child(UiTheme.neon_label(heading, 22, Art.AMBER))
	var order := UiTheme.label(m.reference, 17, Art.team_color(m.seat).lightened(0.35))
	order.tooltip_text = "Decision %s, order %d" % [m.order.get_slice(".", 1).trim_prefix("d"), int(m.order.get_slice(".", 2).trim_prefix("c")) + 1]
	order.mouse_filter = Control.MOUSE_FILTER_PASS
	box.add_child(order)
	if m.has("detail"):
		var detail := UiTheme.label(m.detail, UiTheme.FS_BODY, Art.TEXT)
		detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		box.add_child(detail)
	if m.has("reply"):
		var text := TextEdit.new()
		text.editable = false
		text.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
		text.custom_minimum_size.y = 104
		text.add_theme_font_override("font", UiTheme.body_font())
		text.add_theme_font_size_override("font_size", UiTheme.FS_BODY)
		text.add_theme_color_override("font_readonly_color", Art.TEXT)
		text.text = ("Coach   ·   " + m.coach.trim_prefix("- ") + "\n" if not m.coach.is_empty() else "") + m.model + "   ·   " + m.reply
		box.add_child(text)
	_restart()
	if world.warming():
		world.warmed.connect(_show_replay, CONNECT_ONE_SHOT)
	else:
		_show_replay()

func _show_replay() -> void:
	_curtain.visible = false
	driver.paused = false

func _restart() -> void:
	if driver:
		driver.paused = true
		driver.queue_free()
	driver = MatchDriver.new()
	add_child(driver)
	driver.start_excerpt(_game.config, _actions, _moment)
	driver.paused = _curtain.visible
	_progress.min_value = driver.sim.tick
	_progress.max_value = _moment.until
	_pause.disabled = false
	_pause.text = "Pause"
	world.sync(driver.sim.view(-1))
	driver.ticked.connect(func(_t):
		var view: Dictionary = driver.sim.view(-1)
		world.sync(view)
		AudioManager.on_view(view.get("entities", []), world.cam.focus_tile(), world.cam.dist, _game.factions))
	driver.events.connect(func(e):
		world.play_events(e, 1.0)
		AudioManager.on_events(e, world.cam.focus_tile(), _game.factions, 26.0, world.cam.dist))
	driver.game_over.connect(func(_winner): _pause.disabled = true)

func _toggle() -> void:
	if not driver.finished and not _curtain.visible:
		driver.toggle_pause()
		_pause.text = "Resume" if driver.paused else "Pause"

func _process(_delta: float) -> void:
	if driver:
		world.alpha = 1.0 if driver.paused or driver.finished else driver.alpha
		_clock.text = Select.clock(driver.sim.tick)
		_progress.value = driver.sim.tick

func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode in [KEY_ESCAPE, KEY_SPACE]:
		get_viewport().set_input_as_handled()
		if event.keycode == KEY_ESCAPE:
			_close()
		else:
			_toggle()

func _close() -> void:
	if not is_queued_for_deletion():
		Foundry.begin(_game.world)
		closed.emit()
