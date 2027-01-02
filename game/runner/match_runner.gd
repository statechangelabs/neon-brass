class_name MatchRunner
extends RefCounted
# Authoritative match scheduler (spec §8). Owns the Sim, the controllers, think-time
# accounting, trace + replay writing.
#
# Per tick X (sim.tick == X before step):
#   1. submit pending commands whose apply_tick <= X           (results recorded)
#   2. for each AI agent with ready_tick <= X and no call in flight: observe + decide
#        fast/fixed: awaited (sim paused); realtime: started, not awaited
#   3. submit pending commands that became due (cost 0)
#   4. sim.step(); collect events (value destroyed/lost for reward shaping)
# Cost:   scripted -> 0;  fixed -> fixed_latency_ticks;  fast/realtime -> ceil(latency_ms/50)
#         timeout (max_think_ms) -> cost of max_think_ms, commands []
#         Opt-in config "thinking_cost": {"mode": "tokens", ...} (#119, docs/harness.md Scheduling)
#         replaces the non-scripted cost with generated tokens at tokens_per_second plus
#         ticks_per_decision per decision; max_think_ms stays the wall-clock guard; failed/timeout
#         calls pay failed_ticks; missing token counts pay fallback_tokens. Absent/"clock" is
#         the original wall-clock rule and records nothing new.
# Apply:  fast/fixed: T + cost.  realtime: max(T + cost, tick when the answer arrived).
# Next:   ready_tick = max(apply_tick + 1, T + 1) + wait_ticks for model seats (they decide again only once their
#         commands have applied: commands submitted at tick X take effect in that tick's step(), so a decision at X
#         itself would see the state before them); scripted bots max(apply_tick, T + 1) + wait_ticks, at least T + 10.
#
# Ruleset v2 (docs/spec-v2.md): config "ruleset" goes to the Sim with the rest of the config; the runner
# validates it, records it and the map the sim resolved (match_start ruleset/map_name, summary ruleset/map),
# and records sim.win_reason() as end_reason (match_end + summary) when the sim has it. A controller with
# "omniscient": true gets sim.observe_full(p) instead of observe(p) (§10; never training data); its
# decisions carry "omniscient": true and match_start lists the flags.
#
# Friction (docs/friction.md, #59): config "friction" (v2 only) goes to the Sim too. When it is on, match_start
# carries "friction" (the resolved knobs with their level), and match_end, the summary and the replay carry the
# level; with it off nothing is added, so records keep their exact shape.
#
# Player orders (docs/orders.md, #51): a controller with "mode": "coached" takes live orders through
# submit_order(p, text) (the UI) or its config "orders": [{tick, text}] (headless). An order goes to the controller
# (set_order) and wakes the seat: a seat in wait() decides on the next tick; a seat whose call is in flight
# decides again right after that call. Decision records carry the orders in prompt_meta; no new trace line types.
#
# Microscenarios (docs/scenarios.md, #58): a config with "scenario" (name, path or spec) is completed by
# Scenario.match_config (the spec inlined, so traces and replays carry it; its tick limit, ruleset and factions;
# seat 1 = the scenario's opponent unless the config names a controller for it). The summary and match_end carry
# "scenario": sim.scenario_result() (result win | lose | timeout, reason, score 0-100), and end_reason "scenario".
#
# Online matches (docs/online.md, #74): `lockstep` (runner/online_lockstep.gd) is set before the first tick. Then a tick
# is stepped only once the other client's commands for it are in; this seat's commands (model decisions and human
# clicks alike) apply no earlier than lockstep.next_free_tick() and are sent to the other client as they are made;
# commands due at a tick are submitted seat 0's first, then seat 1's, each in the order its owner made them, so both
# clients' sims stay identical. The other seat is a {"type": "online"} controller (no controller here): its commands
# are traced like a human's, with controller "online". A human command's result arrives when it applies
# (human_applied). An online match that ends off the board (a forfeit, a disconnect) records `forced_end`.
# With lockstep null nothing here changes.
#
# Seats (docs/seats.md, #121): config "players" has 2 to 4 entries (v2; v1 and microscenarios have 2), each with an
# optional "team". With more than two seats, or allies, the summary, match_end and the replay also say who won
# ("winners"), every seat's "places" and its "teams"; a draw is the number of seats (2 in a match of two). A seat that is
# out is not asked again. A match of two without allies keeps every record exactly as it was.
#
# The Circuit (docs/circuit.md): config "circuit" has the match told as events while it runs (runner/circuit_events.gd).
# It only listens: nothing in the match, its trace or its hash changes.
#
# Headless:   `await runner.run_headless()` loops as fast as possible (no frame limit; it only
#             yields to the engine while an async controller call is in flight).
# Rendered:   UI calls `await runner.advance_realtime(delta)` from _process (realtime mode) or
#             `await runner.tick_once()`; human input goes through `submit_human(player, cmd)`.

signal decision_started(player: int, tick: int)
signal decision_made(player: int, info: Dictionary)   # info: thinking, commands, results(pending), cost_ticks, latency_ms, tick, apply_tick
signal match_finished(summary: Dictionary)
signal human_applied(player: int, cmd: Dictionary, result: Dictionary)   # online only: a queued human command applied

const U := preload("res://runner/rutil.gd")
const Factory := preload("res://runner/factory.gd")
const TraceWriterScript := preload("res://runner/trace_writer.gd")
const OrdersScript := preload("res://ai/orders.gd")
const RepairScript := preload("res://ai/repair.gd")
const ReplayIOScript := preload("res://runner/replay_io.gd")
const Mechs := preload("res://sim/mechs.gd")
const Airships := preload("res://sim/airships.gd")
const Breakers := preload("res://sim/breakers.gd")
const Lamplighters := preload("res://sim/lamplighters.gd")
const SimScript := preload("res://sim/sim.gd")
const ScenarioScript := preload("res://sim/scenario.gd")
const TalkWriterScript := preload("res://runner/talk_writer.gd")
const CircuitEventsScript := preload("res://runner/circuit_events.gd")

