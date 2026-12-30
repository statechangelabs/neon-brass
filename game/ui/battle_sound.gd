extends Node
## The new battle sounds, behind a switch (docs/sound.md). AudioManager owns one of these while the switch is on and hands it
## every world sound that ui/sound_set.json knows; everything else keeps the old path.
##
## What it does that the old path does not: it places a sound by where it is on the screen, muffles what is off it, never plays
## the same take twice running, spreads the shots of one tick over that tick, and holds each kind of sound to a few voices, so
## that a fight of four sides stays a fight and not a wall of noise. Voices and warnings have a bus of their own, and the battle
## steps back under them.
##
## Time is counted in frame deltas, not by the wall clock, so a film made with Movie Maker sounds like the match did.

const Lens := preload("res://render/lens.gd")
const SET := "res://ui/sound_set.json"
const VOICES := 24
const TICK_S := 0.05            # one sim tick: the shots of a tick arrive together and are spread over it
const LATE_S := 0.14            # a sound that would start later than this is dropped: it would no longer fit the picture
const CROWD_S := 0.25
const EDGE_DB := -3.0           # at the edge of the screen, against its middle
const OFF_DB := -16.0           # one more half screen further out
const FAR_EDGE := 1.15          # from here on through the muffled bus
const CENTRE_DB := 6.02          # AudioStreamPlayer2D gives each side half of a sound in the middle
const SIGNAL_IDS := ["voice.", "sfx.alert", "sfx.alarm", "sfx.steam_whistle"]

## Events and weapons that only the new set has a sound for: airships and the Breakers. [event, unit type, faction or "", id]
const OWN := [
	["hit", "airship", "", "sfx.bomb_hit"], ["ignite", "", "", "sfx.airship_ignite"],
	["fall", "", "", "sfx.airship_fall"], ["crash", "", "", "sfx.airship_crash"], ["rise", "", "", "sfx.rise"], ["settle", "", "", "sfx.settle"], ["flare", "", "", "sfx.flare"],
	["shot", "infantry", "breakers", "sfx.torch"], ["shot", "antiarmor", "breakers", "sfx.shears"], ["shot", "tank", "breakers", "sfx.crusher"],
	["shot", "siege", "breakers", "sfx.slinger"], ["grab", "", "", "sfx.grab"], ["seat_out", "", "", "sfx.seat_out"],
	["red", "", "", "sfx.valve_red"], ["burst", "", "", "sfx.valve_burst"],
]
const LOOP_FADE := 40.0         # dB per second
const LOOP_STALE_S := 0.5       # no new picture for this long (paused, match over): the loops fall silent

var sounds: Dictionary = {}
var loops: Dictionary = {}
var trims: Dictionary = {}       # old sounds that stay in use, and how much quieter (dB) they are beside the new ones
var groups: Dictionary = {}
var stats: Dictionary = {}      # AudioManager's: played / throttled
var log_on := false

var _voices: Array[AudioStreamPlayer2D] = []
var _streams: Dictionary = {}   # id -> Array[AudioStream]
var _bag: Dictionary = {}       # id -> indexes still to play
var _last: Dictionary = {}      # id -> index played last
var _next_at: Dictionary = {}   # id -> earliest time of the next start
var _recent: Dictionary = {}    # group -> start times
var _queue: Array = []
var _beds: Dictionary = {}      # "loop id:entity id" -> {"player", "want"}
var _seen_at := -1.0
var _clock := 0.0
var _rng := RandomNumberGenerator.new()

## --sound-set=<file>: another table for one run, to compare two mixes.
static func read_set() -> Dictionary:
	var path := SET
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--sound-set="):
			path = a.substr(12)
	var d = JSON.parse_string(FileAccess.get_file_as_string(path)) if FileAccess.file_exists(path) else null
	return d if d is Dictionary else {}

static func is_signal(id: String) -> bool:
	return SIGNAL_IDS.any(func(p): return id.begins_with(p))

func _ready() -> void:
	name = "BattleSound"
	_rng.randomize()
	var d := read_set()
	groups = d.get("groups", {})
	trims = d.get("trims", {})
	for id in d.get("sounds", {}):
		var e: Dictionary = d.sounds[id]
		var list: Array = []
		for f in e.get("files", []):
			var p := _path(d, str(f))
			if ResourceLoader.exists(p):
				list.append(load(p))
		if not list.is_empty():     # no file: the id keeps its old sound
			sounds[id] = e
			_streams[id] = list
	for id in d.get("loops", {}):
		var p := _path(d, str(d.loops[id].file))
		if ResourceLoader.exists(p):
			var s: AudioStream = load(p).duplicate()
			s.loop = true
			loops[id] = d.loops[id]
			_streams[id] = [s]
	_make_buses()
	for b in ["Battle", "Front"]:
		AudioServer.set_bus_volume_db(AudioServer.get_bus_index(b), float(d.get("level", 0.0)))
	for i in VOICES:
		_voices.append(_player())

