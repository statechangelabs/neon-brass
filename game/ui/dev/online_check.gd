extends Node
## DEV (#74, docs/online.md): an online match through the real menus and a real match server. From the main menu:
## Play Online, Create match, CREATE MATCH; a headless second client (runner/online_cli.gd, scripted easy) joins with
## the code shown; this player selects its HQ and trains a worker with Q; the other client drops at tick 300 and stays
## away, so the match ends in this player's favour once the grace window runs out. Then Quick match: searching, Cancel.
## Prints {"online_check": "pass"|"fail", ...} and quits.
##   godot --path game -- --online-check[=<dir for screenshots>] [--online-server=ws://127.0.0.1:8799]
## The server: --online-server, else $NB_ONLINE_SERVER, else data/online.json. Start a local one with
## scripts/online_server.sh (a 10 s grace window keeps this check short).

var out_dir := ""
var server := ""
var checks := {}
var notes := {}
var submitted: Array = []
var _peer_pid := -1


func _ready() -> void:
	_run.call_deferred()


func _frames(n: int) -> void:
	for _i in n:
		await get_tree().process_frame


func _wait(s: float) -> void:
	await get_tree().create_timer(s).timeout


func _shot(name: String) -> void:
	if out_dir == "":
		return
	await _frames(2)
	DirAccess.make_dir_recursive_absolute(out_dir)
	get_viewport().get_texture().get_image().save_png(out_dir.path_join(name + ".png"))


func _mouse(btn: MouseButton, pos: Vector2, pressed: bool) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = btn
	e.pressed = pressed
	e.position = pos
	e.global_position = pos
	get_viewport().push_input(e, true)


func _click(pos: Vector2) -> void:
	var m := InputEventMouseMotion.new()
	m.position = pos
	m.global_position = pos
	get_viewport().push_input(m, true)
	await _frames(1)
	_mouse(MOUSE_BUTTON_LEFT, pos, true)
	await _frames(1)
	_mouse(MOUSE_BUTTON_LEFT, pos, false)
	await _frames(2)


func _key(k: Key) -> void:
	for pressed in [true, false]:
		var e := InputEventKey.new()
		e.keycode = k
		e.physical_keycode = k
		e.pressed = pressed
		get_viewport().push_input(e, true)
		await _frames(1)


