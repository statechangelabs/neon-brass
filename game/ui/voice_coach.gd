class_name VoiceCoach
extends Node
## Voice orders for coached seats (docs/voice.md, #61). The coach talks; each finished utterance becomes the live
## order through the same path as a typed one (MatchRunner.submit_order), so it is recorded the same way.
##   * Engines, best first: the downloaded Whisper model (whisper-server on 127.0.0.1), macOS Dictation into the
##     order box (its on-device model), or off with a message (VoiceModels.choose).
##   * The mic opens only for a coached seat (`mode_of` must say "coached"), only after the player turns it on
##     (MIC button or M) or holds push-to-talk (V), and closes with stop() and at the end of the match.
##   * Audio stays in memory and goes only to the local whisper-server. Nothing is written to disk.
## GameScreen owns one when the match has a coached seat and wires the signals to the thinking cards.
## Tests and dev checks drive it without a microphone: feed() pushes 16 kHz samples, use_wav() plays a file as a
## fake microphone, and `engine` can be replaced (ScriptedEngine).

## {on, kind, text, can_download, engine}: kind is off | starting | listening | hearing | transcribing |
## dictation | error | downloading.
signal state_changed(player: int, st: Dictionary)
## Live transcript: partial text while the coach speaks, then the final text (final = true).
signal heard(player: int, text: String, final: bool)
## An utterance went out as an order: the text sent ("" = cleared) and MatchRunner.submit_order's result.
signal sent(player: int, text: String, result: Dictionary)

const _Orders = preload("res://ai/orders.gd")

var seats: Array = []                 # coached players this coach may talk to
var mode_of: Callable                 # (player) -> "benchmark" | "strategy" | "coached"
var send: Callable                    # (player, text) -> {ok, tick} | {ok: false, error}
var edit_for: Callable                # (player) -> LineEdit (the order box; macOS Dictation types into it)
var keys_enabled := false             # M toggles, hold V to talk (spectate only; GameScreen sets it)

var models: VoiceModels
var info: Dictionary = {}             # VoiceModels.choose() result
var engine: Object = null             # WhisperEngine or a stand-in with start/transcribe/stop/running
var seg := VoiceSegmenter.new()

var target := -1                      # seat the mic talks to
var on := false                       # listening (mic open, or Dictation mode)
var source := "mic"                   # mic | wav | feed
var prompt := ""
var dictation_pause_ms := 1200

var _mic_open := false
var _resampler: VoiceAudio.Resampler
var _mic_t := 0.0
var _mic_frames := 0
var _mic_loud := false
var _mic_warned := ""
var _wav: PackedFloat32Array
var _wav_rate := 16000
var _wav_pos := 0.0
var _final_queue: Array = []          # utterances waiting for the engine
var _partial_due: Variant = null      # newest partial audio not yet transcribed
var _transcribing := false
var _dict_text := ""
var _dict_changed := 0
var _ptt_held := false


func setup(p_seats: Array, p_mode_of: Callable, p_send: Callable, p_models: VoiceModels = null) -> void:
	seats = p_seats.duplicate()
	mode_of = p_mode_of
	send = p_send
	models = p_models if p_models != null else VoiceModels.new()
	prompt = models.vocab_prompt()
	refresh()


## Re-checks what is available (after a download, for instance) and updates every card.
func refresh() -> void:
	if engine == null or engine is WhisperEngine:
		info = models.best_engine()
	for p in seats:
		_emit(p)


## Test hook: use `eng` (start/transcribe/stop/running) as the Whisper engine regardless of what is installed.
func use_engine(eng: Object) -> void:
	engine = eng
	info = {"engine": "whisper", "label": "scripted engine", "message": "", "model_path": "", "runtime": ""}


## Dev/check hook: the microphone is replaced by this WAV, played in real time from when the mic turns on, then
## silence.
func use_wav(path: String) -> Dictionary:
	var r := VoiceAudio.read_wav(path)
	if r.ok:
		_wav = r.samples
		_wav_rate = int(r.rate)
		_wav_pos = 0.0
		source = "wav"
	return r


func toggle(p: int) -> Dictionary:
	if on and p == target:
		stop()
		return {"ok": true, "on": false}
	return await start(p)


