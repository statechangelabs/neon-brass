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
const Http = preload("res://ai/net/ai_http.gd")
const TraceWriterScript = preload("res://runner/trace_writer.gd")
const ReplayIOScript = preload("res://runner/replay_io.gd")
const OnlineMatchScript = preload("res://runner/online_match.gd")
const OpenAIClientScript = preload("res://ai/llm/openai_client.gd")

var out_dir := ""
var g: GameScreen
var mock: RefCounted
var checks := {}
var notes := {}
var decisions: Array = []   # P1 decision ticks
var private_probe_key := ""
var match_ended := false
var trace_receipt := ""


static func _sse(obj: Dictionary) -> String:
	return "data: " + JSON.stringify(obj) + "\n\n"


func _valid_node(node: Variant) -> bool:
	return node != null and is_instance_valid(node)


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

func _within(outer: Rect2, inner: Rect2) -> bool:
	return inner.position.x >= outer.position.x and inner.position.y >= outer.position.y \
		and inner.end.x <= outer.end.x and inner.end.y <= outer.end.y

func _within_slack(outer: Rect2, inner: Rect2, slack := 1.0) -> bool:
	return inner.position.x >= outer.position.x - slack and inner.position.y >= outer.position.y - slack \
		and inner.end.x <= outer.end.x + slack and inner.end.y <= outer.end.y + slack

func _rect_text(r: Rect2) -> String:
	return "(%.1f,%.1f %.1fx%.1f)" % [r.position.x, r.position.y, r.size.x, r.size.y]

func _usable_scroll_rect(scroll: ScrollContainer) -> Rect2:
	var sr := scroll.get_global_rect()
	var w := sr.size.x
	var h := sr.size.y
	var vbar := scroll.get_v_scroll_bar()
	if vbar != null and is_instance_valid(vbar) and vbar.is_visible_in_tree():
		w = minf(w, vbar.get_global_rect().position.x - sr.position.x)
	var hbar := scroll.get_h_scroll_bar()
	if hbar != null and is_instance_valid(hbar) and hbar.is_visible_in_tree():
		h = minf(h, hbar.get_global_rect().position.y - sr.position.y)
	return Rect2(sr.position, Vector2(maxf(0.0, w), maxf(0.0, h)))

