class_name MainMenu
extends Control
## Title screen over the painted city. The browser keeps its drifting 3D backdrop.
## Emits start(config) for Quick Battle / Spectate; opens MatchSetup, Credits, Settings.

signal start(config: Dictionary)
signal start_online(client: OnlineClient, me: Dictionary)   # Play Online (docs/online.md): the server started a match
signal quit
signal shift_answered

var offer_shift := false
var shift_favors := {}

var _backdrop: Node
var _art: TitleArt                # the painted page of the new look; then there is no _backdrop
var _shade: ColorRect
var _pages: Control
var _main: VBoxContainer
var _t := 0.0
var _still := false
var _update: Dictionary = {}      # Updater.check() result when a newer version exists (#104)
var _notice: PanelContainer
var _update_busy := false
var _update_cancel := false

func _ready() -> void:
	AudioManager.music("menu")  # the mixer can play while the artwork loads
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	theme = UiTheme.get_theme()
	Look.new_world()                  # a look chosen on the settings page holds from here on
	if TitleArt.there():
		_art = TitleArt.make("title_street", true)
		_art.rain = bool(Settings.get_value("render", "rain", true))
		add_child(_art)
		Foundry.warm(["hackers", "suits"])     # what the first match needs is read while the player looks at this page
	else:
		_build_backdrop()
	_shade = ColorRect.new()
	_shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_shade.color = Color(0.0, 0.0, 0.03, 0.35)
	_shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_shade.visible = _art == null
	add_child(_shade)
	_pages = Control.new()
	_pages.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_pages.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_pages)
	if offer_shift:
		start.connect(func(_cfg): _answer_shift())
		start_online.connect(func(_client, _me): _answer_shift())
	_build_main()
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--menu-page="):
			match a.substr(12):
				"setup": _open_setup(false)
				"2v2": _open_setup(false, 3, false, true)
				"bots": _open_setup(true, 0, true, true)
				"bots-2v2": _open_setup(true, 3, true, true)
				"online": _open_online("")
				"online-create": _open_online("create")
				"online-join": _open_online("join")
				"online-quick": _open_online("quick")
				"spectate": _open_setup(true)
				"credits": _open_credits()
				"settings": _open_settings()
	AudioManager.ambience(["city"])
	_check_for_update()

func _build_backdrop() -> void:
	# The first look keeps its own controls. On desktop, leave the opening
	# painting behind them instead of building a 3D world just for this page.
	if not OS.has_feature("web"):
		_backdrop = preload("res://boot.gd").city()
		add_child(_backdrop)
		set_process(false)  # only the 3D backdrop needs camera motion
		return
	var map := SimFactory.backdrop_map()
	var w := WorldView.new()
	add_child(w)
	w.setup(map, ["hackers", "suits"], -1, false)
	w.cam.edge_scroll = false
	w.cam.keys_enabled = false
	w.cam.set_process_unhandled_input(false)
	w.cam.pitch_deg = 38.0
	w.cam._target_dist = 30.0
	w.cam.dist = 30.0
	w.cam.focus(Vector2(20, 26))
	_backdrop = w

func _process(delta: float) -> void:
	_t += delta
	if _backdrop and not _still:
		var w := _backdrop as WorldView
		w.cam.position = Vector3(32 + sin(_t * 0.05) * 18.0, 0, 34 + cos(_t * 0.04) * 12.0)

func _clear_page() -> void:
	if _art:
		_art.dim = 0.42                # other pages lie over it; _build_main lights it again
	for c in _pages.get_children():
		c.queue_free()
	if _notice != null and not _update_busy:
		_notice.visible = false

