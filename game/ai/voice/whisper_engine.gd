class_name WhisperEngine
extends RefCounted
## Local speech-to-text through whisper.cpp's whisper-server (docs/voice.md). The game starts the server on
## 127.0.0.1 with the downloaded model, keeps it loaded for the match, and posts each utterance to it as a 16 kHz
## WAV. Audio never leaves the machine: the server listens on the loopback interface only and is stopped with
## the match (stop()).

const _Http = preload("res://ai/net/ai_http.gd")
const _Downloader = preload("res://ai/model_downloader.gd")

var pid := -1
var port := 0
var base_url := ""
var error := ""
var busy := false
var last_ms := 0


func running() -> bool:
	return pid > 0 and OS.is_process_running(pid)


## Starts whisper-server for `model_path` (user:// or absolute). Returns {"ok", "error"} once it answers.
func start(runtime: String, model_path: String, wait_ms: int = 30000) -> Dictionary:
	if running():
		return {"ok": true, "error": ""}
	if runtime == "" or not FileAccess.file_exists(runtime):
		return _err("whisper-server not found (brew install whisper-cpp)")
	var model := ProjectSettings.globalize_path(model_path) if model_path.contains("://") else model_path
	if not FileAccess.file_exists(model):
		return _err("speech model missing: " + model)
	for attempt in 2:
		port = _Downloader.free_port(8300, 8399)
		if port < 0:
			return _err("no free local port for whisper-server")
		var args := [runtime, "-m", model, "--host", "127.0.0.1", "--port", str(port), "-t", "4", "-nt", "-l", "en"]
		# exec through sh so the server's logs go to /dev/null instead of the game's stdout; the pid stays the same.
		var sh_args := ["-c", "exec \"$0\" \"$@\" >/dev/null 2>&1"]
		sh_args.append_array(args)
		pid = OS.create_process("/bin/sh", sh_args)
		if pid <= 0:
			return _err("could not start whisper-server")
		base_url = "http://127.0.0.1:%d" % port
		var t0 := Time.get_ticks_msec()
		while Time.get_ticks_msec() - t0 < wait_ms:
			if not OS.is_process_running(pid):
				break
			var r: Dictionary = await _Http.request(HTTPClient.METHOD_GET, base_url + "/", PackedStringArray(), "", {"timeout_ms": 1000})
			if int(r.get("status", 0)) > 0:
				error = ""
				return {"ok": true, "error": ""}
			var tree := Engine.get_main_loop() as SceneTree
			if tree:
				await tree.create_timer(0.2).timeout
		stop()
	return _err("whisper-server did not start (model %s)" % model.get_file())


func stop() -> void:
	if pid > 0 and OS.is_process_running(pid):
		OS.kill(pid)
	pid = -1


func _err(msg: String) -> Dictionary:
	error = msg
	return {"ok": false, "error": msg}


## Transcribes 16 kHz mono samples. Returns {"ok", "text", "ms", "error"}; `text` is cleaned (clean_text).
## `final` is false for the live transcript of an utterance still in progress (the same request either way).
func transcribe(samples: PackedFloat32Array, prompt: String = "", _final: bool = true, timeout_ms: int = 20000) -> Dictionary:
	if not running():
		return {"ok": false, "text": "", "ms": 0, "error": error if error != "" else "whisper-server is not running"}
	busy = true
	var boundary := "nbvoice%d" % Time.get_ticks_usec()
	var fields := {"response_format": "json", "temperature": "0.0", "no_timestamps": "true", "language": "en"}
	if prompt != "":
		fields["prompt"] = prompt
	var body := multipart(VoiceAudio.wav_bytes(samples), fields, boundary)
	var t0 := Time.get_ticks_msec()
	var r: Dictionary = await _Http.request(HTTPClient.METHOD_POST, base_url + "/inference",
		PackedStringArray(["Content-Type: multipart/form-data; boundary=" + boundary]), "",
		{"timeout_ms": timeout_ms, "body_raw": body})
	busy = false
	last_ms = Time.get_ticks_msec() - t0
	if not r.ok:
		return {"ok": false, "text": "", "ms": last_ms, "error": str(r.error)}
	var j: Variant = _Http.parse_json(str(r.body))
	if not (j is Dictionary) or not j.has("text"):
		return {"ok": false, "text": "", "ms": last_ms, "error": "unexpected reply: " + str(r.body).substr(0, 120)}
	return {"ok": true, "text": clean_text(str(j.text)), "ms": last_ms, "error": ""}


## multipart/form-data body: the text fields, then the WAV as "file".
static func multipart(wav: PackedByteArray, fields: Dictionary, boundary: String) -> PackedByteArray:
	var out := PackedByteArray()
	for k in fields:
		out.append_array(("--%s\r\nContent-Disposition: form-data; name=\"%s\"\r\n\r\n%s\r\n" % [boundary, k, str(fields[k])]).to_utf8_buffer())
	out.append_array(("--%s\r\nContent-Disposition: form-data; name=\"file\"; filename=\"order.wav\"\r\nContent-Type: audio/wav\r\n\r\n" % boundary).to_utf8_buffer())
	out.append_array(wav)
	out.append_array(("\r\n--%s--\r\n" % boundary).to_utf8_buffer())
	return out


## Whisper output to order text: drops non-speech tags ([BLANK_AUDIO], (music), *cough*), the stock phrases it
## invents on near-silence, and stray quotes; collapses whitespace. "" means nothing was said.
static func clean_text(text: String) -> String:
	var t := RegEx.create_from_string("\\[[^\\]]*\\]|\\([^)]*\\)|\\*[^*]*\\*|♪").sub(text, " ", true)
	t = RegEx.create_from_string("\\s+").sub(t, " ", true).strip_edges()
	t = t.trim_prefix("\"").trim_suffix("\"").trim_prefix("- ").strip_edges()
	var bare := RegEx.create_from_string("[^a-z ]").sub(t.to_lower(), "", true).strip_edges()
	if bare == "" or bare in ["you", "thank you", "thanks", "thanks for watching", "thank you for watching", "bye", "okay", "so", "the end"]:
		return ""
	return t
