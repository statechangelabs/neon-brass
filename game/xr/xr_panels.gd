class_name XrPanels
extends RefCounted
## Painters for the observer's boards: the waist-level minimap + console and
## the two below-eye boards. All drawing is in logical board pixels (the
## SubViewport is drawn at FINE x that and drawn onto a quad in room metres).
## Follows the SubViewport-on-quad pattern of Degrees of Freedom board.gd and
## hud.gd, kept self-contained so the XR slice does not depend on the desktop
## HUD's layout.

const BG := Color(0.035, 0.050, 0.075, 0.94)
const PANEL := Color(0.055, 0.078, 0.112, 0.92)
const LINE := Color(0.24, 0.34, 0.46, 0.85)
const INK := Color(0.88, 0.93, 0.98, 0.96)
const DIM := Color(0.58, 0.68, 0.78, 0.92)
const AMBER := Color(0.98, 0.68, 0.27, 1.0)
const CYAN := Color(0.45, 0.82, 1.0, 1.0)
const GREEN := Color(0.45, 0.95, 0.62, 1.0)
const RED := Color(1.0, 0.40, 0.36, 1.0)
const TERRAIN_STREET := Color(0.20, 0.22, 0.30)
const TERRAIN_BLOCK := Color(0.055, 0.060, 0.085)
const TERRAIN_WATER := Color(0.05, 0.19, 0.24)
const TERRAIN_RESOURCE := Color(0.42, 0.30, 0.14)


static func _font() -> Font:
	return XrLook.font()


static func _text(canvas: Control, pos: Vector2, text: String, size: int, color: Color, width: float = -1.0) -> void:
	var f := _font()
	if width > 0.0:
		text = _fit(f, text, size, width)
	canvas.draw_string(f, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)


static func _text_center(canvas: Control, rect: Rect2, text: String, size: int, color: Color) -> void:
	var f := _font()
	var sz := f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size)
	var pos := Vector2(rect.position.x + (rect.size.x - sz.x) * 0.5, rect.position.y + (rect.size.y + sz.y * 0.62) * 0.5)
	canvas.draw_string(f, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)


static func _fit(f: Font, text: String, size: int, max_width: float) -> String:
	if f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x <= max_width:
		return text
	var out := text
	while out.length() > 1 and f.get_string_size(out + "…", HORIZONTAL_ALIGNMENT_LEFT, -1, size).x > max_width:
		out = out.substr(0, out.length() - 1)
	return out + "…"


static func _button(canvas: Control, rect: Rect2, text: String, hovered: bool, accent: Color = AMBER, size: int = 24) -> void:
	var fill := Color(accent.r, accent.g, accent.b, 0.30 if hovered else 0.16)
	var border := accent if hovered else Color(accent.r, accent.g, accent.b, 0.55)
	canvas.draw_rect(rect, fill, true)
	canvas.draw_rect(rect, border, false, 2.0)
	_text_center(canvas, rect, text, size, INK if hovered else Color(0.90, 0.93, 0.96, 0.95))


static func _terrain_pixels(tile: String) -> Color:
	match tile:
		"#":
			return TERRAIN_BLOCK
		"~":
			return TERRAIN_WATER
		"=":
			return TERRAIN_WATER
		"*":
			return TERRAIN_RESOURCE
	return TERRAIN_STREET


## Build a small terrain texture once for the console's minimap from the
## WorldView map. Returns null when there is no world (unit tests).
static func build_terrain(world: Variant, map_w: int, map_h: int, fine: int = XrTabletopMath.MINIMAP_FINE) -> ImageTexture:
	if world == null or map_w <= 0 or map_h <= 0:
		return null
	var img := Image.create(map_w * fine, map_h * fine, false, Image.FORMAT_RGBA8)
	for y in map_h:
		for x in map_w:
			var col := TERRAIN_STREET
			if world.has_method("_tile"):
				var t: String = str(world.call("_tile", x, y))
				col = _terrain_pixels(t)
				if t == "#":
					var edge := false
					for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
						var nx: int = x + d.x
						var ny: int = y + d.y
						if nx >= 0 and ny >= 0 and nx < map_w and ny < map_h and str(world.call("_tile", nx, ny)) != "#":
							edge = true
							break
					if edge:
						col = Color(0.36, 0.25, 0.46)
			for fy in fine:
				for fx in fine:
					img.set_pixel(x * fine + fx, y * fine + fy, col)
	return ImageTexture.create_from_image(img)


