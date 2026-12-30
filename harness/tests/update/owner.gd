extends SceneTree
## The harness stops this actual second process. No shared settings or app files.
const Attempt = preload("res://runner/update_attempt.gd")

func _init() -> void:
	var path := OS.get_environment("NB_TEST_INSTALL")
	var attempt := Attempt.new(path)
	var action := OS.get_environment("NB_TEST_ACTION")
	var error := attempt.reserve("0.1.1")
	if action == "busy":
		print("BUSY ", error == Attempt.BUSY)
		quit(0 if error == Attempt.BUSY else 1)
		return
	if error != "":
		print(error)
		quit(1)
		return
	if action == "hold":
		DirAccess.make_dir_recursive_absolute(attempt.downloads)
		FileAccess.open(attempt.downloads.path_join("archive.part"), FileAccess.WRITE).store_string("partial")
		print("RESERVED ", attempt.id)
		return
	print("CLAIMED ", attempt.id)
	attempt.discard()
	quit()