const MAX_COMMANDS := 12
const SCRIPTED_MIN_INTERVAL := 10
const WAIT_MIN := 1
const WAIT_MAX := 200
const DEFAULT_MAX_THINK_MS := 20000
const NOTES_KEEP := 3
const NOTE_MAX_CHARS := 200
const DEFAULT_VALUES := {"worker": 50, "infantry": 100, "tank": 300, "hq": 400, "barracks": 150, "factory": 200}

var config: Dictionary
var sim: Variant
var agents: Array = []           # per player Dictionary, see _make_agent
var time_mode: String = "fast"
var speed: float = 1.0
var max_ticks: int = 72000
var fixed_latency_ticks: int = 0
var match_id: String = ""
var trace: TraceWriter
var replay: ReplayIO
var trace_path: String = ""
var replay_path: String = ""
var finished: bool = false
var summary: Dictionary = {}
var ruleset: String = "v1"        # config "ruleset" (missing = v1)
var mechs := false                # config "mechs": the v2 mechs prototype (docs/mechs.md); recorded only when on
var airships := false             # config "airships" (docs/airships.md); recorded only when on
var pressure := false             # config "pressure" (docs/pressure.md); recorded only when on
var map_name: String = ""         # the map the sim actually loaded (v2 may resolve "pool" / a default)
var friction: String = "off"      # sim.friction_level(): "off" | "low" | "medium" | "high" | "custom" (docs/friction.md)
var thinking_cost: Dictionary = {"mode": "clock"}   # config "thinking_cost" resolved (#119); recorded only when tokens

var _pending: Array = []         # [{apply_tick, seq, player, cmds:[{idx, cmd}], rec}]
var _seq: int = 0
var _value_lost: Array = [0, 0]  # value of own entities that died, per player
var multi := false               # more than two seats, or allies
var _last_event_tick: int = -1
var _values: Dictionary = {}
var _wall0: int = 0
var _rt_accum: float = 0.0
var _stepping: bool = false
## Online matches (docs/online.md): an OnlineLockstep, or null for a local match (then nothing below changes).
var lockstep: Object = null
## Online: {"winner": int, "reason": String} when the match ended off the board (forfeit, disconnect, desync).
var forced_end: Dictionary = {}
var talk: RefCounted = null       # TalkWriter: what was said to a seat, beside the trace (docs/training-record.md)
var circuit: RefCounted = null    # CircuitEvents when the config has "circuit"


## Returns "" on success or an error message.
func setup(cfg: Dictionary) -> String:
	config = U.normalize(cfg)
	var scn: Variant = config.get("scenario", null)
	if scn != null and not (scn is String and scn == ""):
		var ld := ScenarioScript.load_spec(scn)
		if ld["error"] != "":
			return ld["error"]
		config = ScenarioScript.match_config(ld["spec"], config, true)
	time_mode = str(config.get("time_mode", "fast"))
	if not time_mode in ["realtime", "fast", "fixed"]:
		return "bad time_mode '%s'" % time_mode
	ruleset = U.ruleset_of(config)
	if not ruleset in U.RULESETS:
		return "bad ruleset '%s' (v1 or v2)" % ruleset
	if bool(config.get("false_reports", false)) and (ruleset != "v2" or config.has("online")):
		return "Reports require an offline Depth match"
	if config.get("false_reports", false) and not config.has("false_reports_version"):
		config["false_reports_version"] = preload("res://sim/decoys.gd").VERSION
	preload("res://sim/sides.gd").stamp(config)
	mechs = bool(config.get("mechs", false))
	if mechs and ruleset != "v2":
		return "\"mechs\" needs ruleset v2 (docs/mechs.md)"
	airships = bool(config.get("airships", false))
	if airships and ruleset != "v2":
		return "\"airships\" needs ruleset v2 (docs/airships.md)"
	pressure = bool(config.get("pressure", false))
	if pressure and ruleset != "v2":
		return "\"pressure\" needs ruleset v2 (docs/pressure.md)"
	var fr_err := U.friction_error(config)
	if fr_err != "":
		return fr_err
	var tc_err := U.thinking_cost_error(config)
	if tc_err != "":
		return tc_err
	thinking_cost = U.thinking_cost_of(config)
	if thinking_cost["mode"] == "clock":
		# Default clock mode is omitted from nested trace/replay config, byte-identical to no key.
		config.erase("thinking_cost")
	speed = float(config.get("speed", 1.0))
	max_ticks = int(config.get("max_ticks", 72000))
	fixed_latency_ticks = int(config.get("fixed_latency_ticks", 0))
	var players: Array = config.get("players", [])
	if players.size() != 2:
		if ruleset != "v2" or U.has_scenario(config):
			return "config.players must have 2 entries"
		if players.size() < 2 or players.size() > 4:
			return "config.players must have 2 to 4 entries"
	_value_lost.resize(players.size())
	_value_lost.fill(0)
	trace_path = U.resolve_path(str(config.get("trace_path", "")))
	replay_path = U.resolve_path(str(config.get("replay_path", "")))
	match_id = str(config.get("match_id", ""))
	if match_id == "":
		match_id = trace_path.get_file().get_basename() if trace_path != "" else "seed%d_%d" % [int(config.get("seed", 0)), Time.get_unix_time_from_system()]
		config["match_id"] = match_id
	_load_values()
	sim = Factory.make_sim(config)
	if sim == null:
		return "could not create sim"
	if "setup_error" in sim and str(sim.setup_error) != "":
		return str(sim.setup_error)
	multi = "multi" in sim and bool(sim.multi)
	map_name = U.sim_map_name(sim)
	var ctl_meta: Array = []
	var omni_flags: Array = []
	for p in players.size():
		var ccfg: Dictionary = players[p].get("controller", {"type": "scripted"})
		var omni := bool(ccfg.get("omniscient", false))
		if omni and not sim.has_method("observe_full"):
			# Falling back to observe() would make the omniscient twin a fogged one and corrupt the measurement.
			return "player %d: controller \"omniscient\" needs sim.observe_full(p), which this sim does not have" % p
		omni_flags.append(omni)
		var made := Factory.make_controller(ccfg, p, config)
		if made["error"] != "":
			return "player %d: %s" % [p, made["error"]]
		agents.append(_make_agent(p, ccfg, made["controller"]))
		var meta := ccfg.duplicate()
		meta.erase("api_key")  # never trace secrets (keys belong in env vars anyway)
		meta["impl"] = made["impl"]
		ctl_meta.append(meta)
	trace = TraceWriterScript.new()
	trace.lean = bool(config.get("trace_lean", false))
	trace.set_seats(players.size())
	if not trace.open(trace_path, match_id):
		return "cannot open trace %s" % trace_path
	var start_extra := {"ruleset": ruleset, "map_name": map_name}
	# Only model seats have a repair step. Pure scripted traces are locked byte for byte.
	if agents.any(func(a): return a["type"] in ["llm", "remote_api", "webmcp"]):
		start_extra["repair_version"] = RepairScript.VERSION
	if mechs:
		start_extra["mechs"] = true
	if airships:
		start_extra["airships"] = true
	if pressure:
		start_extra["pressure"] = true
	if multi:
		start_extra["teams"] = teams()
	if sim.has_method("friction_level"):
		friction = str(sim.friction_level())
	if friction != "off":   # friction off: match records keep their exact shape
		start_extra["friction"] = sim.friction_info()
	if thinking_cost["mode"] == "tokens":   # clock (the default): records keep their exact shape
		start_extra["thinking_cost"] = thinking_cost.duplicate()
	if omni_flags.has(true):
		start_extra["omniscient"] = omni_flags
	trace.write_start(config, ctl_meta, U.git_sha(), start_extra)
	if not _open_talk():
		trace.close()
		return "cannot open conversation for trace %s" % trace_path
	replay = ReplayIOScript.new()
	replay.open(replay_path)
	if config.has("circuit"):
		circuit = CircuitEventsScript.new()
		var c_err: String = circuit.open(config["circuit"], config)
		if c_err != "":
			return c_err
	_wall0 = Time.get_ticks_msec()
	return ""


