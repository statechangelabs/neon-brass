extends RefCounted
## A reader of the training record. Ranking is presentation policy, not a reward.
## A moment has two ticks: when the seat decided and when the camera should look.
const HZ := 20
const FIGHT := 12 * HZ
const RADIUS := 10.0
const Lead := preload("res://runner/army_lead.gd")
const KINDS := ["mast", "lost", "income", "fight", "hit", "production", "site"]
var _army := Lead.new()
var lead_note := ""
var _events := {}
var _losses := []
var _cost := {}
var _pool := {}
var _loss_orders := {}
var _notes := {}
var _end := 0

static func clock(t: int) -> String:
	return "%d:%02d" % [t / 1200, t / 20 % 60]

static func _place(e: Dictionary) -> Vector2:
	return Vector2(e.x, e.y)

static func _unit(kind: String) -> String:
	return kind.replace("_", " ").replace("antiarmor", "anti-armor")

static func _order(c: Dictionary) -> String:
	match c.tool:
		"build": return "build " + _unit(c.building)
		"train": return "train " + _unit(c.unit)
		"attack_move": return "attack-move"
		"use_ability": return str(c.get("ability", "ability"))
	return _unit(c.tool)

func _offer(kind: String, e: Dictionary, o: Dictionary, text: String, value: int, subject: String) -> void:
	if e.is_empty() or not e.has("x") or not e.has("y"):
		return
	var m := {"kind": kind, "tick": int(e.tick), "x": e.x, "y": e.y, "seat": o.seat,
		"order": o.id, "issued": int(o.decided_tick), "command": _order(o.cmd),
		"text": text, "value": value, "subject": subject}
	m.merge(_notes.get(o.decision, {}))
	_pool.get_or_add(kind, []).append(m)

func _read(o: Dictionary) -> void:
	var site := -1
	var completed := false
	var total := 0
	var paid := false
	var taken := {}
	var trains := 0
	var first := {}
	var who := "P%d" % (o.seat + 1)
	for f in o.facts:
		var id := int(f.get("entity", -1))
		var ev: Dictionary = _events.get(id, {})
		match f.what:
			"site_placed":
				site = id
			"finished":
				completed = true
				if site == id and f.entity_type in ["barracks", "factory", "lab"]:
					_offer("site", ev.get("build_done", {}), o, "%s completed %s %d." % [who, _unit(f.entity_type), id], 1, "site%d" % id)
			"trained_here":
				if site >= 0:
					trains += 1
					if first.is_empty():
						first = ev.get("train_done", {})
			"banked_here":
				if site == f.at and not paid:
					total += f.brass
					var cost := int(_cost.get(site, 0))
					if cost > 0 and total >= cost:
						paid = true
						var here: Dictionary = _events[site].build_done.duplicate()
						here.tick = f.tick
						_offer("income", here, o, "%s banked %d brass at depot %d, covering its %d cost." % [who, total, site, cost], cost, "site%d" % site)
			"mast_taken":
				taken[f.mast] = _events.get(f.mast, {}).get("mast_capture", {})
			"mast_held":
				var capture: Dictionary = taken.get(f.mast, {})
				if capture.get("owner", -1) == o.seat:
					var change: bool = capture.get("prev_owner", -1) >= 0
					var line := "%s took mast %d%s and held it through %s." % [who, f.mast,
						" from P%d" % (capture.prev_owner + 1) if change else "", clock(_end)]
					_offer("mast", capture, o, line, (1 if change else 0), "mast%d" % f.mast)
			"fell":
				if not ev.has("death"):
					continue
				if site == id and (not completed or (f.entity_type == "depot" and not paid)):
					var line := "%s lost %s %d %s." % [who, _unit(f.entity_type), id, "before it was finished" if not completed else "before it covered its cost"]
					_offer("lost", ev.death, o, line, 2 if not completed else 1, "site%d" % site)
				if f.link == "while" or not _loss_orders.has(id):
					_loss_orders[id] = o
			"hit_on_death":
				if not ev.has("death"):
					continue
				var death: Dictionary = ev.death
				var target := "P%d’s %s" % [death.owner + 1, "HQ" if f.entity_type == "hq" else _unit(f.entity_type)]
				var subject := "target%d" % id
				var line := "%s’s unit %d hit %s on the tick it fell." % [who, f.unit, target]
				if f.entity_type == "hq" and _end - int(f.tick) <= 1:
					_offer("hq", death, o, line, 2 if f.link == "while" else 1, subject)
				elif f.link == "id" and o.cmd.tool == "train" and f.entity_type != "worker":
					_offer("hit", death, o, line, int(f.tick) - int(o.tick), subject)
	if trains > 0 and not first.is_empty():
		_offer("production", first, o, "%s’s %s %d produced the first of %d units." % [who, _unit(o.cmd.building), site, trains], trains, "site%d" % site)