func _build_main() -> void:
	_clear_page()
	if DisplayServer.get_name() != "headless":
		var gallery := preload("res://ui/menu_gallery.gd").new()
		gallery.name = "MenuGallery"
		gallery.city = _art if _art else _backdrop
		gallery.notice_visible = func(): return is_instance_valid(_notice) and _notice.visible
		_pages.add_child(gallery)
		_still = gallery.reduced()
	if _art:
		_art.dim = 1.0
		_build_sign()
		return
	var grad := Gradient.new()
	# dark behind the title, tagline and buttons; fades out past them (tagline contrast, #33)
	grad.offsets = PackedFloat32Array([0.0, 0.6, 1.0])
	grad.colors = PackedColorArray([Color(0.0, 0.0, 0.03, 0.9), Color(0.0, 0.0, 0.03, 0.72), Color(0.0, 0.0, 0.03, 0.0)])
	var gt := GradientTexture2D.new()
	gt.gradient = grad
	var tr := TextureRect.new()
	tr.texture = gt
	tr.set_anchors_preset(Control.PRESET_LEFT_WIDE)
	tr.offset_right = 980
	tr.stretch_mode = TextureRect.STRETCH_SCALE
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pages.add_child(tr)
	var v := VBoxContainer.new()
	v.position = Vector2(110, 88)
	v.size = Vector2(560, 640)
	v.add_theme_constant_override("separation", 12)
	_pages.add_child(v)
	var title := UiTheme.neon_label("NEON BRASS", 78, Art.MAGENTA)
	v.add_child(title)
	var sub := UiTheme.neon_label("FIVE FACTIONS   ·   2–4 PLAYERS", UiTheme.FS_SUBTITLE, Art.CYAN)
	v.add_child(sub)
	var tag := UiTheme.label("A real-time strategy war of steam and neon. People and AIs give the same orders.", UiTheme.FS_TAGLINE, Art.TEXT)
	tag.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tag.custom_minimum_size = Vector2(560, 0)
	tag.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	tag.add_theme_constant_override("outline_size", 4)
	v.add_child(tag)
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0, 24)
	v.add_child(spacer)
	for item in _entries():
		var b := UiTheme.button(item[0], item[1], item[2])
		b.custom_minimum_size = Vector2(340, 52)
		b.add_theme_font_size_override("font_size", UiTheme.FS_MENU_BUTTON)
		b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		v.add_child(b)
	_show_version()

## What the start page offers: text, what it does, hint.
func _entries() -> Array:
	var all := [
		["Play", func(): _open_setup(false), "Set up a match: factions, controllers, models"],
		["Play Online", func(): _open_online(""), "Play someone on another computer: match code or quick match"],
		["Night shifts", _night_shifts, "Five nights on the canal. Pick up anywhere."],
		["Quick Battle", func(): start.emit(MatchSetup.default_quick_config("hackers", "suits")), "You (Hackers) vs scripted Suits"],
		["Spectate AI vs AI", func(): _open_setup(true), "Watch two AIs fight with live thinking panels"],
		["Settings", func(): _open_settings(), "Audio volumes, unit visuals, voice orders"],
		["Credits", func(): _open_credits(), "Third-party assets and licences"],
		["Quit", func(): quit.emit(), ""],
	]
	return all.filter(func(e: Array) -> bool: return e[0] != "Quit" or not MatchSetup.web_build())

## The start page of the new look: the name as a sign of brass and neon, the entries as plates on a pipe of light.
func _build_sign() -> void:
	var dark := GradientTexture2D.new()          # the drawing is quiet on the left; this keeps the words clear at every hour
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.55, 1.0])
	g.colors = PackedColorArray([Color(0.0, 0.004, 0.012, 0.72), Color(0.0, 0.004, 0.012, 0.42), Color(0.0, 0.004, 0.012, 0.0)])
	dark.gradient = g
	var tr := TextureRect.new()
	tr.texture = dark
	tr.set_anchors_preset(Control.PRESET_LEFT_WIDE)
	tr.offset_right = 760
	tr.stretch_mode = TextureRect.STRETCH_SCALE
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pages.add_child(tr)
	var title := BrassTitle.make("NEON\nBRASS", 140)
	title.position = Vector2(66, 12)
	_pages.add_child(title)
	var tag := UiTheme.label("A real-time strategy war of steam and neon. People and AIs give the same orders.", UiTheme.FS_TAGLINE, Color(0.80, 0.80, 0.78))
	tag.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tag.position = Vector2(104, title.position.y + title.size.y - 6.0)
	tag.size = Vector2(430, 0)
	tag.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	tag.add_theme_constant_override("outline_size", 4)
	_pages.add_child(tag)
	var v := VBoxContainer.new()
	v.position = Vector2(100, tag.position.y + 66.0)
	v.add_theme_constant_override("separation", 2)
	_pages.add_child(v)
	var i := 0
	for item: Array in _entries():
		v.add_child(BrassEntry.make(item[0], item[1], item[2], Art.CYAN if i % 2 == 0 else Art.MAGENTA))
		i += 1
	_show_version()

func _answer_shift() -> void:
	if offer_shift:
		offer_shift = false
		shift_answered.emit()

