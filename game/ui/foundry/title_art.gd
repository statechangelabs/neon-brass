class_name TitleArt
extends Control
## The painted pages of the new look (docs/new-look.md, "Pages"): the start page, where a burning warship sinks behind the roofs of
## the city, and the last page of a match. The pictures are cut by art/page.py; every word on a page is text.

const DIR := "res://assets/ui/foundry/"
const FALL := 74.0             # seconds until a ship has sunk behind the roofs
const FROM := Vector2(0.93, 0.13)
const TO := Vector2(0.545, 0.475)
const ROAD := {"title_street": Vector4(0.575, 0.640, 0.385, 0.652)}   # see page.gdshader

var rain := true:
	set(v):
		rain = v
		if _rain:
			_rain.visible = v
var dim := 1.0                 # goes to a darker page, softly
var _page := ""
var _sky: TextureRect
var _town: TextureRect
var _rain: ColorRect
var _ship: TextureRect
var _smoke: CPUParticles2D
var _sparks: CPUParticles2D
var _dim_now := 1.0
var _t := 0.0
var _fall := 0.22              # the first ship is already on its way down
var _strike := 0.0
var _next := 5.0
var _strike_x := 0.6
var _fire := 0.0
var _rng := RandomNumberGenerator.new()

static func make(page: String, with_ship: bool) -> TitleArt:
	var a := TitleArt.new()
	a._page = page
	a.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	a.mouse_filter = Control.MOUSE_FILTER_IGNORE
	a.clip_contents = true
	a._sky = a._layer(false)
	if with_ship:
		a._make_ship()
		a._town = a._layer(true)
	a._rain = ColorRect.new()
	a._rain.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var m := ShaderMaterial.new()
	m.shader = preload("res://ui/foundry/downpour.gdshader")
	a._rain.material = m
	a.add_child(a._rain)
	a._rng.seed = 11
	a.resized.connect(a._fit)
	return a

static func there() -> bool:
	return Look.on("foundry") and ResourceLoader.exists(DIR + "title_street.webp")

func _layer(town: bool) -> TextureRect:
	var r := TextureRect.new()
	r.texture = load(DIR + _page + ".webp")
	r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	r.stretch_mode = TextureRect.STRETCH_SCALE
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var m := ShaderMaterial.new()
	m.shader = preload("res://ui/foundry/page.gdshader")
	m.set_shader_parameter("sky_tex", load(DIR + _page + "_sky.webp"))
	m.set_shader_parameter("town_only", 1.0 if town else 0.0)
	m.set_shader_parameter("road", ROAD.get(_page, Vector4(0, 1, 0, 1)))
	r.material = m
	add_child(r)
	return r

func _make_ship() -> void:
	var fade := Gradient.new()
	fade.offsets = PackedFloat32Array([0.0, 0.12, 0.5, 1.0])
	fade.colors = PackedColorArray([Color(0.55, 0.22, 0.06, 0.0), Color(0.16, 0.085, 0.05, 0.62), Color(0.022, 0.026, 0.032, 0.55), Color(0.035, 0.05, 0.065, 0.0)])
	_smoke = _cloud(190, 14.0, Mats.soft_dot_texture(), fade)
	_smoke.initial_velocity_min = 16.0
	_smoke.initial_velocity_max = 30.0
	_smoke.scale_amount_min = 0.9
	_smoke.scale_amount_max = 1.7
	var grow := Curve.new()
	grow.add_point(Vector2(0, 0.22))
	grow.add_point(Vector2(1, 1.0))
	grow.max_value = 1.0
	_smoke.scale_amount_curve = grow
	_ship = TextureRect.new()
	_ship.texture = load(DIR + "title_airship.webp")
	_ship.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_ship.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS      # it grows small on its way
	_ship.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var m := ShaderMaterial.new()
	m.shader = preload("res://ui/foundry/ship.gdshader")
	_ship.material = m
	add_child(_ship)
	var ember := Gradient.new()
	ember.offsets = PackedFloat32Array([0.0, 0.5, 1.0])
	ember.colors = PackedColorArray([Color(1.0, 0.75, 0.35, 0.9), Color(1.0, 0.35, 0.08, 0.7), Color(0.5, 0.1, 0.02, 0.0)])
	_sparks = _cloud(34, 3.4, Mats.soft_dot_texture(), ember)
	_sparks.initial_velocity_min = 14.0
	_sparks.initial_velocity_max = 44.0
	_sparks.gravity = Vector2(6, 16)
	_sparks.scale_amount_min = 0.025
	_sparks.scale_amount_max = 0.06

func _cloud(n: int, life: float, tex: Texture2D, ramp: Gradient) -> CPUParticles2D:
	var p := CPUParticles2D.new()
	p.amount = n
	p.lifetime = life
	p.preprocess = life
	p.local_coords = false
	p.texture = tex
	p.color_ramp = ramp
	p.emission_shape = CPUParticles2D.EMISSION_SHAPE_RECTANGLE
	p.direction = Vector2(1.0, -0.85)
	p.spread = 16.0
	p.gravity = Vector2(1.2, -0.8)
	add_child(p)
	return p

