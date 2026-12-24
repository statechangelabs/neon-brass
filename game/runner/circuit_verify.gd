extends SceneTree
## Plays a Circuit match's replay again and tells what happened on the map from it (docs/circuit.md):
##
##   godot --headless --path game -s res://runner/circuit_verify.gd -- --replay=<replay.json> --out=<world.jsonl>
##
## The lines are the match's own facts of the map, without their numbers, so harness/circuit.py can compare them
## with what was written while it was played. Prints ReplayIO.verify's result; exit codes as --verify-replay.

const U := preload("res://runner/rutil.gd")
const ReplayIOScript := preload("res://runner/replay_io.gd")
const EventsScript := preload("res://runner/circuit_events.gd")
const Cli := preload("res://runner/cli.gd")


func _initialize() -> void:
	var opts := Cli.parse(OS.get_cmdline_user_args())
	var path := str(opts.get("replay", ""))
	var rep: Variant = U.read_json(path)
	var out := FileAccess.open(str(opts.get("out", "")), FileAccess.WRITE)
	if not (rep is Dictionary) or out == null:
		print(JSON.stringify({"ok": false, "error": "cannot read %s or write %s" % [path, str(opts.get("out", ""))]}))
		quit(1)
		return
	var config: Dictionary = rep.get("config", {})
	var events := EventsScript.new()
	events.open({"names": config.get("circuit", {}).get("names", events.names)}, config)
	var res := ReplayIOScript.verify(path, func(sim):
		for e in events.world(sim):
			out.store_line(JSON.stringify(e, "", false)))
	out.close()
	print(JSON.stringify(res, "", false))
	quit(0 if res.get("ok", false) else (1 if res.has("error") else 3))
