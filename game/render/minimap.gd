class_name Minimap
extends Control
## Top-down map: terrain, fog, entity blips, camera frustum, alert pings.
## Left click/drag: move camera. Right click: emits right_clicked(tile).

const Reports := preload("res://render/report_marks.gd")

signal jump(tile: Vector2)
signal right_clicked(tile: Vector2)

const Places := preload("res://sim/places.gd")

var world: WorldView
var map_w := 64
var map_h := 64
var _terrain: ImageTexture
var _fog: ImageTexture
var _dragging := false
var _touch_index := -1
var _pings: Array = []   # [{pos, color, t}]
var _fog_ver := -1

func setup(p_world: WorldView) -> void:
	world = p_world
	map_w = world.W
	map_h = world.H
	mouse_filter = Control.MOUSE_FILTER_STOP
	clip_contents = true
	if Foundry.on():
		_terrain = ImageTexture.create_from_image(_engraved())
		texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		return
	var img := Image.create(map_w, map_h, false, Image.FORMAT_RGBA8)
	for y in map_h:
		for x in map_w:
			var c := world._tile(x, y)
			var col := Color(0.3, 0.32, 0.44)          # street
			if c == "#":
				col = Color(0.05, 0.05, 0.09)         # city block
				# lit edge on blocks next to streets
				for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
					if world._tile(x + d.x, y + d.y) != "#" and x + d.x >= 0 and y + d.y >= 0 and x + d.x < map_w and y + d.y < map_h:
						col = Color(0.4, 0.26, 0.5)
			elif c == "~":
				col = Color(0.45, 0.32, 0.12)
			elif c == "=":
				col = Color(0.03, 0.3, 0.38)
			img.set_pixel(x, y, col)
	_terrain = ImageTexture.create_from_image(img)
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST

const FINE := 4                 # new look: dots to a tile
## New look: the city engraved in dark iron. Houses are cut in deep, their upper left edges catch brass light; water is a still
## dark green. Quiet, so that whoever moves on it stands out.
func _engraved() -> Image:
	var w := map_w * FINE
	var h := map_h * FINE
	var what := PackedByteArray()                 # per tile: 0 street, 1 house, 2 water
	what.resize(map_w * map_h)
	for y in map_h:
		for x in map_w:
			var c := world._tile(x, y)
			what[y * map_w + x] = 1 if c == "#" else (2 if c == "=" else 0)
	var out := PackedByteArray()
	out.resize(w * h * 3)
	var base: Array[Color] = [Color(0.150, 0.165, 0.195), Color(0.045, 0.050, 0.062), Color(0.040, 0.135, 0.150)]
	var i := 0
	for y in h:
		var ty := y / FINE
		for x in w:
			var tx := x / FINE
			var k := what[ty * map_w + tx]
			var c := base[k]
			var fx := x % FINE
			var fy := y % FINE
			if k > 0:
				var up := fy == 0 and ty > 0 and what[(ty - 1) * map_w + tx] != k
				var left := fx == 0 and tx > 0 and what[ty * map_w + tx - 1] != k
				var down := fy == FINE - 1 and ty < map_h - 1 and what[(ty + 1) * map_w + tx] != k
				var right := fx == FINE - 1 and tx < map_w - 1 and what[ty * map_w + tx + 1] != k
				if up or left:
					c = Color(0.50, 0.38, 0.22) if k == 1 else Color(0.14, 0.36, 0.38)
				elif down or right:
					c = Color(0.015, 0.017, 0.022) if k == 1 else Color(0.09, 0.24, 0.26)
			var n := 1.0 + 0.10 * (float((x * 7919 + y * 104729) & 63) / 63.0 - 0.5)      # the grain of the metal
			out[i] = int(clampf(c.r * n, 0.0, 1.0) * 255.0)
			out[i + 1] = int(clampf(c.g * n, 0.0, 1.0) * 255.0)
			out[i + 2] = int(clampf(c.b * n, 0.0, 1.0) * 255.0)
			i += 3
	return Image.create_from_data(w, h, false, Image.FORMAT_RGB8, out)

const REDRAW := 0.08            # seconds: with four armies a drawing costs as much as a third of a frame, and its dots move a pixel
var _wait := 0.0