func _make_agent(p: int, ccfg: Dictionary, ctl: Variant) -> Dictionary:
	var type := str(ccfg.get("type", "scripted"))
	return {
		"player": p, "type": type, "cfg": ccfg, "controller": ctl,
		"is_ai": ctl != null, "scripted": Factory.is_scripted(ccfg),
		"omniscient": bool(ccfg.get("omniscient", false)),
		"ready_tick": 0, "in_flight": false, "gen": 0,
		"max_think_ms": int(ccfg.get("max_think_ms", DEFAULT_MAX_THINK_MS)),
		"last_cost": {"ms": 0, "ticks": 0}, "last_thinking_tokens": 0, "notes": [], "last_rec": {},
		"n_decisions": 0, "n_timeouts": 0, "n_errors": 0, "sum_latency_ms": 0, "sum_cost_ticks": 0,
		"sum_charged_tokens": 0,
		"n_commands": 0, "n_rejected": 0, "n_dropped": 0,
		"orders_mode": OrdersScript.mode_of(ccfg), "orders_sched": OrdersScript.schedule(ccfg) if OrdersScript.mode_of(ccfg) == "coached" else [],
		"wake": false, "last_apply_tick": 0, "n_orders": 0,
	}


## The conversation gets a file of its own when somebody can speak to a seat (docs/orders.md: strategy or coached mode).
func _open_talk() -> bool:
	if trace_path == "" or not agents.any(func(a): return a["orders_mode"] != OrdersScript.DEFAULT_MODE):
		return true
	talk = TalkWriterScript.new()
	if not talk.open(trace_path, match_id):
		talk = null
		return false
	for a in agents:
		var ctl: Variant = a["controller"]
		if a["orders_mode"] != OrdersScript.DEFAULT_MODE and ctl != null and ctl.has_method("strategy_text"):
			# Before the first observation the controller has no faction yet. Use the
			# resolved one, so form options unavailable to this side stay out of the record.
			var s := OrdersScript.strategy_text(a["cfg"].get("strategy", ""), sim.players[a.player].faction, ruleset)
			if s != "":
				talk.say("coach:%d" % a["player"], a["player"], "strategy", s, 0)
	return true


## Somebody else plays seat `p` from now on, a scripted bot for a while or the model again: its decisions are recorded
## under the name of whoever makes them. `ctl` is a controller made before, null makes one from `ccfg`. Returns the seat's
## former {"cfg", "controller"} to give it back later, or {"error"}.
func seat_to(p: int, ccfg: Dictionary, ctl: Object = null) -> Dictionary:
	if ctl == null:
		var made := Factory.make_controller(ccfg, p, config)
		if made["error"] != "":
			return {"error": made["error"]}
		ctl = made["controller"]
	var a: Dictionary = agents[p]
	var before := {"cfg": a["cfg"], "controller": a["controller"]}
	a["controller"] = ctl
	a["cfg"] = ccfg
	a["type"] = str(ccfg.get("type", "scripted"))
	a["scripted"] = Factory.is_scripted(ccfg)
	return before


func _load_values() -> void:
	_values = DEFAULT_VALUES.duplicate()
	# A type is worth its average price over the two old sides and any newer one that plays here: what a side costs that
	# is not in the match must not change the match's record.
	var sides: Array = SimScript.CLASSIC.duplicate()
	for p in config.get("players", []):
		if not sides.has(str(p.get("faction", ""))):
			sides.append(str(p.get("faction", "")))
	var dir := "res://data/" if ruleset == "v1" else "res://data/%s/" % ruleset   # spec-v2 §1 data paths
	for path in [dir + "units.json", dir + "buildings.json"]:
		var d: Variant = U.read_json(path)
		if d is Dictionary:
			var entries: Dictionary = d.get("units", d.get("buildings", d))
			for k in entries:
				var c := _extract_cost(entries[k], sides)
				if c > 0:
					_values[k] = c
		elif d is Array:
			for e in d:
				if e is Dictionary and e.has("id"):
					var c2 := _extract_cost(e, sides)
					if c2 > 0:
						_values[str(e["id"])] = c2
	if mechs:
		# Fallback only (the sim's own value_lost counts each mech's loadout): a chassis is worth its cheapest mech.
		for cid in Mechs.chassis_ids():
			_values[cid] = Mechs.min_cost(cid, "hackers")
	if airships:   # its numbers are in a file of their own
		_values[Airships.TYPE] = _extract_cost(Airships.unit(), sides)
	if sides.has(Breakers.FACTION):
		_values[Breakers.CRAWLER] = _extract_cost(Breakers.crawler(), sides)
	if sides.has(Lamplighters.FACTION):
		_values[Lamplighters.LAMP] = _extract_cost(Lamplighters.lamp(), sides)


