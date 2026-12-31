class_name OnlineClient
extends Node
## The game's side of the match server (docs/online.md, #74). One WebSocket at a time, polled in _process, so the
## node must be in the tree. Three ways in:
##   create(seat, rules)   a new match code to share; waits for the other player
##   join(code, seat)      the second seat of a code's match
##   quick(seat)           the quick-match queue; the server pairs the first two waiting
## Then `started` fires with the server's start message (rules, both seat summaries, this client's seat), and the
## match runs: send_input() carries this seat's lockstep batches, `input_received` the other seat's, in order. If the
## connection drops mid-match the client reconnects with its seat ticket and the server replays what it missed;
## the other player gets `grace_ms` to come back before the server ends the match in this player's favour.
##
## What is sent: the seat summary from seat_summary() (faction, seat type, a label, the model's name, the game
## version), the creator's rules, lockstep batches (commands and state hashes), pings and the end report. Never a
## controller config, a key, a URL, a prompt or a trace.

signal lobby(state: String, info: Dictionary)          # connecting | waiting {code, expires_ms} | peer_joined | peer_left | searching {waiting}
signal started(msg: Dictionary)
signal input_received(msg: Dictionary)
signal peer_changed(state: String, grace_ms: int, seat: int)   # left | back | gone
signal connection_changed(state: String, secs_left: float)   # ok | reconnecting
signal ended(reason: String, winner: int, msg: Dictionary)
signal failed(error: String, message: String)

## A match of three or four (docs/online.md) uses the same calls: rules.seats says how many, frames then carry their
## sender's seat ("s"), and whoever leaves is taken out by a surrender the server adds to their frames.
const PROTO := 1
const MAX_SEATS := 4       # said to the server when connecting: a game that does not say it can play two
const CONFIG_PATH := "res://data/online.json"
const PING_MS := 2000
const CONNECT_TIMEOUT_MS := 10000
const RECONNECT_EVERY_MS := 1500
const RECONNECT_MARGIN_MS := 5000
const SEAT_KEYS := ["faction", "type", "label", "model", "version"]

var server := ""
var mode := ""             # create | join | quick
var code := ""
var seat := -1
var ticket := ""
var state := "idle"        # idle | connecting | lobby | searching | playing | ended
var start_msg: Dictionary = {}
var rtt_ms := -1
var grace_ms := 30000
var seat_info: Dictionary = {}
var rules: Dictionary = {}
var end_msg: Dictionary = {}
## Test hook (runner/online_cli.gd): keep a copy of every frame this client sends.
var log_frames := false
var sent_frames: Array = []
## Test hook: no reconnect attempts before this Time.get_ticks_msec() (a longer outage than the grace window).
var test_offline_until := 0
var last_close_code := 0
var last_close_reason := ""

var _ws: WebSocketPeer = null
var _bot_script: GDScript   # keep the loaded script in Godot's resource cache until the bot takes its first turn
var _open := false
var _opened_at := 0
var _sent: Array = []      # outgoing "in" frames, for resending after a reconnect
var _have := {}            # other seat -> its "in" frames delivered so far
var _holding := true       # "in" frames wait in _held until release_input() (OnlineMatch.attach is listening)
var _held: Array = []
var _last_ping := 0
var _reconnect_until := 0
var _next_reconnect := 0
var _closing_on_purpose := false


## The default server: $NB_ONLINE_SERVER, else res://data/online.json "server".
static func default_server() -> String:
	var env := OS.get_environment("NB_ONLINE_SERVER")
	if env != "":
		return env
	if FileAccess.file_exists(CONFIG_PATH):
		var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(CONFIG_PATH))
		if d is Dictionary:
			return str(d.get("server", ""))
	return ""


## What the other player learns about a seat: its faction and a short description. Built from a whitelist, so a
## controller's key, key env var, base URL or prompt never leave this machine.
static func seat_summary(faction: String, ccfg: Dictionary, label: String = "") -> Dictionary:
	var t := str(ccfg.get("type", "human"))
	var model := str(ccfg.get("model", ""))
	if t == "scripted":
		model = str(ccfg.get("level", "normal"))
	if ccfg.has("profile"):
		model = str(ccfg.profile)
	if t == "webmcp":   # a model seat to the other player (and to the server's list of seat types)
		t = "llm"
		model = "agent (WebMCP)"
	var ver := "v0.1"
	var sha := preload("res://runner/rutil.gd").git_sha()
	if sha != "" and sha != "unknown":
		ver += " " + sha.left(7)
	return {"faction": faction, "type": t, "label": label.left(60), "model": model.left(80), "version": ver}


