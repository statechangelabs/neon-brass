extends SceneTree
## Films a battle for the website's flight (docs/web.md, "The flight"): the simulation plays it, the game draws it, and
## a very long lens takes it from the game's own angle, so that the page can lay the film over the city and fly over it.
##
##   scripts/godot_offscreen.py --fixed-fps 30 --path game -s ../scripts/web_war.gd -- --look=foundry \
##       --war=<web/flight/war.json> --battle=<name> --out=<dir> [--from=<second>] [--to=<second>] [--every=1] [--plate]
##
## --plate --battle=city takes the heights of the whole map. --plate with a battle takes the same place once, wider and empty, with nobody in it: what the page shows around and behind the film.
##
## --clip films the same battle as a clip of its own instead: 1920 by 1080, through the camera the game is played with, in
## its rain, without the interface. "clip" in the battle says from where to where: [x, y, distance], twice.
## --clip=upright does it 1080 by 1920, along "upright".
##
## Writes <dir>/c_0001.jpg (what one sees) and <dir>/h_0001.png (how high above the street each point of it stands,
## black 0, white TALL tiles, at half the size), and <dir>/battle.json (where the film lies on the map, and every
## fall and death in it by the second, so that a caption can be checked against the fight). In the heights soldiers and
## machines are left out: they stay the pictures they are. A gunship has one height, and a building is a plain block.

const PITCH := 57.0        # CameraRig.pitch_deg in the new look
const LENS := 1.0          # degrees
const FPS := 30.0
const TALL := 12.0
const RINGS := 0.18
const ROOF := 0.40         # how high a building's roof lies, in its own widths; masts and chimneys stand above it
const HEIGHT_LAYER := 1 << 19        # what the camera of heights sees: the houses, and stand-ins for what fights

var world: WorldView
var sim: Sim
var spec := {}
var war := {}
var out := ""
var every := 1
var _color: SubViewport
var _height: SubViewport
var _groups := {}          # name -> [entity ids]
var _said: Array = []
var _plate := false
var _clip := false
var _upright := false
var _blocks := {}          # entity id -> its stand-in in the heights
var _flat: ShaderMaterial
var _glow: ShaderMaterial  # the light of a lamplighter's lamp, soft at its edge


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var o := {}
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--"):
			var kv := a.substr(2).split("=", true, 1)
			o[kv[0]] = kv[1] if kv.size() > 1 else "true"
	out = str(o.get("out", ""))
	every = int(o.get("every", 1))
	_plate = o.has("plate")
	_clip = o.has("clip")
	_upright = str(o.get("clip", "")) == "upright"
	war = JSON.parse_string(FileAccess.get_file_as_string(str(o.war)))
	for b in war.battles:
		if b.name == str(o.battle):
			spec = b
	if str(o.battle) == "city":
		spec = {"name": "city", "plate": war.city, "seats": war.battles[0].seats, "place": [], "orders": [], "seconds": 0}
		war.ppt = 40
	if spec.is_empty() or out == "":
		printerr("web_war: --war, --battle and --out are needed")
		quit(2)
		return
	DirAccess.make_dir_recursive_absolute(out)
	seed(7)                              # the same sparks every time
	if _plate:
		spec.area = spec.plate
	_prepare()
	_cameras()
	for i in 14:
		_sync()
		await process_frame
	if _plate:
		await _save("plate", "plate_h")
		quit()
		return
	await _film(-float(spec.get("lead", 1.5)), 0.0, false)    # the marching up; the effects and the light settle in it
	await _film(float(o.get("from", 0.0)), float(o.get("to", spec.seconds)))
	var f := FileAccess.open(out + "/battle.json", FileAccess.WRITE)
	f.store_string(JSON.stringify({"name": spec.name, "area": spec.area, "ppt": war.ppt, "pitch": PITCH, "tall": TALL, "seconds": spec.seconds, "said": _said}))
	f.close()
	quit()