## A file of the set's folder, or one from elsewhere with its whole path.
static func _path(d: Dictionary, f: String) -> String:
	return f if f.begins_with("res://") else str(d.get("folder", "")) + f

func _player() -> AudioStreamPlayer2D:
	var p := AudioStreamPlayer2D.new()
	p.bus = "Battle"
	p.attenuation = 0.0001      # level is set here, from the screen; the node only pans
	p.max_distance = 1000000.0
	p.panning_strength = 2.0      # the project setting halves it: this makes about 10 dB between the ears at the edge of the screen
	add_child(p)
	return p

## The sound of an event that the old set has no word for, or "" (then AudioManager.event_sfx decides).
func own_id(ev: Dictionary, faction: String) -> String:
	var type := "fall" if ev.has("fall_ticks") else str(ev.get("type", ""))     # an airship, or a building shot down in the air
	for o in OWN:
		if type == o[0] and (o[1] == "" or ev.get("unit_type") == o[1]) and (o[2] == "" or faction == o[2]) and sounds.has(o[3]):
			return o[3]
	return ""

## Engines, fires and saws that run as long as their unit is seen. Called with every new picture of the match.
func on_view(entities: Array, focus: Vector2, dist: float, factions: Array) -> void:
	_seen_at = _clock
	var size := get_viewport().get_visible_rect().size
	var type_of := {}
	for e in entities:
		type_of[int(e.get("id", -1))] = str(e.get("type", ""))
	var wanted := {}
	for id in loops:
		var spec: Dictionary = loops[id]
		var near: Array = []
		for e in entities:
			var owner := int(e.get("owner", -1))
			if (spec.type != "" and str(e.get("type", "")) != spec.type) or (spec.has("faction") and (owner < 0 or owner >= factions.size() or factions[owner] != spec.faction)):
				continue
			if (spec.has("flag") and not bool(e.get(spec.flag, false))) or (spec.has("state") and e.get("state") != spec.state):
				continue
			if spec.has("over") and float(e.get(spec.over[0], 0.0)) < float(spec.over[1]):     # hot enough to be heard (docs/pressure.md)
				continue
			if spec.has("at") and type_of.get(int(e.get("target", -1)), "") != spec.at:
				continue
			var p := on_screen(Vector2(float(e.get("x", 0)), float(e.get("y", 0))), focus, dist, size.x / maxf(size.y, 1.0))
			var vol := level_at(p, dist, float(spec.get("reach", 0.8)))
			if vol != -INF:
				near.append({"key": "%s:%d" % [id, int(e.get("id", -1))], "id": id, "x": p.x,
					"vol": vol + float(spec.get("gain", -18)) + (float(spec.get("moving_gain", 0)) if e.get("state") == "moving" else 0.0)})
		near.sort_custom(func(a, b): return a.vol > b.vol)
		for n in near.slice(0, int(spec.get("max", 2))):
			wanted[n.key] = n
	for key in _beds:
		_beds[key].want = wanted.get(key, {}).get("vol", -80.0)
	for key in wanted:
		if not _beds.has(key):
			var pl := _player()
			pl.stream = _streams[wanted[key].id][0]
			pl.volume_db = -50.0
			pl.pitch_scale = float(loops[wanted[key].id].get("pitch", 1.0)) * _rng.randf_range(0.97, 1.03)
			pl.position = _pan(wanted[key].x)
			pl.play(_rng.randf() * pl.stream.get_length())     # two engines of one kind must not run in step
			_beds[key] = {"player": pl, "want": wanted[key].vol}
		_beds[key].player.position = _pan(wanted[key].x)

func _run_beds(delta: float) -> void:
	for key in _beds.keys():
		var b: Dictionary = _beds[key]
		var want: float = b.want + CENTRE_DB if _clock - _seen_at < LOOP_STALE_S else -80.0
		b.player.volume_db = move_toward(b.player.volume_db, want, LOOP_FADE * delta)
		if want < -70.0 and b.player.volume_db < -55.0:
			b.player.queue_free()
			_beds.erase(key)

## Left and right follow the screen, not all the way to one ear.
func _pan(x: float) -> Vector2:
	var size := get_viewport().get_visible_rect().size
	return get_viewport().canvas_transform.affine_inverse() * (Vector2(clampf(x, -1.0, 1.0) + 1.0, 1.0) * 0.5 * size)

func has(id: String) -> bool:
	return sounds.has(id)

