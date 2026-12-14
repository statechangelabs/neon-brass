class_name VoiceModels
extends RefCounted
## Speech-to-text for voice orders (docs/voice.md): which engine to use, and the optional model download.
##   * choose() / best_engine(): the downloaded Whisper model when whisper-server is installed, else macOS Dictation
##     when its on-device model is installed, else "off" with a message that says what is missing.
##   * download(id): resumable download from a pinned Hugging Face revision into user://voice/, with a disk-space
##     check, progress, and a sha256 check (a file that does not match is deleted).
##   * delete(id): removes the model (and any partial download).
## Nothing here records or sends audio; WhisperEngine talks to a whisper-server on 127.0.0.1 only.

signal progress(id: String, done_bytes: int, total_bytes: int)
signal finished(id: String, ok: bool, error: String)

const _Downloader = preload("res://ai/model_downloader.gd")

const CATALOG_PATH := "res://ai/voice/voice_catalog.json"
const VOICE_DIR := "user://voice"
const SETTINGS_SECTION := "voice"

var _data: Dictionary = {}
var downloader = _Downloader.new()
## Test hook: replaces "https://huggingface.co" (a mock server).
var host_override := ""
var busy := ""   # id of the download in progress


func _init(path: String = CATALOG_PATH) -> void:
	var j := JSON.new()
	if FileAccess.file_exists(path) and j.parse(FileAccess.get_file_as_string(path)) == OK and j.data is Dictionary:
		_data = j.data
	else:
		push_warning("voice catalog missing or invalid: " + path)
		_data = {"models": []}
	downloader.progress.connect(func(id: String, done: int, total: int, _s: String) -> void: progress.emit(id, done, total))


func entries() -> Array:
	return _data.get("models", [])


func find(id: String) -> Dictionary:
	for e in entries():
		if str(e.get("id", "")) == id:
			return e
	return {}


func default_id() -> String:
	return str(_data.get("default", ""))


func runtime_info() -> Dictionary:
	return _data.get("runtime", {})


## The vocabulary prompt sent with every transcription (game words Whisper would otherwise misspell).
func vocab_prompt() -> String:
	return str(_data.get("prompt", ""))


## The model the player picked in Settings (the catalog default otherwise).
func selected() -> Dictionary:
	var id := str(Settings.get_value(SETTINGS_SECTION, "model", default_id()))
	var e := find(id)
	return e if not e.is_empty() else find(default_id())


func url(entry: Dictionary) -> String:
	var src: Dictionary = _data.get("source", {})
	var host := host_override if host_override != "" else str(src.get("host", "https://huggingface.co"))
	return "%s/%s/resolve/%s/%s" % [host, str(src.get("repo", "")), str(src.get("revision", "main")), str(entry.get("file", ""))]


static func path_of(entry: Dictionary) -> String:
	return VOICE_DIR.path_join(str(entry.get("file", "missing.bin")))


## Downloaded and complete (the size matches; the sha256 was checked when it was downloaded).
static func installed(entry: Dictionary) -> bool:
	if entry.is_empty():
		return false
	var p := path_of(entry)
	if not FileAccess.file_exists(p):
		return false
	var f := FileAccess.open(p, FileAccess.READ)
	if f == null:
		return false
	var n := f.get_length()
	f.close()
	return n == int(entry.get("size_bytes", -1))


## whisper-server on PATH or in the Homebrew / local bin dirs ("" when missing).
static func runtime_path() -> String:
	if OS.has_feature("web"):
		return ""
	var env := OS.get_environment("NB_WHISPER_SERVER")
	if env != "" and FileAccess.file_exists(env):
		return env
	return _Downloader.find_executable(["whisper-server"])


static func size_text(bytes: int) -> String:
	if bytes >= 1000000000:
		return "%.1f GB" % (bytes / 1e9)
	return "%d MB" % roundi(bytes / 1e6)


# ---------------------------------------------------------------------------
# Download / delete
# ---------------------------------------------------------------------------

func cancel() -> void:
	downloader.cancel()


## Returns {"ok", "path", "error"}; emits progress(...) while it runs and finished(...) at the end.
func download(id: String) -> Dictionary:
	var e := find(id)
	if e.is_empty():
		return _done(id, {"ok": false, "error": "unknown voice model " + id})
	if busy != "":
		return {"ok": false, "error": "a download is already running (%s)" % busy}
	var dest := path_of(e)
	if installed(e):
		return _done(id, {"ok": true, "path": dest, "error": ""})
	var size := int(e.get("size_bytes", 0))
	var have := 0
	if FileAccess.file_exists(dest + ".part"):
		var fp := FileAccess.open(dest + ".part", FileAccess.READ)
		have = fp.get_length()
		fp.close()
	var sp: Dictionary = downloader.check_space(maxi(size - have, 0), VOICE_DIR)
	if not sp.ok:
		return _done(id, {"ok": false, "error": sp.error, "no_space": true})
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(VOICE_DIR))
	busy = id
	var r: Dictionary = await downloader.download_file(url(e), dest, id, 0, size, 3600000)
	busy = ""
	if not r.ok:
		return _done(id, {"ok": false, "error": str(r.error)})
	var got := FileAccess.get_sha256(dest)
	if got != str(e.get("sha256", "")):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(dest))
		return _done(id, {"ok": false, "error": "checksum mismatch (got %s…); the file was deleted" % got.substr(0, 12)})
	progress.emit(id, size, size)   # the downloader throttles its updates; always end on 100%
	return _done(id, {"ok": true, "path": dest, "error": ""})


