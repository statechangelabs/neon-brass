extends RefCounted
## Runs after the trace and replay have closed. A worker owns all mutable state
## until it returns. It never reads a live sim, a node or a remote player's files.
const U := preload("res://runner/rutil.gd")
const Pass := preload("res://runner/record_pass.gd")
const Links := preload("res://runner/order_links.gd")
const Choose := preload("res://runner/moments.gd")
const Clone := preload("res://runner/state_clone.gd")
const Factory := preload("res://runner/factory.gd")
const LEAD := 80
const TAIL := 60

var result := {}
var _stop := false
var _mutex := Mutex.new()

func cancel() -> void:
	_mutex.lock()
	_stop = true
	_mutex.unlock()

func stopped() -> bool:
	_mutex.lock()
	var stop := _stop
	_mutex.unlock()
	return stop

## Caller supplies a trusted local trace path, never a path embedded in an imported replay.
func run(replay_path: String, trace_path: String, final_tick: int, final_hash: String) -> void:
	var rep: Variant = U.read_json(replay_path)
	if not (rep is Dictionary) or rep.get("ticks") != final_tick or rep.get("final_hash_hex") != final_hash:
		return
	if not (rep.get("config") is Dictionary) or not (rep.get("actions") is Array):
		return
	var commands := []
	var notes := {}
	if not _trace(trace_path, rep, commands, notes) or stopped():
		return
	var reader := Pass.new()
	reader.cancelled = stopped
	var check := reader.play(rep, {}, 100)
	if not check.get("ok", false) or stopped() or not Links.new().link(commands, reader.rows).is_empty():
		return
	var chooser := Choose.new()
	var picks := chooser.choose(reader.rows, commands, notes)
	if picks.is_empty() or stopped():
		return
	reader.rows.clear()
	# A single chronological seek prepares at most five starting states. A click
	# now costs a state copy, even at the end of a very long match.
	var sim: Variant = Factory.make_sim(rep.config)
	var i := 0
	for m in picks:
		var start := maxi(0, int(m.tick) - LEAD)
		while sim.tick < start:
			if sim.tick % 32 == 0 and stopped():
				return
			while i < rep.actions.size() and rep.actions[i].tick <= sim.tick:
				var a: Dictionary = rep.actions[i]
				sim.submit(a.player, U.canon_cmd(a.cmd), -1)
				i += 1
			var t: int = sim.tick
			sim.step()
			if t == sim.tick:
				return
		m["state"] = Clone.copy(sim, {})
		m["next_action"] = i
		m["until"] = mini(final_tick, int(m.tick) + TAIL)
	if not stopped():
		result = {"moments": picks, "lead_note": chooser.lead_note, "actions": rep.actions, "ticks": final_tick}

func _trace(path: String, rep: Dictionary, orders: Array, notes: Dictionary) -> bool:
	var file := FileAccess.open(path, FileAccess.READ)
	if not file:
		return false
	var start := {}
	var counts := {}
	while file.get_position() < file.get_length():
		if stopped():
			return false
		var r: Variant = JSON.parse_string(file.get_line())
		if not (r is Dictionary):
			return false
		if start.is_empty():
			if r.get("type") != "match_start" or r.get("match_id") != rep.config.get("match_id") or r.get("seed") != rep.config.seed:
				return false
			start = r
			continue
		if r.get("match_id") != start.match_id:
			return false
		if r.get("type") == "match_end":
			return r.get("ticks") == rep.ticks and r.get("final_hash_hex") == rep.final_hash_hex and file.get_position() == file.get_length()
		if r.get("type") != "decision" or not (r.get("commands") is Array) or not (r.get("results") is Array) or r.commands.size() != r.results.size():
			return false
		var p := int(r.player)
		var key := "s%d.d%d" % [p, counts.get(p, 0)]
		counts[p] = int(counts.get(p, 0)) + 1
		if r.get("controller") in ["llm", "remote_api", "webmcp"] and r.get("raw") is Dictionary and r.raw.has("backend"):
			var pm: Dictionary = r.get("prompt_meta", {})
			var text := str(r.raw.get("content", ""))
			if text == "" and not r.raw.get("tool_calls_raw", []).is_empty():
				text = JSON.stringify(r.raw.tool_calls_raw)
			# The block is the one in the actual prompt, including for pre-#177 traces.
			var block := str(pm.get("orders_block", ""))
			var coach := block.get_slice("\n", block.count("\n"))
			var live := coach.begins_with("- Latest order (given at tick ")
			if live:
				var when := coach.trim_prefix("- Latest order (given at tick ").get_slice(",", 0).to_int()
				coach = Choose.clock(when) + "   “" + coach.substr(coach.find("): ") + 3) + "”"
			if text != "":
				notes[key] = {"model": str(pm.get("model", "Model")), "reply": text,
					"plan": str(r.raw.get("plan", "")), "coach": coach, "live": live}
		for index in r.commands.size():
			var res: Dictionary = r.results[index]
			var order := {"id": "%s.c%d" % [key, index], "decision": key, "seat": p, "decided_tick": int(r.tick),
				"tick": int(r.get("applied_tick", r.apply_tick)), "cmd": U.normalize(r.commands[index]), "ok": res.ok, "facts": []}
			for k in ["error", "skipped"]:
				if res.has(k):
					order[k] = U.normalize(res[k])
			orders.append(order)
	return false
