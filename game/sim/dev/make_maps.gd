extends SceneTree
## Makes maps from seeds and writes them, with their numbers, one JSON object to a line or one file to a map:
##   godot --headless --path game -s res://sim/dev/make_maps.gd -- --seeds=1..12 --seats=2 --size=medium --character=canals \
##         [--teams] [--loose] [--out=/abs/maps.jsonl] [--dir=/abs/folder] [--show] [--pictures=/abs/sheet.png] [--cols=3] [--z=5]
## --size and --character take lists ("small,medium"): seed after seed takes the next. --loose skips the fairness. --strip=homes|city|all
## takes that part of the finished map away (an experiment, sim/mapgen.gd _strip).

const MapGen := preload("res://sim/mapgen.gd")
const Picture := preload("res://ui/map_picture.gd")


func _init() -> void:
	var o := {}
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		o[kv[0]] = kv[1] if kv.size() > 1 else "true"
	var sd := str(o.get("seeds", "1")).split("..")
	var sizes := str(o.get("size", "medium")).split(",")
	var chars := str(o.get("character", "")).split(",", false)       # none given: every kind that has even places
	var f: FileAccess = FileAccess.open(str(o.out), FileAccess.WRITE) if o.has("out") else null
	var n := 0
	var pics := []
	var opts := {"loose": o.has("loose")}
	if o.has("strip"):
		opts["strip"] = str(o.strip)
	for s in range(int(sd[0]), int(sd[-1]) + 1):
		var t0 := Time.get_ticks_usec()
		var kinds: Array = Array(chars) if chars.size() > 0 else MapGen.kinds(int(o.get("seats", 2)), o.has("teams"), sizes[n % sizes.size()])
		var r: Dictionary = MapGen.make({"seed": s, "seats": int(o.get("seats", 2)), "teams": o.has("teams"), "size": sizes[n % sizes.size()], "character": kinds[n % kinds.size()]}, opts)
		var ms := (Time.get_ticks_usec() - t0) / 1000
		n += 1
		if r.has("error"):
			print("seed %d: %s %s" % [s, r.error, JSON.stringify(r.get("report", {}))])
			continue
		print("%s %dx%d %d ms, attempts %d %s" % [r.map.name, r.map.width, r.map.height, ms, r.report.attempts, JSON.stringify(r.report.thrown_away)])
		if f != null:
			f.store_line(JSON.stringify(r))
		if o.has("dir"):
			var g := FileAccess.open(str(o.dir).path_join(r.map.name + ".json"), FileAccess.WRITE)
			g.store_string(JSON.stringify(r.map))
		if o.has("pictures"):
			pics.append(Picture.image(r.map, int(o.get("z", 5)), true))
		if o.has("show"):
			show(r.map)
			for p in r.report.numbers:
				print(JSON.stringify(p))
	if not pics.is_empty():
		Picture.sheet(pics, int(o.get("cols", 3))).save_png(str(o.pictures))
	quit()


func show(m: Dictionary) -> void:
	var rows := []
	for r in m.tiles:
		rows.append(str(r).split(""))
	for i in m.starts.size():
		for y in 4:
			for x in 4:
				rows[m.starts[i].y - 2 + y][m.starts[i].x - 2 + x] = str(i)
	for r in m.resources:
		rows[r.y][r.x] = "$"
	for s in m.sites:
		if s.kind != "home":
			for y in 3:
				for x in 3:
					rows[s.y + y][s.x + x] = s.kind[0]
	for a in m.masts:
		rows[a.y][a.x] = "M"
	for r in rows:
		print("".join(PackedStringArray(r)))
