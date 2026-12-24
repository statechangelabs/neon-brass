extends RefCounted
## Sets one of the shared lights (web/flight/light.json: dusk, night, rain, grey, dawn, or a mix of two) on a
## WorldView from outside, for the pictures the website needs (docs/web.md, "The light"). It stands in for the
## game's own passage of time until WorldView can do this itself (set_light); then it only hands the numbers over.

static func resolve(spec: Variant, file: String) -> Dictionary:
	var all: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(file)).lights
	if spec is String:
		return all[spec].duplicate()
	var a: Dictionary = all[spec[0]]
	var b: Dictionary = all[spec[1]]
	var out := {}
	for k in a:
		out[k] = "#" + Color(str(a[k])).lerp(Color(str(b[k])), spec[2]).to_html(false) if a[k] is String else lerpf(a[k], b[k], spec[2])
	return out


## Towards the light, as a unit vector: "from" is clockwise from north, and north is -z.
static func toward(l: Dictionary) -> Vector3:
	var az := deg_to_rad(float(l["from"]))
	var h := deg_to_rad(float(l.height))
	return Vector3(sin(az) * cos(h), sin(h), -cos(az) * cos(h))


static func apply(world: WorldView, l: Dictionary) -> void:
	if world.has_method("set_light"):
		world.call("set_light", l)
		return
	var env: Environment = world._env.environment
	env.ambient_light_color = Color(str(l.sky))
	env.ambient_light_energy = float(l.sky_energy)
	env.fog_light_color = Color(str(l.air))
	env.fog_density = lerpf(0.0012, 0.006, float(l.haze))
	var d := toward(l)
	world._moon.light_color = Color(str(l.sun))
	world._moon.light_energy = float(l.sun_energy)
	world._moon.basis = Basis.looking_at(-d, Vector3.UP)
	shine(world, float(l.lamps), Vector2(d.x, d.z) / maxf(d.y, 0.2))
	world.set_rain(float(l.rain) > 0.3)


## How strongly the city's own lights burn: lamps and signs on the street, windows in the walls. `cast` is the
## street's shadow of one unit of height (zero: none).
static func shine(world: WorldView, k: float, cast: Vector2) -> void:
	for m in world._look_mats:
		var e: Variant = m.get_shader_parameter("window_energy")
		if m.shader and m.shader.resource_path.contains("kit_night"):
			if not m.has_meta("window_energy"):
				m.set_meta("window_energy", 1.4 if e == null else e)
			m.set_shader_parameter("window_energy", float(m.get_meta("window_energy")) * k)
	var lm: LightMap = world.lightmap
	if not lm.has_meta("lights"):
		lm.set_meta("lights", lm._lights.duplicate(true))
	lm._lights = lm.get_meta("lights").duplicate(true)
	for i in lm._lights:
		i[3] *= k
	lm.sun_offset = cast
	lm.bake()
	world._lm_key = ""
	world._update_lightmap()