static func _extract_cost(e: Variant, sides: Array) -> int:
	if not (e is Dictionary):
		return 0
	if not e.has("cost"):
		# per-faction blocks, e.g. {"hackers": {"cost": 50}, "suits": {"cost": 55}} -> average
		var tot2 := 0
		var n2 := 0
		for k in e:
			if sides.has(k) and e[k] is Dictionary and (e[k].get("cost") is int or e[k].get("cost") is float):
				tot2 += int(e[k]["cost"])
				n2 += 1
		return tot2 / n2 if n2 > 0 else 0
	var c: Variant = e.get("cost", 0)
	if c is Dictionary:
		if c.has("brass"):
			return int(c["brass"])
		# per-faction costs: average them
		var tot := 0
		var n := 0
		for k in c:
			var v: Variant = c[k]
			if v is Dictionary:
				v = v.get("brass", 0)
			if v is int or v is float:
				tot += int(v)
				n += 1
		return tot / n if n > 0 else 0
	if c is int or c is float:
		return int(c)
	return 0


# ------------------------------------------------------------------ main loops
func is_over() -> bool:
	return finished or sim.winner() != -1 or sim.tick >= max_ticks


## Headless: run to completion as fast as possible. Returns the summary dict.
func run_headless() -> Dictionary:
	if time_mode == "realtime":
		var tree := Engine.get_main_loop() as SceneTree
		var last := Time.get_ticks_usec()
		while not is_over():
			var now := Time.get_ticks_usec()
			await advance_realtime((now - last) / 1000000.0)
			last = now
			await tree.process_frame
	else:
		while not is_over():
			await tick_once()
	return finish()


## One sim tick. In fast/fixed mode decisions due this tick are awaited (sim paused).
func tick_once() -> void:
	if is_over() or _stepping:
		return
	if lockstep != null and not lockstep.can_step(int(sim.tick)):
		lockstep.idle()
		return   # online: wait for the other seat's orders for this tick
	_stepping = true
	var x: int = sim.tick
	if lockstep == null:
		_flush_pending()
	_scheduled_orders(x)
	for a in agents:
		if a["is_ai"] and not a["in_flight"] and a["ready_tick"] <= x and not is_out(a["player"]):
			if time_mode == "realtime":
				_decide(a, x)   # not awaited: game keeps ticking while the model thinks
			else:
				await _decide(a, x)
	if lockstep != null:
		lockstep.commit(x)
		_flush_lockstep(x)
	else:
		_flush_pending()
	sim.step()
	if lockstep != null:
		for p in agents.size():
			if is_out(p):
				lockstep.seat_out(p)
	if circuit != null:
		circuit.step(sim)
	_collect_events()
	replay.checkpoint(sim.tick, sim.state_hash() if sim.tick % ReplayIOScript.CHECKPOINT_EVERY == 0 else 0)
	if lockstep != null and lockstep.wants_hash(int(sim.tick)):
		lockstep.record_hash(int(sim.tick), U.hex64(sim.state_hash()))
	_stepping = false


## Realtime: advance by wall-clock `delta_sec` scaled by `speed`.
func advance_realtime(delta_sec: float) -> void:
	_rt_accum += delta_sec * speed * 1000.0
	var budget := 200  # avoid spiral of death after a long hitch
	while _rt_accum >= U.TICK_MS and budget > 0 and not is_over():
		if lockstep != null and not lockstep.can_step(int(sim.tick)):
			# Online: the other seat's orders for this tick are not here yet. Wait without banking the time, so
			# the match does not race ahead once they arrive.
			_rt_accum = minf(_rt_accum, U.TICK_MS * 2.0)
			lockstep.idle()
			break
		_rt_accum -= U.TICK_MS
		budget -= 1
		await tick_once()
	if budget == 0:
		_rt_accum = 0.0


# ------------------------------------------------------------------ decisions
func _snapshot(p: int) -> Dictionary:
	var st := _player_stats(p)
	if multi:
		# with several enemies, what they lost is not all this seat's doing: it counts what it destroyed itself
		return {"tick": int(sim.tick), "brass_gathered": int(st.get("resources_gathered", 0)),
			"enemy_value_destroyed": int(st.get("value_destroyed", 0)), "own_value_lost": int(st.get("value_lost", 0))}
	var snap := {
		"tick": int(sim.tick),
		"brass_gathered": int(st.get("resources_gathered", 0)),
		"enemy_value_destroyed": _value_lost[1 - p],
		"own_value_lost": _value_lost[p],
	}
	# Prefer the sim's own value accounting when it provides it (it knows per-faction costs,
	# hijacks, buildings); fall back to death events x unit cost table.
	var ost := _player_stats(1 - p)
	if st.has("value_lost") and ost.has("value_lost"):
		snap["own_value_lost"] = int(st["value_lost"])
		snap["enemy_value_destroyed"] = int(ost["value_lost"])
	return snap


func _player_stats(p: int) -> Dictionary:
	var st: Variant = sim.stats()
	if st is Dictionary:
		if st.has(str(p)):
			return st[str(p)]
		if st.has(p):
			return st[p]
		if st.has("players") and st["players"] is Array and st["players"].size() > p:
			return st["players"][p]
	elif st is Array and st.size() > p and st[p] is Dictionary:
		return st[p]
	return {}


