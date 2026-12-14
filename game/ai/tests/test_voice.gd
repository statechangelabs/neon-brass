extends RefCounted
## Voice orders (docs/voice.md, #61), headless and offline: audio helpers, the pause detector, transcript cleanup,
## the catalog (pinned URL + checksum), download / checksum / delete against the in-process mock server, the engine
## choice and its fallbacks ("no model"), and the order path from a transcript: a scripted speech-to-text engine
## stands in for Whisper, and its text must reach a coached seat through MatchRunner.submit_order and be recorded in
## prompt_meta like a typed order. Benchmark and strategy seats never open the microphone.

const Runner = preload("res://runner/match_runner.gd")
const Mock = preload("res://ai/tests/mock_llm_server.gd")
const Orders = preload("res://ai/orders.gd")
const Coach = preload("res://ui/voice_coach.gd")

const R := 16000


class StubClient extends RefCounted:
	var backend := "stub"
	var model := "stub"
	var native_tools := true
	var hybrid_prompt := false
	var extra := {}
	var calls: Array = []

	func probe() -> Dictionary:
		return {"ok": true}

	func chat(messages: Array, _tools: Array, _opts: Dictionary) -> Dictionary:
		calls.append(messages.duplicate(true))
		return {"ok": true, "content": "PLAN: holding.", "thinking": "",
			"tool_calls": [{"name": "wait", "arguments": {"ticks": 200}}], "tokens": {}}


## `ms` of a voice-like tone (amplitude-modulated 180 Hz) or of quiet room noise.
static func _tone(ms: int, amp: float = 0.25) -> PackedFloat32Array:
	var n := ms * R / 1000
	var s := PackedFloat32Array()
	s.resize(n)
	for i in n:
		var t := float(i) / R
		s[i] = amp * sin(TAU * 180.0 * t) * (0.6 + 0.4 * sin(TAU * 4.0 * t))
	return s


