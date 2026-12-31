extends Control
## Local match setup. The cards, map and options owned by MatchSetup stay alive
## across pages. Only those controls supply values to build_config().

enum { MATCH, PLAYERS, MAP, RULES }

var _setup
var _page := MATCH
var _panes: Array[Control] = []
var _tiles: Array[Dictionary] = []
var _switches: Array[CheckBox] = []
var _versus: Control
var _map_image: TextureRect
var _map_name: Label
var _map_note: Label
var _rule_name: Label
var _active: Label
var _objective: Label
var _format: Label
var _game_hint: Label
var _rules_hint: Label
var _map_key: Label
var _depth_notes: Array[Label] = []
var _preview_time := int(GameData.v2_mast_rules().get("victory_ticks", 0))
var _go: Button
var _back: Button
var _players: Button
var _map: Button
var _rules: Button
var _warning: ScrollContainer
var _modern := false

func build(setup: Control, slots: GridContainer, opts: HBoxContainer) -> void:
	_setup = setup
	_modern = BrassPlate.there()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var frame := Panel.new()
	frame.add_theme_stylebox_override("panel", BrassPlate.panel())
	_place(self, frame, 66, 34, 1468, 832)
	for title in ["Spectate" if setup.spectate_preset else "Match setup", "Players & teams", "Battlefield", "Rules & speed"]:
		var pane := Control.new()
		_place(self, pane, 0, 0, 1600, 900)
		_panes.append(pane)
		_place(pane, BrassPlate.heading(title, 38, Art.CYAN), 114, 72)
	_matchup()
	_lineup(slots)
	_battlefield()
	_options(opts)
	_back = _button(self, "‹ Back", _return, 120, 756, 165)
	_go = _button(self, "START MATCH ›", _setup._start, 1140, 746, 340, true)
	_go.name = "StartMatch"
	_format = _label(self, "", 21, Art.TEXT_DIM, 314, 767, 800)
	_warning = ScrollContainer.new()
	_warning.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_warning.follow_focus = true
	_place(self, _warning, 310, 739, 790, 90)
	setup._warn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_warning.add_child(setup._warn)
	_open(MATCH)

func _place(parent: Control, node: Control, x: int, y: int, w := 0, h := 0) -> void:
	parent.add_child(node)
	node.position = Vector2(x, y)
	if w > 0:
		node.size = Vector2(w, h)

func _label(parent: Control, text: String, px: int, tint: Color, x: int, y: int, w := 0, display := false) -> Label:
	var l := UiTheme.label(text, px, tint)
	if display and _modern:
		l.add_theme_font_override("font", Art.font("font.sign"))
	if w:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_place(parent, l, x, y, w)
	return l

func _button(parent: Control, text: String, action: Callable, x: int, y: int, width: int, primary := false) -> Button:
	var b := UiTheme.button(text, action)
	BrassPlate.dress(b, primary)
	b.focus_mode = Control.FOCUS_ALL
	if not _modern:
		b.add_theme_font_size_override("font_size", 26 if primary else 20)
	_place(parent, b, x, y, width, 70 if primary else 52)
	return b

func _plate(parent: Control, x: int, y: int, w: int, h: int, color := Art.BRASS_DARK) -> Panel:
	var p := Panel.new()
	p.add_theme_stylebox_override("panel", UiTheme.panel(color))
	_place(parent, p, x, y, w, h)
	return p

func _matchup() -> void:
	var page := _panes[MATCH]
	_players = _button(page, "Players & teams", _open.bind(PLAYERS), 1220, 81, 260)
	for i in _setup._all_slots.size():
		_tiles.append(_tile(page, i))
	_versus = BrassPlate.heading("VS", 36, Art.BRASS)
	_place(page, _versus, 768, 284)
	var arena := _plate(page, 120, 506, 665, 194)
	_map_image = TextureRect.new()
	_map_image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_map_image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_map_image.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_place(arena, _map_image, 18, 18, 158, 158)
	_label(arena, "BATTLEFIELD", 20, Art.AMBER, 198, 18)
	_map_name = _label(arena, "", 34, Art.TEXT, 196, 48, 455, true)
	_map_note = _label(arena, "", 18, Art.TEXT_DIM, 198, 114, 240)
	_map = _button(arena, "Change map", _open.bind(MAP), 444, 117, 200)
	var rules := _plate(page, 815, 506, 665, 194)
	_rule_name = _label(rules, "", 38, Art.TEXT, 24, 13, 360, true)
	_rules = _button(rules, "Rules & speed", _open.bind(RULES), 424, 14, 220)
	_active = _label(rules, "", 19, Art.AMBER, 24, 76, 620)
	_objective = _label(rules, "", 21, Art.TEXT, 24, 115, 620)

