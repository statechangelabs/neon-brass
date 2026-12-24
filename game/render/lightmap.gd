class_name LightMap
extends RefCounted
## CPU-baked light + occlusion texture for the street (#49), after the idea of Hollowcore's
## world lightmap (MIT, Kevin Ngo; no code copied): PX texels per tile, RGB = coloured light
## arriving at the ground (HDR, half float), A = openness (1 = open street, lower next to
## walls and building footprints). Sampled by the ground, city and mist shaders, so light
## pools, contact darkening and tinted mist cost one texture read each and no real lights.
## 4 texels per tile so a pool keeps a crisp rim.
##
## Static part (neon signs, street lamps, vents, city blocks) is baked once at match start;
## buildings and brass nodes are stamped on top whenever that set changes (compose()).

const PX := 4

var W := 64
var H := 64
var texture: ImageTexture
var _blocked := PackedByteArray()     # W*H, 1 = city block
var _lights: Array = []               # [Vector2 tile pos, Color, radius, energy]
var _static := PackedFloat32Array()   # baked RGBA per texel (rgb light, a openness)
const OPX := 2                        # openness is baked at this many texels per tile, then upsampled
var _img: Image
## Baked moon shadows: ground offset toward the light per unit of height, and the roof
## height of each blocked tile (W*H). Zero offset = no baked shadows.
var sun_offset := Vector2.ZERO
var heights := PackedFloat32Array()
const SHADOW_FLOOR := 0.5     # openness inside a baked moon shadow

func setup(w: int, h: int, blocked: PackedByteArray) -> void:
	W = w
	H = h
	_blocked = blocked
	GPX = 8 if maxi(w, h) <= 84 else (6 if maxi(w, h) <= 136 else 5)

func add_light(pos: Vector2, color: Color, radius: float, energy: float) -> void:
	_lights.append([pos, color, radius, energy])

## The lamps themselves (new look), as the wet street shows them: each lamp, sign or window is drawn
## out from its foot toward the viewer into one soft streak (render/foundry/street.gdshader).
var GPX := 8                          # places per tile; fewer on large maps, see setup()
const STREAK := 3.9                   # how far a streak runs, in tiles; longer ones turn the street to gold
var glints: ImageTexture
var _cores: Array = []                # [Vector2 tile pos, Color, radius, energy]
var _glint_static := PackedFloat32Array()

func add_core(pos: Vector2, color: Color, radius: float, energy: float) -> void:
	_cores.append([pos, color, radius, energy])

## Draws one streak into `data`, which holds the whole map or only `area` of it.
func _streak(data: PackedFloat32Array, l: Array, area := Rect2i()) -> void:
	if not area.has_area():
		area = Rect2i(0, 0, W * GPX, H * GPX)
	var p: Vector2 = l[0] * GPX
	var c: Color = l[1] * float(l[3])
	var r: float = l[2] * GPX
	for y in range(maxi(area.position.y, int(p.y - r * 1.5)), mini(area.end.y, int(p.y + STREAK * GPX))):
		var d := (y + 0.5 - p.y) / (STREAK * GPX)          # 0 at the foot, 1 at the end
		var along := exp(-d * 2.9) * (1.0 - d) if d > 0.0 else exp(-pow((y + 0.5 - p.y) / r, 2.0) * 1.6)
		var wide := r * (1.0 + maxf(d, 0.0) * 1.1)
		for x in range(maxi(area.position.x, int(p.x - wide * 2.2)), mini(area.end.x, int(p.x + wide * 2.2) + 1)):
			var e := (x + 0.5 - p.x) / wide
			var k := exp(-e * e * 1.6) * along
			var i := ((y - area.position.y) * area.size.x + x - area.position.x) * 4
			data[i] += c.r * k
			data[i + 1] += c.g * k
			data[i + 2] += c.b * k

var _glint_img: Image
var _glint_now := {}                  # the moving lamps drawn at present, as text -> their area

