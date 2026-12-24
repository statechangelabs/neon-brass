extends SceneTree
## Bakes the city the website flies over (docs/web.md, "The flight") out of the game itself:
## WorldView builds the map exactly as a match does, and this photographs it and copies its shape.
##
##   scripts/godot_offscreen.py --path game -s ../scripts/web_bake.gd -- --out=<dir> [--map=district_two]
##       [--replay=<file> --tick=<n>] [--tracks=<from>:<to>,...] [--ppt=48] [--only=near,far,sides,mesh,units]
##
## Without a replay the map stands as at the first tick of a match: both headquarters, the brass,
## the masts. With one, the match is played to the tick first, so the bases are the ones built in it.
##
## What it writes, in <dir>:
##   ground_<c>_<r>.png, city_<c>_<r>.png   the map from the game's camera angle, SHEET px a side with a
##                          GUTTER px border, in two layers: the street alone, and what stands on it.
##                          In plain even light, all lamps out: the page brings sun and sky itself
##   glowground_*, glowcity_*               the same by the city's own lights alone: lamps, signs, windows
##   <layer>_far.png                        each layer whole and small: shown until a sheet has come
##   east.png, west.png, gloweast, glowwest the standing things from both sides, for the walls the game's
##                                          angle does not show
##   city.bin               triangles of what stands: 16-bit positions, one byte for the picture they use
##   units.png              every kind of unit in the tracks, from the game's angle, facing eight ways; five poses
##                          (standing, four steps of the walk) for those that walk; and the neon signs
##   city.json              sizes, the projections, lamps, signs, start points, where each unit's
##                          pictures are, and (--tracks) where the units went and shot in those ticks
##
## The lens is a very long one from far away, so that sheets meet without a step; the ink pass
## cannot read a truly parallel camera.

const EVEN := {"ground": 2.4, "city": 0.75}   # energy of the even light: dark stone needs more than painted roofs
const PITCH := 62.0        # CameraRig.pitch_deg
const SHEET := 1024
const GUTTER := 8
const MARGIN := 10.0       # tiles of skyline kept around the map
const TOP := 17.0          # the tallest thing (the northern skyline)
const LENS := 1.0          # degrees
const SIDE_YAW := 55.0
const SIDE_PITCH := 40.0
const SIDE_SIZE := 2048
const FAR_SIZE := 1024
const UNIT_SHEET := 2048
const UNIT_CELL := 108     # px: 2.25 tiles at 48 px a tile, room for a tank and its ring
const UNIT_LIFT := 0.18    # tiles the middle of a cell lies above the unit's feet, for what flies
const LAYERS := ["ground", "city", "glowground", "glowcity"]
const WALKS := ["worker", "infantry", "antiarmor"]
const TRACK_STEP := 4      # ticks between two samples of a unit's place
const ORIGIN := 20.0       # added before quantising, so nothing is negative

var out := ""
var ppt := 48.0
var quant := 512.0         # position steps per tile: 16 bits have to reach across the whole map
var world: WorldView
var W := 72
var H := 72
var _vp: SubViewport
var _cam: Camera3D
var _standing: Array[GeometryInstance3D] = []
var _lying: Array[GeometryInstance3D] = []
var _signs: Array[MeshInstance3D] = []   # flat boards in front of walls: photographed apart, or the wall behind would carry them too
var _info := {}


var Light: GDScript   # web_light.gd, beside this file (outside the project, so no res:// path)


func _initialize() -> void:
	Light = load((get_script() as Script).resource_path.get_base_dir() + "/web_light.gd")
	_run.call_deferred()


func _args() -> Dictionary:
	var o := {}
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--"):
			var kv := a.substr(2).split("=", true, 1)
			o[kv[0]] = kv[1] if kv.size() > 1 else "true"
	return o


