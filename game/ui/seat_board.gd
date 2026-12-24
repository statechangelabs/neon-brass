class_name SeatBoard
extends VBoxContainer
## Who is who in a match of three or four seats, or with allies (docs/seats.md): one row per seat under the top bar, always
## in the same place, allies inside one frame, and over them a bar with each side's share of all strength. Whoever watches sees
## every side's brass, army and headquarters;
## a player sees those of their own side, and of the others only what is public: faction, whether they are in, their masts.
## Reads GameScreen's observations and Sim.stats(); never touches the sim. A match of two without allies has GoalStrip.

const BAR_W := 74.0
const WINDOW_TICKS := 600
## The columns after the name: [key, heading, width].
const COLS := [["brass", "brass", 48], ["income", "per min", 52], ["army", "army", 46], ["masts", "masts", 42], ["note", "", 96]]
const NAME_W := 176
const FACTION_W := 70
const GAP := 8

var _sig := ""
var _rows := {}               # seat -> {row, hq, <a column's key>: Label}
var _heads := {}              # team -> Label in the frame of allies
var _strength: StrengthBar
var _masts: MastBar
var _race: Label
var _samples := {}            # seat -> [[tick, gathered], ...]

## A seat's sign: a bar in its colour; with allies, the shape its team's units stand on (WorldView.team_shape).
class SeatMark extends Control:
	var col := Color.WHITE
	var corners := -1             # -1 bar, 0 circle, else a polygon with so many corners, one of them up

	func _init(c: Color, n: int) -> void:
		col = c
		corners = n
		custom_minimum_size = Vector2(8 if n < 0 else 18, 20)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var mid := size * 0.5
		if corners < 0:
			draw_rect(Rect2(Vector2.ZERO, size), col)
		elif corners == 0:
			draw_arc(mid, 6.5, 0, TAU, 28, col, 3.0, true)
		else:
			var pts := SeatBoard.polygon(mid, 8.0, corners)
			pts.append(pts[0])
			pts.append(pts[1])
			draw_polyline(pts, col, 3.0, true)

## Who is ahead, for somebody who sees every side: each seat's share of all strength, allies side by side.
class StrengthBar extends Control:
	var parts: Array = []         # [[colour, share, team], ...]

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.7))
		var x := 0.0
		for i in parts.size():
			var w: float = parts[i][1] * size.x
			var gap := 3.0 if i > 0 and parts[i][2] != parts[i - 1][2] else 0.0
			draw_rect(Rect2(x + gap, 0, maxf(0.0, w - gap), size.y), parts[i][0])
			x += w

## The race that decides the match: one block per mast in its holder's colour, allies side by side, the free ones last,
## and a line where a side has enough.
class MastBar extends Control:
	var holders: Array = []       # [[colour, team], ...], team -1: free
	var need := 0

	func _draw() -> void:
		var n := holders.size()
		if n == 0:
			return
		var w := size.x / n
		for i in n:
			var r := Rect2(i * w + 1.5, 0, w - 3.0, size.y)
			draw_rect(r, holders[i][0] if holders[i][1] >= 0 else Color(0.22, 0.23, 0.3))
		draw_rect(Rect2(need * w - 1.0, -4, 2, size.y + 8), Color(1, 1, 1, 0.9))

static func polygon(mid: Vector2, r: float, corners: int) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for i in corners:
		pts.append(mid + Vector2.UP.rotated(TAU * i / corners) * r)
	return pts

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_TOP_LEFT)
	offset_left = 10
	offset_top = 46
	add_theme_constant_override("separation", 4)

## Called from GameScreen._update_resources (every 0.2 s).
func refresh(gs: GameScreen) -> void:
	var sts := standings(gs)
	var sig := str(sts.map(func(s): return [s.seat, s.team, s.known]))
	if sig != _sig:
		_sig = sig
		_build(sts, gs)
	for s in sts:
		_fill(_rows[int(s.seat)], s, not _heads.has(int(s.team)))
	for t in _heads:
		var side := sts.filter(func(s): return int(s.team) == t)
		(_heads[t] as Label).text = head(side, gs.me >= 0 and gs.team_of(gs.me) == t)
	_fill_masts(gs, sts)
	_strength.visible = sts.all(func(s): return s.known)
	if _strength.visible:
		var sum := maxf(1.0, sts.reduce(func(a, s): return a + float(s.worth), 0.0))
		_strength.parts = sts.map(func(s): return [Art.team_color(int(s.seat)), float(s.worth) / sum, int(s.team)])
		_strength.queue_redraw()

