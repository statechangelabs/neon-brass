extends Node
## DEV (#51, docs/orders.md): player orders through the real UI, end to end. main.gd starts a spectate match whose P1 is
## a coached LLM seat (OpenAI-compatible backend) and P2 a scripted bot; this node answers P1 from an in-process mock
## server (ai/tests/mock_llm_server.gd), so no model is needed.
##   godot --path game --resolution 1600x900 -- --spectate [--ruleset=v2] --orders-check[=<dir>]
## Either ruleset: main.gd gives P1 a strategy that opens with Fast expand on v2 and Economy first on v1.
## Checks: the P1 card shows the strategy and the order controls; vision is locked to P1's fog (F2 refuses); a quick
## order wakes the seat out of its wait() and the next request carries the ORDERS block with strategy and order; the
## system message never changes and never holds ORDERS; the card shows the woken decision's PLAN; Enter focuses the order
## box and a typed order reaches the model. Prints {"orders_check": "pass"|"fail", "checks": {...}}, saves
## screenshots to <dir> when given, quits (exit 0 / 1).

const Mock = preload("res://ai/tests/mock_llm_server.gd")
const Orders = preload("res://ai/orders.gd")

var out_dir := ""
var g: GameScreen
var mock: RefCounted
var checks := {}
var notes := {}
var decisions: Array = []   # P1 decision ticks


static func _sse(obj: Dictionary) -> String:
	return "data: " + JSON.stringify(obj) + "\n\n"


func _reply(plan: String) -> Dictionary:
	return {"type": "text/event-stream", "chunks": [
		_sse({"choices": [{"delta": {"content": "PLAN: " + plan}}]}),
		_sse({"choices": [{"delta": {"tool_calls": [{"index": 0, "id": "w", "function": {"name": "wait", "arguments": "{\"ticks\": 200}"}}]}}]}),
		_sse({"choices": [], "usage": {"prompt_tokens": 900, "completion_tokens": 20}}),
		"data: [DONE]\n\n"]}


func _ready() -> void:
	mock = Mock.new()
	if not mock.start():
		_finish("mock server could not listen")
		return
	mock.routes["/v1/models"] = {"chunks": [JSON.stringify({"data": [{"id": "mock"}]})]}
	mock.routes["/v1/chat/completions"] = _reply("Expanding to the natural while I scout.")
	var gs := get_parent().get_children().filter(func(c): return c is GameScreen)
	if gs.is_empty():
		_finish("no GameScreen (run with --spectate)")
		return
	g = gs[0]
	# Point P1 at the mock before the first decision (main.gd gave it a placeholder URL).
	var ctl: Object = g.driver.runner.agents[0]["controller"]
	ctl.client.base_url = mock.url() + "/v1"
	g.driver.decision.connect(func(p, info) -> void:
		if p == 0:
			decisions.append(int(info.tick)))
	_run.call_deferred()


func _requests() -> Array:
	return mock.requests.filter(func(r): return str(r.path).ends_with("/chat/completions"))


func _msgs(r: Dictionary) -> Array:
	var j: Variant = JSON.parse_string(str(r.body))
	return j.get("messages", []) if j is Dictionary else []


func _wait_until(cond: Callable, secs: float) -> bool:
	var t0 := Time.get_ticks_msec()
	while not cond.call():
		if Time.get_ticks_msec() - t0 > secs * 1000.0:
			return false
		await get_tree().process_frame
	return true


func _key(kc: Key) -> void:
	for pressed in [true, false]:
		var e := InputEventKey.new()
		e.keycode = kc
		e.physical_keycode = kc
		e.pressed = pressed
		Input.parse_input_event(e)
	await get_tree().process_frame
	await get_tree().process_frame

func _screen_touch(cam: CameraRig, index: int, pos: Vector2, down: bool) -> void:
	var e := InputEventScreenTouch.new()
	e.index = index
	e.position = pos
	e.pressed = down
	cam._screen_touch(e)

func _screen_drag(cam: CameraRig, index: int, from: Vector2, to: Vector2) -> void:
	var e := InputEventScreenDrag.new()
	e.index = index
	e.position = to
	e.relative = to - from
	cam._screen_drag(e)

