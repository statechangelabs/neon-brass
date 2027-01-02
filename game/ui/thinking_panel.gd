class_name ThinkingPanel
extends VBoxContainer
## Live view of AI reasoning: one collapsible card per AI player.
## Runner/driver API (signal-style, call from anywhere):
##   ThinkingPanel.push(player, {tick, thinking, commands, latency_ms, cost_ticks, results?})
##   ThinkingPanel.begin(player, tick)       # optional: show "thinking..." timer
## or get_tree().call_group("thinking_panel", "push", player, data).
## Player orders (docs/orders.md): add_player(..., orders) with {"mode", "strategy", "ruleset"} shows the seat's
## strategy; a "coached" seat also gets an order box (quick orders + free text) that emits `order`.
## Voice orders (docs/voice.md): a coached card also has a MIC button (emits `voice`), a voice status line and the live
## transcript (HEARD); VoiceCoach drives them through voice_state() and voice_heard().

signal order(player: int, text: String)
signal voice(player: int)
signal voice_action(player: int, action: String)

const _Orders = preload("res://ai/orders.gd")

static var _active: ThinkingPanel

var cards: Dictionary = {}   # player -> Card

static func push_global(player: int, data: Dictionary) -> void:
	if _active and is_instance_valid(_active):
		_active.push(player, data)

func _init() -> void:
	add_to_group("thinking_panel")
	add_theme_constant_override("separation", 8)
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func _enter_tree() -> void:
	_active = self

func add_player(player: int, title: String, subtitle: String, orders: Dictionary = {}) -> void:
	var c := Card.new(player, title, subtitle)
	cards[player] = c
	add_child(c)
	if MatchPanels.there() and subtitle.begins_with("scripted"):      # a scripted bot does not think aloud: its card starts folded
		c.set_collapsed(true)
	if str(orders.get("mode", "benchmark")) != "benchmark":
		c.setup_orders(orders, func(text: String) -> void: order.emit(player, text))
		if c.coached:
			c.setup_voice(func() -> void: voice.emit(player), func(action: String) -> void: voice_action.emit(player, action))

## Result of an order sent from a card (MatchDriver.submit_order): show it, or why it failed.
func order_result(player: int, text: String, result: Dictionary) -> void:
	if cards.has(player):
		cards[player].order_result(text, result)

## Voice orders: VoiceCoach state ({on, kind, text, action, action_label}) and the live transcript.
func voice_state(player: int, st: Dictionary) -> void:
	if cards.has(player):
		cards[player].voice_state(st)

func voice_heard(player: int, text: String, final: bool) -> void:
	if cards.has(player):
		cards[player].voice_heard(text, final)

## The order box of a coached card (macOS Dictation types into it), or null.
func order_edit(player: int) -> LineEdit:
	return cards[player]._order_edit if cards.has(player) else null

## Focus the order box of the next coached card (Enter in spectate). Returns false when there is none.
func focus_order() -> bool:
	var coached: Array = cards.values().filter(func(c): return c.coached)
	if coached.is_empty():
		return false
	var nxt: Variant = coached[0]
	for i in coached.size():
		if coached[i].has_order_focus():
			nxt = coached[(i + 1) % coached.size()]
	nxt.focus_order()
	return true

func push(player: int, data: Dictionary) -> void:
	if cards.has(player):
		cards[player].push(data)

func begin(player: int, tick: int) -> void:
	if cards.has(player):
		cards[player].begin(tick)

func partial(player: int, text: String) -> void:
	if cards.has(player):
		cards[player].partial(text)

func set_collapsed_all(v: bool) -> void:
	for c in cards.values():
		c.set_collapsed(v)

func toggle_all() -> void:
	var any_open := false
	for c in cards.values():
		any_open = any_open or not c.collapsed
	set_collapsed_all(any_open)

