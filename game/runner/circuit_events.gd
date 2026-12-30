extends RefCounted
## A match as The Circuit tells it (docs/circuit.md): one JSON line per thought, action and fact of the map, written
## while the match runs, each with the seats that could know of it at that moment. The audience knows everything.
##
## MatchRunner opens one when the match config has "circuit": {"events": <path>, "names": [one per seat], "hold": bool,
## "coach_seat": the seat somebody coaches at the screen, or -1}.
## "hold" says a person plays or coaches: the lines are kept back until the match is over, because they could read the
## file, and the screen leaves out the rivals' thoughts (ui/game_screen.gd). This only reads the sim, so a match plays
## exactly the same with it and without it. circuit_verify.gd tells the map's part again from a replay, through the same
## world(). Allies share what they see of the map (docs/seats.md), so both are in "sees"; orders and thoughts stay with
## the seat that has them.

const U := preload("res://runner/rutil.gd")
const Airships := preload("res://sim/airships.gd")
const Breakers := preload("res://sim/breakers.gd")

## What a commentator would mention. Shots, hits, single brass trips and wear are left to the replay.
const HAPPENINGS := {
	"build_start": "%s began building a %s.", "build_done": "%s finished a %s.", "build_failed": "%s's %s failed as it was finished.",
	"train_done": "%s trained a %s.", "train_failed": "%s's %s failed as it was finished.", "death": "%s lost a %s.",
	"research_done": "%s finished researching %s.", "ability": "%s used %s.", "sweep": "%s swept the map with sensors.",
	"jam": "%s jammed a building.", "mast_capture": "%s took a Neon Mast.", "mast_victory": "%s held the masts long enough to win.",
	"ignite": "%s's %s caught fire.", "crash": "%s's %s crashed.",
	"grab": "%s's Magpie grabbed a worker's load.",
	"hq_destroyed": "%s's headquarters fell.", "seat_out": "%s is out of the match.",
}
## Announced to every player whatever their fog shows.
const PUBLIC := ["mast_capture", "mast_victory", "hq_destroyed", "seat_out"]
const BIG := {"build_done": 1, "research_done": 1, "mast_capture": 1, "mast_victory": 3, "ignite": 1, "crash": 2, "hq_destroyed": 3, "seat_out": 3}

var names: Array = ["Player 1", "Player 2", "Player 3", "Player 4"]
var _f: FileAccess
var _hold := false
var _held: Array = []
var _n := 0
var _seen_tick := 0
var _factions: Array = []
var _labels := {}


## "" or why it cannot be written.
func open(cfg: Dictionary, config: Dictionary) -> String:
	names = cfg.get("names", names)
	_hold = bool(cfg.get("hold", false))
	_factions = config.get("players", []).map(func(p): return str(p.get("faction", "")))
	var dir := "res://data/" if U.ruleset_of(config) == "v1" else "res://data/v2/"
	for f in ["units.json", "buildings.json", "tech.json"]:
		var d: Variant = U.read_json(dir + f)
		if d is Dictionary:
			_labels.merge(d)
	_labels[Airships.TYPE] = Airships.unit()
	_labels[Breakers.CRAWLER] = Breakers.crawler()
	var path := str(cfg.get("events", ""))
	if path == "":
		return ""
	_f = FileAccess.open(path, FileAccess.WRITE)
	return "" if _f != null else "cannot write %s" % path


## A player sees its own thought and no other: a model reads its last ones back as notes.
func thought(p: int, tick: int, text: String, ms: int) -> void:
	if text.strip_edges() != "":
		_write({"t": _secs(tick), "type": "thought", "seat": p, "sees": [p], "text": text, "ms": ms})


## data.note is the coach's own words and nothing else: the league leaves them out when it shows a match to others.
func coached(p: int, tick: int, text: String) -> void:
	if text != "":
		_write({"t": _secs(tick), "type": "fact", "seat": null, "sees": [p], "do": "coach", "text": "%s's coach says: %s" % [names[p], text],
			"data": {"note": text}})


## A turn that brought no usable answer: the game lets the player's units carry on.
func missed(p: int, tick: int, why: String) -> void:
	_write({"t": _secs(tick), "type": "action", "seat": p, "sees": [p], "do": "wait", "by": "game", "because": why,
		"text": "%s gave no usable answer, so the last orders stand." % names[p]})


## An order to the game. In fog of war it is private: what the rival can see of it comes as a happening.
func action(p: int, tick: int, cmd: Dictionary, result: Dictionary) -> void:
	var ok := bool(result.get("ok", false))
	var text := "%s orders: %s" % [names[p], _describe(p, cmd)]
	_write({"t": _secs(tick), "type": "action", "seat": p, "sees": [p], "do": str(cmd.get("tool", "")),
		"text": text + ("." if ok else " (refused: %s)." % str(result.get("error", ""))), "data": {"command": cmd, "ok": ok}})


## Call after every step.
func step(sim: Variant) -> void:
	for e in world(sim):
		_write(e)


