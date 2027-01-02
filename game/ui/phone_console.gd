class_name PhoneConsole
extends CanvasLayer
## Phone presentation for the existing spectator world, minimap and coached-order path.

const Orders := preload("res://ai/orders.gd")

var game: GameScreen
var _root: Control
var _top: PanelContainer
var _bottom: PanelContainer
var _notes: PanelContainer
var _result_panel: PanelContainer
var _map: Minimap
var _mode: Label
var _status: Label
var _order_edit: LineEdit
var _send: Button
var _quick: HFlowContainer
var _time: Label
var _speed: Label
var _pause: Button
var _follow: Button
var _vision: Button
var _home: Button
var _gesture_hint: Label
var _notes_scroll: ScrollContainer
var _thinking: ThinkingPanel
var _coach_player := -1
var _portrait := true

func setup(p_game: GameScreen) -> void:
	game = p_game
	game.phone_mode = true
	layer = 20
	game.hud.root.visible = false
	game.world.cam.edge_scroll = false
	game.world.cam.keys_enabled = false
	_coach_player = int(game.coached[0]) if not game.coached.is_empty() else -1
	_build()
	get_viewport().size_changed.connect(_layout)
	_layout()

func _build() -> void:
	_root = Control.new()
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.theme = UiTheme.get_theme()
	add_child(_root)
	_top = _panel()
	_root.add_child(_top)
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 8)
	_top.add_child(bar)
	_mode = UiTheme.neon_label("NEON BRASS · SPECTATOR", 18, Art.CYAN)
	_mode.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_child(_mode)
	_time = UiTheme.label("00:00", 15, Art.TEXT)
	bar.add_child(_time)
	_speed = UiTheme.label("1×", 14, Art.CYAN)
	bar.add_child(_speed)
	_pause = _button("Ⅱ", func(): game.driver.toggle_pause())
	_vision = _button("ALL", _cycle_vision)
	_follow = _button("FOLLOW", _toggle_follow)
	_home = _button("HOME", func(): game.exit_requested.emit(true))

	_bottom = _panel()
	_bottom.clip_contents = true
	_root.add_child(_bottom)
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 5)
	body.clip_contents = true
	_bottom.add_child(body)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	body.add_child(row)
	_map = Minimap.new()
	_map.custom_minimum_size = Vector2(96, 96)
	_map.setup(game.world)
	_map.jump.connect(func(tile: Vector2): game.look_at_tile(tile))
	row.add_child(_map)
	var controls := VBoxContainer.new()
	controls.add_theme_constant_override("separation", 4)
	controls.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(controls)
	_status = UiTheme.label("", 13, Art.TEXT)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.max_lines_visible = 2
	_status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_status.size_flags_vertical = Control.SIZE_EXPAND_FILL
	controls.add_child(_status)
	var edit_row := HBoxContainer.new()
	edit_row.add_theme_constant_override("separation", 6)
	controls.add_child(edit_row)
	_order_edit = LineEdit.new()
	_order_edit.placeholder_text = "Give this AI an order"
	_order_edit.max_length = Orders.ORDER_MAX_CHARS
	_order_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_order_edit.add_theme_font_size_override("font_size", 15)
	_order_edit.text_submitted.connect(_submit_order)
	edit_row.add_child(_order_edit)
	_send = _button("SEND", func(): _submit_order(_order_edit.text))
	edit_row.add_child(_send)
	_quick = HFlowContainer.new()
	_quick.clip_contents = true
	_quick.add_theme_constant_override("h_separation", 5)
	_quick.add_theme_constant_override("v_separation", 4)
	body.add_child(_quick)
	_build_coach_controls()
	_quick.add_child(_vision)
	_quick.add_child(_follow)
	_quick.add_child(_pause)
	_quick.add_child(_home)
	_notes = _panel()
	_notes.visible = false
	_root.add_child(_notes)
	_notes_scroll = ScrollContainer.new()
	_notes_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_notes_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_notes_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_notes.add_child(_notes_scroll)
	_thinking = game.hud.thinking
	var old_parent := _thinking.get_parent()
	if old_parent != null:
		old_parent.remove_child(_thinking)
	_notes_scroll.add_child(_thinking)
	if _thinking.cards.is_empty():
		_notes_scroll.add_child(UiTheme.label("AI plans and orders appear here when a model is running.", 14, Art.TEXT_DIM))
	for card: ThinkingPanel.Card in _thinking.cards.values():
		card.custom_minimum_size.x = 0
		card.hide_voice_ui()
	_quick.add_child(_button("NOTES", _toggle_notes))
	_refresh()

