class_name Foundry
extends RefCounted
## The new look's models, materials and light (docs/new-look.md). Switched on as a whole by
## Look.on("foundry"); everything that has no new model yet keeps its old one.
## Models come from art/model.py: <id>.glb with <id>_color.webp and <id>_mask.webp, and
## models.json with their sizes, moving parts and chimneys.

const DIR := "res://assets/models/foundry/"
const GROUND := "res://assets/terrain/foundry/"
const THING := preload("res://render/foundry/thing.gdshader")
const THING_FADE := preload("res://render/foundry/thing_fade.gdshader")
const THING_CUT := preload("res://render/foundry/thing_cut.gdshader")
const STREET := preload("res://render/foundry/street.gdshader")

static var far_mat: ShaderMaterial
static var world: WorldView          # whose fog and light the materials follow
static var _facts := {}
static var _mats := {}

static func on() -> bool:
	return Look.on("foundry")

## A new world: materials are made afresh, because each belongs to one world's light.
## Has everything the sides of this match may bring onto the field read in the background, so that the first gunship does
## not make the picture stand still while its textures come from the disk.
## Not without a window: Godot's stand-in renderer keeps its meshes and textures in lists that are not made for two threads, and
## a match that started just then could crash (tests, the check of a release). Nothing is drawn there, so nothing has to be warm.
static func warm(sides: Array) -> void:
	if not on() or DisplayServer.get_name() == "headless":
		return
	facts("")                      # reads the list
	for id: String in _facts:
		if sides.has(id.get_slice("_", id.get_slice_count("_") - 1)) or id == "wreck":
			for end in [".glb", "_color.webp", "_mask.webp", "_relief.webp"]:
				if ResourceLoader.exists(DIR + id + end) and not ResourceLoader.has_cached(DIR + id + end):
					ResourceLoader.load_threaded_request(DIR + id + end)

static func begin(w: WorldView) -> void:
	world = w
	_mats.clear()
	canals = water(w._tile, w.W, w.H) if on() else null
	for m: ShaderMaterial in _pools.values():
		wet(m)
	warm(w.factions)

static func facts(id: String) -> Dictionary:
	if _facts.is_empty():
		_facts = JSON.parse_string(FileAccess.get_file_as_string(DIR + "models.json")) if FileAccess.file_exists(DIR + "models.json") else {}
	return _facts.get(id, {})

static func has(id: String) -> bool:
	return on() and not facts(id).is_empty() and ResourceLoader.exists(DIR + id + ".glb")

# each side's own material over the same drawings: see "grade" in thing.gdshaderinc
const GRADE := {"suits": Vector3(0.62, 0.66, 0.78), "hackers": Vector3(1.0, 0.96, 0.90), "breakers": Vector3(1.10, 0.86, 0.70),
	"lamplighters": Vector3(0.66, 0.66, 0.74), "caravan": Vector3(1.30, 1.14, 0.88)}
# what throws light on the street before it: how far ahead, how wide, how strong; tiles
const POOLS := {"tank_lamplighters": Vector3(2.0, 4.6, 1.0), "infantry_lamplighters": Vector3(0.25, 2.3, 0.62), "worker_lamplighters": Vector3(0.20, 2.2, 0.62),
	"antiarmor_lamplighters": Vector3(0.55, 2.6, 0.62), "raider_lamplighters": Vector3(0.10, 2.4, 0.66), "siege_lamplighters": Vector3(1.2, 3.0, 0.7),
	"turret_lamplighters": Vector3(3.4, 5.2, 1.15), "bastion_lamplighters": Vector3(1.9, 2.6, 0.55),
	"tank_caravan": Vector3(1.9, 2.4, 0.5),
	"infantry_caravan": Vector3(1.35, 1.9, 0.55), "raider_suits": Vector3(1.35, 1.9, 0.55), "raider_hackers": Vector3(0.2, 2.2, 0.5), "tank_suits": Vector3(1.7, 2.0, 0.35),
	"tank_breakers": Vector3(-0.3, 2.4, 0.35), "crawler_breakers": Vector3(1.6, 3.4, 0.8)}
const GASLIGHT := Color(1.0, 0.74, 0.42)              # the Lamplighters burn gas: paler than a furnace
static var _pools := {}
static var _line: ShaderMaterial

## The light a machine or a lantern throws on the wet street; `front` is the way the thing looks (+X for units).
static func pool(id: String, front := Vector3.RIGHT) -> MeshInstance3D:
	if not POOLS.has(id):
		return null
	var v: Vector3 = POOLS[id]
	var m := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2.ONE * v.y
	m.mesh = pm
	if not _pools.has(id):
		var s := ShaderMaterial.new()
		s.shader = preload("res://render/foundry/pool.gdshader")
		s.set_shader_parameter("relief_tex", load(GROUND + "street_relief.webp"))
		s.set_shader_parameter("power", v.z)
		if id.ends_with("lamplighters"):
			s.set_shader_parameter("tint", GASLIGHT)
		wet(s)
		_pools[id] = s
	m.material_override = _pools[id]
	m.position = front * v.x + Vector3(0, 0.05, 0)
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return m