## Laid-out bounds of a thinking/Notes scroll area: the scroll viewport stays inside `bounds`, has a
## positive usable inner area outside visible scrollbars, its content fits that width (vertical
## scrolling is allowed), every visible control stays inside the content and its parent, and labels
## which do not ask for truncation have room for their text.
func _layout_problems(scroll: ScrollContainer, content: Control, bounds: Rect2) -> Array:
	var bad: Array = []
	if scroll == null or not is_instance_valid(scroll) or content == null or not is_instance_valid(content):
		return ["missing scroll or content"]
	var sr := scroll.get_global_rect()
	if not scroll.is_visible_in_tree():
		bad.append("scroll hidden")
	if sr.size.x <= 0.5 or sr.size.y <= 0.5:
		bad.append("scroll has no size %s" % _rect_text(sr))
	if not _within_slack(bounds, sr):
		bad.append("scroll %s outside bounds %s" % [_rect_text(sr), _rect_text(bounds)])
	var usable := _usable_scroll_rect(scroll)
	if usable.size.x <= 0.5 or usable.size.y <= 0.5:
		bad.append("scroll usable viewport has no size %s (scroll %s)" % [_rect_text(usable), _rect_text(sr)])
	var cr := content.get_global_rect()
	if not content.is_visible_in_tree():
		bad.append("content hidden")
	if cr.size.x <= 0.5 or cr.size.y <= 0.5:
		bad.append("content has no size %s" % _rect_text(cr))
	if cr.position.x < usable.position.x - 1.0 or cr.end.x > usable.end.x + 1.0:
		bad.append("content width %s outside usable scroll %s (scroll %s)" % [_rect_text(cr), _rect_text(usable), _rect_text(sr)])
	for node in [content] + content.find_children("*", "Control", true, false):
		var ctl := node as Control
		if ctl == null or not is_instance_valid(ctl) or not ctl.is_visible_in_tree():
			continue
		var gr := ctl.get_global_rect()
		if gr.size.x <= 0.5 or gr.size.y <= 0.5:
			bad.append("%s has no size %s" % [ctl.get_class(), _rect_text(gr)])
		if gr.position.x < cr.position.x - 1.0 or gr.end.x > cr.end.x + 1.0:
			bad.append("%s x %.1f..%.1f outside content %.1f..%.1f" % [ctl.get_class(), gr.position.x, gr.end.x, cr.position.x, cr.end.x])
		if usable.size.x > 0.5 and (gr.position.x < usable.position.x - 1.0 or gr.end.x > usable.end.x + 1.0):
			bad.append("%s x %.1f..%.1f outside usable scroll %.1f..%.1f" % [ctl.get_class(), gr.position.x, gr.end.x, usable.position.x, usable.end.x])
		var parent := ctl.get_parent() as Control
		if parent != null and is_instance_valid(parent) and parent.is_visible_in_tree():
			var pr := parent.get_global_rect()
			if gr.position.x < pr.position.x - 1.0 or gr.end.x > pr.end.x + 1.0:
				bad.append("%s x %.1f..%.1f outside parent %.1f..%.1f" % [ctl.get_class(), gr.position.x, gr.end.x, pr.position.x, pr.end.x])
			if not (parent is ScrollContainer):
				if gr.position.y < pr.position.y - 1.0 or gr.end.y > pr.end.y + 1.0:
					bad.append("%s y %.1f..%.1f outside parent %.1f..%.1f" % [ctl.get_class(), gr.position.y, gr.end.y, pr.position.y, pr.end.y])
		if ctl is Label:
			var l := ctl as Label
			if not l.clip_text and l.text_overrun_behavior == TextServer.OVERRUN_NO_TRIMMING and l.max_lines_visible < 0:
				var need := l.get_minimum_size()
				if need.x > l.size.x + 1.0 or need.y > l.size.y + 1.0:
					bad.append("label '%s' needs %s in %s" % [l.text.left(24), _rect_text(Rect2(Vector2.ZERO, need)), _rect_text(Rect2(Vector2.ZERO, l.size))])
		elif ctl is RichTextLabel:
			var rt := ctl as RichTextLabel
			if rt.get_content_width() > rt.size.x + 1.0:
				bad.append("rich text width %.1f in %.1f" % [rt.get_content_width(), rt.size.x])
			if rt.fit_content and rt.get_content_height() > rt.size.y + 1.0:
				bad.append("rich text height %.1f in %.1f" % [rt.get_content_height(), rt.size.y])
	return bad

func _required_control_problems(prefix: String, required: Dictionary) -> Array:
	var bad: Array = []
	for label in required:
		var ctl := required[label] as Control
		if ctl == null or not is_instance_valid(ctl):
			bad.append("%s %s missing" % [prefix, label])
		elif not ctl.is_visible_in_tree():
			bad.append("%s %s hidden" % [prefix, label])
		elif ctl.get_global_rect().size.x <= 0.5 or ctl.get_global_rect().size.y <= 0.5:
			bad.append("%s %s has no size" % [prefix, label])
	return bad

func _coached_visibility_problems(cards: Dictionary) -> Array:
	var bad: Array = []
	var found := 0
	for node in cards.values():
		var card := node as ThinkingPanel.Card
		if card == null or not is_instance_valid(card) or not card.coached:
			continue
		found += 1
		if not card.is_visible_in_tree():
			bad.append("coached card hidden")
		if card.collapsed:
			bad.append("coached card collapsed")
		bad.append_array(_required_control_problems("coached card", {
			"body": card._body, "reasoning": card._text, "tool calls": card._tools, "stats": card._stats,
			"status": card._status, "orders box": card._orders_box, "order label": card._order_lbl,
			"order edit": card._order_edit}))
	if found == 0:
		bad.append("no coached card in thinking content")
	return bad

