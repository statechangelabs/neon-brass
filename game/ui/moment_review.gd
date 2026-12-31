extends Node
## Attached only to the ordinary, finished match. The old result page is fully
## usable throughout the analysis and remains the page if the record fails.
const Job := preload("res://runner/moment_job.gd")
const Select := preload("res://runner/moments.gd")
const U := preload("res://runner/rutil.gd")
const Clip := preload("res://ui/moment_clip.gd")

var _job := Job.new()
var _task := -1
var _game: Node
var panel: PanelContainer
var clip: Control
var rows: Array = []
var cards: Array = []
var _note: Label
var _speaker: Label
var _line: Control
var _active := 0
var _has_words := false
var _winner := -1

static func allowed(d: MatchDriver) -> bool:
	if not d.finished:
		return false
	if d.online == null:
		# A departed seat can have a saved replay while the other three still play.
		return not (d.replay_mode and d.config.has("online") and d.sim.winner() < 0)
	if not d.online.is_over() or d.online_result.is_empty():
		return false
	var msg: Dictionary = d.online.client.end_msg
	# The server may drop just one seat with a local forfeit. That is not a room end.
	return msg.get("t") == "end" and (msg.reason == "finished" or
		(d.n_seats() == 2 and msg.reason in ["forfeit", "disconnect"] and msg.winner >= 0))

func begin(game: Node, winner: int) -> void:
	_winner = winner
	_game = game
	var d: MatchDriver = game.driver
	if d.finished and d.online and d.online.client.end_msg.is_empty():
		d.online.client.ended.connect(func(_r, _w, _m): begin(game, winner), CONNECT_ONE_SHOT)
		return
	if not allowed(d) or OS.has_feature("web") and not OS.has_feature("threads"):
		return
	var rp: String
	var trace: String
	if d.replay_mode:
		rp = d.replay_path
		trace = rp.trim_suffix(".replay.json") + ".jsonl"
		if not FileAccess.file_exists(trace):
			var recordings := U.resolve_path("recordings") + "/"
			if not rp.begins_with(recordings):
				return
			trace = U.resolve_path("traces").path_join(trace.trim_prefix(recordings))
	else:
		rp = d.runner.replay_path
		trace = d.runner.trace_path
	if rp.is_empty() or trace.is_empty() or not FileAccess.file_exists(trace) or not FileAccess.file_exists(rp):
		return
	var tick := int(d.sim.tick)
	var final_hash := U.hex64(d.sim.state_hash())
	_task = WorkerThreadPool.add_task(_job.run.bind(rp, trace, tick, final_hash), false, "Match moments")

func _exit_tree() -> void:
	if _task >= 0:
		_job.cancel()
		WorkerThreadPool.wait_for_task_completion(_task)

func _process(_dt: float) -> void:
	if _task < 0 or not WorkerThreadPool.is_task_completed(_task):
		return
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	set_process(false)
	var hud: Hud = _game.hud
	if _job.result.is_empty() or not hud._end_panel.visible or not allowed(_game.driver):
		return
	rows = _job.result.moments
	_build(hud)

func _build(hud: Hud) -> void:
	var me := -1 if _game.hotseat else int(_game.me)
	var words := preload("res://ui/moment_words.gd").new(_game.factions, me, _game.world.map, _game.world.teams)
	words.describe(rows)
	var note := words.summary(_job.result.leader)
	_has_words = rows.any(func(m): return m.has("reply"))
	_game._score(_winner, words)
	var scores := hud._end_panel
	if not TitleArt.there():
		var shade := ColorRect.new()
		shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		shade.color = Color(0.01, 0.015, 0.04, 0.57)
		hud.root.add_child(shade)
		hud.root.move_child(shade, scores.get_index())
		scores.visibility_changed.connect(func(): shade.visible = scores.visible)
	var k := minf(1.0, 738.0 / scores.size.x)
	scores.scale = Vector2.ONE * k
	scores.position = Vector2(400, 431) - scores.size * k * 0.5
	panel = PanelContainer.new()
	panel.name = "MatchMoments"
	panel.add_theme_stylebox_override("panel", BrassPlate.panel(Art.BRASS))
	panel.custom_minimum_size.x = 728
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.offset_left = 8
	panel.offset_right = 736
	panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	hud.root.add_child(panel)
	scores.visibility_changed.connect(func(): panel.visible = scores.visible)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	panel.add_child(box)
	box.add_child(UiTheme.neon_label("IN THIS MOMENT IT WAS DECIDED" if note == "" else "ONE-SIDED BATTLE", UiTheme.FS_HEADING, Art.AMBER))
	if note != "":
		var summary := UiTheme.label(note, UiTheme.FS_BODY, Art.TEXT)
		summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		box.add_child(summary)
	box.add_child(UiTheme.label("Select a moment to watch the replay from four seconds before.", UiTheme.FS_BODY, Art.TEXT_DIM))
	_line = Control.new()
	_line.custom_minimum_size.y = 74
	_line.draw.connect(_timeline)
	_line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_line)
	for i in rows.size():
		var m: Dictionary = rows[i]
		var b := UiTheme.button("", play.bind(i))
		b.focus_mode = Control.FOCUS_ALL
		b.name = "Moment%d" % i
		b.custom_minimum_size.y = 77 if _has_words else (100 if rows.size() == 5 else 116)
		b.mouse_entered.connect(_highlight.bind(i))
		b.focus_entered.connect(_highlight.bind(i))
		b.draw.connect(_card.bind(i, b))
		cards.append(b)
		box.add_child(b)
		var marker := UiTheme.button(str(i + 1), play.bind(i), m.text)
		marker.custom_minimum_size = Vector2(32, 30)
		marker.add_theme_font_size_override("font_size", UiTheme.FS_SMALL)
		marker.mouse_entered.connect(_highlight.bind(i))
		_line.add_child(marker)
	if _has_words:
		_speaker = UiTheme.label("", UiTheme.FS_BODY, Art.CYAN)
		box.add_child(_speaker)
		_note = UiTheme.label("", UiTheme.FS_BODY, Art.TEXT)
		_note.custom_minimum_size.y = 100
		_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_note.max_lines_visible = 4
		_note.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		box.add_child(_note)
		_active = rows.find_custom(func(m): return m.get("live", false))
		if _active < 0:
			_active = rows.find_custom(func(m): return m.has("reply"))
	_highlight(_active)
	_line.resized.connect(_markers)
	_markers.call_deferred()
	panel.modulate.a = 0.0
	panel.create_tween().tween_property(panel, "modulate:a", 1.0, 0.25)

