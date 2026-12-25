class_name Vfx
extends Node3D
## Combat and feedback effects: neon bolts, muzzle flashes, sparks, explosions,
## shockwaves, pulses, hijack arcs. Everything additive + short-lived.

signal shake(amount: float)

## Camera focus (tiles) so shake falls off with distance from what we're looking at.
var focus := Vector3.ZERO

const MAX_LIGHTS := 12
const GROUND_RING := preload("res://render/shaders/ground_ring.gdshader")
var _lights_live := 0
var _quad: QuadMesh
var _spark_mesh: QuadMesh
var quality := 1.0     # lower at high sim speeds to keep fps (set by WorldView)

## Effect budget (#18): every effect is a node with its own _process and additive overdraw.
## Above FX_SOFT live effects the particle counts scale down; above FX_HARD cosmetic extras
## (sparks, steam, debris, flashes) are skipped. Scorch marks are capped separately.
const FX_SOFT := 140
const FX_HARD := 320
const MAX_SCORCH := 24
var _scorches: Array = []
var ground_scorch := true   # false when BattleMarks draws the persistent decals (#49)
var _spark_mat: StandardMaterial3D
var _ramps := {}   # Color -> Gradient (spark colour ramps are shared)
var _pulse_mesh: TorusMesh
var _pulse_mats := {}   # colour html -> material (pulse)

func _ready() -> void:
	_quad = QuadMesh.new()
	_quad.size = Vector2(1, 1)
	_spark_mesh = QuadMesh.new()
	_spark_mesh.size = Vector2(0.06, 0.06)
	_spark_mat = StandardMaterial3D.new()
	_spark_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_spark_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	_spark_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_spark_mat.vertex_color_use_as_albedo = true
	_spark_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	_spark_mat.albedo_texture = Mats.soft_dot_texture()
	# Load effect art up front: the first unit death used to stall ~80 ms loading flipbooks (#18).
	# (Mats.tex: compat-equivalent colour copies on Metal, built here too, #25)
	for id in ["vfx.fireball", "vfx.flash", "vfx.explosion", "vfx.debris", "vfx.steam"]:
		Mats.texs(Art.frame_textures(id))
	for id in ["vfx.debris", "vfx.fire", "vfx.muzzle_flash_soft", "vfx.smoke_soft", "vfx.scorch"]:
		Mats.texs(Art.textures(id))
		Mats.tex(Art.texture(id))

## 1.0 when few effects are alive, falling to 0.25 at FX_HARD.
func load_scale() -> float:
	return clampf(1.0 - float(get_child_count() - FX_SOFT) / float(FX_HARD - FX_SOFT) * 0.75, 0.25, 1.0)

## True when cosmetic extras should be skipped.
func saturated() -> bool:
	return get_child_count() >= FX_HARD

class Fx extends Node3D:
	var life := 0.3
	var age := 0.0
	var on_update: Callable
	var on_done: Callable
	func _process(delta: float) -> void:
		age += delta
		var k := clampf(age / life, 0.0, 1.0)
		if on_update.is_valid():
			on_update.call(self, k, delta)
		if age >= life:
			if on_done.is_valid():
				on_done.call(self)
			queue_free()

func _fx(pos: Vector3, life: float) -> Fx:
	var f := Fx.new()
	f.life = life
	add_child(f)
	f.global_position = pos
	return f

func _billboard(parent: Node3D, color: Color, size: float) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = _quad
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_texture = Mats.soft_dot_texture()
	m.albedo_color = Mats.col(color)
	m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	m.billboard_keep_scale = true
	m.disable_receive_shadows = true
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.scale = Vector3.ONE * size
	parent.add_child(mi)
	return mi

## The renderer lets eight lamps shine on one thing. In a battle the ninth fire would leave a piece of the new look's street dark,
## with a straight edge. So the street is on a layer of its own that these lamps leave out, and Havoc draws their light on it.
const STREET_LAYER := 2
const NOT_THE_STREET := 0xFFFFF & ~STREET_LAYER

func _flash_light(parent: Node3D, color: Color, energy: float, rng: float) -> OmniLight3D:
	if _lights_live >= MAX_LIGHTS:
		return null
	var l := OmniLight3D.new()
	l.light_color = color
	l.light_energy = energy
	l.omni_range = rng
	l.shadow_enabled = false
	if Foundry.on():
		l.light_cull_mask = NOT_THE_STREET
	parent.add_child(l)
	_lights_live += 1
	l.tree_exiting.connect(func(): _lights_live -= 1)
	return l

# ------------------------------------------------------------------ bolts
## Projectile from a to b. style: "laser" | "shell" | "tesla" | "spark"
func bolt(a: Vector3, b: Vector3, color: Color, style: String = "laser") -> void:
	var dist := a.distance_to(b)
	var speed := 38.0 if style == "laser" else (22.0 if style == "shell" else 30.0)
	var f := _fx(a, maxf(0.05, dist / speed))
	var core := MeshInstance3D.new()
	var box := BoxMesh.new()
	var thick := 0.08 if style == "laser" else (0.17 if style == "shell" else 0.1)
	var length := 1.1 if style == "laser" else (0.45 if style == "shell" else 0.8)
	box.size = Vector3(length, thick, thick)
	core.mesh = box
	var hot := color.lerp(Color.WHITE, 0.6)
	core.material_override = Mats.glow(hot, 4.0)
	core.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	f.add_child(core)
	# additive trail streak behind the bolt
	var trail := MeshInstance3D.new()
	var tb := BoxMesh.new()
	tb.size = Vector3(length * 2.2, thick * 2.2, thick * 2.2)
	trail.mesh = tb
	trail.material_override = Mats.additive(Color(color.r, color.g, color.b, 0.35))
	trail.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	core.add_child(trail)
	trail.position = Vector3(-length * 0.9, 0, 0)
	var halo := _billboard(f, Color(color.r, color.g, color.b, 1.0), (0.75 if style != "shell" else 1.1) * (0.6 if Foundry.on() else 1.0))
	var dir := (b - a).normalized()
	if dir.length() > 0.01:
		core.look_at_from_position(Vector3.ZERO, dir if absf(dir.y) < 0.99 else Vector3.FORWARD, Vector3.UP)
		core.rotate_object_local(Vector3.UP, PI / 2)
	var arc := 0.0 if style != "shell" else minf(2.0, dist * 0.18)
	f.on_update = func(n: Fx, k: float, _d: float) -> void:
		var p := a.lerp(b, k)
		p.y += sin(k * PI) * arc
		n.global_position = p
		halo.scale = Vector3.ONE * (0.5 + 0.1 * sin(k * 30.0)) * (0.6 if Foundry.on() else 1.0)
	f.on_done = func(_n: Fx) -> void:
		impact(b, color, 0.6 if style != "shell" else 1.0)

