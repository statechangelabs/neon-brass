extends SceneTree
## DEV: the new battle sounds (docs/sound.md) without ears: the switch, the files, the limits, the placing.
##   godot --headless --path game -s res://ui/dev/sound_test.gd
## Prints one JSON line {"sound_test": "pass"|"fail", ...}; exit 1 on a failure.

const Battle := preload("res://ui/battle_sound.gd")
var bad: Array = []
var n := 0

func ok(cond: bool, what: String) -> void:
	n += 1
	if not cond:
		bad.append(what)

func _initialize() -> void:
	var set_: Dictionary = Battle.read_set()
	var log_text := FileAccess.get_file_as_string(ProjectSettings.globalize_path("res://").path_join("../ASSETS.md"))
	for id in set_.sounds:
		var e: Dictionary = set_.sounds[id]
		ok(set_.groups.has(e.get("group", "")), id + ": unknown group")
		ok(not Art.entry(id).is_empty() or Battle.OWN.any(func(o): return o[3] == id), id + ": not a sound the game asks for")
		for f in e.files:
			var p: String = str(set_.folder) + str(f)
			var s = load(p) if ResourceLoader.exists(p) else null
			ok(s is AudioStream and not s.loop, p + ": missing or looping")
		var row := ""
		for line in log_text.split("\n"):
			if line.begins_with("| `audio/sfx/neon_brass_generated/"):
				row += line
		ok(row.contains(str(e.files[0]).rsplit("_", true, 1)[0] + "_*"), id + ": no row in ASSETS.md")

	# where a sound lies, and how loud that makes it
	var mid := Battle.on_screen(Vector2(30, 30), Vector2(30, 30), 22.0, 16.0 / 9.0)
	var right := Battle.on_screen(Vector2(38, 30), Vector2(30, 30), 22.0, 16.0 / 9.0)
	ok(mid.is_zero_approx() and right.x > 0.4 and right.x < 0.7, "on_screen: 8 tiles right at zoom 22 is about half way to the edge: " + str(right))
	ok(Battle.level_at(mid, 22.0, 0.6) > Battle.level_at(Vector2(1, 0), 22.0, 0.6), "the edge must be quieter than the middle")
	ok(Battle.level_at(Vector2(1, 0), 22.0, 0.6) > Battle.level_at(Vector2(1.4, 0), 22.0, 0.6), "off the screen must be quieter still")
	ok(Battle.level_at(Vector2(1.7, 0), 22.0, 0.6) == -INF, "out of reach must be silent")
	ok(Battle.level_at(mid, 60.0, 0.6) < Battle.level_at(mid, 22.0, 0.6), "zoomed out must be quieter")

	AudioManager.install(root)
	await process_frame
	await process_frame
	var am = AudioManager._inst
	AudioManager.use_new_sounds(false)
	await process_frame
	ok(am._battle == null, "switched off, there must be no new mixer")
	AudioManager.use_new_sounds(true)
	await process_frame
	await process_frame
	var b = am._battle
	ok(b != null and b.sounds.size() == set_.sounds.size(), "switched on, every sound of the set must load")
	ok(AudioServer.get_bus_send(AudioServer.get_bus_index("Battle")) == &"SFX", "the battle must run through SFX, where the volume slider is")

	# the mixer itself, with a steady noise: level in the middle, side, and how far the battle steps back under a voice
	var noise := _noise()
	var alone := AudioStreamPlayer.new()
	alone.stream = noise
	alone.bus = "SFX"
	root.add_child(alone)
	alone.play()
	var plain: Vector2 = await _level("SFX") - Vector2.ONE * AudioServer.get_bus_volume_db(AudioServer.get_bus_index("SFX"))
	alone.stop()
	var v0: AudioStreamPlayer2D = b._voices[0]
	v0.stream = noise
	v0.volume_db = Battle.CENTRE_DB
	v0.position = root.get_visible_rect().size * 0.5
	v0.play()
	var middle: Vector2 = await _level("Battle")
	v0.position.x = 0.0
	var left: Vector2 = await _level("Battle")
	v0.position.x = root.get_visible_rect().size.x * 0.5
	alone.bus = "Signals"
	alone.volume_db = 6.0
	alone.play()
	var under: Vector2 = await _level("Battle")
	var lift := Vector2.ONE * AudioServer.get_bus_volume_db(AudioServer.get_bus_index("Battle"))
	middle -= lift
	left -= lift
	under -= lift
	alone.queue_free()
	v0.stop()
	v0.stream = null
	ok(absf(middle.x - plain.x) < 2.0 and absf(middle.x - middle.y) < 0.5, "the middle of the screen must be as loud as a plain player: %s, %s" % [middle, plain])
	ok(left.x - left.y > 6.0 and left.x - left.y < 14.0, "the left edge: %s" % left)
	ok(middle.x - under.x > 4.0 and middle.x - under.x < 9.0, "under a voice the battle steps back by about 7 dB: %s, %s" % [middle, under])
	var mix := {"plain": plain, "middle": middle, "left": left, "under_voice": under}

	# rain: heard while a match says it rains, softly; less of it is quieter; the switch works at once; a match that is gone takes it along
	AudioManager.use_rain(true)
	var amb := AudioServer.get_bus_index("Ambience")
	var amb_db := AudioServer.get_bus_volume_db(amb)
	am._set_ambience([])
	AudioManager.set_volume("Ambience", 0.2)
	ok(am._rain.is_empty(), "no match says it rains, and yet it is heard")
	await _rains(1.0, 2.6)
	ok(am._rain.size() == 2 and am._rain.all(func(p): return p.playing and p.bus == "Ambience"), "rain must play on the Ambience bus, in two layers: %s" % str(am._rain))
	var pouring: Vector2 = await _rains(1.0, 1.5)
	ok(maxf(pouring.x, pouring.y) < -12.0 and minf(pouring.x, pouring.y) > -40.0, "rain must be soft, and there: %s" % pouring)
	ok(am._rain.all(func(p): return p.stream.loop), "rain that does not loop falls silent after nine seconds")
	for p in am._rain:
		p.seek(p.stream.get_length() - 0.3)
	var round_again: Vector2 = await _rains(1.0, 1.5)
	# The loudest drop of 1.5 seconds differs by up to 4.3 dB from place to place in the recording; rain that stops falls by far more.
	ok(absf(round_again.x - pouring.x) < 8.0, "past its end the rain must go on as loud as before: %s, %s" % [round_again, pouring])
	var drizzle: Vector2 = await _rains(0.1, 3.0)
	ok(drizzle.x < pouring.x - 4.0, "a drizzle must be quieter than a downpour: %s, %s" % [drizzle, pouring])
	AudioManager.use_rain(false)
	await _rains(1.0, 0.6)
	ok(am._rain.is_empty(), "switched off, no rain may be heard")
	AudioManager.use_rain(true)
	await _rains(1.0, 1.0)
	ok(not am._rain.is_empty(), "switched on again, it must come back in the same match")
	await create_timer(3.2).timeout
	ok(am._rain.is_empty(), "the match is over and it still rains")
	AudioServer.set_bus_volume_db(amb, amb_db)
	mix.rain = {"pouring": pouring, "drizzle": drizzle}

	# never the same take twice running, and all of them get their turn
	for id in b.sounds:
		var seen := {}
		var before := -1
		for i in 40:
			var k: int = b._take(id)
			ok(k != before or b._streams[id].size() == 1, id + ": the same take twice running")
			before = k
			seen[k] = true
		ok(seen.size() == b._streams[id].size(), id + ": a take never plays")

	# what only the new set has a sound for
	for c in [[{"type": "hit", "unit_type": "airship"}, "suits", "sfx.bomb_hit"], [{"type": "crash", "unit_type": "airship"}, "hackers", "sfx.airship_crash"],
			[{"type": "death", "unit_type": "airship", "fall_ticks": 70}, "suits", "sfx.airship_fall"], [{"type": "death", "unit_type": "tank"}, "suits", ""],
			[{"type": "death", "unit_type": "barracks", "fall_ticks": 70}, "caravan", "sfx.airship_fall"], [{"type": "crash", "unit_type": "barracks"}, "caravan", "sfx.airship_crash"],
			[{"type": "shot", "unit_type": "tank"}, "breakers", "sfx.crusher"], [{"type": "shot", "unit_type": "tank"}, "suits", ""], [{"type": "seat_out"}, "", "sfx.seat_out"]]:
		ok(b.own_id(c[0], c[1]) == c[2], "%s of %s gives %s" % [c[0], c[1], b.own_id(c[0], c[1])])

	# engines, fire and saw run while their unit is seen, no more than allowed, and stop with the picture
	ok(b.loops.size() == set_.loops.size(), "every loop must load")
	var facs := ["suits", "hackers", "breakers"]
	var here := Vector2(30, 30)
	var ents: Array = [{"id": 90, "type": "wreck", "owner": -1, "x": 31.0, "y": 30.0},
		{"id": 1, "type": "worker", "owner": 2, "x": 31.0, "y": 30.0, "state": "gathering", "target": 90},
		{"id": 2, "type": "worker", "owner": 2, "x": 31.0, "y": 30.0, "state": "gathering", "target": 7},
		{"id": 3, "type": "airship", "owner": 1, "x": 90.0, "y": 90.0, "burning": true},
		{"id": 4, "type": "barracks", "owner": 2, "x": 32.0, "y": 31.0, "walking": true}, {"id": 5, "type": "barracks", "owner": 2, "x": 32.0, "y": 31.0}]
	for i in 5:
		ents.append({"id": 10 + i, "type": "airship", "owner": 0, "x": 28.0 + i, "y": 30.0, "burning": i == 0})
	for i in 20:
		b.on_view(ents, here, 22.0, facs)
		await process_frame
	var beds: Array = b._beds.keys()
	beds.sort()
	ok(beds.size() == 5 and beds.has("loop.building_walks:4") and beds.has("loop.saw:1") and beds.has("loop.airship_fire:10"), "loops running: " + str(beds))
	var t_end := Time.get_ticks_msec() + 6000
	while not b._beds.is_empty() and Time.get_ticks_msec() < t_end:
		await process_frame
	ok(b._beds.is_empty(), "with no new picture the loops must fall silent: " + str(b._beds.keys()))

	# each rifleman keeps a voice of their own, a troop does not come from one spot, and the arc gun has its room
	var voices := {}
	for who in range(100, 112):
		var kept := []
		for again in 2:
			b._queue.clear()
			b._next_at.clear()
			b.play("sfx.laser", Vector2(30, 30), Vector2(30, 30), 22.0, who)
			kept.append([b._queue[0].x, b._queue[0].semis, b._queue[0].bus])
		ok(kept[0] == kept[1], "unit %d changes its voice: %s" % [who, kept])
		voices[kept[0]] = true
	ok(voices.size() == 12, "twelve riflemen have only %d voices" % voices.size())
	ok(voices.keys().any(func(v): return v[2] == "BattleBack") and voices.keys().any(func(v): return v[2] == "Battle"), "some must stand near and some farther back")
	b._queue.clear()
	b.play("sfx.emp", Vector2(30, 30), Vector2(30, 30), 22.0, 5)
	ok(b._queue[0].bus == "Front", "the arc gun must run on the Front bus: " + str(b._queue[0].bus))
	b._queue.clear()
	# a warning is heard wherever the camera is, and does not make the battle step back
	b.play("sfx.alert_under_attack", Vector2(120, 120), Vector2(30, 30), 22.0)
	ok(b._queue.size() == 1 and b._queue[0].bus == "SFX", "a far warning must be heard, beside the battle: " + str(b._queue))
	b._queue.clear()

	# four sides at once: far more shots than can be heard. The limits hold in every frame, and voices are left alone.
	var ids: Array = b.sounds.keys()
	var asked := 0
	var most := 0
	var played0 := int(am.stats.throttled)
	am._play_sfx("voice.hackers.under_attack", -2.0, 0.0)
	var voice_bus := ""
	for p in am._pool:
		if p.playing and str(p.get_meta("id", "")).begins_with("voice."):
			voice_bus = p.bus
	ok(voice_bus == "Signals", "a voice must run on the Signals bus: " + voice_bus)
	for f in 150:
		for i in 12:
			b.play(ids[(f * 7 + i) % ids.size()], Vector2(30 + (i % 7) * 3 - 9, 30 + i % 5), Vector2(30, 30), 26.0)
			asked += 1
		await process_frame
		var per_id := {}
		var per_group := {}
		var all := 0
		for v in b._voices:
			if v.playing:
				all += 1
				per_id[v.get_meta("id")] = int(per_id.get(v.get_meta("id"), 0)) + 1
				per_group[v.get_meta("group")] = int(per_group.get(v.get_meta("group"), 0)) + 1
		most = maxi(most, all)
		for id in per_id:
			ok(per_id[id] <= int(b.sounds[id].max), "%s: %d at once" % [id, per_id[id]])
		for g in per_group:
			ok(per_group[g] <= int(b.groups[g].max), "group %s: %d at once" % [g, per_group[g]])
	ok(most >= 8, "a storm must fill the mix: only %d at once" % most)
	ok(b._queue.size() < 40, "sounds pile up in the queue: %d" % b._queue.size())
	AudioManager.use_new_sounds(false)
	await process_frame
	ok(am._battle == null, "switching off in a match must take the mixer away")
	print(JSON.stringify({"sound_test": "pass" if bad.is_empty() else "fail", "checks": n, "storm": {"asked": asked, "dropped": int(am.stats.throttled) - played0, "most_at_once": most}, "mix": mix, "bad": bad.slice(0, 20)}))
	quit(0 if bad.is_empty() else 1)

