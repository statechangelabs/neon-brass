extends RefCounted
## Frozen sightings use a monochrome outline and a clock, apart from team-coloured entities.
const INK := Color("d2d7dc")
const PAPER := Color("10151be8")

static func _fade(ticks: int) -> float:
	return 1.0 - 0.52 * clampf(float(ticks) / Sim.REPORT_TICKS, 0.0, 1.0)


static func mini(canvas: Control, p: Vector2, age: int) -> void:
	var ink := Color(INK, _fade(age))
	canvas.draw_circle(p, 5.0, Color(PAPER, ink.a))
	canvas.draw_arc(p, 4.2, 0.0, TAU, 16, ink, 1.3, true)
	canvas.draw_polyline(PackedVector2Array([p + Vector2(0, -3), p, p + Vector2(2, 1)]), ink, 1.2, true)


static func draw(canvas: Control, anchor: Vector2, row: Dictionary, faction: String, tick: int, used: Array, building := false) -> void:
	# Camera projections and the health bars use viewport coordinates. The overlay
	# control itself can have a zero-size layout rectangle.
	var screen := canvas.get_viewport().get_visible_rect()
	if not screen.grow(20).has_point(anchor):
		return
	var age := maxi(0, tick - int(row.last_seen_tick))
	var secs := age / Sim.TICKS_PER_SEC
	var alpha := 1.0 if building else _fade(age)
	var ink := Color(INK, alpha)
	var dark := Color(PAPER, PAPER.a * alpha)
	var label := "%s  %d:%02d" % [GameData.display_name(row.type, faction), secs / 60, secs % 60]
	var font := canvas.get_theme_default_font()
	var width := ceilf(font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x) + 29.0
	var origin := Vector2(clampf(anchor.x - width * 0.5, 2, maxf(2, screen.size.x - width - 2)), anchor.y - (25 if building else 46))
	var box := Rect2(origin.round(), Vector2(width, 22))
	for dy in [0, 70, -25, 95, -50, 120]:
		var candidate := Rect2(box.position + Vector2(0, dy), box.size)
		if candidate.position.y >= 0 and candidate.end.y <= screen.size.y and not used.any(func(other): return other.intersects(candidate)):
			box = candidate
			break
	used.append(box.grow(1.0))
	canvas.draw_line(anchor, box.get_center(), Color(ink, alpha * 0.7), 1.0, true)
	if not building:
		canvas.draw_set_transform(anchor.round())
		_symbol(canvas, str(row.type), dark, ink)
		canvas.draw_set_transform(Vector2.ZERO)
	canvas.draw_rect(box, dark)
	canvas.draw_rect(box, Color(ink, alpha * 0.65), false, 1)
	var clock := box.position + Vector2(12, 11)
	canvas.draw_arc(clock, 6, 0.0, TAU, 20, ink, 1.4, true)
	canvas.draw_polyline(PackedVector2Array([clock + Vector2(0,-4), clock, clock + Vector2(3,2)]), ink, 1.4, true)
	canvas.draw_string(font, box.position + Vector2(23,16), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, ink)


static func _symbol(c: Control, type: String, dark: Color, ink: Color) -> void:
	# A dashed outer ring and line drawings stay legible on a bright street or a dark block.
	c.draw_circle(Vector2.ZERO, 17.0, dark)
	for i in 8:
		c.draw_arc(Vector2.ZERO, 17.0, i * TAU / 8, (i + 0.64) * TAU / 8, 6, ink, 1.5, true)
	match type:
		"tank", "siege", "crawler", "raider":
			for y in [-9, 5]:
				c.draw_rect(Rect2(-10, y, 20, 4), ink, false, 1.5)
			c.draw_rect(Rect2(-8,-5,15,10), ink, false, 1.5)
			c.draw_circle(Vector2(-2,0), 3.0, ink, false, 1.5, true)
			c.draw_line(Vector2(1,0), Vector2(13,0), ink, 2.5, true)
		"drone", "airship":
			c.draw_polyline(PackedVector2Array([Vector2(-10,7), Vector2(0,-10), Vector2(10,7), Vector2(0,3), Vector2(-10,7)]), ink, 2.0, true)
		_:
			c.draw_circle(Vector2(0,-5), 4, ink, false, 2.0, true)
			c.draw_arc(Vector2(0,9), 8, PI, TAU, 16, ink, 2.0, true)