static func material(id: String, fade := false) -> ShaderMaterial:
	var key := id + ("|fade" if fade else "")
	if not _mats.has(key):
		var m := ShaderMaterial.new()
		m.shader = THING_FADE if fade else (THING_CUT if bool(facts(id).get("cut", false)) else THING)
		var tex := str(facts(id).get("sheet", id))          # the landmarks share one sheet
		m.set_shader_parameter("color_tex", load(DIR + tex + "_color.webp"))
		m.set_shader_parameter("mask_tex", load(DIR + tex + "_mask.webp"))
		if bool(facts(id).get("relief", false)):
			m.set_shader_parameter("relief_tex", load(DIR + tex + "_relief.webp"))
			m.set_shader_parameter("relief", 1.6)
			if not id in HOUSES and not id.begins_with("landmark_"):
				m.set_shader_parameter("lift", 1.55)              # what belongs to a side stands out from the dark city
			var size: Array = facts(id).size
			m.set_shader_parameter("body", Vector3(float(size[0]), float(size[1]) * float(facts(id).get("eaves", 1.0)), float(size[2])))
		elif not id in ["lamp", "mast", "mast_hackers", "dish_hackers", "brass_node"]:
			var tower: bool = id.get_slice("_", 0) in ["turret", "bastion", "sensor"]      # buildings: dark against the street like the others
			m.set_shader_parameter("tower", 1.0 if tower else 0.0)
			m.set_shader_parameter("lift", 0.85 if id.begins_with("rifle") else (1.3 if tower else 2.15))
			m.set_shader_parameter("edge", 0.05)
			# people are 60 pixels tall and need calm surfaces; machines are larger and keep their rivets
			m.set_shader_parameter("calm", 1.0 if id.get_slice("_", 0) in ["worker", "infantry", "antiarmor"] and id != "infantry_caravan" else (0.15 if tower else 0.55))
			# gun towers are open where the gun was cut free, and its inside would show black
			if not id.get_slice("_", 0) in ["rifle", "turret", "bastion", "sensor"]:
				if _line == null:
					_line = ShaderMaterial.new()
					_line.shader = preload("res://render/foundry/outline.gdshader")
				m.next_pass = _line
		var side := id.get_slice("_", id.get_slice_count("_") - 1)
		if side == "lamplighters":                    # their lanterns and lenses are what one sees of them first
			m.set_shader_parameter("warm_energy", 3.4)
		if GRADE.has(side) and not id.begins_with("rifle"):
			m.set_shader_parameter("owned", 1.0)
			var g: Vector3 = GRADE[side]
			m.set_shader_parameter("grade", g if not id.begins_with("hq") else g.lerp(Vector3.ONE, 0.35))
		if id in HOUSES:
			m.set_shader_parameter("grade", Vector3(0.38, 0.52, 0.80))      # slate and wet brick: the city is the dark behind the fight
		if id.begins_with("landmark_"):
			m.set_shader_parameter("grade", Vector3(0.54, 0.64, 0.86))      # of the same city, a little lighter: one looks for them
		if is_instance_valid(world):
			world._register_fog(m)
			if world.lightmap and world.lightmap.texture:
				m.set_shader_parameter("light_tex", world.lightmap.texture)
		_mats[key] = m
	return _mats[key]

## The model, scaled so that its longest side on the ground (`wide`) or its height (`tall`) fits,
## in the owner's color. Its front looks toward +Z (the camera); `yaw` turns it.
static func thing(id: String, team: Color, wide := 0.0, tall := 0.0, yaw := 0.0) -> Node3D:
	var n := (load(DIR + id + ".glb") as PackedScene).instantiate() as Node3D
	var size: Array = facts(id).size
	var s := tall / float(size[1]) if tall > 0.0 else wide / maxf(float(size[0]), float(size[2]))
	n.scale = Vector3.ONE * s
	n.rotation.y = deg_to_rad(yaw + float(facts(id).get("turn", 0.0)))      # some forms do not stand quite straight
	for c in n.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		mi.material_override = material(id)
		mi.set_instance_shader_parameter("team", team)
	return n

## Night sky that nobody sees directly: it is what brass, lacquer and water reflect. A dark blue
## dome with a moon in the north west, clouds lit from below, and the city's lamps along the horizon.
static func sky() -> Sky:
	var w := 256
	var h := 128
	var img := Image.create(w, h, false, Image.FORMAT_RGBF)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var noise := FastNoiseLite.new()
	noise.seed = 3
	noise.frequency = 0.022
	for y in h:
		var up := 1.0 - 2.0 * (y + 0.5) / h            # 1 = straight above, 0 = horizon
		for x in w:
			var c := Color(0.085, 0.105, 0.150).lerp(Color(0.11, 0.13, 0.18), clampf(1.0 - absf(up) * 1.5, 0.0, 1.0))
			var cloud := clampf(noise.get_noise_2d(x * 1.0, y * 2.2) * 1.9, 0.0, 1.0)
			c = c + Color(0.24, 0.26, 0.32) * cloud * clampf(up * 1.6, 0.0, 1.0)
			if up < 0.0:
				c = Color(0.012, 0.014, 0.020)
			img.set_pixel(x, y, c)
	for i in 150:                                       # windows, lamps and signs around the horizon
		var x := rng.randi() % w
		var y := int(h * (0.5 - pow(rng.randf(), 2.0) * 0.17))
		var warm := rng.randf()
		var c := Color(1.0, 0.62, 0.28) if warm < 0.76 else (Color(0.2, 0.9, 1.0) if warm < 0.88 else Color(1.0, 0.25, 0.7))
		c = c * rng.randf_range(0.6, 3.2)
		for dy in rng.randi_range(1, 4):
			for dx in rng.randi_range(1, 3):
				img.set_pixel((x + dx) % w, clampi(y - dy, 0, h - 1), c)
	for y in h:                                         # the moon and its halo
		for x in w:
			var d := Vector2((x - 88) * 1.0, (y - 26) * 1.0).length()
			if d < 26.0:
				var k := exp(-d * d / 9.0) * 9.0 + exp(-d / 8.0) * 0.35
				img.set_pixel(x, y, img.get_pixel(x, y) + Color(0.62, 0.78, 1.0) * k)
	var mat := PanoramaSkyMaterial.new()
	mat.panorama = ImageTexture.create_from_image(img)
	var s := Sky.new()
	s.sky_material = mat
	s.radiance_size = Sky.RADIANCE_SIZE_256
	return s

