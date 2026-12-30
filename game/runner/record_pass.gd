extends RefCounted
## One read-only reconstruction for the offline record and the result screen.
## Without a file keep only event rows and depot costs in memory, not views or prompts.
const U := preload("res://runner/rutil.gd")
const Factory := preload("res://runner/factory.gd")
const VERSION := 1
## Left out as events: shots and hits are added up in "shots", and a trip begins with every load of brass.
const SKIP := ["shot", "hit", "gather", "alert"]
const ORDERS := ["idle", "move", "attack", "attack_move", "gather", "build", "ability"]

var file: FileAccess
var rows := []
var cancelled: Callable
var _costs := {}


func _line(tick: int, type: String, d: Dictionary) -> void:
	var l := {"scope": "world", "type": type, "tick": tick}
	l.merge(d)
	if file != null:
		file.store_line(JSON.stringify(l, "", false))
	else:
		rows.append(l)


func play(rep: Dictionary, at: Dictionary, every: int) -> Dictionary:
	var t0 := Time.get_ticks_msec()
	var config: Dictionary = rep["config"]
	var sim: Variant = Factory.make_sim(config)
	var acts: Array = rep.get("actions", [])
	var ticks := int(rep.get("ticks", 0))
	var cps: Dictionary = rep.get("checkpoints", {})
	_line(0, "world_start", {"world_v": VERSION, "match_id": config.get("match_id", ""), "ticks": ticks,
		"map": U.sim_map_name(sim), "seed": int(config.get("seed", 0)), "every": every})
	_state(sim)
	var orders := {}
	var diverged := -1
	var i := 0
	while sim.tick < ticks:
		var now: int = sim.tick
		if now % 32 == 0 and cancelled.is_valid() and cancelled.call():
			return {"ok": false}
		while i < acts.size() and int(acts[i]["tick"]) <= now:
			var a: Dictionary = acts[i]
			var r: Dictionary = sim.submit(int(a["player"]), U.canon_cmd(a["cmd"]), -1)
			var l := {"n": i, "seat": int(a["player"]), "cmd": a["cmd"], "ok": bool(r.get("ok", false))}
			if not l["ok"]:
				l["error"] = str(r.get("error", ""))
			if r.has("skipped"):
				l["skipped"] = r["skipped"]
			_line(now, "action", l)
			i += 1
		sim.step()
		if sim.tick == now:
			diverged = now
			break
		var hits: Array = []
		var fights := {}
		for e in sim.events_since(now):
			var what := str(e["type"])
			if what == "hit":
				hits.append(e)
				var k := "%d>%d" % [int(e["from"]), int(e["to"])]
				var f: Array = fights.get(k, [int(e["from"]), int(e["to"]), 0, 0])
				f[2] += 1
				f[3] += int(e["damage"])
				fights[k] = f
			elif not what in SKIP:
				var l: Dictionary = e.duplicate()
				l.erase("type")
				l.erase("tick")
				l["event"] = what
				if file == null and what == "build_done" and e.unit_type == "depot" and sim.ents.has(e.to):
					_costs[e.to] = sim.ents[e.to].cost
				if what == "death":
					l.merge(_killer(e, hits))
				elif what == "mast_capture":
					l["by_units"] = _at_mast(sim, int(e["to"]), int(e["owner"]))
				_line(now, "event", l)
		if not fights.is_empty():
			_line(now, "shots", {"pairs": fights.values()})
		for id in sim.ents:
			var e: Variant = sim.ents.get(id)
			if e == null or e.kind != 0:
				continue
			if orders.get(id, -1) != e.order:
				if orders.has(id):
					_line(now, "order", {"unit": id, "seat": e.owner, "from": ORDERS[orders[id]], "to": ORDERS[e.order]})
				orders[id] = e.order
		if sim.tick == ticks or sim.tick % every == 0 or at.has(sim.tick):
			_state(sim)
		var key := str(sim.tick)
		if diverged < 0 and cps.has(key) and str(cps[key]) != U.hex64(sim.state_hash()):
			diverged = sim.tick
	var got := U.hex64(sim.state_hash())
	var ok: bool = diverged < 0 and sim.tick == ticks and i == acts.size() and got == str(rep.get("final_hash_hex", ""))
	var res := {"ok": ok, "final_hash_hex": got, "expected": str(rep.get("final_hash_hex", "")), "first_divergence": diverged,
		"winner": sim.winner(), "winners": sim.winners(), "win_reason": str(sim.win_reason()) if sim.has_method("win_reason") else ""}
	_line(sim.tick, "world_end", res)
	res["wall_ms"] = Time.get_ticks_msec() - t0
	return res


## The fighters of `seat` within reach of a mast: they are what took it.
func _at_mast(sim: Variant, id: int, seat: int) -> Array:
	var out: Array = []
	var reach: int = sim._mast_rule("capture_radius", 3000)
	for m in sim.masts:
		if m.id == id:
			for e in sim.ents.values():
				var dx: int = e.x - m.x
				var dy: int = e.y - m.y
				if e.alive and e.kind == 0 and e.owner == seat and e.type not in ["worker", "airship"] \
						and dx * dx + dy * dy <= reach * reach:
					out.append(e.id)
	return out


## The shots aimed at this entity on the tick it died. A hit need not be the killing blow.
func _killer(death: Dictionary, hits: Array) -> Dictionary:
	var by: Array = []
	var seats := {}
	for h in hits:
		if int(h["to"]) == int(death["to"]) and h.damage > 0:
			if not by.has(int(h.from)):
				by.append(int(h.from))
			seats[int(h.owner)] = true
	return {"by": seats.keys()[0] if seats.size() == 1 else null, "by_units": by} if not by.is_empty() else {}


## Everything there is, and which seats see it now. A seat always sees its own.
func _state(sim: Variant) -> void:
	if not file:
		var sites := []
		for id in _costs:
			sites.append({"type": "depot", "id": id, "cost": _costs[id]})
		for e in sim.ents.values():
			if e.alive and e.owner >= 0 and e.kind == 0 and e.type != "worker":
				sites.append({"id": e.id, "type": e.type, "seat": e.owner, "cost": e.cost, "order": e.order,
					"x": sim._f1(e.x), "y": sim._f1(e.y)})
		_line(sim.tick, "state", {"entities": sites, "seats": sim.players.size(),
			"teams": range(sim.players.size()).map(func(p): return sim.team_of(p)),
			"masts": sim.masts.map(func(m): return {"id": m.id, "seat": m.owner})})
		return
	var n: int = sim.players.size()
	var ents: Array = []
	for id in sim.ents:
		var e: Variant = sim.ents[id]
		if not e.alive or e.owner < 0:
			continue
		var d := {"id": e.id, "seat": e.owner, "type": e.type, "x": sim._f1(e.x), "y": sim._f1(e.y),
			"hp": e.hp, "max_hp": e.max_hp, "cost": e.cost, "seen_by": range(n).filter(func(p): return sim.is_visible_to(p, e.id))}
		if e.kind == 0:
			d["order"] = ORDERS[e.order]
		elif not e.done:
			d["built_pct"] = 100 * e.bprog / maxi(1, e.btotal)
		ents.append(d)
	var st: Dictionary = sim.stats()
	var line := {"seats": range(n).map(func(p): return st[p]), "entities": ents}
	if "masts" in sim and not sim.masts.is_empty():
		line["masts"] = sim.masts.map(func(m): return {"id": m.id, "seat": m.owner, "progress": m.progress, "contested": m.contested})
	_line(int(sim.tick), "state", line)