func muzzle(pos: Vector3, color: Color, size: float = 0.5) -> void:
	var f := _fx(pos, 0.1)
	var b := _billboard(f, color.lerp(Color.WHITE, 0.2), size * 1.3)
	var tex := Mats.tex(Art.texture("vfx.muzzle_flash_soft"))
	var sp: Sprite3D = null
	if tex and not Foundry.on():               # the drawing points up, whichever way the gun does; the new look has jets of its own (Havoc.cannon)
		sp = Sprite3D.new()
		sp.texture = tex
		sp.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		sp.shaded = false
		sp.modulate = color.lerp(Color.WHITE, 0.15) * 1.5
		sp.pixel_size = size * 1.6 / float(maxi(1, tex.get_width()))
		sp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		f.add_child(sp)
	var l := _flash_light(f, color, 2.6 * size, 3.0 + size * 2.5)
	f.on_update = func(_n: Fx, k: float, _d: float) -> void:
		b.scale = Vector3.ONE * size * 1.3 * (1.0 + k * 0.8)
		var m: StandardMaterial3D = b.material_override
		m.albedo_color.a = 1.0 - k
		if sp:
			sp.modulate.a = 1.0 - k
		if l:
			l.light_energy = 2.6 * size * (1.0 - k)

func impact(pos: Vector3, color: Color, size: float = 0.6) -> void:
	sparks(pos, color, int(8 * size * quality) + 2, 3.5 * size)
	var f := _fx(pos, 0.15)
	var b := _billboard(f, color.lerp(Color.WHITE, 0.3), size * 0.8)
	f.on_update = func(_n: Fx, k: float, _d: float) -> void:
		b.scale = Vector3.ONE * size * (0.6 + k)
		var m: StandardMaterial3D = b.material_override
		m.albedo_color.a = 1.0 - k

func sparks(pos: Vector3, color: Color, amount: int, vel: float) -> void:
	if Foundry.on() and is_instance_valid(Foundry.world) and Foundry.world.havoc:
		Foundry.world.havoc.spray(pos, color, amount, vel)
		return
	amount = int(amount * load_scale())
	if amount <= 0 or saturated():
		return
	var p := CPUParticles3D.new()
	p.one_shot = true
	p.emitting = false
	p.amount = maxi(1, amount)
	p.lifetime = 0.45
	p.explosiveness = 1.0
	p.mesh = _spark_mesh
	p.material_override = _spark_mat
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.direction = Vector3.UP
	p.spread = 80.0
	p.initial_velocity_min = vel * 0.4
	p.initial_velocity_max = vel
	p.gravity = Vector3(0, -9.0, 0)
	p.scale_amount_min = 0.8
	p.scale_amount_max = 2.0
	var g: Gradient = _ramps.get(color)
	if g == null:
		g = Gradient.new()
		g.set_color(0, color.lerp(Color.WHITE, 0.6 if not Foundry.on() else 0.25) * 2.0)
		g.set_color(1, Color(color.r, color.g, color.b, 0.0))
		_ramps[color] = g
	p.color_ramp = g
	add_child(p)
	p.global_position = pos
	p.emitting = true
	get_tree().create_timer(p.lifetime + 0.2).timeout.connect(p.queue_free)

## Billboard flipbook from ASSETS frames (e.g. vfx.fireball); no-op if absent.
func flipbook(id: String, pos: Vector3, size: float, life: float, additive := true, tint := Color.WHITE) -> void:
	var frames := Mats.texs(Art.frame_textures(id))
	if frames.is_empty() or saturated():
		return
	var f := _fx(pos, life)
	var sp := Sprite3D.new()
	sp.texture = frames[0]
	sp.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	sp.shaded = false
	sp.modulate = tint
	sp.pixel_size = size / float(maxi(1, frames[0].get_width()))
	sp.alpha_cut = SpriteBase3D.ALPHA_CUT_DISABLED if additive else SpriteBase3D.ALPHA_CUT_DISCARD
	sp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	f.add_child(sp)
	f.on_update = func(_n: Fx, k: float, _d: float) -> void:
		sp.texture = frames[mini(frames.size() - 1, int(k * frames.size()))]
		sp.modulate.a = tint.a * (1.0 - maxf(0.0, k - 0.7) / 0.3)

## Flipbook lying on the street (top-down asset art such as vfx.explosion).
func ground_flipbook(id: String, pos: Vector3, size: float, life: float) -> void:
	if saturated():
		return
	var frames := Mats.texs(Art.frame_textures(id))
	if frames.is_empty():
		var t := Mats.tex(Art.texture(id))
		if t == null:
			return
		frames = [t]
	var f := _fx(pos + Vector3(0, 0.05, 0), life)
	var sp := Sprite3D.new()
	sp.texture = frames[0]
	sp.axis = Vector3.AXIS_Y
	sp.shaded = false
	sp.pixel_size = size / float(maxi(1, frames[0].get_width()))
	sp.rotation.y = randf() * TAU
	sp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	f.add_child(sp)
	f.on_update = func(_n: Fx, k: float, _d: float) -> void:
		sp.texture = frames[mini(frames.size() - 1, int(k * frames.size()))]
		sp.modulate.a = 1.0 - maxf(0.0, k - 0.6) / 0.4

