extends SceneTree
## Headless online client (docs/online.md, #74): plays one seat of an online match through a real match server,
## with the same OnlineClient, OnlineMatch and MatchRunner the game uses, and prints JSON lines. Used by
## harness/tests/test_online.py, which runs two of these against a local copy of the server.
##
##   godot --headless --path game -s res://runner/online_cli.gd -- --server=ws://127.0.0.1:8799 --create [opts]
##   ... --join=<CODE> | --join-file=<path with the code> | --quick
## Options:
##   --p=<controller>          this seat (runner/cli.gd shorthand or JSON; default scripted:normal)
##   --faction=hackers|suits   default hackers
##   --seed= --speed= --input-delay= --max-ticks= --ruleset= --map=   the rules (--create only)
##   --seats=3|4 [--teams=2v2] how many play (--create only, docs/seats.md)
##   --code-file=<path>        --create: write the match code there once the server gives it
##   --out=<dir>               trace and replay folder (default traces/online, recordings/online)
##   --drop-at=<tick> [--offline-secs=<s>]   drop the connection at that tick, stay offline that long, reconnect
##   --leave-at=<tick>         leave (forfeit) at that tick
##   --frames=<path>           write every frame this client sent, one per line
##   --timeout=<s>             give up after this long (default 300)
## Lines printed: {"event": "code"|"start"|"result"|"error", ...}. Exit code 0 when a result was printed.

const OnlineMatchScript := preload("res://runner/online_match.gd")
const MatchRunnerScript := preload("res://runner/match_runner.gd")
const Cli := preload("res://runner/cli.gd")
const U := preload("res://runner/rutil.gd")

var opts := {}
var client: OnlineClient
var me := {}
var _t0 := 0
var _last_dbg := 0


func _initialize() -> void:
	_main.call_deferred()


func _emit(obj: Dictionary) -> void:
	print(JSON.stringify(obj, "", false))


func _main() -> void:
	opts = Cli.parse(OS.get_cmdline_user_args())
	_t0 = Time.get_ticks_msec()
	var ccfg := Cli.controller_from_shorthand(str(opts.get("p", "scripted:normal")))
	var faction := str(opts.get("faction", "hackers"))
	me = {"faction": faction, "controller": ccfg}
	client = OnlineClient.new()
	client.server = str(opts.get("server", ""))
	client.log_frames = opts.has("frames")
	root.add_child(client)
	var seat := OnlineClient.seat_summary(faction, ccfg, "test client")
	var failure := {}
	client.failed.connect(func(err, msg): failure.merge({"error": err, "message": msg}))
	client.lobby.connect(func(state, info):
		if state == "waiting":
			_emit({"event": "code", "code": info.code})
			if opts.has("code-file"):
				var f := FileAccess.open(str(opts["code-file"]), FileAccess.WRITE)
				f.store_string(str(info.code))
				f.close())
	if opts.has("create"):
		var rules := {"ruleset": str(opts.get("ruleset", MatchSetup.DEFAULT_RULESET)), "speed": float(opts.get("speed", 1.0)),
			"input_delay": int(opts.get("input-delay", 5)), "max_ticks": int(opts.get("max-ticks", 72000))}
		if opts.has("seed"):
			rules["seed"] = int(opts.seed)
		if opts.has("map"):
			rules["map"] = str(opts.map)
		if opts.has("seats"):
			rules["seats"] = int(opts.seats)
		if opts.has("teams"):
			rules["teams"] = str(opts.teams)
		client.create(seat, rules)
	elif opts.has("quick"):
		client.quick(seat)
	else:
		var code := str(opts.get("join", ""))
		if opts.has("join-file"):
			while code == "" and not _timed_out():
				if FileAccess.file_exists(str(opts["join-file"])):
					code = FileAccess.get_file_as_string(str(opts["join-file"])).strip_edges()
				await process_frame
		client.join(code, seat)
	while client.state != "playing" and failure.is_empty() and not _timed_out():
		await process_frame
	if not failure.is_empty():
		_finish({"event": "error"}.merged(failure), 0)
		return
	if client.state != "playing":
		_finish({"event": "error", "error": "timeout", "message": "no match started", "state": client.state}, 1)
		return
	await _play()


func _timed_out() -> bool:
	return Time.get_ticks_msec() - _t0 > int(float(opts.get("timeout", 300)) * 1000.0)


