extends "res://ui/dev/match_film.gd"
## What does drawing a recorded match cost the scripts? Three frames a tick, the same ticks each time, so that two versions of the
## code can be compared even on a busy computer: the middle of all ticks and frames counts, not the sum.
##   scripts/godot_offscreen.py --fixed-fps 60 --path game -s res://ui/dev/match_cost.gd -- --look=foundry --replay=/abs/x.replay.json \
##       --from=5600 --seconds=12 --runup=3 --out=/abs/folder
var parts := {}
var began := 0

func _initialize() -> void:
	at = [1e9]
	super()

func _process(d: float) -> bool:
	if world == null:
		return true
	Perf.enabled = t >= 0.0
	var a := Time.get_ticks_usec()
	var done: bool = super(d)
	if t > 0.0:
		_note("tick and camera, all of it", (Time.get_ticks_usec() - a) / 1000.0)
		var p := Perf.take()
		for k: String in p:
			_note(k, int(p[k]) / 1000.0)
	if began == 0:
		began = Time.get_ticks_msec()
	if t < seconds and not done and Time.get_ticks_msec() - began < 70000:      # by the clock it ends with what it has
		return false
	var names := parts.keys()
	for k in names:
		(parts[k] as Array).sort()
	var units := world.visuals.values().filter(func(v): return v.kind == "unit").size()
	print("match cost: %d units, %d things, %d draw calls, tick %d" % [units, world.visuals.size(), RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME), sim.tick])
	names.sort_custom(func(x, y): return _sum(x) > _sum(y))
	for k in names.slice(0, 10):
		var l: Array = parts[k]
		print("match cost %s: middle %.2f ms, a tenth below %.2f, %d times, %.1f ms a second" % [k, l[l.size() / 2], l[l.size() / 10], l.size(), _sum(k) / maxf(t, 0.1)])
	return true

func _note(k: String, ms: float) -> void:
	if not parts.has(k):
		parts[k] = []
	parts[k].append(ms)

func _sum(k: String) -> float:
	return (parts[k] as Array).reduce(func(x, y): return x + y, 0.0)