## Two seconds of even noise at -20 dB, looped.
func _noise() -> AudioStreamWAV:
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = 48000
	w.loop_mode = AudioStreamWAV.LOOP_FORWARD
	w.loop_end = 96000
	var d := PackedByteArray()
	d.resize(192000)
	for i in 96000:
		d.encode_s16(i * 2, randi_range(-3277, 3277))
	w.data = d
	return w

## A match in which it rains so hard, for some seconds. Loudest left and right of the Ambience bus over the last second of it.
func _rains(amount: float, seconds: float) -> Vector2:
	var most := Vector2(-200, -200)
	var i := AudioServer.get_bus_index("Ambience")
	var from := Time.get_ticks_msec()
	while Time.get_ticks_msec() - from < seconds * 1000.0:
		AudioManager.rain(amount)
		await process_frame
		if Time.get_ticks_msec() - from > seconds * 1000.0 - 1000.0:
			most.x = maxf(most.x, AudioServer.get_bus_peak_volume_left_db(i, 0))
			most.y = maxf(most.y, AudioServer.get_bus_peak_volume_right_db(i, 0))
	return most

## Loudest left and right of a bus over a third of a second, once it has settled.
func _level(bus: String) -> Vector2:
	await create_timer(0.5).timeout
	var most := Vector2(-200, -200)
	var i := AudioServer.get_bus_index(bus)
	var until := Time.get_ticks_msec() + 300
	while Time.get_ticks_msec() < until:
		most.x = maxf(most.x, AudioServer.get_bus_peak_volume_left_db(i, 0))
		most.y = maxf(most.y, AudioServer.get_bus_peak_volume_right_db(i, 0))
		await process_frame
	return most
