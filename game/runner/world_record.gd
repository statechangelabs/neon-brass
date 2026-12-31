extends SceneTree
## Plays a finished match's replay again and writes down what really happened on the map (docs/training-record.md):
##
##   godot --headless --path game -s res://runner/world_record.gd -- --replay=<replay.json> --out=<world.jsonl>
##         [--at=<file with one JSON list of ticks>] [--every=100]
##
## The match itself pays nothing for this and cannot change through it: it is over, and this only reads the sim.
## It works for every match whose replay still comes to its recorded hash; the last line says whether this one did.
##
## THE LINES HOLD WHAT NO PLAYER SAW. They are for working out rewards and for looking at a match afterwards, never
## for a prompt: every line says "scope": "world".
##
## Lines, in order of time:
##   world_start  the format's version and where the replay came from
##   action       one submitted command: n (its place in the replay), whether the sim took it
##   order        a unit's standing order changed: from, to
##   event        the sim's own event; a mast_capture also has by_units, the fighters that stood at the mast; a death also has by (the seat) and by_units (whose shots they were), when known
##   shots        impacts this tick [from, aimed_at, hits, damage]. Damage includes splash.
##   state        every --every ticks and at the ticks of --at: every side's totals, the masts, and every entity with who
##                sees it (seen_by)
##   world_end    final hash, and ok: the same as in the recording

const U := preload("res://runner/rutil.gd")
const Pass := preload("res://runner/record_pass.gd")

func _initialize() -> void:
	var opts := {}
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		opts[kv[0]] = kv[1] if kv.size() > 1 else ""
	var rep: Variant = U.read_json(str(opts.get("replay", "")))
	var file := FileAccess.open(str(opts.get("out", "")), FileAccess.WRITE)
	if not (rep is Dictionary) or file == null:
		print(JSON.stringify({"ok": false, "error": "cannot read %s or write %s" % [opts.get("replay", ""), opts.get("out", "")]}))
		quit(1)
		return
	var at := {}
	if opts.has("at"):
		for t in U.read_json(str(opts["at"])):
			at[int(t)] = true
	var reader := Pass.new()
	reader.file = file
	var res := reader.play(rep, at, maxi(1, int(opts.get("every", "100"))))
	file.close()
	print(JSON.stringify(res, "", false))
	quit(0 if res["ok"] else 3)