func _streak_area(l: Array) -> Rect2i:
	var p: Vector2 = l[0] * GPX
	var r: float = l[2] * GPX
	var wide := r * 2.1 * 2.2
	var from := Vector2i(int(p.x - wide), int(p.y - r * 1.5))
	return Rect2i(from, Vector2i(int(p.x + wide) + 2, int(p.y + STREAK * GPX) + 1) - from).intersection(Rect2i(0, 0, W * GPX, H * GPX))

func compose_glints(moving: Array) -> void:
	if _glint_img == null:
		_glint_static.resize(W * H * GPX * GPX * 4)
		for l in _cores:
			_streak(_glint_static, l)
		_glint_img = Image.create_from_data(W * GPX, H * GPX, false, Image.FORMAT_RGBAF, _glint_static.to_byte_array())
		_glint_img.convert(Image.FORMAT_RGBAH)
	# only the places where a lamp came, went or changed are drawn again
	var next := {}
	for l in moving:
		next[str(l)] = _streak_area(l)
	var dirty: Array = []
	for k in next:
		if not _glint_now.has(k):
			dirty.append(next[k])
	for k in _glint_now:
		if not next.has(k):
			dirty.append(_glint_now[k])
	_glint_now = next
	var areas: Array = []
	for d: Rect2i in dirty:                # neighbors are drawn as one
		var joined := false
		for i in areas.size():
			if (areas[i] as Rect2i).grow(2).intersects(d):
				areas[i] = (areas[i] as Rect2i).merge(d)
				joined = true
				break
		if not joined and d.has_area():
			areas.append(d)
	for area: Rect2i in areas:
		_draw_area(area, moving)
	if glints == null:
		glints = ImageTexture.create_from_image(_glint_img)
	elif not areas.is_empty():
		glints.update(_glint_img)

func _draw_area(area: Rect2i, moving: Array) -> void:
	var tw := W * GPX
	var data := PackedFloat32Array()
	for y in area.size.y:
		var from := ((area.position.y + y) * tw + area.position.x) * 4
		data.append_array(_glint_static.slice(from, from + area.size.x * 4))
	for l in moving:
		if _streak_area(l).intersects(area):
			_streak(data, l, area)
	var img := Image.create_from_data(area.size.x, area.size.y, false, Image.FORMAT_RGBAF, data.to_byte_array())
	img.convert(Image.FORMAT_RGBAH)
	_glint_img.blit_rect(img, Rect2i(Vector2i.ZERO, area.size), area.position)

func _is_blocked(x: float, y: float) -> bool:
	var ix := int(x)
	var iy := int(y)
	if ix < 0 or iy < 0 or ix >= W or iy >= H:
		return false
	return _blocked[iy * W + ix] != 0

## Smooth falloff that reaches 0 at the radius (no hard pool edge).
static func _falloff(d: float, r: float) -> float:
	# a bright core, a quick fall and a defined rim: pools read as pools, not as haze
	var t := clampf(1.0 - d / r, 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t) * (0.12 + 0.88 * t * t)

func _stamp(rgba: PackedFloat32Array, pos: Vector2, c: Color, radius: float, energy: float, shadows: bool, only := Rect2i()) -> void:
	var tw := W * PX
	var th := H * PX
	var x0 := maxi(0, int((pos.x - radius) * PX))
	var x1 := mini(tw - 1, int((pos.x + radius) * PX))
	var y0 := maxi(0, int((pos.y - radius) * PX))
	var y1 := mini(th - 1, int((pos.y + radius) * PX))
	if only.has_area():
		x0 = maxi(x0, only.position.x)
		y0 = maxi(y0, only.position.y)
		x1 = mini(x1, only.end.x - 1)
		y1 = mini(y1, only.end.y - 1)
	for py in range(y0, y1 + 1):
		for px in range(x0, x1 + 1):
			var t := Vector2((px + 0.5) / PX, (py + 0.5) / PX)
			var d := t.distance_to(pos)
			if d >= radius:
				continue
			var k := _falloff(d, radius) * energy
			if shadows and d > 0.6:
				# walk from the light to the texel; a city block in between shadows it
				var steps := int(ceil(d * 2.0))
				for s in range(1, steps):
					var q := pos.lerp(t, float(s) / steps)
					if _is_blocked(q.x, q.y):
						k *= 0.12
						break
			var i := (py * tw + px) * 4
			rgba[i] += c.r * k
			rgba[i + 1] += c.g * k
			rgba[i + 2] += c.b * k

