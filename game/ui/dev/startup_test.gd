extends SceneTree
## Keep project class names out of this probe so none of the game is loaded before the clock starts.
## scripts/godot_offscreen.py --audio-driver Dummy --path game -s res://ui/dev/startup_test.gd -- --audio-log
## Add --look=first to exercise the other desktop layout.

var mixer: Node
var menu: Control
var paint_ms := -1
var song_ms := -1
var buttons_ms := -1
var bad := []

func _initialize() -> void:
	if DisplayServer.get_name() == "headless":
		printerr("The startup test needs a renderer.")
		quit(1)
		return
	node_added.connect(_added)
	_run.call_deferred()

func _added(node: Node) -> void:
	if node.name == "AudioManager":
		mixer = node
	if node.get_script() and node.get_script().resource_path == "res://ui/main_menu.gd":
		menu = node

func _run() -> void:
	var started := Time.get_ticks_msec()
	var scene: Node = load(ProjectSettings.get_setting("application/run/main_scene")).instantiate()
	root.add_child(scene)
	current_scene = scene
	await RenderingServer.frame_post_draw
	paint_ms = Time.get_ticks_msec()
	var picture: Array = scene.find_children("*", "TextureRect", false, false)
	if menu or picture.is_empty() or not picture[0].texture or not picture[0].is_visible_in_tree():
		bad.append("first draw must have the painting while the menu is loading")
	while not menu:
		if mixer and mixer._music_a and mixer._music_a.playing and song_ms < 0:
			song_ms = Time.get_ticks_msec()
		await process_frame
	await RenderingServer.frame_post_draw
	buttons_ms = Time.get_ticks_msec()
	if song_ms < 0 or song_ms > buttons_ms:
		bad.append("the song did not start before the menu")
	if not mixer or mixer.stats.played.get("music.menu", 0) != 1:
		bad.append("the song should start just once")
	if menu.find_children("*", "Button", true, false).is_empty():
		bad.append("no menu buttons")
	if scene.find_children("*", "TextureRect", false, false).size() > 0:
		bad.append("the opening picture stayed behind the menu")
	print(JSON.stringify({"startup": "pass" if bad.is_empty() else "fail", "bad": bad,
		"ms": {"requested": started, "painting": paint_ms, "song": song_ms, "buttons": buttons_ms}}))
	quit(0 if bad.is_empty() else 1)