func _phone_controls() -> void:
	var cam: CameraRig = g.world.cam
	g.set_auto_cam(false, false)
	var before := cam.focus_tile()
	var yaw := cam.orbit_degrees
	_screen_touch(cam, 0, Vector2(100, 200), true)
	_screen_drag(cam, 0, Vector2(100, 200), Vector2(140, 230))
	_screen_touch(cam, 0, Vector2(140, 230), false)
	checks["phone_drag_orbits_and_pans"] = absf(cam.orbit_degrees - yaw) > 1.0 and absf(cam.focus_tile().y - before.y) > 0.1
	var old_zoom := cam._target_dist
	_screen_touch(cam, 0, Vector2(100, 100), true)
	_screen_touch(cam, 1, Vector2(200, 100), true)
	_screen_drag(cam, 1, Vector2(200, 100), Vector2(260, 100))
	checks["phone_pinch_zooms"] = cam._target_dist < old_zoom
	_screen_touch(cam, 1, Vector2(260, 100), false)
	_screen_touch(cam, 0, Vector2(100, 100), false)
	var view_size := get_viewport().get_visible_rect().size
	var tap_at := Vector2(view_size.x * 0.72, view_size.y * 0.42)
	var tile: Variant = cam.screen_to_tile(tap_at)
	var old_focus := cam.focus_tile()
	_screen_touch(cam, 0, tap_at, true)
	_screen_touch(cam, 0, tap_at, false)
	_screen_touch(cam, 0, tap_at, true)
	_screen_touch(cam, 0, tap_at, false)
	checks["phone_double_tap_jumps"] = tile is Vector2 and cam.focus_tile().distance_to(tile) < 0.1 and cam.focus_tile().distance_to(old_focus) > 0.1
	var mini: Minimap = g.phone_console._map
	var mini_at := mini.size * Vector2(0.25, 0.75)
	var expected: Vector2 = mini_at / mini._scale()
	var before_mini := cam.focus_tile()
	var jumped: Array[Vector2] = []
	mini.jump.connect(func(tile: Vector2) -> void: jumped.append(tile))
	var touch := InputEventScreenTouch.new()
	touch.index = 2
	touch.position = mini_at
	touch.pressed = true
	mini._gui_input(touch)
	touch.pressed = false
	mini._gui_input(touch)
	notes["phone_minimap"] = "size=%s scale=%s event=%s focus=%s expected=%s" % [mini.size, mini._scale(), jumped, cam.focus_tile(), expected]
	checks["phone_minimap_jumps"] = not jumped.is_empty() and jumped[0].distance_to(expected) < 0.1 and cam.focus_tile().distance_to(before_mini) > 0.1

func _phone_lobby_and_setup() -> void:
	var main: Variant = get_parent()
	var request_count := _requests().size()
	main._show_phone_home()
	await get_tree().process_frame
	var home: Variant = main._screen
	checks["phone_lobby_choices"] = home.get_script().resource_path.ends_with("phone_lobby.gd") and home._buttons.size() == 3
	home.coach_setup.emit()
	await get_tree().process_frame
	var setup: Variant = main._screen
	checks["phone_coach_form_opened"] = setup != null and setup.get_script().resource_path.ends_with("phone_coach_setup.gd")
	if not checks["phone_coach_form_opened"]:
		return
	checks["phone_coach_requires_endpoint_and_model"] = setup._start.disabled
	setup._base_url.text = mock.url() + "/v1"
	setup._model.text = "mock"
	setup._key.text = "local-test-key"
	setup._strategy.text = "Defend the canal first."
	setup._refresh_start()
	checks["phone_coach_start_enables"] = not setup._start.disabled
	checks["phone_coach_key_is_secret"] = setup._key.secret
	checks["phone_coach_routes_to_match_start"] = setup.start_match.is_connected(Callable(main, "_phone_start_coached"))
	checks["phone_coach_setup_sends_no_request"] = _requests().size() == request_count
	setup.back.emit()
	await get_tree().process_frame
	checks["phone_coach_back_returns_lobby"] = main._screen.get_script().resource_path.ends_with("phone_lobby.gd")


func _shot(name: String) -> void:
	if out_dir == "":
		return
	DirAccess.make_dir_recursive_absolute(out_dir)
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(out_dir.path_join(name))


