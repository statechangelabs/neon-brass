class_name Airship
extends Node3D
## An airship (docs/new-look.md): it floats, catches fire, burns from the wound outward until its
## brass ribs glow through, breaks, sinks and crashes. Made by art/airship.py; its nose looks toward
## +X here, like every unit. Only a picture: the sim decides when it burns, where it falls and whom it hurts.

const LONG := {"airship_suits": 6.4, "airship_hackers": 4.6, "airship_caravan": 3.4}   # length in tiles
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
var _flames: Array = []             # MeshInstance3D, the layers of the wall of fire
var _lamp: OmniLight3D
var _turrets: Array = []            # Node3D; they search the ground while it flies
var _search: SpotLight3D
var _eyes: Array = []               # MeshInstance3D: lit eyes and the furnace in a jaw
var _beam: MeshInstance3D
var _glow: MeshInstance3D           # its reflection in the street
const LAYERS := 6
const HULL := 1 << 9                 # the render layer of the hull, so that its own lamp can leave it out
var _t := 0.0
var _puff := 0.0
var _smoke := 0.0
var _fall := {}
var lead := -1.0                    # from 0 to 1: how far it has fallen, told by the match's ticks; below 0 it falls by the clock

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
		elif part == "Flame":
			m.shader = preload("res://render/foundry/airship_flame.gdshader")
		elif part == "Beam":
			m.shader = preload("res://render/foundry/beam.gdshader")
		elif part == "Glow":
			m.shader = preload("res://render/foundry/airship_glow.gdshader")
			m.set_shader_parameter("relief_tex", load(Foundry.GROUND + "street_relief.webp"))
		else:
			m.shader = preload("res://render/foundry/airship_skin.gdshader")
			m.set_shader_parameter("color_tex", load(Foundry.DIR + Foundry.real(p_id) + "_color.webp"))
			m.set_shader_parameter("mask_tex", load(Foundry.DIR + Foundry.real(p_id) + "_mask.webp"))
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
	var src := (load(Foundry.DIR + Foundry.real(id) + ".glb") as PackedScene).instantiate()
	for c in src.find_children("*", "MeshInstance3D", true, false):
		var m := MeshInstance3D.new()
		m.name = c.name
		m.mesh = (c as MeshInstance3D).mesh
		m.material_override = _mat(id, str(c.name))
		# its shadow on the street and the roofs gives it weight; ribs and gas throw none
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if str(c.name).begins_with("Skin") or str(c.name).begins_with("Turret") else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		m.visible = not (str(c.name).begins_with("Frame") or str(c.name).begins_with("Gas"))
		if str(c.name).begins_with("Turret"):
			m.position = (c as Node3D).position
			m.set_instance_shader_parameter("seat", m.position)
			(_fore if m.position.z > 0.0 else _aft).add_child(m)
			_turrets.append(m)
		else:
			(_fore if str(c.name).ends_with("Fore") else _aft).add_child(m)
		m.set_instance_shader_parameter("team", team)
		m.layers = HULL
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
	for l in f.get("lamps", []):            # [x, y, z, radius, "warm" or "fire"]
		var e := MeshInstance3D.new()
		var eq := QuadMesh.new()
		eq.size = Vector2.ONE * float(l[3]) * long * 3.2
		e.mesh = eq
		e.material_override = _eye(str(l[4]))
		e.position = Vector3(float(l[0]), float(l[1]), float(l[2]))
		e.scale = Vector3.ONE / long                 # the ship is drawn one unit long and scaled up
		e.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_fore.add_child(e)
		_eyes.append(e)
	# its shadow on the street says where it is
	var sh := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(long * 1.15, long * 0.5)
	sh.mesh = pm
	sh.material_override = Mats.unit_base(team, 0.0, 0.75)
	sh.position.y = 0.04 - ALT
	sh.name = "Shadow"
	add_child(sh)
	# in flight its lamps light the street below in its owner's color: that way one sees where it is, and whose
	_lamp = OmniLight3D.new()
	_lamp.light_color = team.lerp(Color(1.0, 0.75, 0.45), 0.45)
	_lamp.light_energy = 0.9        # a hint on the roofs: more would paint the houses of one side in the color of another
	_lamp.omni_range = 4.6
	_lamp.omni_attenuation = 0.8
	_lamp.shadow_enabled = false
	_lamp.position.y = -1.3
	_lamp.light_cull_mask = 0xFFFFF & ~HULL      # it lights the street, not the ship
	add_child(_lamp)
	# a searchlight under the bow sweeps the street ahead of it
	_search = SpotLight3D.new()
	_search.light_color = Color(1.0, 0.88, 0.70)
	_search.light_energy = 11.0
	_search.spot_range = 9.0
	_search.spot_angle = 15.0
	_search.spot_attenuation = 0.6
	_search.spot_angle_attenuation = 2.2
	_search.shadow_enabled = false
	_search.position = Vector3(long * 0.30, -0.35, 0)
	add_child(_search)
	_beam = MeshInstance3D.new()
	var cone := CylinderMesh.new()
	cone.top_radius = 0.07
	cone.bottom_radius = 0.80
	cone.height = 3.6
	cone.radial_segments = 20
	cone.rings = 1
	cone.cap_top = false
	cone.cap_bottom = false
	_beam.mesh = cone
	_beam.material_override = _mat(id, "Beam")
	_beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_beam.rotation.x = PI / 2.0                    # its upper rim at the lamp, its axis along the light
	_beam.position.z = -1.8
	_search.add_child(_beam)

