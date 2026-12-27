class_name Havoc
extends Node3D
## The violence of the new look (docs/new-look.md, "Fire and ruin"): shots, blasts, flying stone, fires that go on,
## wrecks, fallen soldiers and houses that break in stages and burn. It only draws what the sim's events report and
## what the entities' health says; nothing here is read by the sim, a replay or a model.
## Whatever there is much of (stones, sparks, tracers, flashes, fires) is one MultiMesh each and moves in its shader:
## a throw writes one instance and costs nothing afterwards. The oldest is reused first.

const CHUNKS := 1000
const SPARKS := 1400
const FLASHES := 160
const FIRES := 72
const PUFFS := 700
const WASHES := 96
const WRECKS := 30
const BODIES := 48
const HOT := Color(1.0, 0.62, 0.26)
const STONE := Color(0.10, 0.11, 0.13)
const IRON := Color(0.07, 0.065, 0.065)
const BRICK := Color(0.085, 0.052, 0.042)

var world: WorldView
var fx: Vfx
var now := 0.0
var _mats: Array = []               # all that follow the clock
var _chunks: MultiMesh
var _sparks: MultiMesh
var _flashes: MultiMesh
var _puffs: MultiMesh
var _washes: MultiMesh             # the light of shots and blasts on the street
var _fires: MultiMesh               # shared by flame, smoke and glow
var _at := {}                       # pool -> the next place in it
var _smoke: ShaderMaterial
var _later: Array = []              # [second, Callable], soonest first
var _gone := {}                     # entity id -> [its visual, frames left]: left the view, dead or only out of sight
var _lie: Array = []                # wrecks and bodies: {node, until, kind, y, low, fire}
var _ruins := {}                    # entity id or "house<n>" -> {heap, meshes, broken, want, wound, body, at, fires, ...}
var _rng := RandomNumberGenerator.new()

func setup(w: WorldView) -> void:
	world = w
	fx = w.vfx
	var cloud := _material(preload("res://render/foundry/puffs.gdshader"))
	cloud.set_shader_parameter("noise_tex", Foundry.noise())
	_puffs = _pool(PUFFS, QuadMesh.new(), cloud)
	var box := BoxMesh.new()
	box.size = Vector3(0.16, 0.10, 0.12)
	_chunks = _pool(CHUNKS, box, _material(preload("res://render/foundry/chunk.gdshader"), true))
	_sparks = _pool(SPARKS, QuadMesh.new(), _material(preload("res://render/foundry/spark.gdshader")))
	_flashes = _pool(FLASHES, _card(), _material(preload("res://render/foundry/flash.gdshader")))
	var glow := _material(preload("res://render/foundry/fireglow.gdshader"))
	glow.set_shader_parameter("relief_tex", load(Foundry.GROUND + "street_relief.webp"))
	Foundry.wet(glow)
	_fires = _pool(FIRES, QuadMesh.new(), glow)
	_washes = _pool(WASHES, QuadMesh.new(), glow)
	_smoke = _material(preload("res://render/foundry/smoke.gdshader"))
	_smoke.set_shader_parameter("noise_tex", Foundry.noise())
	var column := QuadMesh.new()
	column.subdivide_depth = 6
	var flame := _material(preload("res://render/foundry/blaze.gdshader"))
	flame.set_shader_parameter("noise_tex", Foundry.noise())
	_blaze = _pool(FIRES, QuadMesh.new(), flame)
	_column = _pool(FIRES, column, _smoke)

var _blaze: MultiMesh
var _column: MultiMesh

static func _card() -> QuadMesh:
	var q := QuadMesh.new()
	q.size = Vector2(2, 2)
	return q

func _material(shader: Shader, lit := false) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = shader
	if lit:
		world._register_fog(m)
	_mats.append(m)
	return m

func _pool(n: int, mesh: Mesh, mat: Material) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	mm.mesh = mesh
	mm.instance_count = n
	mm.visible_instance_count = 0
	var m := MultiMeshInstance3D.new()
	m.multimesh = mm
	m.material_override = mat
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	m.custom_aabb = AABB(Vector3(-32, -2, -32), Vector3(world.W + 64, 40, world.H + 64))
	add_child(m)
	return mm

func _put(mm: MultiMesh, where: Transform3D, c: Color, data: Color) -> int:
	var i: int = int(_at.get(mm, 0))
	_at[mm] = (i + 1) % mm.instance_count
	if mm.visible_instance_count < mm.instance_count:
		mm.visible_instance_count = maxi(mm.visible_instance_count, i + 1)
	mm.set_instance_transform(i, where)
	mm.set_instance_color(i, c)
	mm.set_instance_custom_data(i, data)
	return i

## One of everything far below the map, so that the first shot of a match does not make the picture stand still.
func warm(p: Vector3) -> Array:
	throw_stones(p, 2, 1.0, STONE)
	spray(p, HOT, 2, 1.0)
	flash(p, HOT, 1.0, 0.5)
	fire(p, 1.0, 0.3)
	puff(p, 1.0, 0.5, 1.0, IRON, Vector3.ZERO)
	ring(p, 1.0, HOT)
	var heap := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2.ONE
	heap.mesh = pm
	var m := ShaderMaterial.new()
	m.shader = preload("res://render/foundry/ruin.gdshader")
	heap.material_override = m
	add_child(heap)
	heap.global_position = p
	return [heap]

## What was to follow later does not: the warm-up is over (WorldView._prewarm).
func forget() -> void:
	_later.clear()