## The visible button with this text anywhere under the scene root, or null.
func _button(text: String) -> Button:
	var stack: Array = [get_tree().root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is Button and (n as Button).text == text and (n as Button).is_visible_in_tree():
			return n
		stack.append_array(n.get_children())
	return null


func _press(text: String) -> bool:
	for _i in 120:
		var b := _button(text)
		if b != null:
			await _click(b.get_global_rect().get_center())
			return true
		await _frames(1)
	notes["missing_button"] = text
	return false


func _find(cls: String) -> Node:
	var stack: Array = [get_tree().root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n.get_script() != null and n.get_script().get_global_name() == cls:
			return n
		stack.append_array(n.get_children())
	return null


func _until(cond: Callable, secs: float) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(secs * 1000.0):
		if cond.call():
			return true
		await _frames(1)
	return false


func _visible_hq(g: GameScreen, owner: int) -> int:
	for id in g.world.visuals:
		var v: EntityVisual = g.world.visuals[id]
		if v.type == "hq" and v.owner_id == owner and not v.last_known:
			return id
	return -1


func _run() -> void:
	if server != "":
		OnlineMenu.server_override = server
	await _wait(1.0)
	# Main menu › Play Online: the server answers.
	checks["menu_has_play_online"] = await _press("Play Online")
	var om: OnlineMenu = _find("OnlineMenu")
	checks["server_online"] = await _until(func(): return om._status != null and om._status.text.begins_with("●"), 10.0)
	notes["server"] = OnlineMenu.server()
	await _shot("online_01_menu")
	# Create match: one seat (yours), the rules; CREATE MATCH shows a code.
	await _press("Create match")
	await _frames(5)
	var setup: MatchSetup = _find("MatchSetup")
	checks["create_page_one_seat"] = setup != null and setup.online == "create" and setup._slots.size() == 2 and not setup._slots[1].ctrl.is_visible_in_tree()
	await _shot("online_02_create")
	await _press("CREATE MATCH ›")
	checks["code_shown"] = await _until(func(): return om._lobby_code != null and is_instance_valid(om._lobby_code) and om._lobby_code.text.length() == 6, 10.0)
	var code: String = om._lobby_code.text if checks.code_shown else ""
	notes["code"] = code
	await _wait(0.5)
	await _shot("online_03_lobby")
	if code == "":
		_done()
		return
	# The other player: a headless client on this machine joins with the code, then drops at tick 300 for good.
	var args := ["--headless", "--path", ProjectSettings.globalize_path("res://"), "-s", "res://runner/online_cli.gd", "--",
		"--server=" + OnlineMenu.server(), "--join=" + code, "--p=scripted:easy", "--faction=suits",
		"--drop-at=300", "--offline-secs=600", "--timeout=180"]
	if out_dir != "":
		args.append("--out=" + out_dir.path_join("peer"))
	_peer_pid = OS.create_process(OS.get_executable_path(), args)
	checks["match_started"] = await _until(func(): return _find("GameScreen") != null and (_find("GameScreen") as GameScreen).world != null, 30.0)
	if not checks.match_started:
		_done()
		return
	var g: GameScreen = _find("GameScreen")
	g.driver.human_result.connect(func(cmd, r): submitted.append({"cmd": cmd, "r": r}))
	checks["online_seat_0_human"] = g.driver.online != null and g.local_player == 0 and not g.spectate and not g.hotseat
	checks["no_card_for_other_seat"] = not g.hud.thinking.cards.has(1)
	checks["no_speed_controls"] = not g.hud._pause_btn.visible and not g.hud.allow_rematch
	notes["engine_note"] = g.hud._engine_note.text
	# The starting orders (gather, rally) apply at a lockstep tick on both machines; their results arrive then.
	await _wait(3.0)
	checks["economy_orders_applied"] = submitted.size() >= 2 and submitted.all(func(s): return bool(s.r.get("ok", false)))
	var hq := _visible_hq(g, 0)
	if hq >= 0:
		var hv: EntityVisual = g.world.visuals[hq]
		await _click(g.world.cam.tile_to_screen(Vector2(hv.position.x, hv.position.z), hv.height * 0.5))
		checks["selects_own_hq"] = g.selection == [hq]
		await _key(KEY_Q)
		checks["train_applied"] = await _until(func(): return submitted.any(func(s): return s.cmd.get("tool") == "train" and bool(s.r.get("ok", false))), 3.0)
	await _key(KEY_P)
	checks["pause_refused"] = not g.driver.paused
	await _shot("online_04_match")
	# The other client drops at tick 300 and does not come back: the banner counts down, then the server ends it.
	checks["peer_away_shown"] = await _until(func(): return g.driver.online.peer_away, 40.0)
	await _wait(1.5)
	notes["net_status"] = g.hud._net.text if g.hud._net != null else ""
	await _shot("online_05_peer_away")
	checks["ended"] = await _until(func(): return g._ended, 60.0)
	var res: Dictionary = g.driver.online_result
	notes["result"] = res
	checks["won_by_disconnect"] = int(res.get("winner", -1)) == 0 and str(res.get("reason", "")) == "disconnect"
	await _wait(1.2)
	checks["end_has_no_rematch"] = _button("Rematch") == null and _button("Main menu") != null
	await _shot("online_06_end")
	var rp := str(g.driver.runner.summary.get("replay", ""))
	notes["replay"] = rp
	checks["replay_written"] = rp != "" and FileAccess.file_exists(rp)
	# Quick match: searching, then Cancel frees the queue.
	await _press("Main menu")
	await _wait(1.0)
	await _press("Play Online")
	await _press("Quick match")
	await _frames(5)
	await _press("FIND A MATCH ›")
	om = _find("OnlineMenu")
	checks["quick_searching"] = await _until(func(): return om._lobby_line != null and is_instance_valid(om._lobby_line) and om._lobby_line.text.begins_with("Searching"), 10.0)
	await _wait(2.2)
	await _shot("online_07_quick_searching")
	await _press("Cancel")
	checks["quick_cancelled"] = await _until(func(): return om._status != null and is_instance_valid(om._status) and om._status.text.contains("0 players waiting"), 10.0)
	_done()


func _done() -> void:
	if _peer_pid > 0 and OS.is_process_running(_peer_pid):
		OS.kill(_peer_pid)
	var ok := not checks.is_empty()
	for k in checks:
		ok = ok and bool(checks[k])
	print(JSON.stringify({"online_check": "pass" if ok else "fail", "checks": checks, "notes": notes}))
	get_tree().quit(0 if ok else 1)
