extends SceneTree
## DEV (#57): bot profiles in match setup, through the setup's own controls (docs/profiles.md).
##   1. the shipped profiles (res://ai/profiles) and a scratch folder's good file are listed; its bad files are
##      skipped, named in the warning line, and do not crash the screen
##   2. picking a profile builds that profile's controller config (model, rules-only seat, mode, strategy, name)
##   3. a profile slot ignores the orders form it hides; a remote profile names its key's env var, never a key
##   4. a profile whose model is a catalog id gets the model's Get model / install row
## Prints {"profiles_check": "pass"|"fail", ...}; --out=<dir> saves screenshots (a rendered run only):
##   godot --path game --resolution 1600x900 -s res://ui/dev/profiles_check.gd -- --out=/abs/dir
##   godot --headless --path game -s res://ui/dev/profiles_check.gd          # the checks without screenshots

const SCRATCH := "user://profiles_check"

var out_dir := ""
var checks := {}
var notes := {}
var _ms: MatchSetup


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out_dir = a.substr(6)
	_run.call_deferred()


func _frames(n: int) -> void:
	for _i in n:
		await process_frame


func _shot(name: String) -> void:
	if out_dir == "" or DisplayServer.get_name() == "headless":
		return
	await _frames(3)
	DirAccess.make_dir_recursive_absolute(out_dir)
	var path := out_dir.path_join(name + ".png")
	root.get_texture().get_image().save_png(path)
	notes["shot_" + name] = path


func _write(file: String, text: String) -> void:
	var f := FileAccess.open(SCRATCH.path_join(file), FileAccess.WRITE)
	f.store_string(text)
	f.close()


func _scratch() -> void:
	DirAccess.make_dir_recursive_absolute(SCRATCH)
	for f in DirAccess.get_files_at(SCRATCH):
		DirAccess.remove_absolute(SCRATCH.path_join(f))
	_write("lan-qwen.md", "---\nname: lan-qwen\nmodel: openai_compat:qwen3\nbase_url: http://192.168.1.20:8000/v1\ndecision_interval: 40\ndescription: A model served on another machine.\n---\nDefend first, then attack with tanks.\n")
	_write("broken.md", "name: broken\nmodel: qwen3-1.7b\n")                         # no front matter
	_write("typo.md", "---\nname: typo\nmodle: qwen3-1.7b\n---\n")                  # unknown setting
	_write("qwen3-rusher.md", "---\nname: qwen3-rusher\nmodel: qwen3-1.7b\n---\n")   # name taken by the shipped one


func _index(name: String) -> int:
	for i in _ms._profiles.size():
		if str(_ms._profiles[i].name) == name:
			return i
	return -1


func _pick(slot: int, name: String) -> void:
	var s: Dictionary = _ms._slots[slot]
	var ci: int = MatchSetup.CONTROLLERS.map(func(c): return str(c[0])).find("Bot profile")
	s.ctrl.select(ci)
	s.ctrl.item_selected.emit(ci)
	var i := _index(name)
	s.profile.select(i)
	s.profile.item_selected.emit(i)