func _build_coach_controls() -> void:
	if _coach_player < 0:
		_status.text = "Watch the fight from the minimap. Coach setup lets you choose a model and enable live orders."
		_order_edit.visible = false
		_send.visible = false
		_gesture_hint = UiTheme.label("Drag: orbit and pan  ·  pinch: zoom  ·  double-tap: jump", 12, Art.TEXT_DIM)
		_gesture_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_gesture_hint.custom_minimum_size = Vector2(0, 16)
		_gesture_hint.clip_text = true
		_gesture_hint.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_quick.add_child(_gesture_hint)
		return
	var cfg: Dictionary = game.config.get("players", [])[ _coach_player ].get("controller", {})
	var strategy := Orders.strategy_text(cfg.get("strategy", ""), str(game.factions[_coach_player]), GameData.ruleset)
	_mode.text = "NEON BRASS · COACH P%d" % (_coach_player + 1)
	_status.text = "STRATEGY  " + (strategy if strategy != "" else "The model chooses its own plan.")
	for q in Orders.quick_orders(GameData.ruleset):
		var button := _button(str(q[0]), func(): _submit_order(str(q[1])))
		button.custom_minimum_size = Vector2(0, 32)
		button.add_theme_font_size_override("font_size", 12)
		_quick.add_child(button)

func _panel() -> PanelContainer:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", UiTheme.box(Color(0.025, 0.035, 0.065, 0.92), Art.BRASS_DARK, 1, 5, 7))
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	return panel

func _button(text: String, action: Callable) -> Button:
	var button := UiTheme.button(text, action)
	button.custom_minimum_size = Vector2(42, 36)
	button.add_theme_font_size_override("font_size", 13)
	return button

func _submit_order(text: String) -> void:
	if _coach_player < 0 or text.strip_edges() == "":
		return
	var result := game._send_order(_coach_player, text)
	if bool(result.get("ok", false)):
		_status.text = "ORDER SENT  ·  P%d · tick %d\n%s" % [_coach_player + 1, int(result.get("tick", 0)), text.strip_edges()]
	else:
		_status.text = "ORDER NOT SENT  ·  " + str(result.get("error", "unknown error"))
	_order_edit.clear()
	_order_edit.release_focus()

func focus_order() -> bool:
	if _coach_player < 0 or not _order_edit.visible:
		return false
	_order_edit.grab_focus()
	return _order_edit.has_focus()

func _toggle_notes() -> void:
	_notes.visible = not _notes.visible

func _toggle_follow() -> void:
	if game.driver.online or game.agent_lock >= 0:
		return
	game.set_auto_cam(not game.auto_cam)
	_refresh()

func _cycle_vision() -> void:
	if not game.spectate or game.driver.online or game.agent_lock >= 0:
		return
	if not game.coached.is_empty():
		game.hud.alert("Vision follows the coached side", Art.AMBER, 1.6)
		return
	game._set_vision(-1 if game.vision >= game.factions.size() - 1 else game.vision + 1)
	_refresh()

func _process(_delta: float) -> void:
	_refresh()

func _refresh() -> void:
	if game == null or game.driver == null:
		return
	var seconds := int(game.sim.tick) / 20
	_time.text = "%02d:%02d" % [seconds / 60, seconds % 60]
	_speed.text = Hud._fmt_speed(game.driver.speed)
	_pause.text = "▶" if game.driver.paused else "Ⅱ"
	_vision.text = "VIEW " + ("ALL" if game.vision < 0 else "P%d" % (game.vision + 1))
	_follow.text = "CAM " + ("FOLLOW" if game.auto_cam else "FREE")
	_vision.disabled = not game.spectate or game.driver.online or game.agent_lock >= 0 or not game.coached.is_empty()
	_follow.disabled = game.driver.online or game.agent_lock >= 0
	if _coach_player < 0 and game.spectate and not game.coached.is_empty():
		_coach_player = int(game.coached[0])
		_status.text = "COACHING P%d · open Notes for strategy and model reasoning." % (_coach_player + 1)
		_order_edit.visible = true
		_send.visible = true