## The waist-level minimap + console (1024 x 512 logical).
static func paint_console(canvas: Control, size: Vector2, ctx: Dictionary) -> void:
	var w := size.x
	var h := size.y
	canvas.draw_rect(Rect2(0, 0, w, h), BG, true)
	canvas.draw_rect(Rect2(0, 0, w, h), Color(AMBER.r, AMBER.g, AMBER.b, 0.65), false, 3.0)
	_text(canvas, Vector2(24, 46), "NEON BRASS · TACTICAL CONSOLE", 30, AMBER, 620)
	var scale_ := float(ctx.get("scale", XrTabletopMath.DEFAULT_WORLD_SCALE))
	var at_table := bool(ctx.get("at_table", false))
	var mode := "WHOLE FIELD" if at_table else "DETAIL"
	_text(canvas, Vector2(640, 44), "1 m = %.1f tiles · %s" % [scale_, mode], 22, DIM, 360)

	var map_w := float(ctx.get("map_w", 64.0))
	var map_h := float(ctx.get("map_h", 64.0))
	var region := XrTabletopMath.CONSOLE_MINIMAP_REGION
	canvas.draw_rect(region.grow(2.0), PANEL, true)
	var map_rect := XrTabletopMath.minimap_rect(region, map_w, map_h)
	canvas.draw_rect(map_rect, Color(0.02, 0.03, 0.05), true)
	var terrain: Texture2D = ctx.get("terrain")
	if terrain != null:
		canvas.draw_texture_rect(terrain, map_rect, false, Color(1, 1, 1, 0.95))
	else:
		for i in 5:
			var fy := map_rect.position.y + map_rect.size.y * float(i) / 4.0
			canvas.draw_line(Vector2(map_rect.position.x, fy), Vector2(map_rect.end.x, fy), LINE * 0.5, 1.0)
		for i in 5:
			var fx := map_rect.position.x + map_rect.size.x * float(i) / 4.0
			canvas.draw_line(Vector2(fx, map_rect.position.y), Vector2(fx, map_rect.end.y), LINE * 0.5, 1.0)
	var s := map_rect.size.x / maxf(map_w, 1.0)
	for e in ctx.get("entities", []):
		var d: Dictionary = e
		if not d.has("field"):
			continue
		var fp: Vector3 = d.field
		var p := XrTabletopMath.field_to_minimap_px(fp, map_rect, map_w, map_h)
		var col: Color = d.get("color", CYAN)
		var kind := str(d.get("kind", "unit"))
		if kind == "building":
			var half := maxf(1.5, float(d.get("footprint", 1.0)) * s * 0.5)
			canvas.draw_rect(Rect2(p - Vector2(half, half), Vector2(half * 2.0, half * 2.0)), col.darkened(0.25), true)
			canvas.draw_rect(Rect2(p - Vector2(half, half), Vector2(half * 2.0, half * 2.0)), Color(1, 1, 1, 0.45), false, 1.0)
		elif kind == "resource":
			canvas.draw_rect(Rect2(p - Vector2(s * 0.6, s * 0.6), Vector2(s * 1.2, s * 1.2)), AMBER * 0.9, true)
		else:
			var rad := maxf(2.0, s * (0.85 if str(d.get("type", "")) == "tank" else 0.62))
			canvas.draw_circle(p, rad + 1.0, Color(0, 0, 0, 0.6))
			canvas.draw_circle(p, rad, col)
	# Where the observer is looking / standing in the field, and recent pings.
	if ctx.has("head_field"):
		var hf: Vector3 = ctx.head_field
		var hp := XrTabletopMath.field_to_minimap_px(hf, map_rect, map_w, map_h)
		canvas.draw_arc(hp, 7.0, 0.0, TAU, 20, CYAN, 2.0)
		canvas.draw_line(hp + Vector2(-11, 0), hp + Vector2(11, 0), CYAN, 1.5)
		canvas.draw_line(hp + Vector2(0, -11), hp + Vector2(0, 11), CYAN, 1.5)
	for ping in ctx.get("pings", []):
		var pd: Dictionary = ping
		var pp := XrTabletopMath.field_to_minimap_px(pd.field, map_rect, map_w, map_h)
		var age := float(pd.get("age", 0.0))
		var k := clampf(age / 1.5, 0.0, 1.0)
		var pc: Color = pd.get("color", AMBER)
		pc.a = 1.0 - k
		canvas.draw_arc(pp, 6.0 + k * 20.0, 0.0, TAU, 24, pc, 2.0)
	# Hover and pointer cursor.
	var cursor: Variant = ctx.get("cursor")
	if cursor is Vector2 and map_rect.has_point(cursor):
		canvas.draw_arc(cursor, 9.0, 0.0, TAU, 20, AMBER, 2.0)
	var hover_zone := str(ctx.get("hover_zone", ""))
	if hover_zone == "minimap":
		var hc: Variant = ctx.get("hover_px")
		if hc is Vector2:
			canvas.draw_arc(hc, 8.0, 0.0, TAU, 20, AMBER, 2.0)
	canvas.draw_rect(map_rect, LINE, false, 2.0)
	_text(canvas, Vector2(map_rect.position.x + 6, map_rect.position.y + 22), "TAP THE MAP TO JUMP", 16, Color(0.75, 0.85, 0.95, 0.75), map_rect.size.x - 12)

	_button(canvas, XrTabletopMath.CONSOLE_BTN_MINUS, "− Scale", hover_zone == "minus")
	_button(canvas, XrTabletopMath.CONSOLE_BTN_PLUS, "+ Scale", hover_zone == "plus")
	_button(canvas, XrTabletopMath.CONSOLE_BTN_TABLE, "Table", hover_zone == "table", CYAN)

	var read_rect := XrTabletopMath.CONSOLE_NOTES_READ
	canvas.draw_rect(read_rect, PANEL, true)
	canvas.draw_rect(read_rect, LINE, false, 1.5)
	_text(canvas, read_rect.position + Vector2(10, 26), "COACH NOTES · READ", 19, CYAN, read_rect.size.x - 20)
	var lines: Array = ctx.get("notes_lines", [])
	var y := read_rect.position.y + 54.0
	if lines.is_empty():
		_text(canvas, Vector2(read_rect.position.x + 10, y), "No notes yet — tap a chip to send one.", 19, DIM, read_rect.size.x - 20)
	else:
		for line in lines:
			if y > read_rect.end.y - 8.0:
				break
			_text(canvas, Vector2(read_rect.position.x + 10, y), str(line), 19, INK, read_rect.size.x - 20)
			y += 28.0

	for i in XrTabletopMath.CONSOLE_NOTE_CHIPS.size():
		var r: Rect2 = XrTabletopMath.CONSOLE_NOTE_CHIPS[i]
		var hovered := hover_zone == ("chip:%d" % i)
		_button(canvas, r, "Send: " + XrTabletopMath.NOTE_CHIP_TEXTS[i], hovered, GREEN, 21)
	var cur: Variant = ctx.get("cursor")
	if cur is Vector2:
		canvas.draw_circle(cur, 4.0, AMBER)
		canvas.draw_arc(cur, 8.0, 0.0, TAU, 16, Color(1, 1, 1, 0.8), 1.5)


