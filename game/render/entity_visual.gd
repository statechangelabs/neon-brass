class_name EntityVisual
extends Node3D
## One sim entity drawn in 3D: a CC0 model if art_manifest.json maps "model.unit.<type>[.<faction>]"
## / "model.building.<type>[.<faction>]" / "model.resource.<type>" (#16, see Models), else the
## procedural neon-steampunk primitives (also the fallback when a model file is missing).

var id: int = -1
var kind: String = ""
var type: String = ""
var owner_id: int = -1
var faction: String = ""
var data: Dictionary = {}
var footprint: float = 1.0      # tiles across (buildings) / radius*2 (units)
var height: float = 1.0         # for health bar placement
var selected := false
var last_known := false         # enemy building remembered under fog

var _prev := Vector3.ZERO
var _cur := Vector3.ZERO
var _facing := 0.0
var _turret: Node3D
var _body: Node3D
var _ring: MeshInstance3D
var _scaffold: Node3D
var _carry: MeshInstance3D
var _model_root: Node3D
var _t := 0.0
var _recoil := 0.0
var _team: Color
var ring_corners := 0           # shape of the ring under a unit (WorldView.team_shape); set before setup
var _flash := 0.0
var _dim_mat: StandardMaterial3D
var _lit := true                # building glow parts on (off while under construction / remembered)
var _anim: AnimationPlayer      # skinned model (units): idle / move / work / attack clips
var _clips := {}                # role -> animation name
## GL Compatibility re-skins every animated character each frame (transform feedback, ~0.4 ms
## per character on Apple GL): there the rigid Mini Characters become per-bone static parts.
static var _rim_cache := {}     # manifest `rim` variants of the team rim material
static var _rigid_anim := RenderingServer.get_current_rendering_method() == "gl_compatibility"
var _glow_surfs: Array = []     # [[MeshInstance3D, surface, glow material]] team/emit model surfaces
var _stride := 0.0              # tiles covered by one walk-clip cycle (manifest), 0 = fixed rate
var _shot_clip := false         # the attack clip is one shot's recoil, restarted by on_fire
var _legs: Array = []           # walker leg nodes (manifest `legs`), swung in code while moving
var _leg_spec := {}
var _leg_phase := 0.0
var _leg_amp := 0.0
var _muzzle: Variant = null     # Vector3 in _turret space (model "Muzzle" marker), else null

## Carried brass: an orange crate on top of the pack, energy ~1 so it reads as orange, not white.
const CARRY_COL := Color(1.0, 0.45, 0.1)
const CARRY_ENERGY := 1.15