func _run() -> void:
	var o := _args()
	out = str(o.get("out", ""))
	if out == "":
		printerr("web_bake: --out=<dir> is needed")
		quit(2)
		return
	DirAccess.make_dir_recursive_absolute(out)
	ppt = float(o.get("ppt", ppt))
	var parts := str(o.get("only", "near,far,sides,mesh,units")).split(",")
	var match_run := _match(o)
	if match_run.is_empty():
		quit(1)
		return
	_play(match_run, int(o.get("tick", 0)))
	var sim: Object = match_run.sim
	_build(sim)
	for i in 12:
		await process_frame   # the look settles: light map restamped, prewarm freed
	_sort_things()
	_camera()
	if parts.has("near"):
		await _near()
	if parts.has("far"):
		await _far()
	if parts.has("sides"):
		await _sides()
	if parts.has("mesh"):
		_mesh()
	if o.has("tracks") and parts.has("units"):   # the units' sheet holds the kinds the tracks name
		_tracks(_match(o), str(o.tracks))
	if parts.has("units"):
		await _units()
	var last: Variant = JSON.parse_string(FileAccess.get_file_as_string(out + "/city.json")) if FileAccess.file_exists(out + "/city.json") else null
	if last is Dictionary:   # a part of the bake: what it did not do stays
		_info.merge(last)
	_info["even"] = EVEN
	var js := FileAccess.open(out + "/city.json", FileAccess.WRITE)
	js.store_string(JSON.stringify(_info))
	js.close()
	print(JSON.stringify({"web_bake": {"out": out, "map": world.map.get("name", ""), "tick": int(sim.tick), "standing": _standing.size()}}))
	quit()


## A match of this map at its first tick (a replay re-runs bit for bit).
func _match(o: Dictionary) -> Dictionary:
	var cfg := {}
	var actions: Array = []
	if o.has("replay"):
		var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(str(o.replay)))
		if not (d is Dictionary):
			printerr("web_bake: cannot read ", o.replay)
			return {}
		cfg = d.config
		actions = d.get("actions", [])
	else:
		cfg = MatchSetup.quick_config("suits", "hackers", {"type": "scripted", "level": "hard"}, {"type": "scripted", "level": "hard"})
		cfg["ruleset"] = "v2"
		cfg["map"] = str(o.get("map", "district_two"))
	_info["factions"] = []
	for p in cfg.get("players", []):
		_info.factions.append(str(p.get("faction", "")))
	_info["teams"] = range(_info.factions.size()).map(func(i):
		var c := Art.team_color(i)
		return [snappedf(c.r, 0.01), snappedf(c.g, 0.01), snappedf(c.b, 0.01)])
	_info["config_ruleset"] = str(cfg.get("ruleset", "v1"))
	var sim: Object = load("res://runner/factory.gd").make_sim(cfg)
	if world == null:
		world = WorldView.new()
		world.set_meta("map", SimFactory.load_map(cfg, sim))
	return {"sim": sim, "actions": actions, "next": 0}


func _play(m: Dictionary, tick: int) -> void:
	var rutil := load("res://runner/rutil.gd")
	while int(m.sim.tick) < tick and int(m.sim.winner()) == -1:
		while m.next < m.actions.size() and int(m.actions[m.next].get("tick", 0)) <= int(m.sim.tick):
			var a: Dictionary = m.actions[m.next]
			m.sim.submit(int(a.get("player", 0)), rutil.canon_cmd(a.get("cmd", {})), -1)
			m.next += 1
		m.sim.step()


func _build(sim: Object) -> void:
	GameData.set_ruleset(str(_info.config_ruleset))
	root.add_child(world)
	var map: Dictionary = world.get_meta("map")
	world.setup(map, _info.factions, -1, false)
	world.fade_towers = false
	world.set_rain(false)
	W = world.W
	H = world.H
	quant = minf(512.0, floorf(65535.0 / (maxf(W, H) + ORIGIN * 2.0)))
	world.sync(sim.view(-1))
	var env: Environment = world._env.environment
	env.fog_enabled = false          # the haze is distance, and this camera is far away; the page adds its own
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color.BLACK


