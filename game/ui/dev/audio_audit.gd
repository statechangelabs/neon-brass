extends SceneTree
## DEV: static audio audit. Every sound id the game can ask AudioManager for (aliases for both
## factions, every §4 event mapping, playlists, ambience beds used by the menu and match) must
## resolve through art_manifest.json to files that load as AudioStream. Also reports length
## and the manifest loop flag per id.
##   godot --headless --path game -s res://ui/dev/audio_audit.gd
## Prints one JSON line {"audio_audit": "pass"|"fail", ...}; exit 1 on a missing/unloadable id.

const EVENTS := ["shot", "hit", "death", "build_start", "build_done", "train_done", "gather", "deposit", "ability", "hq_destroyed", "alert",
	"jam", "sweep", "mast_capture", "mast_victory", "research_done"]   # last row: ruleset v2
const UNIT_TYPES := ["worker", "infantry", "tank", "hq", "barracks", "factory",
	"antiarmor", "siege", "drone", "depot", "turret", "lab", "sensor"]   # last row: ruleset v2
const PLAYLISTS := ["menu", "battle", "victory", "defeat"]
const AMBIENCE := ["city", "rain"]   # game_screen + main_menu; rain while it falls in a match (neon_buzz removed, #33)

func _initialize() -> void:
	var ids := {}
	for alias in AudioManager.ALIAS:
		var full: String = AudioManager.ALIAS[alias]
		for fac in ["hackers", "suits"]:
			ids[full % fac if "%s" in full else full] = "alias " + alias
	for t in EVENTS:
		for ut in UNIT_TYPES:
			for fac in ["hackers", "suits"]:
				var id := AudioManager.event_sfx({"type": t, "unit_type": ut, "owner": 0}, [fac, fac])
				if id != "":
					ids[id] = "event " + t
	for pl in PLAYLISTS:
		ids["music." + pl] = "playlist"
	for a in AMBIENCE:
		ids["ambience." + a] = "ambience"
	var rows := {}
	var bad: Array = []
	for id in ids:
		var paths := Art.paths(id)
		var row := {"use": ids[id], "files": paths.size(), "loop": bool(Art.entry(id).get("loop", false))}
		if paths.is_empty():
			row.error = "no file" if Art.entry(id).is_empty() else "manifest entry but no file on disk"
			bad.append(id)
		else:
			var lens: Array = []
			for p in paths:
				var s = load(p)
				if not (s is AudioStream):
					row.error = "not an AudioStream: " + str(p)
					bad.append(id)
					break
				lens.append(snappedf((s as AudioStream).get_length(), 0.01))
			row.len_s = lens
		rows[id] = row
	# Ray Deck's three tracks (MIT, #109): the vocal theme plays outside matches, a match opens with
	# the dark generated piece, "Clockwork Brass" follows (first_fixed 2), and the audit wants that order; it shuffles the three CC-BY tracks behind them, a playlist with no tracks at all is silence (no error), and
	# the credits line says "by Ray Deck" without naming a tool.
	var M := "res://assets/audio/music/"
	var RD := M + "ray_deck/"
	var battle_rest := [M + "oga_alexandr_zhelanov/act_of_war.ogg", M + "oga_joebaxterwebb/airship_battle_theme.ogg", M + "oga_alexandr_zhelanov/heart_of_machine.ogg"]
	var heads: Array = Art.entry("music.battle").get("playlist", []).slice(0, 2)
	if heads != [M + "neon_brass_generated/battle_brass.ogg", RD + "clockwork_brass.ogg"]:
		bad.append("music.battle must open with the dark piece and go on with Clockwork Brass: " + str(heads))
	if not FileAccess.get_file_as_string(M + "neon_brass_generated/battle_brass.ogg.import").contains("loop=false"):
		bad.append("battle_brass.ogg.import must keep loop=false, or nothing else is heard in a match")
	battle_rest.sort()
	for n in ["neon_brass_a", "neon_brass_b", "clockwork_brass"]:
		var imp := FileAccess.get_file_as_string(RD + n + ".ogg.import")
		if not imp.contains("loop=false"):
			bad.append(n + ".ogg.import must keep loop=false")
	if int(Art.entry("music.battle").get("first_fixed", 0)) != 2:
		bad.append("music.battle must keep first_fixed 2")
	AudioManager.install(root)
	await process_frame
	await process_frame
	var inst = AudioManager._inst
	if inst == null or not AudioManager.is_live():
		bad.append("AudioManager not live; cannot check the playlists")
	else:
		var seen_menu := {}
		var seen_tail := {}
		var has_local_battle: bool = not Art.local_music("battle").is_empty()
		var has_local_menu: bool = not Art.local_music("menu").is_empty()
		for i in 16:
			AudioManager.music("battle")
			var pl: Array = inst._playlist.duplicate()
			var shared: Array = pl.filter(func(p): return not str(p).begins_with(M + "local/"))
			if shared.size() != 5 or shared.slice(0, 2) != heads or not inst._music_a.playing:
				bad.append("music.battle must open with the two fixed tracks in the order of the manifest, then the three CC-BY tracks: " + str(pl))
				break
			var tail: Array = shared.slice(2)
			seen_tail[str(tail)] = true
			tail.sort()
			if tail != battle_rest:
				bad.append("music.battle tail is not the three CC-BY tracks: " + str(pl))
				break
			if not has_local_battle and inst._music_a.stream.resource_path != heads[0]:
				bad.append("the first track of the manifest is not the stream playing at the start of a match")
				break
			AudioManager.music("menu")
			var mp: Array = inst._playlist.filter(func(p): return not str(p).begins_with(M + "local/"))
			var want := [RD + "neon_brass_b.ogg"]
			if mp != want or not inst._music_a.playing:
				bad.append("music.menu playlist: " + str(inst._playlist))
				break
			seen_menu[str(inst._playlist[0])] = true
			AudioManager.music("battle")
		if seen_tail.size() < 2:
			bad.append("the CC-BY tail after Clockwork Brass never shuffled in 16 matches")
		if not has_local_menu and seen_menu.size() < 1:
			bad.append("menu playlist never played")
		AudioManager.music("menu")
		var plays := int(inst.stats.played.get("music.menu", 0))
		AudioManager.music("menu")
		if int(inst.stats.played.get("music.menu", 0)) != plays:
			bad.append("returning from results restarted the song")
		inst._next_track()
		if int(inst.stats.played.get("music.menu", 0)) != plays + 1 or not is_zero_approx(inst._music_a.volume_db):
			bad.append("the song should repeat at normal level")
		if not has_local_menu and inst._music_a.stream.resource_path != RD + "neon_brass_b.ogg":
			bad.append("menu must repeat the vocal version")
		# Only two pictures in the first second. Use the mix clock directly so
		# this also catches a fade that is still waiting for its first tween.
		inst._movie = true
		inst._movie_time = inst._fade_until
		inst._process(0.5)
		inst._process(0.5)
		if not is_zero_approx(inst._music_a.volume_db):
			bad.append("slow menu start left the song quiet")
		AudioManager.music("battle")
		inst._process(0.5)
		inst._process(0.5)
		if not is_equal_approx(inst._music_a.volume_db, -10.0):
			bad.append("battle fade stalled with two frames in one second")
		inst._process(0.5)
		AudioManager.duck(8.0, 0.6)
		inst._process(0.5)
		if not is_equal_approx(inst._music_a.volume_db, -8.0):
			bad.append("announcement did not lower music")
		inst._process(0.5)
		if not is_zero_approx(inst._music_a.volume_db):
			bad.append("announcement left the music quiet")
		# no tracks at all: silence, and no crash
		AudioManager.music("no_such_playlist")
		if inst._music_a.playing or not inst._playlist.is_empty():
			bad.append("an empty playlist must be silence")
		AudioManager.stop_music()
		inst.queue_free()
		await process_frame
	# Spectate AI vs AI has no playlist of its own (#117): it played midnight_drive in v0.1.3. Every match path asks for "battle".
	if not Art.entry("music.spectate").is_empty():
		bad.append("music.spectate must not exist: spectate matches use music.battle")
	var gs := FileAccess.get_file_as_string("res://ui/game_screen.gd")
	var screens := {"_begin": "battle", "_on_game_over": "menu", "_scenario_over": "menu"}
	if gs.contains("func _shift_over("):
		screens["_shift_over"] = "menu"
	for method in screens:
		var body := gs.get_slice("func " + method + "(", 1).get_slice("\nfunc ", 0)
		if not body.contains('AudioManager.music("%s")' % screens[method]):
			bad.append("GameScreen.%s should play %s" % [method, screens[method]])
	var manifest_text := FileAccess.get_file_as_string("res://ui/art_manifest.json")
	for n in ["neon_brass_b", "clockwork_brass"]:
		if not manifest_text.contains("ray_deck/" + n + ".ogg"):
			bad.append("art_manifest.json does not point at " + n)
	var credits := Credits.text()
	if not credits.contains('"Neon Brass" and "Clockwork Brass" by Ray Deck'):
		bad.append('credits must say: "Neon Brass" and "Clockwork Brass" by Ray Deck')
	for line in credits.split("\n"):
		if line.contains("Ray Deck") and (line.to_lower().contains("suno") or line.to_lower().contains(" ai") or line.to_lower().contains("generated")):
			bad.append("credits line for Ray Deck names a tool: " + line)
	if credits.to_lower().contains("suno"):
		bad.append("credits name the tool")
	var ok := bad.is_empty()
	print(JSON.stringify({"audio_audit": "pass" if ok else "fail", "ids": rows.size(), "bad": bad, "rows": rows}))
	quit(0 if ok else 1)