## Opened on demand. Leaving the title page also releases the gallery and its movie.
func _night_shifts() -> void:
	_clear_page()
	var panel := PanelContainer.new()
	panel.name = "NightPicker"
	panel.add_theme_stylebox_override("panel", BrassPlate.panel(Art.BRASS))
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	_pages.add_child(panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 11)
	panel.add_child(v)
	v.add_child(BrassPlate.heading("Night shifts", 38, Art.BRASS))
	v.add_child(UiTheme.label("Five jobs along the canal. Pick up anywhere; each favor is optional.", 17, Art.TEXT))
	for night in [
		["Monday   ·   Hackers", "Hold the street until morning.", "First Shift", "hq_hackers", ShiftPanel.FIRST, ""],
		["Tuesday   ·   Lamplighters", "Light the quay for the last ferry.", "Last Ferry", "lamp_lamplighters", ShiftPanel.FERRY,
			"The shop sent lamp money." if bool(shift_favors.get("crate", false)) else ""],
		["Wednesday   ·   Breakers", "Get scrap home before the wrecks go cold.", "Scrap Rate", "hq_breakers", ShiftPanel.SCRAP,
			"A full load is waiting." if bool(shift_favors.get("brass", false)) else ""],
		["Thursday   ·   Caravan", "Move the Hold down an avenue.", "Moving Day", "hq_caravan", ShiftPanel.MOVING,
			"The cart crew is with you." if bool(shift_favors.get("crew", false)) else ""],
		["Friday   ·   Suits", "Choose where a burning Dividend comes down.", "Falling Due", "hq_suits", ShiftPanel.DUES,
			"Two outriders are on the road." if bool(shift_favors.get("outriders", false)) else ""]]:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 12)
		v.add_child(row)
		if MatchPanels.there():
			var icon := MatchPanels.portrait(night[3], Art.CYAN, 70)
			if icon:
				row.add_child(icon)
		var lines := VBoxContainer.new()
		lines.custom_minimum_size.x = 340
		lines.alignment = BoxContainer.ALIGNMENT_CENTER
		lines.add_child(UiTheme.label(night[0], 19, Art.CYAN))
		lines.add_child(UiTheme.label(night[1], 16, Art.TEXT))
		if str(night[5]) != "":
			lines.add_child(UiTheme.label(str(night[5]), 14, Art.BRASS))
		row.add_child(lines)
		var b := UiTheme.button(str(night[2]), _launch_shift.bind(str(night[4])))
		BrassPlate.dress(b, true)
		b.custom_minimum_size = Vector2(165, 48)
		b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(b)
	v.add_child(_back_button())

func _start_shift() -> void:
	start.emit(ShiftPanel.config(ShiftPanel.FIRST, shift_favors))


func _launch_shift(path: String) -> void:
	start.emit(ShiftPanel.config(path, shift_favors))

## The invitation leaves every ordinary entry in reach. Visiting settings or credits is not an answer.
func _invite() -> void:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", BrassPlate.panel(Art.BRASS))
	panel.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	panel.offset_right = -80
	panel.offset_bottom = -90
	_pages.add_child(panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 12)
	panel.add_child(v)
	v.add_child(BrassPlate.heading("First Shift", 36, Art.BRASS))
	var line := UiTheme.label("The Suits are coming down our street. Keep the Den standing until morning.", 22)
	line.custom_minimum_size.x = 410
	line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(line)
	v.add_child(UiTheme.label("Guided match  ·  About ten minutes  ·  Leave anytime", 16, Art.TEXT_DIM))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	v.add_child(row)
	var play := UiTheme.button("Take the shift", _start_shift)
	var skip := UiTheme.button("Not now", func(): _answer_shift(); panel.queue_free())
	for b: Button in [play, skip]:
		BrassPlate.dress(b, b == play)
		row.add_child(b)

func _show_version() -> void:
	if offer_shift:
		_invite()
	var ver := UiTheme.label("%s · Godot %s" % [Updater.version_label(), Engine.get_version_info().string], UiTheme.FS_SMALL, Art.TEXT_DIM)
	ver.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	ver.offset_left = -360
	ver.offset_top = -32
	ver.offset_right = -16
	ver.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_pages.add_child(ver)
	_music_switch()
	if _notice != null:
		_notice.visible = true

func _back_button() -> Button:
	var b := UiTheme.button("‹ Back", func(): _build_main())
	b.custom_minimum_size = Vector2(130, 42)
	BrassPlate.dress(b, false)
	b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	return b

