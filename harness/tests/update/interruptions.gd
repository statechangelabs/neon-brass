extends SceneTree
## Real moves of tiny generated games. Stop at each recorded state and resume
## from disk with a fresh instance of the transaction, as the next menu does.
const Attempt = preload("res://runner/update_attempt.gd")
const Process = preload("res://runner/update_process.gd")
# Simulate an unavailable exchange. Removing the candidate between the
# final check and the second rename exercises the real rollback path.
class Fallback extends "res://runner/update_attempt.gd":
	var lose_new := false

	func _exchange() -> bool:
		if lose_new:
			retire(candidate)
		return false

var passed := 0
var failed := 0


func _init() -> void:
	_run.call_deferred()


func check(condition: bool, name: String) -> void:
	if condition:
		passed += 1
	else:
		failed += 1
		print("FAIL ", name)


func mock_game(folder: String, body: String) -> void:
	for path in Attempt.Files.FILES[OS.get_name()]:
		var dest := folder.path_join(path)
		DirAccess.make_dir_recursive_absolute(dest.get_base_dir())
		FileAccess.open(dest, FileAccess.WRITE).store_string(body)


func _run() -> void:
	var identity := Process.owner()
	check(not identity.is_empty() and Process.alive(identity), "own boot and start time")
	check(not Process.alive({"pid":OS.get_process_id(), "stamp":"earlier/boot"}), "reused PID")
	for step in ["download", "prepare", "handoff", "changed", "incomplete", "rollback", "manual", "fallback", "late", "confirm"]:
		_exercise(step, identity)
	print("Installer interruptions: %d passed, %d failed" % [passed, failed])
	quit(0 if failed == 0 else 1)


func _exercise(step: String, identity: Dictionary) -> void:
	var area := OS.get_user_data_dir().path_join(step)
	var game := area.path_join("O’Neil's ‘ ’ ‚ ‛ game.app")
	mock_game(game, "original")
	var first := Fallback.new(game) if step in ["fallback", "rollback"] else Attempt.new(game)
	var second := Attempt.new(game)
	check(first.reserve("0.1.1").is_empty(), "reserve " + step)
	check(second.reserve("0.1.1") == Attempt.BUSY, "busy " + step)
	var stale := first.read("owner")
	stale.stamp = "different/boot"
	check(first.write("owner", stale), "record interrupted owner " + step)
	DirAccess.make_dir_recursive_absolute(first.downloads)
	if step in ["download", "prepare"]:
		FileAccess.open(first.downloads.path_join("archive.part"), FileAccess.WRITE).store_string("partial")
		if step == "prepare":
			mock_game(first.candidate, "next")
		check(second.reserve("0.1.1").is_empty(), "retry " + step)
		check(not DirAccess.dir_exists_absolute(first.downloads) and not DirAccess.dir_exists_absolute(first.work), "removed stale " + step)
		second.discard()
		return
	mock_game(first.candidate, "next")
	var plan := {"old":first.fingerprint(game), "new":first.fingerprint(first.candidate),
		"version":"0.1.2", "digest":"archive".sha256_text(), "launch":false}
	FileAccess.open(first.downloads.path_join("archive"), FileAccess.WRITE).store_string("archive")
	first.write("plan", plan)
	identity = identity.duplicate()
	identity.id = first.id
	first.write("ready", identity)
	check(second.confirm("0.1.1").is_empty(), "no interrupted message for live helper " + step)
	if step == "handoff":
		check(first.replace(plan, identity) == Attempt.CHANGED, "no approval means no move")
		first.discard()
		return
	first.write("go", identity)
	if step in ["changed", "incomplete"]:
		if step == "changed":
			FileAccess.open(game.path_join("note.txt"), FileAccess.WRITE).store_string("mine")
			check(first.replace(plan, identity) == Attempt.Files.OTHER_FILES, "folder changed before replacement")
			check(FileAccess.get_file_as_string(game.path_join("note.txt")) == "mine", "late file intact")
			DirAccess.remove_absolute(game.path_join("note.txt"))
		else:
			FileAccess.open(first.downloads.path_join("archive"), FileAccess.WRITE).store_string("short")
			check(first.replace(plan, identity) == Attempt.CHANGED, "saved bytes changed after approval")
		first.write("ready", stale)
		check(second.confirm("0.1.1").get("retry", false), "retry interrupted update")
		check(not DirAccess.dir_exists_absolute(first.lock), "no stranded reservation")
		return
	if step == "manual":
		check(DirAccess.rename_absolute(game, first.backup) == OK, "first move complete")
		first.write("result", {"error":"Your previous game is at " + first.backup})
		first.write("ready", stale)
		check(DirAccess.rename_absolute(first.backup, game) == OK, "player restored the original")
		var resumed := second.confirm("0.1.1")
		check(resumed.get("retry", false) and resumed.message == "The update stopped. Version 0.1.1 is still installed.",
			"do not direct the player to a backup they already restored")
		return
	if step == "rollback":
		first.lose_new = true
		check(first.replace(plan, identity).contains("still installed"), "failed second move restores the original")
		check(first.fingerprint(game) == plan.old and not DirAccess.dir_exists_absolute(first.backup), "restoration verified")
		first.write("ready", stale)
		check(second.confirm("0.1.1").get("retry", false), "retry after rollback")
		return
	check(first.replace(plan, identity).is_empty(), "successful replacement " + step)
	var old := first.candidate if DirAccess.dir_exists_absolute(first.candidate) else first.backup
	check(first.fingerprint(old) == plan.old, "old game kept before menu")
	if step == "late":
		FileAccess.open(old.path_join("mine.txt"), FileAccess.WRITE).store_string("keep")
	first.write("ready", stale)
	var result := second.confirm("0.1.2")
	check(not result.get("retry", true), "missing result cannot undo swap")
	if step == "late":
		check(result.message.contains(old) and FileAccess.get_file_as_string(old.path_join("mine.txt")) == "keep", "name the kept file location")
	else:
		check(not DirAccess.dir_exists_absolute(old), "retire only at confirmation")
	check(not DirAccess.dir_exists_absolute(first.lock), "released " + step)