static var _eye_mats := {}

static func _eye(how: String) -> StandardMaterial3D:
	if not _eye_mats.has(how):
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		var g := Gradient.new()                       # a hot point with a faint halo, or the even glow of a furnace
		g.set_color(0, Color(1.0, 0.97, 0.88, 1.0) if how == "warm" else Color(1.0, 0.50, 0.14, 0.95))
		g.set_color(1, Color(1.0, 0.45, 0.08, 0.0))
		for s in ([[0.10, Color(1.0, 0.90, 0.62, 1.0)], [0.17, Color(1.0, 0.62, 0.22, 0.38)], [0.45, Color(1.0, 0.52, 0.14, 0.09)]] if how == "warm" else [[0.35, Color(1.0, 0.40, 0.09, 0.62)]]):
			g.add_point(s[0], s[1])
		var dot := GradientTexture2D.new()
		dot.gradient = g
		dot.fill = GradientTexture2D.FILL_RADIAL
		dot.fill_from = Vector2(0.5, 0.5)
		dot.fill_to = Vector2(0.5, 0.0)
		m.albedo_texture = dot
		_eye_mats[how] = m
	return _eye_mats[how]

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
	_kindle()
	_light = OmniLight3D.new()
	_light.light_color = Color(1.0, 0.55, 0.25)
	_light.omni_range = 3.5 + 0.8 * long
	_light.shadow_enabled = false
	add_child(_light)
	_light.light_cull_mask = Vfx.NOT_THE_STREET
	if not is_inside_tree():                    # a match opened in the middle, with a ship already on fire
		_apply()
		return
	var p := _ship.to_global(wound)
	Foundry.puff(fx, p, 1.5, 0.7, 1.0, Color(0.05, 0.045, 0.05, 0.8), 1.4, Vector3.ZERO, Color(team, 0.8))
	fx.sparks(p, Color(1.0, 0.6, 0.2), 24, 5.0)
	_apply()

## Everything a ship shows between its first flame and its crash, at once and where nobody looks (WorldView._prewarm_spawn).
func warm() -> void:
	ignite()
	_fling(global_position, 6, 1.0)
	_shock(global_position)
	bomb(fx, null, global_position, global_position, 0.3)