func _markers() -> void:
	var prev := -50.0
	for i in rows.size():
		var x := clampf(_at(i), prev + 68, _line.size.x - 18 - 68 * (rows.size() - 1 - i))
		var marker: Button = _line.get_child(i)
		marker.size = Vector2(32, 30)
		marker.position = Vector2(x - 16, 1)
		prev = x
	_line.queue_redraw()

func _at(i: int) -> float:
	return lerpf(17, _line.size.x - 17, float(rows[i].tick) / _job.result.ticks)

func _timeline() -> void:
	var w := _line.size.x
	var font := UiTheme.mono_font()
	_line.draw_line(Vector2(17, 51), Vector2(w - 17, 51), Art.BRASS, 2)
	for n in 5:
		var x := lerpf(17, w - 17, n / 4.0)
		_line.draw_line(Vector2(x, 48), Vector2(x, 54), Art.TEXT_DIM)
		_line.draw_string(font, Vector2(clampf(x - 28, 0, w - 56), 73), Select.clock(_job.result.ticks * n / 4), HORIZONTAL_ALIGNMENT_CENTER, 56, 14, Art.TEXT_DIM)
	for i in rows.size():
		var x := _at(i)
		var color := Art.team_color(rows[i].seat).lightened(0.25)
		_line.draw_line(_line.get_child(i).position + Vector2(16, 29), Vector2(x, 51), color, 2)
		_line.draw_circle(Vector2(x, 51), 5 if i == _active else 3, color)

func _card(i: int, b: Button) -> void:
	var m: Dictionary = rows[i]
	var col := Art.team_color(m.seat).lightened(0.23)
	var width := b.size.x
	b.draw_rect(Rect2(1, 4, 4, b.size.y - 8), col)
	var y := b.size.y * 0.5
	var size_px := 17 if _has_words else 19
	b.draw_string(UiTheme.mono_font(), Vector2(17, y + 7), Select.clock(m.tick), HORIZONTAL_ALIGNMENT_LEFT, 76, 20, Art.AMBER)
	var two := UiTheme.bold_font().get_string_size(m.text, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px).x > width - 138
	b.draw_multiline_string(UiTheme.bold_font(), Vector2(100, y - (16 if two else 9)), m.text, HORIZONTAL_ALIGNMENT_LEFT, width - 138, size_px, 2, Art.TEXT)
	var detail: String = m.reference
	if m.has("reply"):
		detail += "   ·   " + m.model
	b.draw_string(UiTheme.body_font(), Vector2(100, y + (29 if two else 18)), detail, HORIZONTAL_ALIGNMENT_LEFT, width - 138, 16, col)
	b.draw_colored_polygon(PackedVector2Array([Vector2(width - 27, y - 8), Vector2(width - 14, y), Vector2(width - 27, y + 8)]), Art.AMBER if i == _active else Art.TEXT_DIM)

func _highlight(i: int) -> void:
	_active = i
	for n in cards.size():
		var col := Art.team_color(rows[n].seat).lightened(0.2)
		cards[n].add_theme_stylebox_override("normal", UiTheme.box(Color(0.045, 0.055, 0.09, 0.92), col if n == i else Art.BRASS_DARK, 1, 4))
		cards[n].queue_redraw()
		_line.get_child(n).add_theme_color_override("font_color", col)
	_line.queue_redraw()
	if _note:
		var m: Dictionary = rows[i]
		_speaker.text = "%s   /   %s   ·   %s" % [m.side, m.get("model", "Replay"), Select.clock(m.issued)]
		_note.text = Clip.words(m) if m.has("reply") else m.get("detail", m.text)

func play(i: int) -> void:
	if clip or not allowed(_game.driver) or not panel.visible:
		return
	_highlight(i)
	clip = Clip.new()
	_game.hud.root.add_child(clip)
	_game.set_process_unhandled_input(false)
	clip.closed.connect(_return)
	clip.open(rows[i], _job.result.actions, _game)

func _return() -> void:
	clip.queue_free()
	clip = null
	_game.set_process_unhandled_input(true)
	cards[_active].grab_focus()
