extends RefCounted
## One online match (docs/online.md, #74): binds a MatchRunner to an OnlineClient through runner/online_lockstep.gd.
## Used by the rendered game (ui/match_driver.gd) and the headless test client (runner/online_cli.gd) alike.
##
##   var cfg := OnlineMatch.match_config(client.start_msg, my_player, base)   # the config this client plays
##   runner.setup(cfg) ...; om.attach(runner, client)                          # before the first tick
##   om.poll() every frame; om.leave() to forfeit; `over` fires once when the match is over either way.

const LockstepScript := preload("res://runner/online_lockstep.gd")
const U := preload("res://runner/rutil.gd")

## The match is over: on the board (both clients saw the same end) or off it (forfeit, disconnect, desync, abort).
## winner: a seat, or the number of seats for no result. reason: the sim's end reason, or forfeit | disconnect | desync | aborted | ...
signal over(winner: int, reason: String, info: Dictionary)

var client: Node
var runner: Object
var lockstep: RefCounted
var seat := 0
var peer_seat: Dictionary = {}   # the other player's seat summary from the server (of three or four: the next seat's)
var seats: Array = []            # every seat's summary
var peer_away: bool:             # somebody the match still needs has lost their connection
	get: return not away_seats().is_empty()
var _away_until := {}            # seat -> when their time to come back is over (ms)
var reconnecting := false
var _stall_since := 0
var _done := false
var _reported := false
var result: Dictionary = {}      # {winner, reason, message, agree?} once over


## The config this client plays: every field the Sim reads comes from the server's start message, so both clients'
## sims are identical; this seat's controller is `me.controller`, the other seat is {"type": "online", "seat": ...}.
## `base` supplies the rest (trace and replay paths, "headless").
static func match_config(start: Dictionary, me: Dictionary, base: Dictionary) -> Dictionary:
	var rules: Dictionary = U.normalize(start.get("rules", {}))
	var infos: Array = start.get("seats", [{}, {}])
	var you := int(start.get("you", 0))
	var cfg := base.duplicate(true)
	cfg.erase("false_reports")
	for k in ["ruleset", "map", "friction", "mechs", "scenario", "rules", "dev_fakes"]:
		cfg.erase(k)
	cfg["seed"] = int(rules.get("seed", 0))
	cfg["max_ticks"] = int(rules.get("max_ticks", 72000))
	cfg["speed"] = float(rules.get("speed", 1.0))
	cfg["time_mode"] = "realtime"
	cfg["fixed_latency_ticks"] = 0
	if str(rules.get("ruleset", "v1")) == "v2":
		cfg["ruleset"] = "v2"
		if rules.has("map"):
			cfg["map"] = str(rules.map)
		if rules.has("friction"):
			cfg["friction"] = str(rules.friction)
		if bool(rules.get("mechs", false)):
			cfg["mechs"] = true
	else:
		cfg["map"] = str(rules.get("map", "res://data/maps/district_one.json"))
	var teams: Array = ["a", "a", "b", "b"] if str(rules.get("teams", "")) == "2v2" else []
	var players: Array = []
	for p in maxi(2, infos.size()):
		var info: Dictionary = infos[p] if p < infos.size() and infos[p] is Dictionary else {}
		var ctl: Dictionary
		if p == you:
			ctl = (me.get("controller", {"type": "human"}) as Dictionary).duplicate(true)
		else:
			ctl = {"type": "online", "seat": info.duplicate()}
		players.append({"faction": str(info.get("faction", "hackers" if p % 2 == 0 else "suits")), "controller": ctl})
		if p < teams.size():
			players[p]["team"] = teams[p]
	cfg["players"] = players
	cfg["online"] = {"code": str(start.get("code", "")), "mode": str(start.get("mode", "")), "seat": you,
		"input_delay": int(rules.get("input_delay", 5)), "proto": 1}
	return cfg


func attach(p_runner: Object, p_client: Node) -> void:
	runner = p_runner
	client = p_client
	var start: Dictionary = client.start_msg
	seat = int(start.get("you", 0))
	seats = start.get("seats", [])
	peer_seat = seats[(seat + 1) % seats.size()] if seats.size() >= 2 else {}
	lockstep = LockstepScript.new()
	lockstep.setup(seat, int(runner.config.get("online", {}).get("input_delay", 5)), func(msg): client.send_input(msg), maxi(2, seats.size()))
	lockstep.desync.connect(_on_desync)
	runner.lockstep = lockstep
	runner.match_finished.connect(_on_finished)
	client.input_received.connect(_on_input)
	client.peer_changed.connect(_on_peer)
	client.connection_changed.connect(_on_connection)
	client.ended.connect(_on_server_end)
	# Tick 0's hash goes out with the first batch: two different builds or maps show up before anyone moves.
	lockstep.record_hash(0, U.hex64(runner.sim.state_hash()))
	# The first promise (ticks 0..delay) goes out now: neither client can step tick 0 before the other's arrives.
	lockstep.commit(int(runner.sim.tick))
	client.release_input()
	if client.state == "ended" and not client.end_msg.is_empty():   # the server ended it during setup
		_on_server_end(str(client.end_msg.get("reason", "")), int(client.end_msg.get("winner", -1)), client.end_msg)