## The map of the flight with this battle's headquarters on it, and its armies in their places.
func _prepare() -> void:
	var map: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/maps/%s.json" % war.map))
	map.starts = []
	var players := []
	for s in spec.seats:
		map.starts.append({"x": s.hq[0], "y": s.hq[1]})
		players.append({"faction": s.side, "start": players.size()} if not s.has("team") else {"faction": s.side, "team": s.team, "start": players.size()})
	map.erase("layouts")
	map.erase("frames")
	GameData.set_ruleset("v2")
	sim = Sim.new({"ruleset": "v2", "airships": true, "seed": int(spec.get("seed", 7)), "map": map, "players": players})
	for p in players.size():
		sim.debug_set_brass(p, 5000)
	for e in sim.view(-1).entities:
		if e.type == "hq":
			_groups["hq%d" % int(e.owner)] = [int(e.id)]
	for g in spec.place:
		_place(g)
	for d in spec.get("hurt", []):       # a battle that has been going on for a while has marks on its houses
		for id in _groups.get(d.who, []):
			var e = sim.debug_ent(id)
			e.hp = maxi(1, int(e.max_hp * float(d.left)))
	world = WorldView.new()
	world.cull_fx = false
	root.add_child(world)
	world.setup(map, spec.seats.map(func(s): return s.side), -1, false)
	world.fade_towers = false
	world.set_rain(false)                # the page lets it rain
	world.cam.edge_scroll = false
	world.cam.keys_enabled = false
	world.cam.dist = 21.0
	world.cam._target_dist = 21.0
	world.cam.focus(Vector2(spec.area[0], spec.area[1]))
	var all: Dictionary = Hours.data().lights
	var hour: Variant = "rain" if _clip else spec.get("hour", "night")     # a clip is always the rainy night
	var light: Dictionary = Hours._mix(all[hour[0]], all[hour[1]], float(hour[2])) if hour is Array else (all[hour] as Dictionary).duplicate()
	light["wet"] = 1.0
	if not _clip:
		light.merge(spec.get("light", {}), true)
	if _clip:
		light.rain = maxf(light.rain, 0.9)
		light.cloud = maxf(light.cloud, 0.5)
		world.set_rain(true)
	else:
		world._env.environment.fog_enabled = false     # the haze is distance, and this lens is far away
		if world.weather:
			world.weather.visible = false              # rain, mist and clouds are the page's: they hang in the air before its camera
			world.weather.process_mode = Node.PROCESS_MODE_DISABLED
	world.set_light(light)


## {"who": name, "seat": 0, "type": "infantry", "n": 8, "at": [x, y], "wide": [x, y]}: n of them in rows over a field.
## Buildings: "at" is their upper left corner.
func _place(g: Dictionary) -> void:
	var ids := []
	var n := int(g.get("n", 1))
	var wide: Array = g.get("wide", [0, 0])
	var cols := maxi(1, roundi(sqrt(n * maxf(float(wide[0]), 0.1) / maxf(float(wide[1]), 0.1))))
	var rows := ceili(n / float(cols))
	for i in n:
		var c := i % cols
		var r := i / cols
		var x := float(g.at[0]) + (float(wide[0]) * ((c + 0.5 * (r % 2)) / maxf(cols - 0.5, 1.0) - 0.5) if n > 1 else 0.0)
		var y := float(g.at[1]) + (float(wide[1]) * (r / maxf(rows - 1.0, 1.0) - 0.5) if rows > 1 else 0.0)
		ids.append(sim.debug_spawn(int(g.seat), str(g.type), x, y))
	if not _groups.has(g.who):
		_groups[g.who] = []
	_groups[g.who].append_array(ids)


