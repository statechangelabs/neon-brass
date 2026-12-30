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
##   shots        who hit whom since the last line of the kind, added up: [from, to, hits, damage]. A new line begins with
##                every action, so that no line covers a time in which the orders changed. damage includes the splash
##   state        every --every ticks and at the ticks of --at: every side's totals, the masts, and every entity with who
##                sees it (seen_by)
##   world_end    final hash, and ok: the same as in the recording

const U := preload("res://runner/rutil.gd")
const Factory := preload("res://runner/factory.gd")
const VERSION := 1
## Left out as events: shots and hits are added up in "shots", and a trip begins with every load of brass.
const SKIP := ["shot", "hit", "gather", "alert"]
const ORDERS := ["idle", "move", "attack", "attack_move", "gather", "build", "ability"]

var _f: FileAccess


func _initialize() -> void:
	var opts := {}
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		opts[kv[0]] = kv[1] if kv.size() > 1 else ""
	var rep: Variant = U.read_json(str(opts.get("replay", "")))
	_f = FileAccess.open(str(opts.get("out", "")), FileAccess.WRITE)
	if not (rep is Dictionary) or _f == null:
		print(JSON.stringify({"ok": false, "error": "cannot read %s or write %s" % [opts.get("replay", ""), opts.get("out", "")]}))
		quit(1)
		return
	var at := {}
	if opts.has("at"):
		for t in U.read_json(str(opts["at"])):
			at[int(t)] = true
	var res := _play(rep, at, maxi(1, int(opts.get("every", "100"))))
	_f.close()
	print(JSON.stringify(res, "", false))
	quit(0 if res["ok"] else 3)


func _line(tick: int, type: String, d: Dictionary) -> void:
	var l := {"scope": "world", "type": type, "tick": tick}
	l.merge(d)
	_f.store_line(JSON.stringify(l, "", false))


func _play(rep: Dictionary, at: Dictionary, every: int) -> Dictionary:
	var t0 := Time.get_ticks_msec()
	var config: Dictionary = rep["config"]
	var sim: Variant = Factory.make_sim(config)
	var acts: Array = rep.get("actions", [])
	var ticks := int(rep.get("ticks", 0))
	var cps: Dictionary = rep.get("checkpoints", {})
	_line(0, "world_start", {"world_v": VERSION, "ticks": ticks, "map": U.sim_map_name(sim), "seed": int(config.get("seed", 0)), "every": every})
	_state(sim)
	var orders := {}
	var fights := {}
	var diverged := -1
	var i := 0
	while sim.tick < ticks:
		var now: int = sim.tick
		if not fights.is_empty() and i < acts.size() and int(acts[i]["tick"]) <= now:
			_line(now - 1, "shots", {"pairs": fights.values()})
			fights = {}
		while i < acts.size() and int(acts[i]["tick"]) <= now:
			var a: Dictionary = acts[i]
			var r: Dictionary = sim.submit(int(a["player"]), U.canon_cmd(a["cmd"]), -1)
			var l := {"n": i, "seat": int(a["player"]), "cmd": a["cmd"], "ok": bool(r.get("ok", false))}
			if not l["ok"]:
				l["error"] = str(r.get("error", ""))
			_line(now, "action", l)
			i += 1
		sim.step()
		if sim.tick == now:
			diverged = now
			break
		var hits: Array = []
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
				if what == "death":
					l.merge(_killer(e, hits))
				elif what == "mast_capture":
					l["by_units"] = _at_mast(sim, int(e["to"]), int(e["owner"]))
				_line(now, "event", l)
		for id in sim.ents:
			var e: Variant = sim.ents.get(id)
			if e == null or e.kind != 0:
				continue
			if orders.get(id, -1) != e.order:
				if orders.has(id):
					_line(now, "order", {"unit": id, "seat": e.owner, "from": ORDERS[orders[id]], "to": ORDERS[e.order]})
				orders[id] = e.order
		if sim.tick % every == 0 or at.has(sim.tick) or sim.tick == ticks:
			if not fights.is_empty():
				_line(now, "shots", {"pairs": fights.values()})
				fights = {}
			_state(sim)
		var key := str(sim.tick)
		if diverged < 0 and cps.has(key) and str(cps[key]) != U.hex64(sim.state_hash()):
			diverged = sim.tick
	var got := U.hex64(sim.state_hash())
	var ok := diverged < 0 and got == str(rep.get("final_hash_hex", ""))
	var res := {"ok": ok, "final_hash_hex": got, "expected": str(rep.get("final_hash_hex", "")), "first_divergence": diverged,
		"winner": sim.winner(), "win_reason": str(sim.win_reason()) if sim.has_method("win_reason") else ""}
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
				if e.alive and e.kind == 0 and e.owner == seat and e.type != "worker" \
						and Vector2(e.x - m.x, e.y - m.y).length() <= reach:
					out.append(e.id)
	return out


## Whose shot it was: the hits of this very tick that were aimed at what died. More than one is possible, and then all
## are named. None means splash, and the sim does not say whose.
func _killer(death: Dictionary, hits: Array) -> Dictionary:
	var by: Array = []
	var seat := -1
	for h in hits:
		if int(h["to"]) == int(death["to"]):
			by.append(int(h["from"]))
			seat = int(h["owner"])
	return {"by": seat, "by_units": by} if not by.is_empty() else {}


## Everything there is, and which seats see it now. A seat always sees its own.
func _state(sim: Variant) -> void:
	var n: int = sim.players.size()
	var ents: Array = []
	for id in sim.ents:
		var e: Variant = sim.ents[id]
		if not e.alive or e.owner < 0:
			continue
		var d := {"id": e.id, "seat": e.owner, "type": e.type, "x": snappedf(e.x / 1000.0, 0.1), "y": snappedf(e.y / 1000.0, 0.1),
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
