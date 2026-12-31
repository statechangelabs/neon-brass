extends RefCounted
## The steps of a guided scenario (docs/first-shift.md): goal {"type": "steps"} with the spec's "steps", played one after
## the other. A step asks for a state of the match, never for a click, so what is already done passes at once. Every
## step has a longest time ("end"), so a shift that nobody touches still reaches its last word.
##
## One step: {"id", "need": [conditions, all must hold], "do": [effects when it begins],
##            "late": {"ticks": T, "do": [effects]}, "end": ticks after which it passes anyway, "min": shortest time}.
## Its words (title, say, ...) belong to the screen (ui/shift_panel.gd); the simulation does not read them.
##
## Everything here is integer sim state, changed inside Sim.step() only and mixed into state_hash, so a shift replays
## like any match. Only scenarios with that goal make one of these.

const MT := 1000
const NEEDS := ["gathered", "salvaged", "have", "built", "in_zone", "gone", "wait", "lit", "burning", "wreck", "crashed"]
const EFFECTS := ["wave", "leave", "dig", "raise", "hire", "strain", "burst", "cut"]
const MIN_TICKS := 40
const MARCH_EVERY := 40          # how often raiders who stand about are sent on
const NEAR := 3 * MT             # a raider this close to where it was sent has arrived
const LEAVE_TICKS := 700         # raiders on their way home are gone after this long, wherever they are
const HELP_EVERY := 100

var steps: Array = []
var at := 0                      # the step that runs; steps.size() when all are done
var since := 0                   # tick at which it began
var begun := false
var is_late := false
var waves := {}                  # name -> {"ids": [...], "x", "y" (mt), "home": tick they turned back or -1}
var helped := 0                  # emergency workers and interventions from the street
var last_help := -1              # lets the screen acknowledge help even when it completed a step
var burst := ""                  # type of the building whose boiler blew
var passed_late := 0             # steps that ran out their time
var crashes: Array = []          # [tick, owner, type, x, y], recorded only when a shift asks about a real crash
var salvaged := {}               # wreck type -> brass actually deposited after workers cut it up
var wreck_sources := {}          # wreck id -> source type, retained until its gather events are read
var worker_scrap := {}           # worker id -> wreck type of the load it is carrying


func _init(p_steps: Array = []) -> void:
	steps = p_steps


