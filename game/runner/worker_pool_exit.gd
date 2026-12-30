class_name GameExit
extends Node
## Godot 4.7.2 shutdown shim for https://github.com/godotengine/godot/issues/126038.
## First autoload, last child to exit. Remove the queue markers and drain when the
## supported engine wakes idle workers after its low-priority queue empties.

const MARK_EVERY_MS := 500
const STALLED_MS := 30_000   # Intel Vulkan took 15 s to drain, including gaps up to 9 s.
const STALL_MESSAGE := "No low-priority queue progress for 30 seconds after game shutdown. Ending this process."

var _markers: Array[int] = []
var _next_mark := 0

## Godot can flush pending resources even with presentation disabled. Retire the
## game viewport too so the flush cannot draw a last frame and request pipelines.
static func _stop_rendering(tree: SceneTree) -> void:
	RenderingServer.render_loop_enabled = false
	RenderingServer.viewport_set_active(tree.root.get_viewport_rid(), false)

static func request(tree: SceneTree, code := 0) -> void:
	_stop_rendering(tree)
	tree.quit(code)

func _ready() -> void:
	set_process(DisplayServer.get_name() != "headless" and not OS.has_feature("web"))
	get_tree().root.close_requested.connect(_window_close)

func _window_close() -> void:
	if get_tree().auto_accept_quit:
		_stop_rendering(get_tree())

## A few tiny native calls interleaved with compilation let us distinguish a long
## queue from a stuck one. A marker first submitted on quit cannot show progress.
func _process(_delta: float) -> void:
	var now := Time.get_ticks_msec()
	if now >= _next_mark:
		_next_mark = now + MARK_EVERY_MS
		_reclaim()
		_mark()

func _mark() -> void:
	_markers.append(WorkerThreadPool.add_task(Time.get_ticks_usec, false, "Neon Brass rendering"))

func _reclaim() -> bool:
	var before := _markers.size()
	while not _markers.is_empty() and WorkerThreadPool.is_task_completed(_markers[0]):
		# Waiting on a completed task only releases its slot.
		WorkerThreadPool.wait_for_task_completion(_markers.pop_front())
	return before != _markers.size()

func _exit_tree() -> void:
	# The match driver has finished its trace and replay. Settings save on change.
	# An update has already handed the staged install to the platform helper.
	RenderingServer.render_loop_enabled = false
	AudioServer.set_bus_mute(0, true)
	if OS.has_feature("web"):
		return
	_withdraw_window()
	_mark()
	var last_progress := Time.get_ticks_msec()
	while not _markers.is_empty():
		if _reclaim():
			last_progress = Time.get_ticks_msec()
		elif Time.get_ticks_msec() - last_progress >= STALLED_MS:
			# Last resort after all saves. Returning with queued work can strand Godot
			# forever. Only this game process may end, never the updater or another copy.
			push_error(STALL_MESSAGE)
			var pid := OS.get_process_id()
			if pid > 0:
				OS.kill(pid)
			return
		else:
			OS.delay_usec(1000 if Time.get_ticks_msec() - last_progress >= 10 else 100)

func _withdraw_window() -> void:
	if DisplayServer.get_name() == "headless" or OS.get_cmdline_args().has("--embedded"):
		return
	# Godot won't hide its root Window. Minimize just the game's own desktop window.
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_MINIMIZED)
	# AppKit can ignore minimize for a borderless window. Move it clear of every screen.
	if DisplayServer.get_name() == "macOS" and DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_MINIMIZED:
		var left := 0
		for screen in DisplayServer.get_screen_count():
			left = mini(left, DisplayServer.screen_get_position(screen).x)
		DisplayServer.window_set_position(Vector2i(left - DisplayServer.window_get_size_with_decorations().x - 64, 0))
