extends Node
## Godot 4.7.2 shutdown shim for https://github.com/godotengine/godot/issues/126038.
## The first autoload exits last, for the game and for standalone SceneTree scripts.
## Remove it when the supported engine wakes idle workers after the low queue drains.

const LIMIT_MS := 2000

func _exit_tree() -> void:
	# A native marker at the back of the same FIFO runs after the older queued jobs
	# have gone to workers, while the pool can still collect idle acknowledgements.
	var tail := WorkerThreadPool.add_task(Time.get_ticks_usec, false, "Neon Brass exit")
	var deadline := Time.get_ticks_msec() + LIMIT_MS
	while not WorkerThreadPool.is_task_completed(tail):
		if Time.get_ticks_msec() >= deadline:
			push_warning("Low-priority work still queued at shutdown. Returning control to Godot.")
			return
		OS.delay_usec(100)
	# Reclaim the completed task. This call on an unfinished task has no deadline.
	WorkerThreadPool.wait_for_task_completion(tail)