func _decide(a: Dictionary, t: int) -> void:
	var p: int = a["player"]
	a["in_flight"] = true
	a["gen"] += 1
	var gen: int = a["gen"]
	var omni: bool = a.get("omniscient", false)
	# spec-v2 §10: an omniscient seat sees the unfogged observation (setup checked that the sim has it).
	var obs: Dictionary = sim.observe_full(p) if omni else sim.observe(p)
	obs["last_decision"] = {"cost_ticks": a["last_cost"]["ticks"], "cost_ms": a["last_cost"]["ms"], "thinking_tokens": a["last_thinking_tokens"]}
	var ctx := {
		"tick": t, "last_cost": a["last_cost"].duplicate(), "time_mode": time_mode, "player": p,
		"notes": a["notes"].duplicate(), "max_think_ms": a["max_think_ms"], "match_id": match_id,
		"last_results": _last_results(a), "max_ticks": max_ticks,
	}
	var snap := _snapshot(p)
	decision_started.emit(p, t)
	var t0 := Time.get_ticks_msec()
	var res: Dictionary = await _call_with_timeout(a, obs, ctx)
	if gen != a["gen"] or finished:
		return  # superseded (match ended)
	var measured := Time.get_ticks_msec() - t0
	var timed_out: bool = res.get("_timeout", false)
	var result: Dictionary = res.get("result", {}) if res.get("result") is Dictionary else {}
	var raw_meta: Variant = result.get("raw", null)
	if result.get("raw") is Dictionary and a.get("controller") != null and a["controller"].has_method("sanitize_error"):
		var safe_raw: Dictionary = result["raw"].duplicate(true)
		safe_raw["error"] = a["controller"].sanitize_error(str(safe_raw.get("error", "")))
		result["raw"] = safe_raw
		raw_meta = safe_raw
	# LlmController also flags its own max_think_ms timeout in raw.timed_out (and discards the reply); honor it so a
	# discarded answer is never charged as a successful token answer when raw.error is empty.
	if not timed_out and raw_meta is Dictionary and bool(raw_meta.get("timed_out", false)):
		timed_out = true
	var latency := int(result.get("latency_ms", measured)) if result.has("latency_ms") else measured
	if timed_out:
		latency = a["max_think_ms"]
		a["n_timeouts"] += 1
	var err := ""
	if raw_meta is Dictionary:
		err = str(raw_meta.get("error", ""))
	var tokens: Variant = result.get("tokens", {})
	if not (tokens is Dictionary):
		tokens = {}
	var cost := 0
	var thinking_rec: Dictionary = {}
	if a["scripted"]:
		cost = 0
		if thinking_cost["mode"] == "tokens":
			thinking_rec = {"mode": "tokens", "charged_tokens": 0, "token_source": "scripted",
				"token_ticks": 0, "fixed_ticks": 0, "total_ticks": 0}
	elif thinking_cost["mode"] == "tokens":
		var fixed := int(thinking_cost["ticks_per_decision"])
		if timed_out or err != "":
			var fail_source := "timeout" if timed_out else "error"
			cost = int(thinking_cost["failed_ticks"])
			thinking_rec = {"mode": "tokens", "charged_tokens": 0, "token_source": fail_source,
				"token_ticks": 0, "fixed_ticks": 0, "total_ticks": cost}
		else:
			var reported := U.completion_tokens_of(tokens)
			var charged := reported if reported > 0 else int(thinking_cost["fallback_tokens"])
			var source := "reported" if reported > 0 else "fallback"
			var token_ticks := U.thinking_token_ticks(charged, int(thinking_cost["tokens_per_second"]))
			cost = fixed + token_ticks
			a["sum_charged_tokens"] += charged
			thinking_rec = {"mode": "tokens", "charged_tokens": charged, "token_source": source,
				"token_ticks": token_ticks, "fixed_ticks": fixed, "total_ticks": cost}
	elif time_mode == "fixed":
		cost = fixed_latency_ticks
	else:
		cost = U.cost_ticks_for(latency)
	var apply_tick := t + cost
	if time_mode == "realtime":
		apply_tick = maxi(apply_tick, int(sim.tick))
	if lockstep != null:
		apply_tick = maxi(apply_tick, int(lockstep.next_free_tick()))   # online: past what the other seat was promised
	# --- split commands
	var raw_cmds: Array = [] if timed_out else result.get("commands", [])
	if not (raw_cmds is Array):
		raw_cmds = []
	var commands: Array = []
	var results: Array = []
	var sim_cmds: Array = []
	var wait_ticks := 0
	for i in range(raw_cmds.size()):
		var c := U.canon_cmd(raw_cmds[i])
		commands.append(c)
		var tool := str(c.get("tool", ""))
		if i >= MAX_COMMANDS:
			results.append({"ok": false, "error": "dropped_over_limit"})
			a["n_dropped"] += 1
		elif tool == "wait":
			wait_ticks = clampi(int(c.get("ticks", WAIT_MIN)), WAIT_MIN, WAIT_MAX)
			results.append({"ok": true, "local": true})
		elif tool == "note":
			var txt := str(c.get("text", "")).left(NOTE_MAX_CHARS)
			a["notes"].append(txt)
			while a["notes"].size() > NOTES_KEEP:
				a["notes"].pop_front()
			results.append({"ok": true, "local": true})
		else:
			results.append({"ok": false, "error": "pending"})
			sim_cmds.append({"idx": i, "cmd": c})
	# Model seats wait one tick past apply_tick: the runner submits the commands at the start of tick apply_tick and the
	# sim applies them in that tick's step(), so a decision at apply_tick would show the state before them next to
	# "Last turn: N command(s) accepted" (it did on 48% of SFT v2d's eval turns, which then re-issued the same orders;
	# 2026-12-12, #50). Scripted bots (cost 0, at least T + 10) are unchanged.
	var settle := 0 if a["scripted"] else 1
	var next_ready := maxi(apply_tick + settle, t + 1) + wait_ticks
	if a["scripted"]:
		next_ready = maxi(next_ready, t + SCRIPTED_MIN_INTERVAL)
	if a["wake"]:
		# An order arrived while this call was in flight: it skips the wait so the model sees the order next.
		next_ready = maxi(apply_tick + settle, t + 1)
		a["wake"] = false
	a["ready_tick"] = next_ready
	a["last_apply_tick"] = apply_tick
	var thinking := str(result.get("thinking", ""))
	var pm: Dictionary = {}
	if result.get("prompt_meta") is Dictionary:
		pm = result["prompt_meta"].duplicate()
	if a["controller"] != null and a["controller"].has_method("prompt_meta"):
		pm.merge(a["controller"].prompt_meta(), false)
	pm.merge({"model": str(a["cfg"].get("model", a["type"])), "backend": str(a["cfg"].get("backend", a["type"])), "system_hash": ""}, false)
	var rec := {
		"type": "decision", "player": p, "tick": t, "apply_tick": apply_tick, "obs": obs,
		"prompt_meta": pm, "thinking": thinking, "commands": commands, "results": results,
		"latency_ms": latency, "cost_ticks": cost, "tokens": tokens,
		"controller": a["type"], "time_mode": time_mode, "timed_out": timed_out,
		"next_ready_tick": next_ready, "notes": ctx["notes"],
	}
	if result.has("raw"):
		rec["raw"] = result["raw"]
	if not thinking_rec.is_empty():
		rec["thinking_cost"] = thinking_rec
	if omni:
		rec["omniscient"] = true
	# In token mode the model sees the charged game-time equivalent, not this machine's wall clock, so
	# identical tokens give identical observations on busy and idle machines. The trace still records
	# the real latency_ms separately.
	var charge_ms := cost * U.TICK_MS if thinking_cost["mode"] == "tokens" else latency
	a["last_cost"] = {"ms": charge_ms, "ticks": cost}
	a["last_rec"] = rec
	a["last_thinking_tokens"] = int(tokens.get("reasoning", 0))
	a["n_decisions"] += 1
	a["sum_latency_ms"] += latency
	a["sum_cost_ticks"] += cost
	# The reward interval of this decision starts at T (snapshot taken before the call).
	trace.begin_decision(p, rec, snap)
	replay.record_thinking(t, apply_tick, p, thinking)
	if talk != null and "told" in a["controller"]:
		talk.seen(p, "s%d.d%d" % [p, a["n_decisions"] - 1], t, apply_tick, a["controller"].told)
	if circuit != null:
		circuit.thought(p, int(sim.tick), thinking, latency)
	_pending.append({"apply_tick": apply_tick, "seq": _seq, "player": p, "cmds": sim_cmds, "rec": rec})
	_seq += 1
	if lockstep != null and not sim_cmds.is_empty():
		lockstep.queue(apply_tick, sim_cmds.map(func(sc): return sc["cmd"]))
	a["in_flight"] = false
	# LLM failures (missing key, HTTP 4xx/5xx, refusals) live in raw.error; pass them on so the
	# thinking panel can say why a controller produced no commands instead of looking idle.
	if err != "":
		a["n_errors"] += 1
	if circuit != null and not a["scripted"] and (timed_out or err != "" or commands.is_empty()):
		circuit.missed(p, int(sim.tick), "out of time" if timed_out else (err if err != "" else "no order in the answer"))
	decision_made.emit(p, {"tick": t, "apply_tick": apply_tick, "thinking": thinking, "commands": commands,
		"latency_ms": latency, "cost_ticks": cost, "timed_out": timed_out, "tokens": tokens, "error": err})


