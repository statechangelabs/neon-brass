class_name Hours
extends RefCounted
## The light of a match (docs/new-look.md, "Hours and weather"): dusk, night, dawn, grey day and dusk again,
## with rain and clouds that come and go. Only a picture: worked out from the tick and the match's seed, so a
## replay looks the same, and the sim knows nothing of it. The numbers are in data/light.json, which the
## website reads too. A match starts at dusk, and the first dawn comes just before minute five.
##   Settings "render" / "hours" or `-- --hours=`: "moving" (default), or one light held: dusk, night, rain, grey, dawn

const FILE := "res://data/light.json"
static var _file := {}

static func data() -> Dictionary:
	if _file.is_empty():
		_file = JSON.parse_string(FileAccess.get_file_as_string(FILE))
		for l: Dictionary in _file.lights.values():
			for f in l:
				l[f] = Color(str(l[f])) if l[f] is String else float(l[f])
	return _file

var seed := 0
var hold := "":                       # one light held still, "" = moving
	set(v):
		hold = v
		_last = -1.0
var lapse := 1.0                      # above 1: time runs faster (clips)
var _won_at := -1.0                   # second at which somebody won
var _last := -1.0

static func setting() -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--hours="):
			return "" if a.substr(8) == "moving" else a.substr(8)
	var s := str(Settings.get_value("render", "hours", "moving"))
	return "" if s == "moving" else s

## Somebody has won: whatever the hour, the sun rises within some seconds.
func won(seconds: float) -> void:
	if _won_at < 0.0:
		_won_at = seconds * lapse

func _noise(t: float, salt: int) -> float:
	var i := floori(t)
	var a := float(hash(seed * 31 + salt * 977 + i) & 0xffff) / 65535.0
	var b := float(hash(seed * 31 + salt * 977 + i + 1) & 0xffff) / 65535.0
	return lerpf(a, b, smoothstep(0.0, 1.0, t - i))

static func _mix(a: Dictionary, b: Dictionary, k: float) -> Dictionary:
	var out := {}
	for f in a:
		out[f] = (a[f] as Color).lerp(b[f], k) if a[f] is Color else lerpf(a[f], b[f], k)
	return out

## The light at a moment of the match, in seconds since its start.
func at(seconds: float) -> Dictionary:
	var t := seconds * lapse
	var lights: Dictionary = data().lights
	var l: Dictionary
	var wet := 0.0
	if hold != "":
		l = (lights.get(hold, lights.night) as Dictionary).duplicate()
		wet = l.rain
	else:
		l = _course(fposmod(t / float(data().circle_seconds), 1.0))
		# weather comes and goes: showers by night, grey hours by day
		var rain := smoothstep(0.52, 0.80, _noise(t / 95.0, 1))
		var cloud := maxf(rain, smoothstep(0.35, 0.85, _noise(t / 70.0 + 5.0, 2)))
		var bright := clampf(float(l.sky_energy) / 0.9, 0.0, 1.0)
		var bad := _mix(lights.rain, lights.grey, bright)
		bad.rain = 1.0
		wet = maxf(rain, smoothstep(0.30, 0.75, _noise(t / 95.0 - 0.45, 1)))      # the street stays wet for a while
		if _won_at >= 0.0:
			var k := smoothstep(0.0, 7.0 * lapse, t - _won_at)
			l = _mix(l, lights.dawn, k)
			rain *= 1.0 - k
			cloud *= 1.0 - k
		l = _mix(l, bad, maxf(rain * 0.85, cloud * 0.35))
		l.rain = rain
		l.cloud = cloud
	l["wet"] = lerpf(0.66, 1.0, wet)
	# lightning: two short flashes, only in the heaviest rain
	var slot := floori(t / 5.5)
	var within := t - slot * 5.5 - float(hash(seed + slot * 13) & 0xff) / 255.0 * 3.0
	var strikes: bool = float(l.rain) > 0.8 and (hash(seed * 7 + slot) & 3) == 0
	l["flash"] = (exp(-absf(within) * 16.0) + 0.7 * exp(-absf(within - 0.22) * 11.0)) if strikes else 0.0
	return l

func _course(p: float) -> Dictionary:
	var course: Array = data().course
	var lights: Dictionary = data().lights
	for i in course.size() - 1:
		if p <= float(course[i + 1][0]):
			var k := (p - float(course[i][0])) / maxf(float(course[i + 1][0]) - float(course[i][0]), 0.001)
			return _mix(lights[course[i][1]], lights[course[i + 1][1]], smoothstep(0.0, 1.0, k))
	return (lights.dusk as Dictionary).duplicate()

## The light of `seconds`, at most ten times a second.
func light(w: WorldView, seconds: float) -> void:
	if absf(seconds - _last) < 0.1 and _last >= 0.0:
		return
	_last = seconds
	lay(w, at(seconds))

## Lays one set of numbers over a world: some lights and a few values per material.
static func lay(w: WorldView, l: Dictionary) -> void:
	var c := func(v: Variant) -> Color: return v if v is Color else Color(str(v))
	var env: Environment = w._env.environment
	var flash := float(l.get("flash", 0.0))
	var shine := float(l.get("shine", 1.0))
	env.ambient_light_color = c.call(l.sky)
	env.ambient_light_energy = float(l.sky_energy) + flash * 0.9
	env.background_energy_multiplier = shine
	env.background_color = (c.call(l.air) as Color) / shine
	env.tonemap_exposure = float(l.get("exposure", 1.1))
	env.adjustment_saturation = float(l.get("color", 1.1))
	w._moon.light_color = c.call(l.sun)
	w._moon.light_energy = float(l.sun_energy) + flash * 2.5
	w._moon.rotation = Vector3(-deg_to_rad(float(l.height)), deg_to_rad(180.0 - float(l["from"])), 0)
	var sun: Color = c.call(l.sun)
	var even := (sun.r + sun.g + sun.b) / 3.0
	var own := Vector3(even / maxf(sun.r, 0.05), even / maxf(sun.g, 0.05), even / maxf(sun.b, 0.05)).lerp(Vector3.ONE, 0.45)
	var values := {"own": own, "lamps": float(l.lamps), "cloud": float(l.get("cloud", 0.0)), "wet": float(l.get("wet", 1.0))}
	for list: Array in [w._look_mats, Airship._mats.values(), Foundry._pools.values()]:
		for m: ShaderMaterial in list:
			for k: String in values:
				m.set_shader_parameter(k, values[k])
	if Foundry.far_mat:
		var air: Color = c.call(l.air)
		Foundry.far_mat.set_shader_parameter("air", Vector3(air.r, air.g, air.b))
		Foundry.far_mat.set_shader_parameter("day", clampf(float(l.sky_energy), 0.2, 1.0))
	if w._rain:
		w._rain.visible = w.rain_on and float(l.rain) > 0.05
		(w._rain.material_override as StandardMaterial3D).albedo_color.a = 0.42 * float(l.rain)