## Unit death: small blast + team-coloured burst + debris; tanks leave a burning wreck.
func death(pos: Vector3, unit_type: String, team: Color) -> void:
	match unit_type:
		"tank":
			explosion(pos, 1.5, team)
			burn(pos, 1.0, 3.5)
		"hq", "barracks", "factory", "depot", "lab":
			explosion(pos, 2.6, team)
			burn(pos + Vector3(0.6, 0, -0.4), 1.6, 6.0)
			burn(pos + Vector3(-0.7, 0, 0.5), 1.2, 5.0)
		"siege", "turret", "bastion", "refinery":
			explosion(pos, 1.5, team)
			burn(pos, 1.0, 3.5)
		"drone":
			# blows apart in the air: no ground blast, the chunks fall
			var air := pos + Vector3(0, EntityVisual.FLY_ALT, 0)
			flipbook("vfx.fireball", air, 1.4, 0.6, false, Color(1, 1, 1, 0.95))
			flipbook("vfx.flash", air, 1.8, 0.25, true, Color(1.0, 0.9, 0.7, 0.9))
			sparks(air, Color(1.0, 0.6, 0.2), int(16 * quality) + 3, 4.0)
			sparks(air, team, 6, 3.0)
			pulse(pos, team, 1.0, 0.45)
			smoke(air - Vector3(0, 0.5, 0), 0.6)
		_:
			explosion(pos, 0.6, team)
			if Foundry.on():
				return
			pulse(pos, team, 1.2, 0.45)
			var deb := Art.texture("vfx.debris")
			if deb:
				ground_flipbook("vfx.debris", pos, 1.2, 1.6)

## Flickering fire billboard (vfx.fire) with a light, then smoke.
func burn(pos: Vector3, size: float, life: float) -> void:
	if Foundry.on():
		Foundry.fire(self, pos, size, life)
		return
	var tex := Mats.tex(Art.texture("vfx.fire"))
	var f := _fx(pos + Vector3(0, 0.35 * size, 0), life)
	var sp: Sprite3D = null
	if tex:
		sp = Sprite3D.new()
		sp.texture = tex
		sp.billboard = BaseMaterial3D.BILLBOARD_FIXED_Y
		sp.shaded = false
		sp.modulate = Color(1.0, 0.6, 0.25, 0.95)
		sp.pixel_size = size * 1.1 / float(maxi(1, tex.get_width()))
		sp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		f.add_child(sp)
	var l := _flash_light(f, Color(1.0, 0.5, 0.2), 1.5 * size, 3.0 + 2.0 * size)
	f.on_update = func(n: Fx, k: float, _d: float) -> void:
		var fl := 0.8 + 0.2 * sin(n.age * 23.0) * sin(n.age * 7.0)
		if sp:
			sp.modulate.a = 0.95 * (1.0 - k * k) * fl
			sp.scale = Vector3.ONE * (0.9 + 0.15 * fl)
		if l:
			l.light_energy = 1.5 * size * (1.0 - k) * fl
	smoke(pos, size * 0.8)

## Flames from a box of `ext` (half sizes), as big as `size`. They rise straight up, however the thing that burns turns.
static func fire_emitter(ext: Vector3, size: float) -> CPUParticles3D:
	var p := _emitter(ext, size, Art.texture("vfx.fire"), 16, 0.75)
	p.local_coords = false
	p.initial_velocity_min = 0.1
	p.initial_velocity_max = 0.5
	p.gravity = Vector3(0, 3.4, 0)
	(p.material_override as StandardMaterial3D).blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	p.color_ramp = _gradient([[0.0, Color(1.0, 0.7, 0.3, 0.0)], [0.12, Color(1.0, 0.56, 0.18, 0.75)], [0.5, Color(1.0, 0.24, 0.05, 0.65)], [1.0, Color(0.45, 0.05, 0.01, 0.0)]])
	p.scale_amount_curve = _curve([[0.0, 0.5], [0.35, 1.0], [1.0, 0.35]])
	return p

## Smoke that stays where it was made: a trail behind whatever carries it.
static func smoke_emitter(ext: Vector3, size: float) -> CPUParticles3D:
	var soft: Array = Art.textures("vfx.smoke_soft")
	var p := _emitter(ext, size, soft[mini(3, soft.size() - 1)] if not soft.is_empty() else null, 34, 3.2)   # the densest of them
	p.local_coords = false
	p.initial_velocity_min = 0.3
	p.initial_velocity_max = 0.9
	p.gravity = Vector3(0.25, 0.45, 0)
	p.color_ramp = _gradient([[0.0, Color(0.6, 0.25, 0.09, 0.0)], [0.1, Color(0.3, 0.17, 0.12, 0.9)], [0.4, Color(0.15, 0.13, 0.14, 0.8)], [1.0, Color(0.07, 0.07, 0.09, 0.0)]])
	p.scale_amount_curve = _curve([[0.0, 0.5], [1.0, 1.9]])
	return p

static func _emitter(ext: Vector3, size: float, art: Texture2D, amount: int, life: float) -> CPUParticles3D:
	var p := CPUParticles3D.new()
	p.amount = amount
	p.lifetime = life
	p.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	p.emission_box_extents = ext
	var q := QuadMesh.new()
	q.size = Vector2.ONE * size * 0.8
	p.mesh = q
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.vertex_color_use_as_albedo = true
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.billboard_keep_scale = true
	var tex := Mats.tex(art)
	m.albedo_texture = tex if tex else Mats.soft_dot_texture()
	p.material_override = m
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.direction = Vector3.UP
	p.spread = 22.0
	p.angle_min = -180.0
	p.angle_max = 180.0
	p.scale_amount_min = 0.7
	p.scale_amount_max = 1.2
	return p

static func _gradient(points: Array) -> Gradient:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array(points.map(func(x): return x[0]))
	g.colors = PackedColorArray(points.map(func(x): return x[1]))
	return g

static func _curve(points: Array) -> Curve:
	var c := Curve.new()
	c.max_value = 2.0
	for x in points:
		c.add_point(Vector2(x[0], x[1]))
	return c

func _later(sec: float, what: Callable) -> void:
	_fx(Vector3.ZERO, sec).on_done = func(_n: Fx) -> void: what.call()