func ping(tile: Vector2, color: Color) -> void:
	_pings.append({"pos": tile, "color": color, "t": 0.0})

func _process(delta: float) -> void:
	for p in _pings:
		p.t += delta
	_pings = _pings.filter(func(p): return p.t < 2.5)
	_wait -= delta
	if _wait <= 0.0 or _dragging:
		_wait = REDRAW
		queue_redraw()

func _scale() -> Vector2:
	return size / Vector2(map_w, map_h)

func _to_mini(t: Vector2) -> Vector2:
	return t * _scale()

func _draw() -> void:
	if world == null:
		return
	var pt := Perf.t0()
	_draw_inner()
	Perf.add("minimap", pt)

func _draw_inner() -> void:
	var r := Rect2(Vector2.ZERO, size)
	draw_rect(r, Color(0, 0, 0, 0.9))
	draw_texture_rect(_terrain, r, false)
	if world.fog_enabled and world.fog_image():
		if _fog == null:
			_fog = ImageTexture.create_from_image(_fog_overlay(world.fog_image()))
			_fog_ver = world.fog_version
		elif _fog_ver != world.fog_version:
			_fog_ver = world.fog_version
			_fog.update(_fog_overlay(world.fog_image()))
		draw_texture_rect(_fog, r, false)
	for report in world.reports:
		Reports.mini(self, _to_mini(Vector2(report.x, report.y)), world._now - int(report.last_seen_tick))
	var s := _scale()
	for m in Places.of(world.map).landmarks:      # everybody knows where they stand
		draw_rect(Rect2(_to_mini(Vector2(m.x, m.y)), Vector2(m.w, m.h) * s), Art.BRASS)
	for id in world.visuals:
		var v: EntityVisual = world.visuals[id]
		var p := _to_mini(Vector2(v.position.x, v.position.z))
		var col := Art.team_color(v.owner_id)
		if v.type == "wreck":
			draw_rect(Rect2(p - Vector2(1, 1), Vector2(2, 2)), Color(0.75, 0.45, 0.25, 0.8))
		elif v.kind == "resource":
			draw_rect(Rect2(p - s * 0.6, s * 1.2), Art.AMBER * 0.9)
		elif v.kind == "mast":
			_draw_mast(v, p, s)
		elif v.kind == "building":
			var half := s * v.footprint * 0.5
			if v.type in GameData.Decoys.TYPES:
				for side in [-1,1]:
					var slash := Vector2(3.5, side * 3.5)
					draw_line(p - slash, p + slash, Color.BLACK, 3.5, true)
					draw_line(p - slash, p + slash, Art.AMBER, 1.6, true)
				continue
			if v.last_known and world.reports_on:
				draw_rect(Rect2(p - half, half * 2.0), Color.BLACK, false, 3.0)
				draw_rect(Rect2(p - half, half * 2.0), Reports.INK, false, 1.25)
				continue
			draw_rect(Rect2(p - half, half * 2.0), col.darkened(0.5) if v.last_known else col)
			draw_rect(Rect2(p - half, half * 2.0), Color(1, 1, 1, 0.5), false, 1.0)
			if v.type == "depot":
				# v2 depot: amber dot = brass drop-off (expansion)
				draw_circle(p, maxf(1.5, s.x * 0.6), Art.AMBER)
		elif v.type == "worker":
			# workers: small faded squares, so army movements stand out from the mining shuffle
			var c2 := col.lightened(0.5) if v.selected else col
			c2.a = 1.0 if v.selected else 0.6
			draw_rect(Rect2(p - Vector2(1.5, 1.5), Vector2(3, 3)), c2)
		else:
			var rad := maxf(2.0, s.x * (1.0 if v.type == "tank" else 0.7))
			_dot(p, rad + 0.8, v.ring_corners, Color(0, 0, 0, 0.7))
			_dot(p, rad, v.ring_corners, col.lightened(0.5) if v.selected else col)
	if world.cam:
		var q := world.cam.view_quad()
		var pts := PackedVector2Array()
		for t in q:
			pts.append(_to_mini(t).clamp(Vector2.ZERO, size))
		pts.append(pts[0])
		draw_polyline(pts, Color(1, 1, 1, 0.85), 1.2)
	for p in _pings:
		var k: float = fmod(p.t, 0.8) / 0.8
		var c: Color = p.color
		c.a = 1.0 - k
		draw_arc(_to_mini(p.pos), 4.0 + k * 18.0, 0, TAU, 24, c, 2.0)
	if not Foundry.on():                          # there the panel's frame is enough
		draw_rect(r, Art.BRASS_DARK, false, 2.0)

