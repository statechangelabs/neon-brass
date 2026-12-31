extends Node3D
## The passenger launch on the north canal. Scenery only. Its crossings follow the saved
## shift clock, and its quay signal reads the same light as the watch on the road.

var screen: GameScreen
var signal_lamp: MeshInstance3D
var _hull: Node3D
var _green := Mats.emissive(Color("52ffc0"), 3.5)
var _red := Mats.emissive(Color("ff4524"), 3.0)

func setup(g: GameScreen) -> void:
	screen = g
	var iron := Mats.metal(Color("465163"), 0.45)
	var copper := Mats.metal(Color("d58d45"), 0.36)
	var side := Mats.matte(Color("162432"))
	var deck := Mats.matte(Color("70442a"))
	var glass := Mats.emissive(Color("ffb85d"), 2.2)
	var trim := Mats.emissive(Color("ff9433"), 1.1)
	# Landing, mooring cleats and the go/no-go signal.
	position = Vector3(25.7, 0, 12.0)
	for i in 5:
		_box(self, Vector3(2.7, 0.14, 0.16), deck, Vector3(0, 0.05, -0.17 * i))
	for x in [-1.15, 1.15]:
		_post(self, 0.11, 1.0, iron, Vector3(x, 0, -0.6))
		_post(self, 0.12, 0.1, copper, Vector3(x, 0.52, -0.6))
	_post(self, 0.06, 1.45, iron, Vector3(-1.15, 0.85, -0.15))
	signal_lamp = _post(self, 0.16, 0.35, _red, Vector3(-1.15, 1.6, -0.15))
	_post(self, 0.21, 0.08, copper, Vector3(-1.15, 1.82, -0.15))
	_hull = Node3D.new()
	add_child(_hull)
	# Raised rubbing strakes around a tapered hull, with the cabin between two handrails.
	for band in [[0.87, 0.55, side], [0.91, 0.07, copper], [0.89, 0.13, iron], [0.82, 0.04, deck]]:
		var body := _post(_hull, band[0], band[1], band[2], Vector3(0, _hull.get_child_count() * 0.10 + 0.17, 0))
		body.scale.z = 2.24
	_box(_hull, Vector3(1.18, 0.66, 1.86), side, Vector3(0, 0.82, 0.2))
	_box(_hull, Vector3(1.23, 0.39, 1.9), glass, Vector3(0, 0.92, 0.2))
	for x in [-0.62, 0.62]:
		for z in [-0.75, -0.28, 0.2, 0.68, 1.15]:
			_box(_hull, Vector3(0.06, 0.62, 0.07), copper, Vector3(x, 0.94, z))
		_box(_hull, Vector3(0.06, 0.06, 2.5), copper, Vector3(x, 0.66, -0.04))
		_post(_hull, 0.07, 0.15, _red if x < 0 else _green, Vector3(x, 0.73, 1.24))
	for x in [-0.3, 0.0, 0.3]:
		_box(_hull, Vector3(0.05, 0.65, 0.06), iron, Vector3(x, 0.88, 1.16))
	_box(_hull, Vector3(1.43, 0.065, 2.15), trim, Vector3(0, 1.19, 0.2))
	_box(_hull, Vector3(1.46, 0.12, 2.2), iron, Vector3(0, 1.27, 0.2))
	for z in [-0.64, -0.32, 0.0, 0.32, 0.64, 0.96]:
		_box(_hull, Vector3(1.42, 0.045, 0.045), copper, Vector3(0, 1.35, z))
	_post(_hull, 0.24, 1.28, iron, Vector3(0, 1.06, -1.15))
	_post(_hull, 0.26, 0.27, copper, Vector3(0, 1.53, -1.15))
	_post(_hull, 0.28, 0.055, trim, Vector3(0, 1.65, -1.15))
	var smoke := Vfx.smoke_emitter(Vector3(0.06, 0.04, 0.06), 0.55)
	smoke.position = Vector3(0, 1.78, -1.15)
	_hull.add_child(smoke)

func _box(parent: Node3D, size: Vector3, mat: Material, at: Vector3) -> void:
	var mesh := BoxMesh.new()
	mesh.size = size
	_part(parent, mesh, mat, at)

func _post(parent: Node3D, r: float, h: float, mat: Material, at: Vector3) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.height = h
	mesh.top_radius = r
	mesh.bottom_radius = r * (0.77 if h > 0.4 else 1.0)
	mesh.radial_segments = 16
	mesh.rings = 1
	return _part(parent, mesh, mat, at)

func _part(parent: Node3D, mesh: Mesh, mat: Material, at: Vector3) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	m.mesh = mesh
	m.position = at
	m.material_override = mat
	parent.add_child(m)
	return m

func _process(_delta: float) -> void:
	var state: Dictionary = screen.sim.scenario_result().shift
	var lit := bool(state.get("quay_lit", false))
	signal_lamp.material_override = _green if lit else _red
	var seconds := float(screen.sim.tick) / Sim.TICKS_PER_SEC
	var age := float(state.ticks) / Sim.TICKS_PER_SEC
	# The first boat waits at the unlit landing. When the pipe is back, it casts off.
	# The last boat clears the wharf before the tally, even in the first look.
	var away := 1.0
	match state.id:
		"crossing": away = 1.0 - smoothstep(0.0, 8.0, age)
		"outage": away = 0.0
		"warning": away = smoothstep(0.0, 18.0, age)
		"morning":
			var left := float(state.need - state.ticks) / Sim.TICKS_PER_SEC
			away = 1.0 - smoothstep(0.0, 8.0, age) * smoothstep(0.0, 18.0, left)
	_hull.visible = away < 1.0
	_hull.rotation.y = PI * 0.5 * (1.0 - smoothstep(0.18, 0.52, away))
	_hull.position = Vector3(-0.15 + 0.05 * sin(seconds),
		(-0.44 if Foundry.on() else -0.08) + 0.045 * sin(seconds * 1.6), lerpf(-1.82, -7.05, away))
	_hull.rotation.z = 0.035 * sin(seconds * 1.15)