## Glowing bits that rise from a fire and drift off.
static func ember_emitter(ext: Vector3, amount: int = 14) -> CPUParticles3D:
	var p := _emitter(ext, 0.09, null, amount, 1.7)
	p.local_coords = false
	p.spread = 35.0
	p.initial_velocity_min = 0.8
	p.initial_velocity_max = 2.6
	p.gravity = Vector3(0.5, 0.5, 0.1)
	(p.material_override as StandardMaterial3D).blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	p.color_ramp = _gradient([[0.0, Color(1.0, 0.9, 0.6, 1.0)], [0.4, Color(1.0, 0.45, 0.1, 1.0)], [1.0, Color(0.6, 0.08, 0.02, 0.0)]])
	return p

func _once(p: CPUParticles3D, pos: Vector3) -> void:
	p.one_shot = true
	add_child(p)
	p.global_position = pos
	p.emitting = true
	get_tree().create_timer(p.lifetime * 2.0 + 0.3).timeout.connect(p.queue_free)

## A ball of burning gas: soft, so the ink pass draws no outline around it (the fireball flipbook is cut out hard).
func blast(pos: Vector3, size: float) -> void:
	if saturated():
		return
	var p := fire_emitter(Vector3.ONE * size * 0.22, size * 1.5)
	p.amount = int(20 * quality * load_scale()) + 6
	p.lifetime = 1.05
	p.explosiveness = 0.92
	p.spread = 85.0
	p.initial_velocity_min = 1.2 * size
	p.initial_velocity_max = 3.4 * size
	p.damping_min = 2.5
	p.damping_max = 4.5
	p.gravity = Vector3(0, 1.4, 0)
	p.color_ramp = _gradient([[0.0, Color(1.0, 0.9, 0.7, 0.8)], [0.16, Color(1.0, 0.6, 0.2, 0.75)], [0.5, Color(1.0, 0.25, 0.05, 0.6)], [1.0, Color(0.3, 0.03, 0.01, 0.0)]])
	p.scale_amount_curve = _curve([[0.0, 0.45], [0.3, 1.2], [1.0, 1.7]])
	_once(p, pos + Vector3(0, 0.35 * size, 0))
	sparks(pos + Vector3(0, 0.3, 0), Color(1.0, 0.62, 0.22), int(16 * size * quality) + 3, 7.0)

## Ground a Flare Mortar has lit (docs/lamplighters.md): white fire in the middle of a bright disc, for `life` seconds.
func flare(pos: Vector3, radius: float, life: float) -> void:
	var f := _fx(pos + Vector3(0, 0.06, 0), life)
	var disc := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2.ONE * radius * 2.0
	disc.mesh = pm
	var m := ground_ring_mat(Color(1.0, 0.9, 0.7, 0.8), 0.04, 0.4)
	disc.material_override = m
	disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	f.add_child(disc)
	var fire := fire_emitter(Vector3(radius * 0.3, 0.05, radius * 0.3), 0.7)
	f.add_child(fire)
	var l := _flash_light(f, Color(1.0, 0.92, 0.75), 3.0, radius * 2.4)
	if l:
		l.position.y = 1.4
	f.on_update = func(n: Fx, k: float, _d: float) -> void:
		var a := (1.0 - smoothstep(0.8, 1.0, k)) * (0.9 + 0.1 * sin(n.age * 17.0))
		m.set_shader_parameter("base", Color(1.0, 0.9, 0.7, 0.8 * a))
		fire.emitting = k < 0.85
		if l:
			l.light_energy = 3.0 * a

## One flat ring that runs out over the street.
func _shockwave(pos: Vector3, reach: float, life: float) -> void:
	var f := _fx(pos + Vector3(0, 0.06, 0), life)
	var ring := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(2, 2)
	ring.mesh = pm
	var m := ground_ring_mat(Color(1.0, 0.72, 0.42, 0.8), 0.2, 0.0)
	ring.material_override = m
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	f.add_child(ring)
	f.on_update = func(_n: Fx, k: float, _d: float) -> void:
		var e := 1.0 - pow(1.0 - k, 3.0)
		ring.scale = Vector3(0.3 + reach * e, 1, 0.3 + reach * e)
		m.set_shader_parameter("width", lerpf(0.4, 0.08, e))
		m.set_shader_parameter("base", Color(1.0, 0.72, 0.42, 0.8 * (1.0 - k) * (1.0 - k)))

static func ground_ring_mat(c: Color, width: float, fill: float, dashes: float = 0.0) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = GROUND_RING
	m.set_shader_parameter("base", c)
	m.set_shader_parameter("width", width)
	m.set_shader_parameter("fill", fill)
	m.set_shader_parameter("dashes", dashes)
	return m

## An airship hits the street (docs/airships.md): a white flash, the gas going up from the nose to the tail, one
## shockwave along the ground, a column of dark smoke, and the wreck. `facing` in radians, hull `length` and `width` in tiles.
func airship_crash(pos: Vector3, facing: float, length: float, width: float) -> void:
	var ax := Vector3(cos(facing), 0, sin(facing))
	var f := _fx(pos + Vector3(0, 1.2, 0), 0.75)
	var core := _billboard(f, Color(1.0, 0.95, 0.85, 1.0), length)
	var l := _flash_light(f, Color(1.0, 0.62, 0.3), 16.0, 6.0 + 2.6 * length)
	f.on_update = func(_n: Fx, k: float, _d: float) -> void:
		core.scale = Vector3.ONE * length * (0.7 + 1.1 * sqrt(k))
		(core.material_override as StandardMaterial3D).albedo_color.a = pow(1.0 - k, 2.5)
		if l:
			l.light_energy = 16.0 * pow(1.0 - k, 1.5)
	_shockwave(pos, 2.0 + length, 0.7)
	for i in 6:
		_later(0.02 + 0.09 * i, blast.bind(pos + ax * length * (0.4 - 0.16 * i), width * (1.25 - 0.12 * absi(i - 2))))
	var column := smoke_emitter(Vector3(length * 0.28, 0.2, width * 0.3), width * 1.7)
	column.amount = int(26 * quality * load_scale()) + 6
	column.lifetime = 4.2
	column.explosiveness = 0.55
	column.initial_velocity_min = 1.0
	column.initial_velocity_max = 2.6
	column.rotation.y = -facing
	column.color_ramp = _gradient([[0.0, Color(0.7, 0.28, 0.08, 0.0)], [0.08, Color(0.36, 0.17, 0.09, 1.0)], [0.35, Color(0.14, 0.115, 0.12, 0.95)], [1.0, Color(0.06, 0.06, 0.08, 0.0)]])
	_later(0.22, _once.bind(column, pos + Vector3(0, 0.8, 0)))
	_wreck(pos, facing, length, width)

