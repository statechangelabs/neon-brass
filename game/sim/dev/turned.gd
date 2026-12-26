extends SceneTree
## Does it matter how a map lies? The same made map turned and mirrored in all eight ways, played by the same bots: what each
## start has gathered must come out the same every time (docs/generated-maps.md).
##   godot --headless --path game -s res://sim/dev/turned.gd -- [--map=new-small-oldtown-5] [--minutes=5] [--ways=0,1,2,4] [--preset=boom] [--every=60] [--say]
## A way: 1 swaps x and y, then 2 mirrors left and right, then 4 top and bottom.

const Sim := preload("res://sim/sim.gd")
const MapGen := preload("res://sim/mapgen.gd")
const Factory := preload("res://runner/factory.gd")
const U := preload("res://runner/rutil.gd")


func _initialize() -> void:
	_main.call_deferred()


static func turn(m: Dictionary, way: int) -> Dictionary:
	var o := m.duplicate(true)
	var w := int(m.width)
	var h := int(m.height)
	if way & 1:
		o.width = h
		o.height = w
	var nw: int = o.width
	var nh: int = o.height
	var at := func(x: int, y: int, n: int) -> Array:
		var a := [y, x] if way & 1 else [x, y]
		return [nw - n - a[0] if way & 2 else a[0], nh - n - a[1] if way & 4 else a[1]]
	var rows := []
	for y in nh:
		var row := ""
		for x in nw:
			var p: Array = [nw - 1 - x if way & 2 else x, nh - 1 - y if way & 4 else y]
			row += String(m.tiles[p[0] if way & 1 else p[1]])[p[1] if way & 1 else p[0]]
		rows.append(row)
	o.tiles = rows
	for k in [["starts", 0], ["resources", 1], ["masts", 1], ["sites", 3]]:
		for i in m[k[0]].size():
			var p: Array = at.call(int(m[k[0]][i].x), int(m[k[0]][i].y), k[1])
			o[k[0]][i].x = p[0]
			o[k[0]][i].y = p[1]
	for i in m.frames.size():
		var f: Array = m.frames[i]
		var g := [int(f[0]), int(f[1]), int(f[2])]
		if way & 1:
			g = [1 - g[0], g[2], g[1]]
		if way & 2:
			g[1] = 1 - g[1]
		if way & 4:
			g[2] = 1 - g[2]
		o.frames[i] = g
	o.name = "%s-turned%d" % [m.name, way]
	return o


func _main() -> void:
	var o := {}
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		o[kv[0]] = kv[1] if kv.size() > 1 else "true"
	var made := MapGen.grant(str(o.get("map", "new-small-oldtown-5")), 5, 2, false)
	if made.has("error"):
		print(made.error)
		quit(1)
		return
	for way in str(o.get("ways", "0,2,4,6,1")).split(","):
		var m := turn(made.map, int(way))
		var c := {"type": "scripted", "level": "hard", "tune": {"every": int(o.get("every", "60"))}}
		if o.has("preset"):
			c["preset"] = o.preset
		var pl := [{"faction": "hackers", "controller": c}, {"faction": "hackers", "controller": c}]
		var sim = Sim.new({"ruleset": "v2", "map": m, "seed": 1, "players": pl, "rules": {"damage_jitter_pct": 0}})
		var ctl := [Factory.make_controller(c, 0, {}).controller, Factory.make_controller(c, 1, {}).controller]
		var ready := [0, 0]
		var said := [[], []]
		var got := [[], []]
		while sim.tick < int(float(o.get("minutes", "5")) * 1200) and sim.winner() == -1:
			var todo := []
			for i in 2:
				if ready[i] <= sim.tick:
					var r: Dictionary = await ctl[i].decide(sim.observe(i), {"tick": sim.tick, "player": i})
					todo.append([i, r.get("commands", [])])
			for d in todo:
				var wait := 0
				for raw in d[1]:
					var cmd: Dictionary = U.canon_cmd(raw)
					if str(cmd.get("tool", "")) == "wait":
						wait = clampi(int(cmd.get("ticks", 1)), 1, 200)
					elif str(cmd.get("tool", "")) != "note":
						sim.submit(d[0], cmd, -1)
						if str(cmd.tool) == "build":
							var tl: Array = _back(m, int(way), int(cmd.x), int(cmd.y), int(sim.bdata[cmd.building].w))
							said[d[0]].append("%d %s %d,%d" % [sim.tick, cmd.building, tl[0], tl[1]])
				ready[d[0]] = maxi(sim.tick + 1 + wait, sim.tick + 10)
			sim.step()
			if sim.tick % 1200 == 0:
				for i in 2:
					got[i].append(sim.players[i].resources_gathered)
		print("way %s: start 0 %s   start 1 %s" % [way, got[0], got[1]])
		if o.has("say"):
			for i in 2:
				print("   builds of start %d, as they lie on the map as it was made: %s" % [i, "; ".join(PackedStringArray(said[i]))])
	quit()


## Where a building of n x n stands on the map before it was turned.
static func _back(m: Dictionary, way: int, x: int, y: int, n: int) -> Array:
	if way & 2:
		x = int(m.width) - n - x
	if way & 4:
		y = int(m.height) - n - y
	return [y, x] if way & 1 else [x, y]