## {"at": second, "who": name, "do": "attack_move", "to": [x, y], "wide": [x, y]}; "on": name of a group to attack. "do" may be "crash" (Moonshiners)
## and "walk" (buildings of the Caravan) too.
func _orders() -> void:
	var now := sim.tick / float(Sim.TICKS_PER_SEC)      # counted from the first step, the lead included
	for o in spec.orders:
		if o.has("done") or float(o.at) > now:
			continue
		o["done"] = true
		var ids: Array = _groups[o.who].filter(func(id): return sim.debug_ent(id) != null and sim.debug_ent(id).alive)
		if ids.is_empty():
			continue
		var seat: int = sim.debug_ent(ids[0]).owner
		if o.has("on"):
			for t in _groups[o.on]:
				if sim.debug_ent(t) != null and sim.debug_ent(t).alive:
					_say(sim.submit(seat, {"tool": "attack", "units": ids, "target": t}), o)
					break
		elif o.do == "crash":
			for id in ids:
				_say(sim.submit(seat, {"tool": "use_ability", "unit": id, "ability": "crash"}), o)
		elif o.do == "walk":                       # a building of the Caravan: "to" is where its upper left corner settles
			for id in ids:
				_say(sim.submit(seat, {"tool": "use_ability", "unit": id, "ability": "walk", "x": int(o.to[0]), "y": int(o.to[1])}), o)
		else:
			var wide: Array = o.get("wide", [0, 0])
			for i in ids.size():                   # each its own place on the line, or they come as a heap
				var k := float((i * 7) % ids.size()) / maxf(ids.size() - 1.0, 1.0) - 0.5 if ids.size() > 1 else 0.0
				_say(sim.submit(seat, {"tool": o.do, "units": [ids[i]], "x": float(o.to[0]) + wide[0] * k, "y": float(o.to[1]) + wide[1] * k}), o)


func _say(answer: Variant, o: Dictionary) -> void:
	if answer is Dictionary and not bool(answer.get("ok", true)):
		print("web_war: order refused: ", o, " ", answer)


func _materials() -> void:
	_glow = ShaderMaterial.new()
	_glow.shader = Shader.new()
	_glow.shader.code = """shader_type spatial;
render_mode unshaded, blend_add, shadows_disabled, depth_draw_never;
void fragment() { float r = length(UV * 2.0 - 1.0); ALBEDO = vec3(1.0, 0.66, 0.28) * pow(max(1.0 - r, 0.0), 1.6) * 0.16; }"""
	_flat = ShaderMaterial.new()
	_flat.shader = Shader.new()
	_flat.shader.code = """shader_type spatial;
render_mode unshaded, shadows_disabled, cull_disabled;
instance uniform float level = 3.0;
void vertex() {      // along the line of sight onto one level: the same outline, but flat
	vec3 p = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 d = -INV_VIEW_MATRIX[2].xyz;
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(p + d * ((level - p.y) / d.y), 1.0);
}
void fragment() { ALBEDO = vec3(1.0); }"""