func _tile(page: Control, i: int) -> Dictionary:
	var col := Art.team_color(i)
	var p := _plate(page, 0, 0, 630, 313, col.darkened(0.24))
	var banner := FactionBanner.make() if _modern else null
	if banner:
		p.add_child(banner)
	var side := _label(p, "", 29, col, 20, 25)
	var detail := _label(p, "", 20, Art.TEXT, 20, 82, 580)
	var choose := _picker(p, i, true)
	var tag := HBoxContainer.new()
	tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tag.add_theme_constant_override("separation", 9)
	choose.add_child(tag)
	var change := UiTheme.label("Change side", 18, Art.TEXT)
	change.mouse_filter = Control.MOUSE_FILTER_IGNORE
	change.add_theme_constant_override("outline_size", 7)
	change.add_theme_color_override("font_outline_color", Color.BLACK)
	tag.add_child(change)
	var arrow := TextureRect.new()
	arrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	arrow.texture = choose.get_theme_icon("arrow", "OptionButton")
	arrow.stretch_mode = TextureRect.STRETCH_KEEP_CENTERED
	arrow.modulate = col
	tag.add_child(arrow)
	var role := _picker(p, i, false)
	role.add_theme_color_override("font_color", col)
	role.add_theme_font_size_override("font_size", 23)
	role.flat = false
	role.add_theme_stylebox_override("normal", UiTheme.box(Color("101826"), col.darkened(0.52), 1, 5, 6))
	role.add_theme_color_override("icon_normal_color", col)
	var number := _label(p, "", 18, Art.TEXT, 0, 0)
	number.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	return {"panel": p, "banner": banner, "side": side, "detail": detail,
		"choose": choose, "tag": tag, "role": role, "number": number}

## These shortcuts mirror the actual pickers, including item IDs, disabled
## choices and future opponents. Selection always goes through the same signals.
func _picker(parent: Control, i: int, faction: bool) -> MenuButton:
	var slot: Dictionary = _setup._all_slots[i]
	var source: OptionButton = slot.faction if faction else slot.ctrl
	var b := MenuButton.new()
	b.name = ("Faction" if faction else "Opponent") + str(i + 1)
	b.focus_mode = Control.FOCUS_ALL
	b.tooltip_text = "Change side" if faction else "Choose who commands this army"
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	if not faction:
		b.icon = source.get_theme_icon("arrow", "OptionButton")
	b.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	b.add_theme_stylebox_override("hover", UiTheme.box(Color(0.15, 0.4, 0.5, 0.16), Art.CYAN, 2, 4, 0))
	b.add_theme_stylebox_override("focus", UiTheme.box(Color.TRANSPARENT, Art.CYAN, 3, 4, 0))
	parent.add_child(b)
	var popup := b.get_popup()
	b.about_to_popup.connect(func():
		popup.clear()
		for j in source.item_count:
			popup.add_item(source.get_item_text(j) if faction else _role(source, j), j)
			popup.set_item_disabled(j, source.is_item_disabled(j))
			popup.set_item_tooltip(j, source.get_item_tooltip(j)))
	popup.id_pressed.connect(func(k: int):
		source.select(k)
		source.item_selected.emit(k)
		if not faction and _setup.slot_type(slot) not in ["human", "scripted"]:
			_open(PLAYERS)
			source.grab_focus())
	return b

func _role(source: OptionButton, index: int) -> String:
	var text := source.get_item_text(index)
	if text == "Local LLM":
		return "Local language model"
	if text.begins_with("Scripted · "):
		return text.trim_prefix("Scripted · ").capitalize() + " bot"
	return text

func _lineup(slots: GridContainer) -> void:
	var page := _panes[PLAYERS]
	_setup._sides_lbl.reparent(page, false)
	_setup._sides_lbl.position = Vector2(120, 158)
	_setup._sides.reparent(page, false)
	_setup._sides.position = Vector2(222, 146)
	_setup._sides.size = Vector2(335, 46)
	_game_hint = _label(page, "", 19, Art.TEXT, 590, 156, 885)
	_place(page, slots, 120, 210, 1360, 508)