## Bake the static layer. Call once after add_light() for every fixed source.
func bake() -> void:
	var tw := W * PX
	var th := H * PX
	# openness at OPX texels per tile: blurred city-block mask (about one tile wide, read as
	# contact darkening) and the blocks' moon shadows; upsampled to the light resolution
	var ow := W * OPX
	var oh := H * OPX
	var m := PackedFloat32Array()
	m.resize(ow * oh)
	for py in oh:
		for px in ow:
			m[py * ow + px] = 1.0 if _blocked[(py / OPX) * W + px / OPX] != 0 else 0.0
	for pass_i in 2:
		var o := PackedFloat32Array()
		o.resize(ow * oh)
		for py in oh:
			for px in ow:
				var acc := 0.0
				for k in range(-OPX, OPX + 1):
					if pass_i == 0:
						acc += m[py * ow + clampi(px + k, 0, ow - 1)]
					else:
						acc += m[clampi(py + k, 0, oh - 1) * ow + px]
				o[py * ow + px] = acc / (2 * OPX + 1)
		m = o
	var shadows := sun_offset != Vector2.ZERO and heights.size() == W * H
	var per_tile := maxf(sun_offset.length(), 0.001)   # ground distance per unit of height
	var dir := sun_offset / per_tile
	for py in oh:
		for px in ow:
			var i := py * ow + px
			var open := 1.0 - clampf(m[i] * 1.7, 0.0, 1.0)
			var t := Vector2((px + 0.5) / OPX, (py + 0.5) / OPX)
			if shadows and not _is_blocked(t.x, t.y):
				# walk toward the light; a block tall enough at that distance shadows the texel
				var sh := 0.0
				var d := 0.25
				while d < 6.0:
					var q := t + dir * d
					var ix := int(q.x)
					var iy := int(q.y)
					if q.x >= 0.0 and q.y >= 0.0 and ix < W and iy < H and _blocked[iy * W + ix] != 0:
						sh = maxf(sh, clampf((heights[iy * W + ix] * per_tile - d) / 0.6, 0.0, 1.0))
						if sh >= 1.0:
							break
					d += 0.25
				open = minf(open, lerpf(1.0, SHADOW_FLOOR, sh))
			m[i] = open
	var oimg := Image.create_from_data(ow, oh, false, Image.FORMAT_RF, m.to_byte_array())
	oimg.resize(tw, th, Image.INTERPOLATE_BILINEAR)
	var up := oimg.get_data().to_float32_array()
	_static = PackedFloat32Array()
	_static.resize(tw * th * 4)
	for i in tw * th:
		_static[i * 4 + 3] = up[i]
	for l in _lights:
		_stamp(_static, l[0], l[1], l[2], l[3], true)
	_img = null
	compose([], [])

## Static layer + dynamic stamps. `rects`: [Rect2 footprint (tiles), Color, energy, height] per
## building (darkens its base, pools its team colour); `points`: [Vector2, Color, radius,
## energy] for small sources (brass nodes). Only the places where something came, went or changed are
## drawn again: a new house costs its own surroundings and not the whole map.
var _now := {}                       # what is stamped at present, as text -> its area in texels