func _fights() -> void:
	# Anchor the count on a particular casualty. The linked order concerns that
	# fighter only, never all the other losses within the window.
	for i in _losses.size():
		var death: Dictionary = _losses[i]
		if not _loss_orders.has(death.to):
			continue
		var o: Dictionary = _loss_orders[death.to]
		var count := 0
		for j in range(i, -1, -1):
			var d: Dictionary = _losses[j]
			if death.tick - d.tick > FIGHT:
				break
			if d.owner == death.owner and _place(d).distance_squared_to(_place(death)) <= RADIUS * RADIUS:
				count += 1
		if count >= 3:
			var line := "P%d lost %d fighters here in 12s, including %s %d." % [death.owner + 1, count, _unit(death.unit_type), death.to]
			_offer("fight", death, o, line, count, "fight%d" % death.tick)

static func _before(a: Dictionary, b: Dictionary) -> bool:
	if a.kind == "production" and a.has("reply") != b.has("reply"):
		return a.has("reply")
	if a.value != b.value:
		return a.value > b.value
	if a.tick != b.tick:
		return a.tick < b.tick
	return a.order < b.order

func choose(world: Array, orders: Array, notes: Dictionary = {}) -> Array:
	if world.is_empty() or world.back().type != "world_end" or not world.back().get("ok", false):
		return []
	_end = world.back().tick
	_notes = notes
	for w in world:
		if w.type == "state":
			if w.tick % 100 == 0 or w.tick == _end:
				var sides: Array = w.get("teams", [])
				if sides.is_empty() and w.get("seats") is Array:
					sides = range(w.seats.size())
				if not sides.is_empty():
					_army.add(w, sides)
			for e in w.entities:
				if e.type == "depot":
					_cost[e.id] = e.cost
		elif w.type == "event" and w.has("to"):
			if w.event in ["death", "mast_capture", "train_done", "build_done"]:
				_events.get_or_add(w.to, {})[w.event] = w
			if w.event == "death" and w.get("kind") == "unit" and w.unit_type != "worker":
				_losses.append(w)
	for o in orders:
		if o.ok:
			_read(o)
	_fights()
	var swing := _army.find(_losses, _loss_orders)
	lead_note = _army.lead_note
	if not swing.is_empty():
		var anchor: Dictionary = swing.anchor
		var line := "Army value swung %d brass toward %s between %s and %s." % [swing.change, _army.side(swing.b), clock(swing.from), clock(swing.to)]
		_offer("swing", anchor, _loss_orders[anchor.to], line, swing.held, "fight%d" % anchor.tick)
		_pool.swing[0]["detail"] = "%s lost %d fighters across the map. At least %d of the swing held through %s. The order shown is for %s %d." % [
			_army.side(swing.a), swing.lost.size(), swing.held, clock(swing.until), _unit(anchor.unit_type), anchor.to]
	_finish(world.back(), orders)
	if not _pool.has("finish") and not _pool.has("hq"):
		return []
	for list in _pool.values():
		list.sort_custom(_before)
	var picks := []
	var used := {}
	var subjects := {}
	var gap := mini(20 * HZ, _end / 12)
	for round_kinds in [["hq", "finish", "swing", "fight", "mast", "lost", "income"], ["mast", "lost", "income"], KINDS, KINDS]:
		var fill: bool = round_kinds == KINDS
		for kind in round_kinds:
			if picks.size() == 5 or (fill and picks.size() >= 3):
				break
			for m in _pool.get(kind, []):
				if used.has(m.order) or subjects.has(m.subject):
					continue
				var spacing := 3 * HZ if fill else (10 * HZ if kind in ["mast", "fight"] else gap)
				if picks.any(func(p): return absi(m.tick - p.tick) < spacing):
					continue
				picks.append(m)
				used[m.order] = true
				subjects[m.subject] = true
				break
	picks.sort_custom(func(a, b): return a.tick < b.tick)
	return picks if picks.size() >= 3 else []

## A time limit or surrender has no killing blow. A last movement provides a
## camera and a reference to an order, not an explanation of the outcome.
func _finish(end: Dictionary, orders: Array) -> void:
	if _pool.has("hq"):
		return
	var winners: Array = end.get("winners", [])
	var names := " + ".join(PackedStringArray(winners.map(func(p): return "P%d" % (p + 1))))
	var reason := str(end.get("win_reason", ""))
	var line := "Recording ended at %s." % clock(_end)
	if reason != "":
		var outcome := "Draw" if names.is_empty() else names + " won"
		var how := str({"tick_cap": "time limit", "mast": "mast control", "elimination": "elimination",
			"surrender": "surrender", "hq": "HQ destroyed"}.get(reason, reason.replace("_", " ")))
		line = "%s at %s · %s." % [outcome, clock(_end), how]
	var latest := {}
	for o in orders:
		if o.ok and o.has("n") and o.cmd.tool in ["move", "attack_move", "build"] and o.cmd.has("x") and o.cmd.has("y"):
			if latest.is_empty() or o.n > latest.n:
				latest = o
	if not latest.is_empty():
		_offer("finish", {"tick": _end, "x": latest.cmd.x, "y": latest.cmd.y}, latest, line, 0, "finish")
		_pool.finish[0]["detail"] = "Camera on the last move or build location. The order and the result are separate facts."