## The picture covers the page, whatever its shape; a wide page loses sky and street in equal parts.
func _fit() -> void:
	var pic: Vector2 = _sky.texture.get_size()
	var k := maxf(size.x / pic.x, size.y / pic.y) * 1.03          # a little room, for the slow drift
	var seen := size / (pic * k)
	for r: TextureRect in [_sky, _town]:
		if r:
			r.position = Vector2.ZERO
			r.size = size
	_rain.position = Vector2.ZERO
	_rain.size = size
	(_rain.material as ShaderMaterial).set_shader_parameter("wide", size.x / maxf(size.y, 1.0))
	_seen = seen

var _seen := Vector2.ONE

func _process(delta: float) -> void:
	if _seen == Vector2.ONE and size.x > 0.0:
		_fit()
	_t += delta
	_dim_now = move_toward(_dim_now, dim, delta * 1.6)
	var room := Vector2.ONE - _seen
	var look := Vector2(0.5 + 0.30 * sin(_t * 0.06), 0.42 + 0.20 * cos(_t * 0.047))
	var crop := Vector4(room.x * look.x, room.y * look.y, _seen.x, _seen.y)
	_next -= delta
	if _next <= 0.0:
		_next = _rng.randf_range(7.0, 19.0)
		_strike_x = _rng.randf_range(0.35, 0.95)
		_strike = 1.0
	# a bolt flares twice and fades
	_strike = maxf(0.0, _strike - delta * (1.5 if _strike > 0.55 else 0.9))
	var s := _strike * _strike * (0.75 + 0.25 * sin(_t * 47.0)) if _strike > 0.0 else 0.0
	if _ship:
		_fly(delta, crop)
	for r: TextureRect in [_sky, _town]:
		if r:
			var m: ShaderMaterial = r.material
			m.set_shader_parameter("crop", crop)
			m.set_shader_parameter("strike", s)
			m.set_shader_parameter("strike_x", _strike_x)
			m.set_shader_parameter("dim", _dim_now)
			m.set_shader_parameter("fire_at", Vector3(TO.x, TO.y + 0.03, _fire))
	(_rain.material as ShaderMaterial).set_shader_parameter("strike", s)
	(_rain.material as ShaderMaterial).set_shader_parameter("amount", _dim_now)

func _fly(delta: float, crop: Vector4) -> void:
	var before := _fall
	_fall += delta / FALL
	var k := clampf(_fall, 0.0, 1.0)
	if before <= 1.0 and _fall > 1.0:              # it hits: a flash behind the roofs, and then its fire
		_strike = 0.8
		_strike_x = TO.x
		_next = maxf(_next, 6.0)
		_fire = 2.6
	if _fall > 1.0:                                # it is down: a glow behind the roofs that dies away, then the next one comes
		_fire = maxf(0.0, _fire - delta * (0.9 if _fire > 1.3 else 0.13))
		if _fall > 1.16:
			_fall = 0.0
	else:
		_fire = 0.0 if k < 0.9 else maxf(_fire, (k - 0.9) * 2.0)
	var down := k * k * 0.45 + k * 0.55
	var at := Vector2(lerpf(FROM.x, TO.x, k), lerpf(FROM.y, TO.y, down)) + Vector2(sin(_t * 0.5) * 0.002, sin(_t * 0.83) * 0.003)
	var scale_now := lerpf(0.40, 0.17, k)          # it falls away from the one who looks
	var there := (at - Vector2(crop.x, crop.y)) / Vector2(crop.z, crop.w) * size
	var w := size.x * scale_now
	var full := _ship.texture.get_size()
	_ship.size = Vector2(w, w * full.y / full.x)
	_ship.pivot_offset = _ship.size * 0.5
	_ship.position = there - _ship.size * 0.5
	_ship.rotation = deg_to_rad(lerpf(3.0, -15.0, k * k) + sin(_t * 0.6) * 0.8)
	_ship.visible = _fall <= 1.0
	var m: ShaderMaterial = _ship.material
	m.set_shader_parameter("far", lerpf(0.10, 0.62, k))
	m.set_shader_parameter("dim", _dim_now)
	var burning := Vector2(w * 0.17, -w * 0.02).rotated(_ship.rotation)
	for p: CPUParticles2D in [_smoke, _sparks]:
		p.position = there + burning
		p.emission_rect_extents = Vector2(w * 0.11, w * 0.03)
		p.emitting = _fall <= 1.0
		p.modulate = Color(_dim_now, _dim_now, _dim_now, 1.0)
	_smoke.scale_amount_min = w / 640.0 * 2.0
	_smoke.scale_amount_max = w / 640.0 * 3.6