func compose(rects: Array, points: Array) -> void:
	var tw := W * PX
	var th := H * PX
	var all := Rect2i(0, 0, tw, th)
	var next := {}
	for p in points:
		var r: float = p[2]
		next["p" + str(p)] = _texels(Rect2(p[0] - Vector2(r, r), Vector2(r, r) * 2.0)).intersection(all)
	for r in rects:
		next["r" + str(r)] = _texels(_reach_of(r)).intersection(all)
	if _img == null:
		_data = _static.duplicate()
		for p in points:
			_stamp(_data, p[0], p[1], p[2], p[3], false)
		for r in rects:
			_stamp_rect(_data, r, all)
		_img = Image.create_from_data(tw, th, false, Image.FORMAT_RGBAF, _data.to_byte_array())
		_img.convert(Image.FORMAT_RGBAH)
		texture = ImageTexture.create_from_image(_img)
		_now = next
		return
	var areas: Array = []
	for k in next:
		if not _now.has(k):
			_join(areas, next[k])
	for k in _now:
		if not next.has(k):
			_join(areas, _now[k])
	_now = next
	for area: Rect2i in areas:
		if not area.has_area():
			continue
		for y in range(area.position.y, area.end.y):      # back to what never changes, then everything that reaches in here
			var from := (y * tw + area.position.x) * 4
			for i in range(from, from + area.size.x * 4):
				_data[i] = _static[i]
		for p in points:
			var r: float = p[2]
			if _texels(Rect2(p[0] - Vector2(r, r), Vector2(r, r) * 2.0)).intersects(area):
				_stamp(_data, p[0], p[1], p[2], p[3], false, area)
		for r in rects:
			if _texels(_reach_of(r)).intersects(area):
				_stamp_rect(_data, r, area)
		var part := PackedFloat32Array()
		for y in range(area.position.y, area.end.y):
			part.append_array(_data.slice((y * tw + area.position.x) * 4, (y * tw + area.end.x) * 4))
		var img := Image.create_from_data(area.size.x, area.size.y, false, Image.FORMAT_RGBAF, part.to_byte_array())
		img.convert(Image.FORMAT_RGBAH)
		_img.blit_rect(img, Rect2i(Vector2i.ZERO, area.size), area.position)
	if not areas.is_empty():
		texture.update(_img)

var _data := PackedFloat32Array()    # static layer and stamps, as they are now
const REACH := 1.7                   # how far a building's own light runs over the street

static func _texels(r: Rect2) -> Rect2i:
	var from := Vector2i((r.position * PX).floor())
	return Rect2i(from, Vector2i((r.end * PX).ceil()) + Vector2i.ONE - from)

func _reach_of(r: Array) -> Rect2:
	var rect: Rect2 = r[0]
	var cast := sun_offset * (float(r[3]) if r.size() > 3 else 0.0)      # roof corner -> shadow tip
	return rect.grow(REACH).merge(Rect2(rect.position - cast, rect.size).grow(0.5))

static func _join(areas: Array, area: Rect2i) -> void:
	for i in areas.size():
		if (areas[i] as Rect2i).grow(2).intersects(area):
			areas[i] = (areas[i] as Rect2i).merge(area)
			return
	areas.append(area)

func _stamp_rect(data: PackedFloat32Array, r: Array, area: Rect2i) -> void:
	var tw := W * PX
	var rect: Rect2 = r[0]
	var c: Color = r[1]
	var e: float = r[2]
	var cast := sun_offset * (float(r[3]) if r.size() > 3 else 0.0)
	var cast_len := cast.length()
	var steps := int(ceil(cast_len * 3.0))
	var g := _texels(_reach_of(r)).intersection(area)
	for py in range(g.position.y, g.end.y):
		for px in range(g.position.x, g.end.x):
			var t := Vector2((px + 0.5) / PX, (py + 0.5) / PX)
			var dx := maxf(maxf(rect.position.x - t.x, t.x - rect.end.x), 0.0)
			var dy := maxf(maxf(rect.position.y - t.y, t.y - rect.end.y), 0.0)
			var d := sqrt(dx * dx + dy * dy)
			var i := (py * tw + px) * 4
			if cast_len > 0.01 and d > 0.0:
				# inside the footprint swept away from the light?
				for k in range(1, steps + 1):
					var f := float(k) / steps
					if rect.has_point(t + cast * f):
						var sh := clampf((1.0 - f) * cast_len / 0.6 + 0.4, 0.0, 1.0)
						data[i + 3] = minf(data[i + 3], lerpf(1.0, SHADOW_FLOOR, sh))
						break
			if d >= REACH:
				continue
			data[i + 3] = minf(data[i + 3], clampf(0.25 + d / 0.9, 0.0, 1.0))
			var k := _falloff(d, REACH) * e
			data[i] += c.r * k
			data[i + 1] += c.g * k
			data[i + 2] += c.b * k
