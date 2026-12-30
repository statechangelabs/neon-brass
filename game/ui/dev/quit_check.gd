extends SceneTree
## A real process exit with native work outstanding. See scripts/quit_check.py.
## No scene or GDScript object is captured by a job that can outlive it.

# The separate, opt-in limit checks run only inside the disposable test process.
# Keep this native semaphore alive beyond child teardown.
var blocked := Semaphore.new()

class LoadAtExit extends Node:
	func _exit_tree() -> void:
		if OS.get_cmdline_user_args().has("--slow"):
			# Fill every low slot three times. The tail takes over 30 seconds
			# but each wave retires another marker after about 11 seconds.
			var threads := int(ProjectSettings.get_setting("threading/worker_pool/max_threads"))
			if threads < 0:
				threads = OS.get_processor_count()
			var ratio := float(ProjectSettings.get_setting("threading/worker_pool/low_priority_thread_ratio"))
			var slots := maxi(1, int(threads * ratio))
			for wave in 3:
				for i in slots:
					WorkerThreadPool.add_task(OS.delay_msec.bind(11000), false, "simulated slow compilation")
				get_node("/root/WorkerPoolExit")._mark()
			print("SLOW_WAVES ", slots)
			return
		if OS.get_cmdline_user_args().has("--stall"):
			var gate: Semaphore = get_tree().get("blocked")
			for i in OS.get_processor_count():
				WorkerThreadPool.add_task(gate.wait, false, "simulated driver stall")
			print("STALLED_QUEUE")
			return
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
	root.tree_exiting.connect(_after_autoload)
	_leave.call_deferred()

func _after_autoload() -> void:
	print("EXIT_DRAINED muted=", AudioServer.is_bus_mute(0), " rendering=", RenderingServer.render_loop_enabled)

func _leave() -> void:
	var window_close := OS.get_cmdline_user_args().has("--close")
	print("EXIT_ROUTE ", "window" if window_close else "quit", " display=", DisplayServer.get_name())
	if window_close:
		root.close_requested.emit()
	else:
		preload("res://runner/worker_pool_exit.gd").request(self)
	print("EXIT_REQUEST rendering=", RenderingServer.render_loop_enabled)
