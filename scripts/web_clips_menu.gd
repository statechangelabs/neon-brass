extends SceneTree
## Records a page of the game's menus for the landing page (#84). scripts/web_clips.sh runs it under Godot Movie
## Maker for its "menu" rows, as scripts/make_video.sh records a replay for the others. It is not part of the game.
##
##   godot --path game --write-movie out.avi --fixed-fps 30 -s <abs path>/scripts/web_clips_menu.gd -- \
##       --menu-page=online-create --menu-secs=11 --menu-fps=30 --menu-t=0 --menu-shift=260 \
##       --online-server=ws://127.0.0.1:8798
##
## The game opens its main menu at --menu-page (main_menu.gd reads that flag). For online-create, the script then
## presses CREATE MATCH ›, so the match server hands out a code and the page shows it, as it does for a player.
## Three things differ from the menu as played:
##   - the city behind the menu holds still where its slow drift is at --menu-t seconds, so the cross-fade that
##     closes the loop has no camera movement to blend (the rain, the smoke and the lights still move);
##   - the page is drawn --menu-shift pixels right of centre, so on the landing page the text card on the left
##     does not cover it;
##   - each frame takes at least one frame's time on the wall clock, so the code's expiry countdown, which follows
##     the wall clock, counts one second per second of the clip.
## Records --menu-secs seconds from the first frame, prints {"menu_clip": {...}} with the code shown, and quits.

var secs := 11.0
var fps := 30          # the same as Movie Maker's --fixed-fps
var menu_t := 0.0
var shift := 0.0
var server := ""
var page := ""
var _frames := 0
var _frame_us := 0
var _last_us := 0
var _code := ""


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		var v := a.get_slice("=", 1)
		if a.begins_with("--menu-secs="):
			secs = float(v)
		elif a.begins_with("--menu-fps="):
			fps = maxi(1, int(v))
		elif a.begins_with("--menu-t="):
			menu_t = float(v)
		elif a.begins_with("--menu-shift="):
			shift = float(v)
		elif a.begins_with("--online-server="):
			server = v
		elif a.begins_with("--menu-page="):
			page = v
	_frame_us = int(1000000.0 / float(fps))
	if server != "":
		OS.set_environment("NB_ONLINE_SERVER", server)
	root.add_child(load("res://main.tscn").instantiate())
	process_frame.connect(_on_frame)
	_run.call_deferred()


## Hold each frame to real time, and stop after `secs` of recorded frames.
func _on_frame() -> void:
	var now := Time.get_ticks_usec()
	if _last_us > 0 and now - _last_us < _frame_us:
		OS.delay_usec(_frame_us - (now - _last_us))
	_last_us = Time.get_ticks_usec()
	_frames += 1
	if _frames >= int(secs * fps):
		print(JSON.stringify({"menu_clip": {"page": page, "code": _code, "frames": _frames}}))
		quit()


func _find(cls: String) -> Node:
	var stack: Array = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n.get_script() != null and n.get_script().get_global_name() == cls:
			return n
		stack.append_array(n.get_children())
	return null


func _button(text: String) -> Button:
	var stack: Array = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is Button and (n as Button).text == text and (n as Button).is_visible_in_tree():
			return n
		stack.append_array(n.get_children())
	return null


func _fail(msg: String) -> void:
	printerr("web_clips_menu: ", msg)
	quit(1)


func _run() -> void:
	var menu: Node = null
	for _i in 60:
		menu = _find("MainMenu")
		if menu != null:
			break
		await process_frame
	if menu == null:
		_fail("no main menu")
		return
	# Hold the backdrop where its drift is at menu_t (main_menu.gd moves the camera in _process).
	menu.set("_t", menu_t)
	menu.call("_process", 0.0)
	menu.set_process(false)
	if not page.begins_with("online"):
		return
	var om: Control = null
	for _i in 60:
		om = _find("OnlineMenu") as Control
		if om != null:
			break
		await process_frame
	if om == null:
		_fail("no online page")
		return
	om.offset_left += shift
	om.offset_right += shift
	if page != "online-create":
		return
	var b: Button = null
	for _i in 120:
		b = _button("CREATE MATCH ›")
		if b != null:
			break
		await process_frame
	if b == null:
		_fail("no CREATE MATCH button")
		return
	b.pressed.emit()
	for _i in 300:
		var label = om.get("_lobby_code")
		if label != null and is_instance_valid(label) and str(label.text).length() == 6:
			_code = str(label.text)
			return
		await process_frame
	_fail("the server gave no code (is it running? see --online-server)")