## Problems of a spec's steps ([] = valid).
static func validate(list: Variant, zones: Dictionary, units: Dictionary, buildings: Dictionary, sides: Array, width: int, height: int) -> Array:
	if not (list is Array) or list.is_empty():
		return ["goal steps needs \"steps\", a list"]
	var e: Array = []
	var ids := {}
	var sent := {}
	if sides.size() != 2 or not (sides[0] is Dictionary and sides[1] is Dictionary):
		return ["steps need both sides"]
	var ours := str(sides[0].get("faction", "hackers"))
	var theirs := str(sides[1].get("faction", "suits"))
	for s in list:
		if not (s is Dictionary) or str(s.get("id", "")) == "" or ids.has(str(s.get("id", ""))):
			e.append("every step needs an id of its own: %s" % str(s).left(60))
			continue
		var id := str(s.id)
		ids[id] = true
		if not (s.get("late", {}) is Dictionary and s.get("do", []) is Array and s.get("need") is Array) or s.need.is_empty():
			e.append("step %s: give a list of needs, optional effects and a late object" % id)
			continue
		var late: Dictionary = s.get("late", {})
		if not late.get("do", []) is Array or int(late.get("ticks", 0)) < 0:
			e.append("step %s: invalid late effects or time" % id)
			continue
		if int(s.get("end", 0)) <= int(late.get("ticks", 0)):
			e.append("step %s: end must be later than late.ticks, so that nobody gets stuck" % id)
		var during: Variant = s.get("during", [])
		if not during is Array or not during.all(func(f): return f is Dictionary and int(f.get("tick", 0)) > 0 and int(f.tick) < int(s.end)):
			e.append("step %s: timed effects must fall inside the step" % id)
			continue
		for f in (s.get("do", []) as Array) + during + (late.get("do", []) as Array):
			if not f is Dictionary:
				e.append("step %s: effect must be an object" % id)
				continue
			var t := str(f.get("type", ""))
			if not t in EFFECTS:
				e.append("step %s: effect must be one of %s" % [id, ", ".join(EFFECTS)])
			if (t == "cut" or (t == "raise" and f.has("zone"))) and not zones.has(str(f.get("zone", ""))):
				e.append("step %s: a local effect needs a zone" % id)
			if t == "cut" and ours != "lamplighters":
				e.append("step %s: only a Lamplighter line can be cut" % id)
			if t in ["strain", "raise", "burst"] and not buildings.get(f.get("building", ""), {}).has(ours):
				e.append("step %s: unknown building" % id)
			if t == "strain" and not int(f.get("pct", 0)) in range(1, 101):
				e.append("step %s: strain needs pct in 1..100" % id)
			if t == "raise" and (not f.get("at") is Array or f.at.is_empty() or not f.at.all(func(p): return p is Array and p.size() == 2)):
				e.append("step %s: raise needs sites [x, y]" % id)
			if t == "hire" and (not units.get(f.get("unit", ""), {}).has(ours) or int(f.get("n", 0)) <= 0):
				e.append("step %s: hire needs a unit and count" % id)
			var wave := str(f.get("wave", ""))
			if t == "wave":
				if wave == "" or sent.has(wave):
					e.append("step %s: wave needs a unique name" % id)
				sent[wave] = true
				if not zones.has(str(f.get("to", ""))):
					e.append("step %s: a wave needs \"to\", one of the zones" % id)
				if not (f.get("units") is Array) or f.units.is_empty():
					e.append("step %s: a wave needs units" % id)
				else:
					for u in f.units:
						if not u is Dictionary or not units.get(u.get("type", ""), {}).has(theirs) or not u.has("x") or not u.has("y") \
								or float(u.x) < 0 or float(u.y) < 0 or float(u.x) >= width or float(u.y) >= height:
							e.append("step %s: invalid wave unit or position" % id)
			if t == "leave" and (not zones.has(str(f.get("to", ""))) or not sent.has(wave)):
				e.append("step %s: leave needs a wave and a zone" % id)
		for n in s.get("need", []):
			if not n is Dictionary:
				e.append("step %s: need must be an object" % id)
				continue
			var t := str(n.get("type", ""))
			if t == "have" and not units.get(n.get("unit", ""), {}).has(ours):
				e.append("step %s: unknown unit" % id)
			if t == "built" and not buildings.get(n.get("building", ""), {}).has(ours):
				e.append("step %s: unknown building" % id)
			if (t in ["gathered", "salvaged", "have"] and int(n.get("n", 0)) <= 0) or (t == "wait" and int(n.get("ticks", 0)) <= 0):
				e.append("step %s: need must be positive" % id)
			if not t in NEEDS:
				e.append("step %s: need must be one of %s" % [id, ", ".join(NEEDS)])
			if t in ["in_zone", "lit"] and not zones.has(str(n.get("zone", ""))):
				e.append("step %s: %s needs a zone" % [id, t])
			if t == "in_zone" and n.has("unit") and not units.get(n.unit, {}).has(ours):
				e.append("step %s: in_zone names an unknown unit" % id)
			if t == "in_zone" and n.has("building") and not buildings.get(n.building, {}).has(ours):
				e.append("step %s: in_zone names an unknown building" % id)
			if t == "lit" and ours != "lamplighters":
				e.append("step %s: light needs Lamplighters" % id)
			if t == "gone" and not sent.has(str(n.get("wave", ""))):
				e.append("step %s: nobody has sent the wave %s" % [id, str(n.get("wave", ""))])
			if t == "burning" and not units.get(n.get("unit", ""), {}).has(ours):
				e.append("step %s: burning names an unknown unit" % id)
			if t == "salvaged" and str(n.get("of", "")) == "":
				e.append("step %s: salvaged needs the kind of wreck" % id)
			if t in ["wreck", "crashed"]:
				var where: Variant = n.get("zone", n.get("zones", []))
				var names: Array = [where] if where is String else (where if where is Array else [])
				if names.is_empty() or not names.all(func(z): return zones.has(str(z))):
					e.append("step %s: %s needs one or more known zones" % [id, t])
				if t == "crashed" and not units.get(n.get("unit", ""), {}).has(ours):
					e.append("step %s: crashed names an unknown unit" % id)
				if t == "wreck" and str(n.get("of", "")) == "":
					e.append("step %s: wreck needs the kind of thing it came from" % id)
			if t in ["wreck", "crashed", "burning"] and int(n.get("n", 1)) <= 0:
				e.append("step %s: count needs n > 0" % id)
	return e


