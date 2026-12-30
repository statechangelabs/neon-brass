extends RefCounted
## One nonempty reservation per installation. The unique child owns every file
## of an attempt, so even a helper started late cannot act on its successor.
const Processes := preload("res://runner/update_process.gd")
const Files := preload("res://runner/install_files.gd")
const BUSY := "An update is already running."
const IN_USE := "Close the other copies of Neon Brass, then try again."
const CHANGED := "The game changed during the update. Check for updates again."
const FAILED := "The update could not finish. Please download a fresh copy."
const KEPT := "Your previous game is at "
const INVALID := "The update could not be verified. Please try again."

var game: String
var lock: String
var id: String
var work: String
var downloads: String
var stage: String
var candidate: String
var backup: String
var program: String
var pack: String
var helper: String
var original: String


func _init(folder: String) -> void:
	game = folder
	var key := folder.to_lower().sha256_text().left(20)
	lock = game.get_base_dir().path_join(".neon-brass-" + key + ".update")
	var names: Array = Files.FILES[OS.get_name()]
	program = names[0]
	pack = names[2 if OS.get_name() == "Windows" else 1]
	backup = game.get_base_dir().path_join("Neon Brass (previous)" + (".app" if OS.get_name() == "macOS" else ""))


func _use(token: String) -> void:
	id = token
	work = lock.path_join(id)
	downloads = ProjectSettings.globalize_path("user://update").path_join(id)
	stage = work.path_join("stage")
	candidate = stage.path_join({"macOS":"Neon Brass.app", "Linux":"neon-brass", "Windows":"Neon Brass"}[OS.get_name()])
	helper = work.path_join("update.exe" if OS.get_name() == "Windows" else "update")


static func _write(path: String, value: Dictionary) -> bool:
	var file := FileAccess.open(path + ".tmp", FileAccess.WRITE)
	if not file or not file.store_string(JSON.stringify(value)):
		return false
	file.flush()
	var ok := file.get_error() == OK
	file.close()
	return ok and DirAccess.rename_absolute(path + ".tmp", path) == OK


func read(name: String) -> Dictionary:
	var path := work.path_join(name)
	if not FileAccess.file_exists(path):
		return {}
	var content: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return content if content is Dictionary else {}


func write(name: String, value: Dictionary) -> bool:
	return _write(work.path_join(name), value)


func existing() -> bool:
	var parent := DirAccess.open(lock.get_base_dir())
	if parent == null or parent.is_link(lock.get_file()):
		return false
	var d := DirAccess.open(lock)
	if not d:
		return false
	d.include_hidden = true
	var ids := d.get_directories()
	if ids.size() != 1 or d.is_link(ids[0]) or ids[0].length() != 32 or not ids[0].is_valid_hex_number():
		return false
	_use(ids[0])
	var owner := read("owner")
	return owner.get("id") == id and owner.get("game") == game


func live() -> bool:
	var ready := read("ready")
	return (not ready.is_empty() and Processes.alive(ready)) or Processes.alive(read("owner"))


func reserve(version: String) -> String:
	if existing():
		if live() or not read("go").is_empty():
			return BUSY
		discard()
	if DirAccess.dir_exists_absolute(lock):
		return FAILED
	if not Files.game_only(game):
		return Files.OTHER_FILES
	if DirAccess.dir_exists_absolute(backup) or FileAccess.file_exists(backup):
		return KEPT + backup
	var owner := Processes.owner()
	if owner.is_empty():
		return FAILED
	_use(Crypto.new().generate_random_bytes(16).hex_encode())
	owner.merge({"id":id, "game":game, "version":version})
	var pending := lock + "." + id
	var inside := pending.path_join(id)
	if DirAccess.make_dir_recursive_absolute(inside) != OK:
		return FAILED
	if _write(inside.path_join("owner"), owner) and DirAccess.rename_absolute(pending, lock) == OK:
		return ""
	for name in ["owner", "owner.tmp"]:
		DirAccess.remove_absolute(inside.path_join(name))
	DirAccess.remove_absolute(inside)
	DirAccess.remove_absolute(pending)
	return BUSY if DirAccess.dir_exists_absolute(lock) else FAILED