## Resting on the map with the mouse says what the place is called (maps made from a seed).
func _get_tooltip(at: Vector2) -> String:
	var t := at / _scale()
	return Places.name_at(world.map, t.x, t.y) if world != null and world.map.has("gen") else ""

## An army unit's dot, in the shape of its team (WorldView.team_shape).
func _dot(p: Vector2, r: float, corners: int, c: Color) -> void:
	if corners == 0:
		draw_circle(p, r, c)
	else:
		draw_colored_polygon(SeatBoard.polygon(p, r * 1.4, corners), c)

## v2 Neon Mast: a diamond in its owner's colour (pale violet when neutral) with a dark
## outline, plus the capture progress as an arc in the capturer's colour.
func _draw_mast(v: EntityVisual, p: Vector2, s: Vector2) -> void:
	var r := maxf(4.0, s.x * 1.8)
	var pts := PackedVector2Array([p + Vector2(0, -r), p + Vector2(r, 0), p + Vector2(0, r), p + Vector2(-r, 0)])
	var out := PackedVector2Array([p + Vector2(0, -r - 1.5), p + Vector2(r + 1.5, 0), p + Vector2(0, r + 1.5), p + Vector2(-r - 1.5, 0)])
	draw_colored_polygon(out, Color(0, 0, 0, 0.8))
	draw_colored_polygon(pts, v.mast_color())
	pts.append(pts[0])
	draw_polyline(pts, Color(1, 1, 1, 0.75), 1.0)
	var prog := v.mast_progress()
	if prog > 0.0 and prog < 1.0:
		var cap := v.mast_capturer()
		var cc := Art.team_color(cap) if cap >= 0 else Color(1, 1, 1)
		draw_arc(p, r + 3.0, -PI / 2.0, -PI / 2.0 + TAU * prog, 20, cc, 2.0)

func _fog_overlay(src: Image) -> Image:
	var img := Image.create(map_w, map_h, false, Image.FORMAT_RGBA8)
	for y in map_h:
		for x in map_w:
			# visible: clear · explored (remembered): light veil · never seen: dark, with a
			# bright rim where explored ground meets the unknown so the explored area reads at a glance
			var v := src.get_pixel(x, y).r
			if v > 0.9:
				img.set_pixel(x, y, Color(0, 0, 0, 0))
			elif v > 0.3:
				img.set_pixel(x, y, Color(0.02, 0.05, 0.1, 0.3))
			else:
				var edge := false
				for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
					var nx: int = x + d.x
					var ny: int = y + d.y
					if nx >= 0 and ny >= 0 and nx < map_w and ny < map_h and src.get_pixel(nx, ny).r > 0.3:
						edge = true
						break
				img.set_pixel(x, y, Color(0.35, 0.75, 1.0, 0.55) if edge else Color(0.0, 0.0, 0.02, 0.82))
	return img

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		var t := mb.position / _scale()
		if mb.button_index == MOUSE_BUTTON_LEFT:
			_dragging = mb.pressed
			if mb.pressed:
				jump.emit(t)
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			right_clicked.emit(t)
			accept_event()
	elif event is InputEventMouseMotion and _dragging:
		jump.emit((event as InputEventMouseMotion).position / _scale())
		accept_event()
	elif event is InputEventScreenTouch:
		var touch := event as InputEventScreenTouch
		if touch.pressed and _touch_index < 0:
			_touch_index = touch.index
			jump.emit(touch.position / _scale())
			accept_event()
		elif not touch.pressed and touch.index == _touch_index:
			_touch_index = -1
			accept_event()
	elif event is InputEventScreenDrag:
		var drag := event as InputEventScreenDrag
		if drag.index == _touch_index:
			jump.emit(drag.position / _scale())
			accept_event()