static func environment(env: Environment, moon: DirectionalLight3D) -> void:
	env.sky = sky()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.012, 0.017, 0.026)
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.60, 0.67, 0.82)
	env.ambient_light_energy = 0.22
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC     # keeps neon in its color where ACES bleaches it
	env.tonemap_exposure = 1.12
	env.tonemap_white = 4.0
	env.glow_enabled = true
	env.glow_intensity = 0.55
	env.glow_strength = 1.0
	env.glow_bloom = 0.0
	env.glow_hdr_threshold = 1.0
	env.glow_hdr_scale = 1.6
	env.fog_enabled = false
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.16
	env.adjustment_saturation = 1.12
	env.adjustment_color_correction = null
	moon.light_color = Color(0.74, 0.84, 1.0)
	moon.light_energy = 0.75
	moon.light_specular = 1.0

static func street(map_tex: Texture2D, tile: Callable, w: int, h: int) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = STREET
	m.set_shader_parameter("map_tex", map_tex)
	for t in ["street", "pavement"]:
		m.set_shader_parameter(t + "_tex", load(GROUND + t + ".webp"))
		m.set_shader_parameter(t + "_relief", load(GROUND + t + "_relief.webp"))
	wet(m)
	m.set_shader_parameter("rails_x", _rails(tile, w, h, true))
	m.set_shader_parameter("rails_y", _rails(tile, w, h, false))
	return m

## Tells a material that lies on the street where the canals of this map are.
static func wet(m: ShaderMaterial) -> void:
	m.set_shader_parameter("canals", 1.0 if canals else 0.0)
	if canals:
		m.set_shader_parameter("water_tex", canals)
		m.set_shader_parameter("map_size", Vector2(world.W, world.H))

static var canals: ImageTexture            # where this map has water, null where it has none
## Where a map has water ("=" on the generated ones), as one texel per tile; null where there is none.
static func water(tile: Callable, w: int, h: int) -> ImageTexture:
	var img := Image.create(w, h, false, Image.FORMAT_R8)
	var any := false
	for y in h:
		for x in w:
			if str(tile.call(x, y)) == "=":
				img.set_pixel(x, y, Color.WHITE)
				any = true
	return ImageTexture.create_from_image(img) if any else null

## Tram lines run where a street is open all the way: up to two columns or rows, well apart.
static func _rails(tile: Callable, w: int, h: int, columns: bool) -> Vector4:
	var n := w if columns else h
	var length := h if columns else w
	var free: Array = []
	for i in range(3, n - 3):
		var ok := true
		for k in length:
			for side in [-1, 0]:
				if str(tile.call(i + side, k) if columns else tile.call(k, i + side)) in ["#", "="]:
					ok = false
					break
			if not ok:
				break
		if ok:
			free.append(i)
	var out := [-9.0, -9.0, -9.0, -9.0]
	if free.is_empty():
		return Vector4(-9, -9, -9, -9)
	var middle := n * 0.5
	free.sort_custom(func(a, b): return absf(a - middle) < absf(b - middle))
	out[0] = float(free[0])
	for f in free:
		if absf(f - out[0]) > n * 0.22:
			out[1] = float(f)
			break
	return Vector4(out[0], out[1], out[2], out[3])

# ------------------------------------------------------------------ city
const HOUSES := ["city_a", "city_b", "city_c", "city_d", "city_e"]
const RARE := {"city_c": 0.55}        # the bright glass halls are the spice, not the meal
# what stands in a district of a map made from a seed (docs/generated-maps.md, "Places"): less is more often
const WARD_HOUSES := {"homes": {"city_d": -0.7, "city_b": -0.5, "city_a": 0.2, "city_e": 0.8, "city_c": 1.2},
	"works": {"city_c": -0.9, "city_e": -0.5, "city_a": 0.2, "city_d": 1.0, "city_b": 0.9}, "harbor": {"city_e": -0.9, "city_c": -0.2, "city_a": 0.4, "city_d": 0.9, "city_b": 0.9},
	"market": {"city_b": -0.8, "city_a": -0.5, "city_d": 0.1, "city_c": 0.6, "city_e": 0.9}, "yard": {"city_c": -0.4, "city_e": -0.6, "city_d": 0.8, "city_b": 0.8}}
const WARD_SIGNS := {"homes": 0.30, "works": 0.40, "harbor": 0.40, "market": 1.0, "yard": 0.25}
const Places := preload("res://sim/places.gd")