## Everything drawn is either flat on the street (it belongs to the street's picture) or stands on it.
func _sort_things() -> void:
	var stack: Array = [world]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is EntityVisual and n.kind == "unit":
			n.visible = false   # the page moves its own units
			continue
		if n is CanvasLayer or n == world.vfx:
			continue
		stack.append_array(n.get_children())
		if n is CPUParticles3D or n is GPUParticles3D or n is Label3D:
			n.visible = false
		elif n is GeometryInstance3D and n.is_visible_in_tree():
			var g := n as GeometryInstance3D
			var box := g.global_transform * g.get_aabb()
			if box.position.z > H + 0.5:
				g.visible = false   # the ring of blocks south of the map: the flight would look at their backs
				continue
			var mesh: Mesh = (g as MeshInstance3D).mesh if g is MeshInstance3D else null
			var mid := box.get_center()
			if mesh is BoxMesh and (mid.x < 0.0 or mid.x > W):
				g.visible = false   # slabs of bare light on the skyline, made to be seen from far away
				continue
			if mesh is QuadMesh and box.size.y > 0.2:
				g.visible = false
				_signs.append(g)
				continue
			if box.size.y < 0.08 and box.end.y < 0.15:
				_lying.append(g)
			else:
				_standing.append(g)


func _camera() -> void:
	root.disable_3d = true   # one viewport only: the ink pass knows one camera
	world.process_mode = Node.PROCESS_MODE_DISABLED   # everything stands still for its picture
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	_vp = SubViewport.new()
	_vp.world_3d = root.find_world_3d()
	_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_vp.msaa_3d = Viewport.MSAA_4X
	root.add_child(_vp)
	_cam = Camera3D.new()
	_cam.fov = LENS
	_vp.add_child(_cam)
	_cam.current = true
	if world._ink_fx:
		world._ink_fx.camera = _cam


## Photograph the part of the world that a parallel camera with this yaw and pitch sees around
## `mid` (tiles along the picture's own right and down), `size` px a side at `scale` px a tile.
func _shoot(yaw: float, pitch: float, mid: Vector2, size: int, scale: float) -> Image:
	var b := _basis(yaw, pitch)
	var span := size / scale
	var dist := span * 0.5 / tan(deg_to_rad(LENS * 0.5))
	_vp.size = Vector2i(size, size)
	_cam.near = dist - 130.0
	_cam.far = dist + 130.0
	_cam.global_transform = Transform3D(b, b.x * mid.x - b.y * mid.y + b.z * dist)
	await process_frame
	_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	var img := _vp.get_texture().get_image()
	img.convert(Image.FORMAT_RGB8)
	return img


func _basis(yaw: float, pitch: float) -> Basis:
	return Basis(Vector3.UP, deg_to_rad(yaw)) * Basis(Vector3.RIGHT, deg_to_rad(-pitch))


func _show(standing: bool, lying: bool) -> void:
	for g in _standing:
		if is_instance_valid(g):
			g.visible = standing
	for g in _lying:
		if is_instance_valid(g):
			g.visible = lying


## The picture plane's extent: x to the right, y down, in tiles.
func _extent() -> Rect2:
	var s := sin(deg_to_rad(PITCH))
	var c := cos(deg_to_rad(PITCH))
	var y0 := -MARGIN * s - TOP * c
	return Rect2(-MARGIN, y0, W + MARGIN * 2.0, (H + MARGIN) * s - y0)