## The masts, and in words what they mean: how many it takes, or who is about to win.
func _fill_masts(gs: GameScreen, sts: Array) -> void:
	var o: Dictionary = gs.driver.obs_cache[0]
	var hold: Dictionary = o.get("mast_hold", {})
	var n: int = o.get("masts", []).size()
	(_masts.get_parent() as Control).visible = n > 0
	if n == 0:
		return
	_masts.holders = []
	for s in sts:
		for i in int(s.masts):
			_masts.holders.append([Art.team_color(int(s.seat)), int(s.team)])
	while _masts.holders.size() < n:
		_masts.holders.append([Color.WHITE, -1])
	_masts.need = int(hold.get("majority", 0))
	_masts.queue_redraw()
	var lead := GoalStrip.mast_lead(o)
	var need := int(hold.get("need", 0))
	_race.text = "%d of %d for %s wins" % [_masts.need, n, GoalStrip._mmss(need)] if lead.is_empty() else \
		"%s wins in %s" % [str(lead.who), GoalStrip._mmss(need - int(lead.hold))]
	_race.add_theme_color_override("font_color", Art.TEXT_DIM if lead.is_empty() else Art.team_color(int(lead.seat)).lightened(0.25))
	_race.add_theme_font_size_override("font_size", 14 if lead.is_empty() else 20)