## All of them run into SFX, so the player's volume slider rules them. Signals carries voices and warnings, Front the sounds that
## need room ("front" in the table); compressors on Battle listen to both. BattleBack is farther down the street.
func _make_buses() -> void:
	for b in [["Battle", "SFX"], ["BattleFar", "Battle"], ["BattleBack", "Battle"], ["Front", "SFX"], ["Signals", "SFX"]]:
		if AudioServer.get_bus_index(b[0]) >= 0:
			continue
		AudioServer.add_bus()
		var i := AudioServer.bus_count - 1
		AudioServer.set_bus_name(i, b[0])
		AudioServer.set_bus_send(i, b[1])
		if b[0] == "Battle":
			var under := AudioEffectCompressor.new()
			under.sidechain = "Signals"
			under.threshold = -34.0
			under.ratio = 4.0
			under.mix = 0.55            # the rest passes untouched, so the battle steps back by 7 dB and is never muted
			under.attack_us = 8000.0
			under.release_ms = 300.0
			AudioServer.add_bus_effect(i, under)
			var room := AudioEffectCompressor.new()
			room.sidechain = "Front"
			room.threshold = -36.0
			room.ratio = 4.0
			room.attack_us = 3000.0
			room.release_ms = 180.0
			room.mix = 0.4              # at most 4.5 dB
			AudioServer.add_bus_effect(i, room)
			var glue := AudioEffectCompressor.new()
			glue.threshold = -16.0
			glue.ratio = 1.3            # Godot counts what is over the threshold twice: this is about 2 to 1
			glue.attack_us = 4000.0
			glue.release_ms = 160.0
			AudioServer.add_bus_effect(i, glue)
		elif b[0] == "BattleBack":
			var air := AudioEffectLowPassFilter.new()
			air.cutoff_hz = 3200.0
			air.resonance = 0.3
			AudioServer.add_bus_effect(i, air)
			var street := AudioEffectReverb.new()
			street.room_size = 0.35
			street.damping = 0.7
			street.spread = 1.0
			street.hipass = 0.2
			street.dry = 0.85
			street.wet = 0.22
			AudioServer.add_bus_effect(i, street)
		elif b[0] == "BattleFar":
			var lp := AudioEffectLowPassFilter.new()
			lp.cutoff_hz = 1400.0
			lp.resonance = 0.4
			AudioServer.add_bus_effect(i, lp)

## Where a tile lies on the screen: x and y are -1..1 inside it. Worked out from the camera's zoom and lens, so it needs no
## rendered frame.
static func on_screen(tile: Vector2, focus: Vector2, dist: float, aspect: float) -> Vector2:
	var half_h := dist * Lens.DIST_K * tan(deg_to_rad(Lens.FOV * 0.5))
	var d := tile - focus
	return Vector2(d.x / maxf(half_h * aspect, 0.1), d.y / maxf(half_h / sin(deg_to_rad(62.0)), 0.1))

## Level in dB for a place on the screen, or -INF when it is out of earshot. `reach`: how many half screens beyond the edge the
## sound still carries.
static func level_at(p: Vector2, dist: float, reach: float) -> float:
	var edge := maxf(absf(p.x), absf(p.y))
	if edge > 1.0 + reach:
		return -INF
	var g := EDGE_DB * minf(edge, 1.0) + (OFF_DB * (edge - 1.0) / maxf(reach, 0.01) if edge > 1.0 else 0.0)
	return g + clampf(-10.0 * log(dist / 22.0) / log(10.0), -5.0, 1.5)     # further out is quieter

## who: the unit it comes from. With "spread" in the table each unit keeps a voice of its own: a pitch, a place a little left or right
## of the true one, and some stand farther back. Units of one troop stand so close on the screen that their shots would all be one.
func play(id: String, tile: Vector2, focus: Vector2, dist: float, who: int = -1) -> void:
	var e: Dictionary = sounds[id]
	var size := get_viewport().get_visible_rect().size
	var p := on_screen(tile, focus, dist, size.x / maxf(size.y, 1.0))
	var vol := level_at(p, dist, float(e.get("reach", 0.8)))
	if vol == -INF:
		return
	var every := float(e.get("every_ms", 0)) / 1000.0
	var due := maxf(_clock + _rng.randf() * TICK_S, float(_next_at.get(id, 0.0)))
	if due > _clock + LATE_S:
		stats.throttled = int(stats.get("throttled", 0)) + 1
		return
	_next_at[id] = due + every
	# a warning of this set stands beside the battle and is not placed in it; only voices make the battle step back
	var q := {"id": id, "due": due, "vol": vol + float(e.get("gain", 0.0)), "x": p.x, "semis": 0.0, "bus": "SFX" if is_signal(id) else ("Front" if bool(e.get("front", false)) else "Battle")}
	var spread := float(e.get("spread", 0.0))
	if spread > 0.0 and who >= 0:
		var own := RandomNumberGenerator.new()
		own.seed = who * 7919 + 13
		q.x += spread * own.randf_range(-0.6, 0.6)
		q.semis = spread * own.randf_range(-2.0, 2.0)
		if own.randf() < 0.45:
			q.bus = "BattleBack"
			q.vol -= 2.0
	if maxf(absf(p.x), absf(p.y)) > FAR_EDGE and not is_signal(id):
		q.bus = "BattleFar"
	_queue.append(q)

