class_name WorldOverlay
extends Control
## 2D layer over the 3D world: health/progress bars, selection box, rally lines,
## cursor mode hint. Pure drawing; state is pushed in by GameScreen.

const Reports := preload("res://render/report_marks.gd")
var world: WorldView
var selection: Array = []
var drag_rect := Rect2()
var dragging := false
var mode_hint := ""
var show_all_bars := false
var local_player := 0

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)

func _process(_d: float) -> void:
	queue_redraw()

func _draw() -> void:
	if world == null or world.cam == null:
		return
	var pt := Perf.t0()
	_draw_inner()
	Perf.add("overlay", pt)

func _draw_inner() -> void:
	var labels := []
	for r in world.reports:
		var xy := Vector2(r.x, r.y)
		if not world.cam.camera.is_position_behind(Vector3(xy.x, 0.0, xy.y)):
			Reports.draw(self, world.cam.tile_to_screen(xy), r, world.factions[r.owner], world._now, labels)
	var sel := {}
	for i in selection:
		sel[i] = true
	for id in world.visuals:
		var v: EntityVisual = world.visuals[id]
		if v.kind == "resource" and not sel.has(id):
			continue
		if v.kind == "mast":
			_draw_mast_bar(v, id, sel.has(id) or id == world.hovered_id)
			continue
		if v.jammed and not v.last_known:
			_draw_jammed(v, id)
		if GameData.pressure and v.data.has("valve") and not v.last_known:
			_draw_dial(v, id, sel.has(id))
		var hp := int(v.data.get("hp", 0))
		var mhp := maxi(1, int(v.data.get("max_hp", 1)))
		var prog := float(v.data.get("progress", 1.0))
		var show: bool = sel.has(id) or hp < mhp or show_all_bars or id == world.hovered_id or prog < 1.0
		if v.last_known and world.reports_on:
			var where = world.screen_pos(id)
			if where != null:
				Reports.draw(self, where, v.data, world.factions[v.owner_id], world._now, labels, true)
		if not show or v.last_known:
			continue
		var sp = world.screen_pos(id, 0.25)
		if sp == null:
			continue
		var zoom := clampf(22.0 / world.cam.dist, 0.6, 1.6)
		var w := (22.0 if v.kind == "unit" else 56.0) * zoom * (1.4 if v.type == "tank" else 1.0)
		var h := 2.5 * zoom + 1.0
		var r := Rect2(sp - Vector2(w * 0.5, 0), Vector2(w, h))
		if v.kind == "resource":
			var amt := float(v.data.get("amount", 0))
			draw_rect(r.grow(1), Color(0, 0, 0, 0.8))
			draw_rect(Rect2(r.position, Vector2(w * clampf(amt / 4000.0, 0, 1), h)), Art.AMBER)
			continue
		var f := clampf(float(hp) / mhp, 0.0, 1.0)
		var col := Color(0.3, 1.0, 0.45).lerp(Color(1.0, 0.85, 0.2), 1.0 - f) if f > 0.5 else Color(1.0, 0.85, 0.2).lerp(Color(1.0, 0.2, 0.2), 1.0 - f * 2.0)
		if world.hostile(v.owner_id):
			col = Color(1.0, 0.3, 0.35)
		elif local_player < 0 or v.owner_id != local_player:   # watching, or an ally
			col = Art.team_color(v.owner_id).lightened(0.2)
		draw_rect(r.grow(1), Color(0, 0, 0, 0.7))
		draw_rect(Rect2(r.position, Vector2(w * f, h)), col)
		# construction %, training queue and carried brass: IntentOverlay (always on)
	# rally lines for selected own buildings
	for id in selection:
		var v: EntityVisual = world.visuals.get(id)
		if v == null or v.kind != "building":
			continue
		var rl = v.data.get("rally", null)
		if rl is Dictionary and rl.has("x"):
			var a := world.cam.camera.unproject_position(v.global_position + Vector3(0, 0.3, 0))
			var b := world.cam.camera.unproject_position(Vector3(float(rl.x), 0.05, float(rl.y)))
			draw_dashed_line(a, b, Color(0.3, 1.0, 0.45, 0.8), 2.0, 8.0)
			draw_circle(b, 5.0, Color(0.3, 1.0, 0.45, 0.9))
	if dragging and drag_rect.size.length() > 4.0:
		var rr := drag_rect.abs()
		draw_rect(rr, Color(0.3, 1.0, 0.6, 0.08))
		draw_rect(rr, Color(0.3, 1.0, 0.6, 0.9), false, 1.5)
	if mode_hint != "":
		var mp := get_local_mouse_position()
		var font := get_theme_default_font()
		draw_string_outline(font, mp + Vector2(18, 30), mode_hint, HORIZONTAL_ALIGNMENT_LEFT, -1, UiTheme.FS_BODY, 5, Color(0, 0, 0, 0.9))
		draw_string(font, mp + Vector2(18, 30), mode_hint, HORIZONTAL_ALIGNMENT_LEFT, -1, UiTheme.FS_BODY, Art.AMBER)

