class_name Airship
extends Node3D
## An airship (docs/new-look.md): it floats, catches fire, burns from the wound outward until its
## brass ribs glow through, breaks, sinks and crashes. Made by art/airship.py; its nose looks toward
## +X here, like every unit. Only a picture: the sim decides when it burns, where it falls and whom it hurts.

const LONG := {"airship_suits": 6.0, "airship_hackers": 4.2}   # length in tiles
const ALT := 3.0                                                # how high the middle of the hull floats
const BURN_ALIVE := 0.034                                       # how fast the fire runs along the hull, in lengths a second

var id := ""
var team := Color.WHITE
var fx: Vfx
var marks: BattleMarks
var long := 5.0
var wound := Vector3(0.0, 0.10, -0.20)
var front := -1.0
var _ship: Node3D                  # length 1, nose toward +Z
var _fore: Node3D
var _aft: Node3D
var _meshes: Array = []
var _points := PackedVector3Array() # places on the hull where flames may stand
var _screws: Array = []
var _light: OmniLight3D
var _t := 0.0
var _puff := 0.0
var _smoke := 0.0
var _fall := {}

static func has(p_id: String) -> bool:
	return Foundry.has(p_id)

static func make(p_id: String, p_team: Color, p_fx: Vfx, p_marks: BattleMarks = null) -> Airship:
	var a := Airship.new()
	a.id = p_id
	a.team = p_team
	a.fx = p_fx
	a.marks = p_marks
	a.long = LONG.get(p_id, 4.0)
	a._build()
	return a

static var _mats := {}

static func _mat(p_id: String, part: String) -> ShaderMaterial:
	var key := p_id + part
	if not _mats.has(key):
		var m := ShaderMaterial.new()
		if part.begins_with("Frame"):
			m.shader = preload("res://render/foundry/airship_frame.gdshader")
		elif part.begins_with("Gas"):
			m.shader = preload("res://render/foundry/airship_gas.gdshader")
		else:
			m.shader = preload("res://render/foundry/airship_skin.gdshader")
			m.set_shader_parameter("color_tex", load(Foundry.DIR + p_id + "_color.webp"))
			m.set_shader_parameter("mask_tex", load(Foundry.DIR + p_id + "_mask.webp"))
		m.set_shader_parameter("noise_tex", Foundry.noise())
		_mats[key] = m
	return _mats[key]

func _build() -> void:
	_ship = Node3D.new()
	_ship.scale = Vector3.ONE * long
	_ship.rotation.y = PI / 2.0
	add_child(_ship)
	_fore = Node3D.new()
	_aft = Node3D.new()
	_ship.add_child(_fore)
	_ship.add_child(_aft)
	var src := (load(Foundry.DIR + id + ".glb") as PackedScene).instantiate()
	for c in src.find_children("*", "MeshInstance3D", true, false):
		var m := MeshInstance3D.new()
		m.name = c.name
		m.mesh = (c as MeshInstance3D).mesh
		m.material_override = _mat(id, str(c.name))
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		m.visible = not (str(c.name).begins_with("Frame") or str(c.name).begins_with("Gas"))
		(_fore if str(c.name).ends_with("Fore") else _aft).add_child(m)
		m.set_instance_shader_parameter("team", team)
		_meshes.append(m)
	src.free()
	var f := Foundry.facts(id)
	for p in f.get("points", []):
		_points.append(Models.v3(p))
	for s in f.get("screws", []):            # [x, y, z, radius]
		var d := MeshInstance3D.new()
		var q := QuadMesh.new()
		q.size = Vector2.ONE * float(s[3]) * 2.0
		d.mesh = q
		d.material_override = _blades()
		d.position = Models.v3(s)
		d.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_aft.add_child(d)
		_screws.append(d)
	# its shadow on the street says where it is
	var sh := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(long * 1.15, long * 0.5)
	sh.mesh = pm
	sh.material_override = Mats.unit_base(team, 0.0, 0.75)
	sh.position.y = 0.04 - ALT
	sh.name = "Shadow"
	add_child(sh)

static var _blade_mat: StandardMaterial3D

## Three blurred blades.
static func _blades() -> StandardMaterial3D:
	if _blade_mat == null:
		var img := Image.create(96, 96, true, Image.FORMAT_RGBA8)
		for y in 96:
			for x in 96:
				var p := Vector2(x - 47.5, y - 47.5) / 47.5
				var r := p.length()
				var blade := pow(maxf(0.0, cos(p.angle() * 3.0)), 6.0)
				var a := (0.16 + 0.75 * blade) * (1.0 if r < 0.96 else 0.0) * smoothstep(0.06, 0.2, r)
				img.set_pixel(x, y, Color(0.62, 0.45, 0.22, a))
		img.generate_mipmaps()
		_blade_mat = StandardMaterial3D.new()
		_blade_mat.albedo_texture = ImageTexture.create_from_image(img)
		_blade_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_blade_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		_blade_mat.roughness = 0.4
		_blade_mat.metallic = 0.5
	return _blade_mat