## `players`: which entry of MatchSetup.SIDES it opens with. `bots`: two scripted bots to watch, and no model. `war`: they are
## Warlords, and the match begins at war (docs/warlord.md).
func _open_setup(spectate: bool, players: int = 0, bots: bool = false, war: bool = false, faction: String = "") -> void:
	_clear_page()
	var s := MatchSetup.new()
	s.spectate_preset = spectate
	s.sides_preset = players
	s.bots_preset = bots
	s.war_preset = war
	s.faction_preset = faction
	s.start.connect(func(cfg): start.emit(cfg))
	s.back.connect(_build_main)
	_pages.add_child(s)


func open_match_setup(faction: String) -> void:
	_open_setup(false, 0, false, false, faction)

## Phone landing page enters the same model and order setup used by desktop Spectate.
func open_coach_setup() -> void:
	_open_setup(true)

func _open_online(first: String) -> void:
	_clear_page()
	var o := OnlineMenu.new()
	o.first_page = first
	o.back.connect(_build_main)
	o.start_online.connect(func(client, me): start_online.emit(client, me))
	_pages.add_child(o)

func _open_credits() -> void:
	_clear_page()
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", BrassPlate.panel())
	p.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	p.offset_left = 140
	p.offset_right = -140
	p.offset_top = 70
	p.offset_bottom = -70
	_pages.add_child(p)
	var v := VBoxContainer.new()
	p.add_child(v)
	v.add_child(BrassPlate.heading("Credits", 34, Art.CYAN))
	var txt := RichTextLabel.new()
	txt.size_flags_vertical = Control.SIZE_EXPAND_FILL
	txt.add_theme_font_size_override("normal_font_size", UiTheme.FS_MONO)
	var mono := UiTheme.mono_font()
	if mono:
		txt.add_theme_font_override("normal_font", mono)
	txt.text = Credits.text()
	txt.selection_enabled = true
	v.add_child(txt)
	v.add_child(_back_button())

func _set_rain(on: bool) -> void:
	if _art:
		_art.rain = on
	elif _backdrop is WorldView:
		(_backdrop as WorldView).set_rain(on)

func _open_settings() -> void:
	_clear_page()
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", BrassPlate.panel())
	# sized by its content (grows both ways from the centre)
	p.custom_minimum_size = Vector2(580, 0)
	p.set_anchors_preset(Control.PRESET_CENTER)
	p.grow_horizontal = Control.GROW_DIRECTION_BOTH
	p.grow_vertical = Control.GROW_DIRECTION_BOTH
	_pages.add_child(p)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	p.add_child(v)
	v.add_child(BrassPlate.heading("Settings", 30, Art.CYAN))
	for bus in ["Master", "Music", "SFX", "Ambience"]:
		var h := HBoxContainer.new()
		var l := UiTheme.label(bus, UiTheme.FS_BODY)
		l.custom_minimum_size = Vector2(130, 0)
		h.add_child(l)
		var sl := HSlider.new()
		sl.min_value = 0.0
		sl.max_value = 1.0
		sl.step = 0.05
		sl.value = AudioManager.get_volume(bus)
		sl.custom_minimum_size = Vector2(320, 28)
		sl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		if bus == "Music" and "--no-music" in OS.get_cmdline_user_args():
			sl.value = 0.0
			sl.editable = false
		sl.value_changed.connect(func(val): AudioManager.save_volume(bus, val))
		h.add_child(sl)
		v.add_child(h)
	var snd := CheckBox.new()
	snd.text = "New battle sounds (off = the earlier ones)"
	snd.button_pressed = AudioManager.new_sounds_wanted()
	snd.toggled.connect(func(on): Settings.save_value("audio", "new_sounds", on); AudioManager.use_new_sounds(on))
	v.add_child(snd)
	var cb := CheckBox.new()
	cb.text = "Units drawn with asset sprites (off = procedural 3D models)"
	cb.button_pressed = Art.use_unit_sprites
	cb.toggled.connect(func(on): Art.use_unit_sprites = on; Settings.save_value("render", "unit_sprites_v2", on))
	v.add_child(cb)
	var motion := CheckBox.new()
	motion.name = "ReduceMotion"
	motion.text = "Reduce motion on the start screen (show stills)"
	motion.button_pressed = Settings.get_value("render", "reduce_motion", false)
	motion.toggled.connect(func(on): Settings.save_value("render", "reduce_motion", on))
	v.add_child(motion)
	var rain := CheckBox.new()
	rain.text = "Rain"
	rain.button_pressed = Settings.get_value("render", "rain", true)
	rain.toggled.connect(func(on): Settings.save_value("render", "rain", on); _set_rain(on))
	v.add_child(rain)
	var patter := CheckBox.new()
	patter.name = "RainSound"
	patter.text = "Sound of rain, softly, while it rains in a match"
	patter.button_pressed = AudioManager.rain_wanted()
	patter.disabled = not rain.button_pressed
	patter.toggled.connect(func(on): Settings.save_value("audio", "rain", on); AudioManager.use_rain(on))
	rain.toggled.connect(func(on): patter.disabled = not on)
	v.add_child(patter)
	if Mats.rd:                          # a graphics card that cannot do it is not offered it
		var modern := CheckBox.new()
		modern.name = "NewGraphics"
		modern.text = "New graphics: the city at night, wrecks and ruins (off = the first look; from the next match on)"
		modern.button_pressed = Look.wants_new()
		v.add_child(modern)
		var look := CheckBox.new()
		look.text = "First look only: ink outlines, light pools, battle marks (from the next match on)"
		look.disabled = modern.button_pressed
		modern.toggled.connect(func(on): Settings.save_value("render", "foundry", on); Look.from_next_world(); look.disabled = on)
		look.button_pressed = Settings.get_value("render", "lookdev", true)
		look.toggled.connect(func(on): Settings.save_value("render", "lookdev", on); Look.from_next_world())
		v.add_child(look)
	v.add_child(Settings.render_scale_row(UiTheme.label("3D resolution", 15)))
	if Updater.available() or Updater.override_url() != "":
		var upd := CheckBox.new()
		upd.text = "Check for a newer version when the game starts"
		upd.tooltip_text = "One request to neonbrass.statechange.ai per launch, with no identifiers. Nothing installs until you click Update."
		upd.button_pressed = Updater.enabled_in_settings()
		upd.toggled.connect(func(on): Settings.save_value("updates", "check", on))
		v.add_child(upd)
	v.add_child(VoiceSettings.new())
	v.add_child(_back_button())

