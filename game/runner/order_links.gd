extends RefCounted
## The only attribution pass. Both the after-match viewer and the headless training
## record feed it the same trace decisions and verified replay rows, in replay order.
## Id links follow a named entity. "while" means the unit's most recent command.
const U := preload("res://runner/rutil.gd")

var _standing := {}   # unit -> last command
var _made := {}       # site or trained unit -> commands that made/resumed it
var _builds := {}     # (tick, seat, worker, building type) -> commands in submission order
var _queues := {}
var _tech := {}
var _mast := {}
var _last_masts := []

static func _key(tick: int, seat: int, cmd: Dictionary) -> String:
	return "%d/%d/%s" % [tick, seat, JSON.stringify(U.normalize(cmd), "", true)]

static func _fact(o: Dictionary, tick: int, what: String, link: String, fields: Dictionary) -> void:
	var f := {"tick": tick, "what": what, "link": link}
	f.merge(fields)
	o.facts.append(f)

static func _build_key(t: int, p: int, u: int, kind: String) -> String:
	return "%d/%d/%d/%s" % [t, p, u, kind]

func _accept(o: Dictionary) -> void:
	var t: int = o.tick
	var c: Dictionary = o.cmd
	var units: Array = []
	match c.tool:
		"move", "attack", "attack_move", "stop", "gather":
			units = c.get("units", [])
		"build", "use_ability":
			if c.has("unit"):
				units = [c.unit]
	for u in units:
		if u in o.get("skipped", []):
			continue
		if _standing.has(u) and _standing[u].id != o.id:
			_fact(_standing[u], t, "replaced", "id", {"unit": u, "by_order": o.id})
		_standing[u] = o
	match c.tool:
		"build":
			_builds.get_or_add(_build_key(t, o.seat, c.unit, c.building), []).append(o)
		"train":
			var q: Array = _queues.get_or_add(c.building, [])
			for i in int(c.get("count", 1)):
				q.append(o)
		"cancel":
			var q: Array = _queues.get(c.building, [])
			var index := int(c.get("index", 0))
			if index >= 0 and index < q.size():
				_fact(q.pop_at(index), t, "cancelled", "id", {"by_order": o.id})
		"research":
			_tech[[o.seat, c.tech]] = o

func _event(w: Dictionary) -> void:
	var t: int = w.tick
	var a: Variant = w.get("from")
	var b: Variant = w.get("to")
	var entity := {"entity": b, "entity_type": w.get("unit_type", "")}
	match w.event:
		"build_start":
			var q: Array = _builds.get(_build_key(t, w.owner, a, w.unit_type), [])
			if not q.is_empty():
				var o: Dictionary = q.pop_front()
				_fact(o, t, "resumed" if w.get("resume", false) else "site_placed", "id", entity)
				_made.get_or_add(b, []).append(o)
		"build_done", "build_failed":
			for o in _made.get(b, []):
				_fact(o, t, "finished" if w.event == "build_done" else "failed", "id", entity)
		"train_done", "train_failed":
			var q: Array = _queues.get(a, [])
			var i := q.find_custom(func(o): return o.cmd.unit == w.unit_type)
			if i >= 0:
				var o: Dictionary = q.pop_at(i)
				_fact(o, t, "trained" if w.event == "train_done" else "failed", "id", entity)
				if w.event == "train_done":
					_made.get_or_add(b, []).append(o)
			if w.event == "train_done":
				for o in _made.get(a, []):
					_fact(o, t, "trained_here", "id", entity.merged({"at": a}))
		"research_done":
			if _tech.has([w.owner, w.tech]):
				_fact(_tech[[w.owner, w.tech]], t, "researched", "id", {"tech": w.tech})
		"deposit":
			var deposit := {"unit": a, "at": b, "brass": w.damage}
			if _standing.has(a):
				_fact(_standing[a], t, "earned", "while", deposit)
			for o in _made.get(b, []):
				_fact(o, t, "banked_here", "id", deposit)
		"mast_capture":
			for o in _mast.get(b, []):
				_fact(o, t, "mast_lost", "id", {"mast": b, "to_seat": w.owner})
			var takers := {}
			for u in w.get("by_units", []):
				if _standing.has(u):
					takers[_standing[u].id] = _standing[u]
			_mast[b] = takers.values()
			for o in _mast[b]:
				var units: Array = w.by_units.filter(func(u): return _standing.has(u) and _standing[u].id == o.id)
				_fact(o, t, "mast_taken", "while", {"mast": b, "units": units})
		"death", "scuttled":
			var hits: Array = w.get("by_units", [])
			var loss := entity.merged({"by_units": hits, "by_seat": w.get("by")})
			for o in _made.get(b, []):
				_fact(o, t, "fell", "id", loss)
			if _standing.has(b):
				_fact(_standing[b], t, "fell", "while", loss)
				_standing.erase(b)
			for u in hits:
				var hit := entity.merged({"unit": u, "of_seat": w.owner, "shared_by": hits.size()})
				if _standing.has(u):
					_fact(_standing[u], t, "hit_on_death", "while", hit)
				for o in _made.get(u, []):
					_fact(o, t, "hit_on_death", "id", hit)
		"ability", "jam", "sweep":
			if _standing.has(a):
				_fact(_standing[a], t, w.event, "while", {"unit": a, "target": b})

## A fresh instance per match. Mutate only the new order rows. A bad join is
## unusable even when all commands absent on one side were rejected.
func link(commands: Array, world: Array) -> String:
	var waiting := {}
	var remaining := 0
	for o in commands:
		if o.cmd.tool in ["note", "wait"] or o.get("error", "") in ["not_applied", "dropped_over_limit", "pending"]:
			continue
		waiting.get_or_add(_key(o.tick, o.seat, o.cmd), []).append(o)
		remaining += 1
	for w in world:
		match w.type:
			"action":
				var q: Array = waiting.get(_key(w.tick, w.seat, w.cmd), [])
				if q.is_empty():
					return "unmatched replay command %d" % w.n
				var o: Dictionary = q.pop_front()
				remaining -= 1
				if o.ok != w.ok or o.get("error") != w.get("error") or (w.has("skipped") and o.get("skipped") != w.skipped):
					return "inconsistent result for %s" % o.id
				o["n"] = w.n
				if o.ok:
					_accept(o)
			"event":
				_event(w)
			"order":
				if w.to == "idle" and _standing.has(w.unit):
					_fact(_standing[w.unit], w.tick, "unit_idle", "while", {"unit": w.unit})
			"shots":
				for pair in w.pairs:
					if _standing.has(pair[0]):
						_fact(_standing[pair[0]], w.tick, "damage", "while", {"unit": pair[0], "target": pair[1], "hits": pair[2], "damage": pair[3]})
			"state":
				_last_masts = w.get("masts", [])
	if remaining > 0:
		return "%d trace commands missing from replay" % remaining
	for m in _last_masts:
		for o in _mast.get(m.id, []):
			if m.seat == o.seat:
				_fact(o, world.back().tick, "mast_held", "id", {"mast": m.id})
	return ""
