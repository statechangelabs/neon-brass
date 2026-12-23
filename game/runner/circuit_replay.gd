extends SceneTree
## Re-runs a replay, checks its hash, and writes what happened on the map (docs/circuit.md):
##
##   godot --headless --path game -s res://runner/circuit_replay.gd -- --replay=<x.replay.json> --out=<world.jsonl>
##
## One line per event: {"tick", "type", "owner", "seen_by": [seats], "x", "y", ...the sim's own fields}. seen_by is the
## fog of war at that tick, asked of the sim itself, so it says exactly which players could see it. Prints ReplayIO.verify's
## result as one JSON line; exit codes as --verify-replay (0 ok, 1 error, 3 hash mismatch).

const ReplayIOScript := preload("res://runner/replay_io.gd")
const Cli := preload("res://runner/cli.gd")

## The events a commentator would mention. Shots, hits, single brass trips and wear are left to the replay.
const TYPES := ["build_start", "build_done", "build_failed", "train_done", "train_failed", "research_done", "death",
	"ability", "sweep", "jam", "mast_capture", "mast_victory", "hq_destroyed"]
## Announced to both players whatever their fog shows.
const PUBLIC := ["mast_capture", "mast_victory", "hq_destroyed"]

var _seen_tick := 0
var _out: FileAccess
var _written := 0


func _initialize() -> void:
	var opts := Cli.parse(OS.get_cmdline_user_args())
	var path := str(opts.get("out", ""))
	if path != "":
		_out = FileAccess.open(path, FileAccess.WRITE)
		if _out == null:
			print(JSON.stringify({"ok": false, "error": "cannot write %s" % path}))
			quit(1)
			return
	var res := ReplayIOScript.verify(str(opts.get("replay", "")), _on_step)
	if _out != null:
		_out.close()
	res["world_events"] = _written
	print(JSON.stringify(res, "", false))
	quit(0 if res.get("ok", false) else (1 if res.has("error") else 3))


func _on_step(sim: Variant) -> void:
	var evs: Array = sim.events_since(_seen_tick)
	_seen_tick = int(sim.tick)
	var fog: Array = []   # both players' visible tiles, read only on a tick that has something to report
	for e in evs:
		if not str(e.type) in TYPES or _out == null:
			continue
		if fog.is_empty():
			fog = [sim.view(0).visible, sim.view(1).visible]
		var line: Dictionary = e.duplicate()
		line["seen_by"] = [0, 1].filter(func(p): return _sees(sim, fog[p], p, e))
		_out.store_line(JSON.stringify(line, "", false))
		_written += 1


func _sees(sim: Variant, visible: PackedByteArray, p: int, e: Dictionary) -> bool:
	if str(e.type) in PUBLIC or int(e.get("owner", -1)) == p:
		return true
	# A unit still standing may be hidden by stealth on a tile the player does see.
	var id := int(e.get("to" if str(e.type) in ["train_done", "build_start", "build_done"] else "from", -1))
	if str(e.type) != "death" and id >= 0 and sim.ents.has(id) and sim.ents[id].alive:
		return sim.is_visible_to(p, id)
	var w := int(sim.W)
	var i := int(e.y) * w + int(e.x)
	return i >= 0 and i < visible.size() and visible[i] != 0
