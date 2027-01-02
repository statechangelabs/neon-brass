class_name XrLook
extends RefCounted
## What the observer's room is made of: materials, meshes and the deck/rail.
## The patterns follow Degrees of Freedom game/headset/look.gd. Everything a
## person takes as standing still is drawn after the veil (priority 90).

static var _font: Font
static var _veil_shader: Shader
static var _deck_shader: Shader
static var _ray_shader: Shader


static func _load_shader(name_: String) -> Shader:
	return load("res://xr/shaders/%s.gdshader" % name_) as Shader


static func veil_material() -> ShaderMaterial:
	if _veil_shader == null:
		_veil_shader = _load_shader("veil")
	var m := ShaderMaterial.new()
	m.shader = _veil_shader
	m.render_priority = 90
	return m


static func deck_material(radius: float = 0.8) -> ShaderMaterial:
	if _deck_shader == null:
		_deck_shader = _load_shader("deck")
	var m := ShaderMaterial.new()
	m.shader = _deck_shader
	m.render_priority = 100
	m.set_shader_parameter("radius", radius)
	return m


static func ray_material() -> ShaderMaterial:
	if _ray_shader == null:
		_ray_shader = _load_shader("ray")
	var m := ShaderMaterial.new()
	m.shader = _ray_shader
	m.render_priority = 100
	return m


static func board_material(tex: Texture2D) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_texture = tex
	m.albedo_color = Color(0.96, 0.96, 0.96, 0.96)
	m.render_priority = 102
	return m


static func metal() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.16, 0.18, 0.21)
	m.metallic = 0.3
	m.roughness = 0.5
	m.emission_enabled = true
	m.emission = Color(0.03, 0.045, 0.065)
	return m


## A thin blade one metre long, pointing down -Z from its origin.
static func ray_mesh() -> Mesh:
	var c := CylinderMesh.new()
	c.top_radius = 0.0007
	c.bottom_radius = 0.0012
	c.height = 1.0
	c.radial_segments = 6
	c.rings = 1
	var t := SurfaceTool.new()
	t.append_from(c, 0, Transform3D(Basis(Vector3.RIGHT, -PI / 2.0), Vector3(0, 0, -0.5)))
	return t.commit()


static func deck(radius: float = 0.8) -> MeshInstance3D:
	var d := MeshInstance3D.new()
	var p := PlaneMesh.new()
	p.size = Vector2.ONE * radius * 2.02
	d.mesh = p
	d.material_override = deck_material(radius)
	d.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return d


static func rail(radius: float = 0.8) -> MeshInstance3D:
	var r := MeshInstance3D.new()
	var t := TorusMesh.new()
	t.inner_radius = radius - 0.012
	t.outer_radius = radius + 0.012
	t.rings = 72
	t.ring_segments = 8
	r.mesh = t
	r.material_override = metal()
	r.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return r


## Letters that stay sharp at any size: drawn from distance fields.
static func font() -> Font:
	if _font == null:
		var f := ThemeDB.fallback_font.duplicate() as FontFile
		if f != null:
			f.multichannel_signed_distance_field = true
			f.msdf_size = 48
			f.msdf_pixel_range = 12
			_font = f
		else:
			_font = ThemeDB.fallback_font
	return _font
