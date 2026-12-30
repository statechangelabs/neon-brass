extends SceneTree
## A real process exit with native work outstanding. See scripts/quit_check.py.
## No scene or GDScript object is captured by a job that can outlive it.

class LoadAtExit extends Node:
	func _exit_tree() -> void:
		var bytes := PackedByteArray()
		bytes.resize(1024 * 1024)
		var job := Marshalls.raw_to_base64.bind(bytes)
		var count := maxi(4, OS.get_processor_count())
		var last := -1
		for i in count:
			last = WorkerThreadPool.add_task(job, false, "exit check")
		print("EXIT_LOAD ", count, " outstanding=", not WorkerThreadPool.is_task_completed(last))

func _initialize() -> void:
	root.add_child(LoadAtExit.new())
	_leave.call_deferred()

func _leave() -> void:
	var window_close := OS.get_cmdline_user_args().has("--close")
	print("EXIT_ROUTE ", "window" if window_close else "quit", " display=", DisplayServer.get_name())
	if window_close:
		root.close_requested.emit()
	else:
		quit()