func _check_notes_layout(phone: PhoneConsole, orientation: String) -> void:
	var view_size := get_viewport().get_visible_rect().size
	var phone_ok := _valid_node(phone)
	var safe: Rect2 = phone._safe_rect(view_size) if phone_ok else Rect2()
	var notes_panel: Control = phone._notes if phone_ok else null
	var scroll: ScrollContainer = phone._notes_scroll if phone_ok else null
	var thinking: ThinkingPanel = phone._thinking if phone_ok else null
	if not _valid_node(notes_panel):
		notes_panel = null
	if not _valid_node(scroll):
		scroll = null
	if not _valid_node(thinking):
		thinking = null
	var content: Control = thinking
	var missing: Array = []
	if not phone_ok:
		missing.append("phone console")
	if notes_panel == null:
		missing.append("notes panel")
	if scroll == null:
		missing.append("notes scroll")
	if thinking == null:
		missing.append("thinking content")
	var notes_rect := notes_panel.get_global_rect() if notes_panel != null else Rect2()
	var scroll_rect := scroll.get_global_rect() if scroll != null else Rect2()
	var usable_rect := _usable_scroll_rect(scroll) if scroll != null else Rect2()
	var content_rect := content.get_global_rect() if content != null else Rect2()
	var has_cards := thinking != null and not thinking.cards.is_empty()
	var problems: Array = []
	if not missing.is_empty():
		problems.append("missing " + ", ".join(missing))
	else:
		problems.append_array(_layout_problems(scroll, content, safe))
		problems.append_array(_coached_visibility_problems(thinking.cards))
	checks["phone_notes_open_" + orientation] = phone_ok and notes_panel != null and notes_panel.visible \
		and scroll != null and scroll.is_visible_in_tree() and content != null and content.is_visible_in_tree() and has_cards
	checks["phone_notes_sheet_bounded_" + orientation] = notes_panel != null and _within_slack(safe, notes_rect)
	checks["phone_notes_scroll_bounded_" + orientation] = scroll != null and _within_slack(safe, scroll_rect) \
		and notes_panel != null and _within_slack(notes_rect, scroll_rect)
	checks["phone_notes_content_laid_out_" + orientation] = content != null and has_cards \
		and content_rect.size.x > 0.5 and content_rect.size.y > 0.5
	checks["phone_notes_content_no_overflow_" + orientation] = problems.is_empty()
	notes["phone_notes_bounds_" + orientation] = "notes=%s scroll=%s usable=%s content=%s safe=%s problems=%s" % [
		_rect_text(notes_rect), _rect_text(scroll_rect), _rect_text(usable_rect), _rect_text(content_rect),
		_rect_text(safe), problems.slice(0, 8)]

func _check_desktop_thinking(tag: String) -> void:
	var view_rect := Rect2(Vector2.ZERO, get_viewport().get_visible_rect().size)
	var scroll: ScrollContainer = null
	var thinking: ThinkingPanel = null
	if _valid_node(g) and _valid_node(g.hud):
		scroll = g.hud._think_scroll
		thinking = g.hud.thinking
	if not _valid_node(scroll):
		scroll = null
	if not _valid_node(thinking):
		thinking = null
	var content: Control = thinking
	var cards: Dictionary = thinking.cards if thinking != null else {}
	var missing: Array = []
	if scroll == null:
		missing.append("thinking scroll")
	if content == null:
		missing.append("thinking content")
	var scroll_rect := scroll.get_global_rect() if scroll != null else Rect2()
	var usable_rect := _usable_scroll_rect(scroll) if scroll != null else Rect2()
	var content_rect := content.get_global_rect() if content != null else Rect2()
	var has_cards := not cards.is_empty()
	var problems: Array = []
	if not missing.is_empty():
		problems.append("missing " + ", ".join(missing))
	else:
		problems.append_array(_layout_problems(scroll, content, view_rect))
		problems.append_array(_coached_visibility_problems(cards))
	checks["desktop_thinking_scroll_bounded_" + tag] = scroll != null and scroll.is_visible_in_tree() \
		and _within_slack(view_rect, scroll_rect)
	checks["desktop_thinking_content_laid_out_" + tag] = content != null and content.is_visible_in_tree() \
		and has_cards and content_rect.size.x > 0.5 and content_rect.size.y > 0.5
	checks["desktop_thinking_content_no_overflow_" + tag] = problems.is_empty()
	notes["desktop_thinking_bounds_" + tag] = "scroll=%s usable=%s content=%s view=%s problems=%s" % [
		_rect_text(scroll_rect), _rect_text(usable_rect), _rect_text(content_rect), _rect_text(view_rect), problems.slice(0, 8)]

