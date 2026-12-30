extends SceneTree
## Run with a renderer. Advance the shot clock explicitly, letting the real decoders play in between.
## scripts/godot_offscreen.py --audio-driver Dummy --path game -s res://ui/dev/gallery_test.gd -- --look=first

var bad := []
var checks := 0

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		bad.append(label)

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	if DisplayServer.get_name() == "headless":
		printerr("The gallery needs a renderer")
		quit(1)
		return
	var menu := MainMenu.new()
	root.add_child(menu)
	var gallery = menu._pages.get_node("MenuGallery")
	gallery.set_process(false)
	check(gallery._current == null, "a movie was opened on the first frame")
	# Exercise both playback paths without writing a player's settings.
	for still in [false, true]:
		for i in gallery.SHOTS.size():
			gallery._stills = still
			gallery._advance()
			gallery._process(0.4)
			await process_frame
			check(gallery.find_children("*", "VideoStreamPlayer", false, false).size() <= 2, "too many players")
			gallery._process(0.6)
			await process_frame
			await process_frame
			var item = gallery._current
			var name: String = gallery.SHOTS[(gallery._first + i) % gallery.SHOTS.size()][0]
			if i == 0 and still:
				check(name != "fall", "second round repeats the first shot")
			if name == "orders":
				check(gallery._order != null and gallery._order.get_global_rect().end.y < 510, "model card covers the invitation")
				menu._update = {"version": "1.2.3"}
				menu._show_notice()
				gallery._process(0.01)
				check(not gallery._order.visible, "order card behind update notice")
				menu.find_child("LaterButton", true, false).pressed.emit()
				await process_frame
				gallery._process(0.01)
				check(gallery._order.visible, "order card missing after Later")
			if still:
				check(item is TextureRect and item.texture != null, name + " still")
			else:
				check(item is VideoStreamPlayer and item.is_playing(), name + " film")
			check(item.mouse_filter == Control.MOUSE_FILTER_IGNORE, name + " intercepts input")
			check(gallery._caption.get_global_rect().end.x <= 1050, name + " covers the invitation")
			check(gallery._outgoing == null, name + " retained a previous shot")
		gallery._advance()
		gallery._process(1.0)
		await process_frame
		check(gallery._current == null and gallery._outgoing == null, "city did not return")
	gallery._stills = false
	for i in 22:
		gallery._process(0.1)
	check(gallery.reduced(), "slow frames did not switch to stills")
	gallery._stills = false
	gallery._advance()
	gallery._process(0.4)
	menu._open_settings()
	await process_frame
	await process_frame
	check(not is_instance_valid(gallery), "gallery survived leaving the start page")
	check(not ResourceLoader.has_cached("res://assets/ui/gallery/fall.ogv"), "first video still held")
	menu.queue_free()
	await process_frame
	print(JSON.stringify({"gallery": "pass" if bad.is_empty() else "fail", "checks": checks, "bad": bad}))
	quit(0 if bad.is_empty() else 1)