## The even light without lamps, or the lamps without any other light.
func _lit(glow: bool, energy: float) -> void:
	var env: Environment = world._env.environment
	env.ambient_light_color = Color.WHITE
	env.ambient_light_energy = 0.0 if glow else energy
	world._moon.light_energy = 0.0
	env.glow_enabled = glow
	if world._ink_fx:
		world._ink_fx.mist = 0.4 if glow and Look.on("mist") else 0.0
	Light.shine(world, 1.0 if glow else 0.0, Vector2.ZERO)
	if not glow:   # the bases' pools of team colour are light too
		var img: Image = world.lightmap.texture.get_image()
		for y in img.get_height():
			for x in img.get_width():
				img.set_pixel(x, y, Color(0, 0, 0, img.get_pixel(x, y).a))
		var dark := ImageTexture.create_from_image(img)
		for m in world._look_mats:
			m.set_shader_parameter("light_tex", dark)
	else:
		for m in world._look_mats:
			m.set_shader_parameter("light_tex", world.lightmap.texture)


func _near() -> void:
	var r := _extent()
	var inner := (SHEET - GUTTER * 2) / ppt
	var cols := ceili(r.size.x / inner)
	var rows := ceili(r.size.y / inner)
	# What is done is written down after every sheet, so a run that was cut short goes on from there.
	var log_path := out + "/near.json"
	var done: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(log_path)) if FileAccess.file_exists(log_path) else {}
	var kept := {}
	for layer in LAYERS:
		var had: Dictionary = done.get(layer, {})
		done[layer] = had
		var lit := false
		var list: Array = []
		for j in rows:
			for i in cols:
				var key := "%d_%d" % [i, j]
				if not had.has(key):
					if not lit:
						lit = true
						_lit(layer.begins_with("glow"), EVEN.ground if layer.ends_with("ground") else EVEN.city)
						_show(layer.ends_with("city"), layer.ends_with("ground"))
					var mid := r.position + Vector2((i + 0.5) * inner, (j + 0.5) * inner)
					var img: Image = await _shoot(0.0, PITCH, mid, SHEET, ppt)
					had[key] = 0 if _empty(img) else 1
					if had[key]:
						img.save_png("%s/%s_%s.png" % [out, layer, key])
					var f := FileAccess.open(log_path, FileAccess.WRITE)
					f.store_string(JSON.stringify(done))
					f.close()
				if int(had[key]) == 1:
					list.append([i, j])
		kept[layer] = list
	_info["near"] = {"cols": cols, "rows": rows, "inner": inner, "gutter": GUTTER, "size": SHEET, "sheets": kept}


func _empty(img: Image) -> bool:
	var s := img.duplicate() as Image
	s.resize(64, 64, Image.INTERPOLATE_BILINEAR)
	for y in 64:
		for x in 64:
			if s.get_pixel(x, y).v > 0.03:
				return false
	return true


func _far() -> void:
	var r := _extent()
	var span := maxf(r.size.x, r.size.y)
	for layer in LAYERS:
		if FileAccess.file_exists("%s/%s_far.png" % [out, layer]):
			continue   # done before this run was cut short; an empty folder starts afresh
		_lit(layer.begins_with("glow"), EVEN.ground if layer.ends_with("ground") else EVEN.city)
		_show(layer.ends_with("city"), layer.ends_with("ground"))
		# drawn large and shrunk, so thin things do not flicker away
		var img: Image = await _shoot(0.0, PITCH, r.position + Vector2(span, span) * 0.5, FAR_SIZE * 4, FAR_SIZE * 4 / span)
		img.resize(FAR_SIZE, FAR_SIZE, Image.INTERPOLATE_LANCZOS)
		img.save_png("%s/%s_far.png" % [out, layer])
	_info["far"] = {"span": span}