## Token-mode audit record for actions that never think (human/online immediate commands); {} in clock mode.
func _free_cost_meta(source: String) -> Dictionary:
	if thinking_cost["mode"] != "tokens":
		return {}
	return {"mode": "tokens", "charged_tokens": 0, "token_source": source,
		"token_ticks": 0, "fixed_ticks": 0, "total_ticks": 0}


## Runs controller.decide with a max_think_ms guard. Returns {"result": Dictionary, "_timeout": bool}.
func _call_with_timeout(a: Dictionary, obs: Dictionary, ctx: Dictionary) -> Dictionary:
	var box := {"done": false, "result": null}
	_run_into(box, a["controller"], obs, ctx)
	if box["done"]:
		return {"result": box["result"], "_timeout": false}
	var limit: int = a["max_think_ms"]
	var t0 := Time.get_ticks_msec()
	var tree := Engine.get_main_loop() as SceneTree
	while not box["done"]:
		if limit > 0 and Time.get_ticks_msec() - t0 > limit:
			if a["controller"].has_method("cancel"):
				a["controller"].cancel()
			return {"result": {}, "_timeout": true}
		await tree.process_frame
	return {"result": box["result"], "_timeout": false}


func _run_into(box: Dictionary, ctl: Object, obs: Dictionary, ctx: Dictionary) -> void:
	var r: Variant = await ctl.decide(obs, ctx)
	box["result"] = r if r is Dictionary else {}
	box["done"] = true


func _flush_pending() -> void:
	if _pending.is_empty():
		return
	var x: int = sim.tick
	var due: Array = []
	var rest: Array = []
	for e in _pending:
		if e["apply_tick"] <= x:
			due.append(e)
		else:
			rest.append(e)
	if due.is_empty():
		return
	_pending = rest
	due.sort_custom(func(l, r): return l["apply_tick"] < r["apply_tick"] or (l["apply_tick"] == r["apply_tick"] and l["seq"] < r["seq"]))
	for e in due:
		var p: int = e["player"]
		for sc in e["cmds"]:
			var r := _submit(p, sc["cmd"])
			e["rec"]["results"][sc["idx"]] = r
		e["rec"]["applied_tick"] = x


