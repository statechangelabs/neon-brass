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
const PLAYLISTS := ["menu", "battle", "spectate", "victory", "defeat"]
const AMBIENCE := ["city"]   # game_screen + main_menu (rain / neon_buzz beds removed, #33)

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
	# #88: the menu rotates Ray's two "Neon Brass" versions, a match always opens with "Clockwork Brass" (the rest of the
	# battle playlist shuffles behind it), and the credits name them without naming the tool.
	var R := "res://assets/audio/music/ray_deck/"
	AudioManager.install(root)
	await process_frame
	await process_frame
	var inst = AudioManager._inst
	if inst == null or not AudioManager.is_live():
		bad.append("AudioManager not live; cannot check the playlists")
	else:
		for i in 12:
			AudioManager.music("battle")
			var pl: Array = inst._playlist
			var playing: String = inst._music_a.stream.resource_path if inst._music_a.stream != null else ""
			if pl.size() != 4 or pl[0] != R + "clockwork_brass.ogg" or playing != pl[0] or not inst._music_a.playing:
				bad.append("music.battle order: " + str(pl) + " playing " + playing)
				break
			AudioManager.music("menu")
			var ml: Array = inst._playlist.duplicate()
			ml.sort()
			if ml != [R + "neon_brass_a.ogg", R + "neon_brass_b.ogg"] or not inst._music_a.playing:
				bad.append("music.menu playlist: " + str(inst._playlist))
				break
			inst._next_track()   # a finished track hands over to the other version
			if str(inst._music_a.stream.resource_path) == str(inst._playlist[0]) or not inst._music_a.playing:
				bad.append("music.menu does not rotate to the second version")
				break
			AudioManager.music("battle")
		AudioManager.stop_music()
		inst.queue_free()
		await process_frame
	var credits := Credits.text()
	if not credits.contains("\"Neon Brass\" and \"Clockwork Brass\" by Ray Deck") or credits.to_lower().contains("suno"):
		bad.append("credits text: needs the Neon Brass / Clockwork Brass by Ray Deck line and must not name the tool")
	var ok := bad.is_empty()
	print(JSON.stringify({"audio_audit": "pass" if ok else "fail", "ids": rows.size(), "bad": bad, "rows": rows}))
	quit(0 if ok else 1)