func _kindle() -> void:
	var mat := _mat(id, "Flame")
	for m: MeshInstance3D in _meshes.duplicate():
		if not str(m.name).begins_with("Gas"):
			continue
		for i in LAYERS:
			var f := MeshInstance3D.new()
			f.mesh = m.mesh
			f.material_override = mat
			f.scale = Vector3(1.19, 1.19, 1.0)              # the gas lies inside, the fire outside the cloth
			f.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			f.extra_cull_margin = 2.0
			f.sorting_offset = 0.05 * i
			f.set_instance_shader_parameter("team", team)
			f.set_instance_shader_parameter("layer", float(i) / (LAYERS - 1))
			m.get_parent().add_child(f)
			_flames.append(f)
			_meshes.append(f)
	_glow = MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(long * 1.7, long * 1.9)
	_glow.mesh = pm
	_glow.material_override = _mat(id, "Glow")
	_glow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_glow.set_instance_shader_parameter("team", team)
	add_child(_glow)

func _apply() -> void:
	for m: MeshInstance3D in _meshes:
		m.set_instance_shader_parameter("wound", wound)
		m.set_instance_shader_parameter("front", front)

## Shot down: it glides to `crash` (on the street) within `seconds`. `done` is called at the impact.
func fall(crash: Vector3, seconds: float, done := Callable()) -> void:
	ignite()
	_lamp.visible = false
	_search.visible = false
	for e: Node3D in _eyes:
		e.visible = false
	_fall = {"from": global_position, "to": crash, "life": seconds, "t": 0.0, "front": front, "done": done, "hits": 0}

func _process(delta: float) -> void:
	_t += delta
	for s: Node3D in _screws:
		s.rotation.z += delta * (22.0 if _fall.is_empty() else 22.0 * maxf(0.0, 1.0 - float(_fall.t) * 1.4))
	for i in _turrets.size():                  # each looks for its own prey
		var want := sin(_t * (0.31 + 0.07 * i) + i * 2.1) * 1.1 + 0.35 * sin(_t * 0.9 + i)
		var gun := _turrets[i] as Node3D
		if gun.has_meta("loose"):
			continue
		gun.rotation.y = lerp_angle(gun.rotation.y, want * (0.45 if i == 0 else 1.0), minf(1.0, delta * 1.5)) if _fall.is_empty() else gun.rotation.y
	if _search.visible:
		_search.rotation = Vector3(deg_to_rad(-58.0 + 9.0 * sin(_t * 0.7)), -PI / 2.0 + 0.55 * sin(_t * 0.45), 0)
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
	if lead < 0.0 or float(_fall.t) >= 1.0:
		_fall.t += delta / float(_fall.life)
	else:
		_fall.t = lead
	var t: float = _fall.t
	var shadow := get_node_or_null("Shadow") as Node3D
	if t < 1.0:
		front = lerpf(float(_fall.front), 0.52, t)               # the bow keeps its skin and its weight until the ground
		var from: Vector3 = _fall.from
		var to: Vector3 = _fall.to
		var way := t * (1.6 - 0.6 * t)                        # it still glides, slower and slower
		# first the burning stern sags, then the bow drops and the whole ship dives; its middle is still
		# high above the street when the nose strikes
		var dive := smoothstep(0.42, 0.98, t)
		global_position = Vector3(lerpf(from.x, to.x, way), lerpf(from.y, 0.26 * long + 0.15, pow(t, 1.6)), lerpf(from.z, to.z, way))
		var tilt := -0.26 * smoothstep(0.03, 0.40, t) * (1.0 - dive) + 0.62 * dive
		var snap := smoothstep(0.46, 0.66, t)                      # its back breaks
		_fore.rotation = Vector3(tilt + 0.05 * snap, 0.10 * snap, 0)
		_aft.rotation = Vector3(tilt - 0.34 * snap, -0.12 * snap, 0)
		_ship.rotation.z = 0.12 * sin(t * 5.0)
		if snap > 0.05 and not _fall.has("snapped"):
			_fall["snapped"] = true
			var mid := _ship.to_global(Vector3.ZERO)
			Foundry.blast(fx, mid, 1.0 * long / 6.0, Color(team, 0.9))
			_fling(mid, 7, 3.0)
			if _turrets.size() > 1:
				_throw(_turrets[_turrets.size() / 2])
			fx.sparks(mid, Color(1.0, 0.6, 0.2), int(40 * fx.quality), 7.0)
			fx.shake.emit(0.2)
		if shadow:
			shadow.position.y = 0.04 - global_position.y
			shadow.scale = Vector3.ONE * lerpf(1.0, 0.8, t)
		return
	var after := (t - 1.0) * float(_fall.life)                   # seconds on the ground
	front = 0.52 + after * 0.16
	if shadow:
		shadow.visible = false
	# the bow stops, the rest of the ship comes after it: the stern is flung up, folds over and slams down
	var settle := pow(clampf(after / 0.55, 0.0, 1.0), 1.7)
	global_position.y = lerpf(0.26 * long + 0.15, 0.32, settle)
	_fore.rotation.x = lerpf(0.67, 0.05, settle)
	_aft.rotation.x = lerpf(0.28, 0.80, smoothstep(0.0, 0.28, after)) * (1.0 - pow(smoothstep(0.28, 0.85, after), 1.6)) - 0.02
	_aft.rotation.y = -0.12 - 0.22 * smoothstep(0.2, 0.85, after)
	_ship.rotation.z = lerpf(_ship.rotation.z, 0.0, minf(1.0, delta * 6.0))
	var hits := [[0.0, 0.40, 1.75], [0.50, 0.02, 1.5], [0.86, -0.34, 1.9]]    # when, where along the ship, how large
	for i in hits.size():
		if int(_fall.hits) == i and after >= float(hits[i][0]):
			_fall.hits = i + 1
			_strike(_ship.to_global(Vector3(0, 0, hits[i][1])), float(hits[i][2]) * long / 5.5, i == 0)
	for m: MeshInstance3D in _meshes:
		if str(m.name).begins_with("Frame"):
			m.set_instance_shader_parameter("cooling", 1.0 + after * 0.9)
	if after > 16.0:
		position.y -= delta * 0.30                               # the wreck settles into the street
	if after > 20.0:
		queue_free()