func setup(e: Dictionary, fac: String, fp: float) -> void:
	id = int(e.id)
	kind = str(e.kind)
	type = str(e.type)
	owner_id = int(e.get("owner", -1))
	faction = fac
	footprint = fp
	_team = Art.team_color(owner_id)
	_model_root = Node3D.new()
	add_child(_model_root)
	if type == "wreck":
		data = e   # what it was
	match kind:
		"unit":
			if type == "airship" and Airship.has("airship_" + faction):
				_build_airship()
			elif type in V2_UNITS:
				if type == "mech":
					data = e   # the model is drawn from the mech's loadout
				_build_v2_unit()
			elif not _build_unit_model():
				if not (Art.use_unit_sprites and _build_unit_sprite()):
					_build_unit()
		"building":
			if type in GameData.Decoys.TYPES:
				_build_sheet_metal()
			elif type in V2_BUILDINGS and not Foundry.has("%s_%s" % [type, faction]):
				_build_v2_building()
			elif not _build_building_model():
				_build_building()
			_build_scaffold()
		"mast":
			_build_mast()
		"resource" when type == "wreck":
			_build_wreck()
		_:
			if not _build_resource_model():
				if not _build_resource_sprite():
					_build_resource()
	if kind == "unit" and Look.on("discs"):
		# look (#49): the contact-shadow quad grounds the unit, so its parts skip the moon
		# shadow pass (about 450 draws in the stress replay)
		for gi in find_children("*", "GeometryInstance3D", true, false):
			(gi as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_build_light(GameData.light_radius(type, faction))
	if kind == "building" and str(GameData.stat(type, faction, "ability", "")) == "walk":
		_build_walk()
	_build_ring()
	if _ring:
		_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_cur = _to_world(e)
	_prev = _cur
	position = _cur
	update_from(e)

func _to_world(e: Dictionary) -> Vector3:
	return Vector3(float(e.x), 0.0, float(e.y))

func update_from(e: Dictionary) -> void:
	if kind == "resource" and data.get("amount") == e.get("amount") and _t > 0.0:      # ore that nobody digs
		data = e
		return
	data = e
	_prev = position - Vector3(drift.x, 0, drift.y)
	_cur = _to_world(e)
	if resting:
		_prev = _cur
		position = _cur
	if kind == "unit":
		_facing = float(e.get("facing", _facing))
	elif type == GameData.Decoys.TANK:
		# The exposed shell's barrel was modelled along -X.
		_model_root.rotation.y = PI - float(e.facing)
	if _light or lit_radius > 0.0:
		var on := bool(e.get("lit", true)) and float(e.get("progress", 1.0)) >= 1.0 and not last_known
		lit_on = on
		if _light:
			_light.visible = on
		if _lantern:
			_lantern.visible = on
	if _carry:
		var c := int(e.get("carrying", 0))
		_carry.visible = c > 0
		if c > 0:
			_carry.scale = Vector3.ONE * lerpf(0.7, 1.0, clampf(c / 10.0, 0.0, 1.0))
	if kind == "building" and _scaffold:
		var p := float(e.get("progress", 1.0))
		_scaffold.visible = p < 1.0
		if _foundry == null:   # the new look builds from the ground up instead of squeezing
			_model_root.scale = Vector3(1, clampf(0.15 + 0.85 * p, 0.15, 1.0), 1)
		var lit := p >= 0.9
		if lit != _lit:
			_lit = lit
			_apply_glow()
		var bp := _scaffold.get_node_or_null("buildplane")
		if bp:
			bp.position.y = 0.1 + height * clampf(0.15 + 0.85 * p, 0.15, 1.0)
	if airship and bool(e.get("burning", false)):
		airship.ignite()
	if kind == "mast":
		_update_mast()
	if kind == "building":
		# v2 view() carries `jammed: true` only while the jam lasts; jam events (WorldView)
		# cover a jam whose view flag isn't there yet. v1 views never have it.
		_view_jammed = bool(e.get("jammed", false))
		jammed = _view_jammed or jam_event
	if kind == "resource":
		var amt := float(e.get("amount", 3000))
		if has_meta("sprite"):
			var stages: Array = get_meta("stages")
			if stages.size() > 1:
				var i := clampi(int((1.0 - clampf(amt / 3000.0, 0.0, 1.0)) * stages.size()), 0, stages.size() - 1)
				(get_meta("sprite") as Sprite3D).texture = Mats.tex(Art.res(stages[i]))
		else:
			var s := clampf(0.45 + amt / 4000.0, 0.45, 1.2)
			_model_root.scale = Vector3(s, s, s)

var drift_to := Vector2.ZERO    # where Crowd wants it, from its real place
var resting := false            # out of the picture: it only keeps its place, see WorldView.near

## Out of the picture nothing of it moves but its place, and that once a tick.
func rest() -> void:
	resting = true
	drift = Vector2.ZERO
	drift_to = Vector2.ZERO
	position = _cur
	if _anim:
		_anim.active = false
	if _fire[0] >= 0 and is_instance_valid(Foundry.world) and Foundry.world.havoc:
		Foundry.world.havoc.out(_fire[0], _fire[1], 0.1)
		_fire = [-1, 0.0]

func wake() -> void:
	resting = false
	if _anim:
		_anim.active = true
	if _model_root and kind == "unit":
		_model_root.rotation.y = -_facing

var drift := Vector2.ZERO       # how far from its real place it is drawn, so that a crowd can be read (Crowd)

func interpolate(alpha: float, delta: float, target_pos: Variant) -> void:
	_t += delta
	position = _prev.lerp(_cur, clampf(alpha, 0.0, 1.0)) + Vector3(drift.x, 0, drift.y)
	if kind == "unit":
		var want := -_facing
		_model_root.rotation.y = lerp_angle(_model_root.rotation.y, want, minf(1.0, delta * 12.0))
		var st := str(data.get("state", "idle"))
		if _anim:
			_animate(st)
		elif airship:
			pass   # it moves by itself, see Airship
		elif flying:
			_fly(delta)
		elif _body:
			var bob := 0.0
			var moving := _prev.distance_squared_to(_cur) > 0.0001
			var heavy := type == "tank" or type == "siege"
			if moving and (st == "moving" or st == "gathering"):
				bob = abs(sin(_t * (14.0 if not heavy else 6.0))) * (0.05 if not heavy else 0.02)
			_body.position.y = bob
			if type == "worker":
				var nod := 0.0
				if st == "building":
					nod = sin(_t * 10.0) * 0.15           # hammering
				elif st == "gathering" and not moving and int(data.get("carrying", 0)) == 0:
					nod = sin(_t * 6.0) * 0.12            # mining
				_body.rotation.z = nod
		if not _legs.is_empty():
			_walk_legs(delta)
		if _saw or not _jaws.is_empty():
			_tools(delta)
		if _turret and target_pos is Vector3:
			var d: Vector3 = target_pos - global_position
			if d.length() > 0.1:
				var ang := atan2(-d.z, d.x) - _model_root.rotation.y
				_turret.rotation.y = lerp_angle(_turret.rotation.y, ang, minf(1.0, delta * 8.0))
		if _recoil > 0.0:
			_recoil = maxf(0.0, _recoil - delta * 5.0)
			if _body:
				_body.position.x = -_recoil * 0.12
	elif kind == "building" and _turret:
		_aim_turret(delta, target_pos)
	if kind == "building" and _foundry:
		_foundry_tick(delta)
	elif _foundry and _anim == null and not airship:
		_burn_tick()
	if kind == "building" and (jammed or _jam_shown):
		_jam_flicker()
	if _shade:
		_walk(delta)
	if _cap_mat:
		_mast_pulse()
	if _ping:
		_sensor_tick()
	if _ring:
		_ring.visible = selected
		if selected:
			var s := 1.0 + sin(_t * 5.0) * 0.04
			_ring.scale = Vector3(s, 1, s)

func _process(delta: float) -> void:
	if _spin and not last_known:
		_spin.rotation.y += delta * 0.8

## Code-driven walk of a rigid-legged unit: the legs swing in opposite phase about their hips
## at a rate set by the real speed (capped), and settle when it stops.
func _walk_legs(delta: float) -> void:
	var speed := _prev.distance_to(_cur) * Sim.TICKS_PER_SEC
	var moving := speed > 0.05
	var rate := minf(speed / maxf(float(_leg_spec.get("stride", 1.0)), 0.01), float(_leg_spec.get("max_rate", 2.4)))
	_leg_amp = move_toward(_leg_amp, 1.0 if moving else 0.0, delta * 6.0)
	if moving:
		_leg_phase = fmod(_leg_phase + rate * TAU * delta, TAU)
	var a := deg_to_rad(float(_leg_spec.get("swing", 25.0))) * _leg_amp
	for i in _legs.size():
		var leg: Node3D = _legs[i]
		leg.rotation[int(_leg_spec.get("axis", 2))] = sin(_leg_phase + PI * i) * a
	if _body:
		_body.position.y = absf(cos(_leg_phase)) * 0.035 * _leg_amp

var _fired := -9.0              # when it last shot, sawed or bit
var _saw: Node3D                # the blade of a Cutter's saw
var _saw_speed := 3.0
var _jaws: Array = []           # a Crusher's: left, right

## Saws run faster and jaws snap shut when they strike; at rest a saw idles and jaws breathe.
func _tools(delta: float) -> void:
	var since := _t - _fired
	if _saw:
		_saw_speed = move_toward(_saw_speed, 36.0 if since < 1.0 else 3.0, delta * (120.0 if since < 1.0 else 24.0))
		_saw.rotation.z -= _saw_speed * delta
	if _jaws.size() == 2:
		var shut := clampf(since / 0.10, 0.0, 1.0) * (1.0 - smoothstep(0.22, 0.75, since))
		var open := lerpf(0.17 + 0.05 * sin(_t * 1.7 + id), -0.15, shut)
		_jaws[0].rotation.y = open
		_jaws[1].rotation.y = -open

func on_fire() -> void:
	_recoil = 1.0
	_fired = _t
	if _anim and _shot_clip and _clips.has("attack"):
		_anim.stop()
		_anim.speed_scale = 1.0
		_anim.play(_clips.attack)

func muzzle_world() -> Vector3:
	if _tip and is_instance_valid(_tip) and _tip.is_inside_tree():
		return _tip.global_position   # v2 weapons: launcher / mortar / turret tip marker
	if flying:
		return global_position + Vector3(0, alt - (0.8 if airship else 0.1), 0)
	match type:
		"tank":
			if _turret and _muzzle is Vector3:
				return _turret.to_global(_muzzle)
			if _turret:
				var fwd := _turret.global_transform.basis.x.normalized()
				return _turret.global_position + Vector3(0, 0.17 * _body.scale.y, 0) + fwd * footprint * 0.85
			return global_position + Vector3(0, height * 0.6, 0) + Vector3(cos(_facing), 0, sin(_facing)) * footprint * 0.8
		"infantry":
			var fwd2 := _model_root.global_transform.basis.x.normalized()
			return global_position + Vector3(0, height * 0.55, 0) + fwd2 * footprint * 0.62
		_: return global_position + Vector3(0, height * 0.45, 0)

## Where shots land and clicks pick: mid-body, or the hull of a flying unit at altitude.
func aim_world() -> Vector3:
	return global_position + Vector3(0, alt if flying else height * 0.45, 0)

## Screen-pick anchor height (WorldView.entity_at_screen / entities_in_rect).
func pick_height(ground: float) -> float:
	return alt if flying else ground

func set_last_known(v: bool) -> void:
	if v == last_known:
		return
	last_known = v
	_apply_glow()

## Glow parts (trim, signs, lit doors, lights) show only on a finished, currently seen
## building: remembered buildings and construction sites read as dark structure.
func _apply_glow() -> void:
	var on := _lit and not last_known
	for c in _model_root.find_children("*", "MeshInstance3D", true, false):
		if c.has_meta("glow"):
			c.visible = on
	for l in _model_root.find_children("*", "OmniLight3D", true, false):
		l.visible = on
	for gs in _glow_surfs:
		(gs[0] as MeshInstance3D).set_surface_override_material(gs[1], gs[2] if on else _dim_glow())

func _dim_glow() -> Material:
	return Mats.metal(Color(_team.r, _team.g, _team.b) * 0.22, 0.5, 0.3)

# --------------------------------------------------------------- helpers
## Rough size of a part relative to the unit body: its AABB volume in _body space.
func _part_volume(mi: MeshInstance3D) -> float:
	var sz := mi.get_aabb().size
	var n: Node = mi
	while n != _body and n is Node3D:
		sz *= (n as Node3D).scale.abs()
		n = n.get_parent()
	return maxf(sz.x, 0.01) * maxf(sz.y, 0.01) * maxf(sz.z, 0.01)

func _mesh(parent: Node3D, mesh: Mesh, mat: Material, pos: Vector3, rot: Vector3 = Vector3.ZERO, glow: bool = false) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation = rot
	if glow:
		mi.set_meta("glow", true)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi

func _box(parent: Node3D, size: Vector3, mat: Material, pos: Vector3, glow := false) -> MeshInstance3D:
	var m := BoxMesh.new()
	m.size = size
	return _mesh(parent, m, mat, pos, Vector3.ZERO, glow)

func _cyl(parent: Node3D, r_top: float, r_bot: float, h: float, mat: Material, pos: Vector3, rot := Vector3.ZERO, sides := 12, glow := false) -> MeshInstance3D:
	var m := CylinderMesh.new()
	m.top_radius = r_top
	m.bottom_radius = r_bot
	m.height = h
	m.radial_segments = sides
	m.rings = 1
	return _mesh(parent, m, mat, pos, rot, glow)

func _sphere(parent: Node3D, r: float, mat: Material, pos: Vector3, glow := false) -> MeshInstance3D:
	var m := SphereMesh.new()
	m.radius = r
	m.height = r * 2.0
	m.radial_segments = 10
	m.rings = 6
	return _mesh(parent, m, mat, pos, Vector3.ZERO, glow)

func _torus(parent: Node3D, inner: float, outer: float, mat: Material, pos: Vector3, rot := Vector3.ZERO, glow := true) -> MeshInstance3D:
	var m := TorusMesh.new()
	m.inner_radius = inner
	m.outer_radius = outer
	m.rings = 24
	m.ring_segments = 6
	return _mesh(parent, m, mat, pos, rot, glow)

# --------------------------------------------------------------- ASSETS sprites
func _sprite(parent: Node3D, tex: Texture2D, scale_px: float, flat: bool, pivot: Vector2 = Vector2(0.5, 0.5), shaded: bool = true) -> Sprite3D:
	var sp := Sprite3D.new()
	sp.texture = Mats.tex(tex)   # compat-equivalent colours on Metal (#25)
	sp.pixel_size = scale_px / 64.0
	sp.shaded = shaded
	sp.alpha_cut = SpriteBase3D.ALPHA_CUT_DISCARD
	sp.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	if flat:
		sp.axis = Vector3.AXIS_Y
	else:
		sp.billboard = BaseMaterial3D.BILLBOARD_FIXED_Y
	var sz := tex.get_size()
	sp.offset = Vector2((0.5 - pivot.x) * sz.x, (pivot.y - 0.5) * sz.y)
	sp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(sp)
	return sp

## Units from ASSETS top-down sprites, lying on the street; lit by neon lights.
func _build_unit_sprite() -> bool:
	var base := "unit." + type
	var body_id := ""
	var turret_id := ""
	if type == "tank":
		body_id = Art.first(["unit.tank.%s.body" % faction, "unit.tank.body"])
		turret_id = Art.first(["unit.tank.%s.turret" % faction, "unit.tank.turret"])
	else:
		body_id = Art.first(["%s.%s" % [base, faction], base])
	if body_id == "" or Art.texture(body_id) == null:
		return false
	_body = Node3D.new()
	_model_root.add_child(_body)
	var be := Art.entry(body_id)
	var up_forward := str(be.get("forward", "right")) == "up"
	var holder := Node3D.new()
	holder.position.y = 0.06
	# Sprite3D on AXIS_Y: image +x -> world +x, image up -> world -z.
	if up_forward:
		holder.rotation.y = -PI / 2.0
	_body.add_child(holder)
	var body := _sprite(holder, Art.texture(body_id), float(be.get("scale", 0.6)) * (1.25 if type == "tank" else 1.75), true, Vector2(0.5, 0.5), false)
	body.modulate = Color(0.86, 0.88, 0.96)
	if turret_id != "" and Art.texture(turret_id):
		var te := Art.entry(turret_id)
		_turret = Node3D.new()
		_turret.position.y = 0.1
		_body.add_child(_turret)
		var th := Node3D.new()
		th.rotation.y = -PI / 2.0
		_turret.add_child(th)
		var pv: Array = te.get("pivot", [0.5, 0.5])
		var tsp := _sprite(th, Art.texture(turret_id), float(te.get("scale", 0.8)) * 1.25, true, Vector2(pv[0], pv[1]), false)
		tsp.modulate = Color(0.86, 0.88, 0.96)
	match type:
		"tank":
			height = 0.6
			footprint = 1.4
		"infantry":
			height = 0.5
			footprint = 0.85
		_:
			height = 0.45
			footprint = 0.75
	_team_base(footprint)
	if type == "worker":
		_carry = _box(_body, Vector3(0.2, 0.16, 0.2), Mats.glow(CARRY_COL, CARRY_ENERGY), Vector3(-0.18, 0.18, 0), true)
	return true

func _build_resource_sprite() -> bool:
	var id := "resource." + type
	var tex := Art.texture(id)
	if tex == null:
		return false
	height = 0.9
	footprint = 1.2
	_body = _model_root
	var e := Art.entry(id)
	var sp := _sprite(_model_root, tex, float(e.get("scale", 0.8)) * 1.3, false, Vector2(0.5, 0.92))
	sp.modulate = Color(1.25, 0.95, 0.55)
	set_meta("stages", Art.paths(id) if not e.has("stages") else e.stages)
	set_meta("sprite", sp)
	if Look.on("discs"):
		var pm := PlaneMesh.new()
		pm.size = Vector2(1.75, 1.75)
		_mesh(_model_root, pm, Mats.unit_base(Art.AMBER, 0.55, 0.5), Vector3(0, 0.03, 0), Vector3.ZERO, true)
		return true
	_cyl(_model_root, 0.5, 0.55, 0.02, Mats.additive(Color(1.0, 0.6, 0.2, 0.08)), Vector3(0, 0.02, 0), Vector3.ZERO, 16, true)
	_torus(_model_root, 0.5, 0.55, Mats.glow(Art.AMBER, 1.6), Vector3(0, 0.03, 0))
	return true

# --------------------------------------------------------------- the new look (docs/new-look.md)
## How tall the people and how long the vehicles stand, in tiles.
# how large the things of the new look are drawn: x = length on the ground, or y = height, in tiles
const FOUNDRY_SIZE := {"worker": Vector2(0, 1.45), "infantry": Vector2(0, 1.68), "tank": Vector2(2.7, 0),
	"antiarmor": Vector2(0, 1.85), "siege": Vector2(2.35, 0), "raider": Vector2(1.75, 0), "drone": Vector2(1.3, 0), "crawler": Vector2(3.6, 0),
	"worker_lamplighters": Vector2(0, 1.4), "raider_lamplighters": Vector2(0, 1.5), "siege_lamplighters": Vector2(2.1, 0),
	"worker_caravan": Vector2(1.6, 0), "antiarmor_caravan": Vector2(2.3, 0), "raider_caravan": Vector2(1.8, 0), "siege_caravan": Vector2(2.5, 0),
	"infantry_breakers": Vector2(0, 1.78), "infantry_caravan": Vector2(2.1, 0), "tank_hackers": Vector2(0, 2.05),
	"tank_breakers": Vector2(2.9, 0), "tank_lamplighters": Vector2(2.5, 0), "tank_caravan": Vector2(3.0, 0)}

static func foundry_size(id: String) -> Vector2:
	return FOUNDRY_SIZE.get(id, FOUNDRY_SIZE.get(id.get_slice("_", 0), Vector2(1.5, 0)))
var _movers: Array = []         # [Node3D, "spin" | "sweep", speed]: what turns on a building
var _foundry: Node3D
var airship: Airship            # an airship keeps its own node: it outlives the unit while it falls
var _foundry_meshes: Array = []
var _foundry_state := Vector3(-1, -1, -1)

var model_id := ""

func _build_foundry_unit(id: String, mt: String) -> void:
	model_id = id
	footprint = float(MODEL_FOOTPRINT.get(mt, 1.0))
	_body = Node3D.new()
	_model_root.add_child(_body)
	# models look toward +Z, units drive toward +X
	var size := foundry_size(id)
	_foundry = Foundry.thing(id, _team, size.x, size.y, 90.0)
	_body.add_child(_foundry)
	height = float(Foundry.facts(id).size[1]) * _foundry.scale.y
	_free_turret()
	for leg in ["LegL", "LegR"]:                      # a walking machine: stiff legs that swing about the hip
		var l := _foundry.find_child(leg, true, false) as Node3D
		if l:
			_legs.append(l)
			_leg_spec = {"stride": 1.9, "max_rate": 1.5, "swing": 17.0, "axis": 0}
	var aps := _foundry.find_children("*", "AnimationPlayer", true, false)
	if aps.size() > 0:
		_anim = aps[0]
		for role in {"idle": "idle", "move": "walk", "work": "work", "attack": "shoot"}:
			var clip: String = {"idle": "idle", "move": "walk", "work": "work", "attack": "shoot"}[role]
			if _anim.has_animation(clip):
				_clips[role] = clip
				_anim.get_animation(clip).loop_mode = Animation.LOOP_NONE if clip == "shoot" else Animation.LOOP_LINEAR
		_stride = float(Foundry.facts(id).get("stride", 0.0)) * _foundry.scale.x
		_shot_clip = true
		_anim.play("idle")
		_anim.seek(fmod(self.id * 0.37, _anim.current_animation_length))
		var gun := "rifle_" + faction
		var sks := _foundry.find_children("*", "Skeleton3D", true, false)
		if mt == "infantry" and Foundry.has(gun) and not sks.is_empty():   # the others carry theirs on them
			arm(sks[0], id, gun, _team)
	if mt == "worker":
		_carry = _box(_body, Vector3(0.22, 0.16, 0.22), Mats.glow(CARRY_COL, CARRY_ENERGY), Vector3(-0.26, height * 0.72, 0), true)
	_saw = _foundry.find_child("Blade", true, false) as Node3D
	for jaw in ["JawL", "JawR"]:
		var j := _foundry.find_child(jaw, true, false) as Node3D
		if j:
			_jaws.append(j)
	var light := Foundry.pool(id)
	if light:
		_model_root.add_child(light)
	_team_base(footprint)

## Puts a rifle into the hands of a figure: its skeleton has a bone for it that the clips move.
static func arm(skeleton: Skeleton3D, id: String, gun: String, team: Color) -> void:
	var ba := BoneAttachment3D.new()
	ba.bone_name = "Gun"
	skeleton.add_child(ba)
	var long := 0.80 * float(Foundry.facts(id).size[1])     # larger than life, so that it is seen from far above
	var g := Foundry.thing(gun, team, long, 0.0, 90.0)   # drawn from its left side, muzzle to the left
	g.position = Vector3(0, -float(Foundry.facts(gun).size[1]) * g.scale.y * 0.62, long * 0.20)
	ba.add_child(g)

func _build_airship() -> void:
	flying = true
	alt = Airship.ALT
	footprint = 1.8
	height = Airship.ALT + 0.7
	var w := Foundry.world
	airship = Airship.make("airship_" + faction, _team, w.vfx, w.marks)
	airship.position.y = Airship.ALT
	_body = Node3D.new()
	_model_root.add_child(_body)
	_model_root.add_child(airship)

func _build_foundry_building(id: String) -> void:
	model_id = id
	_body = _model_root
	# a gun tower's barrels reach over its two tiles, so that its foot fills them
	_foundry = Foundry.thing(id, _team, footprint * 0.98 * (1.3 if type in ["turret", "bastion"] and not id.ends_with("hackers") else (1.12 if type in ["turret", "bastion"] else 1.0)))
	_model_root.add_child(_foundry)
	if type in ["turret", "bastion", "sensor"]:         # they stand on the street and not on a base of their own: a shadow holds them there
		var pm := PlaneMesh.new()
		pm.size = Vector2.ONE * footprint * 1.75
		var under := _mesh(_model_root, pm, Mats.unit_base(Color.BLACK, 0.0, 0.95), Vector3(0, 0.035, 0), Vector3.ZERO)
		under.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var k := _foundry.scale.x
	height = float(Foundry.facts(id).size[1]) * k
	for v in Foundry.facts(id).get("smoke", []):
		vents.append(Models.v3(v) * k)
	for pr in Foundry.facts(id).get("props", []):      # masts, dishes and the like stand on the roof
		if not Foundry.has(str(pr.id)):
			continue
		var pn := Foundry.thing(str(pr.id), _team, 0.0, float(pr.tall) * k, float(pr.get("turn", 0.0)))
		var foot := Node3D.new()
		foot.position = Models.v3(pr.at) * k
		foot.add_child(pn)
		_model_root.add_child(foot)
		height = maxf(height, foot.position.y + float(pr.tall) * k)
		var way := str(pr.get("moves", "")).split(" ")
		if way.size() > 1:
			_movers.append([foot, way[0], float(way[1])])
	var parts: Dictionary = Foundry.facts(id).get("parts", {})
	for nm in parts:
		var how := str(parts[nm]).split(" ")
		var pn := _foundry.find_child(nm, true, false) as Node3D
		if pn and how.size() > 1:
			_movers.append([pn, how[0], float(how[1])])
	_free_turret()

## The part called Turret gets a node of its own that looks toward +X, like the unit it sits on.
func _free_turret() -> void:
	var tn := _foundry.find_child("Turret", true, false) as Node3D
	if tn == null:
		return
	var home := _foundry.get_parent() as Node3D
	var xf := _foundry.transform * Models._rel(tn, _foundry)
	_turret = Node3D.new()
	_turret.position = xf.origin
	home.add_child(_turret)
	tn.get_parent().remove_child(tn)
	tn.owner = null
	_turret.add_child(tn)
	tn.transform = Transform3D(xf.basis, Vector3.ZERO)
	if kind == "building":                     # buildings are placed with their front toward the camera
		tn.transform = Transform3D(Basis(Vector3.UP, PI / 2.0) * xf.basis, Vector3.ZERO)
		_turret.rotation.y = -PI / 2.0         # it begins as it was drawn, looking at the camera
	var b: AABB = tn.transform * (tn as MeshInstance3D).get_aabb()
	_muzzle = Vector3(b.end.x, b.get_center().y, 0)
	if kind == "building":                     # a tower's light goes where its head looks
		var light := Foundry.pool(model_id)
		if light:
			light.position.y -= _turret.position.y
			_turret.add_child(light)

## Lamps of a building as the wet street before it shows them (LightMap.compose_glints).
func glints(out: Array) -> void:
	if kind == "resource" and type != "wreck" and Foundry.has(type):
		out.append([Vector2(position.x, position.z + 0.3), Color(1.0, 0.60, 0.18), 0.24, 0.9])
		return
	if kind != "building" or _foundry == null or float(data.get("progress", 1.0)) < 1.0 or last_known or not bool(data.get("lit", true)):
		return
	var n := int(footprint * 2)
	for i in n:
		var x := position.x - footprint * 0.5 + (i + 0.5) * footprint / n
		out.append([Vector2(x, position.z + footprint * 0.5 + 0.12), _team if i % 3 == 1 else Color(1.0, 0.56, 0.22), 0.2, 1.3 if i % 3 == 1 else 0.8])

## Everything on a building that shows what it does: turning parts, lamps, soot, the rising walls.
var _slow := 0.0
var _busy := false

func _foundry_tick(delta: float) -> void:
	var p := 1.0
	for mv in _movers:                       # what turns does so in every frame, all else is looked at some times a second
		if last_known or float(data.get("progress", 1.0)) < 1.0:
			break
		if mv[1] == "spin":
			(mv[0] as Node3D).rotation.y += delta * float(mv[2]) * (2.4 if _busy else 1.0)
		else:
			(mv[0] as Node3D).rotation.y = sin(_t * float(mv[2]) + id) * 0.7
	_slow -= delta
	if _slow > 0.0:
		return
	_slow = 0.07
	p = float(data.get("progress", 1.0))
	var busy: bool = p >= 1.0 and not (data.get("queue", []) as Array).is_empty() if data.get("queue") is Array else false
	var hp := float(data.get("hp", 1.0)) / maxf(float(data.get("max_hp", data.get("hp", 1.0))), 1.0)
	_busy = busy
	var out := type == "lamp" and not bool(data.get("lit", true))       # its chain is cut
	var lamps := 0.0 if last_known or p < 1.0 or out else (1.15 + 0.25 * sin(_t * 5.0) if busy else 1.0)
	if _t - _fired < 0.6 and lamps > 0.0:                      # a tower flares up when it strikes: coils, magnet, furnace
		lamps += 2.2 * (1.0 - (_t - _fired) / 0.6)
	var soot := clampf((0.72 - hp) / 0.72, 0.0, 1.0) if p >= 1.0 else 0.0
	var stands := 99.0 if p >= 1.0 else 0.05 + height * p
	var now := Vector3(lamps, snappedf(soot, 0.02), stands)
	if p >= 1.0 and not last_known and soot != _foundry_state.y and Foundry.world.havoc and _tip_over():
		Foundry.world.havoc.wear(self, hp)
	if now.is_equal_approx(_foundry_state):
		return
	_foundry_state = now
	if _foundry_meshes.is_empty():
		_foundry_meshes = _model_root.find_children("*", "MeshInstance3D", true, false).filter(func(m): return m.material_override is ShaderMaterial)
		if _drawn_legs:
			for l in _legs_on:
				_foundry_meshes.append_array(l.parts)
	for m: MeshInstance3D in _foundry_meshes:
		m.set_instance_shader_parameter("lit", now.x)
		m.set_instance_shader_parameter("hurt", now.y)
		m.set_instance_shader_parameter("built", now.z)

## Houses break; gun towers and masts stand until they fall as a whole.
func _tip_over() -> bool:
	return Foundry.facts(model_id).has("roof")

var _fire := [-1, 0.0]          # the fire that rides on a badly hit vehicle, see Havoc.move
var _soot := -1.0

## A vehicle that takes hits turns black, then smokes, then burns.
func _burn_tick() -> void:
	var havoc := Foundry.world.havoc
	if havoc == null:
		return
	var hp := float(data.get("hp", 1.0)) / maxf(float(data.get("max_hp", data.get("hp", 1.0))), 1.0)
	var soot := snappedf(clampf((0.8 - hp) / 0.8, 0.0, 1.0), 0.05)
	if soot != _soot:
		_soot = soot
		for m: MeshInstance3D in _model_root.find_children("*", "MeshInstance3D", true, false):
			if m.material_override is ShaderMaterial:
				m.set_instance_shader_parameter("hurt", soot)
	if hp < 0.5 and hp > 0.0:
		if _fire[0] < 0 or havoc._lit.get(_fire[0], -1.0) != _fire[1]:
			var i := havoc.fire(global_position, 0.5, 1e6, 0.4)
			_fire = [i, havoc._lit[i]]
		havoc.move(_fire[0], _fire[1], global_position + Vector3(0, height * 0.55, 0), 0.45 if hp > 0.28 else 0.85)
	elif _fire[0] >= 0:
		havoc.out(_fire[0], _fire[1])
		_fire = [-1, 0.0]

## Hands its fire over to whoever draws what comes after it.
func take_fire() -> Array:
	var f := _fire
	_fire = [-1, 0.0]
	return f

func _exit_tree() -> void:
	if _fire[0] >= 0 and is_instance_valid(Foundry.world) and Foundry.world.havoc:
		Foundry.world.havoc.out(_fire[0], _fire[1], 0.5)
		_fire = [-1, 0.0]

# --------------------------------------------------------------- CC0 models (#16)
## Default unit footprints (selection ring / team base) when the manifest gives none.
const MODEL_FOOTPRINT := {"worker": 0.95, "infantry": 1.0, "tank": 1.9, "antiarmor": 1.1, "raider": 1.3, "siege": 1.8, "crawler": 2.6}

## Unit from a manifest model: skinned character (workers, infantry) or vehicle + turret (tanks).
## `as_type` draws another type's model (v2 anti-armour on the faction's rifleman).
func _build_unit_model(as_type := "") -> bool:
	var mt := as_type if as_type != "" else type
	if Foundry.has("%s_%s" % [mt, faction]):
		_build_foundry_unit("%s_%s" % [mt, faction], mt)
		return true
	var e := Models.first(["model.unit.%s.%s" % [mt, faction], "model.unit." + mt, "model.unit.%s.suits" % mt])   # a side without its own models borrows these
	if e.is_empty():
		return false
	var h := float(e.get("height", 1.0))
	var m := Models.placed(str(e.path), h, 0.0, float(e.get("yaw", 0.0)), bool(e.get("center", true)))
	if m == null:
		return false
	if _rigid_anim:
		Models.rigidify(m)
	_body = Node3D.new()
	_model_root.add_child(_body)
	_body.add_child(m)
	_glow_surfs = Models.paint(m, e, _team)
	height = h
	footprint = float(e.get("footprint", MODEL_FOOTPRINT.get(mt, 1.0)))
	if e.get("turret") is Dictionary and e.turret.has("node"):
		# turret = a named node of the unit's own scene: it moves under a pivot at its origin,
		# so the code-driven yaw / recoil / bob act on it like on a separate turret model
		var tn := m.find_child(str(e.turret.node), true, false) as Node3D
		if tn:
			var txf := m.transform * Models._rel(tn, m)
			_turret = Node3D.new()
			_turret.position = txf.origin
			_body.add_child(_turret)
			var mz := m.find_child("Muzzle", true, false) as Node3D
			if mz:
				_muzzle = (m.transform * Models._rel(mz, m)).origin - txf.origin
			tn.get_parent().remove_child(tn)
			_turret.add_child(tn)
			tn.transform = Transform3D(txf.basis, Vector3.ZERO)
	elif e.get("turret") is Dictionary:
		var t: Dictionary = e.turret
		_turret = Node3D.new()
		_turret.position = Models.v3(t.get("pos"), Vector3(0, 0.5, 0)) * h
		_body.add_child(_turret)
		var tm := Models.placed(str(t.path), 0.0, float(t.get("size", 0.5)) * footprint, float(t.get("yaw", 0.0)))
		if tm:
			_turret.add_child(tm)
			_glow_surfs.append_array(Models.paint(tm, e, _team))
		height = maxf(height, _turret.position.y + float(t.get("height", 0.3)) * h)
	if e.get("legs") is Dictionary:
		_leg_spec = e.legs
		for ln in _leg_spec.get("nodes", []):
			var leg := m.find_child(str(ln), true, false) as Node3D
			if leg:
				_legs.append(leg)
	if e.get("hand") is Dictionary:
		_hold(m, e.hand)
	var aps := m.find_children("*", "AnimationPlayer", true, false)
	if aps.size() > 0 and e.get("anims") is Dictionary:
		_anim = aps[0]
		for role in e.anims:
			var nm := str(e.anims[role])
			if _anim.has_animation(nm):
				_clips[role] = nm
				var once: bool = str(role) == "attack" and bool(e.get("shot_clip", false))
				_anim.get_animation(nm).loop_mode = Animation.LOOP_NONE if once else Animation.LOOP_LINEAR
		_stride = float(e.get("stride", 0.0))
		_shot_clip = bool(e.get("shot_clip", false))
		if _clips.has("idle"):
			_anim.play(_clips.idle)
			_anim.seek(fmod(id * 0.37, _anim.current_animation_length))   # not in lockstep
	if mt == "worker":
		var cp := Models.v3(e.get("carry"), Vector3(-0.25, 0.8, 0)) * h
		_carry = _box(_body, Vector3(0.26, 0.2, 0.26), Mats.glow(CARRY_COL, CARRY_ENERGY), cp, true)
	_model_shading(true, e.get("rim", {}))
	_team_base(footprint)
	return true

## Prop (weapon) held by a skeleton bone.
func _hold(m: Node3D, hd: Dictionary) -> void:
	var sks := m.find_children("*", "Skeleton3D", true, false)
	if sks.is_empty():
		return
	var sk: Skeleton3D = sks[0]
	if sk.find_bone(str(hd.get("bone", ""))) < 0:
		return
	var ba := BoneAttachment3D.new()
	ba.bone_name = str(hd.bone)
	sk.add_child(ba)
	var prop := Models.placed(str(hd.path), 0.0, float(hd.get("size", 0.3)), 0.0)
	if prop:
		var r := Models.v3(hd.get("rot"))
		prop.rotation_degrees = r
		prop.position = Models.v3(hd.get("pos"))
		ba.add_child(prop)

## Team rim + shadow budget (#18) on model meshes: only the larger parts cast shadows.
## `spec` (manifest `rim`: {intensity, power, base}) narrows or weakens the rim for models
## that carry their own colours and team trim.
func _model_shading(rim: bool, spec: Variant = null) -> void:
	# lighter than the primitives' 0.7: big character heads read as solid team blobs otherwise
	var rim_col := Color(0.0, 0.55, 1.0) if _team.b > _team.r else _team
	var rim_mat := Mats.rim(rim_col, 0.4)
	if spec is Dictionary and not spec.is_empty():
		var key := "%s%s" % [rim_col.to_html(), JSON.stringify(spec)]
		if not _rim_cache.has(key):
			var rm: ShaderMaterial = Mats.rim(rim_col, float(spec.get("intensity", 0.4))).duplicate()
			if spec.has("power"):
				rm.set_shader_parameter("power", float(spec.power))
			if spec.has("base"):
				rm.set_shader_parameter("base", float(spec.base))
			_rim_cache[key] = rm
		rim_mat = _rim_cache[key]
	var parts: Array = []
	var biggest := 0.0
	for c in _body.find_children("*", "MeshInstance3D", true, false):
		if c.has_meta("glow") or c == _carry:
			continue
		var mi: MeshInstance3D = c
		var sz := mi.get_aabb().size * mi.global_transform.basis.get_scale() if mi.is_inside_tree() else mi.get_aabb().size
		var vol := maxf(sz.x, 0.01) * maxf(sz.y, 0.01) * maxf(sz.z, 0.01)
		parts.append([mi, vol])
		biggest = maxf(biggest, vol)
	for pv in parts:
		var mi: MeshInstance3D = pv[0]
		if rim and not _glow_only(mi):
			mi.material_overlay = rim_mat
		if float(pv[1]) / maxf(biggest, 1e-6) < 0.2:
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

## True when every surface of the mesh is a team / emissive one (it glows by itself: no rim).
func _glow_only(mi: MeshInstance3D) -> bool:
	var n := 0
	for g in _glow_surfs:
		if g[0] == mi:
			n += 1
	return mi.mesh != null and n > 0 and n >= mi.mesh.get_surface_count()

## Pick the clip for the sim state: walk while moving, work while mining / building,
## shoot while attacking, else idle.
func _animate(st: String) -> void:
	var moving := _prev.distance_squared_to(_cur) > 0.0001
	var role := "idle"
	if moving and _clips.has("move"):
		role = "move"
	elif (st == "building" or (st == "gathering" and int(data.get("carrying", 0)) == 0)) and _clips.has("work"):
		role = "work"
	elif st == "attacking" and _clips.has("attack"):
		role = "attack"
	var clip: String = _clips.get(role, _clips.get("idle", ""))
	# a one-shot clip that has ended keeps its last pose: compare with the assigned clip
	var now := _anim.assigned_animation if role == "attack" and _shot_clip else _anim.current_animation
	if clip != "" and now != clip:
		_anim.play(clip, 0.15)
	if role == "move" and _stride > 0.0:
		# step rate follows the real speed (tiles/s over tiles per cycle), so feet do not slide
		var speed := _prev.distance_to(_cur) * Sim.TICKS_PER_SEC
		_anim.speed_scale = clampf(speed / _stride * _anim.current_animation_length, 0.5, 2.2)
	elif not (role == "attack" and _shot_clip):
		_anim.speed_scale = 1.0

## Building from a manifest model + optional parts, on the procedural plinth with team trim.
func _build_building_model() -> bool:
	if Foundry.has("%s_%s" % [type, faction]):
		_build_foundry_building("%s_%s" % [type, faction])
		return true
	var e := Models.first(["model.building.%s.%s" % [type, faction], "model.building." + type, "model.building.%s.suits" % type])
	if e.is_empty():
		return false
	var s := footprint
	var m := Models.placed(str(e.path), 0.0, float(e.get("fit", 0.8)) * s, float(e.get("yaw", 0.0)), bool(e.get("center", true)))
	if m == null:
		return false
	_body = _model_root
	var concrete := Mats.matte(Color(0.3, 0.29, 0.32), 0.85)
	_box(_model_root, Vector3(s * 0.98, 0.16, s * 0.98), concrete, Vector3(0, 0.08, 0))
	_trim(0.17, s * 0.98, s * 0.98, Mats.glow(_team, 1.5 if Look.on("discs") else 2.6), 0.045 if Look.on("discs") else 0.06)
	m.position = Models.v3(e.get("pos")) * s + Vector3(0, 0.16, 0)
	_model_root.add_child(m)
	_glow_surfs = Models.paint(m, e, _team)
	if e.has("windows"):
		_kit_windows(m, e)
	for pd in e.get("parts", []):
		var pm := Models.placed(str(pd.path), 0.0, float(pd.get("size", 0.25)) * s, float(pd.get("yaw", 0.0)))
		if pm:
			pm.position = Models.v3(pd.get("pos")) * s + Vector3(0, 0.16, 0)
			_model_root.add_child(pm)
			_glow_surfs.append_array(Models.paint(pm, e, _team))
	var b := Models.bounds(_model_root)
	height = float(e.height) + 0.16 if e.has("height") else b.end.y
	for v in e.get("vents", []):
		vents.append(Models.v3(v) * s)
	for vn in m.find_children("Vent*", "Node3D", true, false):   # marker nodes baked into the model
		vents.append(Models._rel(vn, _model_root).origin)
	if type == "hq":
		var l := OmniLight3D.new()
		l.light_color = _team
		l.light_energy = 1.2
		l.omni_range = 7.0
		l.position = Vector3(0, minf(height * 0.6, 2.5), 0)
		_model_root.add_child(l)
		if Look.on("signs"):
			# painted name plate over the street-side door (look-dev #49): the Hackers squat
			# a telegraph exchange, the Suits trade as Brass & Sons
			var sm := Mats.sign_mat(4 if faction == "hackers" else 2, 0.0, 0.0)
			if sm != null:
				var tex: Texture2D = sm.get_shader_parameter("tex")
				var q := QuadMesh.new()
				q.size = Vector2(s * 0.62, s * 0.62 * tex.get_height() / float(tex.get_width()))
				var smi := _mesh(_model_root, q, sm, Vector3(0, 0.75, s * 0.5 + 0.12), Vector3(-0.45, 0, 0), true)
				smi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# shadow budget: small parts don't cast
	var biggest := 0.0
	var vols := {}
	for c in _model_root.find_children("*", "MeshInstance3D", true, false):
		if c.has_meta("glow"):
			continue
		var sz: Vector3 = (c as MeshInstance3D).get_aabb().size * (c as Node3D).global_transform.basis.get_scale()
		vols[c] = sz.x * sz.y * sz.z
		biggest = maxf(biggest, vols[c])
	for c in vols:
		if vols[c] / maxf(biggest, 1e-6) < 0.05:
			(c as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return true

## City Kit tower as a faction building (Suits HQ): night material with team-lit windows.
func _kit_windows(m: Node3D, e: Dictionary) -> void:
	var w: Dictionary = e.windows
	var tint := Color(_team.r, _team.g, _team.b, float(w.get("tint", 0.85)))
	for c in m.find_children("*", "MeshInstance3D", true, false):
		var mi: MeshInstance3D = c
		var km := Models.kit_material(mi.mesh.surface_get_material(0), float(w.get("seed", 5.0)), tint)
		km.set_shader_parameter("fog_enabled", 0.0)
		km.set_shader_parameter("window_density", float(w.get("density", 0.6)))
		km.set_shader_parameter("window_energy", float(w.get("energy", 1.4)))
		km.set_shader_parameter("wall_k", float(w.get("wall_k", 0.45)))
		mi.material_override = km

## Brass node from a manifest model (rock + glowing ore), amber ring like the sprite path.
func _build_resource_model() -> bool:
	if Foundry.has(type):
		height = 0.8
		footprint = 1.2
		_body = _model_root
		_model_root.add_child(Foundry.thing(type, Color.BLACK, 1.55, 0.0, float((id * 137) % 360)))
		return true
	var e := Models.entry("model.resource." + type)
	if e.is_empty():
		return false
	var m := Models.placed(str(e.path), 0.0, float(e.get("fit", 1.1)), float((id * 137) % 360), bool(e.get("center", true)))
	if m == null:
		return false
	height = 0.9
	footprint = 1.2
	_body = _model_root
	_model_root.add_child(m)
	_glow_surfs = Models.paint(m, e, _team)
	height = maxf(0.5, Models.bounds(_model_root).end.y)
	for c in m.find_children("*", "MeshInstance3D", true, false):
		(c as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if Look.on("discs"):
		var pm := PlaneMesh.new()
		pm.size = Vector2(1.75, 1.75)
		_mesh(_model_root, pm, Mats.unit_base(Art.AMBER, 0.55, 0.5), Vector3(0, 0.03, 0), Vector3.ZERO, true)
		return true
	_cyl(_model_root, 0.5, 0.55, 0.02, Mats.additive(Color(1.0, 0.6, 0.2, 0.08)), Vector3(0, 0.02, 0), Vector3.ZERO, 16, true)
	_torus(_model_root, 0.5, 0.55, Mats.glow(Art.AMBER, 1.6), Vector3(0, 0.03, 0))
	return true

# --------------------------------------------------------------- units
## Visual scale per unit type (sim radius is ~0.3 tiles; models are drawn ~2x for readability).
## Workers are drawn smaller than soldiers so the two read apart at default zoom (#16).
const UNIT_SCALE := {"worker": 1.35, "infantry": 1.75, "tank": 1.4}

## Procedural 3D units: distinct silhouettes (short worker with pack, tall rifleman, wide tank
## with a rotating turret), team-coloured fresnel outline + neon ground ring.
func _build_unit(as_type := "") -> void:
	var mt := as_type if as_type != "" else type
	_body = Node3D.new()
	_model_root.add_child(_body)
	var hack := faction == "hackers"
	var brass := Mats.metal(Art.BRASS, 0.35, 0.9)
	var brass_d := Mats.metal(Art.BRASS_DARK, 0.4, 0.85)
	var dark := Mats.metal(Color(0.22, 0.23, 0.27), 0.5, 0.6)
	# Hackers: deep saturated teal so cyan light/rim reads as colour, not washed-out white
	var cloth := Mats.matte(Color(0.03, 0.13, 0.19), 0.55) if hack else Mats.matte(Color(0.26, 0.25, 0.28))
	var team_glow := Mats.glow(_team, 2.6)
	var acc := Mats.glow(Art.faction_accent(faction), 2.2)
	match mt:
		"worker":
			height = 0.75
			footprint = 0.7
			if hack:
				_cyl(_body, 0.05, 0.06, 0.16, dark, Vector3(0.0, 0.08, 0.08))
				_cyl(_body, 0.05, 0.06, 0.16, dark, Vector3(0.0, 0.08, -0.08))
				_cyl(_body, 0.15, 0.18, 0.3, cloth, Vector3(0, 0.3, 0))
				_sphere(_body, 0.12, cloth, Vector3(0.02, 0.54, 0))
				_box(_body, Vector3(0.05, 0.05, 0.18), team_glow, Vector3(0.12, 0.55, 0), true)
				_box(_body, Vector3(0.2, 0.28, 0.26), brass, Vector3(-0.19, 0.36, 0))           # pack
				_cyl(_body, 0.03, 0.03, 0.12, team_glow, Vector3(-0.19, 0.44, 0.15), Vector3.ZERO, 8, true)  # team light, off the cargo spot
				_box(_body, Vector3(0.3, 0.05, 0.05), brass, Vector3(0.2, 0.3, 0.12))            # wrench arm
				_box(_body, Vector3(0.06, 0.1, 0.1), brass_d, Vector3(0.36, 0.3, 0.12))
			else:
				_box(_body, Vector3(0.36, 0.1, 0.08), dark, Vector3(0, 0.05, 0.12))             # treads
				_box(_body, Vector3(0.36, 0.1, 0.08), dark, Vector3(0, 0.05, -0.12))
				_box(_body, Vector3(0.3, 0.3, 0.3), brass, Vector3(0, 0.27, 0))                # torso: light brass reads on dark streets
				_box(_body, Vector3(0.31, 0.05, 0.31), team_glow, Vector3(0, 0.33, 0), true)   # team chest band
				_box(_body, Vector3(0.2, 0.14, 0.22), brass_d, Vector3(0.02, 0.5, 0))
				_box(_body, Vector3(0.04, 0.05, 0.18), team_glow, Vector3(0.12, 0.51, 0), true)
				_box(_body, Vector3(0.22, 0.16, 0.06), dark, Vector3(0.04, 0.22, 0.2))          # briefcase
				_cyl(_body, 0.015, 0.015, 0.22, brass, Vector3(-0.06, 0.66, 0))
				_sphere(_body, 0.035, acc, Vector3(-0.06, 0.78, 0), true)
			_carry = _box(_body, Vector3(0.26, 0.2, 0.26), Mats.glow(CARRY_COL, CARRY_ENERGY), Vector3(-0.2, 0.72, 0), true)
		"infantry":
			height = 1.1
			footprint = 0.75
			var r := 0.13 if hack else 0.16
			_cyl(_body, 0.05, 0.06, 0.3, dark, Vector3(0, 0.15, 0.07))
			_cyl(_body, 0.05, 0.06, 0.3, dark, Vector3(0, 0.15, -0.07))
			_cyl(_body, r, r * 0.8, 0.4, cloth, Vector3(0, 0.5, 0))
			if hack:
				_cyl(_body, 0.02, 0.14, 0.26, cloth, Vector3(0, 0.83, 0))                   # hood
				_cyl(_body, r * 1.04, r * 1.0, 0.05, team_glow, Vector3(0, 0.56, 0), Vector3.ZERO, 12, true)  # chest band
				_box(_body, Vector3(0.04, 0.04, 0.16), team_glow, Vector3(0.1, 0.79, 0), true)
				_box(_body, Vector3(0.03, 0.34, 0.03), team_glow, Vector3(-0.13, 0.5, 0), true) # spine light
				_box(_body, Vector3(0.6, 0.06, 0.06), dark, Vector3(0.25, 0.58, 0.11))       # rifle
				_box(_body, Vector3(0.42, 0.025, 0.025), acc, Vector3(0.28, 0.62, 0.11), true)
			else:
				_sphere(_body, 0.13, brass, Vector3(0, 0.82, 0))                            # helmet
				_box(_body, Vector3(0.06, 0.045, 0.2), team_glow, Vector3(0.11, 0.82, 0), true)
				_box(_body, Vector3(0.24, 0.1, 0.46), brass, Vector3(0, 0.7, 0))             # pauldrons
				_box(_body, Vector3(0.64, 0.08, 0.08), dark, Vector3(0.26, 0.56, 0.14))      # rifle
				_cyl(_body, 0.05, 0.05, 0.16, brass, Vector3(0.06, 0.56, 0.14), Vector3(0, 0, PI / 2))
				_box(_body, Vector3(0.14, 0.03, 0.03), acc, Vector3(0.5, 0.58, 0.14), true)
				_box(_body, Vector3(0.04, 0.3, 0.3), dark, Vector3(-0.15, 0.5, 0))           # back plate
		"tank":
			_turret = Node3D.new()
			if hack:
				height = 1.0
				footprint = 1.2
				_box(_body, Vector3(1.1, 0.28, 0.72), Mats.metal(Color(0.42, 0.28, 0.16), 0.6, 0.5), Vector3(0, 0.32, 0))
				_box(_body, Vector3(0.4, 0.18, 0.6), Mats.metal(Color(0.35, 0.24, 0.14), 0.6, 0.5), Vector3(0.45, 0.28, 0))
				for wx in [-0.38, 0.0, 0.38]:
					for wz in [-0.4, 0.4]:
						_cyl(_body, 0.16, 0.16, 0.1, dark, Vector3(wx, 0.16, wz), Vector3(PI / 2, 0, 0))
				_box(_body, Vector3(1.08, 0.035, 0.035), team_glow, Vector3(0, 0.47, 0.37), true)
				_box(_body, Vector3(1.08, 0.035, 0.035), team_glow, Vector3(0, 0.47, -0.37), true)
				_cyl(_body, 0.05, 0.07, 0.45, brass, Vector3(-0.48, 0.66, 0.24))             # exhaust
				_turret.position = Vector3(0.0, 0.47, 0)
				_body.add_child(_turret)
				_cyl(_turret, 0.22, 0.27, 0.2, brass, Vector3(0, 0.08, 0))
				_cyl(_turret, 0.05, 0.13, 0.34, dark, Vector3(-0.05, 0.34, 0))              # tesla coil
				_torus(_turret, 0.1, 0.14, Mats.glow(Art.LIME, 2.2), Vector3(-0.05, 0.36, 0))
				_sphere(_turret, 0.11, Mats.glow(Art.LIME, 2.6), Vector3(-0.05, 0.56, 0), true)
				_cyl(_turret, 0.05, 0.05, 0.7, dark, Vector3(0.42, 0.1, 0), Vector3(0, 0, PI / 2))
				_sphere(_turret, 0.06, acc, Vector3(0.78, 0.1, 0), true)
			else:
				height = 1.15
				footprint = 1.4
				_box(_body, Vector3(1.4, 0.42, 0.9), brass, Vector3(0, 0.4, 0))
				_box(_body, Vector3(0.3, 0.3, 0.86), brass_d, Vector3(0.7, 0.36, 0))
				_box(_body, Vector3(1.5, 0.26, 0.24), dark, Vector3(0, 0.15, 0.48))           # treads
				_box(_body, Vector3(1.5, 0.26, 0.24), dark, Vector3(0, 0.15, -0.48))
				_box(_body, Vector3(1.42, 0.045, 0.045), team_glow, Vector3(0, 0.62, 0.46), true)
				_box(_body, Vector3(1.42, 0.045, 0.045), team_glow, Vector3(0, 0.62, -0.46), true)
				_cyl(_body, 0.08, 0.1, 0.55, dark, Vector3(-0.55, 0.85, 0.28))               # chimney
				_cyl(_body, 0.08, 0.1, 0.55, dark, Vector3(-0.55, 0.85, -0.28))
				_turret.position = Vector3(0.05, 0.62, 0)
				_body.add_child(_turret)
				_box(_turret, Vector3(0.66, 0.3, 0.6), brass_d, Vector3(0, 0.15, 0))
				_box(_turret, Vector3(0.3, 0.12, 0.4), brass, Vector3(-0.1, 0.35, 0))
				_cyl(_turret, 0.075, 0.075, 1.0, dark, Vector3(0.78, 0.17, 0), Vector3(0, 0, PI / 2))
				_cyl(_turret, 0.11, 0.11, 0.14, brass, Vector3(1.26, 0.17, 0), Vector3(0, 0, PI / 2))
				_box(_turret, Vector3(0.05, 0.08, 0.34), team_glow, Vector3(0.34, 0.24, 0), true)
		_:
			height = 0.6
			_sphere(_body, 0.25, team_glow, Vector3(0, 0.3, 0), true)
	var sc := float(UNIT_SCALE.get(mt, 1.5))
	_body.scale = Vector3.ONE * sc
	height *= sc
	footprint *= sc
	# team outline (fresnel rim) on every solid part
	# cyan has both G and B near 1, so additive light blooms it toward white: rim with a deeper cyan
	var rim := Mats.rim(Color(0.0, 0.55, 1.0) if _team.b > _team.r else _team, 0.7)
	# #18: each rim overlay and each shadow caster is an extra draw per part. Tiny details
	# (straps, lenses, barrels) get neither; only the major parts cast the unit's shadow.
	var solids: Array = []
	var biggest := 0.0
	for mi in _body.find_children("*", "MeshInstance3D", true, false):
		if not mi.has_meta("glow"):
			var vol := _part_volume(mi as MeshInstance3D)
			solids.append([mi, vol])
			biggest = maxf(biggest, vol)
	for e in solids:
		var mi: MeshInstance3D = e[0]
		var rel: float = e[1] / maxf(biggest, 1e-6)
		if rel >= 0.04:
			mi.material_overlay = rim
		if rel < 0.25:
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_team_base(footprint)

## Neon ring + soft team-coloured pool under a unit.
func _team_base(fp: float) -> void:
	if Look.on("discs"):
		# one quad: contact shadow + thin team ring (#49); the glowing disc hid the unit
		var pm := PlaneMesh.new()
		pm.size = Vector2(fp * 1.36, fp * 1.36)
		# what flies touches no ground: its shadow is fainter, or it looks like a hole in the street
		var base := _mesh(_model_root, pm, Mats.unit_base(_team, 0.85, 0.45 if flying else (0.6 if _foundry == null else 0.92), ring_corners), Vector3(0, 0.03, 0), Vector3.ZERO, true)
		base.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		return
	var ring := _torus(_model_root, fp * 0.42, fp * 0.42 + 0.06, Mats.glow(_team, 2.2), Vector3(0, 0.03, 0))
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var under := _cyl(_model_root, fp * 0.52, fp * 0.52, 0.01, Mats.additive(Color(_team.r, _team.g, _team.b, 0.16)), Vector3(0, 0.015, 0), Vector3.ZERO, 20, true)
	under.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

# --------------------------------------------------------------- buildings
## Local positions (in _model_root space) of steam vents; WorldView puffs steam from them.
var vents: Array = []
var _spin: Node3D

## Team neon outline around a w x d rectangle at height y.
func _trim(y: float, w: float, d: float, mat: Material, t := 0.05) -> void:
	_box(_model_root, Vector3(w, t, t), mat, Vector3(0, y, d * 0.5), true)
	_box(_model_root, Vector3(w, t, t), mat, Vector3(0, y, -d * 0.5), true)
	_box(_model_root, Vector3(t, t, d), mat, Vector3(w * 0.5, y, 0), true)
	_box(_model_root, Vector3(t, t, d), mat, Vector3(-w * 0.5, y, 0), true)

## Brass pipe run with flanges, along x at (y, z).
func _pipe(x0: float, x1: float, y: float, z: float, r: float, mat: Material) -> void:
	_cyl(_model_root, r, r, absf(x1 - x0), mat, Vector3((x0 + x1) * 0.5, y, z), Vector3(0, 0, PI / 2), 8)
	for x in [x0, (x0 + x1) * 0.5, x1]:
		_cyl(_model_root, r * 1.5, r * 1.5, 0.05, mat, Vector3(x, y, z), Vector3(0, 0, PI / 2), 8)

func _stack(pos: Vector3, r: float, h: float, mat: Material, cap: Material) -> void:
	_cyl(_model_root, r * 0.85, r, h, mat, pos + Vector3(0, h * 0.5, 0), Vector3.ZERO, 10)
	_cyl(_model_root, r * 1.15, r * 1.15, 0.08, cap, pos + Vector3(0, h, 0), Vector3.ZERO, 10)
	vents.append(pos + Vector3(0, h + 0.1, 0))

## Distinct silhouettes: HQ = tall tower, barracks = low arched hall + banner,
## factory = sawtooth works with chimneys and crane. Team neon trim on base + roofline.
## A riveted shell on a steel skid, with an amber cross on the top. An opponent
## who has yet to inspect it gets the normal tank or factory model instead.
func _build_sheet_metal() -> void:
	_body = _model_root
	var iron := Mats.metal(Color("404b56"), 0.56, 0.52)
	var zinc := Mats.metal(Color("81939c"), 0.43, 0.48)
	var brass := Mats.metal(Art.BRASS, 0.36, 0.8)
	var warning := Mats.glow(Color("ffb64a"), 1.12)
	var trim := Mats.glow(_team, 1.35)
	var tank := type == GameData.Decoys.TANK
	var w := 1.48 if tank else 2.78
	var d := 0.98 if tank else 2.70
	var roof := 0.78 if tank else 1.42
	_box(_body, Vector3(w, 0.10, d), iron, Vector3(0, 0.08, 0))
	for side in [-1, 1]:
		_box(_body, Vector3(w, 0.06, 0.045), trim, Vector3(0, 0.17, side * d * 0.5), true)
		_box(_body, Vector3(w * 0.94, roof - 0.19, 0.05), zinc, Vector3(0, (roof + 0.15) / 2, side * d * 0.4))
		_box(_body, Vector3(0.05, roof - 0.19, d * 0.8), iron, Vector3(side * w * 0.46, (roof + 0.15) / 2, 0))
		for i in 5:
			_box(_body, Vector3(0.035, roof - 0.2, 0.035), iron, Vector3(w * (i-2) * 0.2, (roof + 0.16) / 2, side * (d * 0.4 + 0.03)))
	_box(_body, Vector3(w * 0.98,0.06,d * 0.89), zinc, Vector3(0,roof,0))
	# Standing seams on the roof and two brass retaining straps.
	for k in range(-4,5):
		_box(_body, Vector3(0.023,0.03,d * 0.88), iron, Vector3(k * w * 0.10,roof+0.035,0))
	for side in [-1,1]:
		_box(_body, Vector3(w,0.04,0.055), brass, Vector3(0,roof+0.04,side * d * 0.42))
		_box(_body, Vector3(0.055,0.04,d * 0.91), brass, Vector3(side * w * 0.47,roof+0.04,0))
	if tank:
		for side in [-1, 1]:
			_box(_body, Vector3(w,0.36,0.23), iron, Vector3(0,0.31,side * 0.52))
			for i in range(-3,4):
				_box(_body,Vector3(0.055,0.04,0.23),brass,Vector3(i*0.21,0.51,side*0.52))
		_cyl(_body,0.39,0.46,0.24,iron,Vector3(0,0.95,0),Vector3.ZERO,8)
		_cyl(_body,0.08,0.085,0.92,zinc,Vector3(-0.73,0.95,0),Vector3(0,0,PI/2),8)
		_cyl(_body,0.11,0.11,0.19,brass,Vector3(-1.11,0.95,0),Vector3(0,0,PI/2),8)
		roof = 1.08
	else:
		for i in 3:
			_cyl(_body,0.13,0.17,0.72,iron,Vector3(-0.92 + i * 0.46,roof + 0.36,-0.85))
			_cyl(_body,0.15,0.15,0.08,warning,Vector3(-0.92 + i * 0.46,roof + 0.67,-0.85),Vector3.ZERO,8,true)
		_box(_body,Vector3(1.2,0.98,0.07),iron,Vector3(0,0.65,1.13))
		for k in 5:
			_box(_body,Vector3(1.16,0.035,0.05),zinc,Vector3(0,0.25+k*0.19,1.18))
		for side in [-1,1]:
			_box(_body,Vector3(0.13,1.18,0.13),brass,Vector3(side*0.67,0.70,1.15))
	for side in [-1, 1]:
		var stripe := _box(_body,Vector3(w * (0.46 if tank else 0.72),0.025,0.08 if tank else 0.16),warning,Vector3(0,roof+0.07,0 if tank else 0.19),true)
		stripe.rotation.y = side * PI / 4
	height = 1.15 if tank else 2.18


func _build_building() -> void:
	_body = _model_root
	var s := footprint
	var hack := faction == "hackers"
	var brass := Mats.metal(Art.BRASS, 0.3, 0.9)
	var brass_d := Mats.metal(Art.BRASS_DARK, 0.4, 0.85)
	var iron := Mats.metal(Color(0.24, 0.25, 0.29), 0.5, 0.6)
	var concrete := Mats.matte(Color(0.3, 0.29, 0.32), 0.85)
	var wall := Mats.metal(Color(0.4, 0.29, 0.2), 0.75, 0.35) if hack else Mats.matte(Color(0.42, 0.42, 0.48), 0.45)
	var roof := Mats.metal(Color(0.2, 0.21, 0.25), 0.6, 0.5)
	var glass := Mats.windows(_team)   # dark glass + team-lit windows, not a solid team slab (#33)
	var team_glow := Mats.glow(_team, 2.6)
	var acc := Mats.glow(Art.faction_accent(faction), 2.2)
	# plinth / footprint pad with neon edge
	_box(_model_root, Vector3(s * 0.98, 0.16, s * 0.98), concrete, Vector3(0, 0.08, 0))
	_trim(0.17, s * 0.98, s * 0.98, Mats.glow(_team, 1.5) if Look.on("discs") else team_glow, 0.045 if Look.on("discs") else 0.06)
	match type:
		"hq":
			if hack:
				height = 3.6
				_box(_model_root, Vector3(s * 0.78, 1.3, s * 0.78), wall, Vector3(0, 0.81, 0))
				_trim(1.47, s * 0.78, s * 0.78, team_glow)
				_box(_model_root, Vector3(s * 0.46, 1.5, s * 0.46), iron, Vector3(0, 2.2, 0))       # server spire
				for side in [-1, 1]:
					_box(_model_root, Vector3(0.05, 1.3, s * 0.3), glass, Vector3(side * s * 0.235, 2.2, 0), true)
					_box(_model_root, Vector3(s * 0.3, 1.3, 0.05), glass, Vector3(0, 2.2, side * s * 0.235), true)
				_box(_model_root, Vector3(s * 0.5, 0.1, s * 0.5), brass, Vector3(0, 2.98, 0))
				_cyl(_model_root, 0.05, 0.1, 1.5, brass, Vector3(0.35, 3.7, 0.35))              # mast
				_sphere(_model_root, 0.11, acc, Vector3(0.35, 4.48, 0.35), true)
				_cyl(_model_root, 0.6, 0.06, 0.2, brass_d, Vector3(-0.45, 3.35, -0.35), Vector3(0.7, 0, 0.5))  # dish
				_spin = Node3D.new()
				_spin.position = Vector3(0, 3.25, 0)
				_model_root.add_child(_spin)
				var holo := _torus(_spin, 0.75, 0.82, team_glow, Vector3.ZERO, Vector3(0.35, 0, 0))
				holo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				_sign(Vector3(0, 1.0, s * 0.395), Vector2(1.6, 0.42), acc)
				_pipe(-s * 0.38, s * 0.38, 0.45, s * 0.41, 0.07, brass)
				_stack(Vector3(-s * 0.3, 1.47, s * 0.28), 0.12, 0.6, brass, iron)
				_stack(Vector3(s * 0.3, 1.47, -s * 0.28), 0.1, 0.5, brass, iron)
			else:
				height = 4.8
				_box(_model_root, Vector3(s * 0.86, 0.8, s * 0.86), brass_d, Vector3(0, 0.56, 0))
				_trim(0.97, s * 0.86, s * 0.86, team_glow)
				_box(_model_root, Vector3(s * 0.56, 3.0, s * 0.56), glass, Vector3(0, 2.45, 0))
				for y in [1.4, 2.1, 2.8, 3.5]:
					_box(_model_root, Vector3(s * 0.59, 0.08, s * 0.59), brass, Vector3(0, y, 0))
				for cx in [-1, 1]:
					for cz in [-1, 1]:
						_box(_model_root, Vector3(0.06, 3.0, 0.06), team_glow, Vector3(cx * s * 0.285, 2.45, cz * s * 0.285), true)
				_box(_model_root, Vector3(s * 0.38, 0.6, s * 0.38), brass, Vector3(0, 4.2, 0))
				_trim(4.5, s * 0.38, s * 0.38, team_glow)
				_cyl(_model_root, 0.02, 0.08, 1.0, brass, Vector3(0, 5.0, 0))
				_sphere(_model_root, 0.09, Mats.glow(Color(1, 0.15, 0.1), 3.0), Vector3(0, 5.5, 0), true)
				_sign(Vector3(0, 0.62, s * 0.435), Vector2(2.0, 0.34), Mats.glow(Art.AMBER, 2.4))
				_pipe(-s * 0.4, s * 0.4, 0.3, -s * 0.44, 0.08, brass)
				_stack(Vector3(-s * 0.33, 0.97, -s * 0.3), 0.12, 0.7, brass, iron)
			var l := OmniLight3D.new()
			l.light_color = _team
			l.light_energy = 1.2
			l.omni_range = 7.0
			l.position = Vector3(0, 2.5, 0)
			_model_root.add_child(l)
		"barracks":
			height = 1.9
			_box(_model_root, Vector3(s * 0.86, 0.9, s * 0.72), wall, Vector3(0, 0.61, 0))
			var arch := _cyl(_model_root, s * 0.36, s * 0.36, s * 0.86, roof, Vector3(0, 1.06, 0), Vector3(0, 0, PI / 2), 14)
			arch.scale = Vector3(1, 1, 0.55)
			_trim(1.07, s * 0.86, s * 0.72, team_glow)
			# big lit door + banner pole
			_box(_model_root, Vector3(1.1, 0.7, 0.05), Mats.emissive(_team, 1.4), Vector3(0, 0.52, s * 0.365), true)
			_cyl(_model_root, 0.03, 0.03, 1.8, brass, Vector3(s * 0.38, 1.05, s * 0.3))
			_box(_model_root, Vector3(0.5, 0.32, 0.03), team_glow, Vector3(s * 0.38 - 0.27, 1.75, s * 0.3), true)
			if hack:
				_box(_model_root, Vector3(0.5, 0.3, 0.5), iron, Vector3(-0.5, 1.4, -0.25))     # rooftop rig
				_cyl(_model_root, 0.18, 0.18, 0.05, Mats.glow(Art.LIME, 1.6), Vector3(-0.5, 1.57, -0.25), Vector3.ZERO, 12, true)
				_sign(Vector3(-0.75, 0.95, s * 0.365), Vector2(0.6, 0.25), acc)
			else:
				for x in [-0.75, 0.75]:
					_cyl(_model_root, 0.09, 0.09, 0.9, brass, Vector3(x, 0.61, s * 0.37))
				_sign(Vector3(0, 1.0, s * 0.37), Vector2(1.1, 0.2), Mats.glow(Art.AMBER, 2.2))
			_pipe(-s * 0.42, s * 0.42, 0.35, -s * 0.37, 0.06, brass)
			_stack(Vector3(-s * 0.3, 1.06, -s * 0.22), 0.1, 0.55, brass, iron)
		"factory":
			height = 2.6
			_box(_model_root, Vector3(s * 0.9, 1.1, s * 0.82), wall, Vector3(0, 0.71, 0))
			_trim(1.27, s * 0.9, s * 0.82, team_glow)
			for i in 3:
				var z := -s * 0.27 + i * s * 0.27
				var tooth := _box(_model_root, Vector3(s * 0.9, 0.06, s * 0.3), roof, Vector3(0, 1.42, z))
				tooth.rotation.x = -0.5
				_box(_model_root, Vector3(s * 0.88, 0.26, 0.03), Mats.emissive(Art.AMBER, 1.4), Vector3(0, 1.42, z - s * 0.13), true)
			_box(_model_root, Vector3(1.3, 0.85, 0.05), Mats.emissive(Color(1.0, 0.45, 0.1), 2.0), Vector3(0, 0.6, s * 0.415), true)
			_box(_model_root, Vector3(1.4, 0.06, 0.06), team_glow, Vector3(0, 1.06, s * 0.42), true)
			_stack(Vector3(s * 0.3, 1.27, -s * 0.28), 0.17, 1.5, brass, iron)
			_stack(Vector3(s * 0.08, 1.27, -s * 0.3), 0.14, 1.15, brass, iron)
			# gantry crane
			_box(_model_root, Vector3(0.08, 1.7, 0.08), brass_d, Vector3(-s * 0.42, 0.95, s * 0.36))
			_box(_model_root, Vector3(0.08, 1.7, 0.08), brass_d, Vector3(-s * 0.42, 0.95, -s * 0.36))
			_box(_model_root, Vector3(0.1, 0.1, s * 0.8), brass, Vector3(-s * 0.42, 1.8, 0))
			_box(_model_root, Vector3(0.03, 0.5, 0.03), iron, Vector3(-s * 0.42, 1.5, 0.1))
			var gear := _cyl(_model_root, 0.42, 0.42, 0.08, brass, Vector3(s * 0.455, 0.8, 0.2), Vector3(0, 0, PI / 2), 10)
			gear.name = "gear"
			_pipe(-s * 0.4, s * 0.4, 0.35, s * 0.42, 0.06, brass)
			if hack:
				_sign(Vector3(-0.85, 1.0, s * 0.415), Vector2(0.55, 0.22), acc)
		_:
			height = 1.5
			_box(_model_root, Vector3(s * 0.8, 1.2, s * 0.8), wall, Vector3(0, 0.7, 0))

## Construction scaffold (amber neon wireframe); the model rises with progress.
func _foundry_scaffold(s: float) -> void:
	var iron := Mats.metal(Color(0.16, 0.12, 0.08), 0.5, 0.6)
	var plank := Mats.metal(Color(0.13, 0.09, 0.055), 0.9, 0.0)
	var top := maxf(height * 1.05, 0.7)
	for cx in [-1, 1]:
		for cz in [-1, 1]:
			var at := Vector3(cx * s * 0.49, 0, cz * s * 0.49)
			_box(_scaffold, Vector3(0.07, top, 0.07), iron, at + Vector3(0, top * 0.5, 0))
			_box(_scaffold, Vector3(0.10, 0.12, 0.10), Mats.glow(_team, 2.2), at + Vector3(0, top + 0.08, 0), true)
	for side in [-1, 1]:
		for m in [-0.16, 0.16]:
			_box(_scaffold, Vector3(0.05, top, 0.05), iron, Vector3(m * s, top * 0.5, side * s * 0.49))
			_box(_scaffold, Vector3(0.05, top, 0.05), iron, Vector3(side * s * 0.49, top * 0.5, m * s))
		for y in [top * 0.45, top * 0.92]:
			_box(_scaffold, Vector3(s, 0.03, 0.15), plank, Vector3(0, y, side * s * 0.52))
			_box(_scaffold, Vector3(0.15, 0.03, s), plank, Vector3(side * s * 0.52, y, 0))
		var brace := _box(_scaffold, Vector3(s * 1.02, 0.03, 0.03), iron, Vector3(0, top * 0.5, side * s * 0.50))
		brace.rotation.z = side * atan2(top, s) * 0.8
	var bp := Node3D.new()                 # update_from lifts it as the walls grow
	bp.name = "buildplane"
	_scaffold.add_child(bp)
	_scaffold.visible = false

func _build_scaffold() -> void:
	var s := footprint
	_scaffold = Node3D.new()
	add_child(_scaffold)
	# team-coloured corner posts (whose site), amber rails at energy ~1.2 so they don't bloom white
	var wire := Mats.glow(Art.AMBER, 1.2)
	var post := Mats.glow(_team, 1.4)
	if Foundry.on():                       # iron poles and rails with a lantern of the owner on each corner
		_foundry_scaffold(s)
		return
	for cx in [-1, 1]:
		for cz in [-1, 1]:
			_box(_scaffold, Vector3(0.08, height, 0.08), post, Vector3(cx * s * 0.47, height * 0.5, cz * s * 0.47), true)
	for y in [height * 0.33, height * 0.66, height]:
		_box(_scaffold, Vector3(s * 0.94, 0.04, 0.04), wire, Vector3(0, y, s * 0.47), true)
		_box(_scaffold, Vector3(s * 0.94, 0.04, 0.04), wire, Vector3(0, y, -s * 0.47), true)
		_box(_scaffold, Vector3(0.04, 0.04, s * 0.94), wire, Vector3(s * 0.47, y, 0), true)
		_box(_scaffold, Vector3(0.04, 0.04, s * 0.94), wire, Vector3(-s * 0.47, y, 0), true)
	# build line: a thin frame at the current build height (a full plane washed the site white)
	var bp := Node3D.new()
	bp.name = "buildplane"
	bp.position = Vector3(0, 0.1, 0)
	_scaffold.add_child(bp)
	var edge := Mats.glow(Art.AMBER, 1.3)
	for sz in [1, -1]:
		_box(bp, Vector3(s * 0.94, 0.05, 0.05), edge, Vector3(0, 0, sz * s * 0.47), true)
		_box(bp, Vector3(0.05, 0.05, s * 0.94), edge, Vector3(sz * s * 0.47, 0, 0), true)
	_box(bp, Vector3(s * 0.94, 0.02, s * 0.94), Mats.additive(Color(1.0, 0.6, 0.2, 0.08)), Vector3.ZERO, true)
	_scaffold.visible = false

func _sign(pos: Vector3, size: Vector2, mat: Material) -> void:
	_box(_model_root, Vector3(size.x, size.y, 0.05), Mats.matte(Color(0.02, 0.02, 0.03)), pos)
	_box(_model_root, Vector3(size.x * 0.9, 0.035, 0.07), mat, pos + Vector3(0, size.y * 0.3, 0), true)
	_box(_model_root, Vector3(size.x * 0.9, 0.035, 0.07), mat, pos - Vector3(0, size.y * 0.3, 0), true)
	_box(_model_root, Vector3(size.x * 0.6, size.y * 0.25, 0.07), mat, pos, true)

# --------------------------------------------------------------- resources
func _build_resource() -> void:
	height = 0.9
	footprint = 1.2
	var brass := Mats.metal(Color(0.85, 0.62, 0.25), 0.25, 1.0)
	var glow := Mats.glow(Art.AMBER, 1.8)
	var rng := RandomNumberGenerator.new()
	rng.seed = id * 7919
	_body = _model_root
	for i in 6:
		var a := rng.randf() * TAU
		var r := rng.randf_range(0.0, 0.38)
		var h := rng.randf_range(0.25, 0.8)
		var c := _cyl(_model_root, rng.randf_range(0.06, 0.13), rng.randf_range(0.1, 0.18), h, brass, Vector3(cos(a) * r, h * 0.5, sin(a) * r), Vector3(rng.randf_range(-0.3, 0.3), 0, rng.randf_range(-0.3, 0.3)), 8)
		c.name = "pipe%d" % i
	var gear := _cyl(_model_root, 0.3, 0.3, 0.06, brass, Vector3(0.15, 0.25, -0.1), Vector3(1.2, 0.3, 0), 10)
	gear.name = "gear"
	_cyl(_model_root, 0.42, 0.5, 0.03, Mats.additive(Color(1.0, 0.6, 0.2, 0.25)), Vector3(0, 0.02, 0), Vector3.ZERO, 16, true)
	_sphere(_model_root, 0.08, glow, Vector3(-0.1, 0.55, 0.1), true)

func _build_ring() -> void:
	var c := Color(0.3, 1.0, 0.4)
	if owner_id < 0:
		c = Art.AMBER
	# selection ring sits well outside the team ring (units) / plinth (buildings) so it reads
	var rr := footprint * (0.66 if kind == "unit" else 0.62)
	_ring = _torus(self, rr, rr + (0.1 if kind == "unit" else 0.14), Mats.glow(c, 3.2), Vector3(0, 0.06, 0))
	_ring.scale = Vector3.ONE
	_ring.visible = false

func set_ring_color(c: Color) -> void:
	if _ring:
		_ring.material_override = Mats.glow(c, 3.2)

# --------------------------------------------------------------- ruleset v2 (#50)
## Types only ruleset v2 fields (docs/spec-v2.md §2). v1 entities never reach these builders,
## so v1 matches draw exactly as before. Kenney kit pieces come from art_manifest.json
## ("model.unit.siege.*", "model.part.*"); every one has a procedural fallback.
const V2_UNITS := ["antiarmor", "siege", "drone", "mech", "raider", "airship", "crawler"]
const V2_BUILDINGS := ["depot", "turret", "lab", "sensor", "bastion", "refinery", "lamp"]
const GROUND_RING := preload("res://render/shaders/ground_ring.gdshader")
## Drone flight height (tiles) above the street; it bobs a little around it.
const FLY_ALT := 1.7
## Unowned mast neon: pale violet-white, apart from both team colours and the brass amber.
const MAST_NEUTRAL := Color(0.8, 0.76, 1.0)
## Anti-armour charge glow (launcher mouth, its shots): hot orange, apart from brass amber.
const CHARGE_COL := Color(1.0, 0.4, 0.1)

var flying := false
var alt := FLY_ALT              # how high it flies
var _light: MeshInstance3D      # Lamplighters: the ground it lights (docs/lamplighters.md)
var lit_radius := 0.0           # the same in the new look, where LitGround draws all of it together
var lit_on := false
var _lantern: Node3D            # a lamp's flame, out when the chain behind it is cut
var _legs_on: Array = []        # Caravan's building (docs/caravan.md), its legs: where hip and foot belong, where the foot stands
var _risen := 0.0               # 0 = it stands on the ground, 1 = on its legs
var _gait := 0.0                # how far it is in a step, 0..1
var _pace := 1.0                # length of a step, tiles
var _heading := Vector3.RIGHT
var _walked_from := Vector3.ZERO
var _walk_alt := WALK_ALT
var _drawn_legs := false        # new look: its legs are cut from the drawing of the flagship
var _shade: MeshInstance3D      # its shadow while it walks
var lift := 0.0                 # how high it is drawn above the street
var _hull: MeshInstance3D       # airship
var _hull_size := Vector2.ZERO  # its length and width
var _hull_col := Color.BLACK
var _ribs: Array = []           # MeshInstance3D: they glow through when the skin burns
var _hull_fire: StandardMaterial3D
var _flames: Array = []         # CPUParticles3D: they ride with the ship (burning)
var _fire_light: OmniLight3D
## Jammed building (Hackers tank `jam`): its neon stutters and its head twitches. WorldView
## sets it from jam events (or a view `jammed` flag) and adds the static sparks.
var jammed := false
var jam_event := false         # WorldView: a jam event's duration is still running
var _view_jammed := false
var cloaked := false
var _jam_shown := false
var _jam_t := 0.0
var _glow_nodes: Array = []    # a building's glow meshes, cached on its first jam
var _rotors: Array = []
var _tip: Node3D               # weapon tip marker: launcher, mortar, turret head
var _cap_mat: ShaderMaterial   # mast capture ring
var _glass: ShaderMaterial     # new look: what burns in a mast's tube
var _orb: MeshInstance3D       # mast crown / sensor light
var _ping: MeshInstance3D      # sensor listening ring

## Cylinder from a to b (lattice legs, braces, gun tubes) in `parent` space; `r_top` at b.
func _strut(parent: Node3D, a: Vector3, b: Vector3, r: float, mat: Material, r_top := -1.0, sides := 6) -> MeshInstance3D:
	var d := b - a
	var mi := _cyl(parent, r if r_top < 0.0 else r_top, r, d.length(), mat, (a + b) * 0.5, Vector3.ZERO, sides)
	var y := d.normalized()
	var x := y.cross(Vector3.FORWARD if absf(y.z) < 0.9 else Vector3.RIGHT).normalized()
	mi.basis = Basis(x, y, x.cross(y))
	return mi

## A manifest model part (Kenney kit piece) under `parent`, painted from its entry; null when
## the model is missing or models are off (the caller then draws a procedural stand-in).
func _part(id: String, parent: Node3D, fit: float, pos: Vector3, yaw := 0.0) -> Node3D:
	var e := Models.first(["%s.%s" % [id, faction], id])
	if e.is_empty():
		return null
	var m := Models.placed(str(e.path), 0.0, fit, yaw + float(e.get("yaw", 0.0)))
	if m == null:
		return null
	m.position = pos
	parent.add_child(m)
	_glow_surfs.append_array(Models.paint(m, e, _team))
	return m

## Attach `prop` to a skinned model's bone (else to _body), placed at `xf` in _body space from
## the rest pose, so it sits right before the first animation frame and then follows the bone.
func _ride_bone(bone: String, prop: Node3D, xf: Transform3D) -> void:
	for n in _body.find_children("*", "Skeleton3D", true, false):
		var sk: Skeleton3D = n
		var bi := sk.find_bone(bone)
		if bi < 0:
			continue
		var ba := BoneAttachment3D.new()
		ba.bone_name = bone
		sk.add_child(ba)
		ba.add_child(prop)
		prop.transform = sk.get_bone_global_rest(bi).affine_inverse() * Models._rel(sk, _body).affine_inverse() * xf
		return
	_body.add_child(prop)
	prop.transform = xf

func _no_shadows(n: Node) -> void:
	for gi in n.find_children("*", "GeometryInstance3D", true, false):
		(gi as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

# ---- units
func _build_v2_unit() -> void:
	if type != "drone" and type != "mech" and Foundry.has("%s_%s" % [type, faction]):
		_build_foundry_unit("%s_%s" % [type, faction], type)      # the new look has a model of its own for it
		return
	match type:
		"antiarmor":
			_build_antiarmor()
		"raider":
			_build_raider()
		"siege":
			_build_siege()
		"drone":
			_build_drone()
		"airship":
			_build_airship_plain()
		"crawler":
			_build_crawler()
		"mech":
			_build_mech(Array(data.get("loadout", [])) if data.get("loadout") is Array else [])

## Mech (the v2 mechs prototype, docs/mechs.md): a two-legged walker drawn from its loadout. Hackers get a brass
## boiler cab, Suits a steel one, both with a team visor. The weapon rides a turret that turns to the target: the
## gatling is a rotary cluster of barrels, the lance a long spear with the hot orange charge at its point. Plating
## hangs armour slabs on the cab and shins (two platings: heavier slabs and pauldrons); servos add glowing pistons on
## the legs and a back exhaust. The legs swing in code (_walk_legs) at the real speed.
func _build_mech(lo: Array) -> void:
	_body = Node3D.new()
	_model_root.add_child(_body)
	var hack := faction == "hackers"
	var plates := lo.count("plating")
	var servos := lo.count("servos")
	var shell := Mats.metal(Art.BRASS, 0.35, 0.9) if hack else Mats.metal(Color(0.5, 0.52, 0.6), 0.35, 0.75)
	var dark := Mats.metal(Color(0.18, 0.19, 0.23), 0.5, 0.6)
	var armour := Mats.metal(Color(0.3, 0.31, 0.35), 0.55, 0.7)
	var team_glow := Mats.glow(_team, 2.6)
	var hip_y := 0.78
	# legs: a hip pivot each, thigh and shin struts, a flat foot; swung about the hip (rotation.z)
	for side in [-1, 1]:
		var leg := Node3D.new()
		leg.position = Vector3(0, hip_y, side * 0.27)
		_body.add_child(leg)
		var knee := Vector3(0.12, -0.4, side * 0.06)
		var ankle := Vector3(-0.02, -hip_y + 0.08, side * 0.08)
		_strut(leg, Vector3.ZERO, knee, 0.07, dark, 0.06, 8)
		_strut(leg, knee, ankle, 0.06, shell, 0.05, 8)
		_sphere(leg, 0.075, dark, knee)
		_box(leg, Vector3(0.32, 0.06, 0.16), dark, ankle + Vector3(0.05, -0.04, 0))
		if plates > 0:
			_box(leg, Vector3(0.07, 0.3, 0.15 + 0.03 * plates), armour, (knee + ankle) * 0.5 + Vector3(0.07, 0, 0))
		for k in servos:
			var off := Vector3(-0.08, 0, side * (0.05 + 0.04 * k))
			_strut(leg, Vector3(-0.05, -0.08, 0) + off, knee + Vector3(-0.08, -0.1, 0) + off, 0.022, Mats.glow(Art.CYAN, 2.2), -1.0, 6)
		_legs.append(leg)
	_leg_spec = {"stride": 0.8, "swing": 26.0 if servos == 0 else 32.0, "max_rate": 2.8}
	# hips and cab
	_box(_body, Vector3(0.26, 0.14, 0.62), dark, Vector3(0, hip_y + 0.02, 0))                    # hip bar
	var cab_y := hip_y + 0.32
	_box(_body, Vector3(0.52, 0.4, 0.42), shell, Vector3(-0.02, cab_y, 0))
	_box(_body, Vector3(0.05, 0.09, 0.32), team_glow, Vector3(0.25, cab_y + 0.08, 0), true)       # visor
	_box(_body, Vector3(0.5, 0.04, 0.44), team_glow, Vector3(-0.02, cab_y - 0.18, 0), true)       # waist band
	if hack:
		_cyl(_body, 0.06, 0.08, 0.34, dark, Vector3(-0.22, cab_y + 0.36, 0.14), Vector3.ZERO, 8)  # boiler stack
	else:
		_box(_body, Vector3(0.18, 0.06, 0.4), dark, Vector3(-0.1, cab_y + 0.26, 0))               # sensor ridge
	if plates > 0:
		for side in [-1, 1]:
			_box(_body, Vector3(0.44, 0.32, 0.05 + 0.03 * plates), armour, Vector3(-0.02, cab_y, side * (0.23 + 0.015 * plates)))
		if plates > 1:
			for side in [-1, 1]:
				var pd := _sphere(_body, 0.14, armour, Vector3(-0.02, cab_y + 0.2, side * 0.24))
				pd.scale = Vector3(1.2, 0.7, 1.0)
	if servos > 0:
		for k in servos:
			_cyl(_body, 0.045, 0.06, 0.18, dark, Vector3(-0.3, cab_y + 0.05 - 0.12 * k, 0.1 - 0.2 * k), Vector3(0, 0, PI / 2), 8)
			_sphere(_body, 0.04, Mats.glow(Art.CYAN, 2.4), Vector3(-0.4, cab_y + 0.05 - 0.12 * k, 0.1 - 0.2 * k), true)
	# weapon on a turret that aims at the target
	_turret = Node3D.new()
	_turret.position = Vector3(0.0, cab_y + 0.08, 0)
	_body.add_child(_turret)
	var arm_z := -0.33
	_box(_turret, Vector3(0.18, 0.16, 0.12), dark, Vector3(0.02, 0, arm_z + 0.06))                # shoulder mount
	_tip = Node3D.new()
	if lo.has("lance"):
		var charge := Mats.glow(CHARGE_COL, 2.8)
		_strut(_turret, Vector3(-0.2, 0, arm_z), Vector3(0.78, 0, arm_z), 0.05, shell, 0.025, 8)
		for i in 3:
			_torus(_turret, 0.05, 0.085, Mats.glow(_team, 2.0), Vector3(0.1 + 0.18 * i, 0, arm_z), Vector3(0, 0, PI / 2))
		_sphere(_turret, 0.07, charge, Vector3(0.82, 0, arm_z), true)
		_tip.position = Vector3(0.86, 0, arm_z)
	else:
		_cyl(_turret, 0.1, 0.1, 0.2, dark, Vector3(0.05, 0, arm_z), Vector3(0, 0, PI / 2), 10)  # drum
		for i in 4:
			var a := i * PI * 0.5
			var o := Vector3(0, cos(a) * 0.045, sin(a) * 0.045 + arm_z)
			_strut(_turret, Vector3(0.12, 0, 0) + o, Vector3(0.6, 0, 0) + o, 0.018, shell, -1.0, 6)
		_torus(_turret, 0.05, 0.075, Mats.glow(_team, 2.0), Vector3(0.56, 0, arm_z), Vector3(0, 0, PI / 2))
		_tip.position = Vector3(0.64, 0, arm_z)
	_turret.add_child(_tip)
	height = _turret.position.y + 0.3
	footprint = 1.25
	_body.scale = Vector3.ONE * (1.0 + 0.04 * plates)
	height *= _body.scale.y
	_no_shadows(_turret)
	_team_base(footprint)

## Spanner / Liquidator: the faction's rifleman a size up, with a charge launcher over the left
## shoulder (brass tube, the hot orange charge in its mouth) and a charge pack on the back.
func _build_antiarmor() -> void:
	if not _build_unit_model("infantry"):
		_build_unit("infantry")
	var hb := height / maxf(_body.scale.y, 0.01)    # unit height in _body space
	var brass := Mats.metal(Art.BRASS, 0.35, 0.9)
	var dark := Mats.metal(Color(0.2, 0.21, 0.25), 0.5, 0.6)
	var charge := Mats.glow(CHARGE_COL, 2.6)
	# launcher: a tube along +x (the facing) resting on the left shoulder (-z)
	var rig := Node3D.new()
	_cyl(rig, 0.065 * hb, 0.065 * hb, 0.64 * hb, brass, Vector3(0.04 * hb, 0, 0), Vector3(0, 0, PI / 2), 10)
	_cyl(rig, 0.085 * hb, 0.08 * hb, 0.08 * hb, dark, Vector3(0.35 * hb, 0, 0), Vector3(0, 0, PI / 2), 10)   # mouth collar
	_cyl(rig, 0.08 * hb, 0.075 * hb, 0.07 * hb, dark, Vector3(-0.27 * hb, 0, 0), Vector3(0, 0, PI / 2), 10)  # breech
	_sphere(rig, 0.06 * hb, charge, Vector3(0.39 * hb, 0, 0), true)                                         # the charge
	_box(rig, Vector3(0.05, 0.09, 0.03) * hb, dark, Vector3(0.02 * hb, -0.09 * hb, 0))                      # grip
	_tip = Node3D.new()
	_tip.position = Vector3(0.44 * hb, 0, 0)
	rig.add_child(_tip)
	_ride_bone("torso", rig, Transform3D(Basis(), Vector3(0.02, 0.74, -0.21) * hb))
	# charge pack: a squat canister on the back with a glowing gauge
	var pack := Node3D.new()
	_box(pack, Vector3(0.16, 0.26, 0.26) * hb, dark, Vector3.ZERO)
	_cyl(pack, 0.055 * hb, 0.055 * hb, 0.3 * hb, brass, Vector3(-0.04 * hb, 0.0, 0.0), Vector3(PI / 2, 0, 0), 8)
	_box(pack, Vector3(0.02, 0.14, 0.1) * hb, charge, Vector3(-0.09 * hb, 0.02 * hb, 0), true)
	_ride_bone("torso", pack, Transform3D(Basis(), Vector3(-0.17, 0.57, 0.0) * hb))
	_no_shadows(rig)
	_no_shadows(pack)
	# a size up from the rifleman, so the two read apart in a crowd
	_body.scale *= 1.12
	height *= 1.12

## Skimmer / Repo Rider (raider): the rifleman on a hover board with a team-lit jet and a swept-back fin, a size
## down from the rifleman so a raiding party reads as fast and light.
func _build_raider() -> void:
	if not _build_unit_model("infantry"):
		_build_unit("infantry")
	var hb := height / maxf(_body.scale.y, 0.01)
	var dark := Mats.metal(Color(0.2, 0.21, 0.25), 0.5, 0.6)
	var brass := Mats.metal(Art.BRASS, 0.35, 0.9)
	_box(_body, Vector3(0.78, 0.05, 0.36) * hb, dark, Vector3(0, 0.03 * hb, 0))                    # the board
	_box(_body, Vector3(0.7, 0.025, 0.3) * hb, Mats.glow(_team, 2.6), Vector3(0, -0.005 * hb, 0), true)   # its glow
	_box(_body, Vector3(0.08, 0.2, 0.04) * hb, brass, Vector3(-0.38 * hb, 0.12 * hb, 0))           # tail fin
	_cyl(_body, 0.05 * hb, 0.07 * hb, 0.1 * hb, dark, Vector3(-0.4 * hb, 0.04 * hb, 0), Vector3(0, 0, PI / 2), 8)
	_body.scale *= 0.92
	height *= 0.92

## Slag Still / Brass Exchange (refinery, +30% brass at depots within 6 tiles): a squat vat of molten brass under a
## stack. Hackers: a scrap-built still with a copper coil and a tall chimney venting amber; Suits: a polished
## steel pressure tank with a brass band, a glass gauge and a short flue. Both have an amber window and a team trim.
func _build_refinery(s: float) -> void:
	var hack := faction == "hackers"
	var brass := Mats.metal(Art.BRASS, 0.3, 0.9)
	var brass_d := Mats.metal(Art.BRASS_DARK, 0.4, 0.85)
	var iron := Mats.metal(Color(0.24, 0.25, 0.29), 0.5, 0.6)
	var copper := Mats.metal(Color(0.72, 0.4, 0.22), 0.3, 0.9)
	var steel := Mats.metal(Color(0.8, 0.82, 0.88), 0.25, 0.75)
	var team_glow := Mats.glow(_team, 2.6)
	var amber := Mats.glow(Art.AMBER, 2.6)
	var vat := Mats.metal(Color(0.82, 0.58, 0.26), 0.35, 0.8) if hack else steel
	# the vat, a collar and an amber window at the brass line
	_cyl(_model_root, s * 0.32, s * 0.36, 0.78, vat, Vector3(-s * 0.1, 0.55, s * 0.05), Vector3.ZERO, 14)
	_cyl(_model_root, s * 0.34, s * 0.34, 0.07, brass if not hack else copper, Vector3(-s * 0.1, 0.9, s * 0.05), Vector3.ZERO, 14)
	_cyl(_model_root, s * 0.2, s * 0.3, 0.12, iron, Vector3(-s * 0.1, 1.0, s * 0.05), Vector3.ZERO, 14)
	_box(_model_root, Vector3(0.05, 0.3, s * 0.24), amber, Vector3(-s * 0.1 + s * 0.35, 0.55, s * 0.05), true)
	_cyl(_model_root, s * 0.37, s * 0.37, 0.04, team_glow, Vector3(-s * 0.1, 0.2, s * 0.05), Vector3.ZERO, 14, true)
	if hack:
		# chimney with an amber vent, a copper coil of pipe running to a side drum
		_cyl(_model_root, 0.09, 0.13, 1.0, iron, Vector3(-s * 0.1, 1.55, s * 0.05), Vector3.ZERO, 8)
		_cyl(_model_root, 0.11, 0.09, 0.05, amber, Vector3(-s * 0.1, 2.07, s * 0.05), Vector3.ZERO, 8, true)
		_cyl(_model_root, 0.05, 0.05, s * 0.5, copper, Vector3(s * 0.2, 0.62, s * 0.05), Vector3(0, 0, PI / 2), 8)
		_cyl(_model_root, 0.16, 0.16, 0.34, copper, Vector3(s * 0.38, 0.35, -s * 0.2), Vector3.ZERO, 10)
		_box(_model_root, Vector3(0.1, 0.5, 0.1), iron, Vector3(s * 0.35, 0.4, s * 0.3))
	else:
		# short flue, a brass pressure band, a glass gauge and a gantry rail
		_cyl(_model_root, 0.08, 0.1, 0.5, steel, Vector3(-s * 0.1, 1.3, s * 0.05), Vector3.ZERO, 10)
		_cyl(_model_root, s * 0.325, s * 0.325, 0.06, brass, Vector3(-s * 0.1, 0.5, s * 0.05), Vector3.ZERO, 14)
		_cyl(_model_root, 0.13, 0.13, 0.04, amber, Vector3(s * 0.34, 0.8, -s * 0.2), Vector3(0, 0, PI / 2), 12, true)
		_box(_model_root, Vector3(0.5, 0.34, 0.34), steel, Vector3(s * 0.34, 0.33, -s * 0.2))
		_box(_model_root, Vector3(0.52, 0.04, 0.04), brass, Vector3(s * 0.34, 0.54, -s * 0.2))
	height = 2.1 if hack else 1.5

## Slag Spitter / Rail Nest (bastion, anti-armour static defence): a squat armoured emplacement behind a splayed
## shield plate, with a long barrel on a turntable whose muzzle glows the charge orange. It is the turret's heavier
## cousin: wider base, a plate each side, and the barrel twice the length.
func _build_bastion(s: float) -> void:
	var hack := faction == "hackers"
	var brass := Mats.metal(Art.BRASS, 0.3, 0.9)
	var iron := Mats.metal(Color(0.22, 0.23, 0.27), 0.5, 0.6)
	var plate := Mats.metal(Art.BRASS_DARK, 0.4, 0.85) if hack else Mats.metal(Color(0.42, 0.44, 0.5), 0.4, 0.65)
	var team_glow := Mats.glow(_team, 2.6)
	var charge := Mats.glow(CHARGE_COL, 2.8)
	_cyl(_model_root, s * 0.36, s * 0.42, 0.42, plate, Vector3(0, 0.37, 0), Vector3.ZERO, 8)
	_cyl(_model_root, s * 0.37, s * 0.37, 0.05, team_glow, Vector3(0, 0.6, 0), Vector3.ZERO, 8, true)
	for side in [-1, 1]:
		_box(_model_root, Vector3(0.12, 0.7, s * 0.42), plate, Vector3(s * 0.34, 0.55, side * s * 0.3))     # shield plates
		_box(_model_root, Vector3(0.05, 0.5, 0.05), charge, Vector3(s * 0.4, 0.55, side * s * 0.5), true)
	_turret = Node3D.new()
	_turret.position = Vector3(0, 0.78, 0)
	_model_root.add_child(_turret)
	_box(_turret, Vector3(0.7, 0.3, 0.5), iron, Vector3(0, 0.1, 0))
	_cyl(_turret, 0.07, 0.07, 1.1, brass, Vector3(0.8, 0.14, 0), Vector3(0, 0, PI / 2), 10)               # barrel
	_cyl(_turret, 0.1, 0.09, 0.14, iron, Vector3(1.28, 0.14, 0), Vector3(0, 0, PI / 2), 10)               # muzzle collar
	_sphere(_turret, 0.08, charge, Vector3(1.32, 0.14, 0), true)
	_box(_turret, Vector3(0.05, 0.1, 0.38), team_glow, Vector3(-0.36, 0.2, 0), true)
	_tip = Node3D.new()
	_tip.position = Vector3(1.38, 0.14, 0)
	_turret.add_child(_tip)
	height = 1.5

## Pipe Mortar / Auditor: a low hover hauler (Kenney craft_cargoB / A in copper / steel, manifest
## model.unit.siege.*) carrying a stubby mortar cocked at 50 degrees on a turntable. The
## turntable turns to the target, the tube recoils, the shell leaves its mouth (_tip).
func _build_siege() -> void:
	if not _build_unit_model():
		_build_siege_hull()
	var hack := faction == "hackers"
	var tube := Mats.metal(Art.BRASS, 0.35, 0.9) if hack else Mats.metal(Color(0.24, 0.25, 0.3), 0.4, 0.75)
	var base := Mats.metal(Art.BRASS_DARK, 0.4, 0.85) if hack else Mats.metal(Color(0.45, 0.47, 0.53), 0.4, 0.6)
	var ring := Mats.glow(Art.LIME if hack else Art.AMBER, 2.4)
	_turret = Node3D.new()
	_turret.position = Vector3(-0.12, height * 0.9, 0)
	_body.add_child(_turret)
	_cyl(_turret, 0.3, 0.34, 0.12, base, Vector3(0, 0.06, 0), Vector3.ZERO, 14)          # turntable
	for side in [-1, 1]:
		_box(_turret, Vector3(0.2, 0.3, 0.07), base, Vector3(0, 0.25, side * 0.2))       # trunnion cheeks
	var el := deg_to_rad(50.0)
	var dir := Vector3(cos(el), sin(el), 0)
	var pivot := Vector3(0, 0.3, 0)
	_strut(_turret, pivot - dir * 0.2, pivot + dir * 0.62, 0.13, tube, 0.155, 12)
	_sphere(_turret, 0.15, base, pivot)                                                   # breech
	_torus(_turret, 0.13, 0.19, ring, pivot + dir * 0.58, Vector3(0, 0, el - PI / 2))     # muzzle band
	_box(_turret, Vector3(0.05, 0.06, 0.2), Mats.glow(_team, 2.4), Vector3(-0.2, 0.2, 0), true)   # team sight
	_tip = Node3D.new()
	_tip.position = pivot + dir * 0.72
	_turret.add_child(_tip)
	height = maxf(height, _turret.position.y + _tip.position.y)
	_no_shadows(_turret)

## Procedural siege hull when the kit model is missing (models off).
func _build_siege_hull() -> void:
	_body = Node3D.new()
	_model_root.add_child(_body)
	var hack := faction == "hackers"
	var hull := Mats.metal(Color(0.42, 0.28, 0.16), 0.6, 0.5) if hack else Mats.metal(Color(0.45, 0.47, 0.53), 0.4, 0.6)
	var dark := Mats.metal(Color(0.2, 0.21, 0.25), 0.5, 0.6)
	var team_glow := Mats.glow(_team, 2.6)
	_box(_body, Vector3(1.4, 0.3, 0.9), hull, Vector3(0, 0.3, 0))
	for side in [-1, 1]:
		_box(_body, Vector3(1.5, 0.22, 0.22), dark, Vector3(0, 0.13, side * 0.46))           # treads
		_box(_body, Vector3(1.42, 0.04, 0.04), team_glow, Vector3(0, 0.46, side * 0.45), true)
	height = 0.5
	footprint = 1.75
	_team_base(footprint)

## Gyro Drone (Suits, flying): a brass gyro hull with a team-lit band, a red eye and a nose gun,
## four arms with spinning rotor discs. It hovers at FLY_ALT over its shadow and team ring.
func _build_drone() -> void:
	flying = true
	_body = Node3D.new()
	_model_root.add_child(_body)
	_body.position.y = FLY_ALT
	if Foundry.has("drone_" + faction):
		_foundry = Foundry.thing("drone_" + faction, _team, foundry_size("drone").x, 0.0, 90.0)
		_body.add_child(_foundry)
		height = FLY_ALT + 0.35
		footprint = 1.1
		_team_base(footprint)
		return
	var brass := Mats.metal(Art.BRASS, 0.35, 0.9)
	var steel := Mats.metal(Color(0.5, 0.52, 0.6), 0.35, 0.75)
	var dark := Mats.metal(Color(0.16, 0.17, 0.2), 0.5, 0.6)
	var hull := _sphere(_body, 0.27, brass, Vector3.ZERO)
	hull.scale = Vector3(1.3, 0.62, 1.0)
	_torus(_body, 0.31, 0.36, Mats.glow(_team, 2.4), Vector3.ZERO)                          # team band
	var dome := _sphere(_body, 0.17, steel, Vector3(0, 0.11, 0))
	dome.scale = Vector3(1.0, 0.65, 1.0)
	_sphere(_body, 0.075, Mats.glow(Color(1.0, 0.22, 0.12), 2.8), Vector3(0.34, -0.01, 0), true)   # eye
	_cyl(_body, 0.025, 0.025, 0.34, dark, Vector3(0.22, -0.14, 0), Vector3(0, 0, PI / 2), 6)        # nose gun
	var disc := Mats.additive(Color(_team.r, _team.g, _team.b, 0.32))
	for i in 4:
		var a := PI * 0.25 + i * PI * 0.5
		var d := Vector3(cos(a), 0, sin(a))
		var hub := d * 0.62 + Vector3(0, 0.05, 0)
		_strut(_body, d * 0.2, hub, 0.03, steel)
		_cyl(_body, 0.05, 0.055, 0.1, dark, hub, Vector3.ZERO, 8)
		var rotor := Node3D.new()
		rotor.position = hub + Vector3(0, 0.07, 0)
		rotor.rotation.y = i * 0.7
		_body.add_child(rotor)
		_cyl(rotor, 0.25, 0.25, 0.01, disc, Vector3.ZERO, Vector3.ZERO, 18, true)
		_box(rotor, Vector3(0.48, 0.012, 0.05), dark, Vector3.ZERO)
		_rotors.append(rotor)
	height = FLY_ALT + 0.35
	footprint = 1.1
	_team_base(footprint)
	if not Look.on("discs"):
		# ground shadow under the hover (the discs look's unit base already carries one)
		var pm := PlaneMesh.new()
		pm.size = Vector2(1.3, 1.3)
		_mesh(_model_root, pm, Mats.unit_base(Color.BLACK, 0.0, 0.6), Vector3(0, 0.025, 0), Vector3.ZERO, true)

## Crawler (docs/breakers.md), a stand-in until its model comes: a smelter on tracks with a glowing door and a chimney.
func _build_crawler() -> void:
	_body = Node3D.new()
	_model_root.add_child(_body)
	var iron := Mats.metal(Color(0.24, 0.21, 0.2), 0.6, 0.6)
	var rust := Mats.matte(Color(0.42, 0.24, 0.15), 0.9)
	for side in [-1, 1]:
		_box(_body, Vector3(2.5, 0.42, 0.34), iron, Vector3(0, 0.21, side * 0.72))
	_box(_body, Vector3(2.2, 0.7, 1.2), rust, Vector3(0, 0.75, 0))
	_cyl(_body, 0.5, 0.6, 0.7, iron, Vector3(-0.35, 1.4, 0))
	_cyl(_body, 0.14, 0.2, 1.0, iron, Vector3(-0.9, 1.6, 0.35))
	_box(_body, Vector3(0.06, 0.42, 0.7), Mats.glow(Art.AMBER, 3.0), Vector3(1.12, 0.7, 0), true)
	_box(_body, Vector3(1.8, 0.07, 0.07), Mats.glow(_team, 2.4), Vector3(0, 1.12, 0.6), true)
	_box(_body, Vector3(1.8, 0.07, 0.07), Mats.glow(_team, 2.4), Vector3(0, 1.12, -0.6), true)
	height = 2.0
	footprint = 2.4
	_team_base(footprint)

## Wreck (docs/breakers.md), a stand-in: a few dark plates on the street and a last ember, larger for larger things.
func _build_wreck() -> void:
	_body = _model_root
	var of := str(data.get("of", "infantry")) if not data.is_empty() else "infantry"
	var s := 2.2 if of == "airship" else (1.3 if of in ["tank", "siege", "crawler"] or not of in ["worker", "infantry", "antiarmor", "raider", "drone"] else 0.7)
	if Foundry.has("wreck"):
		_foundry = Foundry.thing("wreck", Color.BLACK, 1.45 * s, 0.0, float((id * 137) % 360))
		_model_root.add_child(_foundry)
		height = 0.5
		footprint = 0.9 * s
		return
	var dark := Mats.matte(Color(0.13, 0.11, 0.1), 0.95)
	for i in 4:
		var a := i * 1.7 + id * 0.6
		var p := _box(_model_root, Vector3(0.5, 0.1, 0.32) * s, dark, Vector3(cos(a), 0.12 + 0.05 * i, sin(a)) * Vector3(0.26 * s, 1, 0.26 * s))
		p.rotation = Vector3(0.3 * sin(a), a, 0.4 * cos(a))
	_box(_model_root, Vector3(0.12, 0.05, 0.12) * s, Mats.glow(Color(1.0, 0.4, 0.12), 1.6), Vector3(0, 0.1, 0), true)
	height = 0.4
	footprint = 0.9 * s

## Airship (docs/airships.md), a stand-in until its model comes: a long hull under brass ribs with a team-lit band, a
## gondola below and a tail. The Dividend is 5 tiles long, the Moonshiner 3.5 and patched.
func _build_airship_plain() -> void:
	flying = true
	alt = 3.0
	_body = Node3D.new()
	_model_root.add_child(_body)
	_body.position.y = alt
	var l := 5.0 if faction == "suits" else 3.5
	var w := 1.7 if faction == "suits" else 1.5
	var skin := Mats.metal(Color(0.16, 0.16, 0.2), 0.45, 0.6) if faction == "suits" else Mats.matte(Color(0.42, 0.33, 0.24), 0.9)
	_hull = _sphere(_body, 0.5, skin, Vector3.ZERO)
	_hull.scale = Vector3(l, w * 0.85, w)
	_hull_size = Vector2(l, w)
	_hull_col = Color(0.16, 0.16, 0.2) if faction == "suits" else Color(0.42, 0.33, 0.24)
	var brass := Mats.metal(Art.BRASS, 0.35, 0.9)
	for i in 3:
		var x := (i - 1) * l * 0.24
		var r := w * 0.5 * sqrt(1.0 - pow(2.0 * x / l, 2.0))
		_ribs.append(_torus(_body, r - 0.01, r + 0.04, brass if i != 1 else Mats.glow(_team, 2.6), Vector3(x, 0, 0), Vector3(0, 0, PI / 2)))
	_box(_body, Vector3(l * 0.3, 0.24, 0.34), brass, Vector3(0.1 * l, -w * 0.5, 0))
	_box(_body, Vector3(l * 0.26, 0.06, 0.36), Mats.glow(Art.AMBER, 1.6), Vector3(0.1 * l, -w * 0.47, 0), true)
	_box(_body, Vector3(l * 0.16, w * 0.7, 0.06), Mats.glow(_team, 1.2), Vector3(-l * 0.45, 0.1, 0))
	_box(_body, Vector3(l * 0.16, 0.06, w * 0.9), skin, Vector3(-l * 0.45, 0, 0))
	height = alt + 0.8
	footprint = 1.8
	_team_base(footprint)

const WALK_ALT := 1.25
const STANCE := 0.62            # share of a step in which a foot stands on the street

## Legs in pairs, folded under the building while it stands.
func _build_walk() -> void:
	var f := footprint
	var pairs := 4 if f > 3.5 else (3 if f > 2.5 else 2)
	_pace = 0.12 + 0.25 * f
	_drawn_legs = _foundry != null and Foundry.has("hq_caravan")
	if _drawn_legs:
		_build_drawn_legs(pairs)
	for i in (0 if _drawn_legs else pairs):
		for side in [1, -1]:
			var hip := Vector3(((i + 0.5) / pairs - 0.5) * f * 1.08, 0.25, side * f * 0.42)
			var rest := Vector3(hip.x, 0.0, hip.z + side * (f * 0.17 + 0.12))
			# neighbours and opposites take turns, and each pair is a little later than the one before it
			_legs_on.append({"hip": hip, "rest": rest, "turn": fposmod(0.5 * (i + (0 if side > 0 else 1)) + 0.09 * i, 1.0),
				"foot": rest, "from": rest, "up": false, "parts": _leg_parts()})
	var pm := PlaneMesh.new()
	pm.size = Vector2.ONE * f * 1.2
	_shade = _mesh(self, pm, Mats.unit_base(Color.BLACK, 0.0, 0.75), Vector3(0, 0.03, 0), Vector3.ZERO, true)
	_pose_legs()

func _leg_parts() -> Array:
	var iron := Mats.metal(Color(0.2, 0.2, 0.24), 0.5, 0.7)
	var brass := Mats.metal(Art.BRASS, 0.35, 0.9)
	return [_strut(self, Vector3.ZERO, Vector3.UP, 0.075, brass), _strut(self, Vector3.ZERO, Vector3.UP, 0.06, iron),
		_box(self, Vector3(0.26, 0.09, 0.26), iron, Vector3.ZERO)]

## It gets up, walks and sits down. A foot stands still on the street while the building passes over it, then it is lifted
## and set down ahead; how fast the legs go follows from the way it really makes.
func _walk(delta: float) -> void:
	var going := bool(data.get("walking", false))
	var way := position - _walked_from
	_walked_from = position
	if not going and _risen == 0.0:
		return
	_risen = move_toward(_risen, 1.0 if going else 0.0, delta * 1.4)
	way.y = 0.0
	var made := way.length()
	if made > 0.0001:
		_heading = way / made
	var steps := going and _risen >= 0.5
	if steps:
		_gait = fposmod(_gait + minf(made * STANCE / _pace, 0.3), 1.0)
	for l in _legs_on:
		var rest: Vector3 = position + Vector3(l.hip.x, 0, l.hip.z).lerp(l.rest, _risen)      # standing, a foot is under its hip
		var ahead := rest + _heading * _pace * 0.5
		var p := fposmod(_gait + float(l.turn), 1.0)
		if not going:
			l.foot = rest if _risen == 0.0 else (l.foot as Vector3).lerp(rest, minf(1.0, delta * 6.0))
			l.up = false
		elif not steps:
			l.foot = rest
		elif p >= STANCE:
			if not l.up:
				l.from = l.foot
				l.up = true
			var t := (p - STANCE) / (1.0 - STANCE)
			l.foot = (l.from as Vector3).lerp(ahead, smoothstep(0.0, 1.0, t)) + Vector3(0, (0.22 if _drawn_legs else 0.34) * sin(PI * t), 0)
		elif l.up:
			l.foot = ahead
			l.up = false
		elif (l.foot as Vector3).distance_to(rest) > _pace * 1.6:
			l.foot = rest             # it was not watched for a while
	_pose_legs()

func _pose_legs() -> void:
	var k := _risen
	lift = _walk_alt * k
	_model_root.position.y = lift + 0.05 * k * sin(_gait * TAU * 2.0)
	_model_root.rotation.x = 0.018 * k * sin(_gait * TAU)
	_shade.visible = k > 0.03
	if _drawn_legs and type == "hq":       # the legs in its drawing give way to those that step
		for m: MeshInstance3D in _foundry.find_children("*", "MeshInstance3D", true, false):
			m.set_instance_shader_parameter("legs", 0.0 if k > 0.03 else 1.0)
	for l in _legs_on:
		for part: Node3D in l.parts:
			part.visible = k > 0.03
		if k > 0.03:
			var hip: Vector3 = l.hip + Vector3(0, _model_root.position.y, 0)
			_pose_leg(l.parts, hip, hip.lerp((l.foot as Vector3) - position, smoothstep(0.0, 0.5, k)) if k < 0.5 else (l.foot as Vector3) - position)

## Thigh, shin and foot between the hip and the place where the foot stands; the knee points up and out.
func _pose_leg(parts: Array, hip: Vector3, foot: Vector3) -> void:
	if _drawn_legs:
		foot.y = maxf(foot.y, 0.0)
		var ankle := foot + Vector3(0, minf(float(parts[0].get_meta("ankle")), hip.y * 0.5), 0)
		var up := hip - ankle
		var face := Vector3.RIGHT.cross(up).normalized()
		parts[0].transform = Transform3D(Basis(up.cross(face).normalized(), up, face), ankle)
		parts[1].position = foot + Vector3(0, 0, 0.02)
		return
	foot.y = maxf(foot.y, 0.0) + 0.05
	var line := foot - hip
	var bone := maxf(line.length() * 0.52, 0.95 * _risen)
	var out := Vector3(0, 0.6, signf(hip.z))
	var along := line.normalized()
	out = (out - along * out.dot(along)).normalized()
	var knee := (hip + foot) * 0.5 + out * sqrt(maxf(0.0, bone * bone - line.length_squared() * 0.25))
	_span(parts[0], hip, knee)
	_span(parts[1], knee, foot)
	parts[2].position = foot

# The flagship's drawing (art/set.json, hq_caravan) shows its four near legs, on a card of their own just inside the hull.
# left and right edge of each in the picture; then the heights: hip, ankle, top of the claw, ground
const DRAWN_LEGS := [[0.070, 0.208], [0.300, 0.432], [0.572, 0.705], [0.799, 0.930]]
const DRAWN_HIP := 0.795
const DRAWN_ANKLE := 0.915
const DRAWN_CLAW := 0.897
const DRAWN_GROUND := 0.997
static var _leg_cards := {}

## New look: each leg is cut out of that drawing in two pieces, a beam from the hip to the ankle and a claw. The flagship steps
## with its own legs; the other buildings, which are drawn without any, get the same.
func _build_drawn_legs(pairs: int) -> void:
	var own := type == "hq"
	var k: float = _foundry.scale.x if own else clampf(footprint * 0.98, 2.4, 3.2)
	var deep := float(Foundry.facts("%s_%s" % [type, faction]).size[2]) * _foundry.scale.x * 0.5 * 0.88
	var tall := func(v: float) -> float: return (DRAWN_GROUND - v) * 1.478 * k      # a height in the picture, in tiles
	_pace *= 0.72
	_walk_alt = 0.3 if own else float(tall.call(DRAWN_HIP)) + 0.1
	for i in pairs:
		var pic: Array = DRAWN_LEGS[i if own else roundi(i * 3.0 / maxf(1.0, pairs - 1.0))]
		var wide: float = (pic[1] - pic[0]) * 1.25 * k
		for side in [1, -1]:
			var x: float = ((pic[0] + pic[1]) * 0.5 - 0.508) * 1.25 * k if own else ((i + 0.5) / pairs - 0.5) * footprint * 1.02
			var hip := Vector3(x, tall.call(DRAWN_HIP) if own else 0.02, side * deep)
			var rest := Vector3(x, 0.0, side * (deep + (0.16 if own else 0.28)))
			var beam := _leg_card(pic, DRAWN_HIP, DRAWN_ANKLE, wide, 1.0)
			beam.set_meta("ankle", tall.call(DRAWN_ANKLE))
			_legs_on.append({"hip": hip, "rest": rest, "turn": fposmod(0.5 * (i + (0 if side > 0 else 1)) + 0.09 * i, 1.0),
				"foot": rest, "from": rest, "up": false, "parts": [beam, _leg_card(pic, DRAWN_CLAW, DRAWN_GROUND, wide, tall.call(DRAWN_CLAW))]})

## A piece of the flagship's drawing between two heights, upright on its lower edge.
func _leg_card(pic: Array, top: float, bottom: float, wide: float, tall: float) -> MeshInstance3D:
	var key := [pic[0], top, wide, tall]
	if not _leg_cards.has(key):
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		for c in [[0, 1], [1, 1], [1, 0], [0, 1], [1, 0], [0, 0]]:
			st.set_color(Color.WHITE)
			st.set_normal(Vector3(0, 0.35, 0.94))
			st.set_uv(Vector2(lerpf(pic[0], pic[1], c[0]), lerpf(bottom, top, c[1])))
			st.add_vertex(Vector3((c[0] - 0.5) * wide, c[1] * tall, 0))
		_leg_cards[key] = st.commit()
	var m := MeshInstance3D.new()
	m.mesh = _leg_cards[key]
	m.material_override = Foundry.material("hq_caravan")
	m.set_instance_shader_parameter("team", _team)
	add_child(m)
	return m

## Lays a strut that is one tile long between two places.
func _span(strut: Node3D, a: Vector3, b: Vector3) -> void:
	var d := b - a
	var y := d.normalized()
	var x := y.cross(Vector3.FORWARD if absf(y.z) < 0.9 else Vector3.RIGHT).normalized()
	strut.transform = Transform3D(Basis(x, d, x.cross(y)), (a + b) * 0.5)

## Fire on an airship; k = 0 when it catches, 1 when it is lost. The skin chars and glows around the fires, the ribs show
## through, two big fires and small ones between them grow, embers rise and smoke stays behind in the air.
func burning(k: float) -> void:
	k = clampf(k, 0.0, 1.0)
	var l := _hull_size.x
	var w := _hull_size.y
	if _flames.is_empty():
		for spec in [[0.2, 0.09, 1.15], [-0.17, 0.12, 0.85], [0.0, 0.38, 0.45]]:   # where, how long, how big
			var fire := Vfx.fire_emitter(Vector3(l * spec[1], 0.12, w * 0.24), w * spec[2])
			fire.position = Vector3(l * spec[0], w * 0.34, 0)
			_body.add_child(fire)
			_flames.append(fire)
		var smoke := Vfx.smoke_emitter(Vector3(l * 0.25, 0.1, 0.2), w)
		var embers := Vfx.ember_emitter(Vector3(l * 0.3, 0.1, w * 0.3))
		smoke.position.y = w * 0.55
		embers.position.y = w * 0.4
		_body.add_child(smoke)
		_body.add_child(embers)
		_fire_light = OmniLight3D.new()
		_fire_light.light_color = Color(1.0, 0.5, 0.2)
		_fire_light.omni_range = 7.0
		_fire_light.shadow_enabled = false
		_fire_light.position.y = -0.9
		_body.add_child(_fire_light)
		_hull_fire = Mats.matte(_hull_col, 0.95).duplicate()
		_hull_fire.emission_enabled = true
		_hull.material_override = _hull_fire
	var flicker := 0.8 + 0.2 * sin(_t * 23.0) * sin(_t * 7.0)
	_hull_fire.albedo_color = Mats.col(_hull_col.lerp(Color(0.05, 0.035, 0.03), 0.35 + 0.65 * k))
	_hull_fire.emission = Mats.col(Color(0.075, 0.016, 0.003) * (0.35 + 0.65 * k) * flicker)
	var step := roundf(k * 4.0) / 4.0   # few steps: Mats keeps one material per colour
	for i in _ribs.size():
		if i != 1:   # the middle one keeps the colour of its side
			(_ribs[i] as MeshInstance3D).material_override = Mats.glow(Color(1.0, 0.36, 0.08), 0.8 + 1.4 * step)
	for fire: CPUParticles3D in _flames:
		fire.scale_amount_max = 0.8 + 0.9 * k
		fire.scale_amount_min = 0.45 + 0.5 * k
	_fire_light.light_energy = (1.6 + 2.4 * k) * flicker

## A lost airship on its way down (WorldView._sink): k = 0 .. 1 of the fall. The nose goes first.
func sink(k: float, delta: float) -> void:
	_t += delta
	_model_root.rotation.y = -_facing
	_body.position.y = lerpf(alt, 0.5, pow(k, 1.7))
	_body.rotation.z = -0.95 * smoothstep(0.0, 0.8, k)
	_body.rotation.x = 0.35 * k * sin(1.0 + k * 4.0)
	burning(1.0)

## Only its shadow on the street: the ring in the colour of its side goes.
func hide_team_ring() -> void:
	for c in _model_root.get_children():
		if c is MeshInstance3D and c.material_override == Mats.unit_base(_team, 0.85, 0.6, ring_corners):
			c.material_override = Mats.unit_base(Color.BLACK, 0.0, 0.75)

## Hover: bob around FLY_ALT, lean into the flight direction, spin the rotors.
func _fly(delta: float) -> void:
	var speed := _prev.distance_to(_cur) * Sim.TICKS_PER_SEC
	if _hull and bool(data.get("burning", false)):   # docs/airships.md: lost, and everybody sees it
		burning(1.0 - 2.0 * float(data.get("hp", 0)) / maxf(1.0, float(data.get("max_hp", 1))))
	_body.position.y = alt + sin(_t * 2.3 + id * 0.7) * 0.07
	_body.rotation.z = lerpf(_body.rotation.z, -clampf(speed * 0.06, 0.0, 0.3), minf(1.0, delta * 4.0))
	for i in _rotors.size():
		(_rotors[i] as Node3D).rotation.y += delta * (38.0 if i % 2 == 0 else -38.0)

# ---- buildings
func _build_v2_building() -> void:
	_body = _model_root
	var s := footprint
	var discs := Look.on("discs")
	if not type in ["sensor", "lamp"]:
		_box(_model_root, Vector3(s * 0.98, 0.16, s * 0.98), Mats.matte(Color(0.3, 0.29, 0.32), 0.85), Vector3(0, 0.08, 0))
		_trim(0.17, s * 0.98, s * 0.98, Mats.glow(_team, 1.5 if discs else 2.6), 0.045 if discs else 0.06)
	match type:
		"depot":
			_build_depot(s)
		"turret":
			_build_turret(s)
		"bastion":
			_build_bastion(s)
		"refinery":
			_build_refinery(s)
		"lab":
			_build_lab(s)
		"sensor":
			_build_sensor(s)
		"lamp":
			_build_lamp()
	# shadow budget: small parts don't cast
	var biggest := 0.0
	var vols := {}
	for c in _model_root.find_children("*", "MeshInstance3D", true, false):
		if c.has_meta("glow"):
			continue
		var sz: Vector3 = (c as MeshInstance3D).get_aabb().size * (c as Node3D).global_transform.basis.get_scale()
		vols[c] = sz.x * sz.y * sz.z
		biggest = maxf(biggest, vols[c])
	for c in vols:
		if vols[c] / maxf(biggest, 1e-6) < 0.05:
			(c as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

## Relay Shack / Branch Office (drop-off, +10 pop): a tall brass hopper silo with an amber
## intake ring (brass goes in here) beside a low shack (Hackers, lattice relay mast) or a
## glass-fronted office (Suits, vault dome), crates of brass by the door.
func _build_depot(s: float) -> void:
	var hack := faction == "hackers"
	var brass := Mats.metal(Art.BRASS, 0.3, 0.9)
	var brass_d := Mats.metal(Art.BRASS_DARK, 0.4, 0.85)
	var iron := Mats.metal(Color(0.24, 0.25, 0.29), 0.5, 0.6)
	var wall := Mats.metal(Color(0.4, 0.29, 0.2), 0.75, 0.35) if hack else Mats.matte(Color(0.42, 0.42, 0.48), 0.45)
	var roof := Mats.metal(Color(0.2, 0.21, 0.25), 0.6, 0.5)
	var team_glow := Mats.glow(_team, 2.6)
	var amber := Mats.glow(Art.AMBER, 2.2)
	# silo (back right) with bands, hopper cone and intake ring
	var sp := Vector3(s * 0.2, 0.16, -s * 0.17)
	var sr := s * 0.2
	_cyl(_model_root, sr, sr, 1.5, brass_d if hack else iron, sp + Vector3(0, 0.75, 0), Vector3.ZERO, 14)
	for y in [0.35, 0.85, 1.35]:
		_cyl(_model_root, sr * 1.06, sr * 1.06, 0.07, brass, sp + Vector3(0, y, 0), Vector3.ZERO, 14)
	_cyl(_model_root, sr * 1.25, sr * 0.95, 0.45, brass, sp + Vector3(0, 1.72, 0), Vector3.ZERO, 14)   # hopper
	_torus(_model_root, sr * 1.15, sr * 1.3, amber, sp + Vector3(0, 1.96, 0))                         # intake
	vents.append(sp + Vector3(0, 2.0, 0))
	# chute from the silo down to the yard
	var ch := _box(_model_root, Vector3(0.22, 0.08, 1.0), iron, sp + Vector3(-sr * 0.9, 0.75, sr * 0.9))
	ch.rotation = Vector3(0.6, -0.8, 0)
	if hack:
		# corrugated shack (front left) + lattice relay mast with a lime light
		_box(_model_root, Vector3(s * 0.48, 0.8, s * 0.42), wall, Vector3(-s * 0.2, 0.56, s * 0.17))
		var r := _box(_model_root, Vector3(s * 0.52, 0.06, s * 0.48), roof, Vector3(-s * 0.2, 1.0, s * 0.17))
		r.rotation.x = 0.12
		_trim(0.97, s * 0.48, s * 0.42, team_glow, 0.04)
		_box(_model_root, Vector3(0.5, 0.55, 0.04), Mats.emissive(_team, 1.4), Vector3(-s * 0.2, 0.46, s * 0.385), true)   # lit door
		for cx in [-1, 1]:
			_strut(_model_root, Vector3(-s * 0.36 + cx * 0.12, 1.0, -s * 0.05), Vector3(-s * 0.36, 2.4, -s * 0.05), 0.025, brass)
		_box(_model_root, Vector3(0.4, 0.03, 0.03), brass, Vector3(-s * 0.36, 1.7, -s * 0.05))
		_sphere(_model_root, 0.08, Mats.glow(Art.LIME, 2.6), Vector3(-s * 0.36, 2.45, -s * 0.05), true)
	else:
		# glass-fronted office (front left) with a vault dome over the silo
		_box(_model_root, Vector3(s * 0.5, 1.0, s * 0.42), wall, Vector3(-s * 0.2, 0.66, s * 0.17))
		_box(_model_root, Vector3(s * 0.46, 0.7, 0.05), Mats.windows(_team), Vector3(-s * 0.2, 0.7, s * 0.385), true)
		_box(_model_root, Vector3(s * 0.52, 0.08, s * 0.44), brass, Vector3(-s * 0.2, 1.2, s * 0.17))
		_trim(1.25, s * 0.5, s * 0.42, team_glow, 0.04)
		var dome := SphereMesh.new()
		dome.radius = sr
		dome.height = sr
		dome.is_hemisphere = true
		_mesh(_model_root, dome, brass, sp + Vector3(0, 1.95, 0))
		_sign(Vector3(-s * 0.2, 1.42, s * 0.2), Vector2(1.0, 0.24), amber)
	# brass crates by the door
	for i in 3:
		var cp := Vector3(s * 0.12 + i * 0.32, 0.3, s * 0.36)
		_box(_model_root, Vector3(0.26, 0.26, 0.26), brass_d, cp)
		_box(_model_root, Vector3(0.2, 0.03, 0.2), amber, cp + Vector3(0, 0.145, 0), true)
	height = 2.1

## Spark Coil (Hackers): a copper drum and brass column under three lime coils and a glowing
## crown, its emitter prong turning to the target. Sentry Post (Suits): a concrete pedestal
## carrying a steel twin-gun head (Kenney turret_double). Both 2x2, fire like the HQ turret.
func _build_turret(s: float) -> void:
	var hack := faction == "hackers"
	var brass := Mats.metal(Art.BRASS, 0.3, 0.9)
	var brass_d := Mats.metal(Art.BRASS_DARK, 0.4, 0.85)
	var iron := Mats.metal(Color(0.24, 0.25, 0.29), 0.5, 0.6)
	var concrete := Mats.matte(Color(0.34, 0.33, 0.36), 0.85)
	var team_glow := Mats.glow(_team, 2.6)
	_turret = Node3D.new()
	if hack:
		var copper := Mats.metal(Color(0.6, 0.36, 0.2), 0.45, 0.8)
		var lime := Mats.glow(Art.LIME, 2.4)
		_cyl(_model_root, s * 0.3, s * 0.34, 0.36, copper, Vector3(0, 0.34, 0), Vector3.ZERO, 14)
		_cyl(_model_root, s * 0.31, s * 0.31, 0.05, team_glow, Vector3(0, 0.5, 0), Vector3.ZERO, 14, true)
		_cyl(_model_root, 0.11, 0.14, 1.1, brass_d, Vector3(0, 1.05, 0), Vector3.ZERO, 10)
		for c in [[0.95, 0.3], [1.22, 0.26], [1.48, 0.22]]:
			_torus(_model_root, float(c[1]) - 0.05, float(c[1]), lime, Vector3(0, float(c[0]), 0))
		for side in [-1, 1]:
			_cyl(_model_root, 0.05, 0.06, 0.6, iron, Vector3(side * s * 0.33, 0.46, side * s * 0.12), Vector3.ZERO, 6)
			_sphere(_model_root, 0.06, lime, Vector3(side * s * 0.33, 0.8, side * s * 0.12), true)
		_turret.position = Vector3(0, 1.72, 0)
		_model_root.add_child(_turret)
		_sphere(_turret, 0.19, Mats.glow(Art.LIME, 2.8), Vector3.ZERO, true)
		_box(_turret, Vector3(0.42, 0.05, 0.05), brass, Vector3(0.24, 0, 0))                # emitter prong
		_sphere(_turret, 0.05, lime, Vector3(0.46, 0, 0), true)
		_tip = Node3D.new()
		_tip.position = Vector3(0.46, 0, 0)
		_turret.add_child(_tip)
		height = 2.0
	else:
		_cyl(_model_root, s * 0.27, s * 0.33, 0.5, concrete, Vector3(0, 0.41, 0), Vector3.ZERO, 8)
		_cyl(_model_root, s * 0.28, s * 0.28, 0.05, team_glow, Vector3(0, 0.63, 0), Vector3.ZERO, 8, true)
		_turret.position = Vector3(0, 0.66, 0)
		_model_root.add_child(_turret)
		if _part("model.part.turret_head", _turret, s * 0.62, Vector3.ZERO, -90.0) == null:
			_box(_turret, Vector3(0.6, 0.3, 0.55), iron, Vector3(0, 0.17, 0))
			for side in [-1, 1]:
				_cyl(_turret, 0.05, 0.05, 0.7, brass_d, Vector3(0.5, 0.2, side * 0.13), Vector3(0, 0, PI / 2), 8)
			_box(_turret, Vector3(0.05, 0.08, 0.4), team_glow, Vector3(-0.31, 0.22, 0), true)
		_tip = Node3D.new()
		_tip.position = Vector3(s * 0.36, 0.2, 0)
		_turret.add_child(_tip)
		_cyl(_model_root, 0.02, 0.03, 0.5, brass, Vector3(-s * 0.3, 0.9, -s * 0.3))          # aerial
		_sphere(_model_root, 0.05, Mats.glow(Color(1, 0.15, 0.1), 3.0), Vector3(-s * 0.3, 1.17, -s * 0.3), true)
		height = 1.35

## Building turret head: turn to the building's target, else scan slowly; a jammed head
## twitches. Buildings don't rotate, so the yaw is in world space.
func _aim_turret(delta: float, target_pos: Variant) -> void:
	if last_known or float(data.get("progress", 1.0)) < 1.0:
		return
	if jammed:
		_turret.rotation.y += sin(_t * 41.0) * delta * 4.0
	elif target_pos is Vector3:
		var d: Vector3 = target_pos - global_position
		if Vector2(d.x, d.z).length() > 0.1:
			_turret.rotation.y = lerp_angle(_turret.rotation.y, atan2(-d.z, d.x), minf(1.0, delta * 8.0))
	else:
		_turret.rotation.y += delta * 0.35

## Back Room / R&D Floor (research): a glass dome lit research-violet (Kenney hangar_roundGlass)
## under a turning brass orrery, a dish on the corner; the Suits annex has a lit glass front.
func _build_lab(s: float) -> void:
	var hack := faction == "hackers"
	var brass := Mats.metal(Art.BRASS, 0.3, 0.9)
	var brass_d := Mats.metal(Art.BRASS_DARK, 0.4, 0.85)
	var violet := Mats.glow(Art.VIOLET, 2.6)
	var top := 1.1
	if _part("model.part.lab_dome", _model_root, s * 0.74, Vector3(0, 0.16, 0)) == null:
		_cyl(_model_root, s * 0.36, s * 0.38, 0.4, brass_d, Vector3(0, 0.36, 0), Vector3.ZERO, 16)
		var hm := SphereMesh.new()
		hm.radius = s * 0.34
		hm.height = s * 0.34
		hm.is_hemisphere = true
		hm.radial_segments = 16
		hm.rings = 6
		_mesh(_model_root, hm, Mats.emissive(Art.VIOLET, 0.7, Color(0.03, 0.03, 0.06)), Vector3(0, 0.56, 0), Vector3.ZERO, true)
		top = 0.56 + s * 0.34
	else:
		top = Models.bounds(_model_root).end.y
	# orrery: two brass rings about a violet core, turning (_spin)
	_cyl(_model_root, 0.03, 0.05, 0.5, brass, Vector3(0, top + 0.2, 0))
	_spin = Node3D.new()
	_spin.position = Vector3(0, top + 0.6, 0)
	_model_root.add_child(_spin)
	_torus(_spin, 0.36, 0.41, brass, Vector3.ZERO, Vector3(0.5, 0, 0), false)
	_torus(_spin, 0.26, 0.3, brass_d, Vector3.ZERO, Vector3(-0.6, 0, 0.9), false)
	_sphere(_spin, 0.12, violet, Vector3.ZERO, true)
	if _part("model.part.lab_dish", _model_root, s * (0.24 if hack else 0.3), Vector3(s * 0.34, 0.16, -s * 0.32), 200.0) == null:
		_cyl(_model_root, 0.42, 0.05, 0.16, brass_d, Vector3(s * 0.34, 0.7, -s * 0.32), Vector3(0.7, 0, 0.5))
	if hack:
		_stack(Vector3(-s * 0.36, 0.16, -s * 0.3), 0.1, 0.9, brass, Mats.metal(Color(0.24, 0.25, 0.29), 0.5, 0.6))
		_sign(Vector3(-s * 0.25, 0.5, s * 0.47), Vector2(0.7, 0.24), Mats.glow(Art.LIME, 2.2))
	else:
		_box(_model_root, Vector3(s * 0.3, 0.7, s * 0.22), Mats.matte(Color(0.42, 0.42, 0.48), 0.45), Vector3(-s * 0.3, 0.51, s * 0.3))
		_box(_model_root, Vector3(s * 0.28, 0.45, 0.04), Mats.windows(_team), Vector3(-s * 0.3, 0.55, s * 0.41), true)
	var l := OmniLight3D.new()
	l.light_color = Art.VIOLET
	l.light_energy = 0.8
	l.omni_range = 4.0
	l.position = Vector3(0, top + 0.4, 0)
	_model_root.add_child(l)
	height = top + 1.0

## Wiretap (Hackers sensor, 1x1, stealthy): a squat dark listening box (Kenney machine_wireless)
## with a thin aerial and a lime light, and a faint listening ring on the street. Its owner sees
## it cloaked (see-through, set_cloak); the enemy sees it only when the sim reports it.
func _build_sensor(s: float) -> void:
	var dark := Mats.metal(Color(0.12, 0.13, 0.16), 0.6, 0.5)
	var brass := Mats.metal(Art.BRASS_DARK, 0.4, 0.85)
	_cyl(_model_root, s * 0.36, s * 0.4, 0.06, dark, Vector3(0, 0.03, 0), Vector3.ZERO, 10)
	if _part("model.part.sensor", _model_root, s * 0.62, Vector3(0, 0.06, 0)) == null:
		_box(_model_root, Vector3(0.42, 0.28, 0.32), dark, Vector3(0, 0.2, 0))
		_cyl(_model_root, 0.16, 0.03, 0.08, brass, Vector3(0.05, 0.42, 0), Vector3(0.6, 0, 0.3))
	_cyl(_model_root, 0.012, 0.02, 0.8, brass, Vector3(-0.14, 0.6, -0.1), Vector3.ZERO, 5)
	_orb = _sphere(_model_root, 0.045, Mats.glow(Art.LIME, 2.8), Vector3(-0.14, 1.02, -0.1), true)
	var pm := PlaneMesh.new()
	pm.size = Vector2(1.6, 1.6)
	_ping = _mesh(_model_root, pm, ring_material(Art.LIME, 0.5, 0.05), Vector3(0, 0.035, 0), Vector3.ZERO, true)
	height = 1.05

const GASLIGHT := Color(1.0, 0.82, 0.5)

## Lamp (docs/lamplighters.md), a stand-in until its model comes: a tall gas lamp with a glass head and an arm for the ladder.
func _build_lamp() -> void:
	var iron := Mats.metal(Color(0.16, 0.17, 0.2), 0.5, 0.7)
	var brass := Mats.metal(Art.BRASS, 0.35, 0.9)
	_cyl(_model_root, 0.2, 0.3, 0.22, iron, Vector3(0, 0.11, 0), Vector3.ZERO, 8)
	_cyl(_model_root, 0.045, 0.07, 1.9, iron, Vector3(0, 1.1, 0), Vector3.ZERO, 8)
	_box(_model_root, Vector3(0.5, 0.05, 0.05), brass, Vector3(0, 1.75, 0))
	_torus(_model_root, 0.09, 0.13, Mats.glow(_team, 2.4), Vector3(0, 0.62, 0))
	_cyl(_model_root, 0.2, 0.13, 0.4, Mats.metal(Color(0.3, 0.32, 0.36), 0.2, 0.4), Vector3(0, 2.2, 0), Vector3.ZERO, 6)
	_cyl(_model_root, 0.02, 0.24, 0.16, brass, Vector3(0, 2.48, 0), Vector3.ZERO, 6)
	_lantern = _sphere(_model_root, 0.19, Mats.glow(GASLIGHT, 3.2), Vector3(0, 2.2, 0), true)
	height = 2.5

## The ground one of the Lamplighters' things lights: warm inside, with an edge both sides can read.
func _build_light(r: float) -> void:
	if r <= 0.0:
		return
	if Foundry.on():
		lit_radius = r
		add_to_group(&"lit_ground")
		return
	var pm := PlaneMesh.new()
	pm.size = Vector2(r * 2.0, r * 2.0)
	var m := ShaderMaterial.new()
	m.shader = GROUND_RING
	m.set_shader_parameter("base", Color(GASLIGHT.r, GASLIGHT.g, GASLIGHT.b, 0.42))
	m.set_shader_parameter("width", 0.05 / r)
	m.set_shader_parameter("fill", 0.22)
	_light = _mesh(self, pm, m, Vector3(0, 0.045, 0), Vector3.ZERO, true)
	_light.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

## Shared static ground-ring material (ground_ring.gdshader): ring colour + alpha, width.
static func ring_material(c: Color, a: float, width: float) -> ShaderMaterial:
	var key := "ring%s%.2f%.3f" % [c.to_html(), a, width]
	if not Mats._cache.has(key):
		var m := ShaderMaterial.new()
		m.shader = GROUND_RING
		m.set_shader_parameter("base", Color(c.r, c.g, c.b, a))
		m.set_shader_parameter("width", width)
		Mats._cache[key] = m
	return Mats._cache[key]

## Own / spectated sensor: drawn see-through, so its owner knows it is hidden.
func set_cloak(on: bool) -> void:
	if on == cloaked:
		return
	cloaked = on
	if _foundry and kind == "building":
		for m: MeshInstance3D in _foundry.find_children("*", "MeshInstance3D", true, false):
			m.material_override = Foundry.material("%s_%s" % [type, faction], on)
		return
	for gi in _model_root.find_children("*", "GeometryInstance3D", true, false):
		if gi != _ping:
			(gi as GeometryInstance3D).transparency = 0.55 if on else 0.0

## Jam: the neon stutters while `jammed`; the steady state comes back when it ends.
func _jam_flicker() -> void:
	if not jammed:
		_jam_shown = false
		_apply_glow()
		return
	if _glow_nodes.is_empty():
		for c in _model_root.find_children("*", "MeshInstance3D", true, false):
			if c.has_meta("glow"):
				_glow_nodes.append(c)
	_jam_shown = true
	_jam_t -= get_process_delta_time()
	if _jam_t > 0.0:
		return
	_jam_t = randf_range(0.04, 0.16)
	var on := _lit and not last_known and randf() < 0.45
	for g in _glow_nodes:
		(g as MeshInstance3D).visible = on
	for gs in _glow_surfs:
		(gs[0] as MeshInstance3D).set_surface_override_material(gs[1], gs[2] if on else _dim_glow())

## Sensor light blink and listening ring (cheap: one scale + one transparency per frame).
func _sensor_tick() -> void:
	var k := fmod(_t * 0.5 + id * 0.13, 1.0)
	_ping.scale = Vector3.ONE * (0.35 + k * 0.9)
	_ping.transparency = k
	if _orb:
		_orb.visible = fmod(_t + id * 0.3, 1.6) < 0.2 and not last_known

# ---- masts
## Neon Mast (spec-v2 §6; neutral, public): an iron lattice pylon whose neon crown burns in the
## owner's team colour (pale violet-white while unowned), over a ring on the street at the
## capture radius whose arc fills with the capture progress in the capturer's colour.
func _build_mast() -> void:
	_body = _model_root
	height = 3.4
	footprint = 1.0
	var col := mast_color()
	if Foundry.has("mast"):
		height = 2.7
		_build_glass_mast(col)
		_mast_ring(col)
		return
	var iron := Mats.metal(Color(0.2, 0.21, 0.25), 0.5, 0.7)
	var brass := Mats.metal(Art.BRASS, 0.35, 0.9)
	var neon := Mats.glow(col, 2.6)
	_box(_model_root, Vector3(0.95, 0.12, 0.95), Mats.matte(Color(0.3, 0.29, 0.32), 0.85), Vector3(0, 0.06, 0))
	var top := 2.9
	var corners := [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]
	var legs: Array = []
	for c in corners:
		legs.append(_strut(_model_root, Vector3(c.x * 0.4, 0.1, c.y * 0.4), Vector3(c.x * 0.1, top, c.y * 0.1), 0.045, iron, 0.03))
	for y in [0.9, 1.75]:
		var hw := lerpf(0.4, 0.1, (y - 0.1) / (top - 0.1))
		for i in 4:
			var a: Vector2 = corners[i] * hw
			var b: Vector2 = corners[(i + 1) % 4] * hw
			_strut(_model_root, Vector3(a.x, y, a.y), Vector3(b.x, y, b.y), 0.022, iron)
	var hw9 := lerpf(0.4, 0.1, 0.8 / (top - 0.1))
	for i in 4:
		var a: Vector2 = corners[i] * 0.4
		var b: Vector2 = corners[(i + 1) % 4] * hw9
		_strut(_model_root, Vector3(a.x, 0.1, a.y), Vector3(b.x, 0.9, b.y), 0.018, iron)
	# crown: insulator, neon halos, spire and the light
	_cyl(_model_root, 0.16, 0.12, 0.12, brass, Vector3(0, top + 0.02, 0), Vector3.ZERO, 10)
	_torus(_model_root, 0.36, 0.42, neon, Vector3(0, top - 0.3, 0))
	_torus(_model_root, 0.22, 0.26, neon, Vector3(0, top + 0.12, 0))
	_cyl(_model_root, 0.015, 0.035, 0.5, brass, Vector3(0, top + 0.3, 0), Vector3.ZERO, 6)
	_orb = _sphere(_model_root, 0.17, Mats.glow(col, 3.0), Vector3(0, top + 0.62, 0), true)
	_box(_model_root, Vector3(0.03, 1.4, 0.03), neon, Vector3(0.24, 1.0, 0.27), true)        # neon strip up a face
	# only the four legs cast the moon shadow
	_no_shadows(_model_root)
	for leg in legs:
		(leg as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	_mast_ring(col)

## New look: a glass tube between iron ribs. What burns in it says who holds the mast, and how far somebody is with taking it.
func _build_glass_mast(col: Color) -> void:
	var iron := Foundry.thing("mast", col, 0.0, float(Foundry.facts("mast").size[1]))
	_model_root.add_child(iron)
	var t: Array = Foundry.facts("mast").tube            # radius, foot, head
	var glass := CylinderMesh.new()
	glass.top_radius = float(t[0])
	glass.bottom_radius = float(t[0])
	glass.height = float(t[2]) - float(t[1])
	glass.radial_segments = 20
	glass.rings = 1
	glass.cap_top = false
	glass.cap_bottom = false
	_glass = ShaderMaterial.new()
	_glass.shader = preload("res://render/foundry/tube.gdshader")
	_glass.set_shader_parameter("held", Vector3(col.r, col.g, col.b))
	_glass.set_shader_parameter("owned", 1.0 if owner_id >= 0 else 0.0)
	_glass.set_shader_parameter("high", glass.height)
	_mesh(_model_root, glass, _glass, Vector3(0, (float(t[1]) + float(t[2])) * 0.5, 0), Vector3.ZERO, true)

## The ring on the street at the capture radius; its arc fills in the capturer's color.
func _mast_ring(col: Color) -> void:
	var r := float(GameData.mast_rules().get("capture_radius", 3000)) / 1000.0
	var pm := PlaneMesh.new()
	pm.size = Vector2(r * 2.0, r * 2.0)
	_cap_mat = ShaderMaterial.new()
	_cap_mat.shader = GROUND_RING
	_cap_mat.set_shader_parameter("base", Color(col.r, col.g, col.b, 0.4))
	_cap_mat.set_shader_parameter("width", 0.035 if not Foundry.on() else 0.02)
	_cap_mat.set_shader_parameter("fill", 0.08 if not Foundry.on() else 0.012)     # by night a filled disc looks like a sticker
	_cap_mat.set_shader_parameter("dashes", 32.0 if owner_id < 0 else 0.0)
	_mesh(_model_root, pm, _cap_mat, Vector3(0, 0.04, 0), Vector3.ZERO, true)

func mast_color() -> Color:
	return Art.team_color(owner_id) if owner_id >= 0 else MAST_NEUTRAL

## Capture progress 0..1 (see mast_fraction).
func mast_progress() -> float:
	return mast_fraction(data.get("progress", 0.0))

## A mast `progress` value as 0..1: view() may give a fraction, observe's percent or raw ticks
## of rules.mast.capture_ticks; all three read the same here.
static func mast_fraction(v: Variant) -> float:
	var p := float(v) if (v is int or v is float) else 0.0
	if p <= 1.0:
		return maxf(p, 0.0)
	if p <= 100.0:
		return p / 100.0
	return clampf(p / float(GameData.mast_rules().get("capture_ticks", 300)), 0.0, 1.0)

## Player whose capture is under way (-1 none / unknown): the view's `capturer` / `capturing`
## when it has one, else the side that doesn't own the mast.
func mast_capturer() -> int:
	for k in ["capturer", "capturing"]:
		var v: Variant = data.get(k)
		if v is int or v is float:
			return int(v)
	if mast_progress() > 0.0 and owner_id in [0, 1]:
		return 1 - owner_id   # a view without `capturer` is of a two-player match
	return -1

func _update_mast() -> void:
	if _cap_mat == null:
		return
	var who := mast_capturer()
	var c := Art.team_color(who) if who >= 0 else Color(1, 1, 1)
	_cap_mat.set_shader_parameter("progress", mast_progress())
	_cap_mat.set_shader_parameter("arc", Color(c.r, c.g, c.b, 0.95))
	if _glass:
		_glass.set_shader_parameter("taken", mast_progress())
		_glass.set_shader_parameter("taker", Vector3(c.r, c.g, c.b))

func _mast_pulse() -> void:
	if _orb:
		var busy := mast_progress() > 0.0
		_orb.scale = Vector3.ONE * (1.0 + (0.22 if busy else 0.1) * sin(_t * (7.0 if busy else 2.0)))