func later(seconds: float, what: Callable) -> void:
	_later.append([now + seconds, what])

func _process(delta: float) -> void:
	now += delta
	for m: ShaderMaterial in _mats:
		m.set_shader_parameter("now", now)
	if not _later.is_empty():
		var due: Array = []
		var i := 0
		while i < _later.size():
			if _later[i][0] <= now:
				due.append(_later[i][1])
				_later[i] = _later[-1]
				_later.pop_back()
			else:
				i += 1
		for c: Callable in due:
			c.call()
	for id in _gone.keys():
		_gone[id][1] -= 1
		if _gone[id][1] <= 0:
			(_gone[id][0] as Node).queue_free()
			_gone.erase(id)
	_age_wrecks(delta)
	_age_ruins(delta)

func sky(air: Color, flash: float) -> void:
	_smoke.set_shader_parameter("air", Vector3(air.r, air.g, air.b) * 1.4 + Vector3(0.024, 0.025, 0.031))
	_smoke.set_shader_parameter("flash", flash)

# ------------------------------------------------------------------ small things
## `n` pieces thrown up from `p` at up to `speed`; `heat` 0..1 lets them glow at first; `way` pushes them to one side.
func throw_stones(p: Vector3, n: int, speed: float, color: Color, heat := 0.0, size := 1.0, way := Vector3.ZERO) -> void:
	for i in int(ceil(n * clampf(fx.quality + 0.2, 0.4, 1.0))):
		var a := _rng.randf() * TAU
		var out := _rng.randf_range(0.15, 0.75)
		var v := (Vector3(cos(a) * out, _rng.randf_range(0.55, 1.15), sin(a) * out) + way) * speed * _rng.randf_range(0.45, 1.0)
		var s := size * _rng.randf_range(0.25, 0.95) * (1.0 if _rng.randf() < 0.85 else 1.7)
		var b := Basis.from_scale(Vector3(s, s * _rng.randf_range(0.6, 1.4), s * _rng.randf_range(0.7, 1.2)))
		var c := color * _rng.randf_range(0.5, 1.5)
		c.a = heat * _rng.randf() if _rng.randf() < 0.6 else 0.0
		_put(_chunks, Transform3D(b, p + Vector3(_rng.randf_range(-0.15, 0.15), 0.05, _rng.randf_range(-0.15, 0.15)) * size), c, Color(v.x, v.y, v.z, now))

## Sparks that fall and bounce. `way`: they fly mostly there.
func spray(p: Vector3, color: Color, n: int, speed: float, way := Vector3.ZERO, width := 0.030) -> void:
	for i in int(ceil(n * clampf(fx.quality, 0.35, 1.0))):
		var v := Vector3(_rng.randfn(), absf(_rng.randfn()) * 0.8 + 0.15, _rng.randfn()).normalized() * speed * _rng.randf_range(0.25, 1.0) + way * speed * _rng.randf_range(0.3, 1.0)
		var c := color.lerp(Color(1.0, 0.85, 0.55), _rng.randf() * 0.5) * _rng.randf_range(1.6, 4.0)
		c.a = _rng.randf_range(0.25, 0.85)
		_put(_sparks, Transform3D(Basis.from_scale(Vector3(width * _rng.randf_range(0.6, 1.3), 0.045, 2.0)), p), c, Color(v.x, v.y, v.z, now))

func flash(p: Vector3, color: Color, size: float, life := 0.09, star := 1.0) -> void:
	_put(_flashes, Transform3D(Basis.from_scale(Vector3.ONE * size), p), color, Color(now, life, _rng.randf() * TAU, star))

## Light that falls on the wet street for a moment, `reach` tiles far.
func wash(p: Vector3, color: Color, reach: float, life: float, power := 1.0) -> void:
	_put(_washes, Transform3D(Basis.from_scale(Vector3.ONE * reach), p), Color(color.r, color.g, color.b, power), Color(0, now, life, 1.0))

## One bullet's light from `a` to `b`; the answer is how long it flies.
func tracer(a: Vector3, b: Vector3, color: Color, speed: float, width := 0.05, long := 0.045, wait := 0.0) -> float:
	var way := b - a
	var life := way.length() / speed
	if life < 0.01:
		return 0.0
	var v := way / life
	var c := color
	c.a = life
	_put(_sparks, Transform3D(Basis.from_scale(Vector3(width, long, 1.0)), a), c, Color(v.x, v.y, v.z, now + wait))
	return life

## A fire that burns for `life` seconds and smokes for some more. The answer names it for `move` and `out`.
func fire(p: Vector3, size: float, life: float, power := 1.0) -> int:
	var c := Color(1, 1, 1, power)
	var d := Color(_rng.randf(), now, life, 0)
	var where := Transform3D(Basis.from_scale(Vector3.ONE * size), p)
	var i := _put(_fires, where, c, d)
	for mm: MultiMesh in [_blaze, _column]:
		_put(mm, where, c, d)
	_lit[i] = now
	return i

var _lit := {}                      # fire -> when it was lit, so that nobody moves a fire that is another's by now

func move(i: int, since: float, p: Vector3, size: float) -> void:
	if _lit.get(i, -1.0) != since:
		return
	for mm: MultiMesh in [_fires, _blaze, _column]:
		mm.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3.ONE * size), p))