## Burning panels and pieces of the frame that fly from `p` and tumble down.
func _fling(p: Vector3, count: int, speed: float) -> void:
	var f := fx._fx(p, 1.7)
	var bits: Array = []
	for i in int(count * clampf(fx.load_scale() + 0.3, 0.3, 1.0)):
		var m := MeshInstance3D.new()
		var b := BoxMesh.new()
		var cloth := i % 3 != 0
		b.size = Vector3(randf_range(0.25, 0.55), 0.02, randf_range(0.18, 0.40)) if cloth else Vector3(randf_range(0.4, 0.8), 0.05, 0.05)
		m.mesh = b
		m.material_override = Mats.emissive(Color(1.0, 0.30, 0.05), 0.05, Color(0.03, 0.026, 0.024)) if cloth else Mats.metal(Color(0.55, 0.36, 0.14), 0.4, 0.5)
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		f.add_child(m)
		var a := randf() * TAU
		bits.append([m, Vector3(cos(a), randf_range(0.7, 1.7), sin(a)) * speed * randf_range(0.5, 1.0), Vector3(randf_range(-9, 9), randf_range(-9, 9), randf_range(-9, 9))])
	f.on_update = func(_n: Vfx.Fx, k: float, d: float) -> void:
		for q in bits:
			var m: MeshInstance3D = q[0]
			if m.global_position.y > 0.05 or q[1].y > 0.0:
				q[1].y -= 7.5 * d
				m.position += q[1] * d
				m.rotation += q[2] * d
			else:
				m.global_position.y = 0.05
			m.scale = Vector3.ONE * (1.0 - smoothstep(0.75, 1.0, k))

## A turret is torn off its ring and tumbles into the street.
func _throw(gun: Node3D) -> void:
	gun.set_meta("loose", true)
	var way := [Vector3(randf_range(-1.6, 1.6), 4.6, randf_range(1.2, 2.6))]
	var spin := Vector3(randf_range(-4, 4), randf_range(-2, 2), randf_range(-4, 4))
	gun.reparent(self)
	gun.top_level = true
	var tw := create_tween()
	tw.tween_method(func(_k: float) -> void:
		var d := get_process_delta_time()
		if gun.global_position.y > 0.12 or way[0].y > 0.0:
			way[0].y -= 8.0 * d
			gun.global_position += way[0] * d
			gun.rotation += spin * d
		elif not gun.has_meta("down"):
			gun.set_meta("down", true)
			gun.global_position.y = 0.12
			fx.sparks(gun.global_position, Color(1.0, 0.6, 0.2), 14, 3.0)
	, 0.0, 1.0, 4.0)