func _battlefield() -> void:
	var page := _panes[MAP]
	var card: MapCard = _setup._card
	card._pic.custom_minimum_size.y = 292
	card.preview_changed.connect(_preview)
	_place(page, card, 120, 155, 600, 556)
	_label(page, "CHOOSE THE GROUND", 32, Art.BRASS, 787, 178, 640, true)
	_map_key = _label(page, "", 22, Art.TEXT, 788, 238, 640)
	_depth_notes.append(_label(page, "Pool by seed picks a battlefield from the maps for these players.", 21, Art.TEXT, 788, 330, 640))
	_label(page, "Keep the seed to play the same opening again.", 21, Art.TEXT, 788, 418, 640)
	_depth_notes.append(_label(page, "New map (experiment)", 24, Art.AMBER, 788, 518, 640))
	_depth_notes.append(_label(page, "Choose a size and terrain. Another draws a new map. Starting positions may be uneven.", 20, Art.TEXT, 788, 567, 640))

func _options(opts: HBoxContainer) -> void:
	var page := _panes[RULES]
	_setup._ruleset.reparent(page, false)
	_setup._ruleset.position = Vector2(148, 182)
	_setup._ruleset.size = Vector2(285, 48)
	_rules_hint = _label(page, "", 21, Art.TEXT, 478, 184, 958)
	_setup._speed.reparent(page, false)
	_setup._speed.position = Vector2(148, 261)
	_setup._speed.size = Vector2(285, 48)
	_label(page, "Speed up the whole match or slow it down to give orders.", 21, Art.TEXT, 478, 270, 958)
	var extras := VBoxContainer.new()
	extras.add_theme_constant_override("separation", 18)
	_place(page, extras, 145, 353, 1300, 0)
	for control in opts.get_children():
		if not control is CheckBox:
			continue
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 45)
		extras.add_child(row)
		control.reparent(row, false)
		control.custom_minimum_size = Vector2(285, 62)
		control.add_theme_font_size_override("font_size", 22)
		var l := UiTheme.label(_rule_text(control), 20, Art.TEXT)
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(l)
		control.toggled.connect(func(_on): refresh())
		_switches.append(control)
	_setup._speed.item_selected.connect(func(_idx): refresh())
	opts.free()

func _rule_text(b: CheckBox) -> String:
	if b == _setup._air:
		return "Hackers, Suits and Caravan can build a gunship. Rifles can bring it down."
	if b == _setup._press:
		return "Open a valve to work a third faster. Let pressure climb too high and the machine can burst."
	if b == _setup._war:
		return "Start with %d brass and %d workers. The masts pay four times as much." % [_setup._WarStart.RULES.start_brass, _setup._WarStart.RULES.start_workers]
	if b.text == "False reports":
		return "See where enemies were last spotted. Build decoy tanks and factories."
	return b.tooltip_text

func _open(which: int) -> void:
	_page = which
	for i in _panes.size():
		_panes[i].visible = i == which
	_back.text = "‹ Back" if which == MATCH else "‹ Done"
	var target: Control = _go
	match _page:
		PLAYERS: target = _setup._sides if _setup._sides.visible else _setup._slots[0].faction
		MAP: target = _setup._card.maps
		RULES: target = _setup._ruleset
	target.grab_focus()
	if _setup._card.maps.item_count:
		refresh()

func _return() -> void:
	if _page == MATCH:
		_setup.back.emit()
	else:
		var previous := _page
		_open(MATCH)
		[_go, _players, _map, _rules][previous].grab_focus()

func _unhandled_key_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel") and is_visible_in_tree():
		get_viewport().set_input_as_handled()
		_return()