func _done(id: String, r: Dictionary) -> Dictionary:
	finished.emit(id, bool(r.get("ok", false)), str(r.get("error", "")))
	return r


## Deletes the model and any partial download. Returns the bytes freed.
static func delete(entry: Dictionary) -> int:
	var freed := 0
	for p in [path_of(entry), path_of(entry) + ".part"]:
		if FileAccess.file_exists(p):
			var f := FileAccess.open(p, FileAccess.READ)
			freed += f.get_length() if f else 0
			if f:
				f.close()
			DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
	return freed


# ---------------------------------------------------------------------------
# macOS Dictation (the fallback)
# ---------------------------------------------------------------------------

static var _dictation_cache: Variant = null


## macOS Dictation counts only when its on-device model for the player's language is installed, so no audio goes
## to Apple. Reads `defaults read com.apple.assistant.support "Offline Dictation Status"` once per run.
## Returns {"available", "locale", "why"}.
static func dictation_probe() -> Dictionary:
	if _dictation_cache is Dictionary:
		return _dictation_cache
	var r: Dictionary
	if OS.has_feature("web") or OS.get_name() != "macOS":
		r = {"available": false, "locale": "", "why": "no on-device dictation on this system"}
	else:
		var out: Array = []
		var code := OS.execute("/usr/bin/defaults", ["read", "com.apple.assistant.support", "Offline Dictation Status"], out, true)
		r = parse_dictation_status(str(out[0]) if code == 0 and not out.is_empty() else "", OS.get_locale())
	_dictation_cache = r
	return r


## Parses the `defaults` output: one block per locale ("en-US" = { ... Installed = 1; ... };).
## `locale` is Godot's (en_US). An exact match wins; otherwise any installed locale of the same language.
static func parse_dictation_status(text: String, locale: String) -> Dictionary:
	var installed_locales: Array = []
	var cur := ""
	var re_open := RegEx.create_from_string("^\\s*\"?([A-Za-z]{2,3}(?:[-_][A-Za-z0-9]+)*)\"?\\s*=\\s*\\{")
	for line in text.split("\n"):
		var m := re_open.search(line)
		if m:
			cur = m.get_string(1).replace("_", "-")
			continue
		if cur != "" and line.strip_edges().replace(" ", "") == "Installed=1;":
			installed_locales.append(cur)
		elif line.strip_edges().begins_with("};"):
			cur = ""
	var want := locale.replace("_", "-")
	var lang := want.get_slice("-", 0)
	var pick := ""
	if want in installed_locales:
		pick = want
	else:
		for l in installed_locales:
			if str(l).get_slice("-", 0) == lang:
				pick = l
				break
	if pick != "":
		return {"available": true, "locale": pick, "why": ""}
	return {"available": false, "locale": "", "why": "macOS Dictation has no on-device model for %s here, so it could send audio to Apple" % (want if want != "" else "your language")}


# ---------------------------------------------------------------------------
# Engine choice
# ---------------------------------------------------------------------------

## The best engine available. Pure, so the fallback order is testable:
##   whisper       the downloaded model, run by whisper-server on this machine (needs microphone input: `mic`)
##   os_dictation  macOS Dictation into the order box (on-device model installed; macOS runs the microphone)
##   off           neither; `message` says what is missing
## `mic` is MicInput.status(): "on" this run, "next_start" (asked for, restart), or "off".
## Returns {"engine", "label", "message", "model_id", "model_path", "runtime"}.
static func choose(entry: Dictionary, model_ok: bool, runtime: String, mic: String, dictation: Dictionary, web: bool) -> Dictionary:
	var out := {"engine": "off", "label": "voice off", "message": "", "model_id": str(entry.get("id", "")),
		"model_path": "", "runtime": runtime}
	if web:
		out.message = "Voice orders need the desktop app."
		return out
	var size := size_text(int(entry.get("size_bytes", 0)))
	if model_ok and runtime != "" and mic == "on":
		out.engine = "whisper"
		out.label = str(entry.get("display_name", "Whisper")).get_slice(" (", 0) + " · on this machine"
		out.model_path = path_of(entry)
		return out
	var missing: PackedStringArray = []
	if not model_ok:
		missing.append("the speech model (Settings › Voice, %s)" % size)
	if runtime == "":
		missing.append("whisper.cpp (brew install whisper-cpp)")
	if mic == "next_start":
		missing.append("a restart (microphone input turns on when the game starts)")
	elif mic != "on":
		missing.append("microphone input (Settings › Voice, then restart)")
	var need := " and ".join(missing)
	if bool(dictation.get("available", false)):
		out.engine = "os_dictation"
		out.label = "macOS Dictation · on-device"
		out.message = "Using macOS Dictation: with the order box focused, press your Dictation key (the microphone key, or Fn twice). A pause sends the order. Hands-free listening needs %s." % need
		return out
	out.message = "Voice is off: it needs %s.%s" % [need, (" " + str(dictation.why) + ".") if str(dictation.get("why", "")) != "" else ""]
	return out


## choose() for this machine and the model picked in Settings.
func best_engine() -> Dictionary:
	var e := selected()
	return choose(e, installed(e), runtime_path(), MicInput.status(), dictation_probe(), OS.has_feature("web"))
