extends RefCounted
## Main owns this session across every screen. Menu nodes only display it.
const Attempt := preload("res://runner/update_attempt.gd")
enum { IDLE, DOWNLOAD, PREPARE, HANDOFF }
signal progress(done: int, total: int)
signal preparing
var state := IDLE
var cancelled := false


func allow_play() -> bool:
	if state == DOWNLOAD:
		cancelled = true
	return state == IDLE or state == DOWNLOAD


func begin(offer: Dictionary, launch: bool) -> Dictionary:
	if state != IDLE:
		return {"ok":false, "error":Attempt.BUSY}
	if not OS.has_feature("template"):
		return {"ok":false, "error":Attempt.FAILED}
	var attempt := Attempt.new(Updater.install_dir())
	state = DOWNLOAD
	cancelled = false
	var error := attempt.reserve(Updater.current_version())
	if error == "":
		error = await _install(attempt, offer, launch)
		if error == "":
			state = HANDOFF
			# The menu can disappear. Only this owner authorizes exit, after go.
			(Engine.get_main_loop() as SceneTree).quit()
			return {"ok":true, "error":"", "install_dir":attempt.game}
		attempt.discard()
	state = IDLE
	return {"ok":false, "error":error, "cancelled":cancelled}


func _install(attempt: Attempt, offer: Dictionary, launch: bool) -> String:
	var file: Dictionary = offer.file
	for path in [attempt.downloads, attempt.work]:
		var space := Updater._free_bytes(path)
		if space < int(file.size) * (6 if path == attempt.work else 3):
			return "Free some space on %s, then try again." % path
	if DirAccess.make_dir_recursive_absolute(attempt.downloads) != OK:
		return Attempt.FAILED
	var got := await Updater.download(file, _progress, _aborted, attempt.downloads)
	if cancelled or not got.ok:
		return got.error if not got.ok else Attempt.FAILED
	state = PREPARE
	preparing.emit()
	if not await Updater.unpack(got.path, file, attempt.stage, attempt.candidate.get_file()):
		return Attempt.INVALID
	return await attempt.handoff(offer.version, file.sha256, launch)


func _progress(done: int, total: int) -> void:
	progress.emit(done, total)


func _aborted() -> bool:
	return cancelled
