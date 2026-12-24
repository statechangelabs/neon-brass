extends RefCounted
## The tools a browser agent plays a seat with (#86, docs/webmcp.md), over one running match. No browser code here
## (that is webmcp_bridge.gd), so the same calls are tested headless (ai/tests/test_webmcp.gd).
##
##   var s := Session.new(); s.setup(runner)          # runner: a set-up MatchRunner
##   s.tool_defs()                                    # [{name, description, inputSchema, readOnly}]
##   s.call_tool(id, name, args)                      # answered through `replied(id, result)`, at once or later
##   s.poll() every frame                             # answers calls that were waiting for the next turn
##   s.close()                                        # match screen left: every waiting call is answered
##
## Everything an agent can read comes from the seat's own LlmController: the model seats' rules text and the text of
## the fog-of-war observation. Nothing else about the match is returned except the clock and the result.

signal replied(id: String, result: Dictionary)
## The agent asked for the game state for the first time (the match can start).
signal joined

const _Llm = preload("res://ai/llm_controller.gd")
const _Tools = preload("res://ai/tools.gd")

const PREFIX := "neonbrass_"
## Longest a call waits for the next turn; browsers and MCP clients give a tool about a minute.
const DEFAULT_WAIT_S := 20
const MAX_WAIT_S := 45

var runner: Object
## Player numbers (0, 1) played through these tools.
var seats: Array = []
var is_joined := false
## Set by the game screen: true while the match is not running (the player paused it).
var paused: Callable = Callable()
var closed := false

## Calls waiting for a turn: [{id, player, deadline_ms, extra}].
var _waiting: Array = []
## give_orders calls waiting for the runner's decision: player -> {id, turn, wait_s}.
var _sent: Dictionary = {}


func setup(p_runner: Object) -> void:
	runner = p_runner
	seats = []
	for a in runner.agents:
		if String(a.type) == "webmcp":
			seats.append(int(a.player))
	runner.decision_made.connect(_on_decision)


func client(p: int) -> RefCounted:
	return runner.agents[p].controller.client


func tool_defs() -> Array:
	var seat := {"type": "integer", "enum": [1, 2], "description": "Which player you are (1 or 2). Needed only when both seats are played through these tools."}
	var wait := {"type": "integer", "minimum": 0, "maximum": MAX_WAIT_S, "description": "Longest to wait for your next turn, in seconds (default %d)." % DEFAULT_WAIT_S}
	var defs: Array = [
		{"name": PREFIX + "how_to_play", "readOnly": true,
			"description": "Neon Brass, a real-time strategy game you play through these tools. Call this first: the rules and tactics, the commands you can give, and how a turn works. Does not start the match clock.",
			"inputSchema": {"type": "object", "properties": {"seat": seat}}},
		{"name": PREFIX + "get_state", "readOnly": true,
			"description": "Wait for your turn and return what your side can see (fog of war), the turn number and the time left to answer. The first call starts the match.",
			"inputSchema": {"type": "object", "properties": {"seat": seat, "wait_seconds": wait}}},
		{"name": PREFIX + "give_orders", "readOnly": false,
			"description": "Answer your open turn with commands, then wait for the next turn and return it. Commands that are not valid are listed with the reason.",
			"inputSchema": {"type": "object", "required": ["turn"], "properties": {
				"turn": {"type": "integer", "description": "The turn number from get_state."},
				"plan": {"type": "string", "description": "1-2 short sentences on what you are doing and why. Shown to spectators; your last few are shown back to you."},
				"commands": {"type": "array", "description": "Commands in order, e.g. {\"tool\":\"gather\",\"units\":[21,22],\"node\":55} or {\"tool\":\"wait\",\"ticks\":60}. how_to_play lists every command and its fields.",
					"items": {"type": "object", "required": ["tool"], "properties": {"tool": {"type": "string"}}}},
				"use": {"type": "array", "items": {"type": "integer"}, "description": "Numbers of ADVISOR suggestions in the state to issue as they are (only when the state lists ADVISOR)."},
				"seat": seat, "wait_seconds": wait}}},
		{"name": PREFIX + "match_status", "readOnly": true,
			"description": "The match clock, whether it is your turn, and the result once the match is over. Returns at once.",
			"inputSchema": {"type": "object", "properties": {"seat": seat}}},
	]
	return defs