func create(p_seat: Dictionary, p_rules: Dictionary) -> void:
	mode = "create"
	_prepare_seat(p_seat, p_rules.get("ruleset", "v2") != "v1")
	rules = p_rules.duplicate(true)
	_connect_to("/v1/create")


func join(p_code: String, p_seat: Dictionary) -> void:
	mode = "join"
	_prepare_seat(p_seat)
	code = p_code.strip_edges().to_upper().replace("-", "").replace(" ", "")
	_connect_to("/v1/join/" + code.uri_encode())


func quick(p_seat: Dictionary) -> void:
	mode = "quick"
	_prepare_seat(p_seat)
	_connect_to("/v1/quick")


## Loading the Depth bot on tick zero can exhaust the other player's initial input buffer.
## A code join learns the rules only when the game starts, so prepare for Depth in that case too.
func _prepare_seat(s: Dictionary, may_play_depth := true) -> void:
	seat_info = {}
	for k in SEAT_KEYS:
		if s.has(k):
			seat_info[k] = str(s[k])
	_bot_script = null
	if may_play_depth and seat_info.get("type") == "scripted":
		_bot_script = ScriptedBot.depth_script(seat_info.get("model") == "warlord")


## Stop waiting in the lobby or the queue (no match was started).
func cancel() -> void:
	if state in ["lobby", "connecting"] and mode != "quick":
		_send_obj({"t": "leave"})
	elif state == "searching":
		_send_obj({"t": "cancel"})
	_close_now()
	state = "idle"


## Leave a running match: the server gives the other player the win (forfeit).
## The match is attached (OnlineMatch.attach): deliver the other seat's frames that arrived before, then the rest as
## they come. Until then they wait, so none is lost between `started` and the runner's setup.
func release_input() -> void:
	_holding = false
	var held := _held
	_held = []
	for m in held:
		input_received.emit(m)


func leave() -> void:
	if state == "playing":
		_send_obj({"t": "leave"})
	_close_now()
	state = "ended"


func send_input(msg: Dictionary) -> void:
	msg["n"] = _sent.size()
	var txt := JSON.stringify(msg)
	_sent.append(txt)
	_send_text(txt)


## The match ended on this client's board: the server compares both reports.
func send_over(tick: int, winner: int, hash_hex: String) -> void:
	_send_obj({"t": "over", "tick": tick, "winner": winner, "hash": hash_hex})


func report_desync(tick: int) -> void:
	_send_obj({"t": "desync", "tick": tick})


## Test hook: drop the connection the way a network failure would (the client then reconnects on its own).
func drop_for_test(offline_ms: int = 0) -> void:
	test_offline_until = Time.get_ticks_msec() + offline_ms
	if _ws != null:
		_ws.close(4999, "test drop")


func n_seats() -> int:
	return maxi(2, (start_msg.get("seats", []) as Array).size())


func is_connected_now() -> bool:
	return _ws != null and _open


func reconnect_secs_left() -> float:
	return maxf(0.0, (_reconnect_until - Time.get_ticks_msec()) / 1000.0) if _reconnect_until > 0 else 0.0


# ------------------------------------------------------------------ socket
func _url(path: String) -> String:
	var base := server if server != "" else default_server()
	base = base.strip_edges().trim_suffix("/")
	if base.begins_with("https://"):
		base = "wss://" + base.substr(8)
	elif base.begins_with("http://"):
		base = "ws://" + base.substr(7)
	elif not (base.begins_with("ws://") or base.begins_with("wss://")):
		base = "wss://" + base
	return "%s%s%sproto=%d&seats=%d" % [base, path, "&" if "?" in path else "?", PROTO, MAX_SEATS]