func _phone_controls() -> String:
	var cam: CameraRig = g.world.cam if _valid_node(g) and _valid_node(g.world) else null
	if not _valid_node(cam):
		return "phone controls: missing camera"
	if not _valid_node(g.phone_console):
		return "phone controls: missing phone console"
	var phone: PhoneConsole = g.phone_console
	var required := {
		"top bar": phone._top, "bottom bar": phone._bottom, "notes panel": phone._notes,
		"notes scroll": phone._notes_scroll, "thinking content": phone._thinking,
		"quick orders": phone._quick, "status": phone._status, "minimap": phone._map,
		"vision button": phone._vision, "follow button": phone._follow, "order box": phone._order_edit,
	}
	var missing: Array = []
	for label in required:
		if not _valid_node(required[label]):
			missing.append(label)
	if not missing.is_empty():
		return "phone controls: missing " + ", ".join(missing)
	var thinking: ThinkingPanel = phone._thinking
	var view_size := get_viewport().get_visible_rect().size
	var safe: Rect2 = phone._safe_rect(view_size)
	var orientation := "portrait" if view_size.y > view_size.x else "landscape"
	checks["phone_safe_area_" + orientation] = phone._portrait == (orientation == "portrait") \
		and _within(safe, Rect2(phone._top.position, phone._top.size)) \
		and _within(safe, Rect2(phone._bottom.position, phone._bottom.size)) \
		and _within(safe, Rect2(phone._notes.position, phone._notes.size))
	checks["phone_footer_bounded_" + orientation] = phone._bottom.clip_contents and phone._quick.clip_contents \
		and phone._status.max_lines_visible == 2 and phone._status.text_overrun_behavior == TextServer.OVERRUN_TRIM_ELLIPSIS
	g.set_auto_cam(false, false)
	checks["phone_follow_does_not_restore_edge_scroll"] = not cam.edge_scroll
	var before := cam.focus_tile()
	var yaw := cam.orbit_degrees
	_screen_touch(cam, 0, Vector2(100, 200), true)
	_screen_drag(cam, 0, Vector2(100, 200), Vector2(140, 230))
	_screen_touch(cam, 0, Vector2(140, 230), false)
	checks["phone_drag_orbits_and_pans"] = absf(cam.orbit_degrees - yaw) > 1.0 and absf(cam.focus_tile().y - before.y) > 0.1
	cam._touches.clear()
	cam._orbit_velocity = 0.0
	cam._pan_velocity = 0.0
	cam.orbit_degrees = 90.0
	cam.focus(Vector2(g.world.W * 0.5, g.world.H * 0.5))
	var before_yaw_pan := cam.focus_tile()
	_screen_touch(cam, 0, Vector2(100, 200), true)
	_screen_drag(cam, 0, Vector2(100, 200), Vector2(100, 236))
	_screen_touch(cam, 0, Vector2(100, 236), false)
	var after_yaw_pan := cam.focus_tile()
	cam._process(1.0 / 60.0)
	var after_yaw_inertia := cam.focus_tile()
	checks["phone_vertical_pan_tracks_yaw"] = absf(after_yaw_pan.x - before_yaw_pan.x) > 0.1 and absf(after_yaw_pan.y - before_yaw_pan.y) < 0.1
	checks["phone_pan_inertia_tracks_yaw"] = absf(after_yaw_inertia.x - after_yaw_pan.x) > 0.01 and absf(after_yaw_inertia.y - after_yaw_pan.y) < 0.1
	cam.orbit_degrees = 0.0
	var old_zoom := cam._target_dist
	_screen_touch(cam, 0, Vector2(100, 100), true)
	_screen_touch(cam, 1, Vector2(200, 100), true)
	_screen_drag(cam, 1, Vector2(200, 100), Vector2(260, 100))
	checks["phone_pinch_zooms"] = cam._target_dist < old_zoom
	_screen_touch(cam, 1, Vector2(260, 100), false)
	_screen_touch(cam, 0, Vector2(100, 100), false)
	var tap_at := Vector2(view_size.x * 0.72, view_size.y * 0.42)
	var tile: Variant = cam.screen_to_tile(tap_at)
	var old_focus := cam.focus_tile()
	_screen_touch(cam, 0, tap_at, true)
	_screen_touch(cam, 0, tap_at, false)
	_screen_touch(cam, 0, tap_at, true)
	_screen_touch(cam, 0, tap_at, false)
	checks["phone_double_tap_jumps"] = tile is Vector2 and cam.focus_tile().distance_to(tile) < 0.1 and cam.focus_tile().distance_to(old_focus) > 0.1
	var mini: Minimap = phone._map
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
	var old_vision := g.vision
	var old_lock := g.agent_lock
	g.agent_lock = 1 # scripted P2, not the coached P1
	phone._cycle_vision()
	phone._toggle_follow()
	phone._refresh()
	checks["phone_agent_seat_lock"] = g.vision == old_vision and not g.auto_cam and phone._vision.disabled and phone._follow.disabled
	g.agent_lock = old_lock
	var old_online: RefCounted = g.driver.online
	g.driver.online = OnlineMatchScript.new()
	phone._cycle_vision()
	phone._toggle_follow()
	phone._refresh()
	checks["phone_online_seat_lock"] = g.vision == old_vision and not g.auto_cam and phone._vision.disabled and phone._follow.disabled
	g.driver.online = old_online
	phone._toggle_notes()
	await get_tree().process_frame
	await get_tree().process_frame
	_check_notes_layout(phone, orientation)
	await _shot("phone_notes_open.png")
	var text_only := true
	for node in thinking.cards.values():
		var card := node as ThinkingPanel.Card
		if not _valid_node(card):
			text_only = false
			continue
		if not _valid_node(card._voice_btn):
			continue
		var voice_parent := card._voice_btn.get_parent() as Control
		text_only = text_only and _valid_node(voice_parent) and _valid_node(card._voice_act) \
			and _valid_node(card._heard_lbl) and not voice_parent.visible \
			and not card._voice_act.visible and not card._heard_lbl.visible
	checks["phone_notes_typed_only"] = phone._notes.visible and text_only
	var mic_key := InputEventKey.new()
	mic_key.keycode = KEY_M
	mic_key.pressed = true
	if _valid_node(g.voice):
		g.voice._unhandled_key_input(mic_key)
		checks["phone_voice_hotkey_disabled"] = not g.voice.on
	else:
		checks["phone_voice_hotkey_disabled"] = false
	phone._toggle_notes()
	checks["phone_notes_are_text_only"] = thinking.cards.size() > 0 and text_only
	return ""