## End of tick t. True when the last step is done.
func update(sim: Object, run: Object, t: int) -> bool:
	if at >= steps.size():
		return true
	if not begun:
		_begin(sim, run, t)
	for e in sim._order:
		if e.alive and e.type == "wreck":
			wreck_sources[int(e.id)] = str(e.of)
	for ev: Dictionary in sim.events_since(t):
		if str(ev.get("type", "")) == "crash":
			crashes.append([t, int(ev.get("owner", -1)), str(ev.get("unit_type", "")),
				int(roundf(float(ev.get("x", 0.0)) * MT)), int(roundf(float(ev.get("y", 0.0)) * MT))])
		elif str(ev.get("type", "")) == "gather":
			var from_wreck := str(wreck_sources.get(int(ev.get("to", -1)), ""))
			if from_wreck != "":
				worker_scrap[int(ev.get("from", -1))] = from_wreck
		elif str(ev.get("type", "")) == "deposit":
			var worker := int(ev.get("from", -1))
			if worker_scrap.has(worker):
				var source := str(worker_scrap[worker])
				salvaged[source] = int(salvaged.get(source, 0)) + int(ev.get("damage", 0))
				worker_scrap.erase(worker)
	_march(sim, t)
	if t % HELP_EVERY == 0:
		_help(sim)
	var s: Dictionary = steps[at]
	var age := t - since
	for f in s.get("during", []):
		if int(f.tick) == age:
			_do(sim, run, f, t)
	var late: Dictionary = s.get("late", {})
	if not is_late and not late.is_empty() and age >= int(late.get("ticks", 0)) \
			and (not late.get("idle_only", false) or _own(sim, "worker").any(func(w): return w.order == sim.O_IDLE)):
		is_late = true
		last_help = at
		if late.get("assist", false):
			helped += 1
		for f in late.get("do", []):
			_do(sim, run, f, t)
	var out := age >= int(s.get("end", 0))
	if out or (age >= int(s.get("min", MIN_TICKS)) and _met(sim, run, s, t)):
		if out:
			passed_late += 1
		sim._event("shift_step", sim.W * MT / 2, sim.H * MT / 2, {"owner": 0, "step": str(s.id), "in_time": not out})
		at += 1
		if at < steps.size():
			_begin(sim, run, t)   # the screen sees the new orders, clock and trouble together
	return at >= steps.size()


func _begin(sim: Object, run: Object, t: int) -> void:
	begun = true
	is_late = false
	since = t
	for f in steps[at].get("do", []):
		_do(sim, run, f, t)


func _met(sim: Object, run: Object, s: Dictionary, t: int) -> bool:
	for n in s.get("need", []):
		var c := count(sim, run, n, t)
		if c[0] < c[1]:
			return false
	return true


