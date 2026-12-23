class_name SeatBoard
extends VBoxContainer
## Who is who in a match of three or four seats, or with allies (docs/seats.md): one row per seat under the top bar, the
## leader first. Allies stand together inside one frame. Whoever watches sees every side's brass, army and headquarters;
## a player sees those of their own side, and of the others only what is public: faction, whether they are in, their masts.
## Reads GameScreen's observations and Sim.stats(); never touches the sim. A match of two without allies has GoalStrip.

const BAR_W := 74.0
const WINDOW_TICKS := 600

var _sig := ""
var _rows := {}               # seat -> {labels}
var _samples := {}            # seat -> [[tick, gathered], ...]

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_TOP_LEFT)
	offset_left = 10
	offset_top = 46
	add_theme_constant_override("separation", 5)

## Called from GameScreen._update_resources (every 0.2 s).
func refresh(gs: GameScreen) -> void:
	var sts := standings(gs)
	var sig := str(sts.map(func(s): return [s.seat, s.team, s.known]))
	if sig != _sig:
		_sig = sig
		_build(sts, gs)
	for s in sts:
		_fill(_rows[int(s.seat)], s)

## Every seat with what this viewer may know, teams together, the strongest team first (a player's own team first).
## [{seat, name, faction, team, known, in, place, brass, income, workers, army, hq (0..1), masts, kills}]
func standings(gs: GameScreen) -> Array:
	var stats: Dictionary = gs.sim.stats()
	var tick := int(gs.sim.tick)
	var held := {}
	for m in gs.driver.obs_cache[0].get("masts", []):
		var o := gs.mast_owner(m)
		held[o] = int(held.get(o, 0)) + 1
	var places: Array = gs.sim.places()
	var out := []
	for p in gs.factions.size():
		var st: Dictionary = stats.get(p, {})
		var known: bool = gs.viewer_knows(p)
		var workers := 0
		var army := 0.0
		if known:
			for u in gs.driver.obs_cache[p].get("own", {}).get("units", []):
				var n := int(u.get("count", 1))
				if str(u.get("type", "")) == "worker":
					workers += n
				else:
					army += n * GameData.cost(str(u.type), gs.factions[p])
		out.append({"seat": p, "name": gs.seat_name(p), "faction": gs.factions[p], "team": gs.team_of(p), "known": known,
			"in": gs.sim.out_since(p) < 0, "place": int(places[p]) if p < places.size() else 0, "brass": int(st.get("brass", 0)),
			"income": _income(p, tick, int(st.get("resources_gathered", 0))), "workers": workers, "army": int(army),
			"hq": float(st.get("hq_hp", 0)) / maxf(1.0, float(st.get("hq_max_hp", 1))), "masts": int(held.get(p, 0)), "kills": int(st.get("kills", 0))})
	var mine := gs.team_of(gs.me) if gs.me >= 0 else -1
	var worth := {}
	for s in out:
		worth[s.team] = float(worth.get(s.team, 0.0)) + (s.army + s.brass + s.workers * 50.0 + 400.0 * s.masts + 1000.0 * s.hq if s["in"] else -5000.0)
	out.sort_custom(func(a, b):
		if a.team != b.team:
			if (a.team == mine) != (b.team == mine):
				return a.team == mine
			if gs.me < 0 and absf(worth[a.team] - worth[b.team]) > 400.0:   # the order does not flicker over small change
				return worth[a.team] > worth[b.team]
			return a.team < b.team
		return a.seat < b.seat)
	return out

func _income(p: int, tick: int, gathered: int) -> int:
	var buf: Array = _samples.get(p, [])
	if not buf.is_empty() and int(buf[-1][0]) > tick:
		buf.clear()   # a replay went back
	if buf.is_empty() or int(buf[-1][0]) != tick:
		buf.append([tick, gathered])
	while buf.size() > 2 and int(buf[1][0]) <= tick - WINDOW_TICKS:
		buf.pop_front()
	_samples[p] = buf
	var span := tick - int(buf[0][0])
	return (gathered - int(buf[0][1])) * 1200 / span if span >= 100 else -1