## Call every frame: tracks how long the match has been waiting for the other seat.
func poll() -> void:
	if runner == null or _done:
		return
	if lockstep.can_step(int(runner.sim.tick)) or runner.is_over():
		_stall_since = 0
	elif _stall_since == 0:
		_stall_since = Time.get_ticks_msec()


## Seconds the match has been waiting for the other seat's orders (0 when it is not waiting).
func waiting_secs() -> float:
	return (Time.get_ticks_msec() - _stall_since) / 1000.0 if _stall_since > 0 else 0.0


## The other seats that have lost their connection and are still in the match, in order.
func away_seats() -> Array:
	var out: Array = _away_until.keys().filter(func(p): return not runner.is_out(p))
	out.sort()
	return out


## The other seats whose orders for the next tick are missing.
func waiting_for() -> Array:
	return lockstep.waiting_for(int(runner.sim.tick))


## Seconds left for the other player to reconnect (0 when they are connected); of several, for the last of them.
func peer_secs_left() -> float:
	return maxf(0.0, away_seats().reduce(func(a, p): return maxf(a, (int(_away_until[p]) - Time.get_ticks_msec()) / 1000.0), 0.0))


func is_over() -> bool:
	return _done


## Leave the match now: the other player wins by forfeit.
func leave() -> void:
	if _done:
		return
	client.leave()
	# of three or four the others play on, so this side alone knows no winner
	_end_off_board(1 - seat if seats.size() <= 2 else seats.size(), "forfeit", "You left the match.")


func _on_input(msg: Dictionary) -> void:
	if _done:
		return
	var err: String = lockstep.receive(msg)
	if err != "":
		client.report_desync(int(runner.sim.tick))
		_end_off_board(maxi(2, seats.size()), "desync", "The other client broke the protocol: %s." % err)


func _on_desync(tick: int, mine: String, theirs: String) -> void:
	if _done:
		return
	client.report_desync(tick)
	var msg := "The two games diverged at tick %d (state %s here, %s there)." % [tick, mine.left(8), theirs.left(8)]
	if tick == 0 and seats.size() > 2:
		msg = "The games start from different states: is everybody on the same version (%s here)?" % str(OnlineClient.seat_summary("", {}).version)
	elif tick == 0:
		msg = "The two games start from different states: are both players on the same version (%s here, %s there)?" % [
			str(OnlineClient.seat_summary("", {}).version), str(peer_seat.get("version", "?"))]
	_end_off_board(maxi(2, seats.size()), "desync", msg)


func _on_peer(state: String, grace_ms: int, p: int) -> void:
	if state == "left":
		_away_until[p] = Time.get_ticks_msec() + grace_ms
	else:
		_away_until.erase(p)


func _on_connection(state: String, _secs: float) -> void:
	reconnecting = state == "reconnecting"


## The server ended the match (both reports in, a forfeit, a disconnect, a desync, an abort).
func _on_server_end(reason: String, winner: int, msg: Dictionary) -> void:
	if reason == "finished" and runner != null and runner.finished:
		result["agree"] = bool(msg.get("agree", false))
		return
	if _done:
		return
	var w := winner if winner >= 0 and winner < maxi(2, seats.size()) else maxi(2, seats.size())
	var text := ""
	match reason:
		"forfeit":
			text = "Your opponent left the match." if w == seat else "You left the match."
		"disconnect":
			text = "Your opponent lost their connection and did not come back in time." if w == seat else "You were disconnected for too long."
		"connection_lost":
			text = str(msg.get("message", "Lost the connection to the match server."))
			reason = "disconnect"
		"desync":
			text = "The two games diverged, so the match has no result."
		"server restarted":
			text = "The match server was restarted in the middle of this match, so it has no result."
		"finished":
			text = "The match server recorded the end before this game reached it."
		_:
			text = "The match server ended the match (%s)." % reason
	_end_off_board(w, reason, text)


func _end_off_board(winner: int, reason: String, text: String) -> void:
	if _done:
		return
	_done = true
	result = {"winner": winner, "reason": reason, "message": text, "off_board": true}
	if runner != null and not runner.finished:
		runner.forced_end = {"winner": winner, "reason": reason}
		runner.finish()
	over.emit(winner, reason, result)


## The runner finished: on the board, report it so the server can compare both clients' ends.
func _on_finished(summary: Dictionary) -> void:
	if not runner.forced_end.is_empty():
		return
	if not _reported:
		_reported = true
		client.send_over(int(summary.get("ticks", 0)), int(summary.get("winner", maxi(2, seats.size()))), str(summary.get("final_hash_hex", "")))
	if _done:
		return
	_done = true
	result = {"winner": int(summary.get("winner", maxi(2, seats.size()))), "reason": str(summary.get("end_reason", "")), "message": "", "off_board": false}
	over.emit(result.winner, result.reason, result)