## What is left of it, for 15 seconds: a cage of ribs that cools from white to black, torn skin over the tail, plates
## around, and fire that goes out.
func _wreck(pos: Vector3, facing: float, length: float, width: float) -> void:
	var f := _fx(pos, 15.0)
	f.rotation.y = -facing
	var hot := StandardMaterial3D.new()
	hot.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var burnt := Mats.metal(Color(0.075, 0.06, 0.055), 0.85, 0.3)
	var ribs := []   # [node, radius]
	for i in 6:
		var x := (i / 5.0 - 0.5) * 0.86
		var r := width * 0.56 * sqrt(maxf(0.08, 1.0 - 4.0 * x * x))
		var tm := TorusMesh.new()
		tm.inner_radius = r - 0.05
		tm.outer_radius = r + 0.045
		tm.rings = 28
		tm.ring_segments = 6
		var rib := _part(f, tm, hot, Vector3(x * length, -0.08 * r, 0.1 * sin(i * 2.4)))
		rib.rotation = Vector3(0.14 * sin(i * 1.7), 0.16 * cos(i * 2.9), PI / 2 + 0.2 * sin(i * 3.1 + 0.6))
		ribs.append([rib, r])
	for i in ribs.size() - 1:
		for side in 3:
			if (i + side) % 4 == 3:
				continue   # this one is gone
			var a: float = (side - 1) * 0.85
			var ends := []
			for q in [ribs[i], ribs[i + 1]]:
				ends.append((q[0] as Node3D).transform * Vector3(cos(a) * q[1], 0, sin(a) * q[1]))
			_beam(f, ends[0], ends[1], 0.055, hot)
	var skin := SphereMesh.new()
	skin.radius = 0.5
	skin.height = 0.5
	skin.is_hemisphere = true
	var tail := _part(f, skin, burnt, Vector3(-length * 0.27, -0.03, 0.08))
	tail.scale = Vector3(length * 0.42, width * 0.72, width * 0.98)
	tail.rotation = Vector3(0.16, 0.12, 0.07)
	var fin := BoxMesh.new()
	fin.size = Vector3(length * 0.17, width * 0.62, 0.06)
	_part(f, fin, burnt, Vector3(-length * 0.47, width * 0.22, 0.1)).rotation = Vector3(0.5, 0.2, 0.25)
	for i in 11:   # torn plates around it
		var a := i * 2.399
		var d := width * (0.75 + 0.13 * i)
		var plate := BoxMesh.new()
		plate.size = Vector3(0.24 + 0.05 * (i % 4), 0.03, 0.16 + 0.06 * (i % 3))
		_part(f, plate, burnt, Vector3(cos(a) * d * 1.35, 0.05, sin(a) * d)).rotation = Vector3(0.25 * sin(i * 1.3), a, 0.3 * cos(i * 2.1))
	var fires: Array = [fire_emitter(Vector3(length * 0.1, 0.1, width * 0.2), width * 1.35), fire_emitter(Vector3(length * 0.16, 0.1, width * 0.25), width * 0.95)]
	fires[0].position = Vector3(length * 0.2, 0.3, 0)
	fires[1].position = Vector3(-length * 0.16, 0.5, 0)
	var fumes := smoke_emitter(Vector3(length * 0.3, 0.1, 0.2), width * 1.1)
	fumes.position.y = 1.0
	var embers := ember_emitter(Vector3(length * 0.3, 0.1, width * 0.3), 18)
	embers.position.y = 0.4
	for p in fires + [fumes, embers]:
		f.add_child(p)
	var l := _flash_light(f, Color(1.0, 0.5, 0.2), 3.0, 7.5)
	if l:
		l.position.y = 1.2
	f.on_update = func(node: Fx, k: float, _d: float) -> void:
		fires[0].emitting = k < 0.62
		fires[1].emitting = k < 0.48
		fires[0].scale_amount_max = 1.5 - 1.1 * minf(1.0, k / 0.62)
		embers.emitting = k < 0.6
		fumes.emitting = k < 0.75
		if l:
			l.light_energy = 3.4 * maxf(0.0, 1.0 - k / 0.7) * (0.8 + 0.2 * sin(node.age * 23.0) * sin(node.age * 7.0))
		var heat := pow(1.0 - minf(1.0, k / 0.8), 1.5) * (0.9 + 0.1 * sin(node.age * 9.0))
		hot.albedo_color = Mats.col(Color(0.06 + 1.7 * heat, 0.05 + 0.48 * heat, 0.05 + 0.07 * heat))
		node.position.y = pos.y - 1.7 * smoothstep(0.9, 1.0, k)