func _sides() -> void:
	_show(true, false)
	var mid3 := Vector3(W * 0.5, 0, H * 0.5)
	var scale := SIDE_SIZE / ((W + MARGIN * 2.0) * 1.42)
	var sides := {}
	for side in [["east", SIDE_YAW], ["west", -SIDE_YAW]]:
		var b := _basis(side[1], SIDE_PITCH)
		var mid := Vector2(b.x.dot(mid3), -b.y.dot(mid3))
		for glow in [false, true]:
			if FileAccess.file_exists("%s/%s%s.png" % [out, "glow" if glow else "", side[0]]):
				continue
			_lit(glow, EVEN.city)
			var px := SIDE_SIZE if glow else SIDE_SIZE / 2   # windows are fine drawing, bare walls are not
			var img: Image = await _shoot(side[1], SIDE_PITCH, mid, px * 2, scale * 2.0 * px / SIDE_SIZE)
			img.resize(px, px, Image.INTERPOLATE_LANCZOS)
			img.save_png("%s/%s%s.png" % [out, "glow" if glow else "", side[0]])
		sides[side[0]] = {"right": _v(b.x), "up": _v(b.y), "mid": [mid.x, mid.y], "span": SIDE_SIZE / scale}
	_info["sides"] = sides


func _v(v: Vector3) -> Array:
	return [snappedf(v.x, 0.000001), snappedf(v.y, 0.000001), snappedf(v.z, 0.000001)]


## The triangles of what stands, each with the picture that sees it best (0 the game's angle, 1 from
## the east, 2 from the west). What only a camera looking south could see is left out.
func _mesh() -> void:
	var dirs := [_basis(0, PITCH).z, _basis(SIDE_YAW, SIDE_PITCH).z, _basis(-SIDE_YAW, SIDE_PITCH).z]
	var index := {}
	var pos := PackedByteArray()
	var tris := PackedByteArray()
	var nv := 0
	var nt := 0
	var glows: Array = []
	for g in _standing:
		if not is_instance_valid(g) or not (g is MeshInstance3D) or (g as MeshInstance3D).mesh == null:
			continue
		var mesh := _light(( g as MeshInstance3D).mesh)
		var xf := g.global_transform
		if mesh is SphereMesh:
			var c := xf.origin
			glows.append([snappedf(c.x, 0.01), snappedf(c.y, 0.01), snappedf(c.z, 0.01)])
		var f := mesh.get_faces()
		var flip := xf.basis.determinant() < 0.0
		for t in range(0, f.size(), 3):
			var a := xf * f[t]
			var b := xf * f[t + 1]
			var c := xf * f[t + 2]
			var n := (c - a).cross(b - a)   # Godot's front faces are clockwise
			if flip:
				n = -n
			if n.length_squared() < 1e-9:
				continue
			n = n.normalized()
			var pic := 0
			if n.dot(dirs[0]) < 0.25:
				pic = 1 if n.x > 0.0 else 2
				if n.dot(dirs[pic]) < 0.15:
					continue
			var ids: Array = []
			for p: Vector3 in ([a, c, b] if not flip else [a, b, c]):   # counter-clockwise for WebGL
				var q := Vector3i(roundi((p.x + ORIGIN) * quant), roundi(maxf(p.y, 0.0) * quant), roundi((p.z + ORIGIN) * quant))
				var key := Vector4i(q.x, q.y, q.z, pic)
				if not index.has(key):
					index[key] = nv
					nv += 1
					var at := pos.size()
					pos.resize(at + 8)
					pos.encode_u16(at, clampi(q.x, 0, 65535))
					pos.encode_u16(at + 2, clampi(q.y, 0, 65535))
					pos.encode_u16(at + 4, clampi(q.z, 0, 65535))
					pos.encode_u16(at + 6, pic)
				ids.append(index[key])
			if ids[0] == ids[1] or ids[1] == ids[2] or ids[0] == ids[2]:
				continue
			var at := tris.size()
			tris.resize(at + 12)
			for k in 3:
				tris.encode_u32(at + k * 4, ids[k])
			nt += 1
	var file := FileAccess.open(out + "/city.bin", FileAccess.WRITE)
	file.store_buffer(pos)
	file.store_buffer(tris)
	file.close()
	var r := _extent()
	_info["mesh"] = {"vertices": nv, "triangles": nt, "quant": quant, "origin": ORIGIN}
	_info["map"] = {"name": world.map.get("name", ""), "w": W, "h": H, "starts": world.map.get("starts", []), "masts": world.map.get("masts", [])}
	_info["view"] = {"pitch": PITCH, "x": r.position.x, "y": r.position.y, "w": r.size.x, "h": r.size.y, "margin": MARGIN}
	_info["glows"] = glows
	_info["steam"] = world._vents.map(func(v: Vector3): return [v.x, v.y, v.z])
	print("web_bake: %d vertices, %d triangles" % [nv, nt])


