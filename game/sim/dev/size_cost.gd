extends SceneTree
## What a map's size costs (docs/generated-maps.md, Sizes): one match of scripted bots per map, with the time of each part.
##   godot --headless --path game -s res://sim/dev/size_cost.gd -- --maps=medium:2,huge:2,huge:4 [--seed=1] [--minutes=8] [--level=hard]
## One JSON line per map: {map, w, h, tiles, make_ms, step_ms: {mean, p99, most}, look_ms: mean of an observation,
## think_ms: mean of a bot's decision, opened: tiles the pathfinder opened in one tick (the same on every machine, busy or not), met: minute of the first shot, state_tokens,
## first_base: minute a seat's first depot at a field stood}

const Sim := preload("res://sim/sim.gd")
const Factory := preload("res://runner/factory.gd")
const U := preload("res://runner/rutil.gd")
const Prompt := preload("res://ai/prompt.gd")


func _initialize() -> void:
	_main.call_deferred()


func _main() -> void:
	var o := {}
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		o[kv[0]] = kv[1] if kv.size() > 1 else "true"
	for m in str(o.get("maps", "medium:2")).split(","):
		var k := m.split(":")
		print(JSON.stringify(await _one(k[0], int(k[1]), int(o.get("seed", "1")), int(float(o.get("minutes", "8")) * 1200), str(o.get("level", "hard")))))
	quit()


func _one(map: String, n: int, sd: int, ticks: int, level: String) -> Dictionary:
	var pl := []
	for i in n:
		pl.append({"faction": "hackers" if i % 2 == 0 else "suits", "controller": {"type": "scripted", "level": level}})
	var cfg := {"ruleset": "v2", "map": "new-" + map if map in ["small", "medium", "large", "huge"] else map, "seed": sd, "players": pl}
	var t0 := Time.get_ticks_usec()
	var sim = Sim.new(cfg)
	var made := Time.get_ticks_usec() - t0
	var ctl := []
	var ready := []
	for i in n:
		ctl.append(Factory.make_controller(pl[i].controller, i, cfg).controller)
		ready.append(0)
	var steps := PackedInt64Array()
	var looks := 0
	var thinks := 0
	var count := 0
	var met := -1
	var base := -1
	var opened: int = sim.pf.expansions_total
	var per_tick := PackedInt64Array()
	while sim.winner() == -1 and sim.tick < ticks:
		var todo := []
		for i in n:
			if ready[i] > sim.tick or sim.out_since(i) >= 0:
				continue
			var a := Time.get_ticks_usec()
			var obs: Dictionary = sim.observe(i)
			var b := Time.get_ticks_usec()
			var r: Dictionary = await ctl[i].decide(obs, {"tick": sim.tick, "player": i})
			looks += b - a
			thinks += Time.get_ticks_usec() - b
			count += 1
			todo.append([i, r.get("commands", [])])
		for d in todo:
			var wait := 0
			for c in d[1]:
				var cmd: Dictionary = U.canon_cmd(c)
				if str(cmd.get("tool", "")) == "wait":
					wait = clampi(int(cmd.get("ticks", 1)), 1, 200)
				elif str(cmd.get("tool", "")) != "note":
					sim.submit(d[0], cmd, -1)
			ready[d[0]] = maxi(sim.tick + 1 + wait, sim.tick + 10)
		var o0: int = sim.pf.expansions_total
		var s0 := Time.get_ticks_usec()
		sim.step()
		per_tick.append(sim.pf.expansions_total - o0)
		steps.append(Time.get_ticks_usec() - s0)
		if met < 0 and sim.players.any(func(p): return p.last_alert > 0):
			met = sim.tick
		if base < 0 and sim.tick % 20 == 0:
			for e in sim._order:
				if e.alive and e.type == "depot" and e.done and maxi(absi(e.x / 1000 - sim.players[e.owner].start_x), absi(e.y / 1000 - sim.players[e.owner].start_y)) > 11:
					base = sim.tick
	var all := 0
	for x in steps:
		all += x
	steps.sort()
	per_tick.sort()
	return {"map": sim.map_name, "seats": n, "w": sim.W, "h": sim.H, "tiles": sim.W * sim.H, "make_ms": made / 1000, "ticks": sim.tick,
		"step_ms": {"mean": snappedf(all / 1000.0 / steps.size(), 0.01), "median": snappedf(steps[steps.size() / 2] / 1000.0, 0.01), "p99": snappedf(steps[steps.size() * 99 / 100] / 1000.0, 0.01), "most": snappedf(steps[-1] / 1000.0, 0.01)},
		"look_ms": snappedf(looks / 1000.0 / count, 0.01), "think_ms": snappedf(thinks / 1000.0 / count, 0.01), "opened": {"mean": (sim.pf.expansions_total - opened) / sim.tick, "p99": per_tick[per_tick.size() * 99 / 100], "most": per_tick[-1]},
		"met_min": snappedf(met / 1200.0, 0.1), "first_base_min": snappedf(base / 1200.0, 0.1), "units": sim._order.size(), "state_tokens": Prompt.state_text_v2(sim.observe(0)).length() / 4}
