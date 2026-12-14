extends Node
## DEV (#61, docs/voice.md): voice orders through the real UI, end to end. Like orders_check.gd: main.gd starts a
## spectate match whose P1 is a coached LLM answered by the in-process mock server; here the orders are spoken.
##   godot --path game --resolution 1600x900 -- --spectate --ruleset=v2 --voice-check[=<dir>]
##       a scripted speech-to-text engine stands in for Whisper (no model, no microphone)
##   godot --path game --resolution 1600x900 -- --spectate --ruleset=v2 --voice-check[=<dir>] --voice-wav=<wav>
##       the downloaded Whisper model through whisper-server, with the WAV played as the microphone
## Checks: the coached card has the MIC button and a voice status; M turns the mic on; while the coach speaks the card
## shows the live transcript; after the pause the text goes out as the order through MatchRunner.submit_order, wakes the
## seat, and the next request carries it (system message unchanged); hold V (push-to-talk) sends on release, not on a
## pause; M turns the mic off. Prints {"voice_check": "pass"|"fail", ...}, saves screenshots to <dir>, quits.
## The real microphone is never opened: the audio comes from feed() or the WAV.

const Mock = preload("res://ai/tests/mock_llm_server.gd")
const Orders = preload("res://ai/orders.gd")

const SAID := "Pull back to the turrets and build antiarmor."
const PTT_SAID := "Hold the north bridge."

var out_dir := ""
var wav := ""
var g: GameScreen
var v: VoiceCoach
var mock: RefCounted
var checks := {}
var notes := {}
var decisions: Array = []
var sent: Array = []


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


func _last_user() -> String:
	var rq := _requests()
	return str(_msgs(rq.back())[1].get("content", "")) if not rq.is_empty() else ""


func _wait_until(cond: Callable, secs: float) -> bool:
	var t0 := Time.get_ticks_msec()
	while not cond.call():
		if Time.get_ticks_msec() - t0 > secs * 1000.0:
			return false
		await get_tree().process_frame
	return true


func _key(kc: Key, pressed: bool) -> void:
	var e := InputEventKey.new()
	e.keycode = kc
	e.physical_keycode = kc
	e.pressed = pressed
	Input.parse_input_event(e)
	await get_tree().process_frame
	await get_tree().process_frame


## Speech-like audio at about real time: `ms` of tone or quiet, 100 ms per frame.
func _speak(ms: int, loud: bool) -> void:
	var left := ms
	while left > 0:
		var n := mini(100, left)
		var s := PackedFloat32Array()
		s.resize(n * 16)
		for i in s.size():
			var t := float(i) / 16000.0
			s[i] = (0.25 * sin(TAU * 180.0 * t) * (0.6 + 0.4 * sin(TAU * 4.0 * t))) if loud else 0.0
		v.feed(s)
		left -= n
		await get_tree().process_frame


func _shot(name: String) -> void:
	if out_dir == "":
		return
	DirAccess.make_dir_recursive_absolute(out_dir)
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(out_dir.path_join(name))


