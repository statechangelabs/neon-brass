extends RefCounted
## Deterministic lockstep for online matches (docs/online.md, #74).
##
## Both clients run the whole Sim. A seat's commands are stamped with the tick they apply at, which is always past
## every tick that seat has already promised the other client, and sent to it. A client steps tick X only once the
## other seat has promised all its commands up to X (`peer_upto` >= X), so both sims submit the same commands at the
## same ticks in the same order (seat 0's, then seat 1's and so on, each in the order its owner sent them) and stay
## identical. With three or four players it waits for every other seat; batches then carry their sender's seat ("s").
##
## Each client commits `delay` ticks ahead of the tick it is about to step (its horizon), so a human click or a model's
## answer applies about delay * 50 ms after it is made, and the other client has that long to receive it before it has
## to wait. State hashes go along every HASH_EVERY ticks so a divergence is caught and reported, not played on.
##
## Transport-agnostic: `send` gets each outgoing batch {"t": "in", "u": horizon, "c": [[tick, cmd], ...], "k"?: [[tick,
## hash]]}; feed the other seat's batches to receive(), in the order they were sent.

const U := preload("res://runner/rutil.gd")

const SEND_EVERY := 2      # ticks between batches when there is nothing new to send (10 a second at 1x)
const HASH_EVERY := 200    # ticks between state-hash checks (10 s at 1x); tick 0 is checked too

signal desync(tick: int, mine: String, theirs: String)

var seat := 0
var delay := 5
var send: Callable
var horizon := -1          # every own command for a tick <= horizon has been queued for sending
var peer_upto := -1        # every other seat has sent everything it will do for ticks <= peer_upto
var cmds_sent := 0
var cmds_received := 0
var batches_received := 0
var error := ""            # a protocol violation by the other side ("" while fine)

const FOREVER := 1 << 40
var _left := {}            # seats out of the match: nobody waits for them any more, and their orders are not played

var _remote := {}          # seat -> {tick -> Array of that seat's commands for it, in arrival order}
var _upto := {}            # other seat -> how far it has promised
var _out: Array = []       # [[tick, cmd]] waiting for the next batch
var _hash_out: Array = []  # [[tick, hex]] waiting for the next batch
var _sent_upto := -1
var _mine := {}            # tick -> own state hash (hex), until the other side's arrives
var _theirs := {}          # tick -> [their state hashes not compared yet]


func setup(p_seat: int, p_delay: int, p_send: Callable, n_seats: int = 2) -> void:
	seat = p_seat
	for p in n_seats:
		if p != seat:
			_upto[p] = -1
			_remote[p] = {}
	delay = maxi(1, p_delay)
	send = p_send


## May tick `x` be stepped? Only once the other seat's commands for it are all here.
func can_step(x: int) -> bool:
	return peer_upto >= x


## The first tick a command made now can apply at.
func next_free_tick() -> int:
	return horizon + 1


## Seat p is out (docs/seats.md). The sim says so on every machine at the same tick, so all stop waiting there.
func seat_out(p: int) -> void:
	if p == seat or _left.has(p):
		return
	_left[p] = true
	_remote[p].clear()
	_upto[p] = FOREVER
	peer_upto = _upto.values().min()


## Own commands (canonical §5 dicts) that apply at `tick` (>= next_free_tick()); they go out with the next batch.
func queue(tick: int, cmds: Array) -> void:
	tick = maxi(tick, next_free_tick())
	for c in cmds:
		_out.append([tick, c])
		cmds_sent += 1


## Before stepping tick `x`: promise everything up to x + delay and send a batch when there is something new.
func commit(x: int) -> void:
	horizon = maxi(horizon, x + delay)
	if not _out.is_empty() or not _hash_out.is_empty() or horizon - _sent_upto >= SEND_EVERY:
		flush()


## While waiting for the other seat: send any promise not sent yet, so neither side waits on the other's batching.
func idle() -> void:
	if horizon > _sent_upto:
		flush()


func flush() -> void:
	if not send.is_valid():
		return
	var msg := {"t": "in", "u": horizon, "c": _out}
	if not _hash_out.is_empty():
		msg["k"] = _hash_out
	_out = []
	_hash_out = []
	_sent_upto = horizon
	send.call(msg)


## The other seat's batch. Returns "" or a description of what was wrong with it (then error is set too).
func receive(msg: Dictionary) -> String:
	batches_received += 1
	var from := int(msg.get("s", 1 - seat))
	if not _upto.has(from):
		error = "a batch from seat %d, which is not another seat of this match" % from
		return error
	var cs: Variant = msg.get("c", [])
	if cs is Array and not _left.has(from):
		for e in cs:
			if not (e is Array) or e.size() != 2 or not (e[1] is Dictionary):
				continue
			var t := int(e[0])
			if t <= int(_upto[from]):
				error = "a command for tick %d arrived after that tick was promised complete" % t
				return error
			if not _remote[from].has(t):
				_remote[from][t] = []
			_remote[from][t].append(U.canon_cmd(e[1]))
			cmds_received += 1
	_upto[from] = maxi(int(_upto[from]), int(msg.get("u", -1)))
	peer_upto = _upto.values().min()
	var ks: Variant = msg.get("k", [])
	if ks is Array:
		for k in ks:
			if k is Array and k.size() == 2:
				var t := int(k[0])
				if not _theirs.has(t):
					_theirs[t] = []
				_theirs[t].append(str(k[1]))
				_check(t)
	return ""


## Seat p's commands for tick `x`, in the order they were sent (removed from the queue).
func take(x: int, p: int) -> Array:
	var a: Array = _remote[p].get(x, [])
	_remote[p].erase(x)
	return a


## The other seats the match is waiting for before tick `x` can be stepped.
func waiting_for(x: int) -> Array:
	return _upto.keys().filter(func(p): return int(_upto[p]) < x)


## Own state hash after stepping to `tick` (or at tick 0 before the first step).
func record_hash(tick: int, hex: String) -> void:
	_mine[tick] = hex
	_hash_out.append([tick, hex])
	_check(tick)


func wants_hash(tick: int) -> bool:
	return tick % HASH_EVERY == 0


func _check(tick: int) -> void:
	if not (_mine.has(tick) and _theirs.has(tick)):
		return
	var a: String = _mine[tick]
	var theirs: Array = _theirs[tick]
	_theirs.erase(tick)
	if _upto.size() == 1:
		_mine.erase(tick)
	else:   # the others' arrive one by one; an old one is no longer needed
		for t in _mine.keys():
			if t < tick - 20 * HASH_EVERY:
				_mine.erase(t)
	for b in theirs:
		if a != b:
			desync.emit(tick, a, b)
			return


## How far the other seat is behind what this client wants to step next (0 when not waiting).
func waiting_ticks(x: int) -> int:
	return maxi(0, x - peer_upto)