func _layout() -> void:
	if _root == null:
		return
	var view := get_viewport().get_visible_rect().size
	var safe := _safe_rect(view)
	_portrait = safe.size.y > safe.size.x
	var margin := 10.0
	var top_h := 48.0
	_top.position = safe.position + Vector2(margin, margin)
	_top.size = Vector2(maxf(1, safe.size.x - margin * 2.0), top_h)
	var bottom_h := 200.0 if _portrait else 138.0
	_bottom.position = Vector2(safe.position.x + margin, safe.end.y - bottom_h - margin)
	_bottom.size = Vector2(maxf(1, safe.size.x - margin * 2.0), bottom_h)
	var map_side := 96.0 if _portrait else 82.0
	_map.custom_minimum_size = Vector2(map_side, map_side)
	_mode.custom_minimum_size.x = 94.0 if _portrait else 170.0
	_mode.text = ("COACH P%d" % (_coach_player + 1)) if _coach_player >= 0 else "SPECTATOR"
	_time.visible = not _portrait
	_speed.visible = not _portrait
	_notes.position = Vector2(safe.position.x + margin, maxf(safe.position.y + top_h + margin * 2.0, _bottom.position.y - 202.0 - margin))
	_notes.size = Vector2(maxf(1, safe.size.x - margin * 2.0), minf(202.0, maxf(90.0, _bottom.position.y - _notes.position.y - margin)))
	if _result_panel != null:
		_place_result_panel(safe)

func camera_center() -> Vector2:
	if _root == null:
		return get_viewport().get_visible_rect().size * 0.5
	var safe := _safe_rect(get_viewport().get_visible_rect().size)
	var top := safe.position.y + 58.0
	var bottom := _bottom.position.y - 10.0
	return Vector2(safe.get_center().x, maxf(top, (top + bottom) * 0.5))

func show_result(title: String, color: Color, lines: Array) -> void:
	if _result_panel != null:
		_result_panel.queue_free()
	_result_panel = PanelContainer.new()
	_result_panel.add_theme_stylebox_override("panel", UiTheme.box(Color(0.025, 0.035, 0.065, 0.98), Art.BRASS_DARK, 1, 8, 12))
	_result_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_result_panel.clip_contents = true
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 8)
	body.clip_contents = true
	_result_panel.add_child(body)
	var heading := UiTheme.neon_label(title, 28, color)
	heading.clip_text = true
	heading.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	heading.custom_minimum_size = Vector2(1, 36)
	body.add_child(heading)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.custom_minimum_size.y = 120
	body.add_child(scroll)
	var details := VBoxContainer.new()
	details.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	details.add_theme_constant_override("separation", 5)
	scroll.add_child(details)
	for line in lines:
		var label := UiTheme.label(str(line), 14, Art.TEXT)
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.max_lines_visible = 4
		label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		details.add_child(label)
	body.add_child(UiTheme.button("HOME", func(): game.exit_requested.emit(true)))
	_root.add_child(_result_panel)
	_place_result_panel(_safe_rect(get_viewport().get_visible_rect().size))

func _place_result_panel(safe: Rect2) -> void:
	var size := Vector2(maxf(1.0, minf(390.0, safe.size.x - 20.0)), maxf(1.0, minf(300.0, safe.size.y - 24.0)))
	_result_panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	_result_panel.position = safe.position + (safe.size - size) * 0.5
	_result_panel.custom_minimum_size = size
	_result_panel.size = size

func _safe_rect(view: Vector2) -> Rect2:
	if not OS.has_feature("ios"):
		return Rect2(Vector2(18, 18), Vector2(maxf(1, view.x - 36), maxf(1, view.y - 36)))
	var screen := DisplayServer.screen_get_size()
	var safe := DisplayServer.get_display_safe_area()
	if screen.x <= 0 or screen.y <= 0 or safe.size.x <= 0 or safe.size.y <= 0:
		return Rect2(Vector2(18, 18), Vector2(maxf(1, view.x - 36), maxf(1, view.y - 36)))
	var scale := view / Vector2(screen)
	return Rect2(Vector2(safe.position) * scale, Vector2(safe.size) * scale)