## Every seat with what this viewer may know: allies together, a player's own side first, else in the order of the seats,
## so that a row stays where it is. wins_in: ticks until this side wins by its masts, -1 while no clock runs.
func standings(gs: GameScreen) -> Array:
	var stats: Dictionary = gs.sim.stats()
	var tick := int(gs.sim.tick)
	var obs: Dictionary = gs.driver.obs_cache[0]
	var masts: Array = obs.get("masts", [])
	var held := {}
	for m in masts:
		var o := gs.mast_owner(m)
		held[o] = int(held.get(o, 0)) + 1
	var need := int(obs.get("mast_hold", {}).get("need", 0))
	var clock := {}
	for s in obs.get("seats", []):
		clock[int(s.seat)] = int(s.get("mast_hold", 0))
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
		var hq := float(st.get("hq_hp", 0)) / maxf(1.0, float(st.get("hq_max_hp", 1)))
		var alive: bool = gs.sim.out_since(p) < 0
		var mine := int(held.get(p, 0))
		var brass := int(st.get("brass", 0))
		out.append({"seat": p, "name": gs.seat_name(p), "faction": gs.factions[p], "team": gs.team_of(p), "known": known,
			"in": alive, "place": int(places[p]) if p < places.size() else 0, "brass": brass,
			"income": _income(p, tick, int(st.get("resources_gathered", 0))), "workers": workers, "army": int(army),
			"hq": hq, "masts": mine, "all_masts": masts.size(), "kills": int(st.get("kills", 0)),
			"wins_in": need - int(clock.get(p, 0)) if alive and int(clock.get(p, 0)) > 0 else -1,
			"worth": army + brass + workers * 50.0 + 400.0 * mine + 1000.0 * hq if alive else 0.0})
	var own := gs.team_of(gs.me) if gs.me >= 0 else -1
	out.sort_custom(func(a, b):
		if a.team != b.team:
			return a.team == own or (b.team != own and a.team < b.team)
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
	_heads = {}
	var shapes: bool = sts.any(func(s): return gs.world.team_shape(int(s.seat)) >= 0)
	var heading := _frame(Art.BRASS_DARK, 1)
	var race := _line(heading)
	var title := _cell(race, "MASTS", 48, Color("cbb8ff"), 14)
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_masts = MastBar.new()
	_masts.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_masts.custom_minimum_size = Vector2(264, 16)
	_masts.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	race.add_child(_masts)
	_race = _cell(race, "", 0, Art.TEXT_DIM, 14)
	_strength = StrengthBar.new()
	_strength.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_strength.custom_minimum_size = Vector2(0, 6)
	heading.add_child(_strength)
	var top := _line(heading)
	_cell(top, "", (18 if shapes else 8) + NAME_W + FACTION_W + 2 * GAP, Art.TEXT_DIM, 12)
	_cell(top, "base", BAR_W, Art.TEXT_DIM, 12)
	for c in COLS:
		if c[1] != "":
			_number(_cell(top, c[1], c[2], Art.TEXT_DIM, 12))
	var box: VBoxContainer = null
	var team := -1
	for s in sts:
		if int(s.team) != team:
			team = int(s.team)
			var allied: int = sts.filter(func(x): return x.team == s.team).size()
			box = _frame(Art.BRASS if allied > 1 else Art.BRASS_DARK, 2 if allied > 1 else 1)
			if allied > 1:
				_heads[team] = UiTheme.label("", 13, Art.TEXT)
				box.add_child(_heads[team])
		_rows[int(s.seat)] = _row(box, s, gs)

## A dark box in the column; returns what to put its lines in.
func _frame(border: Color, width: int) -> VBoxContainer:
	var frame := PanelContainer.new()
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	frame.add_theme_stylebox_override("panel", UiTheme.box(Color(0.03, 0.035, 0.06, 0.88), border, width, 4, 5))
	add_child(frame)
	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", 3)
	frame.add_child(box)
	return box

func _line(parent: Control) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_theme_constant_override("separation", GAP)
	parent.add_child(h)
	return h

func _row(parent: Control, s: Dictionary, gs: GameScreen) -> Dictionary:
	var h := _line(parent)
	var col := Art.team_color(int(s.seat))
	h.add_child(SeatMark.new(col, gs.world.team_shape(int(s.seat))))
	var out := {"row": h}
	out["name"] = _cell(h, "P%d %s%s" % [int(s.seat) + 1, str(s.name), " (you)" if int(s.seat) == gs.me else ""], NAME_W, col.lightened(0.25), 15)
	(out["name"] as Label).clip_text = true
	_cell(h, str(s.faction).capitalize(), FACTION_W, Art.TEXT_DIM, 13)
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
	bar.modulate.a = 1.0 if bool(s.known) else 0.0
	var colors := {"brass": Color("ffc25a"), "masts": Color("cbb8ff"), "note": col.lightened(0.25)}
	for c in COLS:
		out[c[0]] = _number(_cell(h, "", c[2], colors.get(c[0], Art.TEXT), 14))
	return out

func _cell(parent: Control, text: String, w: float, col: Color, size: int) -> Label:
	var l := UiTheme.label(text, size, col)
	l.custom_minimum_size = Vector2(w, 0)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l

func _number(l: Label) -> Label:
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	return l

func _fill(r: Dictionary, s: Dictionary, alone: bool) -> void:
	(r.row as Control).modulate.a = 1.0 if s["in"] else 0.45
	(r.hq as ProgressBar).value = float(s.hq)
	var t := texts(s, alone)
	for k in t:
		(r[k] as Label).text = t[k]
	(r.note as Label).visible = t.note != ""

## What a row says in each column (pure; unit-testable). "?" is what this viewer may not know.
static func texts(s: Dictionary, alone: bool) -> Dictionary:
	if not s["in"]:
		return {"brass": "", "income": "", "army": "", "masts": "", "note": "OUT" + ((", place %d" % int(s.place)) if int(s.place) > 0 else "")}
	return {"brass": str(int(s.brass)) if s.known else "?", "income": "?" if not s.known else ("+%d" % int(s.income) if int(s.income) >= 0 else ""),
		"army": str(int(s.army)) if s.known else "?", "masts": str(int(s.masts)) if int(s.all_masts) > 0 else "",
		"note": "wins in " + GoalStrip._mmss(int(s.wins_in)) if alone and int(s.wins_in) >= 0 else ""}

## The line over a team: who is in it, the masts they hold together, and the clock once they hold enough.
static func head(side: Array, mine: bool) -> String:
	var out := "YOUR TEAM" if mine else "TEAM " + " + ".join(PackedStringArray(side.map(func(s): return "P%d" % (int(s.seat) + 1))))
	if int(side[0].all_masts) > 0:
		out += "    %d of %d masts" % [side.reduce(func(a, s): return a + int(s.masts), 0), int(side[0].all_masts)]
	var clock: int = side.reduce(func(a, s): return maxi(a, int(s.wins_in)), -1)
	return out + ("    WINS IN " + GoalStrip._mmss(clock) if clock >= 0 else "")