func burning() -> bool:
	return front >= 0.0

## The fire starts at `at` on the hull (length 1, nose +Z); without a place, on its back toward the stern.
func ignite(at: Variant = null) -> void:
	if burning():
		return
	if at is Vector3:
		wound = at
	front = 0.02
	for m: MeshInstance3D in _meshes:
		m.visible = true
	_light = OmniLight3D.new()
	_light.light_color = Color(1.0, 0.55, 0.25)
	_light.omni_range = 5.0 + long
	_light.shadow_enabled = false
	add_child(_light)
	var p := _ship.to_global(wound)
	Foundry.puff(fx, p, 1.5, 0.7, 1.0, Color(0.05, 0.045, 0.05, 0.8), 1.4, Vector3.ZERO, Color(team, 0.8))
	fx.sparks(p, Color(1.0, 0.6, 0.2), 24, 5.0)
	_apply()

func _apply() -> void:
	for m: MeshInstance3D in _meshes:
		m.set_instance_shader_parameter("wound", wound)
		m.set_instance_shader_parameter("front", front)

## Shot down: it glides to `crash` (on the street) within `seconds`. `done` is called at the impact.
func fall(crash: Vector3, seconds: float, done := Callable()) -> void:
	ignite()
	_fall = {"from": global_position, "to": crash, "life": seconds, "t": 0.0, "front": front, "done": done, "hits": 0}

func _process(delta: float) -> void:
	_t += delta
	for s: Node3D in _screws:
		s.rotation.z += delta * (22.0 if _fall.is_empty() else 22.0 * maxf(0.0, 1.0 - float(_fall.t) * 1.4))
	if _fall.is_empty():
		_ship.position.y = sin(_t * 0.9) * 0.05
		_ship.rotation.z = sin(_t * 0.7) * 0.02
		if burning():
			front = minf(front + BURN_ALIVE * delta, 0.46)
	else:
		_sink(delta)
	if burning():
		_burn(delta)

func _sink(delta: float) -> void:
	_fall.t += delta / float(_fall.life)
	var t: float = _fall.t
	var shadow := get_node_or_null("Shadow") as Node3D
	if t < 1.0:
		front = lerpf(float(_fall.front), 0.76, pow(t, 0.85))      # the nose burns as it hits the ground
		var from: Vector3 = _fall.from
		var to: Vector3 = _fall.to
		var way := t * (1.6 - 0.6 * t)                        # it still glides, slower and slower
		global_position = Vector3(lerpf(from.x, to.x, way), lerpf(from.y, 0.30, pow(t, 2.3)), lerpf(from.z, to.z, way))
		_ship.rotation.x = 0.0
		_aft.rotation.x = -0.62 * smoothstep(0.05, 0.9, t)       # the stern sinks first
		var snap := smoothstep(0.50, 0.72, t)                      # then its back breaks
		_fore.rotation.x = -0.62 * smoothstep(0.05, 0.9, t) + 0.55 * snap
		_fore.rotation.y = 0.20 * snap
		_aft.rotation.y = -0.10 * snap
		_fore.position = Vector3(0.015, 0.02, 0.035) * snap
		if snap > 0.05 and not _fall.has("snapped"):
			_fall["snapped"] = true
			var mid := _ship.to_global(Vector3.ZERO)
			Foundry.blast(fx, mid, 1.15 * long / 6.0)
			fx.sparks(mid, Color(1.0, 0.6, 0.2), int(40 * fx.quality), 7.0)
			fx.shake.emit(0.2)
		_ship.rotation.z = 0.10 * sin(t * 5.0)
		if shadow:
			shadow.position.y = 0.04 - global_position.y
		return
	var after := (t - 1.0) * float(_fall.life)                   # seconds on the ground
	front = 0.76 + after * 0.30
	_aft.rotation.x = lerpf(-0.62, -0.03, smoothstep(0.0, 0.40, after))
	_fore.rotation.x = lerpf(-0.07, 0.10, smoothstep(0.15, 0.75, after))
	for i in [[0.0, -0.33, 1.9], [0.32, 0.02, 1.6], [0.72, 0.34, 1.7]].size():
		var hit: Array = [[0.0, -0.33, 1.9], [0.32, 0.02, 1.6], [0.72, 0.34, 1.7]][i]
		if int(_fall.hits) == i and after >= float(hit[0]):
			_fall.hits = i + 1
			_strike(_ship.to_global(Vector3(0, 0, hit[1])), float(hit[2]) * long / 5.5, i == 0)
	for m: MeshInstance3D in _meshes:
		if str(m.name).begins_with("Frame"):
			m.set_instance_shader_parameter("cooling", 1.0 + after * 0.9)
	if after > 9.0:
		position.y -= delta * 0.35                               # the wreck settles into the street
	if after > 13.0:
		queue_free()

