extends Node
## Diagnostic build for #186. Low-priority markers measure the queue age while the game runs.
## An independent high-priority job tests whether a sleeping worker will take new work.

var pending: Array[int] = []
var posted := 0
var next_sample := 0
var peak := 0
var last_done := 0

func _post() -> void:
	pending.append(WorkerThreadPool.add_task(Time.get_ticks_usec, false, "queue progress"))
	posted += 1

func _advance() -> void:
	while not pending.is_empty() and WorkerThreadPool.is_task_completed(pending[0]):
		WorkerThreadPool.wait_for_task_completion(pending.pop_front())
		last_done = Time.get_ticks_msec()

func _process(_delta: float) -> void:
	if DisplayServer.get_name() == "headless" or Time.get_ticks_msec() < next_sample:
		return
	next_sample = Time.get_ticks_msec() + 500
	_advance()
	peak = maxi(peak, pending.size())
	_post()

func _exit_tree() -> void:
	var start := Time.get_ticks_msec()
	_advance()
	_post()
	var high := -1
	var high_done := 0
	var next_log := 250
	var woke := false
	var sampled := false
	while not pending.is_empty():
		_advance()
		var age := Time.get_ticks_msec() - start
		if high >= 0 and WorkerThreadPool.is_task_completed(high):
			WorkerThreadPool.wait_for_task_completion(high)
			high_done += 1
			high = -1
		if age >= next_log:
			print("EXIT_QUEUE pid=", OS.get_process_id(), " ms=", age, " sent=", posted, " low_left=", pending.size(),
				" peak=", peak, " last_progress_ms=", last_done - start, " high_done=", high_done,
				" memory=", OS.get_static_memory_usage())
			next_log += 1000
			if age >= 2000 and high < 0:
				high = WorkerThreadPool.add_task(Time.get_ticks_usec, true, "wake probe")
				woke = true
			if not sampled and OS.get_environment("NB_EXIT_SAMPLE") != "" and OS.get_name() == "macOS":
				sampled = true
				var file := OS.get_environment("NB_EXIT_SAMPLE") + "-" + str(OS.get_process_id()) + ".sample"
				OS.create_process("/usr/bin/sample", [str(OS.get_process_id()), "3", "10", "-file", file])
		if not pending.is_empty():
			OS.delay_usec(100 if age < 250 else 1000)
	if high >= 0 and WorkerThreadPool.is_task_completed(high):
		WorkerThreadPool.wait_for_task_completion(high)
	print("EXIT_DRAIN pid=", OS.get_process_id(), " ms=", Time.get_ticks_msec() - start, " markers=", posted,
		" peak=", peak, " probe_sent=", woke, " high_done=", high_done)
