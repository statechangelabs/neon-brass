class_name Weather
extends Node3D
## What falls and drifts over the new look (docs/new-look.md, "Hours and weather"): rain that shows where a lamp
## lights it, drops that burst on the stones, mist along the ground and over water, banks of cloud that pass, and
## lightning. How much of each comes from Hours; everything moves in shaders, so it costs a few draw calls.

const DROPS := 2600
const SPLASHES := 700
var on := true                         # Settings > Rain
var falling := 0.0                     # how hard it rains now, 0..1
var world: WorldView
var _mats: Array = []
var _rain: MultiMeshInstance3D
var _splash: MultiMeshInstance3D
var _mist: ShaderMaterial
var _bank: ShaderMaterial
var _struck := -1

func setup(w: WorldView) -> void:
	world = w
	_rain = _cards(DROPS, preload("res://render/foundry/rain.gdshader"))
	_splash = _cards(SPLASHES, preload("res://render/foundry/splash.gdshader"))
	_mist = _sheet(0.42, {"scale": 21.0, "drift": Vector2(0.011, 0.004), "high": 0.0})
	_bank = _sheet(6.2, {"scale": 34.0, "drift": Vector2(0.020, 0.006), "high": 1.0, "over_water": 0.0})
	var water := _water()
	if water:
		_mist.set_shader_parameter("water_tex", water)

func _cards(n: int, shader: Shader) -> MultiMeshInstance3D:
	var rng := RandomNumberGenerator.new()
	rng.seed = n
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = QuadMesh.new()
	mm.instance_count = n
	for i in n:
		mm.set_instance_transform(i, Transform3D.IDENTITY)
		mm.set_instance_custom_data(i, Color(rng.randf(), rng.randf(), rng.randf(), (i + 0.5) / n))
	var m := MultiMeshInstance3D.new()
	m.multimesh = mm
	m.material_override = _material(shader)
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	m.custom_aabb = AABB(Vector3(-64, -1, -64), Vector3(world.W + 128, 30, world.H + 128))
	add_child(m)
	return m

func _sheet(height: float, values: Dictionary) -> ShaderMaterial:
	var p := PlaneMesh.new()
	p.size = Vector2(world.W + 12, world.H + 12)
	var m := MeshInstance3D.new()
	m.mesh = p
	m.position = Vector3(world.W * 0.5, height, world.H * 0.5)
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := _material(preload("res://render/foundry/mist.gdshader"))
	mat.set_shader_parameter("noise_tex", Foundry.noise())
	for k: String in values:
		mat.set_shader_parameter(k, values[k])
	m.material_override = mat
	add_child(m)
	return mat

func _material(shader: Shader) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = shader
	world._register_fog(m)
	_mats.append(m)
	return m

## Where a map has water ("=" on the generated ones), as one texel per tile.
func _water() -> ImageTexture:
	var img := Image.create(world.W, world.H, false, Image.FORMAT_R8)
	var any := false
	for y in world.H:
		for x in world.W:
			if world._tile(x, y) == "=":
				img.set_pixel(x, y, Color.WHITE)
				any = true
	return ImageTexture.create_from_image(img) if any else null

## The numbers of the hour (Hours.lay).
func lay(l: Dictionary, air: Color, sky: Color) -> void:
	var rain := float(l.rain) if on else 0.0
	falling = rain
	var flash := float(l.get("flash", 0.0))
	var haze := float(l.get("haze", 0.3))
	var bright := float(l.sky_energy)
	_rain.visible = rain > 0.03
	_splash.visible = _rain.visible
	for m: ShaderMaterial in _mats:
		m.set_shader_parameter("lamps", float(l.lamps))
		m.set_shader_parameter("flash", flash)
	for m: ShaderMaterial in [_rain.material_override, _splash.material_override]:
		m.set_shader_parameter("rain", rain)
		m.set_shader_parameter("sky", Vector3(sky.r, sky.g, sky.b) * (0.10 + 0.32 * bright))
	var low := Vector3(air.r, air.g, air.b).lerp(Vector3(sky.r, sky.g, sky.b), 0.30) * (0.10 + 0.75 * bright)
	_mist.set_shader_parameter("air", low)
	_mist.set_shader_parameter("amount", 0.05 + 0.27 * haze)
	_bank.set_shader_parameter("air", low * 1.25)
	_bank.set_shader_parameter("amount", 0.17 * float(l.get("cloud", 0.0)))

func _process(_delta: float) -> void:
	if world.cam:
		var f := world.cam.global_position
		for m: MultiMeshInstance3D in [_rain, _splash]:
			(m.material_override as ShaderMaterial).set_shader_parameter("focus", f)

## A bolt goes into the roof of a house in view. `n` numbers the flash, so that each strikes once.
func strike(n: int) -> void:
	if n == _struck or not on:
		return
	_struck = n
	if world.vfx == null or world.cam == null or n % 2 != 0:       # every second one stays above the clouds
		return
	var from := Vector2(world.cam.global_position.x, world.cam.global_position.z)
	var near: Array = []
	for b: Dictionary in world._blocks:
		var box: AABB = b.box
		var c := box.get_center()
		var d := Vector2(c.x - from.x, c.z - from.y)
		if absf(d.x) < world.cam.dist * 0.85 and d.y < 1.0 and d.y > -world.cam.dist * 0.8:
			near.append(box)
	if near.is_empty():
		return
	var at: AABB = near[(n * 7919) % near.size()]
	var foot := Vector3(at.get_center().x, at.end.y, at.get_center().z)
	Foundry.bolt(world.vfx, foot + Vector3(1.6, 15.0, -2.5), foot)