## [what there is, what is needed] of one condition.
func count(sim: Object, run: Object, n: Dictionary, t: int) -> Array:
	match str(n.type):
		"gathered":
			return [int(sim.players[0].resources_gathered), int(n.n)]
		"salvaged":
			return [int(salvaged.get(str(n.of), 0)), int(n.n)]
		"have":
			return [_own(sim, str(n.unit)).size(), int(n.n)]
		"built":
			return [_own(sim, str(n.building)).filter(func(e): return e.done).size(), int(n.get("n", 1))]
		"in_zone":
			var z: Array = run.zones[str(n.zone)]
			var type := str(n.get("unit", n.get("building", "")))
			if type == "":
				return [run._units_in(sim, z, 0, true), int(n.get("n", 1))]
			var found := 0
			for e in sim._order:
				if e.alive and e.owner == 0 and e.type == type and not e.walking and _near(e, z):
					found += 1
			return [found, int(n.get("n", 1))]
		"lit":
			# The same light discs that give the army its damage and healing bonus.
			var z: Array = run.zones[str(n.zone)]
			for l in sim._lights:
				var dx := int(z[0]) - int(l[0])
				var dy := int(z[1]) - int(l[1])
				if int(l[3]) == sim.team_of(0) and dx * dx + dy * dy <= int(l[2]):
					return [1, 1]
			return [0, 1]
		"gone":
			var w: Dictionary = waves.get(str(n.wave), {})
			return [int(w.get("size", 0)) - left(sim, str(n.wave)), int(w.get("size", 1))]
		"burning":
			return [_own(sim, str(n.unit)).count(func(e): return e.alight_at >= 0), int(n.get("n", 1))]
		"wreck":
			var names: Array = _zone_names(n)
			var seen := 0
			for e in sim._order:
				if e.alive and e.type == "wreck" and e.of == str(n.of) and names.any(func(name): return _near(e, run.zones[str(name)])):
					seen += 1
			return [seen, int(n.get("n", 1))]
		"crashed":
			var names: Array = _zone_names(n)
			var seen := crashes.count(func(c):
				return str(c[2]) == str(n.unit) and names.any(func(name): return _near_xy(int(c[3]), int(c[4]), run.zones[str(name)])))
			return [seen, int(n.get("n", 1))]
		"wait":
			return [t - since, int(n.ticks)]
	return [0, 1]


func _own(sim: Object, type: String) -> Array:
	return sim._order.filter(func(e): return e.alive and e.owner == 0 and e.type == type)


## Raiders of a wave still on the map.
func left(sim: Object, wave: String) -> int:
	var n := 0
	for id in waves.get(wave, {}).get("ids", []):
		if sim.ents.has(id) and sim.ents[id].alive:
			n += 1
	return n


# ---------------------------------------------------------------- effects