func _connect_to(path: String) -> void:
	_close_now()
	if server == "" and default_server() == "":
		state = "ended"
		failed.emit("no_server", "No match server is set: add one in res://data/online.json or $NB_ONLINE_SERVER.")
		return
	state = "connecting" if state != "playing" else state
	_ws = WebSocketPeer.new()
	_ws.inbound_buffer_size = 1 << 20
	_ws.outbound_buffer_size = 1 << 20
	_ws.max_queued_packets = 16384
	_open = false
	_opened_at = Time.get_ticks_msec()
	_closing_on_purpose = false
	var url := _url(path)
	var err := _ws.connect_to_url(url)
	if err != OK:
		_ws = null
		_lost("Can't open a connection to %s (%s)." % [url.get_slice("?", 0), error_string(err)])
		return
	if state == "connecting":
		lobby.emit("connecting", {"server": url.get_slice("?", 0)})


func _close_now() -> void:
	if _ws != null:
		_closing_on_purpose = true
		_ws.poll()
		_ws.close(1000, "bye")
		_ws.poll()
	_ws = null
	_open = false


func _send_obj(obj: Dictionary) -> void:
	_send_text(JSON.stringify(obj))


func _send_text(txt: String) -> void:
	if log_frames:
		sent_frames.append(txt)
	if _ws != null and _open:
		_ws.send_text(txt)


## Closing the game is leaving the match: the others need not wait for somebody who will not come back.
func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST and state == "playing":
		leave()


func _process(_delta: float) -> void:
	var now := Time.get_ticks_msec()
	if _ws == null:
		if _reconnect_until > 0:
			if now < test_offline_until:
				pass
			elif now >= _reconnect_until:
				_reconnect_until = 0
				_finish("connection_lost", 1 - seat if n_seats() == 2 else -1, {"message": "Lost the connection to the match server and could not get back in time."})
			elif now >= _next_reconnect:
				_next_reconnect = now + RECONNECT_EVERY_MS
				_connect_to("/v1/room/%s?ticket=%s" % [code, ticket])
		return
	_ws.poll()
	var st := _ws.get_ready_state()
	if st == WebSocketPeer.STATE_OPEN and not _open:
		_open = true
		_last_ping = now
	# Read what arrived before looking at the state: the server's last words ("end", "error") come right before
	# it closes, and are still queued when the socket already reports closed.
	while _ws != null and _ws.get_available_packet_count() > 0:
		_on_text(_ws.get_packet().get_string_from_utf8())
	if _ws == null:
		return
	st = _ws.get_ready_state()
	if st == WebSocketPeer.STATE_OPEN:
		if now - _last_ping >= PING_MS:
			_last_ping = now
			_send_obj({"t": "ping", "ts": now})
	elif st == WebSocketPeer.STATE_CLOSED:
		var why := _ws.get_close_reason()
		last_close_code = _ws.get_close_code()
		last_close_reason = why
		_ws = null
		_open = false
		if why.begins_with("{"):
			# WebSocketPeer drops frames still queued when the close arrives, so the server repeats its last message
			# ("end", "error", "matched") in the close reason.
			_on_text(why)
			if state == "ended" or _ws != null:
				return
		_on_closed(why)
	elif st == WebSocketPeer.STATE_CONNECTING and now - _opened_at > CONNECT_TIMEOUT_MS:
		_ws = null
		_on_closed("timeout")


func _on_closed(why: String) -> void:
	if _closing_on_purpose or state in ["ended", "idle"]:
		return
	if state == "playing":
		if _reconnect_until == 0:
			_reconnect_until = Time.get_ticks_msec() + grace_ms + RECONNECT_MARGIN_MS
			_next_reconnect = Time.get_ticks_msec() + 300
		connection_changed.emit("reconnecting", reconnect_secs_left())
		return
	if state == "connecting" and _reconnect_until == 0:
		_lost("Can't reach the match server (%s)." % (why if why != "" else "no answer"))
		return
	_lost("Lost the connection to the match server.")


func _lost(message: String) -> void:
	if state == "playing":
		return
	state = "ended"
	failed.emit("connection", message)


## How long the connection has been down (0 while it is not).
func _away_ms() -> int:
	return 0 if _reconnect_until == 0 else maxi(0, Time.get_ticks_msec() - (_reconnect_until - grace_ms - RECONNECT_MARGIN_MS))


func _finish(reason: String, winner: int, msg: Dictionary) -> void:
	if state == "ended" and not end_msg.is_empty():
		return
	state = "ended"
	_reconnect_until = 0
	end_msg = msg.duplicate()
	end_msg["reason"] = reason
	end_msg["winner"] = winner
	_close_now()
	ended.emit(reason, winner, end_msg)