func _build(sts: Array, gs: GameScreen) -> void:
	for c in get_children():
		remove_child(c)
		c.queue_free()
	_rows = {}
	var box: VBoxContainer = null
	var team := -1
	for s in sts:
		if int(s.team) != team:
			team = int(s.team)
			var allied: int = sts.filter(func(x): return x.team == s.team).size()
			var frame := PanelContainer.new()
			frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
			frame.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
			frame.add_theme_stylebox_override("panel", UiTheme.box(Color(0.03, 0.035, 0.06, 0.88), Art.team_color(team) if allied > 1 else Art.BRASS_DARK, 2 if allied > 1 else 1, 4, 5))
			add_child(frame)
			box = VBoxContainer.new()
			box.mouse_filter = Control.MOUSE_FILTER_IGNORE
			box.add_theme_constant_override("separation", 3)
			frame.add_child(box)
			if allied > 1:
				var mine: bool = gs.me >= 0 and gs.team_of(gs.me) == team
				box.add_child(UiTheme.label("YOUR TEAM" if mine else "TEAM " + " + ".join(PackedStringArray(sts.filter(func(x): return x.team == s.team).map(func(x): return "P%d" % (int(x.seat) + 1)))), 12, Art.TEXT_DIM))
		_rows[int(s.seat)] = _row(box, s, gs)

func _row(parent: Control, s: Dictionary, gs: GameScreen) -> Dictionary:
	var h := HBoxContainer.new()
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_theme_constant_override("separation", 8)
	parent.add_child(h)
	var col := Art.team_color(int(s.seat))
	var chip := ColorRect.new()
	chip.color = col
	chip.custom_minimum_size = Vector2(8, 20)
	h.add_child(chip)
	var out := {"row": h}
	out["name"] = _cell(h, "P%d %s%s" % [int(s.seat) + 1, str(s.name), " (you)" if int(s.seat) == gs.me else ""], 176, col.lightened(0.25), 15)
	(out["name"] as Label).clip_text = true
	_cell(h, str(s.faction).capitalize(), 74, Art.TEXT_DIM, 13)
	var bar := ProgressBar.new()
	bar.show_percentage = false
	bar.max_value = 1.0
	bar.custom_minimum_size = Vector2(BAR_W, 12)
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.add_theme_stylebox_override("background", UiTheme.box(Color(0, 0, 0, 0.7), Art.IRON, 1, 2, 0))
	bar.add_theme_stylebox_override("fill", UiTheme.box(col.darkened(0.15), col, 0, 2, 0))
	h.add_child(bar)
	out["hq"] = bar
	bar.visible = bool(s.known)
	out["text"] = _rich(h, 300 if bool(s.known) else 90)
	return out

func _cell(parent: Control, text: String, w: float, col: Color, size: int) -> Label:
	var l := UiTheme.label(text, size, col)
	l.custom_minimum_size = Vector2(w, 0)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l

func _rich(parent: Control, w: float) -> RichTextLabel:
	var l := RichTextLabel.new()
	l.bbcode_enabled = true
	l.fit_content = true
	l.scroll_active = false
	l.autowrap_mode = TextServer.AUTOWRAP_OFF
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.custom_minimum_size = Vector2(w, 0)
	l.add_theme_font_size_override("normal_font_size", 14)
	parent.add_child(l)
	return l

func _fill(r: Dictionary, s: Dictionary) -> void:
	(r.row as Control).modulate.a = 1.0 if s["in"] else 0.45
	(r.hq as ProgressBar).value = float(s.hq)
	(r.text as RichTextLabel).text = line(s)

## A row's figures (pure; unit-testable).
static func line(s: Dictionary) -> String:
	var dim := Art.TEXT_DIM.to_html(false)
	if not s["in"]:
		return "[color=#%s]OUT%s[/color]" % [dim, (" · place %d" % int(s.place)) if int(s.place) > 0 else ""]
	var parts: PackedStringArray = []
	if s.known:
		parts.append("[color=#ffc25a]%d[/color] [color=#%s]brass%s[/color]" % [int(s.brass), dim, (" +%d/min" % int(s.income)) if int(s.income) >= 0 else ""])
		parts.append("[color=#%s]army[/color] %d" % [dim, int(s.army)])
	if int(s.masts) > 0:
		parts.append("[color=#cbb8ff]%s[/color]" % "◆".repeat(int(s.masts)))
	if parts.is_empty():
		parts.append("[color=#%s]in the match[/color]" % dim)
	return "   ".join(parts)