static func houses() -> bool:
	return has(HOUSES[0]) and has(HOUSES[1]) and has(HOUSES[2])

## Fills one block of the map with houses that look toward the camera, each on a lot near its own
## proportions. Every house is entered with the WorldView by itself, so that only the one that
## hides somebody turns see-through.
static func block(w: WorldView, comp: Array, mn: Vector2i, mx: Vector2i, whole: bool) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(mn) ^ 0x51f7
	var lots: Array = []
	if whole:
		_split(Rect2i(mn, mx - mn + Vector2i.ONE), rng, lots)
	else:
		for r in _rectangles(comp):
			_split(r, rng, lots)
	var last := ""
	var middle := Vector2(mn + mx + Vector2i.ONE) * 0.5
	var ward := str(Places.district_at(w.map, middle.x, middle.y).get("kind", ""))
	var likes: Dictionary = WARD_HOUSES.get(ward, {})
	for lot: Rect2i in lots:
		var best := ""
		var score := 1e9
		for id in HOUSES:
			if not has(id):
				continue
			var size: Array = facts(id).size
			var d := absf(log((lot.size.x / float(lot.size.y)) / (float(size[0]) / float(size[2])))) + rng.randf() * 0.6 \
				+ float(RARE.get(id, 0.0)) + (0.9 if id == last else 0.0) + float(likes.get(id, 0.0))
			if d < score:
				score = d
				best = id
		last = best
		var size: Array = facts(best).size
		var n := thing(best, Color.BLACK, 1.0)
		var k := Vector3(lot.size.x * 0.97 / float(size[0]), 0, lot.size.y * 0.97 / float(size[2]))
		k.y = clampf(sqrt(k.x * k.z) * rng.randf_range(0.8, 1.15), 0.0, 4.3 / float(size[1]))
		n.scale = k
		n.position = Vector3(lot.position.x + lot.size.x * 0.5, 0, lot.position.y + lot.size.y * 0.5)
		w.add_child(n)
		for c in n.find_children("*", "MeshInstance3D", true, false):
			(c as MeshInstance3D).set_instance_shader_parameter("lit", rng.randf_range(0.55, 1.1))
		var top := k.y * float(size[1])
		for y in lot.size.y:
			for x in lot.size.x:
				w._tower_at[lot.position + Vector2i(x, y)] = w._blocks.size()
		w._blocks.append({"meshes": n.find_children("*", "MeshInstance3D", true, false), "tank": null, "faded": false, "hold": 0.0, "id": best, "model": n,
			"box": AABB(Vector3(lot.position.x, 0, lot.position.y), Vector3(lot.size.x, top, lot.size.y))})
		w._max_tower_h = maxf(w._max_tower_h, top)
		# the windows of the front stand in the wet street before it
		if lot.end.y > mx.y:
			for i in lot.size.x * 2:
				w.lightmap.add_core(Vector2(lot.position.x + 0.25 + i * 0.5, lot.end.y + 0.1), Color(1.0, 0.56, 0.22), 0.16, rng.randf_range(0.2, 1.1))
			w.lightmap.add_light(Vector2(lot.position.x + lot.size.x * 0.5, lot.end.y + 0.5), Color(1.0, 0.58, 0.26), 0.8 + lot.size.x * 0.5, 0.55)
			if lot.size.x >= 2 and rng.randf() < float(WARD_SIGNS.get(ward, 0.75)):
				_sign(w, lot, top, rng)

## A landmark on its place (map.landmarks, sim/mapgen.gd). It cannot be shot to pieces: one finds one's way by it.
static func landmark(w: WorldView, mark: Dictionary) -> bool:
	var id := "landmark_" + str(mark.kind)
	if not has(id):
		return false
	var r := Rect2i(int(mark.rect[0]), int(mark.rect[1]), int(mark.rect[2]), int(mark.rect[3]))
	var n := thing(id, Color.BLACK, maxf(r.size.x, r.size.y))
	n.position = Vector3(r.position.x + r.size.x * 0.5, 0, r.position.y + r.size.y * 0.5)
	w.add_child(n)
	var meshes := n.find_children("*", "MeshInstance3D", true, false)
	for c: MeshInstance3D in meshes:
		c.set_instance_shader_parameter("lit", 1.15)
	for y in r.size.y:
		for x in r.size.x:
			w._tower_at[r.position + Vector2i(x, y)] = w._blocks.size()
	var top := float(facts(id).solid)
	w._blocks.append({"meshes": meshes, "tank": null, "faded": false, "hold": 0.0, "id": id, "model": n,
		"box": AABB(Vector3(r.position.x, 0, r.position.y), Vector3(r.size.x, top, r.size.y))})
	w._max_tower_h = maxf(w._max_tower_h, top)
	w._fade_mats[material(id)] = material(id, true)
	# its light lies on the street all round it, stronger before its front
	for k in [Vector3(0.5, 1.0, 1.0), Vector3(0.0, 0.5, 0.6), Vector3(1.0, 0.5, 0.6), Vector3(0.5, 0.0, 0.5)]:
		var at := Vector2(r.position) + Vector2(r.size) * Vector2(k.x, k.y)
		at += (at - Vector2(r.get_center())).normalized() * 0.7
		w.lightmap.add_light(at, Color(1.0, 0.66, 0.32), 2.0 + r.size.x * 0.35, 0.95 * k.z)
	for i in r.size.x * 2:
		w.lightmap.add_core(Vector2(r.position.x + 0.25 + i * 0.5, r.end.y + 0.1), Color(1.0, 0.62, 0.26), 0.16, 0.8)
	return true