# ---------------------------------------------------------------------------
# Updates (#104, docs/downloads.md): a notice with Update and Later; nothing installs until the click.
# ---------------------------------------------------------------------------

func _check_for_update() -> void:
	if OS.has_feature("template") and not OS.has_feature("web"):
		var kept := Updater.InstallFiles.take_notice(Updater.install_dir())
		if kept != "":
			var box := _notice_box()
			box.add_child(_notice_text(kept))
			box.add_child(UiTheme.button("Dismiss", func(): _hide_notice()))
			return
	if OS.has_feature("windows") and OS.has_feature("template"):
		Updater.clear_leftover(OS.get_executable_path().get_base_dir())
	if not Updater.should_check():
		return
	var r: Dictionary = await Updater.check()
	if not is_inside_tree():
		return
	if not r.get("update", false):
		var problem := Updater.player_check_error(r)
		if problem != "":
			var notice := _notice_box()
			notice.add_child(_notice_text(problem))
			notice.add_child(UiTheme.button("Dismiss", func(): _hide_notice()))
		return
	_update = r
	_show_notice()
	# Tests only: NB_UPDATE_AUTOPILOT=update presses the same button after a moment.
	if Updater.override_url() != "" and OS.get_environment("NB_UPDATE_AUTOPILOT") == "update":
		await get_tree().create_timer(1.5).timeout
		if is_inside_tree() and not _update_busy:
			_start_update()

func _notice_box() -> VBoxContainer:
	if _notice == null:
		_notice = PanelContainer.new()
		_notice.name = "UpdateNotice"
		_notice.add_theme_stylebox_override("panel", BrassPlate.panel(Art.MAGENTA.darkened(0.2)))
		_notice.set_anchors_preset(Control.PRESET_TOP_RIGHT)
		_notice.grow_horizontal = Control.GROW_DIRECTION_BEGIN
		_notice.offset_left = -440
		_notice.offset_right = -24
		_notice.offset_top = 88
		_notice.custom_minimum_size = Vector2(416, 0)
		add_child(_notice)
	for c in _notice.get_children():
		c.queue_free()
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	_notice.add_child(v)
	_notice.visible = true
	return v

func _notice_text(text: String, color: Color = Art.TEXT) -> Label:
	var l := UiTheme.label(text, UiTheme.FS_BODY, color)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size = Vector2(392, 0)
	return l