## Round props are built from finely cut cylinders and spheres; from the air a few sides do.
func _light(m: Mesh) -> Mesh:
	if m is CylinderMesh:
		var c := m.duplicate() as CylinderMesh
		c.radial_segments = mini(c.radial_segments, 8)
		c.rings = 0
		return c
	if m is SphereMesh:
		var s := m.duplicate() as SphereMesh
		s.radial_segments = 8
		s.rings = 4
		return s
	return m


## Every unit both sides can field, in a grid far from the city, photographed on black and on white:
## what differs between the two is how much of the street shows through.
func _units() -> void:
	_show(false, false)
	_lit(false, EVEN.city)
	var cell := UNIT_CELL / 48.0
	var cols := UNIT_SHEET / UNIT_CELL
	var s := sin(deg_to_rad(PITCH))
	var made: Array = []
	var where := {}
	var seen := {}   # the kinds that appear in the tracks; without tracks, every kind
	for track in _info.get("tracks", []):
		for u in track.units:
			seen[u.k] = true
	var n := 0
	for owner in _info.factions.size():
		for t in GameData.unit_types():
			if not GameData.faction_has(t, _info.factions[owner]):
				continue
			if not seen.is_empty() and not seen.has("%d:%s" % [owner, t]):
				continue
			var poses := 5 if WALKS.has(t) else 1
			where["%d:%s" % [owner, t]] = {"at": n, "poses": poses}
			for dir in 8:
				for pose in poses:
					var x := 300.0 + (n % cols + 0.5) * cell
					var y := (n / cols + 0.5) * cell
					n += 1
					var v := EntityVisual.new()
					root.add_child(v)
					v.setup({"id": -5000 - n, "kind": "unit", "type": t, "owner": owner, "x": x, "y": (y + UNIT_LIFT) / s,
						"hp": 100, "max_hp": 100, "progress": 1.0, "carrying": 0, "facing": dir * PI / 4.0, "state": "idle"}, _info.factions[owner], 1.0)
					v.interpolate(1.0, 1.0, null)
					if pose > 0 and v._anim and v._clips.has("move"):
						v._anim.play(v._clips.move)
						v._anim.seek(v._anim.current_animation_length * (pose - 1) / 4.0, true)
					if v._anim:
						v._anim.pause()
					v.set_process(false)
					made.append(v)
	var boards: Array = []
	for g in _signs:
		var d := MeshInstance3D.new()
		d.mesh = g.mesh
		d.material_override = g.material_override
		root.add_child(d)
		d.global_transform = Transform3D(g.global_transform.basis, Vector3(300.0 + (n % cols + 0.5) * cell, 0, (n / cols + 0.5) * cell / s))
		made.append(d)
		var o := g.global_transform.origin
		boards.append({"at": n, "x": snappedf(o.x, 0.01), "y": snappedf(o.y, 0.01), "z": snappedf(o.z, 0.01)})
		n += 1
	if n > cols * cols:
		printerr("web_bake: %d unit pictures do not fit the sheet" % n)
	var env: Environment = world._env.environment
	var mid := Vector2(300.0 + UNIT_SHEET / 48.0 * 0.5, UNIT_SHEET / 48.0 * 0.5)
	var black: Image = await _shoot(0.0, PITCH, mid, UNIT_SHEET, 48.0)
	env.background_color = Color.WHITE
	var white: Image = await _shoot(0.0, PITCH, mid, UNIT_SHEET, 48.0)
	env.background_color = Color.BLACK
	for v in made:
		v.queue_free()
	var b := black.get_data()
	var w := white.get_data()
	var rgba := PackedByteArray()
	var px := UNIT_SHEET * UNIT_SHEET
	rgba.resize(px * 4)
	var full := maxi(1, w[0] - b[0])   # the sheet's corner is empty: what white came out as
	for i in px:
		var a := clampi(255 - (w[i * 3] - b[i * 3]) * 255 / full, 0, 255)
		if a < 6:
			continue
		rgba[i * 4] = mini(255, b[i * 3] * 255 / a)
		rgba[i * 4 + 1] = mini(255, b[i * 3 + 1] * 255 / a)
		rgba[i * 4 + 2] = mini(255, b[i * 3 + 2] * 255 / a)
		rgba[i * 4 + 3] = a
	for board in boards:   # the light a sign gives is the colour of its tubes
		var sum := Vector3.ZERO
		for y in range((board.at / cols) * UNIT_CELL, (board.at / cols + 1) * UNIT_CELL, 2):
			for x in range((board.at % cols) * UNIT_CELL, (board.at % cols + 1) * UNIT_CELL, 2):
				var i := (y * UNIT_SHEET + x) * 3
				var c := Vector3(b[i], b[i + 1], b[i + 2]) / 255.0
				sum += c * c.length_squared() * c.length_squared()
		sum /= maxf(0.001, maxf(sum.x, maxf(sum.y, sum.z)))
		board["tint"] = [snappedf(sum.x, 0.01), snappedf(sum.y, 0.01), snappedf(sum.z, 0.01)]
	_info["signs"] = boards
	Image.create_from_data(UNIT_SHEET, UNIT_SHEET, false, Image.FORMAT_RGBA8, rgba).save_png(out + "/units.png")
	_info["units"] = {"size": UNIT_SHEET, "cell": UNIT_CELL, "tiles": cell, "lift": UNIT_LIFT, "kinds": where, "used": n}


