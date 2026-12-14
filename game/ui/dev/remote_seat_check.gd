extends SceneTree
## DEV (#75): the Remote API seat in match setup, through the setup's own controls (docs/ai.md, Remote providers).
##   1. the seat offers Anthropic, OpenAI, Google Gemini and OpenRouter; picking one sets its key env var, its suggested
##      models and its default model, and the config names that provider
##   2. a suggested model fills the model id; any typed id is kept ("Other model id"), also across a provider switch,
##      and so is an env var name the player typed
##   3. a pasted key reaches the config only as the env var NEON_BRASS_API_KEY_P<n>; a key that clearly belongs to
##      another provider turns the key line amber and says so
##   4. no key or no model id blocks START, with the reason in the warning line; a remote bot profile hides the pickers
## The four provider key variables are cleared for this process first, so no real key's tail is ever shown or saved.
## Prints {"remote_seat_check": "pass"|"fail", ...}; --out=<dir> saves screenshots (a rendered run only):
##   godot --path game --resolution 1600x900 -s res://ui/dev/remote_seat_check.gd -- --out=/abs/dir
##   godot --headless --path game -s res://ui/dev/remote_seat_check.gd          # the checks without screenshots

const Providers = preload("res://ai/llm/providers.gd")
const FAKE := "nbfake-0123456789abcdef0123456789abcdef"

var out_dir := ""
var checks := {}
var notes := {}
var _ms: MatchSetup
var _started := 0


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


func _provider(s: Dictionary, pid: String) -> void:
	var i := Providers.ORDER.find(pid)
	s.provider.select(i)
	s.provider.item_selected.emit(i)


func _type(le: LineEdit, text: String) -> void:
	le.text = text
	le.text_changed.emit(text)


func _run() -> void:
	for env in Providers.key_envs():
		OS.unset_environment(env)
	root.gui_embed_subwindows = true   # so the screenshots show the open menus
	var bg := ColorRect.new()
	bg.color = Color(0.03, 0.03, 0.07)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(bg)
	_ms = MatchSetup.new()
	_ms.profile_dirs = [AiBotProfiles.DIR]
	_ms.start.connect(func(_c): _started += 1)
	root.add_child(_ms)
	await _frames(2)
	var s: Dictionary = _ms._slots[1]
	var ci: int = MatchSetup.CONTROLLERS.map(func(c): return str(c[0])).find("Remote API model")
	s.ctrl.select(ci)
	s.ctrl.item_selected.emit(ci)
	await _frames(1)
	# 1. the default seat: Anthropic, its first suggestion, its key variable (not set here: START is blocked)
	checks["rows_shown"] = s.remote_box.visible and s.provider_row.visible and s.remote_pick_row.visible and s.remote_model_row.visible
	checks["four_providers"] = range(s.provider.item_count).map(func(i): return s.provider.get_item_text(i)) \
		== ["Anthropic", "OpenAI", "Google Gemini", "OpenRouter"]
	checks["default_anthropic"] = _ms.remote_provider(s) == "anthropic" and s.remote_model.text == "claude-sonnet-5-5" \
		and s.key_env.text == "ANTHROPIC_API_KEY" and s.remote_pick.selected == 0
	checks["no_key_blocks_start"] = _ms._warn.text.contains("Remote API slot has no key")
	_ms._start()
	await _frames(1)
	checks["start_blocked_without_key"] = _started == 0
	await _shot("remote_seat_anthropic")
	s.provider.show_popup()
	await _shot("remote_seat_provider_menu")
	s.provider.get_popup().hide()
	# each provider: env var, suggestions, default model, config
	var per := {}
	for pid in Providers.ORDER:
		_provider(s, pid)
		_type(s.key_value, FAKE)
		var c: Dictionary = _ms.build_config().players[1].controller
		var ids := Providers.model_ids(pid)
		per[pid] = s.key_env.text == str(Providers.info(pid).api_key_env) and s.remote_model.text == ids[0] \
			and s.remote_pick.item_count == ids.size() + 1 and s.remote_pick.selected == 0 \
			and str(c.provider) == pid and str(c.model) == ids[0] and str(c.api_key_env) == "NEON_BRASS_API_KEY_P2" \
			and not JSON.stringify(c).contains(FAKE) and OS.get_environment("NEON_BRASS_API_KEY_P2") == FAKE
		notes["config_" + pid] = c
		if pid == "gemini":
			await _shot("remote_seat_gemini")
		_type(s.key_value, "")
	checks["each_provider"] = per.values().all(func(v): return v)
	notes["each_provider"] = per
	# 2. suggestions and typed ids
	_provider(s, "openrouter")
	s.remote_pick.select(3)
	s.remote_pick.item_selected.emit(3)
	checks["pick_fills_model_id"] = s.remote_model.text == Providers.model_ids("openrouter")[3]
	s.remote_pick.show_popup()
	await _shot("remote_seat_openrouter_models")
	s.remote_pick.get_popup().hide()
	_type(s.remote_model, "qwen/qwen3.8-flash")
	checks["typed_id_is_other"] = s.remote_pick.selected == s.remote_pick.item_count - 1
	_type(s.key_env, "MY_ROUTER_KEY")
	_provider(s, "gemini")
	checks["typed_id_and_env_survive_switch"] = s.remote_model.text == "qwen/qwen3.8-flash" and s.key_env.text == "MY_ROUTER_KEY"
	var cq: Dictionary = _ms.build_config().players[1].controller
	checks["typed_id_in_config"] = str(cq.provider) == "gemini" and str(cq.model) == "qwen/qwen3.8-flash" and str(cq.api_key_env) == "MY_ROUTER_KEY"
	# 3. a key that belongs to another provider
	_type(s.key_env, "")
	_provider(s, "openai")
	checks["env_follows_provider_again"] = s.key_env.text == "OPENAI_API_KEY"
	_type(s.remote_model, "gpt-6.2-sol")
	_type(s.key_value, "sk-ant-api03-" + FAKE)
	await _frames(1)
	var line: String = s.key_status.text
	notes["mismatch_line"] = line
	checks["key_mismatch_named"] = line.contains("looks like a key for Anthropic, but the provider is OpenAI") \
		and not line.contains(FAKE)
	await _shot("remote_seat_key_mismatch")
	# 4. no model id blocks START; a remote profile hides the provider and model pickers
	_type(s.key_value, FAKE)
	_type(s.remote_model, "")
	checks["no_model_warns"] = _ms._warn.text.contains("no model id")
	_ms._start()
	await _frames(1)
	checks["start_blocked_without_model"] = _started == 0
	_type(s.remote_model, "gpt-6-luna")
	_ms._start()
	await _frames(1)
	checks["start_with_key_and_model"] = _started == 1
	var pi := -1
	for i in _ms._profiles.size():
		if str(_ms._profiles[i].name) == "sonnet-plain":
			pi = i
	var pc: int = MatchSetup.CONTROLLERS.size() - 1
	s.ctrl.select(pc)
	s.ctrl.item_selected.emit(pc)
	s.profile.select(pi)
	s.profile.item_selected.emit(pi)
	checks["profile_hides_pickers"] = pi >= 0 and s.remote_box.visible and not s.provider_row.visible \
		and not s.remote_pick_row.visible and _ms.remote_provider(s) == "anthropic"
	_ms.queue_free()
	OS.unset_environment("NEON_BRASS_API_KEY_P2")
	var ok := true
	for k in checks:
		ok = ok and bool(checks[k])
	print(JSON.stringify({"remote_seat_check": "pass" if ok else "fail", "checks": checks, "notes": notes}))
	quit(0 if ok else 1)