func _show_notice() -> void:
	var v := _notice_box()
	v.add_child(UiTheme.neon_label("UPDATE AVAILABLE", 20, Art.MAGENTA))
	v.add_child(_notice_text("Neon Brass v%s is ready. You have %s." % [str(_update.version), Updater.version_label()]))
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 10)
	var yes := UiTheme.button("Update", func(): _start_update(), "Download v%s, check it, install it and restart" % str(_update.version))
	yes.name = "UpdateButton"
	yes.custom_minimum_size = Vector2(130, 40)
	BrassPlate.dress(yes, false)
	h.add_child(yes)
	var later := UiTheme.button("Later", func(): _hide_notice(), "Ask again next time the game starts")
	later.name = "LaterButton"
	later.custom_minimum_size = Vector2(110, 40)
	BrassPlate.dress(later, false)
	h.add_child(later)
	v.add_child(h)

func _hide_notice() -> void:
	if _notice != null:
		_notice.queue_free()
		_notice = null
	_update = {}

func _start_update() -> void:
	if _update_busy or _update.is_empty():
		return
	_update_busy = true
	_update_cancel = false
	var v := _notice_box()
	v.add_child(UiTheme.neon_label("UPDATING", 20, Art.MAGENTA))
	var status := _notice_text("Downloading…")
	v.add_child(status)
	var bar := ProgressBar.new()
	bar.min_value = 0
	bar.max_value = 100
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(392, 14)
	v.add_child(bar)
	var cancel := UiTheme.button("Cancel", func(): _update_cancel = true)
	cancel.custom_minimum_size = Vector2(110, 36)
	cancel.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	v.add_child(cancel)
	var on_progress := func(done: int, total: int) -> void:
		if is_instance_valid(status):
			status.text = "Downloading… %d of %d MB" % [done >> 20, total >> 20]
			bar.value = 100.0 * float(done) / float(maxi(1, total))
	var cb_cancel := func() -> bool: return _update_cancel
	var d: Dictionary = await Updater.download(_update.file, on_progress, cb_cancel)
	if not is_inside_tree():
		return
	var res: Dictionary = d
	if d.ok:
		status.text = "Installing…"
		cancel.disabled = true
		res = await Updater.install(d.path, _update.file)
		DirAccess.remove_absolute(d.path)
	if res.ok:
		status.text = "Restarting…"
		await get_tree().create_timer(0.4).timeout
		res.restart.call(true)
		GameExit.request(get_tree())
		return
	_update_busy = false
	_show_update_failure(str(res.error))

func _show_update_failure(why: String) -> void:
	var v := _notice_box()
	v.add_child(UiTheme.neon_label("UPDATE FAILED", 20, Art.MAGENTA))
	v.add_child(_notice_text(why))
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 10)
	var open := UiTheme.button("Open download page", func(): OS.shell_open(Updater.DOWNLOAD_PAGE), "Download the new version in your browser")
	open.name = "DownloadPageButton"
	open.custom_minimum_size = Vector2(190, 40)
	h.add_child(open)
	var ok := UiTheme.button("Dismiss", func(): _hide_notice())
	ok.custom_minimum_size = Vector2(110, 40)
	h.add_child(ok)
	v.add_child(h)

func _music_switch() -> void:
	var b := UiTheme.button("", Callable())
	b.name = "MusicSwitch"
	BrassPlate.dress(b, false)
	b.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	b.offset_left = -246
	b.offset_right = -24
	b.offset_top = 22
	b.offset_bottom = 76
	b.focus_mode = Control.FOCUS_ALL
	b.disabled = "--no-music" in OS.get_cmdline_user_args()
	b.pressed.connect(func():
		var bus := "Master" if AudioManager.get_volume("Master") == 0.0 else "Music"
		var level := 1.0 if bus == "Master" else AudioManager.MUSIC_DEFAULT
		var restore := float(Settings.get_value("audio", bus + "_before_mute", level))
		AudioManager.save_volume(bus, restore if AudioManager.get_volume(bus) == 0.0 else 0.0)
		_music_label(b))
	_pages.add_child(b)
	_music_label(b)

func _music_label(b: Button) -> void:
	if b.disabled:
		b.text = "Music off"
		b.tooltip_text = "Started with --no-music"
	elif AudioManager.get_volume("Master") == 0.0:
		b.text = "Sound off · Unmute"
		b.tooltip_text = "Restore the master volume for all sounds. Music keeps its own setting."
	else:
		var on := AudioManager.get_volume("Music") > 0.001
		b.text = "Music on" if on else "Music off"
		b.tooltip_text = "Mute music" if on else "Turn music on"