func _cameras() -> void:
	root.disable_3d = true
	_materials()
	if _clip:
		_color = _view(Vector2i(1080, 1920) if _upright else Vector2i(1920, 1080), 0xFFFFF & ~HEIGHT_LAYER)
		_color.msaa_3d = Viewport.MSAA_4X
		return
	var ppt := float(war.ppt)
	var size := Vector2i(int(spec.area[2] * ppt), int(spec.area[3] * ppt))
	_color = _view(size, 0xFFFFF & ~HEIGHT_LAYER)
	_color.msaa_3d = Viewport.MSAA_4X
	_height = _view(size / 2, HEIGHT_LAYER)
	for n: GeometryInstance3D in world.find_children("*", "GeometryInstance3D", true, false):   # the street and the houses, not the lamps
		var box := n.global_transform * n.get_aabb()
		if (n is MeshInstance3D or n is MultiMeshInstance3D) and not (n.get_parent() is EntityVisual) and (box.size.y < 0.2 or box.size.x > 2.0):
			n.layers |= HEIGHT_LAYER
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color.BLACK
	(_height.get_child(0) as Camera3D).environment = env
	var q := MeshInstance3D.new()
	var qm := QuadMesh.new()
	qm.size = Vector2(2, 2)
	q.mesh = qm
	q.extra_cull_margin = 16384.0
	q.layers = HEIGHT_LAYER
	var sh := Shader.new()
	sh.code = """shader_type spatial;
render_mode unshaded, fog_disabled, shadows_disabled, depth_test_disabled, cull_disabled;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform float tall;
void vertex() { POSITION = vec4(VERTEX.xy, 1.0, 1.0); }
void fragment() {
	vec4 p = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, texture(depth_tex, SCREEN_UV).r, 1.0);
	float h = clamp((INV_VIEW_MATRIX * vec4(p.xyz / p.w, 1.0)).y / tall, 0.0, 1.0);
	ALBEDO = vec3(h <= 0.04045 ? h / 12.92 : pow((h + 0.055) / 1.055, 2.4));
	ALPHA = 1.0;
}"""
	var m := ShaderMaterial.new()
	m.shader = sh
	m.set_shader_parameter("tall", TALL)
	m.render_priority = 127
	q.material_override = m
	world.add_child(q)


## The world as the simulation has it now, and the stand-ins of its buildings and gunships in the heights.
func _sync() -> void:
	var view: Dictionary = sim.view(-1)
	if _plate:
		view.entities = (view.entities as Array).filter(func(e): return e.kind != "unit" and e.kind != "building")
	world.sync(view)
	for id in _blocks.keys():
		if not world.visuals.has(id):
			if is_instance_valid(_blocks[id]):
				_blocks[id].queue_free()
			_blocks.erase(id)
	for id in world.visuals:
		var v: EntityVisual = world.visuals[id]
		if v.kind == "building" and not _blocks.has(id):
			var m := MeshInstance3D.new()
			var b := BoxMesh.new()
			var roof := minf(v.height, v.footprint * ROOF)
			b.size = Vector3(v.footprint * 0.94, roof, v.footprint * 0.94)
			m.mesh = b
			m.layers = HEIGHT_LAYER
			m.position = Vector3(v.position.x, roof * 0.5, v.position.z)
			world.add_child(m)
			_blocks[id] = m
		if v.kind == "mast":                            # rings that tell a player something, and hide the street from a visitor
			for m: MeshInstance3D in v.find_children("*", "MeshInstance3D", true, false):
				if m.material_override == v._cap_mat:
					m.visible = false
		if v._light and v._light.material_override != _glow:
			v._light.material_override = _glow
			(v._light.mesh as PlaneMesh).size *= 1.25
	for k in Mats._cache:                              # the rings under soldiers and machines: a breath of them
		if str(k).begins_with("ubase"):
			(Mats._cache[k] as ShaderMaterial).set_shader_parameter("ring", RINGS)
	for id in world._sinking:
		world._sinking[id].ring.visible = false
	for a: Airship in _ships(world):
		for m: MeshInstance3D in a._meshes:
			if not is_instance_valid(m):
				continue
			var twin: MeshInstance3D = m.get_node_or_null("Level")
			if twin == null:
				if str(m.name).begins_with("Frame") or str(m.name).begins_with("Gas"):
					continue
				twin = MeshInstance3D.new()
				twin.name = "Level"
				twin.mesh = m.mesh
				twin.material_override = _flat
				twin.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				twin.extra_cull_margin = 8.0
				twin.layers = HEIGHT_LAYER
				m.add_child(twin)
			twin.set_instance_shader_parameter("level", maxf(a.global_position.y, 0.0))


func _ships(n: Node) -> Array:
	var found := []
	for c in n.get_children():
		if c is Airship:
			found.append(c)
		elif c is EntityVisual:
			found.append_array(_ships(c))
	return found