func _strike(p: Vector3, size: float, first: bool) -> void:
	p.y = 0.0
	Foundry.blast(fx, p, size)
	fx.sparks(p + Vector3(0, 0.4, 0), Color(1.0, 0.6, 0.2), int(34 * fx.quality), 8.0)
	fx.sparks(p + Vector3(0, 0.4, 0), team, int(16 * fx.quality), 7.0)
	fx.shake.emit(0.55 if first else 0.3)
	if marks:
		marks.scorch(p, size * 1.25)
		marks.debris(p, 16, size * 1.2, team)
	Foundry.fire(fx, p, size * 1.25, 8.5)
	if first:
		_shock(p)
		var l := fx._flash_light(self, Color(1.0, 0.7, 0.45), 9.0, 13.0)
		if l:
			l.position = Vector3(0, 1.2, 0)
			create_tween().tween_property(l, "light_energy", 0.0, 1.4)
		if (_fall.done as Callable).is_valid():
			(_fall.done as Callable).call()

## The gas rushes over the street in the owner's color.
func _shock(p: Vector3) -> void:
	var f := fx._fx(p + Vector3(0, 0.07, 0), 1.5)
	var m := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2.ONE * 8.5 * long / 6.0
	m.mesh = pm
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://render/foundry/shock.gdshader")
	mat.set_shader_parameter("noise_tex", Foundry.noise())
	m.material_override = mat
	m.set_instance_shader_parameter("team", team)
	f.add_child(m)
	f.on_update = func(_n: Vfx.Fx, k: float, _d: float) -> void:
		m.set_instance_shader_parameter("age", k)

func _burn(delta: float) -> void:
	_apply()
	var grounded: bool = not _fall.is_empty() and float(_fall.t) >= 1.0
	var fierce := 1.0 if _fall.is_empty() else 2.2
	if _light:
		var dying: float = clampf(1.0 - (float(_fall.t) - 1.0) * float(_fall.life) / 7.0, 0.0, 1.0) if grounded else 1.0
		_light.light_energy = (2.2 + 2.6 * clampf(front, 0.0, 1.0)) * fierce * dying * (0.85 + 0.15 * sin(_t * 21.0) * sin(_t * 8.3))
		_light.position = Vector3(0, 0.6, 0) + (_ship.transform * (wound * (1.0 - clampf(front, 0.0, 1.0)))) * 0.6
		_light.light_color = Color(1.0, 0.55, 0.25).lerp(team, 0.22)
	if grounded:
		return
	_puff -= delta
	_smoke -= delta
	if _puff <= 0.0:
		_puff = 0.034 / fierce / maxf(fx.load_scale(), 0.25)
		for tries in 10:                      # a place where the fire is eating right now
			var p := _points[randi() % _points.size()] if not _points.is_empty() else wound
			var d := ((p - wound) * Vector3(0.8, 0.8, 1.0)).length()
			if d < front + 0.03 and d > front - (0.16 if _fall.is_empty() else 0.34):
				var half := _fore if p.z > 0.0 else _aft
				var size := randf_range(0.8, 1.6) * long / 6.0 * (0.8 + front) * (1.0 if _fall.is_empty() else 1.2)
				Foundry.puff(fx, half.to_global(p), size, randf_range(0.55, 1.0), 1.0, Color(0.07, 0.055, 0.05, 0.55), 2.3, Vector3(0.2, 0, -0.1), Color(team, 0.85))
				break
	if _smoke <= 0.0:
		_smoke = 0.13 / fierce / maxf(fx.load_scale(), 0.25)
		var q := _points[randi() % _points.size()] if not _points.is_empty() else wound
		q.z = lerpf(wound.z, q.z, clampf(front, 0.0, 1.0))
		Foundry.puff(fx, _ship.to_global(q) + Vector3(0, 0.4, 0), randf_range(1.5, 2.6) * long / 6.0, 3.2, 0.10, Color(0.135, 0.110, 0.105, 0.50), 1.5, Vector3(0.35, 0, -0.15))
		if randf() < 0.6:
			fx.sparks(_ship.to_global(q), Color(1.0, 0.55, 0.15), 4, 1.6)

## A bomb that tumbles from `from` to the street and bursts there after `seconds`.
static func bomb(p_fx: Vfx, p_marks: BattleMarks, from: Vector3, to: Vector3, seconds: float, size := 1.25) -> void:
	var f := p_fx._fx(from, seconds)
	var m := MeshInstance3D.new()
	var c := CapsuleMesh.new()
	c.radius = 0.11
	c.height = 0.42
	c.radial_segments = 10
	c.rings = 3
	m.mesh = c
	m.material_override = Mats.metal(Color(0.55, 0.38, 0.16), 0.35, 0.6)
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	f.add_child(m)
	f.on_update = func(n: Vfx.Fx, k: float, _d: float) -> void:
		n.global_position = Vector3(lerpf(from.x, to.x, k), lerpf(from.y, 0.1, k * k), lerpf(from.z, to.z, k))
		m.rotation.z = 1.2 * (1.0 - k)
	f.on_done = func(_n: Vfx.Fx) -> void:
		p_fx.explosion(to, size)
		if p_marks:
			p_marks.scorch(to, size)
			p_marks.debris(to, 10, size, Art.BRASS)