func _play() -> void:
	var out := str(opts.get("out", ""))
	var tag := "online_%s_p%d" % [client.code, client.seat]
	var base := {
		"trace_path": (out.path_join(tag + ".jsonl")) if out != "" else "traces/online/%s.jsonl" % tag,
		"replay_path": (out.path_join(tag + ".replay.json")) if out != "" else "recordings/online/%s.replay.json" % tag,
		"headless": true,
	}
	var cfg: Dictionary = OnlineMatchScript.match_config(client.start_msg, me, base)
	var runner = MatchRunnerScript.new()
	var err: String = runner.setup(cfg)
	if err != "":
		client.leave()
		_finish({"event": "error", "error": "setup", "message": err}, 1)
		return
	var om = OnlineMatchScript.new()
	om.attach(runner, client)
	if opts.has("debug"):
		client.connection_changed.connect(func(st, secs): _emit({"event": "debug", "connection": st, "secs": secs, "tick": int(runner.sim.tick), "close": [client.last_close_code, client.last_close_reason]}))
		client.peer_changed.connect(func(st, g, p): _emit({"event": "debug", "peer": st, "seat": p, "grace_ms": g, "tick": int(runner.sim.tick)}))
	_emit({"event": "start", "code": client.code, "seat": client.seat, "rules": client.start_msg.get("rules", {}),
		"seats": client.start_msg.get("seats", [])})
	var drop_at := int(opts.get("drop-at", -1))
	var leave_at := int(opts.get("leave-at", -1))
	var dropped := false
	var drops := 0
	var max_wait := 0.0
	var last := Time.get_ticks_usec()
	while not om.is_over() and not _timed_out():
		var now := Time.get_ticks_usec()
		await runner.advance_realtime((now - last) / 1000000.0)
		last = now
		if runner.is_over() and not runner.finished:
			runner.finish()   # on the board: OnlineMatch reports the end to the server
		om.poll()
		max_wait = maxf(max_wait, om.waiting_secs())
		if opts.has("debug") and Time.get_ticks_msec() - _last_dbg > 1000:
			_last_dbg = Time.get_ticks_msec()
			_emit({"event": "debug", "tick": int(runner.sim.tick), "horizon": om.lockstep.horizon, "peer_upto": om.lockstep.peer_upto,
				"recv": om.lockstep.batches_received, "sent": client._sent.size(), "state": client.state, "open": client.is_connected_now(),
				"accum": runner._rt_accum})
		var t := int(runner.sim.tick)
		if drop_at >= 0 and not dropped and t >= drop_at:
			dropped = true
			drops += 1
			client.drop_for_test(int(float(opts.get("offline-secs", 0)) * 1000.0))
		if leave_at >= 0 and t >= leave_at:
			om.leave()
			break
		await process_frame
	if not om.is_over():
		om.leave()
		_finish({"event": "error", "error": "timeout", "message": "the match did not end", "tick": int(runner.sim.tick)}, 1)
		return
	# Wait for the server's verdict (both reports compared), unless this client already left or lost the link.
	var until := Time.get_ticks_msec() + 20000
	while client.state == "playing" and Time.get_ticks_msec() < until:
		await process_frame
	var s: Dictionary = runner.summary
	_finish({"event": "result", "seat": client.seat, "code": client.code, "winner": int(om.result.get("winner", 2)),
		"reason": str(om.result.get("reason", "")), "off_board": bool(om.result.get("off_board", false)),
		"message": str(om.result.get("message", "")), "ticks": int(s.get("ticks", 0)),
		"final_hash_hex": str(s.get("final_hash_hex", "")), "trace": str(s.get("trace", "")), "replay": str(s.get("replay", "")),
		"server_end": client.end_msg, "drops": drops, "max_wait_secs": snappedf(max_wait, 0.01),
		"cmds_sent": int(om.lockstep.cmds_sent), "cmds_received": int(om.lockstep.cmds_received)}, 0)


func _finish(obj: Dictionary, code: int) -> void:
	if opts.has("frames") and client != null:
		var f := FileAccess.open(str(opts["frames"]), FileAccess.WRITE)
		if f != null:
			for fr in client.sent_frames:
				f.store_line(str(fr))
			f.close()
	_emit(obj)
	quit(code)