func _do(sim: Object, run: Object, f: Dictionary, t: int) -> void:
	match str(f.type):
		"wave":
			var z: Array = run.zones[str(f.to)]
			var ids: Array = []
			for u in f.units:
				var e: Object = sim._spawn_unit(1, str(u.type), run._mt(u.x), run._mt(u.y))
				if u.has("hp"):
					e.hp = clampi(int(u.hp), 1, e.max_hp)
				ids.append(e.id)
			waves[str(f.wave)] = {"ids": ids, "size": ids.size(), "x": z[0], "y": z[1], "home": -1}
		"leave":
			var w: Dictionary = waves.get(str(f.get("wave", "")), {})
			if not w.is_empty() and int(w.home) < 0:
				var z: Array = run.zones[str(f.to)]
				w.x = z[0]
				w.y = z[1]
				w.home = t
				var ids := _alive(sim, w)
				if not ids.is_empty():
					for id in ids:
						sim.ents[id].target = -1
					sim._group_move(ids, z[0], z[1], sim.O_MOVE)
		"dig":
			for u in _own(sim, "worker"):
				if u.order == sim.O_IDLE:
					var nd: Object = sim._nearest_node(u, u.x, u.y)
					if nd != null:
						sim._start_gather(u, nd.id)
		"raise":
			_raise(sim, str(f.building), f.get("at", []), run.zones.get(str(f.get("zone", "")), []))
		"cut":
			var zone: Array = run.zones[str(f.zone)]
			for lamp in _own(sim, "lamp"):
				if _near(lamp, zone):
					sim._damage(lamp, lamp.hp + lamp.armor, -1, -1)
		"hire":
			var hq := _own(sim, "hq")
			var short := int(f.n) - _own(sim, str(f.unit)).size()
			for k in maxi(0, short) if not hq.is_empty() else 0:
				var p: Vector2i = sim._spawn_point(hq[0], sim.W * MT / 2, sim.H * MT / 2, k)
				sim._spawn_unit(0, str(f.unit), p.x, p.y)
		"strain":
			for b in _own(sim, str(f.building)):
				if b.done:
					var was: int = b.hp
					b.hp = maxi(1, mini(b.hp, b.max_hp * int(f.pct) / 100))
					sim._event("wear", b.x, b.y, {"to": b.id, "owner": 0, "unit_type": b.type, "damage": was - b.hp})
					break
		"burst":
			_burst(sim, str(f.building))


func _near(e: Object, zone: Array) -> bool:
	var dx := int(e.x) - int(zone[0])
	var dy := int(e.y) - int(zone[1])
	return dx * dx + dy * dy <= int(zone[2]) * int(zone[2])


func _near_xy(x: int, y: int, zone: Array) -> bool:
	var dx := x - int(zone[0])
	var dy := y - int(zone[1])
	return dx * dx + dy * dy <= int(zone[2]) * int(zone[2])


func _zone_names(n: Dictionary) -> Array:
	var where: Variant = n.get("zone", n.get("zones", []))
	return [where] if where is String else (where if where is Array else [])


## The crew puts a building up by itself: it finishes the site there is, or builds on the first free of the places.
func _raise(sim: Object, type: String, places: Array, zone: Array) -> void:
	var have := _own(sim, type)
	if not zone.is_empty():
		have = have.filter(func(b): return _near(b, zone))
	if have.any(func(b): return b.done):
		return
	var pl: Object = sim.players[0]
	var b: Object = null
	if not have.is_empty():
		b = have[0]
		b.hp = b.max_hp
		b.bprog = b.btotal
		b.done = true
	else:
		for p in places:
			if sim.placement_error(0, type, int(p[0]), int(p[1])) == "":
				b = sim._spawn_building(0, type, int(p[0]), int(p[1]), true)
				var price: int = mini(pl.brass, b.cost)
				pl.brass -= price
				pl.brass_spent += price
				break
	if b != null:
		pl.buildings_built += 1
		sim._event("build_done", b.x, b.y, {"to": b.id, "from": -1, "unit_type": type, "owner": 0})


## The oldest shop fails. In an Overpressure match this is a real burst, with splash and a stalled queue.
## In the original shift the shop is lost and its queue refunded. No shop left? A pipe gives under the Den.
func _burst(sim: Object, type: String) -> void:
	for b in _own(sim, type):
		if not b.done:
			continue
		burst = type
		if sim.get("pressure") == true:
			sim._burst(b, sim.tick)
			return
		for i in b.queue.size():
			var c: int = sim._queued_cost(b, i)
			sim.players[0].brass += c
			sim.players[0].brass_spent -= c
		b.queue.clear()
		sim._damage(b, b.hp + b.armor, -1, -1)
		return
	for b in _own(sim, "hq"):
		b.hp = maxi(1, b.hp - b.max_hp / 3)
		sim._event("wear", b.x, b.y, {"to": b.id, "owner": 0, "unit_type": "hq", "damage": b.max_hp / 3})
		burst = "hq"
		return