## Where every unit was, each TRACK_STEP ticks, and every shot, in the stretches asked for.
func _tracks(m: Dictionary, spans: String) -> void:
	var list: Array = []
	for span in spans.split(","):
		var from := int(span.get_slice(":", 0))
		var to := int(span.get_slice(":", 1))
		_play(m, from)
		var units := {}
		var shots: Array = []
		var seen := int(m.sim.tick)
		var k := 0
		while int(m.sim.tick) <= to and int(m.sim.winner()) == -1:
			var at := {}
			for e in m.sim.view(-1).entities:
				at[int(e.id)] = Vector2(e.x, e.y)
				if str(e.kind) != "unit":
					continue
				if not units.has(int(e.id)):
					units[int(e.id)] = {"k": "%d:%s" % [int(e.owner), str(e.type)], "s": k, "p": []}
				var u: Dictionary = units[int(e.id)]
				u.p.append_array([roundi(e.x * 16.0), roundi(e.y * 16.0), posmod(roundi(float(e.facing) / (PI / 4.0)), 8)])
			for ev in m.sim.events_since(seen):
				if str(ev.get("type", "")) == "shot" and at.has(int(ev.get("from", -1))):
					var a: Vector2 = at[int(ev.from)]
					shots.append([int(ev.get("tick", 0)) - from, int(ev.get("owner", 0)), snappedf(a.x, 0.1), snappedf(a.y, 0.1), snappedf(float(ev.tx), 0.1), snappedf(float(ev.ty), 0.1)])
			seen = int(m.sim.tick)
			k += 1
			_play(m, int(m.sim.tick) + TRACK_STEP)
		list.append({"from": from, "step": TRACK_STEP, "samples": k, "units": units.values(), "shots": shots})
	_info["tracks"] = list