## Opens the mic for coached seat `p`. Returns {"ok", "error"}; never opens anything for other seats.
func start(p: int) -> Dictionary:
	if not (p in seats) or not mode_of.is_valid() or str(mode_of.call(p)) != "coached":
		return {"ok": false, "error": "not_coached"}
	if on and target != p:
		stop()
	target = p
	var kind := str(info.get("engine", "off"))
	if kind == "off":
		_emit(p, {"kind": "error", "text": str(info.get("message", "Voice is off."))})
		return {"ok": false, "error": "voice_off"}
	if kind == "os_dictation":
		on = true
		_dict_text = ""
		_dict_changed = Time.get_ticks_msec()
		var ed: Variant = edit_for.call(p) if edit_for.is_valid() else null
		if ed is LineEdit:
			(ed as LineEdit).grab_focus()
		_emit(p, {"kind": "dictation", "text": str(info.get("message", ""))})
		return {"ok": true}
	_emit(p, {"kind": "starting", "text": "starting speech-to-text…"})
	if engine == null:
		engine = WhisperEngine.new()
	if not engine.running():
		var r: Dictionary = await engine.start(str(info.get("runtime", "")), str(info.get("model_path", "")))
		if not r.ok:
			_emit(p, {"kind": "error", "text": "Voice unavailable: " + str(r.error)})
			return {"ok": false, "error": str(r.error)}
	var m := _open_source()
	if not m.ok:
		_emit(p, {"kind": "error", "text": str(m.error)})
		return m
	on = true
	seg.reset()
	_emit(p, {"kind": "listening", "text": _listening_text()})
	return {"ok": true}


func stop() -> void:
	var was := on
	on = false
	seg.reset()
	_partial_due = null
	_close_source()
	if was and target >= 0:
		_emit(target)


func _listening_text() -> String:
	return "listening: speak, then pause to send" + ("  ·  hold V to talk, M mutes" if keys_enabled else "")


func _open_source() -> Dictionary:
	_mic_t = 0.0
	_mic_frames = 0
	_mic_loud = false
	_mic_warned = ""
	if source != "mic":
		_resampler = VoiceAudio.Resampler.new(float(_wav_rate))
		return {"ok": true}
	if OS.has_feature("web"):
		return {"ok": false, "error": "Voice orders need the desktop app."}
	if not MicInput.active():
		return {"ok": false, "error": "Microphone input is off in this session: turn it on in Settings › Voice; it starts with the game." if MicInput.status() == "off"
			else "Microphone input turns on when the game restarts."}
	var err := AudioServer.set_input_device_active(true)
	if err != OK:
		return {"ok": false, "error": "Could not open the microphone (%s). On macOS, allow it in System Settings › Privacy & Security › Microphone." % error_string(err)}
	_mic_open = true
	_resampler = VoiceAudio.Resampler.new(AudioServer.get_input_mix_rate())
	AudioServer.get_input_frames(AudioServer.get_input_frames_available())   # drop stale audio
	return {"ok": true}


func _close_source() -> void:
	if _mic_open:
		AudioServer.set_input_device_active(false)
		_mic_open = false


## Push-to-talk: records until ptt_end(), whatever the level. Opens the mic first when it is off.
func ptt_begin(p: int) -> void:
	_ptt_held = true
	if not on or target != p:
		var r: Dictionary = await start(p)
		if not r.ok:
			return
	if str(info.get("engine", "")) == "os_dictation" or not _ptt_held:
		return   # macOS Dictation has its own key; or V was already released
	_handle(seg.ptt_begin())


func ptt_end() -> void:
	_ptt_held = false
	if on:
		_handle(seg.ptt_end())


## Pushes 16 kHz mono samples as if the microphone had heard them (tests).
func feed(samples: PackedFloat32Array) -> void:
	if on and str(info.get("engine", "")) == "whisper":
		_handle(seg.push(samples))