func _run() -> void:
	var card = g.hud.thinking.cards.get(0)
	checks["coached_card"] = card != null and card.coached and card._order_edit != null
	if not checks.coached_card:
		_finish("P1 card is not coached")
		return
	checks["first_decision"] = await _wait_until(func(): return decisions.size() >= 1 and _requests().size() >= 1, 30.0)
	if not checks.first_decision:
		_finish("no first decision from the mock")
		return
	var sys0: String = str(_msgs(_requests()[0])[0].get("content", ""))
	var user0: String = str(_msgs(_requests()[0])[1].get("content", ""))
	# The opening sentence of the strategy main.gd set for this ruleset (ai/orders.gd FIELDS).
	var opening := "Expand early" if GameData.is_v2() else "Build workers and economy first"
	notes["ruleset"] = "v2" if GameData.is_v2() else "v1"
	checks["strategy_on_card"] = card._orders_box.get_child(0).text.contains(opening)
	checks["strategy_in_first_prompt"] = user0.contains(Orders.HEADER) and user0.contains("- Strategy: " + opening) and not user0.contains("Latest order")
	checks["system_has_no_orders"] = not sys0.contains("ORDERS")
	checks["vision_locked_to_p1"] = g.vision == 0
	if g.phone_mode:
		_phone_controls()
	await _key(KEY_F2)
	checks["f2_keeps_lock"] = g.vision == 0
	await _shot("orders_1_start.png")

	# Quick order: the "Attack" button on the card.
	mock.routes["/v1/chat/completions"] = _reply("Following the order: all units attack now.")
	var n_req := _requests().size()
	var attack: Button = null
	var phone: PhoneConsole = g.phone_console if g.phone_mode else null
	var buttons: Array = phone._quick.get_children() if phone != null else card.find_children("*", "Button", true, false)
	for b: Variant in buttons:
		if b.text == "Attack":
			attack = b
	checks["quick_button"] = attack != null
	if attack == null:
		_finish("no Attack button")
		return
	var t_before := int(g.sim.tick)
	attack.pressed.emit()
	var order_tick: int = card._order_tick
	checks["order_accepted"] = order_tick >= t_before
	checks["order_reached_model"] = await _wait_until(func():
		return _requests().size() > n_req and str(_msgs(_requests().back())[1].get("content", "")).contains("Attack now with your whole army."), 20.0)
	await _wait_until(func(): return decisions.any(func(t): return t >= order_tick), 10.0)
	var woken := decisions.filter(func(t): return t >= order_tick)
	notes["order_tick"] = order_tick
	notes["decision_ticks"] = decisions.duplicate()
	# Without the wake-up the seat would sleep ~200 ticks after its last decision.
	checks["seat_woken"] = not woken.is_empty() and int(woken[0]) - order_tick <= 10
	if checks.order_reached_model:
		var m: Array = _msgs(_requests().back())
		checks["system_unchanged"] = str(m[0].get("content", "")) == sys0
		var u := str(m[1].get("content", ""))
		var at := u.find("- Strategy: " + opening)
		checks["block_order"] = at >= 0 and at < u.find("- Latest order (given at tick") and u.find("- Latest order") < u.find("\nTick ")
	checks["card_ack"] = await _wait_until(func(): return card._order_lbl.text.contains("Following the order"), 10.0)
	await _shot("orders_2_ack.png")

	# Enter focuses the order box; a typed order goes out.
	mock.routes["/v1/chat/completions"] = _reply("Holding the north bridge as ordered.")
	await _key(KEY_ENTER)
	var order_edit: LineEdit = phone._order_edit if phone != null else card._order_edit
	checks["enter_focuses_box"] = order_edit.has_focus()
	n_req = _requests().size()
	order_edit.text = "Hold the north bridge."
	order_edit.text_submitted.emit(order_edit.text)
	checks["typed_order_reached_model"] = await _wait_until(func():
		return _requests().size() > n_req and str(_msgs(_requests().back())[1].get("content", "")).contains("Hold the north bridge."), 20.0)
	checks["box_released"] = not order_edit.has_focus() and order_edit.text == ""
	await _wait_until(func(): return card._order_lbl.text.contains("Holding the north bridge"), 10.0)
	await _shot("orders_3_typed.png")
	if g.phone_mode:
		await _phone_lobby_and_setup()
	_finish("")


func _finish(err: String) -> void:
	var ok := err == "" and not checks.is_empty() and checks.values().all(func(v): return v == true)
	var out := {"orders_check": "pass" if ok else "fail", "checks": checks, "notes": notes}
	if err != "":
		out["error"] = err
	if g and g.driver:
		g.driver.end_match()   # complete trace (match_end) for harness/validate_traces.py
		out["trace"] = str(g.driver.runner.trace_path) if g.driver.runner else ""
	print(JSON.stringify(out))
	if mock:
		mock.stop()
	get_tree().quit(0 if ok else 1)