func _part(parent: Node3D, mesh: Mesh, mat: Material, at: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = at
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi

func _beam(parent: Node3D, a: Vector3, b: Vector3, thick: float, mat: Material) -> void:
	var bm := BoxMesh.new()
	bm.size = Vector3(a.distance_to(b), thick, thick)
	var x := (b - a).normalized()
	var z := x.cross(Vector3.UP).normalized()
	_part(parent, bm, mat, (a + b) * 0.5).basis = Basis(x, z.cross(x), z)

## One rising puff of steam from the ASSETS flipbook (vfx.steam); soft dot fallback.
func steam_puff(pos: Vector3, size: float = 0.9) -> void:
	if get_child_count() >= FX_SOFT:
		return
	if Foundry.on():
		Foundry.puff(self, pos, size * 1.5, 2.8, 0.0, Color(0.30, 0.31, 0.35, 0.34), 0.8, Vector3(0.18, 0, -0.06))
		return
	var frames := Mats.texs(Art.frame_textures("vfx.steam"))
	var f := _fx(pos, 1.6)
	var sp := Sprite3D.new()
	sp.texture = frames[0] if not frames.is_empty() else Mats.soft_dot_texture()
	sp.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	sp.shaded = false
	sp.modulate = Color(0.85, 0.88, 0.95, 0.0)
	sp.pixel_size = size / float(maxi(1, sp.texture.get_width()))
	sp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	f.add_child(sp)
	var drift := Vector3(randf_range(-0.2, 0.2), 0, randf_range(-0.2, 0.2))
	f.on_update = func(n: Fx, k: float, d: float) -> void:
		if not frames.is_empty():
			sp.texture = frames[mini(frames.size() - 1, int(k * frames.size()))]
		sp.modulate.a = 0.45 * sin(k * PI)
		sp.scale = Vector3.ONE * (0.7 + k * 1.2)
		n.position += (Vector3(0, 0.9, 0) + drift) * d

## Burn mark left on the street; fades slowly.
func scorch(pos: Vector3, size: float) -> void:
	if not ground_scorch:
		return
	var texs := Mats.texs(Art.textures("vfx.scorch"))
	if texs.is_empty():
		return
	_scorches = _scorches.filter(func(n): return is_instance_valid(n))
	while _scorches.size() >= MAX_SCORCH:
		(_scorches.pop_front() as Node).queue_free()
	var f := _fx(pos + Vector3(0, 0.02, 0), 18.0)
	_scorches.append(f)
	var sp := Sprite3D.new()
	sp.texture = texs[randi() % texs.size()]
	sp.axis = Vector3.AXIS_Y
	sp.shaded = true
	sp.modulate = Color(0.05, 0.04, 0.05, 0.85)
	sp.pixel_size = size * 1.6 / float(maxi(1, sp.texture.get_width()))
	sp.rotation.y = randf() * TAU
	sp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	f.add_child(sp)
	f.on_update = func(_n: Fx, k: float, _d: float) -> void:
		sp.modulate.a = 0.85 * (1.0 - maxf(0.0, k - 0.6) / 0.4)

# ------------------------------------------------------------------ explosions
func explosion(pos: Vector3, size: float = 1.0, tint: Color = Color(1.0, 0.55, 0.15)) -> void:
	if Foundry.on() and is_instance_valid(Foundry.world) and Foundry.world.havoc:
		Foundry.world.havoc.explosion(pos, size, tint, pos.y < 0.6)
		return
	var f := _fx(pos + Vector3(0, 0.3 * size, 0), 0.7 + size * 0.25)
	var fire := _billboard(f, Color(1.0, 0.75, 0.35, 1.0), size)
	var core := _billboard(f, Color(1.0, 0.95, 0.8, 1.0), size * 0.5)
	var neon := _billboard(f, Color(tint.r, tint.g, tint.b, 0.8), size * 1.4)
	var l := _flash_light(f, Color(1.0, 0.6, 0.25), 7.0 * size, 6.0 + 5.0 * size)
	# shockwave ring
	var ring := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = 0.9
	tm.outer_radius = 1.0
	tm.rings = 24
	tm.ring_segments = 4
	ring.mesh = tm
	var rm := StandardMaterial3D.new()
	rm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	rm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	rm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	rm.albedo_color = Mats.col(Color(tint.r, tint.g, tint.b, 1.0))
	ring.material_override = rm
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	f.add_child(ring)
	ring.position = Vector3(0, -0.25 * size, 0)
	f.on_update = func(_n: Fx, k: float, _d: float) -> void:
		var e := 1.0 - pow(1.0 - k, 3.0)
		fire.scale = Vector3.ONE * size * (0.8 + e * 2.0)
		core.scale = Vector3.ONE * size * (0.5 + e) * (1.0 - k)
		neon.scale = Vector3.ONE * size * (1.0 + e * 2.6)
		(fire.material_override as StandardMaterial3D).albedo_color = Mats.col(Color(1.0, lerpf(0.75, 0.25, k), lerpf(0.35, 0.05, k), 1.0 - k))
		(core.material_override as StandardMaterial3D).albedo_color.a = 1.0 - k
		(neon.material_override as StandardMaterial3D).albedo_color.a = 0.6 * (1.0 - k)
		var rs := 0.2 + e * 1.8 * size
		ring.scale = Vector3(rs, 0.25, rs)
		rm.albedo_color.a = (1.0 - k) * (1.0 - k) * 0.7
		if l:
			l.light_energy = 7.0 * size * (1.0 - k) * (1.0 - k)
	if Foundry.on():
		fire.visible = false
		neon.visible = false
		ring.visible = false
		Foundry.blast(self, pos, size)
	else:
		flipbook("vfx.fireball", pos + Vector3(0, 0.5 * size, 0), 2.0 * size, 0.6 + 0.2 * size, false, Color(1, 1, 1, 0.95))
		flipbook("vfx.flash", pos + Vector3(0, 0.6 * size, 0), 2.4 * size, 0.25, true, Color(1.0, 0.9, 0.7, 0.9))
		ground_flipbook("vfx.explosion", pos, 2.2 * size, 0.5 + 0.15 * size)
	scorch(pos, size)
	sparks(pos + Vector3(0, 0.3, 0), Color(1.0, 0.6, 0.2), int(28 * size * quality) + 4, 6.0 * size)
	sparks(pos + Vector3(0, 0.3, 0), tint, int(10 * size * quality) + 2, 4.0 * size)
	if not Foundry.on():
		smoke(pos, size)
	var d := Vector2(pos.x - focus.x, pos.z - focus.z).length()
	shake.emit(0.3 * size * clampf(1.2 - d / 28.0, 0.0, 1.0))

func smoke(pos: Vector3, size: float = 1.0) -> void:
	if saturated():
		return
	if Foundry.on():
		Foundry.puff(self, pos + Vector3(0, 0.4, 0), 1.9 * size, 2.4, 0.0, Color(0.06, 0.06, 0.07, 0.5), 0.7, Vector3(0.25, 0, -0.1))
		return
	var p := CPUParticles3D.new()
	p.one_shot = true
	p.amount = int(10 * quality * load_scale()) + 2
	p.lifetime = 2.2
	p.explosiveness = 0.9
	var q := QuadMesh.new()
	q.size = Vector2(0.9, 0.9) * size
	p.mesh = q
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.vertex_color_use_as_albedo = true
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.albedo_texture = Mats.soft_dot_texture()
	var smoke_tex := Mats.tex(Art.texture("vfx.smoke_soft"))
	if smoke_tex:
		m.albedo_texture = smoke_tex
	p.material_override = m
	p.direction = Vector3.UP
	p.spread = 40.0
	p.initial_velocity_min = 0.6
	p.initial_velocity_max = 1.6
	p.gravity = Vector3(0.3, 0.4, 0)
	p.damping_min = 0.5
	p.damping_max = 1.0
	p.scale_amount_min = 1.0
	p.scale_amount_max = 2.2
	var sc := Curve.new()
	sc.add_point(Vector2(0, 0.5))
	sc.add_point(Vector2(1, 1.6))
	p.scale_amount_curve = sc
	var g := Gradient.new()
	g.set_color(0, Color(0.25, 0.22, 0.24, 0.55))
	g.set_color(1, Color(0.1, 0.1, 0.14, 0.0))
	p.color_ramp = g
	add_child(p)
	p.global_position = pos + Vector3(0, 0.4, 0)
	p.emitting = true
	get_tree().create_timer(p.lifetime + 0.3).timeout.connect(p.queue_free)

# ------------------------------------------------------------------ feedback
func pulse(pos: Vector3, color: Color, radius: float = 1.0, life: float = 0.5) -> void:
	# Shared torus + one material per colour; fade via GeometryInstance3D.transparency.
	# Building a new mesh + material per call caused 80 ms frame spikes once every HQ
	# delivery pulsed (#33 item 5).
	if _pulse_mesh == null:
		_pulse_mesh = TorusMesh.new()
		_pulse_mesh.inner_radius = 0.92
		_pulse_mesh.outer_radius = 1.0
		_pulse_mesh.rings = 32
		_pulse_mesh.ring_segments = 4
	var key := color.to_html()
	if not _pulse_mats.has(key):
		var rm := StandardMaterial3D.new()
		rm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		rm.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		rm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		rm.albedo_color = Mats.col(color)
		_pulse_mats[key] = rm
	var f := _fx(pos + Vector3(0, 0.06, 0), life)
	var ring := MeshInstance3D.new()
	ring.mesh = _pulse_mesh
	ring.material_override = _pulse_mats[key]
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	f.add_child(ring)
	f.on_update = func(_n: Fx, k: float, _d: float) -> void:
		ring.scale = Vector3(1, 0.3, 1) * radius * (0.3 + k * 0.9)
		ring.transparency = k

## Command acknowledgement marker on the ground (move/attack/rally)
func click_marker(pos: Vector3, color: Color) -> void:
	pulse(pos, color, 0.6, 0.35)
	pulse(pos, color, 0.35, 0.25)

func arc(a: Vector3, b: Vector3, color: Color, life: float = 0.45) -> void:
	var f := _fx(Vector3.ZERO, life)
	var mi := MeshInstance3D.new()
	var im := ImmediateMesh.new()
	mi.mesh = im
	mi.material_override = Mats.glow(color, 3.0)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	f.add_child(mi)
	f.global_position = Vector3.ZERO
	f.on_update = func(_n: Fx, k: float, _d: float) -> void:
		im.clear_surfaces()
		if k > 0.95:
			return
		im.surface_begin(Mesh.PRIMITIVE_LINES)
		var prev := a
		var segs := 9
		for i in range(1, segs + 1):
			var t := float(i) / segs
			var p := a.lerp(b, t)
			if i < segs:
				p += Vector3(randf_range(-0.25, 0.25), randf_range(0.0, 0.35), randf_range(-0.25, 0.25))
			im.surface_add_vertex(prev)
			im.surface_add_vertex(p)
			prev = p
		im.surface_end()
	sparks(b + Vector3(0, 0.4, 0), color, 10, 2.5)

## Rising steam/drift puffs at a point (one-shot burst)
func steam_burst(pos: Vector3, amount: int = 8) -> void:
	amount = int(amount * quality * load_scale())
	if amount <= 0 or saturated():
		return
	var p := CPUParticles3D.new()
	p.one_shot = true
	p.amount = amount
	p.lifetime = 1.6
	p.explosiveness = 0.7
	var q := QuadMesh.new()
	q.size = Vector2(0.6, 0.6)
	p.mesh = q
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.vertex_color_use_as_albedo = true
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.albedo_texture = Mats.soft_dot_texture()
	p.material_override = m
	p.direction = Vector3.UP
	p.spread = 25.0
	p.initial_velocity_min = 1.0
	p.initial_velocity_max = 2.0
	p.gravity = Vector3(0, 0.2, 0)
	var g := Gradient.new()
	g.set_color(0, Color(0.8, 0.85, 0.9, 0.35))
	g.set_color(1, Color(0.6, 0.65, 0.75, 0.0))
	p.color_ramp = g
	add_child(p)
	p.global_position = pos
	p.emitting = true
	get_tree().create_timer(p.lifetime + 0.3).timeout.connect(p.queue_free)

# ------------------------------------------------------------------ ruleset v2 (#50)
const SWEEP_SHADER := preload("res://render/shaders/sweep.gdshader")

## Siege shell: a glowing round lobbed in a high arc over `flight` seconds with a smoke trail;
## it lands as a blast in the team colour, with a scorch. `b` is on the street.
func mortar(a: Vector3, b: Vector3, shell: Color, team: Color, flight: float) -> void:
	var dist := Vector2(b.x - a.x, b.z - a.z).length()
	var apex := 2.0 + dist * 0.3
	var f := _fx(a, maxf(0.1, flight))
	var core := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.11
	sm.height = 0.22
	sm.radial_segments = 8
	sm.rings = 4
	core.mesh = sm
	core.material_override = Mats.glow(shell.lerp(Color.WHITE, 0.4), 3.5)
	core.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	f.add_child(core)
	var halo := _billboard(f, Color(shell.r, shell.g, shell.b, 0.9), 0.9)
	var puff := [0.0]
	f.on_update = func(n: Fx, k: float, d: float) -> void:
		var q := a.lerp(b, k)
		q.y += 4.0 * apex * k * (1.0 - k)
		n.global_position = q
		halo.scale = Vector3.ONE * (0.8 + 0.15 * sin(n.age * 40.0))
		puff[0] += d
		if puff[0] > 0.06 and get_child_count() < FX_SOFT:
			puff[0] = 0.0
			_trail_puff(q)
	f.on_done = func(_n: Fx) -> void:
		explosion(b, 1.0, team)

func _trail_puff(pos: Vector3) -> void:
	var f := _fx(pos, 0.55)
	var b := _billboard(f, Color(0.8, 0.72, 0.6, 0.3), 0.3)
	f.on_update = func(_n: Fx, k: float, _d: float) -> void:
		b.scale = Vector3.ONE * (0.3 + k * 0.5)
		(b.material_override as StandardMaterial3D).albedo_color.a = 0.3 * (1.0 - k)

## Anti-armour charge: a fat hot-orange orb with a flickering team halo, fast and nearly flat;
## it bursts on the target with a flash, a ground ring and sparks.
func charge(a: Vector3, b: Vector3, team: Color) -> void:
	var f := _fx(a, clampf(a.distance_to(b) / 24.0, 0.08, 0.4))
	var core := _billboard(f, Color(1.0, 0.5, 0.15, 1.0), 0.55)
	_billboard(f, Color(1.0, 0.95, 0.8, 1.0), 0.25)
	var ring := _billboard(f, Color(team.r, team.g, team.b, 0.7), 0.8)
	f.on_update = func(n: Fx, k: float, _d: float) -> void:
		var q := a.lerp(b, k)
		q.y += sin(k * PI) * 0.25
		n.global_position = q
		core.scale = Vector3.ONE * 0.55 * (1.0 + 0.25 * sin(n.age * 50.0))
		ring.scale = Vector3.ONE * (0.6 + 0.3 * sin(n.age * 33.0))
	f.on_done = func(_n: Fx) -> void:
		impact(b, EntityVisual.CHARGE_COL, 1.0)
		pulse(Vector3(b.x, 0.0, b.z), EntityVisual.CHARGE_COL, 1.1, 0.35)
		flipbook("vfx.flash", b, 1.2, 0.2, true, Color(1.0, 0.7, 0.4, 0.9))

## Jammed building: white-cyan static crackling at a random spot over it.
func jam_static(pos: Vector3, fp: float, h: float) -> void:
	if saturated():
		return
	var q := pos + Vector3(randf_range(-0.4, 0.4) * fp, randf_range(0.3, 1.0) * h, randf_range(-0.4, 0.4) * fp)
	sparks(q, Color(0.7, 0.95, 1.0), 6, 2.2)
	var f := _fx(q, 0.12)
	var b := _billboard(f, Color(0.75, 0.95, 1.0, 0.9), 0.5 + 0.2 * fp)
	f.on_update = func(_n: Fx, k: float, _d: float) -> void:
		(b.material_override as StandardMaterial3D).albedo_color.a = (1.0 - k) * randf_range(0.4, 1.0)

## A mast changes hands: a column of light up the pylon, rings racing out over the capture
## radius, sparks off the crown.
func mast_flash(pos: Vector3, col: Color) -> void:
	pos.y = 0.0
	pulse(pos, col, 3.2, 0.9)
	pulse(pos, col, 2.0, 0.6)
	pulse(pos, Color.WHITE.lerp(col, 0.5), 1.2, 0.45)
	sparks(pos + Vector3(0, 3.4, 0), col, 20, 4.0)
	var f := _fx(pos, 0.9)
	var beam := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.25
	cm.bottom_radius = 0.5
	cm.height = 8.0
	cm.radial_segments = 12
	cm.rings = 1
	beam.mesh = cm
	var m := Mats.additive_unique(Color(col.r, col.g, col.b, 0.5), false)
	beam.material_override = m
	beam.position = Vector3(0, 4.0, 0)
	beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	f.add_child(beam)
	var l := _flash_light(f, col, 6.0, 9.0)
	if l:
		l.position = Vector3(0, 2.5, 0)
	f.on_update = func(_n: Fx, k: float, _d: float) -> void:
		m.albedo_color.a = 0.5 * (1.0 - k)
		beam.scale = Vector3(1.0 - k * 0.6, 1.0, 1.0 - k * 0.6)
		if l:
			l.light_energy = 6.0 * (1.0 - k)

## Suits HQ sweep: a radar circle of radius r on the street with a turning beam (sweep.gdshader).
## It stays up until finish() (WorldView calls it at the sweep's last tick), then fades.
class Sweep extends Node3D:
	var mat: ShaderMaterial
	var age := 0.0
	var out := -1.0
	func _process(delta: float) -> void:
		age += delta
		var a := clampf(age / 0.35, 0.0, 1.0)
		if out >= 0.0:
			out += delta
			a *= 1.0 - clampf(out / 0.6, 0.0, 1.0)
			if out >= 0.6:
				queue_free()
		mat.set_shader_parameter("t", age)
		mat.set_shader_parameter("fade", a)
	func finish() -> void:
		if out < 0.0:
			out = 0.0

func sweep(p: Vector3, r: float, col: Color) -> Node3D:
	var s := Sweep.new()
	s.mat = ShaderMaterial.new()
	s.mat.shader = SWEEP_SHADER
	s.mat.set_shader_parameter("color", Color(col.r, col.g, col.b, 1.0))
	s.mat.set_shader_parameter("fade", 0.0)
	var mi := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(r * 2.0, r * 2.0)
	mi.mesh = pm
	mi.material_override = s.mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	s.add_child(mi)
	add_child(s)
	s.global_position = Vector3(p.x, 0.06, p.z)
	pulse(Vector3(p.x, 0.0, p.z), col, r, 0.8)
	return s