## A shop sign on two iron posts at the front edge of a roof; the street below shows its light.
static func _sign(w: WorldView, lot: Rect2i, top: float, rng: RandomNumberGenerator) -> void:
	var i := rng.randi() % Mats.SIGNS.size()
	if not Mats.SIGNS[i][3]:                          # painted boards are the exception, neon is the rule
		i = rng.randi() % Mats.SIGNS.size()
	var mat := Mats.sign_mat(i, 0.3 if rng.randf() < 0.25 else 0.0, rng.randf() * 10.0)
	if mat == null:
		return
	var tex: Texture2D = mat.get_shader_parameter("tex")
	var wide := minf(2.4, lot.size.x * 0.8)
	var high := minf(wide * tex.get_height() / float(tex.get_width()), 1.0)
	wide = high * tex.get_width() / float(tex.get_height())
	var q := QuadMesh.new()
	q.size = Vector2(wide, high)
	var m := MeshInstance3D.new()
	m.mesh = q
	w._register_fog(mat)
	w._fade_mats[mat] = Mats.faded(mat)
	w._register_fog(w._fade_mats[mat])
	m.material_override = mat
	m.rotation.x = -0.5
	var at := Vector3(lot.position.x + lot.size.x * 0.5, top * 0.80 + high * 0.55, lot.end.y - 0.05)
	m.position = at
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	w.add_child(m)
	var parts: Array = [m]
	w._blocks[-1]["sign"] = parts                       # it comes down with its wall (Havoc) and turns see-through with it
	var iron := Mats.metal(Color(0.10, 0.09, 0.08), 0.6, 0.4)
	if not w._fade_mats.has(iron):
		w._fade_mats[iron] = Mats.faded(iron)
	for side in [-1, 1]:
		var post := MeshInstance3D.new()
		var b := BoxMesh.new()
		b.size = Vector3(0.05, high * 1.3, 0.05)
		post.mesh = b
		post.material_override = iron
		post.position = at + Vector3(side * wide * 0.36, -high * 0.35, -0.14)
		post.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		w.add_child(post)
		parts.append(post)
	var col: Color = Mats.SIGNS[i][1]
	var e := float(Mats.SIGNS[i][2])
	w.lightmap.add_light(Vector2(at.x, lot.end.y + 0.9), col, 3.8, 1.7 * e)
	for k in 4:
		w.lightmap.add_core(Vector2(at.x + (k - 1.5) * wide * 0.22, lot.end.y + 0.12), col, 0.2, 1.1 * e)

## Cuts a block of any shape into as few rectangles as a simple search finds.
static func _rectangles(comp: Array) -> Array:
	var left := {}
	for p: Vector2i in comp:
		left[p] = true
	var out: Array = []
	while not left.is_empty():
		var best := Rect2i()
		for p: Vector2i in left:
			var w := 1
			while left.has(p + Vector2i(w, 0)):
				w += 1
			var h := 1
			while w > 0:
				var full := true
				for x in w:
					full = full and left.has(p + Vector2i(x, h))
				if not full:
					break
				h += 1
			if w * h > best.get_area():
				best = Rect2i(p, Vector2i(w, h))
		for y in best.size.y:
			for x in best.size.x:
				left.erase(best.position + Vector2i(x, y))
		out.append(best)
	return out

static func _split(r: Rect2i, rng: RandomNumberGenerator, out: Array) -> void:
	if r.size.x <= 5 and r.size.y <= 4 and r.size.x <= r.size.y * 2.4 and r.size.y <= r.size.x * 1.5:
		out.append(r)
	elif r.size.x > r.size.y * 1.3 or r.size.x > 5:
		var a := clampi(int(round(r.size.x * rng.randf_range(0.36, 0.64))), 1, r.size.x - 1)
		_split(Rect2i(r.position, Vector2i(a, r.size.y)), rng, out)
		_split(Rect2i(r.position + Vector2i(a, 0), Vector2i(r.size.x - a, r.size.y)), rng, out)
	else:
		var a := clampi(int(round(r.size.y * 0.5)), 1, r.size.y - 1)
		_split(Rect2i(r.position, Vector2i(r.size.x, a)), rng, out)
		_split(Rect2i(r.position + Vector2i(0, a), Vector2i(r.size.x, r.size.y - a)), rng, out)