## Left below-eye board: what is happening in the match.
static func paint_status(canvas: Control, size: Vector2, ctx: Dictionary) -> void:
	var w := size.x
	var h := size.y
	canvas.draw_rect(Rect2(0, 0, w, h), BG, true)
	canvas.draw_rect(Rect2(0, 0, w, h), Color(CYAN.r, CYAN.g, CYAN.b, 0.55), false, 2.0)
	_text(canvas, Vector2(16, 36), "FIELD REPORT", 26, CYAN, w - 32)
	var lines: Array = ctx.get("status_lines", [])
	var y := 72.0
	for line in lines:
		if y > h - 96.0:
			break
		_text(canvas, Vector2(16, y), str(line), 20, INK, w - 32)
		y += 27.0
	canvas.draw_line(Vector2(16, h - 84.0), Vector2(w - 16, h - 84.0), LINE, 1.5)
	_text(canvas, Vector2(16, h - 60.0), "RECENT EVENTS", 18, AMBER, w - 32)
	y = h - 34.0
	var notes: Array = ctx.get("match_notes", [])
	if notes.is_empty():
		_text(canvas, Vector2(16, y), "—", 19, DIM)
	else:
		_text(canvas, Vector2(16, y), str(notes[0]), 18, DIM, w - 32)


## Right below-eye board: the coach notes log and quick hints.
static func paint_coach(canvas: Control, size: Vector2, ctx: Dictionary) -> void:
	var w := size.x
	var h := size.y
	canvas.draw_rect(Rect2(0, 0, w, h), BG, true)
	canvas.draw_rect(Rect2(0, 0, w, h), Color(GREEN.r, GREEN.g, GREEN.b, 0.55), false, 2.0)
	_text(canvas, Vector2(16, 36), "COACH NOTES", 26, GREEN, w - 32)
	var lines: Array = ctx.get("coach_lines", [])
	var y := 72.0
	if lines.is_empty():
		_text(canvas, Vector2(16, y), "None sent yet.", 20, DIM, w - 32)
	else:
		for line in lines:
			if y > h - 74.0:
				break
			_text(canvas, Vector2(16, y), str(line), 19, INK, w - 32)
			y += 29.0
	canvas.draw_line(Vector2(16, h - 64.0), Vector2(w - 16, h - 64.0), LINE, 1.5)
	var status := str(ctx.get("send_status", ""))
	if status == "":
		status = "Point at the waist console (right stick click)."
	_text(canvas, Vector2(16, h - 38.0), status, 17, DIM, w - 32)
	_text(canvas, Vector2(16, h - 14.0), "Left stick click: boards to me", 16, Color(DIM.r, DIM.g, DIM.b, 0.75), w - 32)