## Online (lockstep): submit everything due at tick `x`, seat by seat from 0; this seat's commands in the order
## they were made (and sent), another seat's in the order they arrived. All clients do exactly the same.
func _flush_lockstep(x: int) -> void:
	for p in agents.size():
		if p != int(lockstep.seat):
			var cmds: Array = lockstep.take(x, p)
			if not cmds.is_empty():
				_apply_online(p, x, cmds)
			continue
		var due: Array = []
		var rest: Array = []
		for e in _pending:
			if e["apply_tick"] <= x:
				due.append(e)
			else:
				rest.append(e)
		if due.is_empty():
			continue
		_pending = rest
		due.sort_custom(func(l, r): return l["seq"] < r["seq"])
		for e in due:
			for sc in e["cmds"]:
				e["rec"]["results"][sc["idx"]] = _submit(p, sc["cmd"])
			e["rec"]["applied_tick"] = x
			if e.get("human", false):
				trace.write_human(e["rec"])
				human_applied.emit(p, e["rec"]["commands"][0], e["rec"]["results"][0])


## The other seat's commands for tick `x`: submitted, recorded in the replay and traced like a human's.
func _apply_online(p: int, x: int, cmds: Array) -> void:
	var results: Array = []
	for c in cmds:
		results.append(_submit(p, c))
	var peer: Dictionary = agents[p]["cfg"].get("seat", {})
	var rec := {"type": "decision", "player": p, "tick": x, "apply_tick": x, "obs": {},
		"prompt_meta": {"model": str(peer.get("model", "")) if str(peer.get("model", "")) != "" else str(peer.get("type", "online")),
			"backend": "online", "system_hash": ""}, "thinking": "", "commands": cmds, "results": results,
		"latency_ms": 0, "cost_ticks": 0, "tokens": {}, "controller": "online"}
	var tc := _free_cost_meta("online")
	if not tc.is_empty():
		rec["thinking_cost"] = tc
	trace.write_human(rec)


## ctx.last_results: [{"cmd", "result"}] for the controller's previous decision (results are
## filled in place when its commands are applied; "pending" if not applied yet).
func _last_results(a: Dictionary) -> Array:
	var rec: Dictionary = a.get("last_rec", {})
	var out: Array = []
	var cmds: Array = rec.get("commands", [])
	var res: Array = rec.get("results", [])
	for i in range(mini(cmds.size(), res.size())):
		out.append({"cmd": cmds[i].duplicate(true), "result": res[i].duplicate(true)})
	return out


func _submit(p: int, cmd: Dictionary) -> Dictionary:
	var r: Variant = sim.submit(p, cmd, -1)
	var res: Dictionary = U.normalize(r) if r is Dictionary else {"ok": false, "error": "bad_result"}
	replay.record(int(sim.tick), p, cmd)
	if circuit != null:
		circuit.action(p, int(sim.tick), cmd, res)
	agents[p]["n_commands"] += 1
	if not res.get("ok", false):
		agents[p]["n_rejected"] += 1
	return res


## Player orders (docs/orders.md): give seat `p` a live order ("" clears it). Only a "coached" LLM seat takes orders.
## Returns {"ok": true, "tick"} or {"ok": false, "error"}. The order reaches the model on its next decision, and the
## seat is woken: from wait() now, or right after a call already in flight.
func submit_order(p: int, text: String) -> Dictionary:
	if p < 0 or p >= agents.size():
		return {"ok": false, "error": "bad_player"}
	var a: Dictionary = agents[p]
	var ctl: Variant = a["controller"]
	if a["orders_mode"] != "coached" or ctl == null or not ctl.has_method("set_order"):
		return {"ok": false, "error": "not_coached"}
	var t := int(sim.tick)
	if not ctl.set_order(text, t):
		return {"ok": false, "error": "rejected"}
	a["n_orders"] += 1
	if talk != null:
		talk.say("coach:%d" % p, p, "order", str(ctl.order_text), t, ctl.order_revision)
	if circuit != null:
		circuit.coached(p, t, text)
	if a["in_flight"]:
		a["wake"] = true
	else:
		a["ready_tick"] = mini(int(a["ready_tick"]), maxi(t, int(a["last_apply_tick"])))
	return {"ok": true, "tick": t}


## Config "orders" of coached seats: give each one when its tick comes.
func _scheduled_orders(x: int) -> void:
	for a in agents:
		var sched: Array = a["orders_sched"]
		while not sched.is_empty() and int(sched[0]["tick"]) <= x:
			submit_order(int(a["player"]), str(sched.pop_front()["text"]))


## UI path for human players: submit now (applied next step) and trace it.
func submit_human(p: int, cmd: Dictionary) -> Dictionary:
	var c := U.canon_cmd(cmd)
	if lockstep != null:
		return _queue_human(p, c)
	var r := _submit(p, c)
	var rec := {"type": "decision", "player": p, "tick": int(sim.tick), "apply_tick": int(sim.tick),
		"obs": {}, "prompt_meta": {"model": "human", "backend": "human", "system_hash": ""}, "thinking": "",
		"commands": [c], "results": [r], "latency_ms": 0, "cost_ticks": 0, "tokens": {}, "controller": "human"}
	var tc := _free_cost_meta("human")
	if not tc.is_empty():
		rec["thinking_cost"] = tc
	trace.write_human(rec)
	return r


## Online: a human command applies at the next free tick on both clients; its result comes with human_applied.
func _queue_human(p: int, c: Dictionary) -> Dictionary:
	if p != int(lockstep.seat):
		return {"ok": false, "error": "not_owner"}
	if finished:
		return {"ok": false, "error": "match_over"}
	var at: int = lockstep.next_free_tick()
	var rec := {"type": "decision", "player": p, "tick": int(sim.tick), "apply_tick": at,
		"obs": {}, "prompt_meta": {"model": "human", "backend": "human", "system_hash": ""}, "thinking": "",
		"commands": [c], "results": [{"ok": false, "error": "pending"}], "latency_ms": 0, "cost_ticks": 0, "tokens": {},
		"controller": "human"}
	var tc := _free_cost_meta("human")
	if not tc.is_empty():
		rec["thinking_cost"] = tc
	_pending.append({"apply_tick": at, "seq": _seq, "player": p, "cmds": [{"idx": 0, "cmd": c}], "rec": rec, "human": true})
	_seq += 1
	lockstep.queue(at, [c])
	return {"ok": true, "queued": true, "apply_tick": at}