func _run() -> void:
	v = g.voice
	var card = g.hud.thinking.cards.get(0)
	checks["voice_coach"] = v != null and v.seats == [0] and v.keys_enabled
	checks["card_voice_controls"] = card != null and card._voice_btn != null and card._voice_btn.text == "MIC OFF" and card._voice_status.text != ""
	notes["engine_on_this_machine"] = str(v.info.get("engine", "")) if v else ""
	notes["status_text"] = card._voice_status.text if card and card._voice_status else ""
	if not (checks.voice_coach and checks.card_voice_controls):
		_finish("no voice controls on the coached card")
		return
	checks["first_decision"] = await _wait_until(func(): return decisions.size() >= 1 and _requests().size() >= 1, 30.0)
	if not checks.first_decision:
		_finish("no first decision from the mock")
		return
	var sys0: String = str(_msgs(_requests()[0])[0].get("content", ""))
	v.sent.connect(func(p, text, res): sent.append([p, text, res]))
	v.refresh()
	if wav != "":
		var vm := VoiceModels.new()
		var e := vm.selected()
		# the WAV stands in for the microphone, so mic input counts as on
		v.info = VoiceModels.choose(e, VoiceModels.installed(e), VoiceModels.runtime_path(), "on", {}, false)
		if str(v.info.engine) != "whisper":
			_finish("--voice-wav needs the downloaded model and whisper-server: " + str(v.info.message))
			return
		var w := v.use_wav(wav)
		if not w.ok:
			_finish(str(w.error))
			return
	else:
		v.source = "feed"
		v.use_engine(VoiceCoach.ScriptedEngine.new([SAID, PTT_SAID]))
	for p in v.seats:
		v._emit(p)
	mock.routes["/v1/chat/completions"] = _reply("Pulling back to the turrets and adding antiarmor, as ordered.")
	var n_req := _requests().size()

	# M turns the mic on.
	await _key(KEY_M, true)
	await _key(KEY_M, false)
	checks["m_turns_mic_on"] = await _wait_until(func(): return v.on, 30.0) and card._voice_btn.text == "MIC ON"
	if not checks.m_turns_mic_on:
		_finish("M did not turn the mic on: " + card._voice_status.text)
		return
	# Speak; the card shows the live transcript before the pause.
	if wav == "":
		await _speak(300, false)
		await _speak(2400, true)
	checks["live_transcript"] = await _wait_until(func(): return card._heard_lbl.visible and card._heard_lbl.text.contains("HEARD") and not card._heard_lbl.text.contains("sent"), 20.0)
	notes["live_text"] = card._heard_lbl.text
	await _shot("voice_1_hearing.png")
	if wav == "":
		await _speak(1200, false)
	checks["order_sent"] = await _wait_until(func(): return not sent.is_empty(), 30.0)
	var said: String = str(sent[0][1]) if not sent.is_empty() else ""
	notes["sent_text"] = said
	if wav == "":
		checks["sent_text"] = said == SAID
	else:
		checks["sent_text"] = said.to_lower().contains("turret")
	var res: Dictionary = sent[0][2] if not sent.is_empty() else {}
	checks["submit_order_ok"] = bool(res.get("ok", false))
	var order_tick := int(res.get("tick", -1))
	checks["order_reached_model"] = said != "" and await _wait_until(func():
		return _requests().size() > n_req and _last_user().contains("- Latest order (given at tick %d" % order_tick) and _last_user().contains(said), 20.0)
	await _wait_until(func(): return decisions.any(func(t): return t >= order_tick), 10.0)
	var woken := decisions.filter(func(t): return t >= order_tick)
	checks["seat_woken"] = not woken.is_empty() and int(woken[0]) - order_tick <= 10
	checks["system_unchanged"] = str(_msgs(_requests().back())[0].get("content", "")) == sys0 and not sys0.contains("ORDERS")
	checks["card_shows_order"] = card._order_lbl.text.contains(said.replace("[", "[lb]")) if said != "" else false
	checks["card_heard_final"] = card._heard_lbl.text.contains("sent")
	checks["card_ack"] = await _wait_until(func(): return card._order_lbl.text.contains("as ordered"), 10.0)
	notes["order_tick"] = order_tick
	await _shot("voice_2_sent.png")

	if wav == "":
		# Push-to-talk: hold V; a pause does not send; releasing V does.
		mock.routes["/v1/chat/completions"] = _reply("Holding the north bridge as ordered.")
		n_req = _requests().size()
		var n_sent := sent.size()
		await _key(KEY_V, true)
		await _speak(900, true)
		await _speak(1500, false)
		checks["ptt_holds_through_pause"] = sent.size() == n_sent
		await _key(KEY_V, false)
		checks["ptt_sends_on_release"] = await _wait_until(func(): return sent.size() > n_sent, 10.0) and str(sent.back()[1]) == PTT_SAID
		checks["ptt_order_reached_model"] = await _wait_until(func(): return _requests().size() > n_req and _last_user().contains(PTT_SAID), 20.0)

	# M again: off.
	await _key(KEY_M, true)
	await _key(KEY_M, false)
	checks["m_turns_mic_off"] = not v.on and card._voice_btn.text == "MIC OFF"
	checks["real_mic_never_opened"] = not v._mic_open
	await _shot("voice_3_off.png")
	_finish("")


func _finish(err: String) -> void:
	var ok := err == "" and not checks.is_empty() and checks.values().all(func(x): return x == true)
	var out := {"voice_check": "pass" if ok else "fail", "mode": "whisper+wav" if wav != "" else "scripted", "checks": checks, "notes": notes}
	if err != "":
		out["error"] = err
	if g and g.driver:
		g.driver.end_match()
		out["trace"] = str(g.driver.runner.trace_path) if g.driver.runner else ""
	print(JSON.stringify(out))
	if mock:
		mock.stop()
	get_tree().quit(0 if ok else 1)