func call_tool(id: String, name: String, args: Dictionary) -> void:
	var tool := name.trim_prefix(PREFIX)
	if closed:
		_reply(id, {"error": "this match was closed: start a new one in the game"})
		return
	var p := _seat_of(args)
	if p < 0:
		_reply(id, {"error": "both seats are played through these tools: pass seat (1 or 2)"})
		return
	var wait_s := clampi(int(args.get("wait_seconds", DEFAULT_WAIT_S)), 0, MAX_WAIT_S)
	match tool:
		"how_to_play":
			_reply(id, how_to_play(p))
		"match_status":
			_reply(id, status(p))
		"get_state":
			_join()
			_await_turn(id, p, wait_s, {})
		"give_orders":
			_join()
			_give_orders(id, p, args, wait_s)
		_:
			_reply(id, {"error": "unknown tool " + name})


## The bridge gave up on a call (the browser's side timed out).
func cancel_call(id: String) -> void:
	_waiting = _waiting.filter(func(w): return w.id != id)
	for p in _sent.keys():
		if _sent[p].id == id:
			_sent.erase(p)


func poll() -> void:
	if runner == null or _waiting.is_empty():
		return
	var now := Time.get_ticks_msec()
	var rest: Array = []
	var done: Array = []
	for w in _waiting:
		var c := client(w.player)
		var ready: bool = runner.finished or not c.pending.is_empty()
		if ready or now >= int(w.deadline_ms):
			done.append(w)
		else:
			rest.append(w)
	_waiting = rest
	for w in done:
		var out: Dictionary = w.extra
		out.merge(state(w.player))
		_reply(w.id, out)


func close() -> void:
	if closed:
		return
	closed = true
	for w in _waiting:
		_reply(w.id, {"error": "the match was closed"})
	for p in _sent:
		_reply(_sent[p].id, {"error": "the match was closed"})
	_waiting.clear()
	_sent.clear()


# ------------------------------------------------------------------ tools
func how_to_play(p: int) -> Dictionary:
	var a: Dictionary = runner.agents[p]
	var obs: Dictionary = runner.sim.observe(p)
	var faction := String(obs.get("faction", ""))
	# A throwaway seat with the same config builds the same system prompt, without touching the playing seat's turn.
	var twin: RefCounted = _Llm.new(p, a.cfg, faction, a.controller.client)
	var system := String(twin.build_messages(obs, {"max_ticks": runner.max_ticks})[0].content)
	var ruleset := String(twin._ruleset)
	var commands: Array = []
	for t in _Tools.openai_tools(PackedStringArray(), ruleset, bool(twin._mechs), obs.has("seats")):
		commands.append({"tool": t.function.name, "description": t.function.description, "fields": t.function.parameters})
	var limit := int(a.max_think_ms) / 1000
	var intro := PackedStringArray([
		"You are player %d, the %s. You play by the same rules as the language-model players: the text below is what they are given." % [p + 1, faction],
		"A turn: get_state returns the state; answer with give_orders(turn, plan, commands). Where the text below says PLAN line, pass `plan`; tool calls go in `commands` as {\"tool\": name, ...fields}; a USE line goes in `use`.",
		"The game keeps running while you think, and each turn must be answered within %d seconds or it passes with no orders. Answer at once, then keep calling: give_orders returns your next turn. Play until the result says the match is over." % limit,
		"Keep the game's browser tab visible: a hidden tab stops the game.",
	])
	return {"how_to_play": "\n".join(intro) + "\n\n" + system, "commands": commands, "seat": p + 1, "faction": faction,
		"ruleset": ruleset, "max_commands_per_turn": int(twin.max_commands), "seconds_per_turn": limit}


func status(p: int) -> Dictionary:
	var c := client(p)
	var tick := int(runner.sim.tick)
	var out := {"seat": p + 1, "faction": String(runner.config.players[p].get("faction", "")), "tick": tick,
		"clock": "%02d:%02d" % [tick / 1200, (tick / 20) % 60]}
	if runner.finished or runner.is_over():
		var w := int(runner.summary.get("winner", runner.sim.winner()))
		out["phase"] = "over"
		out["result"] = "you won" if w == p else ("you lost" if w == 1 - p else "draw or no result")
		var why := String(runner.summary.get("end_reason", ""))
		if why == "" and runner.sim.has_method("win_reason"):
			why = String(runner.sim.win_reason())
		if why != "":
			out["end_reason"] = why
		return out
	var is_paused: bool = paused.is_valid() and bool(paused.call())
	out["phase"] = "waiting_to_start" if not is_joined else ("paused" if is_paused else "playing")
	out["your_turn"] = not c.pending.is_empty()
	if not c.pending.is_empty():
		out["turn"] = int(c.pending.turn)
		out["seconds_left"] = snappedf(c.ms_left() / 1000.0, 0.1)
	return out