func _phone_auth_error() -> void:
	var secret := "phone-arbitrary-error-secret-9472"
	var ctl: Object = g.driver.runner.agents[0]["controller"]
	ctl.client.api_key = secret
	var echoed := "x".repeat(278) + "Bearer " + secret
	mock.routes["/v1/chat/completions"] = {"status": 401, "type": "application/json", "chunks": [JSON.stringify({"error": {"message": echoed}})]}
	var before := _requests().size()
	g._send_order(0, "Trigger a provider authentication error.")
	checks["phone_error_request_sent"] = await _wait_until(func(): return _requests().size() > before, 10.0)
	var agent: Dictionary = g.driver.runner.agents[0]
	checks["phone_error_reaches_decision"] = await _wait_until(func():
		var raw: Dictionary = agent.get("last_rec", {}).get("raw", {})
		return str(raw.get("error", "")) != "", 10.0)
	var raw: Dictionary = agent.get("last_rec", {}).get("raw", {})
	var error := str(raw.get("error", ""))
	checks["phone_error_redacts_active_key_and_bearer"] = not error.contains(secret) \
		and not error.contains(secret.substr(0, 5)) and error.length() <= 300
	private_probe_key = secret


func _privacy_files() -> void:
	var secret := "phone-credential-file-secret-3141"
	var url_with_slashes := "https://phone-user:phone-pass@model.example.test?token=secret/path#fragment/more"
	var cfg := {"players": [{"faction": "hackers", "controller": {"type": "llm", "base_url": url_with_slashes, "api_key": secret}}]}
	var dir := "user://phone_privacy_check"
	var trace_path := dir.path_join("trace.jsonl")
	var replay_path := dir.path_join("replay.json")
	var tw := TraceWriterScript.new()
	tw.open(trace_path, "phone-privacy")
	tw.write_start(cfg, [], "test")
	tw.close()
	var trace_text := FileAccess.get_file_as_string(trace_path)
	var replay := ReplayIOScript.new()
	replay.open(replay_path)
	replay.finish(cfg, 0, 0, 0)
	var replay_text := FileAccess.get_file_as_string(replay_path)
	checks["recorded_url_strips_slash_query_and_fragment"] = Http.safe_url_for_record(url_with_slashes) == "https://model.example.test"
	checks["trace_file_strips_url_userinfo_and_api_key"] = not trace_text.contains(secret) \
		and not trace_text.contains("phone-user") and not trace_text.contains("phone-pass") \
		and not trace_text.contains("/path") and not trace_text.contains("fragment") and trace_text.contains("model.example.test")
	checks["replay_file_strips_url_userinfo_and_api_key"] = not replay_text.contains(secret) \
		and not replay_text.contains("phone-user") and not replay_text.contains("phone-pass") \
		and not replay_text.contains("/path") and not replay_text.contains("fragment") and replay_text.contains("model.example.test")