## Lets a fire die within some seconds.
func out(i: int, since: float, seconds := 3.0) -> void:
	if _lit.get(i, -1.0) != since:
		return
	for mm: MultiMesh in [_fires, _blaze, _column]:
		var d := mm.get_instance_custom_data(i)
		d.b = minf(d.b, now - d.g + seconds)
		mm.set_instance_custom_data(i, d)

## One puff of fire, smoke or dust, see Foundry.puff.
func puff(p: Vector3, size: float, life: float, heat: float, tint: Color, way: Vector3, gas := Color(0, 0, 0, 0)) -> void:
	_put(_puffs, Transform3D(Basis(way, Vector3(size, gas.a, 0), Vector3(gas.r, gas.g, gas.b)), p), tint, Color(now, life, heat, _rng.randf() * 40.0))

func _dust(p: Vector3, size: float, n: int, life := 1.6) -> void:
	for i in maxi(1, int(n * fx.load_scale())):
		var a := TAU * (i + _rng.randf()) / n
		var d := Vector3(cos(a), 0, sin(a))
		Foundry.puff(fx, p + d * size * 0.35 + Vector3(0, 0.15, 0), size * _rng.randf_range(0.8, 1.3), life * _rng.randf_range(0.7, 1.2), 0.0,
			Color(0.10, 0.10, 0.115, 0.42), 0.25, d * size * _rng.randf_range(0.5, 1.1))

# ------------------------------------------------------------------ shots
## A burst from a rifle: tracers, hits that spark, and misses that go into the street behind.
func rifle(a: Vector3, b: Vector3, team: Color, shots := 4) -> void:
	var way := b - a
	var far := way.length()
	if far < 0.1:
		return
	var dir := way / far
	var side := dir.cross(Vector3.UP)
	shots = maxi(2, int(round(shots * clampf(fx.quality, 0.4, 1.0) * lerpf(0.6, 1.0, fx.load_scale()))))
	for i in shots:
		var wait := 0.065 * i
		var miss := _rng.randf() < 0.38
		var to := b + side * _rng.randf_range(-0.16, 0.16) + Vector3(0, _rng.randf_range(-0.12, 0.18), 0)
		if miss:
			to = b + dir * _rng.randf_range(0.5, 2.2) + side * _rng.randf_range(-0.8, 0.8)
			to.y = 0.03 if b.y < 2.0 else b.y + _rng.randf_range(-0.5, 0.5)
		var fly := tracer(a, to, (HOT.lerp(team, 0.45)) * 3.2, 34.0, 0.075, 0.034, wait)
		later(wait, func() -> void:
			flash(a + dir * 0.12, HOT * 1.7, _rng.randf_range(0.42, 0.64), 0.06)
			if i % 2 == 0:
				wash(a + dir * 0.5, HOT, 1.5, 0.09, 0.8))
		later(wait + fly, func() -> void:
			if miss and to.y < 0.1:
				spray(to, HOT, 3, 3.4, dir * 0.5)
				flash(to, HOT, 0.16, 0.06)
				if _rng.randf() < 0.5:
					throw_stones(to, 1, 2.2, STONE, 0.0, 0.5)
			else:
				spray(to, HOT, 3, 3.0, -dir * 0.35)
				flash(to, HOT.lerp(team, 0.3), 0.26, 0.07))

## A shell from a big gun: a flame out of the barrel, smoke, dust under it, a bright shell and a blast where it lands.
func cannon(a: Vector3, b: Vector3, team: Color, size := 1.0, trail := false) -> void:
	var way := b - a
	var far := way.length()
	if far < 0.1:
		return
	var dir := way / far
	var side := dir.cross(Vector3.UP)
	fx.muzzle(a, HOT, 1.7 * size)
	flash(a + dir * 0.25, HOT * 2.0, 1.25 * size, 0.10)
	wash(a + dir * 0.8, HOT, 2.8 * size, 0.14, 1.0)
	for k: float in [0.0, 1.0, -1.0]:                                  # one jet ahead and one to each side
		var jet := (dir + side * k * 1.1).normalized()
		tracer(a, a + jet * (1.5 if k == 0.0 else 0.8) * size, HOT * 5.0, 14.0, 0.34 * size, 0.09)
	Foundry.puff(fx, a + dir * 0.35, 1.25 * size, 1.1, 0.35, Color(0.17, 0.16, 0.155, 0.60), 0.6, dir * 1.3)
	Foundry.puff(fx, a + dir * 0.9, 0.95 * size, 0.9, 0.15, Color(0.15, 0.145, 0.14, 0.45), 0.5, dir * 2.2)
	spray(a, HOT, 7, 4.5, dir)
	if a.y < 2.0:
		_dust(Vector3(a.x, 0.0, a.z), 0.75 * size, 3, 0.9)
	var fly := tracer(a, b, HOT.lerp(Color.WHITE, 0.35) * 6.0, 26.0 if not trail else 15.0, 0.17 * size, 0.05)
	tracer(a, b, Color(team.r, team.g, team.b) * 2.0, 26.0 if not trail else 15.0, 0.34 * size, 0.085)
	if trail:                                                            # a rocket leaves its smoke in the air
		for i in 6:
			var k := (i + 0.5) / 6.0
			later(fly * k, func() -> void: Foundry.puff(fx, a.lerp(b, k), 0.42, 0.8, 0.25, Color(0.20, 0.20, 0.21, 0.5), 0.3))
	later(fly, func() -> void:
		explosion(b, 0.8 * size)
		spray(b, HOT, 14, 7.0, -dir * 0.6 + Vector3(0, 0.3, 0), 0.036)
		if _rng.randf() < 0.45:                                          # part of it glances off
			var off := (dir + side * _rng.randf_range(-0.7, 0.7) + Vector3(0, _rng.randf_range(0.15, 0.6), 0)).normalized()
			tracer(b, b + off * _rng.randf_range(2.5, 4.5), HOT * 4.0, 24.0, 0.09, 0.04))

