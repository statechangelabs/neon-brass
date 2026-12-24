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
		ok(not Art.entry(id).is_empty(), id + ": not a sound the game asks for")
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
	print(JSON.stringify({"sound_test": "pass" if bad.is_empty() else "fail", "checks": n, "storm": {"asked": asked, "dropped": int(am.stats.throttled) - played0, "most_at_once": most}, "bad": bad.slice(0, 20)}))
	quit(0 if bad.is_empty() else 1)
