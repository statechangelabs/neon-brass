extends Node
## Keep project classes out of this script's dependencies. Loading Main parses the
## match and renderer too. The player can see the city and hear the song meanwhile.

const MAIN := "res://main.tscn"
const CITY := "res://assets/ui/foundry/title_street.webp"

func _ready() -> void:
	if not _opening():
		add_child(load(MAIN).instantiate())
		return
	var painting := city()
	add_child(painting)
	await RenderingServer.frame_post_draw
	var painted := Time.get_ticks_msec()

	# Main reuses this same mixer. Asking for the same playlist keeps its position.
	var audio = load("res://ui/audio_manager.gd")
	audio.install(self)
	audio.music("menu")
	var log_start := "--audio-log" in OS.get_cmdline_user_args()
	var playing := -1
	ResourceLoader.load_threaded_request(MAIN)
	while ResourceLoader.load_threaded_get_status(MAIN) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		if log_start and playing < 0 and audio.is_live() and audio._inst._music_a.playing:
			playing = Time.get_ticks_msec()
		await get_tree().process_frame
	var scene := ResourceLoader.load_threaded_get(MAIN) as PackedScene
	if scene == null:
		push_error("Could not load the main scene")
		get_tree().quit(1)
		return
	painting.queue_free()
	add_child(scene.instantiate())
	if log_start:
		await RenderingServer.frame_post_draw
		print(JSON.stringify({"opening_ms": {"painting": painted, "player": playing, "menu": Time.get_ticks_msec()}}))

## Only a normal desktop launch takes the painted entrance. Let Main handle
## every command line mode directly, without playing any menu music first.
func _opening() -> bool:
	if DisplayServer.get_name() == "headless" or OS.has_feature("web"):
		return false
	for arg in OS.get_cmdline_user_args():
		if arg != "--audio-log" and not arg.get_slice("=", 0) in ["--look", "--screenshot", "--shot-after"]:
			return false
	return true

static func city() -> TextureRect:
	var painting := TextureRect.new()
	painting.texture = load(CITY)
	painting.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	painting.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	painting.mouse_filter = Control.MOUSE_FILTER_IGNORE
	painting.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	return painting