## The blast of a shell, a bomb or a death. size 1 = a shell of the artillery.
func explosion(p: Vector3, size: float, tint := HOT, ground := true) -> void:
	if p.y < -1.0:                                                       # WorldView warms the effects up far below the map
		ground = false
	var foot := Vector3(p.x, p.y if not ground else 0.0, p.z)
	flash(p + Vector3(0, 0.35 * size, 0), Color(1.6, 1.0, 0.5), 2.5 * size, 0.13, 0.6)
	wash(foot, Color(1.0, 0.42, 0.13), 2.2 + 1.6 * size, 0.32 + 0.20 * size, 0.85)
	var f := fx._fx(foot + Vector3(0, 0.7 * size, 0), 0.35 + 0.25 * size)
	var l := fx._flash_light(f, Color(1.0, 0.62, 0.28), 4.6 * size, 3.4 + 2.7 * size)
	if l:
		f.on_update = func(_n: Vfx.Fx, k: float, _d: float) -> void:
			l.light_energy = 4.6 * size * (1.0 - k) * (1.0 - k)
	Foundry.blast(fx, foot, size)
	spray(foot + Vector3(0, 0.25, 0), HOT, int(20 * size) + 6, 5.0 + 3.0 * size, Vector3(0, 0.45, 0), 0.034)
	if tint != HOT:
		spray(foot + Vector3(0, 0.25, 0), tint, int(8 * size) + 2, 4.0 + 2.0 * size)
	if ground:
		throw_stones(foot, int(9 * size) + 3, 3.6 + 2.0 * size, STONE, 0.7, 0.55 + 0.35 * size)
		if size >= 0.7:
			_dust(foot, 1.25 * size, 5)
		if world.marks:
			world.marks.scorch(foot, 1.7 * size, clampf(size - 0.45, 0.0, 1.0), clampf(0.55 + size * 0.4, 0.0, 1.0))
		_shake_houses(foot, size)
	if size >= 1.2:
		ring(foot, 3.4 * size, HOT)
	if size >= 1.1 and p.y > -1.0:                                       # only the large ones move the picture
		var d := Vector2(p.x - fx.focus.x, p.z - fx.focus.z).length()
		fx.shake.emit(0.20 * size * clampf(1.2 - d / 24.0, 0.0, 1.0))

## The pressure of a large blast as it runs over the wet street.
func ring(p: Vector3, wide: float, tint: Color, life := 0.7) -> void:
	var f := fx._fx(p + Vector3(0, 0.07, 0), life)
	var m := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2.ONE * wide * 2.0
	m.mesh = pm
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if _shock == null:
		_shock = ShaderMaterial.new()
		_shock.shader = preload("res://render/foundry/shock.gdshader")
		_shock.set_shader_parameter("noise_tex", Foundry.noise())
	m.material_override = _shock
	m.set_instance_shader_parameter("team", Color(tint.r, tint.g, tint.b) * 0.55)
	f.add_child(m)
	f.on_update = func(_n: Vfx.Fx, k: float, _d: float) -> void:
		m.set_instance_shader_parameter("age", k)
var _shock: ShaderMaterial

## A hit on something: armor throws sparks and now and then a piece of itself.
func hit(v: EntityVisual, p: Vector3) -> void:
	if v == null or v._foundry == null:
		spray(p + Vector3(0, 0.5, 0), HOT, 3, 2.5)
		return
	if v.kind == "unit" and v._anim:
		spray(v.aim_world(), HOT, 3, 2.6)
		return
	var at := v.aim_world() + Vector3(_rng.randf_range(-0.4, 0.4), _rng.randf_range(0.0, 0.3), _rng.randf_range(-0.3, 0.3)) * v.footprint * 0.6
	spray(at, HOT, 6, 4.6, Vector3(0, 0.35, 0))
	flash(at, HOT, 0.35, 0.07)
	if _rng.randf() < 0.3:
		throw_stones(at, 1, 3.0, IRON, 1.0, 0.7)

# ------------------------------------------------------------------ the dead
## An entity has left the view. If its "death" comes with the same tick, its model becomes a wreck; else it was only lost.
func keep(id: int, v: EntityVisual) -> void:
	_gone[id] = [v, 3]

## "death" from the sim. `seen`: false = far from the picture, only what stays is drawn. True if this drew it.
func died(id: int, type: String, p: Vector3, team: Color, seen := true) -> bool:
	var v: EntityVisual = _gone[id][0] if _gone.has(id) else world.visuals.get(id)
	if v == null or v._foundry == null or not is_instance_valid(v._foundry):
		return false
	if v.kind == "building" and not type in ["turret", "bastion", "sensor"] and v._foundry_state.z > 90.0:
		_fall_down(id, v, team, seen)
		return true
	if v.kind == "building" and v._foundry_state.z <= 90.0:               # it was never finished
		return false
	if v._anim:
		_body(v, team, seen)
		return true
	_wreck(v, type, team, seen)
	return true