func _save(color: String, height: String) -> void:
	await RenderingServer.frame_post_draw
	_color.get_texture().get_image().save_png("%s/%s.png" % [out, color]) if _plate else _color.get_texture().get_image().save_jpg("%s/%s.jpg" % [out, color], 0.95)
	if _clip:
		return
	var h := _height.get_texture().get_image()
	h.convert(Image.FORMAT_L8)
	h.save_png("%s/%s.png" % [out, height])


func _view(size: Vector2i, mask: int) -> SubViewport:
	var v := SubViewport.new()
	v.size = size
	v.world_3d = root.find_world_3d()
	v.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var c := Camera3D.new()
	c.fov = LENS
	c.cull_mask = mask
	v.add_child(c)
	root.add_child(v)
	c.current = true
	if _clip:
		c.fov = CameraRig.FOV
		c.near = 0.5
		c.far = 400.0
		return v
	var far := float(spec.area[3]) * 0.5 / tan(deg_to_rad(LENS * 0.5))
	c.near = far - 60.0
	c.far = far + 60.0
	var b := Basis(Vector3.RIGHT, deg_to_rad(-PITCH))
	c.global_transform = Transform3D(b, Vector3(spec.area[0], 0, spec.area[1]) + b.z * far)
	world._moon.directional_shadow_max_distance = far + 60.0
	return v


## The clip's camera, `k` of its way along.
func _steer(k: float) -> void:
	var at: Array = spec.get("upright" if _upright else "clip", [[spec.area[0], spec.area[1], 21.0], [spec.area[0], spec.area[1], 16.0]])
	var a := Vector3(at[0][0], at[0][1], at[0][2])
	var p := a.lerp(Vector3(at[1][0], at[1][1], at[1][2]), smoothstep(0.0, 1.0, k))
	var b := Basis(Vector3.RIGHT, deg_to_rad(-PITCH))
	var cam: Camera3D = _color.get_child(0)
	cam.global_transform = Transform3D(b, Vector3(p.x, 0, p.y) + b.z * p.z * CameraRig.DIST_K)
	world.cam.dist = p.z
	world.cam._target_dist = p.z
	world.cam.focus(Vector2(p.x, p.y))      # the rain falls where the game's own camera is


func _film(from: float, to: float, keep := true) -> void:
	var acc := 0.0
	var seen := sim.tick
	var n := 0
	for f in ceili((to - minf(from, 0.0)) * FPS):
		acc += 1.0 / FPS
		while acc >= 1.0 / Sim.TICKS_PER_SEC:
			acc -= 1.0 / Sim.TICKS_PER_SEC
			_orders()
			sim.step()
			_sync()
			var ev: Array = sim.events_since(seen)
			world.play_events(ev, 1.0)
			for e in ev:
				if keep and str(e.type) in ["death", "crash", "ignite", "hq_destroyed", "seat_out", "building_destroyed"]:
					_said.append([snappedf(f / FPS, 0.1), str(e.type), str(e.get("unit_type", "")), int(e.get("owner", -1)), snappedf(float(e.get("x", 0)), 0.1), snappedf(float(e.get("y", 0)), 0.1)])
			seen = sim.tick
		world.alpha = acc * Sim.TICKS_PER_SEC
		if _clip:
			_steer(clampf(f / FPS / float(spec.seconds), 0.0, 1.0) if keep else 0.0)
		var kept: bool = keep and f / FPS >= from and f % every == 0
		for v: SubViewport in [_color, _height]:         # what is not kept is played but not drawn: many times as fast
			if v:
				v.render_target_update_mode = SubViewport.UPDATE_ONCE if kept else SubViewport.UPDATE_DISABLED
		if kept:
			n += 1
			await _save("c_%04d" % n, "h_%04d" % n)
		else:
			await process_frame
	if keep:
		print("web_war: ", spec.name, " ", n, " pictures, tick ", sim.tick, ", winner ", sim.winner(), ", ", _said.size(), " falls")