func _alive(sim: Object, w: Dictionary) -> Array:
	return (w.ids as Array).filter(func(id): return sim.ents.has(id) and sim.ents[id].alive)


## Raiders who stand about go on to where they were sent; who has reached home leaves the map.
func _march(sim: Object, t: int) -> void:
	for name in waves:
		var w: Dictionary = waves[name]
		var idle: Array = []
		for id in _alive(sim, w):
			var u: Object = sim.ents[id]
			var dx: int = u.x - int(w.x)
			var dy: int = u.y - int(w.y)
			var there: bool = dx * dx + dy * dy <= NEAR * NEAR
			if int(w.home) >= 0 and (there or t - int(w.home) >= LEAVE_TICKS):
				# Leaving is neither a kill nor a failed building site. Neither stats nor tile blocks change.
				u.alive = false
				sim.ents.erase(id)
				sim._order.erase(u)
			elif not there and u.order == sim.O_IDLE and u.target == -1:
				idle.append(id)
		if t % MARCH_EVERY == 0 and not idle.is_empty():
			sim._group_move(idle, int(w.x), int(w.y), sim.O_MOVE if int(w.home) >= 0 else sim.O_AMOVE)


## Without a worker and without the brass for one nothing would ever go on: two walk in.
func _help(sim: Object) -> void:
	var hq := _own(sim, "hq")
	if hq.is_empty() or not _own(sim, "worker").is_empty() or hq[0].queue.has("worker") \
			or int(sim.players[0].brass) >= int(sim._stats_for(0, "worker").cost):
		return
	for k in 2:
		var p: Vector2i = sim._spawn_point(hq[0], 0, sim.H * MT / 2, k)
		var u: Object = sim._spawn_unit(0, "worker", p.x, p.y)
		var nd: Object = sim._nearest_node(u, u.x, u.y)
		if nd != null:
			sim._start_gather(u, nd.id)
	helped += 1


# ---------------------------------------------------------------- what others read

## For Sim.state_hash().
func hash_values() -> Array:
	var out := [at, since, 1 if begun else 0, 1 if is_late else 0, helped, last_help, passed_late, burst.hash()]
	if not crashes.is_empty():
		out.append(crashes.size())
		for crash in crashes:
			out.append_array(crash)
	if not wreck_sources.is_empty():
		out.append(wreck_sources.size())
		for id in wreck_sources:
			out.append_array([int(id), str(wreck_sources[id]).hash()])
	if not worker_scrap.is_empty():
		out.append(worker_scrap.size())
		for id in worker_scrap:
			out.append_array([int(id), str(worker_scrap[id]).hash()])
	if not salvaged.is_empty():
		out.append(salvaged.size())
		for source in salvaged:
			out.append_array([str(source).hash(), int(salvaged[source])])
	for name in waves:
		var w: Dictionary = waves[name]
		out.append_array([int(w.size), int(w.home), int(w.x), int(w.y)])
		out.append_array(w.ids)
	return out


## observe().scenario.step and the result's "shift".
func block(sim: Object, run: Object, t: int) -> Dictionary:
	var d := {"index": at, "count": steps.size(), "id": "", "ticks": t - since, "late": is_late, "helped": helped, "last_help": last_help, "burst": burst, "ran_out": passed_late}
	var w := {}
	for name in waves:
		w[name] = {"left": left(sim, name), "size": int(waves[name].size), "home": int(waves[name].home) >= 0}
	d["waves"] = w
	if run.spec.has("quay"):
		d["quay_lit"] = count(sim, run, {"type": "lit", "zone": run.spec.quay}, t)[0] == 1
	if at < steps.size():
		var s: Dictionary = steps[at]
		d["id"] = str(s.id)
		for n in s.get("need", []):
			var c := count(sim, run, n, t)
			d["have"] = clampi(int(c[0]), 0, int(c[1]))
			d["need"] = int(c[1])
			if int(c[0]) < int(c[1]):
				break
	return d