func _on_text(txt: String) -> void:
	var m: Variant = JSON.parse_string(txt)
	if not (m is Dictionary):
		return
	match str(m.get("t", "")):
		"welcome":
			seat = int(m.get("seat", -1))
			code = str(m.get("code", code))
			ticket = str(m.get("ticket", ticket))
			grace_ms = int(m.get("grace_ms", grace_ms))
			if str(m.get("state", "")) == "playing":
				# Back after a drop: resend what the server did not get, ask for what this client missed.
				_reconnect_until = 0
				for t in _sent.slice(int(m.get("got", 0))):
					_send_text(t)
				_send_obj({"t": "hello", "proto": PROTO, "seat": seat_info, "have": _have if n_seats() > 2 else int(_have.get(1 - seat, 0))})
				connection_changed.emit("ok", 0.0)
				return
			state = "lobby"
			var hello := {"t": "hello", "proto": PROTO, "seat": seat_info, "have": 0}
			if mode == "create":
				hello["rules"] = rules
			_send_obj(hello)
			if mode == "create":
				lobby.emit("waiting", {"code": code, "expires_ms": int(m.get("expires_ms", 0)), "seats": int(rules.get("seats", 2))})
			elif bool(m.get("peer", false)):
				lobby.emit("peer_joined", {"code": code})
			elif int(m.get("seats", 2)) > 2:
				lobby.emit("joined_some", {"code": code, "seats": int(m.seats), "filled": int(m.get("filled", 1))})
		"peer":
			var ps := str(m.get("state", ""))
			var info := {"code": code, "seats": int(m.get("seats", 2)), "filled": int(m.get("filled", 2)), "seat": int(m.get("seat", 1 - seat))}
			if ps in ["joined", "left_lobby"] and int(info.filled) < int(info.seats):
				lobby.emit("joined_some", info)
			elif ps == "joined":
				lobby.emit("peer_joined", {"code": code})
			elif ps == "left_lobby":
				lobby.emit("peer_left", {"code": code})
			else:
				peer_changed.emit(ps, int(m.get("grace_ms", 0)), int(info.seat))
		"start":
			start_msg = m
			seat = int(m.get("you", seat))
			state = "playing"
			started.emit(m)
		"resume":
			var away: Array = (m.get("away", [1 - seat] if bool(m.get("peer_away", false)) else []) as Array).map(func(p): return int(p))
			for p in n_seats():
				if p != seat:
					peer_changed.emit("left" if p in away else "back", grace_ms, p)
		"in":
			var n := int(m.get("n", -1))
			var from := int(m.get("s", 1 - seat))
			if n < int(_have.get(from, 0)):
				return   # already delivered before a reconnect
			_have[from] = int(_have.get(from, 0)) + 1
			if _holding:
				_held.append(m)
			else:
				input_received.emit(m)
		"pong":
			rtt_ms = Time.get_ticks_msec() - int(m.get("ts", 0))
		"searching":
			state = "searching"
			lobby.emit("searching", {"waiting": int(m.get("waiting", 0))})
		"matched":
			code = str(m.get("code", ""))
			ticket = str(m.get("ticket", ""))
			seat = int(m.get("seat", -1))
			lobby.emit("matched", {"code": code})
			_connect_to("/v1/room/%s?ticket=%s" % [code, ticket])
		"end" when state in ["lobby", "searching", "connecting"]:   # it never started: whoever waits has to hear of it
			var gone := str(m.get("reason", ""))
			_closing_on_purpose = true
			state = "ended"
			failed.emit(gone, {"cancelled": "The player who made this match has left it.", "expired": "The code ran out before everybody was here. Make a new one."}.get(
				gone, "The match server closed this match (%s)." % gone))
		"end":
			_finish(str(m.get("reason", "")), int(m.get("winner", -1)), m)
		"error":
			var err := str(m.get("error", "error"))
			var msg := str(m.get("message", err))
			# A match server from before three and four says it so; or it has already cleared the match away. Whoever was away for
			# less than the time everybody has cannot have lost by it.
			if state == "playing" and (err == "server_restarted" or (err == "match_over" and _away_ms() < grace_ms)):
				_finish("server restarted", -1, {"message": msg, "error": err})
			elif state == "playing":
				_finish("connection_lost", 1 - seat if n_seats() == 2 else -1, {"message": msg, "error": err})
			else:
				_closing_on_purpose = true
				state = "ended"
				failed.emit(err, msg)
