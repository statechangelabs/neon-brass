class_name LitGround
extends Node3D
## The ground the Lamplighters light, in the new look (docs/lamplighters.md, docs/new-look.md). For the rules a place is lit or it
## is not, however many lamps reach it, and allies share their light. So the picture is one sheet for each team: its edge runs
## round all lights together, and where many overlap it does not add up to daylight.

const MOST := 32                       # lights in one sheet; beyond that the ones nearest to the middle of the picture
const FLARES := 8
const SHEET := preload("res://render/foundry/lit_ground.gdshader")

var world: WorldView
var _sheets := {}                      # team -> [MeshInstance3D, ShaderMaterial]
var _flares: Array = []                # {at, r, age, life, team}

func setup(w: WorldView) -> void:
	world = w

## A shell of the Flare Mortar has come down: white fire that lights its patch and burns whoever stands in it.
func flare(p: Vector3, r: float, life: float, owner: int) -> void:
	_flares.append({"at": Vector2(p.x, p.z), "r": r, "age": 0.0, "life": life, "team": world._team(owner) if owner >= 0 else owner, "fire": 0.0})
	world.havoc.flash(p + Vector3(0, 0.5, 0), Color(2.4, 2.1, 1.6), 1.7, 0.2, 1.0)
	world.havoc.spray(p + Vector3(0, 0.15, 0), Color(1.0, 0.93, 0.78), 26, 5.5, Vector3(0, 0.5, 0))
	world.havoc.fire(p + Vector3(0, 0.05, 0), 0.45, life, 0.8)

func _process(delta: float) -> void:
	for f: Dictionary in _flares:
		f.age += delta
		f.fire -= delta
		if f.fire <= 0.0 and f.age < f.life * 0.85:           # it spits as long as it burns
			f.fire = 0.16
			world.havoc.spray(Vector3(f.at.x, 0.12, f.at.y), Color(1.0, 0.93, 0.78), 2, 3.2, Vector3(0, 0.6, 0))
	_flares = _flares.filter(func(f: Dictionary) -> bool: return f.age < f.life)
	var near := world.near
	var lights := {}
	for v: EntityVisual in get_tree().get_nodes_in_group(&"lit_ground"):
		var r := v.lit_radius
		if v.lit_on and near.grow(r).has_point(Vector2(v.position.x, v.position.z)):
			var team := world._team(v.owner_id)
			if not lights.has(team):
				lights[team] = []
			lights[team].append(Vector4(v.position.x, v.position.z, r, 0.0))
	var burning := {}
	for f: Dictionary in _flares:
		if near.grow(f.r).has_point(f.at):
			if not lights.has(f.team):
				lights[f.team] = []
			lights[f.team].append(Vector4(f.at.x, f.at.y, f.r, 0.0))
			var a := smoothstep(0.0, 0.03, f.age / f.life) * (1.0 - smoothstep(0.8, 1.0, f.age / f.life))
			burning[f.team] = burning.get(f.team, []) + [Vector4(f.at.x, f.at.y, f.r, a)]
	for team in _sheets:
		(_sheets[team][0] as MeshInstance3D).visible = lights.has(team)
	for team in lights:
		_lay(team, lights[team], burning.get(team, []))

func _lay(team: int, all: Array, burning: Array) -> void:
	if not _sheets.has(team):
		var pm := PlaneMesh.new()
		pm.size = Vector2.ONE
		var mat := ShaderMaterial.new()
		mat.shader = SHEET
		mat.set_shader_parameter("relief_tex", load(Foundry.GROUND + "street_relief.webp"))
		Foundry.wet(mat)
		world._look_mats.append(mat)              # the hour of the match reaches it (Hours)
		var m := MeshInstance3D.new()
		m.mesh = pm
		m.material_override = mat
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(m)
		_sheets[team] = [m, mat]
	if all.size() > MOST:
		var c := world.cam.focus_tile()
		var off := func(q: Vector4) -> float: return Vector2(q.x, q.y).distance_to(Vector2(c.x, c.y)) - q.z
		all.sort_custom(func(a: Vector4, b: Vector4) -> bool: return off.call(a) < off.call(b))
		all.resize(MOST)
	burning = burning.slice(-FLARES)
	var box := Rect2(all[0].x, all[0].y, 0, 0)
	for q: Vector4 in all:
		box = box.merge(Rect2(q.x - q.z, q.y - q.z, q.z * 2.0, q.z * 2.0))
	box = box.intersection(world.near) if world.near != WorldView.EVERYWHERE else box
	var m: MeshInstance3D = _sheets[team][0]
	m.position = Vector3(box.get_center().x, 0.045, box.get_center().y)
	m.scale = Vector3(maxf(box.size.x, 0.01), 1.0, maxf(box.size.y, 0.01))
	var mat: ShaderMaterial = _sheets[team][1]
	mat.set_shader_parameter("count", all.size())
	mat.set_shader_parameter("lights", all)
	mat.set_shader_parameter("flare_count", burning.size())
	if not burning.is_empty():
		mat.set_shader_parameter("flares", burning)