func _unhandled_key_input(event: InputEvent) -> void:
	if not keys_enabled or seats.is_empty():
		return
	var owner := get_parent()
	if owner != null and "phone_mode" in owner and bool(owner.phone_mode):
		return
	var k := event as InputEventKey
	if k == null or k.echo:
		return
	var p: int = target if target >= 0 else int(seats[0])
	if k.keycode == KEY_M and k.pressed:
		toggle(p)
		get_viewport().set_input_as_handled()
	elif k.keycode == KEY_V:
		if k.pressed:
			ptt_begin(p)
		else:
			ptt_end()
		get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	if not on:
		return
	if str(info.get("engine", "")) == "os_dictation":
		_poll_dictation()
		return
	if source == "mic" and _mic_open:
		var n := AudioServer.get_input_frames_available()
		if n > 0:
			var frames := AudioServer.get_input_frames(n)
			var mono := VoiceAudio.to_mono(frames)
			_mic_frames += mono.size()
			if not _mic_loud:
				for i in range(0, mono.size(), 64):
					if absf(mono[i]) > 1e-6:
						_mic_loud = true
						break
			_handle(seg.push(_resampler.process(mono)))
		_mic_t += delta
		_check_permission()
	elif source == "wav":
		# real time: the clip, then silence so the pause ends the utterance
		var want := int(delta * _wav_rate)
		var chunk := PackedFloat32Array()
		chunk.resize(want)
		for i in want:
			var at := int(_wav_pos) + i
			chunk[i] = _wav[at] if at < _wav.size() else 0.0
		_wav_pos += want
		_handle(seg.push(_resampler.process(chunk)))


## macOS asks for microphone permission the first time; until it is granted the input gives nothing (or silence).
func _check_permission() -> void:
	if _mic_t < 2.5 or _mic_loud or target < 0:
		return
	var why := "waiting" if _mic_frames == 0 else "silent"
	if why == _mic_warned:
		return
	_mic_warned = why
	_emit(target, {"kind": "error", "text":
		"Waiting for microphone access: answer the macOS prompt, or allow it in System Settings › Privacy & Security › Microphone." if why == "waiting"
		else "The microphone sends only silence: macOS may have blocked it. Allow it in System Settings › Privacy & Security › Microphone, then turn the mic off and on."})


func _handle(events: Array) -> void:
	for e in events:
		match str(e.type):
			"start":
				_emit(target, {"kind": "hearing", "text": "hearing you…"})
			"partial":
				_partial_due = e.audio
			"end":
				_partial_due = null
				_final_queue.append(e.audio)
			"discard":
				_emit(target, {"kind": "listening", "text": _listening_text()})
	_pump()


## One request at a time: a final utterance first, else the newest partial.
func _pump() -> void:
	if _transcribing or engine == null:
		return
	if not _final_queue.is_empty():
		var audio: PackedFloat32Array = _final_queue.pop_front()
		_transcribing = true
		_emit(target, {"kind": "transcribing", "text": "transcribing…"})
		var r: Dictionary = await engine.transcribe(audio, prompt, true)
		_transcribing = false
		_final(r)
		_pump()
	elif _partial_due != null:
		var audio2: PackedFloat32Array = _partial_due
		_partial_due = null
		_transcribing = true
		var r2: Dictionary = await engine.transcribe(audio2, prompt, false)
		_transcribing = false
		if r2.ok and str(r2.text) != "" and seg.speaking:
			heard.emit(target, str(r2.text), false)
		_pump()


func _final(r: Dictionary) -> void:
	var p := target
	if not r.ok:
		_emit(p, {"kind": "error", "text": "Transcription failed: " + str(r.error)})
		return
	var text := str(r.text).strip_edges()
	if text == "":
		heard.emit(p, "", true)
		_emit(p, {"kind": "listening" if on else "off", "text": "didn't catch that. " + _listening_text() if on else ""})
		return
	_deliver(p, text)
	if on:
		_emit(p, {"kind": "listening", "text": _listening_text()})


## An utterance becomes the order. "Clear order" / "cancel the order" withdraws it, like the Clear button.
func _deliver(p: int, text: String) -> void:
	var order := "" if is_clear_command(text) else _Orders.clean(text, _Orders.ORDER_MAX_CHARS)
	var res: Dictionary = send.call(p, order) if send.is_valid() else {"ok": false, "error": "no_runner"}
	if bool(res.get("ok", false)):
		heard.emit(p, text, true)
	else:
		heard.emit(p, "%s  (not sent: %s)" % [text, str(res.get("error", "?"))], false)
	sent.emit(p, order, res)


static func is_clear_command(text: String) -> bool:
	var t := RegEx.create_from_string("[^a-z ]").sub(text.to_lower(), "", true).strip_edges()
	return RegEx.create_from_string("^(clear|cancel|withdraw)( the| that| my)?( last)?( order| orders)?$").search(t) != null