func _phone_end_screens() -> void:
	var phone: PhoneConsole = g.phone_console
	var safe := phone._safe_rect(get_viewport().get_visible_rect().size)
	g.driver.runner.max_ticks = int(g.sim.tick)
	checks["phone_game_over_signal_fires"] = await _wait_until(func(): return g.driver.finished, 5.0)
	notes["phone_match_end_panel"] = "root_visible=%s panel_parent=%s panel_visible=%s panel=%s safe=%s" % [g.hud.root.visible,
		phone._result_panel.get_parent() == phone._root, phone._result_panel.visible,
		Rect2(phone._result_panel.position, phone._result_panel.size), safe]
	checks["phone_match_result_visible"] = not g.hud.root.visible and phone._result_panel.get_parent() == phone._root \
		and phone._result_panel.visible and _within(safe, Rect2(phone._result_panel.position, phone._result_panel.size)) \
		and checks["phone_game_over_signal_fires"]
	g._scenario_over({"result": "win", "title": "Phone scenario fixture", "skill": "", "reason": "test", "score": 100, "progress": 100, "preserved": 100, "ticks": 10, "tick_limit": 20})
	checks["phone_scenario_result_visible"] = phone._result_panel.get_parent() == phone._root and phone._result_panel.visible

func _phone_lobby_and_setup() -> void:
	var main: Variant = get_parent()
	var request_count := _requests().size()
	checks["endpoint_https_allowed"] = bool(Http.validate_base_url("https://model.example.test/v1").ok)
	checks["endpoint_loopback_http_allowed"] = bool(Http.validate_base_url("http://127.0.0.1:8080/v1").ok) \
		and bool(Http.validate_base_url("http://localhost:8080/v1").ok) \
		and bool(Http.validate_base_url("http://[::1]:8080/v1").ok)
	checks["endpoint_rejects_remote_http"] = not bool(Http.validate_base_url("http://model.example.test/v1").ok)
	checks["endpoint_rejects_userinfo_and_query"] = not bool(Http.validate_base_url("https://name:password@model.example.test/v1").ok) \
		and not bool(Http.validate_base_url("https://model.example.test/v1?token=secret").ok) \
		and not bool(Http.validate_base_url("https://model.example.test/v1\nInjected").ok)
	var clip_key := "arbitrary-boundary-secret-8462"
	var provider: Variant = OpenAIClientScript.new({"backend": "openai_compat"})
	provider.api_key = clip_key
	var boundary_body := JSON.stringify({"error": {"message": "x".repeat(295) + clip_key}})
	var boundary_error: String = provider.safe_http_error({"error": "http_401", "body": boundary_body})
	checks["active_key_redacted_before_clip"] = not boundary_error.contains(clip_key) \
		and not boundary_error.contains(clip_key.substr(0, 5)) and boundary_error.length() <= 300
	var bearer_body := JSON.stringify({"error": {"message": "x".repeat(283) + "Bearer " + clip_key}})
	var bearer_error: String = provider.safe_http_error({"error": "http_401", "body": bearer_body})
	checks["bearer_redacted_before_clip"] = not bearer_error.contains(clip_key) \
		and not bearer_error.contains("Bearer " + clip_key.substr(0, 5)) and bearer_error.length() <= 300
	var auth := PackedStringArray(["Authorization: Bearer redirect-test-token"])
	checks["https_downgrade_redirect_rejected"] = not bool(Http.redirect_policy("https://model.example.test/v1", "http://model.example.test/v1", auth).ok)
	checks["remote_http_authorization_redirect_rejected"] = not bool(Http.redirect_policy("https://model.example.test/v1", "http://other.example.test/v1", auth).ok)
	checks["model_id_validation"] = Http.valid_model_id("openai/model-1.2") \
		and not Http.valid_model_id("") and not Http.valid_model_id("contains spaces") and not Http.valid_model_id("..")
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
	checks["phone_strategy_limit_matches_orders"] = setup._strategy.max_length == Orders.NOTES_MAX_CHARS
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
	var thinking: ThinkingPanel = g.hud.thinking if _valid_node(g) and _valid_node(g.hud) else null
	if not _valid_node(thinking):
		checks["coached_card"] = false
		_finish("HUD thinking panel is missing")
		return
	var card = thinking.cards.get(0)
	if not _valid_node(card):
		checks["coached_card"] = false
		_finish("P1 thinking card is missing")
		return
	var controls_ok := _valid_node(card._order_edit) and _valid_node(card._order_lbl) and _valid_node(card._orders_box)
	checks["coached_card"] = card.coached and controls_ok
	if not checks.coached_card:
		_finish("P1 card is not coached" if not card.coached else "P1 coached card is missing its order controls")
		return
	checks["first_decision"] = await _wait_until(func(): return decisions.size() >= 1 and _requests().size() >= 1, 30.0)
	if not checks.first_decision:
		var paths: Array = mock.requests.map(func(r): return str(r.get("path", "")))
		_finish("no first decision from the mock; received paths " + JSON.stringify(paths))
		return
	var sys0: String = str(_msgs(_requests()[0])[0].get("content", ""))
	var user0: String = str(_msgs(_requests()[0])[1].get("content", ""))
	# The opening sentence of the strategy main.gd set for this ruleset (ai/orders.gd FIELDS).
	var opening := "Expand early" if GameData.is_v2() else "Build workers and economy first"
	notes["ruleset"] = "v2" if GameData.is_v2() else "v1"
	var strategy_label: Label = null
	if _valid_node(card._orders_box) and card._orders_box.get_child_count() > 0:
		strategy_label = card._orders_box.get_child(0) as Label
	checks["strategy_on_card"] = _valid_node(strategy_label) and strategy_label.text.contains(opening)
	checks["strategy_in_first_prompt"] = user0.contains(Orders.HEADER) and user0.contains("- Strategy: " + opening) and not user0.contains("Latest order")
	checks["system_has_no_orders"] = not sys0.contains("ORDERS")
	checks["vision_locked_to_p1"] = g.vision == 0
	if g.phone_mode:
		var phone_err: String = await _phone_controls()
		if phone_err != "":
			_finish(phone_err)
			return
	await _key(KEY_F2)
	checks["f2_keeps_lock"] = g.vision == 0
	await _shot("orders_1_start.png")

	# Quick order: the "Attack" button on the card.
	mock.routes["/v1/chat/completions"] = _reply("Following the order: all units attack now.")
	var n_req := _requests().size()
	var attack: Button = null
	var phone: PhoneConsole = g.phone_console if g.phone_mode else null
	var buttons: Array = card.find_children("*", "Button", true, false)
	if g.phone_mode:
		if not _valid_node(phone) or not _valid_node(phone._quick):
			_finish("phone quick orders are missing")
			return
		buttons = phone._quick.get_children()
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
	var order_edit: LineEdit = card._order_edit
	if g.phone_mode:
		if not _valid_node(phone) or not _valid_node(phone._order_edit):
			_finish("phone order box is missing")
			return
		order_edit = phone._order_edit
	if not _valid_node(order_edit):
		_finish("order box is missing")
		return
	checks["enter_focuses_box"] = order_edit.has_focus()
	n_req = _requests().size()
	order_edit.text = "Hold the north bridge."
	order_edit.text_submitted.emit(order_edit.text)
	checks["typed_order_reached_model"] = await _wait_until(func():
		return _requests().size() > n_req and str(_msgs(_requests().back())[1].get("content", "")).contains("Hold the north bridge."), 20.0)
	checks["box_released"] = not order_edit.has_focus() and order_edit.text == ""
	await _wait_until(func(): return card._order_lbl.text.contains("Holding the north bridge"), 10.0)
	await _shot("orders_3_typed.png")
	if not g.phone_mode:
		await get_tree().process_frame
		await get_tree().process_frame
		_check_desktop_thinking("ordered")
	if g.phone_mode:
		await _phone_auth_error()
		await _phone_end_screens()
		_privacy_files()
		var trace_path: String = str(g.driver.runner.trace_path)
		var replay_path: String = str(g.driver.runner.replay_path)
		trace_receipt = trace_path
		match_ended = true
		var trace_text := FileAccess.get_file_as_string(trace_path)
		var replay_text := FileAccess.get_file_as_string(replay_path)
		checks["active_provider_key_absent_from_trace_on_disk"] = not trace_text.contains(private_probe_key)
		checks["active_provider_key_absent_from_replay_on_disk"] = not replay_text.contains(private_probe_key)
		await _phone_lobby_and_setup()
		g = null
	_finish("")


func _finish(err: String) -> void:
	if g and g.driver and not match_ended:
		g.driver.end_match()   # complete trace (match_end) for harness/validate_traces.py
		match_ended = true
	var ok := err == "" and not checks.is_empty() and checks.values().all(func(v): return v == true)
	var out := {"orders_check": "pass" if ok else "fail", "checks": checks, "notes": notes}
	if err != "":
		out["error"] = err
	if trace_receipt != "":
		out["trace"] = trace_receipt
	elif g and g.driver:
		out["trace"] = str(g.driver.runner.trace_path) if g.driver.runner else ""
	print(JSON.stringify(out))
	if mock:
		mock.stop()
	get_tree().quit(0 if ok else 1)