class Card extends PanelContainer:
	var player: int
	var collapsed := false
	var _title: Label
	var _status: Label
	var _body: VBoxContainer
	var _text: RichTextLabel
	var _tools: RichTextLabel
	var _stats: Label
	var _toggle: Button
	var _full := ""
	var _shown := 0.0
	var _thinking := false
	var _since := 0
	var _since_tick := 0
	var _count := 0
	var _last_push_ms := -100000
	var _total_cost := 0
	var _total_ms := 0
	var _errors := 0   # consecutive failed LLM calls
	# player orders (coached / strategy seats)
	var coached := false
	var _orders_box: VBoxContainer
	var _order_lbl: RichTextLabel
	var _order_edit: LineEdit
	var _send_order: Callable
	var _order_tick := -1      # tick of the current order, -1 = none
	var _order_ack := false    # the first decision after it has been shown
	var _last_tick := 0
	# voice orders (docs/voice.md)
	var _voice_btn: Button
	var _voice_status: Label
	var _voice_act: Button
	var _voice_action := ""
	var _heard_lbl: RichTextLabel
	var voice_ui_hidden := false
	var voice_on := false

	func _init(p: int, title: String, subtitle: String) -> void:
		player = p
		var col := Art.team_color(p)
		add_theme_stylebox_override("panel", UiTheme.panel(col.darkened(0.35)) if not MatchPanels.there() else MatchPanels.card(col))
		# #28: the card must never grow past the side column; long lines wrap instead
		custom_minimum_size = Vector2(380, 0)
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		mouse_filter = Control.MOUSE_FILTER_STOP
		var v := VBoxContainer.new()
		v.add_theme_constant_override("separation", 4)
		add_child(v)
		var head := HBoxContainer.new()
		v.add_child(head)
		var dot := ColorRect.new()
		dot.color = col
		dot.custom_minimum_size = Vector2(10, 10)
		dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		head.add_child(dot)
		_title = UiTheme.label(" " + title, UiTheme.FS_BODY, col.lightened(0.3))
		head.add_child(_title)
		var sub := UiTheme.label("  " + subtitle, UiTheme.FS_SMALL, Art.TEXT_DIM)
		sub.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sub.clip_text = true
		head.add_child(sub)
		_toggle = Button.new()
		_toggle.text = "–"
		_toggle.focus_mode = Control.FOCUS_NONE
		_toggle.custom_minimum_size = Vector2(26, 22)
		_toggle.pressed.connect(func(): set_collapsed(not collapsed))
		if MatchPanels.there():
			MatchPanels.dress(_toggle)
		head.add_child(_toggle)
		_status = UiTheme.label("waiting for first decision", UiTheme.FS_SMALL, Art.AMBER)
		_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		v.add_child(_status)
		_body = VBoxContainer.new()
		v.add_child(_body)
		_text = RichTextLabel.new()
		_text.bbcode_enabled = true
		_text.fit_content = false
		_text.scroll_following = true
		_text.custom_minimum_size = Vector2(0, 120)
		_text.add_theme_font_size_override("normal_font_size", UiTheme.FS_MONO)
		_text.add_theme_color_override("default_color", Color(0.82, 0.86, 0.95))
		var mf := Art.font("font.mono")
		if mf:
			_text.add_theme_font_override("normal_font", mf)
		_body.add_child(_text)
		_body.add_child(UiTheme.label("TOOL CALLS", UiTheme.FS_SMALL, Art.TEXT_DIM))
		_tools = RichTextLabel.new()
		_tools.bbcode_enabled = true
		_tools.custom_minimum_size = Vector2(0, 64)
		_tools.add_theme_font_size_override("normal_font_size", UiTheme.FS_MONO)
		_tools.add_theme_color_override("default_color", Color(0.75, 0.8, 0.9))
		_body.add_child(_tools)
		_stats = UiTheme.label("", UiTheme.FS_SMALL, Art.TEXT_DIM)
		_stats.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_body.add_child(_stats)

	func set_collapsed(v: bool) -> void:
		collapsed = v
		_body.visible = not v
		_status.visible = not (v and MatchPanels.there())       # new look: folded up, only who it is
		_toggle.text = "+" if v else "–"

	## Strategy line for strategy / coached seats; coached seats also get the order controls.
	func setup_orders(orders: Dictionary, send: Callable) -> void:
		_send_order = send
		coached = str(orders.get("mode", "")) == "coached"
		var ruleset := str(orders.get("ruleset", "v1"))
		_orders_box = VBoxContainer.new()
		_orders_box.add_theme_constant_override("separation", 3)
		var strat := str(orders.get("strategy", "")).strip_edges()
		var sl := UiTheme.label(("STRATEGY  " + strat) if strat != "" else "STRATEGY  (none: the model decides)", UiTheme.FS_SMALL, Art.AMBER if strat != "" else Art.TEXT_DIM)
		sl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		sl.tooltip_text = "Sent to the model at the top of every turn's message, never in the system prompt."
		_orders_box.add_child(sl)
		if coached:
			_order_lbl = RichTextLabel.new()
			_order_lbl.bbcode_enabled = true
			_order_lbl.fit_content = true
			_order_lbl.add_theme_font_size_override("normal_font_size", UiTheme.FS_SMALL)
			_order_lbl.text = "[color=#8892b0]ORDER  none yet: pick one below or type your own (Enter)[/color]"
			_orders_box.add_child(_order_lbl)
			var quick := HFlowContainer.new()
			quick.add_theme_constant_override("h_separation", 4)
			quick.add_theme_constant_override("v_separation", 4)
			for q in _Orders.quick_orders(ruleset):
				var qb := UiTheme.button(str(q[0]), func(): _submit(str(q[1])), str(q[1]))
				qb.add_theme_font_size_override("font_size", UiTheme.FS_SMALL)
				quick.add_child(qb)
			var clr := UiTheme.button("Clear", func(): _submit(""), "Withdraw the current order")
			clr.add_theme_font_size_override("font_size", UiTheme.FS_SMALL)
			quick.add_child(clr)
			_orders_box.add_child(quick)
			_order_edit = LineEdit.new()
			_order_edit.placeholder_text = "Type an order for this AI, Enter to send"
			_order_edit.max_length = _Orders.ORDER_MAX_CHARS
			_order_edit.add_theme_font_size_override("font_size", UiTheme.FS_BODY)
			_order_edit.text_submitted.connect(func(t: String) -> void:
				if t.strip_edges() != "":
					_submit(t)
				_order_edit.text = ""
				_order_edit.release_focus())
			_order_edit.gui_input.connect(func(ev: InputEvent) -> void:
				if ev is InputEventKey and ev.pressed and (ev as InputEventKey).keycode == KEY_ESCAPE:
					_order_edit.release_focus()
					_order_edit.accept_event())
			_orders_box.add_child(_order_edit)
		# Orders sit under the status line, above the reasoning, and stay visible when the card is collapsed.
		var v: Node = _status.get_parent()
		v.add_child(_orders_box)
		v.move_child(_orders_box, _status.get_index() + 1)

	func _submit(text: String) -> void:
		if _send_order.is_valid():
			_send_order.call(text)

	## MIC toggle, status line, an action button (get the model / turn on mic input) and the live transcript.
	func setup_voice(toggle: Callable, act: Callable) -> void:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		_voice_btn = UiTheme.button("MIC OFF", func(): toggle.call(), "Voice orders: speak and pause to send. M toggles, hold V to talk (spectate). Speech is transcribed on this machine; no audio is sent anywhere.")
		_voice_btn.add_theme_font_size_override("font_size", UiTheme.FS_SMALL)
		_voice_btn.custom_minimum_size = Vector2(78, 0)
		row.add_child(_voice_btn)
		_voice_status = UiTheme.label("voice: checking…", UiTheme.FS_SMALL, Art.TEXT_DIM)
		_voice_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_voice_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_voice_status.custom_minimum_size = Vector2(200, 0)
		_voice_status.mouse_filter = Control.MOUSE_FILTER_PASS   # long messages are cut; the tooltip has all of it
		row.add_child(_voice_status)
		_orders_box.add_child(row)
		_orders_box.move_child(row, _order_lbl.get_index() + 1)
		_voice_act = UiTheme.button("", func(): act.call(_voice_action), "Downloads the speech model once into the game's data folder (Settings › Voice can delete it), or turns on microphone input from the next start.")
		_voice_act.add_theme_font_size_override("font_size", UiTheme.FS_SMALL)
		_voice_act.visible = false
		_orders_box.add_child(_voice_act)
		_orders_box.move_child(_voice_act, row.get_index() + 1)
		_heard_lbl = RichTextLabel.new()
		_heard_lbl.bbcode_enabled = true
		_heard_lbl.fit_content = true
		_heard_lbl.add_theme_font_size_override("normal_font_size", UiTheme.FS_SMALL)
		_heard_lbl.visible = false
		_orders_box.add_child(_heard_lbl)
		_orders_box.move_child(_heard_lbl, _voice_act.get_index() + 1)

	func hide_voice_ui() -> void:
		voice_ui_hidden = true
		if _voice_btn != null and _voice_btn.get_parent() != null:
			(_voice_btn.get_parent() as Control).visible = false
		if _voice_act != null:
			_voice_act.visible = false
		if _heard_lbl != null:
			_heard_lbl.visible = false

	func voice_state(st: Dictionary) -> void:
		if _voice_btn == null or voice_ui_hidden:
			return
		voice_on = bool(st.get("on", false))
		var kind := str(st.get("kind", "off"))
		_voice_btn.text = "MIC ON" if voice_on else "MIC OFF"
		var col: Color = Art.CYAN if voice_on else Art.TEXT_DIM
		if kind == "error":
			col = Color("#f77")
		elif kind in ["hearing", "transcribing"]:
			col = Color("#5f5")
		elif kind in ["starting", "downloading", "dictation"]:
			col = Art.AMBER
		_voice_btn.add_theme_color_override("font_color", col)
		var full := str(st.get("text", ""))
		_voice_status.text = full if full.length() <= 120 else full.substr(0, full.rfind(" ", 117)) + " …"
		_voice_status.tooltip_text = full
		_voice_status.add_theme_color_override("font_color", col if kind != "off" else Art.TEXT_DIM)
		_voice_action = str(st.get("action", ""))
		_voice_act.visible = _voice_action != ""
		_voice_act.text = str(st.get("action_label", ""))

	## Live transcript: grey while the coach is still speaking, then the text that went out.
	func voice_heard(text: String, final: bool) -> void:
		if _heard_lbl == null or voice_ui_hidden:
			return
		_heard_lbl.visible = true
		var t := text.replace("[", "[lb]")
		if final and text == "":
			_heard_lbl.text = "[color=#8892b0]HEARD  (nothing clear; say it again)[/color]"
		elif final:
			_heard_lbl.text = "[color=#5ff]HEARD[/color]  [color=#e8ecf8]%s[/color]  [color=#5f5]→ sent[/color]" % t
		else:
			_heard_lbl.text = "[color=#5ff]HEARD[/color]  [color=#8892b0]%s[/color]" % t

	func focus_order() -> void:
		if _order_edit:
			set_collapsed(false)
			_order_edit.grab_focus()

	func has_order_focus() -> bool:
		return _order_edit != null and _order_edit.has_focus()

	func order_result(text: String, r: Dictionary) -> void:
		if _order_lbl == null:
			return
		if not bool(r.get("ok", false)):
			_order_lbl.text = "[color=#f77]Order not sent: %s[/color]" % str(r.get("error", "?"))
			return
		if text.strip_edges() == "":
			_order_tick = -1
			_order_lbl.text = "[color=#8892b0]ORDER  cleared: the model follows its strategy[/color]"
			return
		_order_tick = int(r.get("tick", _last_tick))
		_order_ack = false
		_order_lbl.text = "[color=#5ff]ORDER[/color] [color=#8892b0](%s)[/color]  %s\n[color=#fc5]› waiting for the model's next decision…[/color]" % [
			_clock(_order_tick), _Orders.clean(text, _Orders.ORDER_MAX_CHARS).replace("[", "[lb]")]

	static func _clock(tick: int) -> String:
		var sec := tick / 20
		return "%02d:%02d" % [sec / 60, sec % 60]

	func begin(tick: int) -> void:
		_thinking = true
		_since = Time.get_ticks_msec()
		_since_tick = tick
		_last_tick = tick

	func push(d: Dictionary) -> void:
		_thinking = false
		_count += 1
		_last_tick = int(d.get("tick", _last_tick))
		if _order_lbl != null and _order_tick >= 0 and not _order_ack and int(d.get("tick", -1)) >= _order_tick:
			# First decision that saw the order: show its PLAN line so the player can tell whether it took it on.
			_order_ack = true
			var reply := str(d.get("thinking", "")).strip_edges().replace("\n", " ")
			if reply.length() > 200:
				reply = reply.substr(0, 199) + "…"
			var first := _order_lbl.text.get_slice("\n", 0)
			_order_lbl.text = first + "\n[color=#5f5]↳ tick %d:[/color] %s" % [_last_tick, reply.replace("[", "[lb]") if reply != "" else "[i](no reasoning text)[/i]"]
		var cost := int(d.get("cost_ticks", 0))
		var ms := int(d.get("latency_ms", 0))
		_total_cost += cost
		_total_ms += ms
		var th := str(d.get("thinking", "")).strip_edges()
		var err := str(d.get("error", "")).strip_edges()
		_errors = _errors + 1 if err != "" else 0
		if th == "" and err != "":
			th = "[color=#f77]LLM call failed: %s[/color]" % explain_error(err).replace("[", "[lb]")
		elif th == "" and bool(d.get("timed_out", false)):
			th = "[color=#fc5]Timed out before the model answered (max think time); no commands this turn.[/color]"
		elif th == "":
			th = "[i](no reasoning text)[/i]"
		_full = "[color=#8892b0]tick %d[/color]  %s" % [int(d.get("tick", 0)), th.replace("[", "[lb]") if not (th.begins_with("[i]") or th.begins_with("[color=")) else th]
		_text.text = _full
		# typewriter only when decisions are far enough apart to read it (LLMs); fast
		# scripted bots / high game speeds show the text at once
		var now := Time.get_ticks_msec()
		var fast := now - _last_push_ms < 900
		_last_push_ms = now
		_shown = float(_text.get_total_character_count()) if fast else 0.0
		_text.visible_characters = -1 if fast else 0
		var lines: PackedStringArray = []
		var cmds: Array = d.get("commands", [])
		var results: Array = d.get("results", [])
		for i in cmds.size():
			var c = cmds[i]
			if not (c is Dictionary):
				continue
			var ok := true
			var cerr := ""
			var known := i < results.size() and results[i] is Dictionary
			if known:
				ok = bool(results[i].get("ok", true))
				cerr = str(results[i].get("error", ""))
			lines.append("%s [color=#%s]%s[/color] %s%s" % [
				("[color=#5f5]✓[/color]" if ok else "[color=#f55]✗[/color]") if known else "[color=#fc5]›[/color]",
				Art.CYAN.to_html(false) if ok else "ff7777",
				str(c.get("tool", "?")), _args(c),
				(" [color=#f77](%s)[/color]" % cerr) if cerr != "" else ""])
		if lines.is_empty():
			lines.append("[color=#8892b0](no commands)[/color]")
		_tools.text = "\n".join(lines.slice(maxi(0, lines.size() - 8)))
		var cost_col := "5f5" if cost < 10 else ("fc5" if cost < 60 else "f55")
		_status.text = "decided @ tick %d   cost %d ticks (%d ms)" % [int(d.get("tick", 0)), cost, ms]
		_status.add_theme_color_override("font_color", Color("#" + cost_col))
		if err != "":
			_status.text = "ERROR ×%d in a row: %s" % [_errors, explain_error(err)]
			_status.add_theme_color_override("font_color", Color("#f55"))
		_stats.text = "%d decisions · avg %.0f ms · total think cost %d ticks (%.1f s game time)" % [_count, float(_total_ms) / _count, _total_cost, _total_cost / 20.0]

	## Streaming reasoning (Controller.thinking_partial): full text so far.
	func partial(text: String) -> void:
		var th := text.strip_edges()
		if th == "":
			return
		if th.length() > 1800:
			th = "…" + th.substr(th.length() - 1800)
		_full = "[color=#8892b0]tick %d[/color]  [color=#fc5]…[/color] %s" % [_since_tick, th.replace("[", "[lb]")]
		_text.text = _full
		_shown = float(_text.get_total_character_count())
		_text.visible_characters = -1

	## Short, actionable text for an LLM client error (raw.error from LlmController). The four remote providers
	## (ai/llm/providers.gd) word the same failures differently: Gemini answers a bad key with 400 "API key not valid",
	## OpenRouter an unknown model with 400 "not a valid model ID", OpenAI an empty balance with 429.
	static func explain_error(err: String) -> String:
		var e := err.to_lower()
		var said := _api_words(err)
		if e.begins_with("missing_api_key"):
			return "no API key. Paste one in Match Setup, or set the key's env var before launching the game."
		if e.contains("http_401") or e.contains("authentication_error") or e.contains("invalid x-api-key") \
				or e.contains("api key not valid") or e.contains("api_key_invalid") or e.contains("incorrect api key") \
				or e.contains("invalid api key") or e.contains("no auth credentials"):
			return "API key rejected. Check the key and the provider in Match Setup." + said
		if e.contains("http_402") or e.contains("insufficient_quota") or e.contains("credit_balance") \
				or e.contains("insufficient credits") or e.contains("spend_limit") or e.contains("quota_exceeded"):
			return "out of credits or over a spending limit with this provider; add credit, then restart the match." + said
		if e.contains("http_403") or e.contains("permission_error") or e.contains("permission_denied"):
			return "this key may not use this model (403)." + said
		if e.contains("http_404") or e.contains("not_found") or e.contains("model_not_found") \
				or e.contains("not a valid model") or e.contains("does not exist"):
			return "model not found. Check the model id for this provider." + said
		if e.contains("http_429") or e.contains("rate_limit") or e.contains("resource_exhausted") or e.contains("too_many_requests"):
			return "rate limited (429); the next decision retries." + said
		if e.contains("http_529") or e.contains("http_503") or e.contains("overloaded") or e.contains("unavailable"):
			return "the API is overloaded or down; the next decision retries." + said
		if e == "refusal":
			return "the model declined this turn."
		if e.begins_with("incomplete"):
			return "the model ran out of output tokens before answering (%s)." % err
		if e.begins_with("http_400"):
			return "the API refused the request (400)." + said
		return err.substr(0, 220)

	## The API's own words after "http_NNN: ", as a short suffix ("" when there are none).
	static func _api_words(err: String) -> String:
		var i := err.find(": ")
		if not err.begins_with("http_") or i < 0:
			return ""
		var w := err.substr(i + 2).strip_edges()
		return "" if w == "" else " (%s)" % (w.substr(0, 140) + ("…" if w.length() > 140 else ""))

	func _args(c: Dictionary) -> String:
		var parts: PackedStringArray = []
		for k in c:
			if k == "tool":
				continue
			var v = c[k]
			if v is Array:
				v = "[lb]%s]" % ",".join(v.map(func(x): return str(x))) if v.size() <= 6 else "[lb]%d ids]" % v.size()
			elif v is float:
				v = "%.1f" % v
			parts.append("%s=%s" % [k, str(v)])
		return " ".join(parts)

	func _process(delta: float) -> void:
		if _thinking:
			var el := (Time.get_ticks_msec() - _since) / 1000.0
			_status.text = "thinking… %.1fs  (≈ %d ticks of game time)" % [el, int(ceil(el * 20.0))]
			_status.add_theme_color_override("font_color", Art.AMBER)
		var total := _text.get_total_character_count()
		if _text.visible_characters >= 0 and _shown < total:
			_shown = minf(total, _shown + delta * maxf(420.0, total * 2.5))
			_text.visible_characters = int(_shown)
			if int(_shown) >= total:
				_text.visible_characters = -1