## A soldier is thrown over and stays lying for a while.
func _body(v: EntityVisual, team: Color, seen: bool) -> void:
	var n := v._foundry
	var p := v.global_position
	if v._anim:
		v._anim.pause()
	n.reparent(self)
	var a := _rng.randf() * TAU
	var axis := Vector3(cos(a), 0, sin(a))
	var from := n.global_transform
	var push := axis.cross(Vector3.UP) * _rng.randf_range(0.25, 0.8)
	if seen:
		spray(p + Vector3(0, 0.6, 0), HOT, 8, 3.5)
		spray(p + Vector3(0, 0.6, 0), team, 5, 3.0)
		flash(p + Vector3(0, 0.6, 0), HOT, 0.7, 0.09)
		Foundry.puff(fx, p + Vector3(0, 0.4, 0), 1.1, 0.9, 0.35, Color(0.08, 0.075, 0.08, 0.6), 0.5)
		throw_stones(p + Vector3(0, 0.5, 0), 3, 3.2, IRON, 0.4, 0.6)
		if world.marks:
			world.marks.scorch(p, 0.8, 0.0, 0.5)
	var life := 0.42 if seen else 0.01
	var tw := n.create_tween()
	tw.tween_method(func(k: float) -> void:
		var fall := pow(k, 1.6)
		n.global_transform = Transform3D(Basis(axis, 1.48 * fall) * from.basis, from.origin + push * k + Vector3(0, 0.7 * k * (1.0 - k) + 0.13 * fall, 0)), 0.0, 1.0, life)
	_lay_down({"node": n, "until": now + _rng.randf_range(13.0, 19.0), "kind": "body", "low": 0.0, "fire": -1})

## A vehicle or a gun tower: its turret is blown off, the hull burns out and stays.
func _wreck(v: EntityVisual, type: String, team: Color, seen: bool) -> void:
	var n := v._foundry
	var p := v.global_position
	var big: bool = v.kind == "building" or type in ["tank", "siege", "crawler", "bastion"]
	n.reparent(self)
	_char(n)
	var fires := v.take_fire()
	if fires[0] >= 0:
		out(fires[0], fires[1], 1.0)
	if v._turret and is_instance_valid(v._turret):
		_char(v._turret)
		v._turret.reparent(self)
		if seen:
			_fling(v._turret, Vector3(_rng.randf_range(-1.7, 1.7), _rng.randf_range(6.5, 9.0), _rng.randf_range(-1.2, 1.9)))
		else:
			v._turret.position += Vector3(_rng.randf_range(-1.2, 1.2), 0, 1.0)
			v._turret.position.y = 0.08
			_lay_down({"node": v._turret, "until": now + 40.0, "kind": "wreck", "low": 0.0, "fire": -1})
	if seen:
		explosion(p, 1.45 if big else 0.95, team)
		throw_stones(p + Vector3(0, 0.5, 0), 12 if big else 6, 6.0, IRON, 1.0, 1.1)
		if big and _rng.randf() < 0.7:                                  # what it carried goes up after it
			later(_rng.randf_range(0.35, 1.1), func() -> void:
				explosion(p + Vector3(0, 0.3, 0), 0.9, HOT)
				tracer(p + Vector3(0, 0.5, 0), p + Vector3(_rng.randf_range(-3, 3), 3.5, _rng.randf_range(-2, 2)), HOT * 4.0, 13.0, 0.10, 0.05)
				tracer(p + Vector3(0, 0.5, 0), p + Vector3(_rng.randf_range(-3, 3), 2.5, _rng.randf_range(-2, 2)), HOT * 4.0, 12.0, 0.10, 0.05))
		var from := n.global_transform
		var tilt := Basis(Vector3(_rng.randfn(), 0, _rng.randfn()).normalized(), _rng.randf_range(0.04, 0.16))
		n.create_tween().tween_method(func(k: float) -> void:
			n.global_transform = Transform3D(Basis.IDENTITY.slerp(tilt, k) * from.basis, from.origin + Vector3(0, 1.6 * k * (1.0 - k) - 0.04 * k, 0)), 0.0, 1.0, 0.38)
	var i := fire(p + Vector3(0, 0.35 if big else 0.25, 0), 0.95 if big else 0.65, _rng.randf_range(13.0, 20.0) if big else 9.0)
	_lay_down({"node": n, "until": now + (_rng.randf_range(38.0, 50.0) if big else 24.0), "kind": "wreck", "low": 0.0, "fire": i})

## Black, lamps out, embers in the cracks.
func _char(n: Node) -> void:
	for m: MeshInstance3D in n.find_children("*", "MeshInstance3D", true, false) + ([n] if n is MeshInstance3D else []):
		m.set_instance_shader_parameter("hurt", 1.2)
		m.set_instance_shader_parameter("lit", 0.0)

