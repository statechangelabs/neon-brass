class_name MainMenu
extends Control
## Title screen: in the new look over a painted city in which a warship burns (TitleArt), in the first look over a slowly
## drifting night-city backdrop.
## Emits start(config) for Quick Battle / Spectate; opens MatchSetup, Credits, Settings.

signal start(config: Dictionary)
signal start_online(client: OnlineClient, me: Dictionary)   # Play Online (docs/online.md): the server started a match
signal quit

var _backdrop: Node3D
var _art: TitleArt                # the painted page of the new look; then there is no _backdrop
var _shade: ColorRect
var _pages: Control
var _main: VBoxContainer
var _t := 0.0
var _update: Dictionary = {}      # Updater.check() result when a newer version exists (#104)
var _notice: PanelContainer
var _update_busy := false
var updates := preload("res://runner/update_session.gd").new()
var _status: Label
var _bar: ProgressBar
var _cancel: Button

func _ready() -> void:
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
	AudioManager.music("menu")
	AudioManager.ambience(["city"])
	_check_for_update()

func _build_backdrop() -> void:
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
	if _backdrop:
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
	v.position = Vector2(110, 140)
	v.size = Vector2(560, 640)
	v.add_theme_constant_override("separation", 12)
	_pages.add_child(v)
	var title := UiTheme.neon_label("NEON BRASS", 78, Art.MAGENTA)
	v.add_child(title)
	var sub := UiTheme.neon_label("HACKERS  vs  CORPORATE SUITS", UiTheme.FS_SUBTITLE, Art.CYAN)
	v.add_child(sub)
	var tag := UiTheme.label("A steam-and-neon real-time strategy duel. Humans and AIs share one action space.", UiTheme.FS_TAGLINE, Art.TEXT)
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
	var title := BrassTitle.make("NEON\nBRASS", 158)
	title.position = Vector2(66, 26)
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

func _show_version() -> void:
	var ver := UiTheme.label("%s · Godot %s" % [Updater.version_label(), Engine.get_version_info().string], UiTheme.FS_SMALL, Art.TEXT_DIM)
	ver.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	ver.offset_left = -360
	ver.offset_top = -32
	ver.offset_right = -16
	ver.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_pages.add_child(ver)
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
func _open_setup(spectate: bool, players: int = 0, bots: bool = false, war: bool = false) -> void:
	_clear_page()
	var s := MatchSetup.new()
	s.spectate_preset = spectate
	s.sides_preset = players
	s.bots_preset = bots
	s.war_preset = war
	s.start.connect(func(cfg): start.emit(cfg))
	s.back.connect(_build_main)
	_pages.add_child(s)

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
	else:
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
	v.add_theme_constant_override("separation", 12)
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
		sl.value_changed.connect(func(val): AudioManager.set_volume(bus, val); Settings.save_value("audio", bus, val))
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
	v.add_child(Settings.render_scale_row())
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

func _check_for_update(retry := false) -> void:
	if not retry and Updater.available():
		# Confirmation belongs to the installed game after this menu has appeared.
		await get_tree().process_frame
		if not is_inside_tree():
			return
		var attempt := preload("res://runner/update_attempt.gd").new(Updater.install_dir())
		var result := attempt.confirm(Updater.current_version())
		if not result.is_empty():
			_result_notice(result.message, result.retry)
			return
		var kept := Updater.InstallFiles.take_notice(Updater.install_dir())
		if kept != "":
			var box := _notice_box()
			box.add_child(_notice_text(kept))
			box.add_child(UiTheme.button("Dismiss", func(): _hide_notice()))
			return
	if OS.has_feature("windows") and OS.has_feature("template"):
		Updater.clear_leftover(OS.get_executable_path().get_base_dir())
	if not retry and not Updater.should_check():
		return
	var r: Dictionary = await Updater.check()
	if not is_inside_tree() or not r.get("update", false):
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
		_notice.offset_top = 24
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
	v.add_child(_notice_text("Neon Brass %s is available." % _update.version))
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
	var v := _notice_box()
	_status = _notice_text("Downloading…")
	v.add_child(_status)
	_bar = ProgressBar.new()
	_bar.show_percentage = false
	_bar.custom_minimum_size = Vector2(392, 14)
	v.add_child(_bar)
	_cancel = UiTheme.button("Cancel", func(): updates.allow_play())
	v.add_child(_cancel)
	if not updates.progress.is_connected(_progress):
		updates.progress.connect(_progress)
		updates.preparing.connect(_preparing)
	var result := await updates.begin(_update, true)
	if not is_inside_tree():
		return
	_update_busy = false
	if result.ok:
		_status.text = "Restarting Neon Brass…"
		return
	_pages.show()
	if result.get("cancelled", false):
		_hide_notice()
	else:
		_show_update_failure(result.error)

func _progress(done: int, total: int) -> void:
	_status.text = "Downloading… %d of %d MB." % [done >> 20, total >> 20]
	_bar.value = 100.0 * done / maxi(1, total)

func _preparing() -> void:
	_pages.hide()
	_cancel.disabled = true
	_status.text = "Checking the update…"

func _result_notice(message: String, retry: bool) -> void:
	var box := _notice_box()
	box.add_child(_notice_text(message))
	if retry:
		box.add_child(UiTheme.button("Retry", func():
			_hide_notice()
			_check_for_update(true)))
	box.add_child(UiTheme.button("Dismiss", _hide_notice))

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