func _process(delta: float) -> void:
	_clock += delta
	_run_beds(delta)
	if _queue.is_empty():
		return
	var due_now := _queue.filter(func(q): return q.due <= _clock)
	_queue = _queue.filter(func(q): return q.due > _clock)
	due_now.sort_custom(func(a, b): return a.vol > b.vol)     # the nearest first, so that limits cut the farthest
	for q in due_now:
		_start(q)

func _start(q: Dictionary) -> void:
	var id: String = q.id
	var e: Dictionary = sounds[id]
	var group := str(e.get("group", ""))
	# a crowd of one kind gets quieter one by one: twice as many shots are louder, but not twice as loud
	var rec: Array = _recent.get(group, []).filter(func(t): return _clock - t < CROWD_S)
	var vol: float = q.vol - 2.0 * log(1.0 + rec.size()) / log(2.0) + _rng.randf_range(-1.0, 1.0) * float(e.get("level_var", 1.5))
	var v := _voice(id, group, vol, int(e.get("max", 4)), int((groups.get(group, {}) as Dictionary).get("max", 6)))
	if v == null:
		stats.throttled = int(stats.get("throttled", 0)) + 1
		return
	rec.append(_clock)
	_recent[group] = rec
	for w in _voices:     # the crash ends the fall, also when the match runs faster than the sound
		if w != v and w.playing and w.get_meta("id", "") == e.get("ends", "-"):
			w.stop()
	var k := _take(id)
	v.stream = _streams[id][k]
	v.bus = q.bus
	v.volume_db = vol + CENTRE_DB
	v.set_meta("vol", vol)
	v.pitch_scale = float(e.get("pitch", 1.0)) * pow(2.0, (float(q.semis) + _rng.randf_range(-1.0, 1.0) * float(e.get("pitch_semis", 1.0))) / 12.0)
	v.position = _pan(q.x)
	v.set_meta("id", id)
	v.set_meta("group", group)
	v.set_meta("at", _clock)
	v.play()
	stats.played[id] = int(stats.played.get(id, 0)) + 1
	if log_on:
		print("[sfx] %.3f %s#%d %.1f dB x=%.2f%s" % [_clock, id, k, vol, q.x, "" if q.bus == "Battle" else " " + str(q.bus)])

## A free voice; or, when the kind is at its limit, the one of that kind that matters least by now, if it matters less than the new
## one. null: the new one is dropped.
func _voice(id: String, group: String, vol: float, max_id: int, max_group: int) -> AudioStreamPlayer2D:
	var of_id: Array = []
	var of_group: Array = []
	var busy: Array = []
	var idle: AudioStreamPlayer2D = null
	for v in _voices:
		if not v.playing:
			idle = v
			continue
		busy.append(v)
		if v.get_meta("group", "") == group:
			of_group.append(v)
			if v.get_meta("id", "") == id:
				of_id.append(v)
	var from: Array = of_id if of_id.size() >= max_id else (of_group if of_group.size() >= max_group else ([] if idle else busy))
	if from.is_empty():
		return idle
	var least: AudioStreamPlayer2D = null
	var least_vol := INF
	for v in from:
		var now_vol: float = float(v.get_meta("vol", 0.0)) - 20.0 * (_clock - float(v.get_meta("at", 0.0)))     # its tail has been dying away since
		if now_vol < least_vol:
			least_vol = now_vol
			least = v
	return least if least_vol < vol - 3.0 else null

## The next take of a sound: all of them once in random order, then again, never the same one twice running.
func _take(id: String) -> int:
	var n: int = _streams[id].size()
	var bag: Array = _bag.get(id, [])
	if bag.is_empty():
		bag = range(n)
		for i in range(n - 1, 0, -1):
			var j := _rng.randi_range(0, i)
			var t = bag[i]
			bag[i] = bag[j]
			bag[j] = t
		if n > 1 and bag[n - 1] == int(_last.get(id, -1)):
			bag.push_front(bag.pop_back())
	var k: int = bag.pop_back()
	_bag[id] = bag
	_last[id] = k
	return k
