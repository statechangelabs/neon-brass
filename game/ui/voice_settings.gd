class_name VoiceSettings
extends VBoxContainer
## Settings page section for voice orders (docs/voice.md): which engine the game will use, microphone input
## (opt-in; it starts with the game, see MicInput), the speech model (pick, download with size and progress, delete)
## and whether whisper.cpp is installed.

var models := VoiceModels.new()
var _status: Label
var _pick: OptionButton
var _dl: Button
var _del: Button
var _bar: ProgressBar
var _note: Label
var _mic: CheckBox
var _restart: Button


func _ready() -> void:
	add_theme_constant_override("separation", 6)
	add_child(UiTheme.label("VOICE ORDERS  (coached matches: speak your live orders)", 15, Art.CYAN))
	if OS.has_feature("web"):
		add_child(UiTheme.label("Voice orders need the desktop app.", 12, Art.TEXT_DIM))
		return
	_status = UiTheme.label("", 12, Art.TEXT_DIM)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.custom_minimum_size = Vector2(540, 0)
	add_child(_status)
	var mh := HBoxContainer.new()
	mh.add_theme_constant_override("separation", 8)
	_mic = CheckBox.new()
	_mic.text = "Use the microphone (starts with the game)"
	_mic.tooltip_text = "Needed for the speech model. Off by default: on a Mac with no microphone, audio input would stop all game sound."
	_mic.button_pressed = MicInput.wanted() or MicInput.active()
	_mic.toggled.connect(func(on: bool) -> void:
		var r := MicInput.set_wanted(on)
		if not r.ok:
			_mic.set_pressed_no_signal(false)
		_refresh()
		if not r.ok:
			_note.text = str(r.error))
	mh.add_child(_mic)
	_restart = UiTheme.button("Restart now", func():
		var args := OS.get_cmdline_args()
		if not OS.get_cmdline_user_args().is_empty():
			args.append("--")
			args.append_array(OS.get_cmdline_user_args())
		OS.set_restart_on_exit(true, args)
		GameExit.request(get_tree()), "Restart the game so microphone input turns on or off.")
	mh.add_child(_restart)
	add_child(mh)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 8)
	_pick = OptionButton.new()
	for e in models.entries():
		_pick.add_item("%s · %s" % [str(e.display_name), VoiceModels.size_text(int(e.size_bytes))])
	_pick.item_selected.connect(func(i: int) -> void:
		Settings.save_value(VoiceModels.SETTINGS_SECTION, "model", str(models.entries()[i].id))
		_refresh())
	h.add_child(_pick)
	_dl = UiTheme.button("Download", func(): _download(), "Downloads the model once into the game's data folder, from a pinned URL, and checks its sha256.")
	h.add_child(_dl)
	_del = UiTheme.button("Delete", func(): _delete(), "Deletes the downloaded model. Voice falls back to macOS Dictation, or turns off.")
	h.add_child(_del)
	add_child(h)
	_bar = ProgressBar.new()
	_bar.custom_minimum_size = Vector2(540, 14)
	_bar.show_percentage = false
	_bar.visible = false
	add_child(_bar)
	_note = UiTheme.label("", 11, Art.TEXT_DIM)
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_note.custom_minimum_size = Vector2(540, 0)
	add_child(_note)
	models.progress.connect(func(_id: String, done: int, total: int) -> void:
		_bar.visible = true
		_bar.max_value = maxi(1, total)
		_bar.value = done
		_note.text = "Downloading: %d%% (%s of %s)" % [roundi(100.0 * done / maxf(1.0, total)), VoiceModels.size_text(done), VoiceModels.size_text(total)])
	_refresh()


func _refresh() -> void:
	var sel := models.selected()
	for i in models.entries().size():
		if str(models.entries()[i].id) == str(sel.get("id", "")):
			_pick.select(i)
	var have := VoiceModels.installed(sel)
	var eng := models.best_engine()
	var rt := VoiceModels.runtime_path()
	_status.text = ("Voice uses: " + str(eng.label) + ".") if str(eng.engine) != "off" else str(eng.message)
	if str(eng.engine) == "os_dictation":
		_status.text += " " + str(eng.message)
	if MicInput.startup_note != "":
		_status.text = MicInput.startup_note + "\n" + _status.text
	var ms := MicInput.status()
	_restart.visible = (ms == "next_start") or (ms == "on" and not MicInput.wanted())
	_dl.text = "Downloaded" if have else "Download (%s)" % VoiceModels.size_text(int(sel.get("size_bytes", 0)))
	_dl.disabled = have or models.busy != ""
	_del.disabled = not have or models.busy != ""
	if models.busy == "":
		_bar.visible = false
		_note.text = "Model folder: %s\nRuntime: %s\nSpeech is transcribed on this machine; no audio is sent anywhere." % [
			ProjectSettings.globalize_path(VoiceModels.VOICE_DIR),
			("whisper-server at " + rt) if rt != "" else "whisper.cpp not found. Install it with: brew install whisper-cpp"]


func _download() -> void:
	var sel := models.selected()
	_dl.disabled = true
	_del.disabled = true
	_bar.visible = true
	_bar.value = 0
	var r: Dictionary = await models.download(str(sel.get("id", "")))
	_refresh()
	if not r.ok:
		_note.text = "Download failed: " + str(r.error)


func _delete() -> void:
	var freed := VoiceModels.delete(models.selected())
	_refresh()
	_note.text = "Deleted (%s freed). %s" % [VoiceModels.size_text(freed), _note.text]