func _collect_events() -> void:
	var evs: Variant = sim.events_since(_last_event_tick)
	if not (evs is Array):
		return
	var mx := _last_event_tick
	for e in evs:
		var et := int(e.get("tick", 0))
		if et <= _last_event_tick:
			continue
		mx = maxi(mx, et)
		if str(e.get("type", "")) == "death":
			var owner := int(e.get("owner", -1))
			if owner >= 0 and owner < _value_lost.size():
				_value_lost[owner] += int(_values.get(str(e.get("unit_type", "")), 0))
	_last_event_tick = mx


# ------------------------------------------------------------------ end
func finish() -> Dictionary:
	if finished:
		return summary
	finished = true
	for a in agents:
		a["gen"] += 1  # drop any in-flight realtime answers
	for e in _pending:
		for sc in e["cmds"]:
			e["rec"]["results"][sc["idx"]] = {"ok": false, "error": "not_applied"}
	_pending.clear()
	var w_sim: int = sim.winner()
	var w: int = w_sim
	if w == -1:
		w = agents.size()  # stopped at max_ticks without the sim deciding: draw
	var reason: Variant = _end_reason(w_sim)
	if w_sim == -1 and not forced_end.is_empty():   # online: ended off the board (docs/online.md)
		w = int(forced_end.get("winner", agents.size()))
		reason = str(forced_end.get("reason", ""))
	var ticks: int = sim.tick
	var wall := Time.get_ticks_msec() - _wall0
	var h: int = sim.state_hash()
	var per_player: Array = []
	for a in agents:
		var n: int = maxi(1, a["n_decisions"])
		var pp := {
			"controller": a["type"], "decisions": a["n_decisions"], "timeouts": a["n_timeouts"], "errors": a["n_errors"],
			"avg_latency_ms": float(a["sum_latency_ms"]) / n, "avg_cost_ticks": float(a["sum_cost_ticks"]) / n,
			"total_cost_ticks": a["sum_cost_ticks"], "commands": a["n_commands"],
			"rejected": a["n_rejected"], "dropped": a["n_dropped"],
		}
		if a["orders_mode"] != OrdersScript.DEFAULT_MODE:   # benchmark summaries keep their exact shape
			pp["orders_mode"] = a["orders_mode"]
			pp["orders"] = a["n_orders"]
		if thinking_cost["mode"] == "tokens":
			pp["thinking_tokens"] = a["sum_charged_tokens"]
		per_player.append(pp)
	var st: Variant = sim.stats()
	var end_extra := {"final_hash": h, "final_hash_hex": U.hex64(h), "players": per_player, "value_lost": _value_lost}
	if reason != null:
		end_extra["end_reason"] = reason
	if friction != "off":
		end_extra["friction"] = friction
	if thinking_cost["mode"] == "tokens":
		end_extra["thinking_cost"] = thinking_cost.duplicate()
	var scn_res := scenario_result()
	if not scn_res.is_empty():
		end_extra["scenario"] = scn_res
	var sides := {}
	if multi:
		sides = {"winners": range(agents.size()).filter(func(p): return w < agents.size() and sim.team_of(p) == sim.team_of(w)),
			"places": sim.places(), "teams": teams()}
		end_extra.merge(sides)
	trace.write_end(w, ticks, U.normalize(st) if st is Dictionary else {"raw": st}, wall,
		range(agents.size()).map(func(p): return _snapshot(p)), end_extra)
	trace.close()
	if talk != null:
		talk.close(ticks, end_extra["final_hash_hex"])
	var rep_extra := {"map_name": map_name}
	rep_extra.merge(sides)
	if friction != "off":
		rep_extra["friction"] = friction
	if thinking_cost["mode"] == "tokens":
		rep_extra["thinking_cost"] = thinking_cost.duplicate()
	replay.finish(config, h, ticks, w, rep_extra)
	if circuit != null:
		circuit.close(sides["winners"] if multi else ([w] if w < agents.size() else []), ticks, str(reason) if reason != null else "")
	summary = {
		"winner": w, "ticks": ticks, "wall_ms": wall, "trace": trace_path, "replay": replay_path,
		"match_id": match_id, "final_hash_hex": U.hex64(h), "returns": trace.returns,
		"time_mode": time_mode, "players": per_player, "fake_sim": Factory.uses_fake_sim(config),
		"ruleset": ruleset, "map": map_name,
	}
	summary.merge(sides)
	if mechs:
		summary["mechs"] = true
	if airships:
		summary["airships"] = true
	if pressure:
		summary["pressure"] = true
	if reason != null:
		summary["end_reason"] = reason
	if friction != "off":
		summary["friction"] = friction
	if thinking_cost["mode"] == "tokens":
		summary["thinking_cost"] = thinking_cost.duplicate()
	if not scn_res.is_empty():
		summary["scenario"] = scn_res
	match_finished.emit(summary)
	return summary


## True once seat p has left the match while others play on (docs/seats.md).
func is_out(p: int) -> bool:
	return multi and sim.out_since(p) >= 0


## Each seat's team, named by its lowest seat: [0, 0, 2, 2] is seats 0 and 1 against seats 2 and 3.
func teams() -> Array:
	return range(agents.size() if not agents.is_empty() else config["players"].size()).map(func(p): return sim.team_of(p))


## The scenario's result for seat 0 ({} for a normal match or a sim without scenarios).
func scenario_result() -> Dictionary:
	if sim == null or not sim.has_method("scenario_result"):
		return {}
	var r: Variant = sim.scenario_result()
	return r if r is Dictionary else {}


## spec-v2 §9: sim.win_reason() ("hq" | "elimination" | "mast" | "tick_cap" | ""), or null when the sim
## has no win_reason() yet (then no end_reason is recorded at all). If the runner stopped the match at
## max_ticks before the sim decided, the reason is "tick_cap"; a match finished early (UI quit) keeps "".
func _end_reason(w_sim: int) -> Variant:
	if not sim.has_method("win_reason"):
		return null
	var r := str(sim.win_reason())
	if r == "" and w_sim == -1 and int(sim.tick) >= max_ticks:
		r = "tick_cap"
	return r