func _run() -> void:
	root.gui_embed_subwindows = true   # so the screenshot shows the open profile menu
	var bg := ColorRect.new()
	bg.color = Color(0.03, 0.03, 0.07)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(bg)
	_scratch()
	_ms = MatchSetup.new()
	_ms.spectate_preset = true
	_ms.profile_dirs = [AiBotProfiles.DIR, SCRATCH]
	root.add_child(_ms)
	await _frames(2)
	# 1. listing: shipped profiles plus the scratch folder's good file; three bad files skipped
	var names: Array = _ms._profiles.map(func(p): return str(p.name))
	notes["listed"] = names
	checks["shipped_listed"] = ["qwen3-plain", "qwen3-rusher", "sonnet-plain", "sonnet-rusher"].all(func(n): return n in names)
	checks["scratch_listed"] = "lan-qwen" in names
	var bad: Array = _ms._profile_errors.map(func(e): return str(e.file).get_file())
	notes["skipped"] = _ms._profile_errors
	checks["bad_files_skipped"] = bad.size() == 3 and "broken.md" in bad and "typo.md" in bad and "qwen3-rusher.md" in bad
	checks["menu_lists_every_profile"] = _ms._slots[0].profile.item_count == names.size()
	checks["bot_profile_controller"] = MatchSetup.CONTROLLERS.map(func(c): return str(c[0])).find("Bot profile") >= 0
	# 2. a local profile with a prompt, the same model without one
	var s0: Dictionary = _ms._slots[0]
	s0.ctrl.select(5)   # Local LLM, orders form set to coached + notes: a profile slot must ignore it
	s0.ctrl.item_selected.emit(4)
	s0.order_mode.select(2)
	s0.order_notes.text = "LEAKED NOTES"
	_pick(0, "qwen3-rusher")
	var want: Dictionary = _ms._profiles[_index("qwen3-rusher")].controller
	var c0: Dictionary = _ms.build_config().players[0].controller
	notes["qwen3_rusher_config"] = c0
	checks["profile_config_is_the_profiles"] = c0 == want
	checks["profile_config_strategy"] = str(c0.get("mode", "")) == "strategy" and str(c0.get("strategy", "")).begins_with("Rush.") \
		and str(c0.get("prompt", "")) == "rules" and int(c0.get("max_commands", 0)) == 12 and str(c0.get("profile", "")) == "qwen3-rusher"
	checks["orders_form_ignored"] = not str(c0).contains("LEAKED") and not s0.orders_box.visible
	checks["model_picker_hidden"] = not s0.model_box.visible and s0.profile_box.visible
	checks["catalog_model_has_get_row"] = s0.get_row.visible and _ms.slot_model_idx(s0) >= 0 \
		and str(_ms._catalog[_ms.slot_model_idx(s0)].entry.id) == "qwen3-1.7b"
	checks["note_shows_prompt"] = str(s0.profile_note.text).contains("Rush. Keep 6 to 8 workers")
	# 3. a remote profile: the env var it names, never a key
	_pick(1, "sonnet-rusher")
	var c1: Dictionary = _ms.build_config().players[1].controller
	notes["sonnet_rusher_config"] = c1.duplicate()
	checks["remote_profile_config"] = str(c1.type) == "remote_api" and str(c1.provider) == "anthropic" \
		and str(c1.model) == "claude-sonnet-5-5" and str(c1.api_key_env) in ["ANTHROPIC_API_KEY", "NEON_BRASS_API_KEY_P2"] \
		and str(c1.strategy) == str(c0.strategy)
	checks["remote_key_row_shown"] = _ms._slots[1].remote_box.visible and not _ms._slots[1].remote_model_row.visible
	checks["warning_names_bad_files"] = _ms._warn.text.contains("broken.md") and _ms._warn.text.contains("typo.md")
	# Save to Circuit exports a portable payload with no key variable, endpoint or secret.
	checks["save_to_circuit_button"] = _ms._slots[1].save_box.visible and _ms._slots[1].save_btn.text == "Save to Circuit"
	var saved: Dictionary = _ms.save_to_circuit_payload(_ms._slots[1], 1, {"name": "Circuit Bot", "maker": "Ray", "story": "test",
		"soul": "Stay calm.", "addendum": ""})
	var sp: Dictionary = saved.get("payload", {}) if saved.get("payload") is Dictionary else {}
	var saved_txt := JSON.stringify(saved)
	checks["save_to_circuit_payload"] = bool(saved.ok) and str(sp.get("schema", "")) == "circuit.save-to-circuit/v1" \
		and str(sp.get("source_game", "")) == "neon-brass" and str(sp.get("service", "")) == "anthropic" \
		and str(sp.get("model", "")) == "claude-sonnet-5-5" and str(sp.get("soul", "")) == "Stay calm." \
		and not saved_txt.contains("ANTHROPIC_API_KEY") and not saved_txt.contains("api_key") and not saved_txt.contains("base_url")
	notes["warning"] = _ms._warn.text
	await _shot("profiles_setup")
	# the profile menu open: every profile the game found
	_ms._slots[1].profile.show_popup()
	await _shot("profiles_menu")
	_ms._slots[1].profile.get_popup().hide()
	# 4. no prompt = benchmark: nothing beyond the rules-only seat
	_pick(1, "qwen3-plain")
	var c2: Dictionary = _ms.build_config().players[1].controller
	checks["plain_profile_is_benchmark"] = not c2.has("mode") and not c2.has("strategy") and str(c2.prompt) == "rules"
	_pick(1, "lan-qwen")
	var c3: Dictionary = _ms.build_config().players[1].controller
	checks["network_endpoint_profile"] = str(c3.backend) == "openai_compat" and str(c3.base_url) == "http://192.168.1.20:8000/v1" \
		and int(c3.default_wait_ticks) == 40 and not _ms._slots[1].get_row.visible
	await _shot("profiles_network")
	_ms.queue_free()
	for f in DirAccess.get_files_at(SCRATCH):
		DirAccess.remove_absolute(SCRATCH.path_join(f))
	DirAccess.remove_absolute(SCRATCH)
	var ok := true
	for k in checks:
		ok = ok and bool(checks[k])
	print(JSON.stringify({"profiles_check": "pass" if ok else "fail", "checks": checks, "notes": notes}))
	quit(0 if ok else 1)