## Only remove known game files and then empty directories. A new entry can
## prevent removal. Never recurse into an unknown directory or follow a link.
static func retire(path: String) -> bool:
	var files := []
	var dirs := []
	if not Files.game_only(path, OS.get_name(), files, dirs):
		return false
	for name in files + dirs + [path]:
		if DirAccess.remove_absolute(name) != OK:
			return false
	return true


func discard() -> void:
	if read("owner").get("id") != id:
		return
	var cache := DirAccess.open(downloads.get_base_dir())
	if cache and not cache.is_link(id):
		for name in ["archive", "archive.part"]:
			DirAccess.remove_absolute(downloads.path_join(name))
		DirAccess.remove_absolute(downloads)
	# Once approved, a directory in the stage might be the player's old game.
	var approved := not read("go").is_empty()
	var workspace := DirAccess.open(work)
	if workspace and not workspace.is_link("stage") and DirAccess.dir_exists_absolute(candidate):
		var plan := read("plan")
		# If the old location has extra files the new copy is still known by
		# its fingerprint. Keep anything that could be the only runnable copy.
		if not approved or (not plan.is_empty() and plan.old != plan.new and fingerprint(candidate) == plan.new
				and FileAccess.file_exists(game.path_join(program)) and FileAccess.file_exists(game.path_join(pack))):
			retire(candidate)
	DirAccess.remove_absolute(stage)
	DirAccess.remove_absolute(helper)
	DirAccess.remove_absolute(work.path_join("update.pck"))
	# Windows may still hold the unapproved helper. Keep its identity for
	# recovery instead of leaving an unidentifiable reservation.
	if FileAccess.file_exists(helper) or FileAccess.file_exists(work.path_join("update.pck")):
		return
	for name in ["result", "ready", "go", "plan", "owner"]:
		DirAccess.remove_absolute(work.path_join(name + ".tmp"))
		DirAccess.remove_absolute(work.path_join(name))
	DirAccess.remove_absolute(work)
	DirAccess.remove_absolute(lock)


## Fingerprint the build, including its embedded build_info.json, both before
## handoff and immediately before moving. The marker is outside both games.
func fingerprint(folder: String) -> String:
	if not Files.game_only(folder):
		return ""
	var binary := FileAccess.get_sha256(folder.path_join(program))
	var data := FileAccess.get_sha256(folder.path_join(pack))
	return binary + data if binary != "" and data != "" else ""


## The reserved copy of the running engine can finish after the game exits.
## It has no window and starts only for a requested update.
func handoff(version: String, digest: String, launch: bool) -> String:
	var next := fingerprint(candidate)
	if next.is_empty() or original.is_empty() or fingerprint(game) != original:
		return CHANGED
	if DirAccess.copy_absolute(game.path_join(program), helper, 493) != OK or DirAccess.copy_absolute(game.path_join(pack), work.path_join("update.pck")) != OK:
		return FAILED
	if not write("plan", {"old":original, "new":next, "version":version, "digest":digest, "launch":launch}):
		return FAILED
	var pid := Processes.start_helper(helper, id)
	if pid <= 0:
		return FAILED
	var until := Time.get_ticks_msec() + 30000
	while Time.get_ticks_msec() < until:
		var ready := read("ready")
		if int(ready.get("pid", 0)) == pid and ready.get("id") == id:
			return "" if write("go", ready) else FAILED
		if OS.get_name() != "Windows" and not OS.is_process_running(pid):
			break
		await (Engine.get_main_loop() as SceneTree).create_timer(0.1).timeout
	return FAILED