## A turret, a mast or a sign flies, turns over, comes down and stays.
func _fling(n: Node3D, v: Vector3, stays := 40.0) -> void:
	var from := n.global_transform
	var spin := Vector3(_rng.randfn(), _rng.randfn() * 0.4, _rng.randfn()).normalized()
	var rate := _rng.randf_range(4.0, 8.0)
	var lands := (v.y + sqrt(v.y * v.y + 2.0 * 11.0 * maxf(from.origin.y, 0.05))) / 11.0
	var trail := [0.0]
	var tw := n.create_tween()
	tw.tween_method(func(t: float) -> void:
		n.global_transform = Transform3D(Basis(spin, rate * t) * from.basis, from.origin + v * t - Vector3(0, 5.5 * t * t, 0))
		if t - trail[0] > 0.07:
			trail[0] = t
			Foundry.puff(fx, n.global_position, 0.55, 0.8, 0.8, Color(0.07, 0.065, 0.065, 0.5), 0.3), 0.0, lands, lands)
	tw.tween_callback(func() -> void:
		n.global_position.y = 0.10
		var p := n.global_position
		spray(p, HOT, 14, 4.5)
		throw_stones(p, 5, 3.0, STONE)
		_dust(p, 0.8, 3, 1.0)
		if stays > 20.0:
			fire(p, 0.55, 8.0))
	_lay_down({"node": n, "until": now + stays, "kind": "wreck", "low": 0.0, "fire": -1})

func _lay_down(q: Dictionary) -> void:
	_lie.append(q)
	var kind := str(q.kind)
	var same := _lie.filter(func(o: Dictionary) -> bool: return o.kind == kind)
	if same.size() > (BODIES if kind == "body" else WRECKS):
		same[0].until = minf(same[0].until, now)

var _look := 0.0
func _age_wrecks(delta: float) -> void:
	_look -= delta
	var check := _look <= 0.0
	if check:
		_look = 0.3
	var by := {}                          # tile -> who stands there
	if check and not _lie.is_empty():
		for id in world.visuals:
			var v: EntityVisual = world.visuals[id]
			if v.kind == "building":
				var h := v.footprint * 0.5
				for y in range(floori(v.position.z - h), ceili(v.position.z + h)):
					for x in range(floori(v.position.x - h), ceili(v.position.x + h)):
						by[Vector2i(x, y)] = 2
			elif v.kind == "resource" and v.type == "wreck":
				by[Vector2i(floori(v.position.x), floori(v.position.z))] = 2
			elif v.kind == "unit" and not v.flying:
				by.get_or_add(Vector2i(floori(v.position.x), floori(v.position.z)), 1)
	for q: Dictionary in _lie.duplicate():
		var n: Node3D = q.node
		if not is_instance_valid(n):
			_lie.erase(q)
			continue
		if check and q.kind == "wreck" and now < float(q.until):
			match int(by.get(Vector2i(floori(n.position.x), floori(n.position.z)), 0)):
				2: q.until = now                                            # a new building, or a wreck of the sim's own (Breakers)
				1 when q.low == 0.0:
					q.low = 0.22                                            # driven over: pressed into the street
					q["press"] = 0.0
		if q.has("press") and float(q.press) < 1.0:
			var step := minf(delta * 2.5, 1.0 - float(q.press))
			q.press = float(q.press) + step
			n.position.y -= float(q.low) * step
		if now > float(q.until):
			n.position.y -= delta * 0.35
			if now > float(q.until) + 3.0:
				n.queue_free()
				_lie.erase(q)

# ------------------------------------------------------------------ houses
const STAGES := [[0.70, 0.13], [0.45, 0.27], [0.22, 0.42]]      # health below, how far broken

## A building of a side breaks with its health. EntityVisual asks a few times a second.
func wear(v: EntityVisual, health: float) -> void:
	var stage := 0
	for s: Array in STAGES:
		if health < float(s[0]):
			stage += 1
	var r: Dictionary = _ruins.get(v.id, {})
	if stage == 0 and r.is_empty():
		return
	if r.is_empty():
		var id := v.model_id
		r = _ruin(v.id, id, v._foundry, v._foundry.find_children("*", "MeshInstance3D", true, false))
		if r.is_empty():
			return
		r["movers"] = v._movers.map(func(q: Array) -> Node3D: return q[0])
	if stage > int(r.stage):
		r.want = STAGES[stage - 1][1]
		_crack(r, stage)
	elif stage < int(r.stage):                                        # repaired
		r.want = STAGES[stage - 1][1] if stage > 0 else 0.0
		for f: Array in r.fires:
			out(f[0], f[1])
		r.fires.clear()
	r.stage = stage

func _ruin(key: Variant, id: String, model: Node3D, meshes: Array) -> Dictionary:
	var facts := Foundry.facts(id)
	if not facts.has("roof"):
		return {}
	var size := Models.v3(facts.size)
	var k := model.global_transform.basis.get_scale()
	var body := Vector3(size.x * k.x, size.y * k.y * float(facts.eaves), size.z * k.z)
	var img := Image.create(14, 14, false, Image.FORMAT_R8)
	for i in 196:
		var c := str(facts.roof).unicode_at(i)
		var h := (c - 48 if c < 58 else c - 87) / 35.0 / maxf(float(facts.eaves), 0.05)
		img.set_pixel(i % 14, i / 14, Color(minf(h, 1.0), 0, 0))
	var heap := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2.ONE
	pm.subdivide_width = 27
	pm.subdivide_depth = 27
	heap.mesh = pm
	var m := ShaderMaterial.new()
	m.shader = preload("res://render/foundry/ruin.gdshader")
	m.set_shader_parameter("noise_tex", Foundry.noise())
	m.set_shader_parameter("roof_tex", ImageTexture.create_from_image(img))
	m.set_shader_parameter("body", body)
	world._register_fog(m)
	heap.material_override = m
	heap.custom_aabb = AABB(Vector3(-body.x, -0.5, -body.z), Vector3(body.x * 2.0, body.y * 2.0 + 1.0, body.z * 2.0))
	heap.position = Vector3(model.global_position.x, 0.01, model.global_position.z)
	add_child(heap)
	# the wound looks toward the camera's side, where it is seen
	var wound := fposmod(_rng.randf_range(-0.10, 0.60), 1.0)
	m.set_shader_parameter("wound", wound)
	var r := {"heap": heap, "mat": m, "meshes": meshes, "model": model, "broken": 0.0, "want": 0.0, "wound": wound, "body": body,
		"at": heap.position, "stood": model.global_position, "fires": [], "stage": 0, "until": INF, "movers": [], "speed": 0.55}
	for q: MeshInstance3D in meshes:
		q.set_instance_shader_parameter("wound", wound)
	_ruins[key] = r
	return r