## The district stands on a terrace high above the rest of the city, which lies in the mist below.
static func edge(w: int, h: int) -> Node3D:
	var n := Node3D.new()
	var far := MeshInstance3D.new()
	var p := PlaneMesh.new()
	p.size = Vector2(w + 160, h + 160)
	far.mesh = p
	far.position = Vector3(w * 0.5, -9.0, h * 0.5)
	var m := ShaderMaterial.new()
	m.shader = preload("res://render/foundry/far_city.gdshader")
	m.set_shader_parameter("far_tex", load(GROUND + "far_city.webp"))
	m.set_shader_parameter("noise_tex", noise())
	far.material_override = m
	far_mat = m
	far.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	n.add_child(far)
	var stone := StandardMaterial3D.new()
	stone.albedo_texture = load(GROUND + "pavement.webp")
	stone.albedo_color = Color(0.75, 0.75, 0.8)
	stone.uv1_triplanar = true
	stone.uv1_world_triplanar = true
	stone.uv1_scale = Vector3.ONE * 0.3
	stone.roughness = 0.6
	# a railing of iron, its handrail worn to the brass; the posts are one mesh drawn many times
	var brass := Mats.metal(Color(0.34, 0.24, 0.12), 0.42, 0.85)
	var iron := Mats.metal(Color(0.085, 0.090, 0.105), 0.55, 0.7)
	var posts: Array[Transform3D] = []
	for side in 4:
		var along := w if side < 2 else h
		var at := Vector3(w * 0.5, 0, -0.35) if side == 0 else (Vector3(w * 0.5, 0, h + 0.35) if side == 1 else (Vector3(-0.35, 0, h * 0.5) if side == 2 else Vector3(w + 0.35, 0, h * 0.5)))
		for i in int(along / 1.5) + 2:
			var d := minf(i * 1.5 - 0.35, along + 0.35)
			var where := Vector3(d, 0.42, at.z) if side < 2 else Vector3(at.x, 0.42, d)
			posts.append(Transform3D(Basis.from_scale(Vector3(1.7, 1.12, 1.7) if i % 4 == 0 else Vector3.ONE), where))
		for part in [[stone, 0.7, 9.0, -4.3], [brass, 0.075, 0.05, 0.66], [iron, 0.04, 0.035, 0.44], [iron, 0.04, 0.035, 0.30]]:
			var box := BoxMesh.new()
			box.size = Vector3(along + 1.4, part[2], part[1]) if side < 2 else Vector3(part[1], part[2], along + 1.4)
			var b := MeshInstance3D.new()
			b.mesh = box
			b.material_override = part[0]
			b.position = at + Vector3(0, part[3], 0)
			b.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			n.add_child(b)
	var post := BoxMesh.new()
	post.size = Vector3(0.055, 0.50, 0.055)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = post
	mm.instance_count = posts.size()
	for i in posts.size():
		mm.set_instance_transform(i, posts[i])
	var row := MultiMeshInstance3D.new()
	row.multimesh = mm
	row.material_override = iron
	row.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	n.add_child(row)
	return n

## Lightning into a roof: one jagged stem with a few arms, white, gone in a third of a second.
static func bolt(fx: Vfx, a: Vector3, b: Vector3) -> void:
	var f := fx._fx(Vector3.ZERO, 0.34)
	var im := ImmediateMesh.new()
	var stem: Array = [a]
	for i in range(1, 15):
		stem.append(a.lerp(b, i / 15.0) + Vector3(randf_range(-0.55, 0.55), 0, randf_range(-0.35, 0.35)))
	stem.append(b)
	var arms: Array = [[stem, 0.055]]
	for n in 4:
		var from := randi_range(3, 11)
		var arm: Array = [stem[from]]
		var way := Vector3(randf_range(-1, 1), -0.8, randf_range(-0.6, 0.6)).normalized()
		for i in 4:
			arm.append((arm[-1] as Vector3) + way * 0.7 + Vector3(randf_range(-0.3, 0.3), 0, randf_range(-0.3, 0.3)))
		arms.append([arm, 0.022])
	im.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	for arm: Array in arms:
		var p: Array = arm[0]
		for i in p.size() - 1:
			var x := Vector3(float(arm[1]), 0, 0)
			for v: Vector3 in [p[i] - x, p[i] + x, p[i + 1] + x, p[i] - x, p[i + 1] + x, p[i + 1] - x]:
				im.surface_add_vertex(v)
	im.surface_end()
	var m := MeshInstance3D.new()
	m.mesh = im
	m.material_override = Mats.glow(Color(0.78, 0.86, 1.0), 9.0)
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	f.add_child(m)
	f.on_update = func(n: Vfx.Fx, _k: float, _d: float) -> void:
		m.visible = n.age < 0.12 or n.age > 0.20
	fx.sparks(b, Color(0.8, 0.9, 1.0), 14, 4.0)
	puff(fx, b, 1.4, 1.6, 0.2, Color(0.10, 0.10, 0.12, 0.5), 0.6)

static func steam(at: Vector3) -> Node3D:
	var p := CPUParticles3D.new()
	p.amount = 9
	p.lifetime = 3.2
	p.preprocess = 3.0
	var q := QuadMesh.new()
	q.size = Vector2(1.0, 1.0)
	p.mesh = q
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.vertex_color_use_as_albedo = true
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.albedo_texture = Mats.soft_dot_texture()
	p.material_override = m
	p.direction = Vector3.UP
	p.spread = 14.0
	p.initial_velocity_min = 0.5
	p.initial_velocity_max = 0.9
	p.gravity = Vector3(0.22, 0.06, -0.05)
	p.scale_amount_min = 0.7
	p.scale_amount_max = 1.6
	var sc := Curve.new()
	sc.add_point(Vector2(0, 0.35))
	sc.add_point(Vector2(1, 1.9))
	p.scale_amount_curve = sc
	var g := Gradient.new()
	g.set_color(0, Color(0.60, 0.44, 0.32, 0.0))
	g.add_point(0.12, Color(0.55, 0.45, 0.38, 0.16))
	g.set_color(g.get_point_count() - 1, Color(0.24, 0.28, 0.36, 0.0))
	p.color_ramp = g
	p.position = at + Vector3(0, 0.1, 0)
	return p

