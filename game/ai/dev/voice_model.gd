extends SceneTree
## DEV / setup (docs/voice.md): the voice-orders speech model from the command line.
##   godot --headless --path game -s res://ai/dev/voice_model.gd -- --status
##   godot --headless --path game -s res://ai/dev/voice_model.gd -- --download[=<id>]     pinned URL, sha256 checked
##   godot --headless --path game -s res://ai/dev/voice_model.gd -- --delete[=<id>]
##   godot --headless --path game -s res://ai/dev/voice_model.gd -- --transcribe=<wav> [--segment]
## --transcribe runs the downloaded model through whisper-server on 127.0.0.1, the way a match does; --segment first
## cuts the file into utterances with the same pause detector as the microphone path. Prints JSON lines.

var models := VoiceModels.new()


func _initialize() -> void:
	_run.call_deferred()


func _opts() -> Dictionary:
	var o := {}
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--"):
			var kv := a.substr(2).split("=", true, 1)
			o[kv[0]] = kv[1] if kv.size() > 1 else "true"
	return o


func _entry(o: Dictionary, key: String) -> Dictionary:
	var id := str(o.get(key, "true"))
	return models.find(id) if id != "true" else models.selected()


func _run() -> void:
	var o := _opts()
	var code := 0
	if o.has("download"):
		var e := _entry(o, "download")
		var last := -10
		models.progress.connect(func(_id: String, done: int, total: int) -> void:
			var pct := int(100.0 * done / maxf(1.0, total))
			if pct >= last + 10:
				last = pct
				printerr("download %s: %d%% (%s of %s)" % [str(e.get("id", "")), pct, VoiceModels.size_text(done), VoiceModels.size_text(total)]))
		var r: Dictionary = await models.download(str(e.get("id", "")))
		print(JSON.stringify({"download": str(e.get("id", "")), "ok": r.ok, "error": str(r.get("error", "")),
			"path": ProjectSettings.globalize_path(VoiceModels.path_of(e))}))
		code = 0 if r.ok else 1
	elif o.has("delete"):
		var e2 := _entry(o, "delete")
		print(JSON.stringify({"delete": str(e2.get("id", "")), "freed_bytes": VoiceModels.delete(e2)}))
	elif o.has("transcribe"):
		code = await _transcribe(str(o.transcribe), o.has("segment"))
	else:
		var sel := models.selected()
		print(JSON.stringify({"engine": models.best_engine(), "selected": str(sel.get("id", "")),
			"installed": VoiceModels.installed(sel), "runtime": VoiceModels.runtime_path(),
			"dictation": VoiceModels.dictation_probe(), "dir": ProjectSettings.globalize_path(VoiceModels.VOICE_DIR),
			"models": models.entries().map(func(e): return {"id": e.id, "size_bytes": e.size_bytes, "installed": VoiceModels.installed(e)})}))
	quit(code)


func _transcribe(path: String, segment: bool) -> int:
	var w := VoiceAudio.read_wav(path)
	if not w.ok:
		print(JSON.stringify({"error": w.error}))
		return 1
	var info := models.best_engine()
	if str(info.engine) != "whisper":
		print(JSON.stringify({"error": "no local model: " + str(info.message)}))
		return 1
	var eng := WhisperEngine.new()
	var t0 := Time.get_ticks_msec()
	var s: Dictionary = await eng.start(str(info.runtime), str(info.model_path))
	if not s.ok:
		print(JSON.stringify({"error": s.error}))
		return 1
	var start_ms := Time.get_ticks_msec() - t0
	var audio: PackedFloat32Array = VoiceAudio.Resampler.new(float(w.rate)).process(w.samples)
	var clips: Array = [audio]
	if segment:
		clips = []
		var seg := VoiceSegmenter.new()
		var tail := PackedFloat32Array()
		tail.resize(VoiceAudio.RATE * 2)   # 2 s of silence ends the last utterance
		var evs: Array = seg.push(audio)
		evs.append_array(seg.push(tail))
		for e in evs:
			if str(e.type) == "end":
				clips.append(e.audio)
	var out: Array = []
	for c in clips:
		var r: Dictionary = await eng.transcribe(c, models.vocab_prompt())
		out.append({"text": str(r.text), "ok": r.ok, "error": str(r.error), "ms": int(r.ms), "audio_ms": c.size() * 1000 / VoiceAudio.RATE})
	eng.stop()
	print(JSON.stringify({"model": str(info.model_id), "server_start_ms": start_ms, "utterances": out}))
	return 0 if out.all(func(x): return x.ok) else 1