## A place on the broken side, near the line where it broke.
func _edge_of(r: Dictionary, spread := 0.5) -> Vector3:
	var a := float(r.wound) * TAU + _rng.randf_range(-1.0, 1.0)
	var d := Vector2(cos(a), sin(a)) * _rng.randf_range(0.12, spread)
	var h := maxf(1.0 - float(r.want) * 1.5, 0.12)
	return (r.at as Vector3) + Vector3(clampf(d.x, -0.42, 0.42) * r.body.x, h * r.body.y, clampf(d.y, -0.42, 0.42) * r.body.z)

## Part of a house comes down: dust, bricks over the street, and a new fire in the gap.
func _crack(r: Dictionary, stage: int, power := 1.0) -> void:
	var p := _edge_of(r, 0.45)
	var away := Vector3(cos(float(r.wound) * TAU), 0.15, sin(float(r.wound) * TAU))
	throw_stones(p, int((12 + 7 * stage) * power), 4.2, BRICK, 0.6, 0.95, away * 0.4)
	spray(p, HOT, int(22 * power), 5.5, away * 0.4)
	flash(p, HOT * 1.6, 1.7, 0.13, 0.7)
	Foundry.blast(fx, p - Vector3(0, 0.3, 0), 0.9)
	_dust(Vector3(p.x, 0, p.z) + away * 0.5, 1.5, 5, 2.4)
	r.fires.append(_burning(p - Vector3(0, 0.25, 0), 0.62 + 0.18 * stage, 1e6 if r.until == INF and not r.has("house") else 40.0))
	if stage >= 2:
		var q := _edge_of(r, 0.35)
		r.fires.append(_burning(q - Vector3(0, 0.25, 0), 0.8, 1e6 if not r.has("house") else 34.0))
		for mv: Node3D in r.movers:                                    # fans, masts and dishes come off the roof
			if is_instance_valid(mv) and mv.visible:
				mv.reparent(self)
				_char(mv)
				_fling(mv, away * _rng.randf_range(1.2, 2.4) + Vector3(0, _rng.randf_range(2.5, 4.5), 0), 30.0)
		r.movers = []

func _burning(p: Vector3, size: float, life: float) -> Array:
	var i := fire(p, size, life)
	return [i, _lit[i], p, size]

## The Caravan's houses get up and walk: their broken roof and its fires go with them.
func _follow(r: Dictionary) -> void:
	var p := (r.model as Node3D).global_position
	var by := p - (r.stood as Vector3)
	if by.length_squared() < 0.000001:
		return
	r.stood = p
	(r.heap as Node3D).position += by
	r.at = (r.at as Vector3) + by
	for f: Array in r.fires:
		f[2] = (f[2] as Vector3) + by
		move(f[0], f[1], f[2], f[3])

## It falls: one blast after another from the wound to the far side, the walls go down into their own dust, the heap burns on.
func _fall_down(id: int, v: EntityVisual, team: Color, seen: bool) -> void:
	var r: Dictionary = _ruins.get(id, {})
	if r.is_empty():
		r = _ruin(id, v.model_id, v._foundry, v._foundry.find_children("*", "MeshInstance3D", true, false))
		if r.is_empty():
			_wreck(v, v.type, team, seen)
			return
		r["movers"] = v._movers.map(func(q: Array) -> Node3D: return q[0])
	v._foundry.reparent(self)
	for m: MeshInstance3D in r.meshes:
		if is_instance_valid(m):
			m.set_instance_shader_parameter("lit", 0.0)
			m.set_instance_shader_parameter("hurt", 1.0)
	var big: bool = v.type == "hq"
	var long := 2.7 if big else 1.5
	r.stage = 3
	r.want = 1.0
	r.speed = (1.0 - float(r.broken)) / long if seen else 100.0
	r.until = now + (90.0 if big else 65.0)
	var body: Vector3 = r.body
	for f: Array in r.fires:
		out(f[0], f[1], 6.0)
	r.fires.clear()
	var at: Vector3 = r.at
	if seen:
		for mv: Node3D in r.movers:
			if is_instance_valid(mv) and mv.visible:
				mv.reparent(self)
				_char(mv)
				_fling(mv, Vector3(_rng.randf_range(-2.5, 2.5), _rng.randf_range(4.0, 6.5), _rng.randf_range(0.0, 2.5)), 30.0)
		var blasts := 7 if big else 3
		for i in blasts:
			var k := float(i) / blasts
			later(k * long + _rng.randf_range(0.0, 0.12), func() -> void:
				var side := Vector2(cos(float(r.wound) * TAU), sin(float(r.wound) * TAU)) * lerpf(0.38, -0.38, k) + Vector2(_rng.randf_range(-0.25, 0.25), _rng.randf_range(-0.25, 0.25))
				var p := at + Vector3(side.x * body.x, body.y * lerpf(0.75, 0.15, k), side.y * body.z)
				explosion(p, _rng.randf_range(1.0, 1.4) * (1.25 if big else 1.0), team, false)
				throw_stones(p, 18, 5.5, BRICK, 0.8, 1.05)
				_dust(Vector3(p.x, 0.0, at.z + body.z * 0.5), 1.7, 4, 2.6))
		later(long * 0.9, func() -> void:
			explosion(at + Vector3(0, 0.2, 0), 3.0 if big else 2.0, team)
			ring(at, 9.0 if big else 5.5, team, 1.3)
			throw_stones(at + Vector3(0, 0.4, 0), 60 if big else 30, 8.0 if big else 6.5, BRICK, 0.9, 1.15)
			_dust(at, body.x * 0.9, 12, 3.4)
			fx.shake.emit(0.5 if big else 0.25))
	if world.marks:
		world.marks.scorch(at, body.x * 1.7, 1.0)
	var n := 4 if big else 2                                             # each a fire of its own, not one blaze
	for i in n:
		var a := TAU * (i + _rng.randf_range(0.0, 0.5)) / n
		var p := at + Vector3(cos(a) * body.x * 0.32, 0.22, sin(a) * body.z * 0.32)
		later(long * _rng.randf_range(0.5, 0.95) if seen else 0.0, func() -> void:
			fire(p, _rng.randf_range(0.95, 1.5) * (1.2 if big else 1.0), _rng.randf_range(28.0, 48.0) * (1.4 if big else 1.0)))
	v._foundry = null