func _strike(p: Vector3, size: float, first: bool) -> void:
	p.y = 0.0
	Foundry.blast(fx, p, size, Color(team, 0.85))
	_fling(p + Vector3(0, 0.4, 0), 10, 5.0)
	fx.sparks(p + Vector3(0, 0.4, 0), Color(1.0, 0.6, 0.2), int(34 * fx.quality), 8.0)
	fx.sparks(p + Vector3(0, 0.4, 0), team, int(16 * fx.quality), 7.0)
	fx.shake.emit(0.55 if first else 0.3)
	if marks:
		marks.scorch(p, size * 1.25)
		marks.debris(p, 16, size * 1.2, team)
	var havoc: Havoc = Foundry.world.havoc if is_instance_valid(Foundry.world) else null
	if havoc:                                    # it tears up the street, opens the houses it comes down on and burns on for long
		havoc.flash(p + Vector3(0, 0.8, 0), Color(1.5, 0.8, 0.4), 2.6 * size, 0.14, 0.6)
		havoc.wash(p, Color(1.0, 0.44, 0.15), 6.0 if first else 4.0, 1.0 if first else 0.7, 1.0)
		havoc.throw_stones(p, 26, 6.5, Havoc.STONE, 0.8, 1.2)
		havoc.throw_stones(p + Vector3(0, 0.5, 0), 14, 7.5, Havoc.IRON, 1.0, 1.4)
		havoc._dust(p, 2.0 * size, 7, 2.6)
		havoc._shake_houses(p, 1.9 * size)
		for i in 2:
			havoc.fire(p + Vector3(randf_range(-0.9, 0.9), 0.1, randf_range(-0.7, 0.7)) * size, size * randf_range(0.7, 1.15), randf_range(16.0, 30.0))
		if first:
			havoc.ring(p, 6.5, Havoc.HOT, 1.0)
	else:
		Foundry.fire(fx, p, size * 1.25, 11.0)
	if first:
		_shock(p)
		var l := fx._flash_light(self, Color(1.0, 0.62, 0.35), 5.5, 9.0)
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
		_light.light_energy = (1.5 + 1.8 * clampf(front, 0.0, 1.0)) * fierce * dying * (0.85 + 0.15 * sin(_t * 21.0) * sin(_t * 8.3))
		_light.position = Vector3(0, 0.6, 0) + (_ship.transform * (wound * (1.0 - clampf(front, 0.0, 1.0)))) * 0.6
		_light.light_color = Color(1.0, 0.55, 0.25).lerp(team, 0.22)
	for f: MeshInstance3D in _flames:
		f.set_instance_shader_parameter("fierce", (1.0 if _fall.is_empty() else 1.35) * clampf(0.45 + front * 2.0, 0.0, 1.2))
	if _glow:
		var low := clampf(1.0 - global_position.y / ALT, 0.0, 1.0)
		var dying := clampf(1.0 - (float(_fall.t) - 1.0) * float(_fall.life) / 6.0, 0.0, 1.0) if grounded else 1.0
		_glow.position = Vector3(0, 0.05 - global_position.y, 0) + global_transform.basis.inverse() * Vector3(0, 0, long * 0.62)
		_glow.global_rotation = Vector3.ZERO
		_glow.set_instance_shader_parameter("power", (0.5 + 1.1 * clampf(front, 0.0, 1.0) + 0.9 * low) * dying * (0.88 + 0.12 * sin(_t * 17.0)))
	if grounded:
		return
	_puff -= delta
	_smoke -= delta
	if _puff <= 0.0:
		_puff = 0.075 / fierce / maxf(fx.load_scale(), 0.25)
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
