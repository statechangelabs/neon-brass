extends SceneTree
## Compare a trusted checkout's setup to the current one with fixed clock input. Supply
## --baseline=/absolute/path/to/old/match_setup.gd from a local source checkout.
## Never starts a match. All controls operate on temporary, in-memory setup pages.

var previous := GDScript.new()
var old: Control
var candidate := GDScript.new()
var current: Control
var count := 0
var bad := []
var coverage := {}

func _initialize() -> void:
	_run.call_deferred()

func _pair(mode := "", watching := false, war := false) -> void:
	old = previous.new()
	current = candidate.new()
	for m in [old, current]:
		m.online = mode
		m.spectate_preset = watching
		m.war_preset = war
		m.bots_preset = war
		m.sides_preset = 3 if war else 0
		m.profile_dirs = ["res://ai/profiles"]
		root.add_child(m)
		m._seed.value = 5531

func _close() -> void:
	old.free()
	current.free()

func _same(group: String) -> void:
	var a: Dictionary = old.build_config()
	var b: Dictionary = current.build_config()
	count += 1
	coverage[group] = int(coverage.get(group, 0)) + 1
	if var_to_bytes(a) != var_to_bytes(b) or JSON.stringify(a, "", false, true) != JSON.stringify(b, "", false, true):
		bad.append("%s case %d fields %s" % [group, count, a.keys().filter(func(k): return a[k] != b.get(k))])
	if current.online != "" and (old.online_rules() != current.online_rules() or old.online_code() != current.online_code()):
		bad.append("online case %d" % count)

func _pick(o: OptionButton, k: int) -> void:
	o.select(k)
	o.item_selected.emit(k)

func _maps() -> void:
	for idx in current._card.maps.item_count:
		for m in [old, current]:
			_pick(m._card.maps, idx)
		if current._card.picked() == MapCard.NEW:
			for size in current._card._size.item_count:
				for m in [old, current]:
					_pick(m._card._size, size)
				for terrain in current._card._ground.item_count:
					if current._card._ground.is_item_disabled(terrain):
						continue
					for m in [old, current]:
						_pick(m._card._ground, terrain)
					_same("generated")
		for speed in (5 if current.online == "" else 1):
			for mask in ((16 if "_reports" in current else 8) if current.online == "" and current.is_v2() else 1):
				for m in [old, current]:
					if current.online == "":
						m._speed.select(speed)
					m._air.button_pressed = bool(mask & 1)
					m._war.button_pressed = bool(mask & 2)
					m._press.button_pressed = bool(mask & 4)
					if "_reports" in m:
						m._reports.button_pressed = bool(mask & 8)
				_same("maps and rules")

func _armies() -> void:
	for i in current._slots.size():
		for faction in current._slots[i].faction.item_count:
			if current._slots[i].faction.is_item_disabled(faction):
				continue
			for m in [old, current]:
				_pick(m._slots[i].faction, faction)
			for role in current._slots[i].ctrl.item_count:
				for m in [old, current]:
					_pick(m._slots[i].ctrl, role)
				_same("factions and controllers")
			for m in [old, current]:
				_pick(m._slots[i].ctrl, 2)

func _models() -> void:
	for m in [old, current]:
		m.select_controller(0, "Local LLM")
	var s: Dictionary = current._slots[0]
	for choice in s.model.item_count:
		for m in [old, current]:
			_pick(m._slots[0].model, choice)
		_same("local models")
	for mode in s.order_mode.item_count:
		for m in [old, current]:
			_pick(m._slots[0].order_mode, mode)
			m._slots[0].order_notes.text = "Hold the street."
		for preset in s.order_preset.item_count:
			for m in [old, current]:
				_pick(m._slots[0].order_preset, preset)
			_same("order modes and presets")
		for f in s.order_fields:
			for option in s.order_fields[f].item_count:
				for m in [old, current]:
					_pick(m._slots[0].order_fields[f], option)
				_same("order fields")
	for m in [old, current]:
		m.select_controller(0, "Remote API model")
	for provider in s.provider.item_count:
		for m in [old, current]:
			_pick(m._slots[0].provider, provider)
		for choice in s.remote_pick.item_count:
			if s.remote_pick.is_item_separator(choice):
				continue
			for m in [old, current]:
				_pick(m._slots[0].remote_pick, choice)
				if m._slots[0].custom_open:
					m._slots[0].remote_model.text = "example-model"
			_same("remote models")
	for m in [old, current]:
		m.select_controller(0, "Bot profile")
	for choice in current._profiles.size():
		for m in [old, current]:
			_pick(m._slots[0].profile, choice)
		_same("profiles")

func _run() -> void:
	var path := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--baseline="):
			path = arg.trim_prefix("--baseline=")
	if not FileAccess.file_exists(path):
		printerr("Supply the previous setup with --baseline=<file>")
		quit(2)
		return
	# Compile both local files identically, with a fixed clock for the trace
	# and replay filenames. Compare complete bytes, including those paths.
	for script: GDScript in [previous, candidate]:
		var file := path if script == previous else "res://ui/match_setup.gd"
		var source := FileAccess.get_file_as_string(file).trim_prefix("class_name MatchSetup\n")
		script.source_code = source.replace("Time.get_datetime_string_from_system()", '"2026-12-30T00:00:00"')
		if script.reload() != OK:
			quit(2)
			return
	_pair()
	_same("Play")
	for rule in 2:
		for m in [old, current]:
			_pick(m._ruleset, rule)
		for sides in (4 if rule == 0 else 1):
			for m in [old, current]:
				_pick(m._sides, sides)
			_maps()
			_armies()
		_models()
	_close()
	for mode in ["create", "join", "quick"]:
		_pair(mode)
		if mode == "join":
			for m in [old, current]:
				m._online_code.text = "abc-def"
		_same("online")
		if mode == "create":
			for sides in 4:
				for m in [old, current]:
					_pick(m._sides, sides)
				_maps()
		_close()
	for war in [false, true]:
		_pair("", true, war)
		_same("spectate presets")
		_close()
	print(JSON.stringify({"setup_parity": "pass" if bad.is_empty() else "fail", "cases": count, "differences": bad.slice(0, 8), "coverage": coverage}))
	quit(0 if bad.is_empty() else 1)