# ------------------------------------------------------------------ fire and smoke
static var _noise: ImageTexture

static func noise() -> ImageTexture:
	if _noise == null:
		var n := FastNoiseLite.new()
		n.frequency = 0.02
		n.fractal_octaves = 4
		var img := n.get_seamless_image(256, 256)
		img.generate_mipmaps()
		_noise = ImageTexture.create_from_image(img)
	return _noise

static var _puff_mat: ShaderMaterial
static var _puff_mesh: QuadMesh

## One puff at `pos` that lives `life` seconds, `size` tiles wide; see fire.gdshader for heat and tint.
static func puff(fx: Vfx, pos: Vector3, size: float, life: float, heat: float, tint: Color, rise := 0.4, drift := Vector3.ZERO, gas := Color(0, 0, 0, 0)) -> void:
	if is_instance_valid(world) and world.havoc:
		world.havoc.puff(pos, size, life, heat, tint, Vector3(drift.x, drift.y + rise, drift.z), gas)
		return
	if _puff_mat == null:
		_puff_mat = ShaderMaterial.new()
		_puff_mat.shader = preload("res://render/foundry/fire.gdshader")
		_puff_mat.set_shader_parameter("noise_tex", noise())
		_puff_mesh = QuadMesh.new()
	var f := fx._fx(pos, life)
	var m := MeshInstance3D.new()
	m.mesh = _puff_mesh
	m.material_override = _puff_mat
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	m.scale = Vector3.ONE * size
	m.set_instance_shader_parameter("heat", heat)
	m.set_instance_shader_parameter("seed", randf() * 40.0)
	m.set_instance_shader_parameter("tint", tint)
	m.set_instance_shader_parameter("gas", gas)
	m.set_instance_shader_parameter("age", 0.0)
	f.add_child(m)
	f.on_update = func(n: Vfx.Fx, k: float, d: float) -> void:
		m.set_instance_shader_parameter("age", k)
		n.position += (Vector3(0, rise * (1.0 - k * 0.5), 0) + drift) * d

static func blast(fx: Vfx, pos: Vector3, size: float, gas := Color(0, 0, 0, 0)) -> void:
	puff(fx, pos + Vector3(0, 0.45 * size, 0), 3.0 * size, 0.9 + 0.25 * size, 1.0, Color(0.045, 0.040, 0.045, 0.95), 0.9, Vector3.ZERO, gas)
	for i in (5 if gas.a > 0.0 else 3) if fx.load_scale() > 0.5 else 1:
		var d := Vector3(randf_range(-1, 1), 0.25, randf_range(-1, 1)).normalized()
		puff(fx, pos + d * 0.45 * size + Vector3(0, 0.3 * size, 0), size * randf_range(1.2, 1.9), randf_range(0.7, 1.1), 0.8, Color(0.05, 0.045, 0.05, 0.9), 0.7, d * (0.8 if gas.a == 0.0 else 2.2), gas)
	puff(fx, pos + Vector3(0, 0.8 * size, 0), 2.6 * size, 2.6, 0.0, Color(0.055, 0.055, 0.065, 0.55), 0.8, Vector3(0.25, 0, -0.1))

## A wreck or a wall that burns for a while.
static func fire(fx: Vfx, pos: Vector3, size: float, life: float) -> void:
	if is_instance_valid(world) and world.havoc:
		world.havoc.fire(pos + Vector3(0, 0.1, 0), size, life * 1.6)
		return
	var f := fx._fx(pos, life)
	var l := fx._flash_light(f, Color(1.0, 0.5, 0.2), 1.6 * size, 3.0 + 2.0 * size)
	var wait := [0.0, 0.0]
	f.on_update = func(n: Vfx.Fx, k: float, d: float) -> void:
		wait[0] -= d
		wait[1] -= d
		if l:
			l.light_energy = 1.6 * size * (1.0 - k) * (0.8 + 0.2 * sin(n.age * 23.0) * sin(n.age * 7.0))
		if wait[0] <= 0.0 and k < 0.8:
			wait[0] = 0.13 / maxf(fx.load_scale(), 0.3)
			var at := pos + Vector3(randf_range(-0.35, 0.35), 0.2, randf_range(-0.35, 0.35)) * size
			puff(fx, at, size * randf_range(0.9, 1.4) * (1.0 - k * 0.5), 0.7, 0.9, Color(0.05, 0.045, 0.05, 0.6), 1.3)
		if wait[1] <= 0.0 and k < 0.9:
			wait[1] = 0.5
			puff(fx, pos + Vector3(0, 0.8 * size, 0), size * 1.8, 2.4, 0.0, Color(0.05, 0.05, 0.06, 0.45), 1.0, Vector3(0.3, 0, -0.1))