func refresh() -> void:
	var count: int = _setup.seats()
	var teams: bool = _setup.in_teams()
	var depth: bool = _setup.is_v2()
	_versus.visible = count == 2 or teams
	for i in _tiles.size():
		var t: Dictionary = _tiles[i]
		t.panel.visible = i < count
		if i >= count:
			continue
		var slot: Dictionary = _setup._slots[i]
		var side: String = _setup.slot_faction(slot)
		var info := GameData.faction_info(side)
		var small := count == 4
		var w := 438 if count == 3 else 630
		var h := 148 if small else 313
		var x := 120 + (i * 461 if count == 3 else (i / 2 if small else i) * 730)
		t.panel.position = Vector2(x, 165 + ((i % 2) * 162 if small else 0))
		t.panel.size = Vector2(w, h)
		var cut := 57 if small else 65
		# Give four portraits the full tile height. The seat picker and
		# team move beside the face, leaving room above and below the eyes.
		var compact := small and _modern
		var size := Vector2(w - 8, h - 8 if compact else h - cut - 4)
		if t.banner:
			t.banner.show_side(side, size.y)
			t.banner.position = Vector2(4, 4)
			t.banner.size = Vector2(360, size.y) if compact else size
		t.side.visible = not _modern
		t.side.text = str(info.get("name", side)).to_upper()
		t.side.position.y = 32 if small else 54
		t.detail.visible = not _modern and not small
		t.detail.text = str(info.get("how", ""))
		t.detail.position.y = 111
		t.detail.size = Vector2(w - 42, 0)
		t.choose.position = Vector2(4, 4)
		t.choose.size = size
		t.tag.position = Vector2(w - 151, 8)
		t.role.position = Vector2(383, 51) if compact else Vector2(17, h - cut + 5)
		t.role.size = Vector2(231, 45) if compact else Vector2(mini(275, w - 230), cut - 12)
		t.role.add_theme_font_size_override("font_size", 18 if count == 3 else 22)
		t.role.clip_text = true
		t.role.text = _role(slot.ctrl, slot.ctrl.selected)
		if count > 2 and t.role.text == "Local language model":
			t.role.text = "Local model"
		if t.role.text == "Human":
			t.role.text = "You" if _setup._slots.filter(func(s): return _setup.slot_type(s) == "human").size() == 1 else "Human"
		var who := ("Team A" if i < 2 else "Team B") if teams else "Player %d" % (i + 1)
		t.number.text = ("Experiment  ·  " if info.get("experiment", false) else "") + who
		t.number.add_theme_color_override("font_color", Art.AMBER if info.get("experiment", false) else Art.TEXT_DIM)
		t.number.position = Vector2(w - 217, 106 if compact else h - cut + 15)
		t.number.size = Vector2(200, 27)
	_game_hint.text = ("Players 1 and 2 fight together against 3 and 4." if teams else "Choose a side and who commands it for each player.") if depth else "Rush is a duel between two armies. Choose Depth to add more."
	_rules_hint.text = "Capture the masts or destroy enemy headquarters. Build depots and research new weapons." if depth else "Two armies, no masts. Destroy the enemy headquarters to win."
	_rule_name.text = "Depth" if depth else "Rush"
	_map_key.text = "Colored squares mark your bases. White diamonds are Neon Masts." if depth else "Colored squares mark the two bases. Rush has no masts."
	for note in _depth_notes:
		note.visible = depth
	var flags := PackedStringArray()
	for b in _switches:
		b.get_parent().visible = b.visible
		if b.visible and b.button_pressed:
			flags.append(b.text)
	flags.append(_setup._speed.text + " speed")
	_active.text = "   ·   ".join(flags)
	_format.text = "Two against two" if teams else "One against one" if count == 2 else "%d players  ·  Everyone for themselves" % count
	_warning.visible = not _setup._warn.text.is_empty()
	_format.visible = not _warning.visible
	_preview()

func _preview() -> void:
	var card: MapCard = _setup._card
	var experiment: bool = card.picked() == MapCard.NEW
	_map_name.text = card._name.text if card._name.text != "" else card.maps.text
	_map_name.add_theme_font_size_override("font_size", 24 if _map_name.text.length() > 23 else 34)
	_map_image.texture = card._pic.texture if card.mast_count >= 0 else null
	_map_note.text = "Experiment" if experiment else card._facts.text
	_map_note.add_theme_color_override("font_color", Art.AMBER if experiment else Art.TEXT_DIM)
	var end := "destroy the enemy headquarters" if _setup.seats() == 2 else "destroy all enemy headquarters"
	if not _setup.is_v2() or card.mast_count == 0 or _preview_time <= 0:
		_objective.text = end.left(1).to_upper() + end.substr(1) + "."
	elif card.mast_count < 0:
		_objective.text = card._facts.text
	else:
		var n := card.mast_count
		var seconds := _preview_time / Sim.TICKS_PER_SEC
		var duration := "%d minutes" % (seconds / 60) if seconds % 60 == 0 else "%d seconds" % seconds
		_objective.text = "Hold %d of %d masts for %s, or %s." % [n / 2 + 1, n, duration, end]
