extends RefCounted
## Main owns this session across every screen. Menu nodes only display it.
const Attempt := preload("res://runner/update_attempt.gd")
enum { IDLE, DOWNLOAD, PREPARE }
signal progress(done: int, total: int)
signal checking(message: String)
var installation := Updater.install_dir() if Updater.available() else ""
var state := IDLE
var cancelled := false
var download_error := ""


func allow_play() -> bool:
	if state == DOWNLOAD:
		cancelled = true
	return state == IDLE or state == DOWNLOAD


func begin(offer: Dictionary, launch: bool) -> Dictionary:
	if state != IDLE:
		return {"ok":false, "error":Attempt.BUSY}
	if installation.is_empty():
		return {"ok":false, "error":Attempt.FAILED}
	var attempt := Attempt.new(installation)
	if OS.get_name() == "macOS" and (attempt.game.contains("/AppTranslocation/") or attempt.game.begins_with("/Volumes/")):
		return {"ok":false, "error":Attempt.FAILED}
	if not Updater.is_newer(offer.version, Updater.current_version()):
		return {"ok":false, "error":Attempt.CHANGED}
	state = DOWNLOAD
	cancelled = false
	download_error = ""
	var error := attempt.reserve(Updater.current_version())
	if error == "":
		error = await _install(attempt, offer, launch)
		if error == "":
			# The menu can disappear. Only this owner authorizes exit, after go.
			(Engine.get_main_loop() as SceneTree).quit()
			return {"ok":true, "error":"", "install_dir":attempt.game}
		attempt.discard()
	state = IDLE
	return {"ok":false, "error":error, "cancelled":cancelled}


func _install(attempt: Attempt, offer: Dictionary, launch: bool) -> String:
	var file: Dictionary = offer.file
	# The installer volume holds both a staged game and a temporary copy
	# of the running engine. The download may be on a different disk.
	var binary := FileAccess.open(attempt.game.path_join(attempt.program), FileAccess.READ)
	var pack := FileAccess.open(attempt.game.path_join(attempt.pack), FileAccess.READ)
	if not binary or not pack:
		return Attempt.CHANGED
	var installed := binary.get_length() + pack.get_length()
	binary.close()
	pack.close()
	for path in [Updater.staging_root(), attempt.game.get_base_dir()]:
		var need := int(file.size) * 3 + (installed if path == attempt.game.get_base_dir() else 0)
		if Updater._free_bytes(path) < need:
			return "Free some space on %s, then try again." % path
	attempt.original = attempt.fingerprint(attempt.game)
	if attempt.original.is_empty():
		return Attempt.CHANGED
	if DirAccess.make_dir_recursive_absolute(attempt.downloads) != OK:
		return Attempt.FAILED
	var got := await Updater.download(file, _progress, _aborted, attempt.downloads)
	if cancelled or not got.ok:
		download_error = got.error
		return Attempt.INVALID
	state = PREPARE
	checking.emit("Checking the update…")
	if not await Updater.unpack(got.path, file, attempt.stage, attempt.candidate.get_file()):
		return Attempt.INVALID
	checking.emit("Restarting Neon Brass…")
	await (Engine.get_main_loop() as SceneTree).process_frame
	return await attempt.handoff(offer.version, file.sha256, launch)


func _progress(done: int, total: int) -> void:
	progress.emit(done, total)


func _aborted() -> bool:
	return cancelled
