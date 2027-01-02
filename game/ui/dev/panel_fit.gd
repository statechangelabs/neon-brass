extends Node
## DEV (#28): freezes the match/driver, pushes worst-case decisions (huge latency/cost totals,
## long subtitles, many tool calls) into every thinking card, expands every card (Foundry folds
## scripted cards by default), opens the phone Notes sheet or a hidden desktop thinking panel
## (e.g. an all-scripted Warlord replay), then checks that every laid-out card and control stays
## inside the usable scroll viewport and window. Prints {"panel_fit": "pass"|"fail", ...},
## optionally saves a screenshot, quits.
##   godot --path game -- --replay=<r> --movie --movie-hud=full --intro=0 --panel-fit[=out.png]
##   godot --path game --resolution 430x932 -- --phone-ui-preview --phone-ui-portrait --spectate --panel-fit[=out.png]

var out_png := ""
var _t := 0.0
var _frozen := false
var _pushed := false

func _silence(sig: Signal) -> void:
	for conn in sig.get_connections():
		var cb: Callable = conn.get("callable")
		if cb.is_valid() and sig.is_connected(cb):
			sig.disconnect(cb)

func _freeze_driver(g: GameScreen) -> void:
	if g.driver == null:
		return
	g.driver.paused = true
	g.driver.set_process(false)
	_silence(g.driver.decision)
	_silence(g.driver.thinking_started)
	_silence(g.driver.thinking_partial)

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

func _process(delta: float) -> void:
	_t += delta
	var gs := get_parent().get_children().filter(func(c): return c is GameScreen)
	if gs.is_empty():
		return
	var g: GameScreen = gs[0]
	if not _frozen:
		_frozen = true
		_freeze_driver(g)
		if g.phone_mode and g.phone_console != null:
			if not g.phone_console._notes.visible:
				g.phone_console._toggle_notes()
		elif g.hud._think_scroll != null and not g.hud._think_scroll.visible:
			g.hud.toggle_thinking()
	if _t < 1.5:
		return
	if not _pushed:
		_pushed = true
		for p in g.hud.thinking.cards:
			var card = g.hud.thinking.cards[p]
			card.set_collapsed(false)
			for i in 70:
				card.push({"tick": 123456 + i, "latency_ms": 99999, "cost_ticks": 98765,
					"thinking": "Long reasoning line with a_very_long_unbroken_identifier_that_should_wrap_somewhere " + str(i),
					"commands": [{"tool": "attack_move", "units": range(40), "x": 123.456, "y": 78.9},
						{"tool": "train", "building": 31, "count": 5, "unit": "infantry"}]})
		return
	if _t < 2.5:
		return
	var vw := get_viewport().get_visible_rect().size.x
	var bad: Array = []
	var scroll: ScrollContainer = null
	if g.phone_mode and g.phone_console != null:
		scroll = g.phone_console._notes_scroll
	elif g.hud._think_scroll != null:
		scroll = g.hud._think_scroll
	var usable := Rect2()
	if scroll == null or not is_instance_valid(scroll):
		bad.append("no thinking scroll container")
	else:
		if not scroll.is_visible_in_tree():
			bad.append("thinking scroll hidden")
		var sr := scroll.get_global_rect()
		if sr.size.x <= 0.5 or sr.size.y <= 0.5:
			bad.append("scroll has no size %.1fx%.1f" % [sr.size.x, sr.size.y])
		if sr.position.x < -0.5 or sr.end.x > vw + 0.5:
			bad.append("scroll x %.0f..%.0f outside window" % [sr.position.x, sr.end.x])
		usable = _usable_scroll_rect(scroll)
		if usable.size.x <= 0.5 or usable.size.y <= 0.5:
			bad.append("scroll usable viewport has no size %.1fx%.1f" % [usable.size.x, usable.size.y])
	if g.hud.thinking.cards.is_empty():
		bad.append("no thinking cards")
	for p in g.hud.thinking.cards:
		var card: Control = g.hud.thinking.cards[p]
		var card_rect := card.get_global_rect()
		var body: Control = card._body
		if not card.is_visible_in_tree():
			bad.append("card %d hidden" % int(p))
		if card.collapsed or not body.is_visible_in_tree() or body.size.y <= 0.0:
			bad.append("card %d not expanded" % int(p))
		if card_rect.size.x <= 0.5 or card_rect.size.y <= 0.5:
			bad.append("card %d has no size" % int(p))
		for c in [card] + card.find_children("*", "Control", true, false):
			var ctl := c as Control
			if not ctl.is_visible_in_tree():
				continue
			var r := ctl.get_global_rect()
			if r.position.x < -0.5:
				bad.append("%s left=%.0f" % [ctl.get_class(), r.position.x])
			if r.end.x > vw + 0.5:
				bad.append("%s right=%.0f" % [ctl.get_class(), r.end.x])
			if usable.size.x > 0.5 and (r.position.x < usable.position.x - 0.5 or r.end.x > usable.end.x + 0.5):
				bad.append("%s outside usable scroll %.0f..%.0f" % [ctl.get_class(), usable.position.x, usable.end.x])
			if ctl != card and (r.position.x < card_rect.position.x - 0.5 or r.end.x > card_rect.end.x + 0.5):
				bad.append("%s outside card %.0f..%.0f" % [ctl.get_class(), card_rect.position.x, card_rect.end.x])
	var r: Rect2 = g.hud.thinking.cards.values()[0].get_global_rect() if not g.hud.thinking.cards.is_empty() else Rect2()
	if out_png != "":
		get_viewport().get_texture().get_image().save_png(out_png)
	print(JSON.stringify({"panel_fit": "pass" if bad.is_empty() and not g.hud.thinking.cards.is_empty() else "fail",
		"cards": g.hud.thinking.cards.size(), "viewport_w": vw, "card0": [r.position.x, r.end.x], "overflow": bad.slice(0, 8)}))
	get_tree().quit()
