class_name XrVeil
extends MeshInstance3D
## In front of the eyes, in room metres: the edges close in while the observer
## flies or turns, and it goes dark for the moment of a jump blink (DoF
## game/headset/veil.gd). Dark and edge are separate so a jump can be dark
## without the flight vignette.

var dark := 0.0
var edge := 0.0
var mode := "soft"          ## off, soft, strong
var _mat := ShaderMaterial.new()


func _init() -> void:
	var q := QuadMesh.new()
	q.size = Vector2(1.6, 1.6)
	mesh = q
	_mat = XrLook.veil_material()
	material_override = _mat
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	custom_aabb = AABB(Vector3.ONE * -9.0, Vector3.ONE * 18.0)
	visible = false


## `speed` in room metres a second; `turning` from 0 to 1, how fast the stick
## turns them; `dark` from 0 to 1 for the blink.
func update(delta: float, speed: float = 0.0, turning: float = 0.0, dark_ = 0.0) -> void:
	var want := XrTabletopMath.veil_edge(speed, turning, mode) if mode != "off" else 0.0
	edge = XrTabletopMath.veil_step(edge, want, delta)
	dark = clampf(dark_, 0.0, 1.0)
	visible = edge > 0.01 or dark > 0.001
	_mat.set_shader_parameter("edge", edge)
	_mat.set_shader_parameter("dark", dark)
	_mat.set_shader_parameter("tight", 1.0 if mode == "strong" else 0.0)