func _age_ruins(delta: float) -> void:
	for key in _ruins.keys():
		var r: Dictionary = _ruins[key]
		if not is_instance_valid(r.heap):
			_ruins.erase(key)
			continue
		if not is_instance_valid(r.model):                             # the building is gone from sight without having fallen
			if r.until == INF:
				for f: Array in r.fires:
					out(f[0], f[1], 1.0)
				(r.heap as Node).queue_free()
				_ruins.erase(key)
				continue
		if not is_equal_approx(float(r.broken), float(r.want)):
			r.broken = move_toward(float(r.broken), float(r.want), delta * float(r.speed))
			(r.mat as ShaderMaterial).set_shader_parameter("broken", r.broken)
			for m: Variant in r.meshes:
				if is_instance_valid(m):
					(m as MeshInstance3D).set_instance_shader_parameter("broken", r.broken)
		if r.until == INF:
			_follow(r)
			continue
		if _look > 0.27 and now < float(r.until):                      # somebody builds there again
			for id in world.visuals:
				var v: EntityVisual = world.visuals[id]
				if v.kind == "building" and id != key and absf(v.position.x - r.at.x) < (v.footprint + r.body.x) * 0.45 and absf(v.position.z - r.at.z) < (v.footprint + r.body.z) * 0.45:
					r.until = now
		(r.mat as ShaderMaterial).set_shader_parameter("ember", clampf((float(r.until) - now) / 50.0, 0.15, 1.0))
		if now > float(r.until):
			(r.heap as Node3D).position.y -= delta * 0.22
			if is_instance_valid(r.model):
				(r.model as Node3D).position.y -= delta * 0.22
			if now > float(r.until) + 4.0:
				(r.heap as Node).queue_free()
				if is_instance_valid(r.model):
					(r.model as Node).queue_free()
				_ruins.erase(key)

## The city's own houses are not part of the game's rules, but a shell that bursts at their wall breaks it all the same.
func _shake_houses(p: Vector3, size: float) -> void:
	if size < 0.6:
		return
	for i in world._blocks.size():
		var b: Dictionary = world._blocks[i]
		if not b.has("model"):
			continue
		var box: AABB = b.box
		var d := Vector2(maxf(maxf(box.position.x - p.x, p.x - box.end.x), 0.0), maxf(maxf(box.position.z - p.z, p.z - box.end.z), 0.0)).length()
		if d > 0.5 + 0.55 * size:
			continue
		b["hits"] = float(b.get("hits", 0.0)) + size * size
		var stage := 0
		for need: float in [2.0, 6.0, 13.0]:
			if float(b.hits) >= need:
				stage += 1
		var key := "house%d" % i
		var r: Dictionary = _ruins.get(key, {})
		if stage == 0:
			spray(Vector3(clampf(p.x, box.position.x, box.end.x), _rng.randf_range(0.4, box.size.y), clampf(p.z, box.position.z, box.end.z)), HOT, 6, 3.5)
			continue
		if r.is_empty():
			r = _ruin(key, str(b.id), b.model, b.meshes)
			if r.is_empty():
				continue
			r["house"] = true
			var c := box.get_center()                                     # broken where it was hit
			r.wound = fposmod(atan2(p.z - c.z, p.x - c.x) / TAU, 1.0)
			(r.mat as ShaderMaterial).set_shader_parameter("wound", r.wound)
			for m: MeshInstance3D in r.meshes:
				m.set_instance_shader_parameter("wound", r.wound)
			r["movers"] = b.get("sign", [])
		if stage > int(r.stage):
			r.stage = stage
			r.want = [0.0, 0.16, 0.30, 0.46][stage]
			for m: MeshInstance3D in r.meshes:                              # nobody is home any more
				m.set_instance_shader_parameter("lit", 0.25 if stage == 1 else 0.0)
			_crack(r, stage, 1.3)