## A burst from a rifle or the shot of a big gun: flash at the muzzle, tracers with the owner's color behind them, and a
## hit that throws sparks. `heavy`: one shell with smoke and a burst where it lands.
static func volley(fx: Vfx, a: Vector3, b: Vector3, team: Color, heavy := false) -> void:
	var hot := Color(1.0, 0.72, 0.36)
	var way := b - a
	var far := way.length()
	if far < 0.1:
		return
	var dir := way / far
	fx.muzzle(a, hot, 1.9 if heavy else 0.85)
	if heavy:
		puff(fx, a + dir * 0.3, 1.3, 0.8, 0.25, Color(0.16, 0.14, 0.13, 0.6), 0.6, dir * 0.8)
	var shots := 1 if heavy else maxi(1, int(round(3.0 * fx.load_scale())))
	for i in shots:
		var wait := 0.075 * i
		var fly := far / (30.0 if heavy else 36.0)
		var side := dir.cross(Vector3.UP) * randf_range(-0.22, 0.22) * (0.0 if heavy else 1.0)
		var to := b + side + Vector3(0, randf_range(-0.15, 0.2), 0) * (0.0 if heavy else 1.0)
		var f := fx._fx(a, wait + fly)
		var core := Node3D.new()
		f.add_child(core)
		for part in ([[0.055, 0.9, Mats.glow(hot.lerp(Color.WHITE, 0.5), 5.0)], [0.15, 2.0, Mats.additive(Color(team.r, team.g, team.b, 0.30))]] if heavy
				else [[0.017, 0.75, Mats.glow(hot.lerp(Color.WHITE, 0.35), 5.0)], [0.042, 1.5, Mats.additive(Color(team.r, team.g, team.b, 0.34))]]):
			core.add_child(_streak(part[0], part[1], part[2]))
		# turned in place: look_at_from_position would move it to the corner of the map
		core.basis = Basis.looking_at(dir, Vector3.UP if absf(dir.y) < 0.99 else Vector3.RIGHT) * Basis(Vector3.UP, PI / 2)
		core.visible = i == 0
		f.on_update = func(n: Vfx.Fx, k: float, _d: float) -> void:
			var s := (k * (wait + fly) - wait) / fly
			core.visible = s >= 0.0
			n.global_position = a.lerp(to, clampf(s, 0.0, 1.0))
		var last := i == shots - 1
		f.on_done = func(_n: Vfx.Fx) -> void:
			if heavy:
				fx.explosion(to, 0.8)
			else:
				fx.sparks(to, hot, 6 if last else 3, 3.4)
				if last:
					fx.impact(to, team, 0.45)

static var _cones := {}

## A tracer: thick at its head, which is at the origin, and drawn out to nothing behind it. It flies toward +X.
static func _streak(radius: float, long: float, mat: Material) -> MeshInstance3D:
	var key := Vector2(radius, long)
	if not _cones.has(key):
		var c := CylinderMesh.new()
		c.top_radius = radius
		c.bottom_radius = 0.0
		c.height = long
		c.radial_segments = 6
		c.rings = 1
		_cones[key] = c
	var m := MeshInstance3D.new()
	m.mesh = _cones[key]
	m.material_override = mat
	m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	m.rotation.z = -PI / 2
	m.position.x = -long * 0.5
	return m

## A shell of the artillery: it climbs and falls on a steep arc, nose first, glowing, with smoke behind it.
static func lob(fx: Vfx, a: Vector3, b: Vector3, team: Color, flight: float) -> void:
	var apex := 2.0 + Vector2(b.x - a.x, b.z - a.z).length() * 0.3
	var f := fx._fx(a, maxf(0.1, flight))
	var shell := Node3D.new()
	f.add_child(shell)
	shell.add_child(_streak(0.075, 0.55, Mats.glow(Color(1.0, 0.70, 0.38), 5.0)))
	shell.add_child(_streak(0.12, 1.5, Mats.additive(Color(team.r, team.g, team.b, 0.30))))
	var smoke := [0.0]
	f.on_update = func(n: Vfx.Fx, k: float, d: float) -> void:
		var q := a.lerp(b, k)
		q.y += 4.0 * apex * k * (1.0 - k)
		var dir := (b - a + Vector3(0, 4.0 * apex * (1.0 - 2.0 * k), 0)).normalized()
		n.global_position = q
		shell.basis = Basis.looking_at(dir, Vector3.UP if absf(dir.y) < 0.99 else Vector3.RIGHT) * Basis(Vector3.UP, PI / 2)
		smoke[0] += d
		if smoke[0] > 0.05:
			smoke[0] = 0.0
			puff(fx, q, 0.45, 0.7, 0.1, Color(0.20, 0.18, 0.17, 0.42), 0.25)
	f.on_done = func(_n: Vfx.Fx) -> void:
		fx.explosion(b, 1.0, team)

## How the Breakers fight: a torch two tiles long, or shears and jaws that close on iron.
static func close_blow(fx: Vfx, a: Vector3, b: Vector3, team: Color, who: String) -> void:
	var hot := Color(1.0, 0.66, 0.28)
	if who == "infantry":
		for i in 4:
			puff(fx, a.lerp(b, 0.25 + 0.22 * i), 0.35 + 0.12 * i, 0.28, 1.0, Color(0.10, 0.07, 0.05, 0.5), 0.5, (b - a) * 0.9)
		fx.sparks(b, hot, 6, 3.0)
		return
	fx.sparks(b, hot, 22 if who in ["tank", "bastion"] else 12, 5.0)
	fx.impact(b, hot, 0.9 if who in ["tank", "bastion"] else 0.6)
	if who in ["tank", "bastion"]:
		fx.shake.emit(0.05)