# The helper receives go only from the matching attempt and never writes into
# another attempt's work directory. A live helper is not an interrupted update.
func finish(token: String) -> void:
	if not existing() or token != id or helper != OS.get_executable_path():
		return
	var me := Processes.owner()
	if me.is_empty():
		return
	me.id = id
	if not write("ready", me):
		return
	var tree := Engine.get_main_loop() as SceneTree
	var until := Time.get_ticks_msec() + 35000
	while read("go").is_empty():
		if Time.get_ticks_msec() >= until or not FileAccess.file_exists(work.path_join("owner")):
			return
		await tree.create_timer(0.1).timeout
	var owner := read("owner")
	if read("go") != me or owner.get("id") != id or owner.version != Updater.current_version():
		return
	var plan := read("plan")
	until = Time.get_ticks_msec() + 60000
	while Processes.alive(owner):
		if Time.get_ticks_msec() >= until:
			write("result", {"error":IN_USE})
			return
		await tree.create_timer(0.25).timeout
	var error := replace(plan, me)
	# Reporting and launch are outside replacement. Neither can roll it back.
	write("result", {"error":error})
	if error == "" and plan.launch:
		var pid := OS.create_process("/usr/bin/open", ["-n", game]) if OS.get_name() == "macOS" else OS.create_process(game.path_join(program), [])
		if pid <= 0:
			write("result", {"error":"Open Neon Brass to finish the update."})


func replace(plan: Dictionary, me: Dictionary) -> String:
	if not Files.game_only(game):
		return Files.OTHER_FILES
	if plan.is_empty() or read("go") != me or read("plan") != plan or game == backup:
		return CHANGED
	if fingerprint(game) != plan.old or fingerprint(candidate) != plan.new or FileAccess.get_sha256(downloads.path_join("archive")) != plan.digest:
		return CHANGED
	if not Processes.is_unused(game.path_join(program)):
		return IN_USE
	if _exchange():
		# Do not undo the exchange if giving the previous copy its visible
		# name fails. Confirmation can also find it in the exchange slot.
		if not DirAccess.dir_exists_absolute(backup) and not FileAccess.file_exists(backup):
			DirAccess.rename_absolute(candidate, backup)
		return ""
	# Where exchange is unavailable, keep a visible, runnable previous copy
	# across the gap. Never replace an earlier backup or retry a failed launch.
	if DirAccess.dir_exists_absolute(backup) or FileAccess.file_exists(backup) or DirAccess.rename_absolute(game, backup) != OK:
		return FAILED
	if DirAccess.rename_absolute(candidate, game) == OK:
		return ""
	if not DirAccess.dir_exists_absolute(game) and DirAccess.rename_absolute(backup, game) == OK and fingerprint(game) == plan.old:
		return "The update stopped. Version %s is still installed." % read("owner").version
	return KEPT + backup


func _exchange() -> bool:
	match OS.get_name():
		"macOS":
			var swap := """ObjC.bindFunction("renamex_np", ["int", ["char *","char *","int"]]);
function run(a) { if ($.renamex_np(a[0],a[1],2) !== 0) throw Error("exchange unavailable"); }"""
			return OS.execute("/usr/bin/osascript", ["-l", "JavaScript", "-e", swap, game, candidate], [], true) == 0
		"Linux":
			return OS.execute("/bin/mv", ["--exchange", "--no-copy", "-T", game, candidate], [], true) == 0
	return false


## Only the intended game reaching the menu may retire the previous game.
## Reconstruct a successful swap even when the helper could not write its result.
func confirm(version: String) -> Dictionary:
	if not existing() or live():
		return {}
	var plan := read("plan")
	var why: String = read("result").get("error", "")
	var message := "The update stopped. Version %s is still installed." % version
	var retry := true
	if read("go").get("id") == id and not plan.is_empty() and version == plan.version and fingerprint(game) == plan.new:
		retry = false
		message = "Updated to %s." % version
		var old := candidate if DirAccess.dir_exists_absolute(candidate) else backup
		if DirAccess.dir_exists_absolute(old) and (fingerprint(old) != plan.old or not retire(old)):
			message = KEPT + old
	elif why != "" and (why != KEPT + backup or DirAccess.dir_exists_absolute(backup)):
		# A player may already have restored the visible backup by hand.
		message = why
	discard()
	return {"message":message, "retry":retry}