## v2 Neon Mast: no hp; a capture bar in the capturer's colour while a capture runs (or
## when hovered / selected).
func _draw_mast_bar(v: EntityVisual, id: int, focus: bool) -> void:
	var prog := v.mast_progress()
	if not focus and (prog <= 0.0 or prog >= 1.0):
		return
	var sp = world.screen_pos(id, 0.25)
	if sp == null:
		return
	var zoom := clampf(22.0 / world.cam.dist, 0.6, 1.6)
	var w := 40.0 * zoom
	var h := 3.0 * zoom + 1.0
	var r := Rect2(sp - Vector2(w * 0.5, 0), Vector2(w, h))
	var cap := v.mast_capturer()
	draw_rect(r.grow(1), Color(0, 0, 0, 0.75))
	draw_rect(Rect2(r.position, Vector2(w * prog, h)), Art.team_color(cap) if cap >= 0 else Color(1, 1, 1))
	if bool(v.data.get("contested", false)):
		var font := get_theme_default_font()
		var txt := "CONTESTED"
		var tp := r.position + Vector2(w * 0.5 - font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x * 0.5, -4)
		draw_string_outline(font, tp, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, 4, Color(0, 0, 0, 0.9))
		draw_string(font, tp, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Art.AMBER)

## Overpressure (docs/pressure.md): a pressure gauge beside a machine that is open, hot or burst, or selected. Everybody sees
## how hot it is; whether the valve is open only its own side (a green lamp under the dial).
const DIAL_FROM := PI * 0.75
const DIAL_ARC := PI * 1.5

func _draw_dial(v: EntityVisual, id: int, focus: bool) -> void:
	var hot := clampf(float(v.data.get("pressure", 0.0)) / 100.0, 0.0, 1.0)
	var burst := bool(v.data.get("burst", false))
	var mine := local_player < 0 or not world.hostile(v.owner_id)
	var open := bool(v.data.valve) and mine
	if hot <= 0.01 and not burst and not open and not focus:
		return
	var sp = world.screen_pos(id, 0.25)
	if sp == null:
		return
	var zoom := clampf(22.0 / world.cam.dist, 0.65, 1.6)
	var r := (9.0 if v.kind == "unit" else 13.0) * zoom
	var c: Vector2 = sp + Vector2((16.0 if v.kind == "unit" else 34.0) * zoom + r, -r * 0.4 if v.kind == "unit" else r * 0.7)     # below the bar of what a shop trains
	var red := GameData.pressure_red() / 100.0
	var in_red := hot >= red
	var blink := in_red and fmod(Time.get_ticks_msec() * 0.001, 0.36) < 0.18
	draw_circle(c, r + 2.5, Color(0, 0, 0, 0.75))
	draw_circle(c, r + 1.5, Color(0.72, 0.52, 0.24) if not blink else Color(1.0, 0.35, 0.2))
	draw_circle(c, r, Color(0.10, 0.09, 0.08) if burst else Color(0.93, 0.88, 0.76))
	if burst:
		var k := r * 0.55
		draw_line(c + Vector2(-k, -k), c + Vector2(k, k), Color(1.0, 0.35, 0.2), 2.0 * zoom, true)
		draw_line(c + Vector2(k, -k), c + Vector2(-k, k), Color(1.0, 0.35, 0.2), 2.0 * zoom, true)
		return
	draw_arc(c, r * 0.80, DIAL_FROM + DIAL_ARC * red, DIAL_FROM + DIAL_ARC, 10, Color(0.85, 0.12, 0.08), r * 0.30, true)
	draw_arc(c, r * 0.80, DIAL_FROM, DIAL_FROM + DIAL_ARC * red, 16, Color(0.35, 0.33, 0.28), maxf(1.0, r * 0.10), true)
	var a := DIAL_FROM + DIAL_ARC * hot + (sin(Time.get_ticks_msec() * 0.045 + id) * 0.05 if in_red else 0.0)
	draw_line(c - Vector2.from_angle(a) * r * 0.2, c + Vector2.from_angle(a) * r * 0.82, Color(0.08, 0.05, 0.04), maxf(1.5, 2.0 * zoom), true)
	draw_circle(c, maxf(1.5, r * 0.16), Color(0.08, 0.05, 0.04))
	if open:
		draw_circle(c + Vector2(0, r * 0.62), maxf(1.6, r * 0.20), Color(0.15, 0.85, 0.30))

## v2: "JAMMED" tag over a building a Hackers tank has jammed (it cannot fire).
func _draw_jammed(v: EntityVisual, id: int) -> void:
	var sp = world.screen_pos(id, 1.0)
	if sp == null:
		return
	var font := get_theme_default_font()
	var txt := "JAMMED"
	var flick := 0.75 + 0.25 * sin(Time.get_ticks_msec() * 0.03)
	var tp: Vector2 = sp + Vector2(-font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x * 0.5, -10)
	draw_string_outline(font, tp, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, 4, Color(0, 0, 0, 0.9))
	draw_string(font, tp, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(Art.LIME.r, Art.LIME.g, Art.LIME.b, flick))