func state(p: int) -> Dictionary:
	var out := status(p)
	var c := client(p)
	if out.phase == "over":
		return out
	if c.pending.is_empty():
		out["next"] = "No turn yet: call get_state again."
	else:
		out["state"] = String(c.pending.user)
	return out


func _give_orders(id: String, p: int, args: Dictionary, wait_s: int) -> void:
	if runner.finished:
		_reply(id, status(p))
		return
	var raw: Variant = args.get("commands", [])
	var use: Variant = args.get("use", [])
	if not (raw is Array) or not (use is Array) or not (typeof(args.get("turn")) in [TYPE_INT, TYPE_FLOAT]):
		_reply(id, {"error": "give_orders takes turn (integer), plan (string), commands (array) and use (array of integers)"})
		return
	var calls: Array = []
	var bad: Array = []
	for cmd in raw:
		if not (cmd is Dictionary) or String(cmd.get("tool", cmd.get("name", ""))) == "":
			bad.append(cmd)
			continue
		var fields: Dictionary = cmd.arguments.duplicate() if cmd.get("arguments") is Dictionary else cmd.duplicate()
		fields.erase("tool")
		fields.erase("name")
		calls.append({"name": String(cmd.get("tool", cmd.get("name", ""))), "arguments": _ints(fields)})
	if not bad.is_empty():
		_reply(id, {"error": "each command is an object with a \"tool\" field; the turn is still open", "not_commands": bad})
		return
	var text := PackedStringArray()
	var plan := String(args.get("plan", "")).replace("\n", " ").left(400)
	if plan != "":
		text.append("PLAN: " + plan)
	if not use.is_empty():
		text.append("USE " + ",".join(PackedStringArray(use.map(func(n): return str(int(n))))))
	var turn := int(args.turn)
	var err: String = client(p).submit(turn, "\n".join(text), calls)
	if err != "":
		var out := {"error": err}
		out.merge(status(p))
		_reply(id, out)
		return
	_sent[p] = {"id": id, "turn": turn, "wait_s": wait_s}


## The runner took the seat's decision: report what became of the orders, then wait for the next turn.
func _on_decision(p: int, info: Dictionary) -> void:
	if not _sent.has(p):
		return
	var s: Dictionary = _sent[p]
	_sent.erase(p)
	var raw: Dictionary = runner.agents[p].last_rec.get("raw", {})
	var rejected: Array = []
	for r in raw.get("rejected", []):
		rejected.append({"command": r.raw, "error": r.error, "detail": r.detail})
	var accepted := {"turn": s.turn, "accepted": info.get("commands", []), "rejected": rejected,
		"think_ticks": int(info.get("cost_ticks", 0))}
	if int(raw.get("dropped", 0)) > 0:
		accepted["dropped_over_limit"] = int(raw.dropped)
	if not raw.get("repairs", []).is_empty():
		accepted["repaired"] = raw.repairs
	accepted["note"] = "Accepted commands are checked against the game when they apply: the next state's \"Last turn\" line says which the game refused."
	_waiting.append({"id": s.id, "player": p, "deadline_ms": Time.get_ticks_msec() + int(s.wait_s) * 1000,
		"extra": {"orders": accepted}})


# ------------------------------------------------------------------ helpers
func _await_turn(id: String, p: int, wait_s: int, extra: Dictionary) -> void:
	if runner.finished or not client(p).pending.is_empty() or wait_s <= 0:
		var out := extra.duplicate()
		out.merge(state(p))
		_reply(id, out)
		return
	_waiting.append({"id": id, "player": p, "deadline_ms": Time.get_ticks_msec() + wait_s * 1000, "extra": extra})


func _join() -> void:
	if not is_joined:
		is_joined = true
		joined.emit()


## -1 when the seat must be named and was not.
func _seat_of(args: Dictionary) -> int:
	if seats.size() == 1:
		return seats[0]
	var p := int(args.get("seat", 0)) - 1
	return p if p in seats else -1


func _reply(id: String, result: Dictionary) -> void:
	replied.emit(id, result)


## JSON numbers arrive as floats: whole ones become ints again (ids, ticks, tiles), as the model clients' parsers give.
static func _ints(v: Variant) -> Variant:
	match typeof(v):
		TYPE_FLOAT:
			return int(v) if v == floorf(v) else v
		TYPE_ARRAY:
			return (v as Array).map(func(x): return _ints(x))
		TYPE_DICTIONARY:
			var d := {}
			for k in v:
				d[k] = _ints(v[k])
			return d
	return v