## macOS Dictation types into the order box; a pause in the typing sends it.
func _poll_dictation() -> void:
	var ed: Variant = edit_for.call(target) if edit_for.is_valid() else null
	if not (ed is LineEdit):
		return
	var le := ed as LineEdit
	var now := Time.get_ticks_msec()
	if le.text != _dict_text:
		_dict_text = le.text
		_dict_changed = now
		if _dict_text.strip_edges() != "":
			heard.emit(target, _dict_text.strip_edges(), false)
		return
	if _dict_text.strip_edges() == "" or now - _dict_changed < dictation_pause_ms:
		return
	if DisplayServer.has_feature(DisplayServer.FEATURE_IME) and DisplayServer.ime_get_text() != "":
		return   # Dictation is still composing
	var text := _dict_text.strip_edges()
	le.text = ""
	_dict_text = ""
	_deliver(target, text)


## The card's action button: "download" the speech model, or turn on "mic" input (from the next start).
func do_action(action: String) -> void:
	if action == "mic":
		var r := MicInput.set_wanted(true)
		refresh()
		for p in seats:
			_emit(p, {"kind": "error" if not r.ok else "starting", "text": str(r.error) if not r.ok
				else "Microphone input turns on the next time the game starts (%s)." % str(r.get("device", "default input"))})
	elif action == "download":
		await download_model()


func download_model() -> void:
	var e := models.selected()
	if e.is_empty() or models.busy != "":
		return
	var cb := func(_id: String, done: int, total: int) -> void:
		for p in seats:
			_emit(p, {"kind": "downloading", "text": "downloading %s: %d%% (%s of %s)" % [str(e.get("display_name", "speech model")).get_slice(" (", 0),
				roundi(100.0 * done / maxf(1.0, total)), VoiceModels.size_text(done), VoiceModels.size_text(total)]})
	models.progress.connect(cb)
	var r: Dictionary = await models.download(str(e.id))
	models.progress.disconnect(cb)
	refresh()
	if not r.ok:
		for p in seats:
			_emit(p, {"kind": "error", "text": "Download failed: " + str(r.error)})


func _emit(p: int, extra: Dictionary = {}) -> void:
	if p < 0:
		return
	var kind := str(info.get("engine", "off"))
	var e := models.selected() if models else {}
	var st := {"on": on and p == target, "kind": "off", "engine": kind, "label": str(info.get("label", "")),
		"text": str(info.get("message", "")) if kind != "whisper" else "voice: " + str(info.get("label", "")) + ". M or the MIC button turns it on" + (", hold V to talk" if keys_enabled else ""),
		"action": "", "action_label": ""}
	if MicInput.startup_note != "":
		st.text = MicInput.startup_note + " " + st.text
	if kind != "whisper" and not OS.has_feature("web") and models.busy == "" and not (engine != null and not (engine is WhisperEngine)):
		if not e.is_empty() and not VoiceModels.installed(e):
			st.action = "download"
			st.action_label = "Get speech model (%s)" % VoiceModels.size_text(int(e.get("size_bytes", 0)))
		elif MicInput.status() == "off" and VoiceModels.runtime_path() != "":
			st.action = "mic"
			st.action_label = "Use the microphone (from next start)"
	st.merge(extra, true)
	state_changed.emit(p, st)


func _exit_tree() -> void:
	stop()
	if engine != null and engine.has_method("stop"):
		engine.stop()


## A stand-in engine for tests and the UI check: returns scripted transcripts (partials grow word by word).
class ScriptedEngine extends RefCounted:
	var texts: Array = []
	var calls: Array = []    # [{"final", "samples"}]
	var busy := false
	var _partials := 0

	func _init(p_texts: Array = []) -> void:
		texts = p_texts.duplicate()

	func running() -> bool:
		return true

	func start(_runtime: String, _model: String) -> Dictionary:
		return {"ok": true, "error": ""}

	func stop() -> void:
		pass

	func transcribe(samples: PackedFloat32Array, _prompt: String = "", final: bool = true) -> Dictionary:
		calls.append({"final": final, "samples": samples.size()})
		var tree := Engine.get_main_loop() as SceneTree
		if tree:
			await tree.process_frame
		var next := str(texts[0]) if not texts.is_empty() else ""
		if not final:
			_partials += 1
			var words := next.split(" ")
			var part := WhisperEngine.clean_text(" ".join(words.slice(0, mini(words.size(), _partials * 2))))
			return {"ok": true, "text": (part + "…") if part != "" else "", "ms": 1, "error": ""}
		_partials = 0
		if not texts.is_empty():
			texts.pop_front()
		return {"ok": true, "text": WhisperEngine.clean_text(next), "ms": 1, "error": ""}