static func _quiet(ms: int, amp: float = 0.002) -> PackedFloat32Array:
	var n := ms * R / 1000
	var s := PackedFloat32Array()
	s.resize(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for i in n:
		s[i] = rng.randf_range(-amp, amp)
	return s


static func _cat(parts: Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for p in parts:
		out.append_array(p)
	return out


static func _types(evs: Array) -> Array:
	return evs.map(func(e): return str(e.type))


func _wait(cond: Callable, frames: int = 600) -> bool:
	var tree := Engine.get_main_loop() as SceneTree
	for i in frames:
		if cond.call():
			return true
		await tree.process_frame
	return cond.call()


func run(t) -> bool:
	_audio(t)
	_segmenter(t)
	_text(t)
	_catalog_and_choice(t)
	await _download(t)
	await _order_path(t)
	return true


# --- audio helpers ----------------------------------------------------------------------------------------------------
func _audio(t) -> void:
	var s := _tone(500)
	var wav := VoiceAudio.wav_bytes(s)
	t.eq(wav.size(), 44 + s.size() * 2, "WAV = 44-byte header + 16-bit samples")
	t.eq(wav.slice(0, 4).get_string_from_ascii() + wav.slice(8, 12).get_string_from_ascii(), "RIFFWAVE", "RIFF/WAVE header")
	t.eq(wav.decode_u32(24), 16000, "WAV sample rate 16 kHz")
	var p := "user://test_voice_roundtrip.wav"
	var f := FileAccess.open(p, FileAccess.WRITE)
	f.store_buffer(wav)
	f.close()
	var back := VoiceAudio.read_wav(p)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
	t.check(back.ok and int(back.rate) == 16000 and back.samples.size() == s.size(), "WAV round trip keeps rate and length")
	t.check(back.ok and absf(back.samples[1234] - s[1234]) < 0.001, "WAV round trip keeps the samples")
	t.eq(VoiceAudio.to_mono(PackedVector2Array([Vector2(0.5, -0.5), Vector2(0.2, 0.4)])), PackedFloat32Array([0.0, 0.3]), "stereo to mono averages")
	t.check(absf(VoiceAudio.rms(PackedFloat32Array([0.5, -0.5, 0.5, -0.5])) - 0.5) < 1e-6, "rms")
	# 48 kHz -> 16 kHz: a third of the samples, same in one piece or in odd-sized chunks
	var src := PackedFloat32Array()
	src.resize(48000)
	for i in src.size():
		src[i] = sin(TAU * 300.0 * i / 48000.0) * 0.5
	var whole := VoiceAudio.Resampler.new(48000.0).process(src)
	t.check(absi(whole.size() - 16000) <= 2, "48 kHz -> 16 kHz gives a third of the samples (%d)" % whole.size())
	var rs := VoiceAudio.Resampler.new(48000.0)
	var chunked := PackedFloat32Array()
	var off := 0
	for n in [1000, 737, 4096, 13, 20000]:
		chunked.append_array(rs.process(src.slice(off, off + n)))
		off += n
	chunked.append_array(rs.process(src.slice(off)))
	t.check(absi(chunked.size() - whole.size()) <= 1 and absf(chunked[5000] - whole[5000]) < 1e-4, "chunked resampling matches one-piece")
	var r441 := VoiceAudio.Resampler.new(44100.0).process(_quiet(1000).duplicate())
	t.check(r441.size() < 16000, "a 16 kHz clip through a 44.1 kHz resampler shrinks (sanity)")


# --- pause detector ---------------------------------------------------------------------------------------------------
func _segmenter(t) -> void:
	var sg := VoiceSegmenter.new()
	var evs := sg.push(_cat([_quiet(1000), _tone(1500), _quiet(1200)]))
	var ty := _types(evs)
	t.eq(ty.filter(func(x): return x != "partial"), ["start", "end"], "speech then a pause: one utterance")
	t.check(ty.count("partial") >= 1, "partials while speaking (%d)" % ty.count("partial"))
	var end: Dictionary = evs.filter(func(e): return str(e.type) == "end").front() if ty.has("end") else {}
	var ms := int(end.get("ms", 0))
	t.check(ms >= 1500 and ms <= 2200, "utterance keeps the speech plus pre-roll and a short tail (%d ms)" % ms)
	# a 300 ms gap inside speech does not split it; the pause has to last pause_ms
	sg = VoiceSegmenter.new()
	evs = sg.push(_cat([_quiet(600), _tone(700), _quiet(300), _tone(700), _quiet(600)]))
	t.eq(_types(evs).filter(func(x): return x != "partial"), ["start"], "300 ms gap: still speaking, and 600 ms of quiet is not yet a pause")
	evs = sg.push(_quiet(400))
	t.eq(_types(evs).filter(func(x): return x != "partial"), ["end"], "the pause ends it after 800 ms")
	# a click is discarded
	sg = VoiceSegmenter.new()
	evs = sg.push(_cat([_quiet(800), _tone(120, 0.5), _quiet(1200)]))
	t.eq(_types(evs), ["start", "discard"], "a 120 ms click is too short to be an order")
	# quiet room noise never starts anything
	sg = VoiceSegmenter.new()
	t.eq(sg.push(_quiet(3000, 0.006)), [], "room noise alone never starts an utterance")
	# push-to-talk records silence too and ends on release
	sg = VoiceSegmenter.new()
	sg.push(_quiet(500))
	t.eq(_types(sg.ptt_begin()), ["start"], "PTT starts at once")
	sg.push(_cat([_quiet(400), _tone(600), _quiet(1200)]))
	evs = sg.ptt_end()
	t.eq(_types(evs), ["end"], "PTT: the pause does not end it; the release does")
	t.check(not evs.is_empty() and int(evs[0].ms) >= 2200, "PTT keeps everything until release")
	# long speech is cut at max_ms
	sg = VoiceSegmenter.new()
	sg.max_ms = 3000
	evs = sg.push(_tone(4000))
	t.check(_types(evs).has("end"), "an utterance is cut at max_ms")


# --- transcript cleanup -----------------------------------------------------------------------------------------------
func _text(t) -> void:
	t.eq(WhisperEngine.clean_text(" Pull back to the turrets.\n"), "Pull back to the turrets.", "trim")
	t.eq(WhisperEngine.clean_text("[BLANK_AUDIO]"), "", "non-speech tag only -> nothing")
	t.eq(WhisperEngine.clean_text(" (wind blowing) Attack now! [MUSIC]"), "Attack now!", "tags removed")
	t.eq(WhisperEngine.clean_text("Thank you."), "", "stock phrase on silence -> nothing")
	t.eq(WhisperEngine.clean_text("\"Hold the bridge.\""), "Hold the bridge.", "stray quotes")
	t.check(Coach.is_clear_command("Clear the order."), "'Clear the order.' clears")
	t.check(Coach.is_clear_command("cancel"), "'cancel' clears")
	t.check(not Coach.is_clear_command("Clear the masts in the middle."), "an order that starts with clear is an order")
	var mp := WhisperEngine.multipart(VoiceAudio.wav_bytes(_tone(100)), {"prompt": "masts", "response_format": "json"}, "BND")
	var head := mp.slice(0, 200).get_string_from_ascii()
	t.check(head.begins_with("--BND\r\nContent-Disposition: form-data; name=\"prompt\"\r\n\r\nmasts\r\n"), "multipart: fields first")
	var tail := mp.slice(mp.size() - 11).get_string_from_ascii()
	t.eq(tail, "\r\n--BND--\r\n", "multipart: closing boundary")


# --- catalog, dictation probe, engine choice --------------------------------------------------------------------------
func _catalog_and_choice(t) -> void:
	var vm := VoiceModels.new()
	var e := vm.find(vm.default_id())
	t.check(not e.is_empty(), "catalog default exists")
	t.check(str(e.get("sha256", "")).length() == 64, "default model has a sha256")
	t.check(int(e.get("size_bytes", 0)) > 10000000 and int(e.get("size_bytes", 0)) < 400000000, "default model is tens to a few hundred MB")
	var u := vm.url(e)
	t.check(RegEx.create_from_string("/resolve/[0-9a-f]{40}/").search(u) != null and u.begins_with("https://"), "URL pinned to a revision: " + u)
	t.check(VoiceModels.path_of(e).begins_with("user://voice/"), "model lives in the user data folder")
	for x in vm.entries():
		t.check(str(x.get("licence", "")) != "" and str(x.get("sha256", "")).length() == 64, "entry %s has licence and checksum" % x.id)
	t.check(vm.vocab_prompt().contains("masts"), "vocabulary prompt has game words")

	var defaults := """{
    "de-DE" =     {
        "Auto Punctuation" = 1;
        Installed = 0;
    };
    "en-US" =     {
        "Auto Punctuation" = 1;
        Installed = 1;
        "On Device Search" = 1;
    };
}"""
	t.eq(VoiceModels.parse_dictation_status(defaults, "en_US").locale, "en-US", "dictation: exact locale")
	t.eq(VoiceModels.parse_dictation_status(defaults, "en_GB").locale, "en-US", "dictation: same language")
	var de := VoiceModels.parse_dictation_status(defaults, "de_DE")
	t.check(not de.available and str(de.why).contains("could send audio"), "dictation without its on-device model is not used")
	t.check(not VoiceModels.parse_dictation_status("", "en_US").available, "no defaults output -> no dictation")

	var dict_yes := {"available": true, "locale": "en-US", "why": ""}
	var dict_no := {"available": false, "locale": "", "why": "no on-device dictation on this system"}
	var c := VoiceModels.choose(e, true, "/usr/bin/whisper-server", "on", dict_yes, false)
	t.eq(c.engine, "whisper", "model + runtime + mic input -> Whisper")
	t.eq(c.model_path, VoiceModels.path_of(e), "Whisper gets the model path")
	c = VoiceModels.choose(e, false, "/usr/bin/whisper-server", "on", dict_yes, false)
	t.check(c.engine == "os_dictation" and str(c.message).contains("speech model") and str(c.message).contains("190 MB"), "no model -> macOS Dictation, says what to download: " + str(c.message))
	c = VoiceModels.choose(e, true, "", "on", dict_yes, false)
	t.check(c.engine == "os_dictation" and str(c.message).contains("brew install whisper-cpp"), "no runtime -> Dictation, says how to install it")
	c = VoiceModels.choose(e, true, "/usr/bin/whisper-server", "off", dict_yes, false)
	t.check(c.engine == "os_dictation" and str(c.message).contains("microphone input"), "mic input off -> Dictation, says to turn it on: " + str(c.message))
	c = VoiceModels.choose(e, true, "/usr/bin/whisper-server", "next_start", dict_no, false)
	t.check(c.engine == "off" and str(c.message).contains("restart"), "mic input asked for -> off until the restart: " + str(c.message))
	c = VoiceModels.choose(e, false, "", "off", dict_no, false)
	t.check(c.engine == "off" and str(c.message).begins_with("Voice is off") and str(c.message).contains("speech model"), "no model, no dictation -> off with a message: " + str(c.message))
	c = VoiceModels.choose(e, true, "/usr/bin/whisper-server", "on", dict_yes, true)
	t.check(c.engine == "off" and str(c.message).contains("desktop"), "web build -> off")

	# Microphone input is opt-in: project.godot never turns it on (a Mac without a microphone would lose all sound).
	var proj := FileAccess.get_file_as_string("res://project.godot")
	t.check(not proj.contains("enable_input") and proj.contains('project_settings_override="%s"' % MicInput.OVERRIDE), "project.godot leaves audio input off and names the override file")
	var mini := """Audio:

    Devices:

        Mac mini Speakers:

          Default Output Device: Yes
          Output Channels: 2

        ZoomAudioDevice:

          Input Channels: 2
          Output Channels: 2
"""
	var book := mini.replace("        ZoomAudioDevice:", "        MacBook Pro Microphone:\n\n          Default Input Device: Yes\n          Input Channels: 1\n\n        ZoomAudioDevice:")
	t.eq(MicInput.parse_default_input(mini), "", "Mac mini without a microphone: no default input")
	t.eq(MicInput.parse_default_input(book), "MacBook Pro Microphone", "default input device found")
	var keep := MicInput.override_path
	MicInput.override_path = "user://test_engine_override.cfg"
	MicInput.set_wanted(false)
	var r0 := MicInput.set_wanted(true, mini)
	t.check(not r0.ok and str(r0.error) == MicInput.NO_MIC and not FileAccess.file_exists(MicInput.override_path), "no microphone: input stays off (game sound is safe)")
	var r1 := MicInput.set_wanted(true, book)
	t.check(r1.ok and MicInput.wanted(), "with a microphone: input turns on from the next start")
	var cf := ConfigFile.new()
	t.check(cf.load(MicInput.override_path) == OK and cf.get_value("audio", "driver/enable_input", false) == true, "override file sets audio/driver/enable_input")
	MicInput.set_wanted(false)
	t.check(not MicInput.wanted() and not FileAccess.file_exists(MicInput.override_path), "turned off again: override removed")
	MicInput.override_path = keep
	t.eq(MicInput.startup_check(), "", "headless run: nothing to heal")


# --- download, checksum, delete (mock server) -------------------------------------------------------------------------
func _download(t) -> void:
	var m = Mock.new()
	t.check(m.start(), "mock server listening")
	var body := "fake ggml model bytes ".repeat(500)
	var good := body.sha256_text()
	var cat := {"default": "t", "source": {"host": "https://unused", "repo": "org/repo", "revision": "0123456789abcdef0123456789abcdef01234567"},
		"models": [{"id": "t", "display_name": "Test", "file": "test-voice-model.bin", "size_bytes": body.length(), "sha256": good, "licence": "MIT"},
			{"id": "bad", "display_name": "Bad", "file": "test-voice-bad.bin", "size_bytes": body.length(), "sha256": "0".repeat(64), "licence": "MIT"}]}
	var cp := "user://test_voice_catalog.json"
	var f := FileAccess.open(cp, FileAccess.WRITE)
	f.store_string(JSON.stringify(cat))
	f.close()
	var vm := VoiceModels.new(cp)
	vm.host_override = m.url()
	for file in ["test-voice-model.bin", "test-voice-bad.bin"]:
		m.routes["/org/repo/resolve/0123456789abcdef0123456789abcdef01234567/" + file] = {"chunks": [body]}
	var prog: Array = []
	vm.progress.connect(func(_id, done, total): prog.append([done, total]))
	var e := vm.find("t")
	VoiceModels.delete(e)
	t.check(not VoiceModels.installed(e), "not installed before the download")
	var r: Dictionary = await vm.download("t")
	t.check(r.ok, "download ok: " + str(r.get("error", "")))
	t.check(VoiceModels.installed(e) and FileAccess.get_sha256(VoiceModels.path_of(e)) == good, "downloaded file matches its checksum")
	t.check(not prog.is_empty() and int(prog.back()[1]) == body.length(), "progress reports the total size")
	t.check(m.requests.any(func(q): return str(q.path).contains("/resolve/0123456789abcdef")), "fetched from the pinned revision")
	t.eq(VoiceModels.delete(e), body.length(), "delete frees the model's bytes")
	t.check(not VoiceModels.installed(e) and not FileAccess.file_exists(VoiceModels.path_of(e)), "deleted")
	var rb: Dictionary = await vm.download("bad")
	t.check(not rb.ok and str(rb.error).contains("checksum mismatch"), "wrong checksum refused: " + str(rb.get("error", "")))
	t.check(not FileAccess.file_exists(VoiceModels.path_of(vm.find("bad"))), "a file that fails the checksum is deleted")
	m.stop()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(cp))


# --- the order path from a transcript ---------------------------------------------------------------------------------
func _order_path(t) -> void:
	var cfg := {"seed": 7, "ruleset": "v2", "time_mode": "fast", "max_ticks": 400, "trace_path": "", "replay_path": "",
		"players": [
			{"faction": "hackers", "controller": {"type": "llm", "backend": "ollama", "model": "stub", "mode": "coached", "strategy": "Rush."}},
			{"faction": "suits", "controller": {"type": "llm", "backend": "ollama", "model": "stub", "mode": "strategy", "strategy": "Turtle."}}]}
	var r = Runner.new()
	t.eq(r.setup(cfg), "", "runner with a coached and a strategy seat")
	var stub := StubClient.new()
	r.agents[0]["controller"].client = stub
	r.agents[1]["controller"].client = StubClient.new()
	for i in 3:
		await r.tick_once()
	var mode_of := func(p: int) -> String: return str(r.agents[p]["orders_mode"])
	var sendf := func(p: int, text: String) -> Dictionary: return r.submit_order(p, text)

	# Benchmark and strategy seats never open the microphone.
	var guard: VoiceCoach = Coach.new()
	guard.setup([0, 1], func(_p): return "benchmark", sendf)
	guard.use_engine(Coach.ScriptedEngine.new(["x"]))
	t.eq((await guard.start(0)).get("error", ""), "not_coached", "benchmark seat: start refused")
	t.check(not guard.on and not guard._mic_open, "benchmark seat: mic stays closed")
	var strat: VoiceCoach = Coach.new()
	strat.setup([1], mode_of, sendf)
	strat.use_engine(Coach.ScriptedEngine.new(["x"]))
	t.eq((await strat.start(1)).get("error", ""), "not_coached", "strategy seat: start refused")
	t.check(not strat.on and not strat._mic_open, "strategy seat: mic stays closed")
	guard.free()
	strat.free()

	# No model and no dictation: voice is off, says why, and the mic stays closed.
	var off: VoiceCoach = Coach.new()
	var states: Array = []
	off.state_changed.connect(func(_p, st): states.append(st))
	off.setup([0], mode_of, sendf)
	off.info = VoiceModels.choose(VoiceModels.new().selected(), false, "", "off", {"available": false, "why": "test"}, false)
	var ro: Dictionary = await off.start(0)
	t.check(not ro.ok and ro.error == "voice_off" and not off._mic_open, "no model: voice off, mic closed")
	t.check(not states.is_empty() and str(states.back().kind) == "error" and str(states.back().text).begins_with("Voice is off"), "no model: the card says so")
	off.free()

	# Whisper stand-in: speech -> pause -> transcript -> live order.
	var coach: VoiceCoach = Coach.new()
	coach.source = "feed"
	var heard: Array = []
	var sent: Array = []
	coach.heard.connect(func(p, text, final): heard.append([p, text, final]))
	coach.sent.connect(func(p, text, res): sent.append([p, text, res]))
	coach.setup([0], mode_of, sendf)
	var eng := Coach.ScriptedEngine.new(["Pull back to the turrets and build antiarmor.", "Clear the order."])
	coach.use_engine(eng)
	var st: Dictionary = await coach.start(0)
	t.check(st.ok and coach.on, "coached seat: voice on")
	# in pieces, with frames between, as the microphone delivers it: partials come back while the coach speaks
	coach.feed(_cat([_quiet(500), _tone(1200)]))
	await _wait(func(): return heard.size() >= 1, 30)
	coach.feed(_tone(1000))
	await _wait(func(): return false, 5)
	coach.feed(_quiet(1200))
	t.check(await _wait(func(): return sent.size() >= 1), "the utterance went out as an order")
	t.check(heard.any(func(h): return not h[2] and str(h[1]).begins_with("Pull back")), "a partial transcript while speaking")
	t.check(heard.any(func(h): return h[2] and h[1] == "Pull back to the turrets and build antiarmor."), "the final transcript")
	t.check(eng.calls.any(func(c): return not c.final) and eng.calls.back().final, "partials first, then the final request")
	var res0: Dictionary = sent[0][2] if not sent.is_empty() else {}
	t.check(res0.get("ok", false) and int(res0.get("tick", -1)) == int(r.sim.tick), "submit_order accepted it at the current tick")
	await r.tick_once()
	var user: String = stub.calls.back()[1].content if not stub.calls.is_empty() else ""
	t.check(user.contains("- Latest order (given at tick %d" % int(res0.get("tick", -1))) and user.contains("Pull back to the turrets and build antiarmor."), "the woken decision's prompt carries the spoken order")
	var pm: Dictionary = r.agents[0]["last_rec"].get("prompt_meta", {})
	t.eq(pm.get("order", ""), "Pull back to the turrets and build antiarmor.", "prompt_meta.order, as for a typed order")
	t.eq(int(pm.get("order_tick", -1)), int(res0.get("tick", -2)), "prompt_meta.order_tick")
	t.eq(pm.get("orders_mode", ""), "coached", "prompt_meta.orders_mode")
	# "Clear the order." withdraws it like the Clear button.
	coach.feed(_cat([_tone(1200), _quiet(1200)]))
	t.check(await _wait(func(): return sent.size() >= 2), "second utterance sent")
	t.eq(sent[1][1] if sent.size() > 1 else "?", "", "'Clear the order.' sends an empty order")
	await r.tick_once()
	t.check(not String(stub.calls.back()[1].content).contains("Latest order"), "the order is cleared")
	# Silence / a hallucination is not an order.
	eng.texts = ["[BLANK_AUDIO]"]
	var n_sent := sent.size()
	coach.feed(_cat([_tone(800), _quiet(1200)]))
	t.check(await _wait(func(): return heard.any(func(h): return h[2] and h[1] == "")), "an empty transcript is reported")
	t.eq(sent.size(), n_sent, "and nothing is sent")
	# Off again: further audio is ignored.
	coach.stop()
	t.check(not coach.on, "mic off")
	coach.feed(_cat([_tone(1500), _quiet(1200)]))
	await _wait(func(): return false, 30)
	t.eq(sent.size(), n_sent, "nothing is heard while the mic is off")
	coach.free()

	# macOS Dictation fallback: the text it types into the order box goes out after a pause.
	var dc: VoiceCoach = Coach.new()
	var le := LineEdit.new()
	(Engine.get_main_loop() as SceneTree).root.add_child(le)
	var dsent: Array = []
	dc.sent.connect(func(p, text, res): dsent.append([p, text, res]))
	dc.setup([0], mode_of, sendf)
	dc.info = VoiceModels.choose(VoiceModels.new().selected(), false, "", "off", {"available": true, "locale": "en-US"}, false)
	dc.edit_for = func(_p): return le
	dc.dictation_pause_ms = 30
	var rd: Dictionary = await dc.start(0)
	t.check(rd.ok and dc.on and not dc._mic_open, "Dictation mode: on, and the game opens no microphone itself")
	t.check(le.has_focus(), "Dictation mode focuses the order box")
	le.text = "Defend the main base."
	dc._poll_dictation()
	t.eq(dsent.size(), 0, "not sent while the text is still changing")
	await _wait(func(): return false, 4)
	OS.delay_msec(40)
	dc._poll_dictation()
	t.check(dsent.size() == 1 and dsent[0][1] == "Defend the main base." and dsent[0][2].get("ok", false), "sent after the pause")
	t.eq(le.text, "", "and the box is cleared")
	dc.free()
	le.queue_free()
	r.finish()