## What happened on the map since the last call, as events without their numbers.
func world(sim: Variant) -> Array:
	var evs: Array = sim.events_since(_seen_tick)
	_seen_tick = int(sim.tick)
	var out: Array = []
	for e in evs:
		var what := str(e.type)
		if not HAPPENINGS.has(what) and what != "facade_ready":
			continue
		var seen: Array = range(_factions.size()).filter(func(p): return _sees(sim, p, e))
		if e.has("_found_by"):
			# Both text and structured data are scoped to seats with the same knowledge.
			var groups := {}
			for p in seen:
				var shown: Dictionary = sim.event_for(p, e)
				if not shown.is_empty():
					groups.get_or_add(shown.unit_type, [shown, []])[1].append(p)
			for group in groups.values():
				out.append(_fact(group[0], group[1]))
		else:
			out.append(_fact(e, seen))
	return out


func _fact(e: Dictionary, seen: Array) -> Dictionary:
	var what := str(e.type)
	var owner := int(e.get("owner", -1))
	var line: String = HAPPENINGS[what]
	var who := str(names[owner]) if owner >= 0 and owner < _factions.size() else "Nobody"
	var thing := _label(str(e.get("tech", e.get("unit_type", ""))), owner)
	var ev := {"t": _secs(int(e.tick)), "type": "fact", "seat": null, "sees": "all" if seen.size() == _factions.size() else seen, "do": what,
		"text": line % ([who, thing] if line.count("%s") == 2 else [who]), "data": e.duplicate()}
	var big := 2 if what == "death" and str(e.get("kind", "")) == "building" else int(BIG.get(what, 0))
	if big > 0:
		ev["big"] = big
	return ev


func close(winners: Array, tick: int, reason: String) -> void:
	if _f == null:
		return
	var text := "%s won." % " and ".join(PackedStringArray(winners.map(func(p): return str(names[p])))) if not winners.is_empty() else "Nobody won."
	_write({"t": _secs(tick), "type": "fact", "seat": null, "sees": "all", "do": "over", "text": text, "data": {"reason": reason}, "big": 3})
	for line in _held:
		_f.store_line(line)
	_f.close()
	_f = null


func _write(ev: Dictionary) -> void:
	if _f == null:
		return
	var line := {"n": _n}
	line.merge(ev)
	_n += 1
	if _hold:
		_held.append(JSON.stringify(line, "", false))
	else:
		_f.store_line(JSON.stringify(line, "", false))
		_f.flush()   # people watch the file grow


func _sees(sim: Variant, p: int, e: Dictionary) -> bool:
	if str(e.type) in PUBLIC or (int(e.get("owner", -1)) >= 0 and not sim.is_foe(p, int(e.owner))):
		return true   # allies see all of each other's
	# Something still standing is asked for by id: stealth can hide it on ground the player does see.
	var id := int(e.get("to" if str(e.type) in ["train_done", "build_start", "build_done", "facade_ready"] else "from", -1))
	if str(e.type) != "death" and id >= 0 and sim.ents.has(id) and sim.ents[id].alive:
		return sim.is_visible_to(p, id)
	var visible: PackedByteArray = sim.players[p].visible
	var i := int(e.y) * int(sim.W) + int(e.x)
	return i >= 0 and i < visible.size() and visible[i] != 0


func _describe(p: int, cmd: Dictionary) -> String:
	var units: Array = cmd.get("units", []) if cmd.get("units") is Array else []
	var who := "%d unit%s" % [units.size(), "" if units.size() == 1 else "s"]
	var at := "(%d, %d)" % [int(cmd.x), int(cmd.y)] if cmd.has("x") and cmd.has("y") else "the map"
	match str(cmd.get("tool", "")):
		"move": return "%s move to %s" % [who, at]
		"attack_move": return "%s advance on %s, fighting" % [who, at]
		"attack": return "%s attack target %s" % [who, str(cmd.get("target", "?"))]
		"stop": return "%s stop" % who
		"gather": return "%s gather brass" % who
		"build": return "build a %s at %s" % [_label(str(cmd.get("building", "")), p), at]
		"train": return "train %d %s" % [int(cmd.get("count", 1)), _label(str(cmd.get("unit", "")), p)]
		"research": return "research %s" % _label(str(cmd.get("tech", "")), p)
		"set_rally": return "rally at %s" % at
	return str(cmd.get("tool", "nothing")).replace("_", " ")


## The name players see: "Tinker" for a Hackers worker.
func _label(id: String, p: int) -> String:
	var d: Variant = _labels.get(id)
	if d is Dictionary:
		var own: Variant = d.get(_factions[p] if p >= 0 and p < _factions.size() else "", {})
		var n := str((own if own is Dictionary else {}).get("name", d.get("name", "")))
		if n != "":
			return n
	return id.replace("_", " ")


static func _secs(tick: int) -> float:
	return snappedf(tick * U.TICK_MS / 1000.0, 0.01)
