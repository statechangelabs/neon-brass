extends SceneTree
## DEV (#75, #77): the Remote API seat in match setup, through the setup's own controls (docs/ai.md, Remote providers).
##   1. the seat offers Anthropic, OpenAI, Google Gemini and OpenRouter; picking one sets its key env var and its model
##      list, with the provider's default model preselected; the list shows readable names and the model id field is
##      hidden; picking a model needs no typing
##   2. once the seat has a key, the list is the provider's own (a mock of the four list-models endpoints): the request
##      carries the key in its header only, the models that can play are listed, and any of them can be picked;
##      OpenRouter's long list is grouped by vendor and searchable
##   3. "Custom model id…" reveals the id field; a typed id goes into the config and survives a provider switch, and so
##      does an env var name the player typed
##   4. a list call that fails leaves the built-in list and says why
##   5. a pasted key reaches the config only as the env var NEON_BRASS_API_KEY_P<n>; a key that clearly belongs to
##      another provider turns the key line amber and says so
##   6. no key or no model blocks START, with the reason in the warning line; a remote bot profile hides the pickers
##   7. the online seat pages (create, join, quick match) show the same picker for their one seat: a model is picked
##      without typing, and the provider's own list loads there too
## The four provider key variables are cleared for this process first, so no real key's tail is ever shown or saved,
## and no request leaves this machine.
## Prints {"remote_seat_check": "pass"|"fail", ...}; --out=<dir> saves screenshots (a rendered run only):
##   godot --path game --resolution 1600x900 -s res://ui/dev/remote_seat_check.gd -- --out=/abs/dir
##   godot --headless --path game -s res://ui/dev/remote_seat_check.gd          # the checks without screenshots

const Providers = preload("res://ai/llm/providers.gd")
const ModelList = preload("res://ai/llm/model_list.gd")
const Mock = preload("res://ai/tests/mock_llm_server.gd")
const Lists = preload("res://ai/tests/test_model_lists.gd")
const FAKE := "nbfake-0123456789abcdef0123456789abcdef"
const FAKE2 := "nbfake-ffffeeeeddddccccbbbbaaaa99998888"

var out_dir := ""
var checks := {}
var notes := {}
var _ms: MatchSetup
var _started := 0
var _mock


func _initialize() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out_dir = a.substr(6)
	_run.call_deferred()


func _frames(n: int) -> void:
	for _i in n:
		await process_frame


## Wait until cond() holds (true) or ms pass (false).
func _until(cond: Callable, ms: int) -> bool:
	var t0 := Time.get_ticks_msec()
	while not cond.call():
		if Time.get_ticks_msec() - t0 > ms:
			return false
		await process_frame
	return true


func _shot(name: String) -> void:
	if out_dir == "" or DisplayServer.get_name() == "headless":
		return
	await _frames(3)
	DirAccess.make_dir_recursive_absolute(out_dir)
	var path := out_dir.path_join(name + ".png")
	root.get_texture().get_image().save_png(path)
	notes["shot_" + name] = path


## A screenshot with the slot's model list open.
func _shot_list(s: Dictionary, name: String) -> void:
	s.remote_pick.show_popup()
	await _shot(name)
	s.remote_pick.get_popup().hide()


func _provider(s: Dictionary, pid: String) -> void:
	var i := Providers.ORDER.find(pid)
	s.provider.select(i)
	s.provider.item_selected.emit(i)


func _type(le: LineEdit, text: String) -> void:
	le.text = text
	le.text_changed.emit(text)


## The model ids the slot's picker lists, in order (no headers, no "Custom model id…").
func _items(s: Dictionary) -> Array:
	var out: Array = []
	var p: OptionButton = s.remote_pick
	for i in p.item_count:
		var id: Variant = p.get_item_metadata(i)
		if not p.is_item_separator(i) and typeof(id) == TYPE_STRING and str(id) != "":
			out.append(str(id))
	return out


func _labels(s: Dictionary) -> Array:
	var out: Array = []
	var p: OptionButton = s.remote_pick
	for i in p.item_count:
		if not p.is_item_separator(i):
			out.append(p.get_item_text(i))
	return out


func _headers(s: Dictionary) -> Array:
	var out: Array = []
	var p: OptionButton = s.remote_pick
	for i in p.item_count:
		if p.is_item_separator(i) and p.get_item_text(i) != "":
			out.append(p.get_item_text(i))
	return out


## Pick a model the way a player does: click its entry (no typing).
func _pick(s: Dictionary, id: String) -> bool:
	var p: OptionButton = s.remote_pick
	for i in p.item_count:
		if not p.is_item_separator(i) and typeof(p.get_item_metadata(i)) == TYPE_STRING and str(p.get_item_metadata(i)) == id:
			p.select(i)
			p.item_selected.emit(i)
			return true
	return false


func _selected_id(s: Dictionary) -> String:
	var p: OptionButton = s.remote_pick
	return str(p.get_item_metadata(p.selected)) if p.selected >= 0 else ""


func _config(s: Dictionary) -> Dictionary:
	return _ms.build_config().players[1].controller


## The list match setup should show once a provider's mock list arrives: the fixture pages parsed and merged.
static func _expected(pid: String) -> Array:
	var pages: Array = []
	match pid:
		"anthropic":
			pages = Lists.anthropic_pages()
		"openai":
			pages = [Lists.openai_list()]
		"gemini":
			pages = Lists.gemini_pages()
		"openrouter":
			pages = [Lists.openrouter_catalog()]
	var found: Array = []
	for pg in pages:
		found.append_array(ModelList.parse(pid, pg).models)
	return ModelList.merge(pid, found)


func _serve_lists() -> void:
	var ap := Lists.anthropic_pages()
	var gp := Lists.gemini_pages()
	_mock.routes["/v1/models?limit=1000"] = {"chunks": [JSON.stringify(ap[0])]}
	_mock.routes["/v1/models?limit=1000&after_id=claude-opus-5"] = {"chunks": [JSON.stringify(ap[1])]}
	_mock.routes["/v1/models"] = {"chunks": [JSON.stringify(Lists.openai_list())]}
	_mock.routes["/v1beta/models?pageSize=1000"] = {"chunks": [JSON.stringify(gp[0])]}
	_mock.routes["/v1beta/models?pageSize=1000&pageToken=page%2F2%3D%3D"] = {"chunks": [JSON.stringify(gp[1])]}
	_mock.routes["/api/v1/models?supported_parameters=tools"] = {"chunks": [JSON.stringify(Lists.openrouter_catalog())]}


func _run() -> void:
	for env in Providers.key_envs():
		OS.unset_environment(env)
	root.gui_embed_subwindows = true   # so the screenshots show the open menus
	var bg := ColorRect.new()
	bg.color = Color(0.03, 0.03, 0.07)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(bg)
	_mock = Mock.new()
	checks["mock_listening"] = _mock.start()
	_serve_lists()
	_ms = MatchSetup.new()
	_ms.profile_dirs = [AiBotProfiles.DIR]
	_ms.list_base_override = {"anthropic": _mock.url(), "openai": _mock.url() + "/v1",
		"gemini": _mock.url() + "/v1beta/openai", "openrouter": _mock.url() + "/api/v1"}
	_ms.start.connect(func(_c): _started += 1)
	root.add_child(_ms)
	await _frames(2)
	var s: Dictionary = _ms._slots[1]
	var ci: int = MatchSetup.CONTROLLERS.map(func(c): return str(c[0])).find("Remote API model")
	s.ctrl.select(ci)
	s.ctrl.item_selected.emit(ci)
	await _frames(1)

	# 1. the default seat: Anthropic's built-in list by name, its default picked, no id field, its key variable
	checks["rows_shown"] = s.remote_box.visible and s.provider_row.visible and s.remote_pick_row.visible and s.model_info.visible
	checks["id_field_hidden"] = not s.remote_model_row.visible and not s.model_find_row.visible
	checks["four_providers"] = range(s.provider.item_count).map(func(i): return s.provider.get_item_text(i)) \
		== ["Anthropic", "OpenAI", "Google Gemini", "OpenRouter"]
	checks["default_anthropic"] = _ms.remote_provider(s) == "anthropic" and s.remote_model.text == "claude-sonnet-5-5" \
		and _selected_id(s) == "claude-sonnet-5-5" and s.key_env.text == "ANTHROPIC_API_KEY"
	notes["anthropic_builtin_labels"] = _labels(s)
	checks["readable_names"] = _labels(s) == ["Claude Sonnet 5.5  ·  balanced", "Claude Haiku 5.5  ·  fastest, cheapest",
		"Claude Opus 5.5  ·  strong", "Claude Fable 5.2  ·  strongest, priciest", MatchSetup.CUSTOM_MODEL_ITEM]
	checks["info_builtin"] = s.model_info.text.begins_with("claude-sonnet-5-5") and s.model_info.text.contains("built-in list")
	notes["info_builtin"] = s.model_info.text
	checks["no_key_blocks_start"] = _ms._warn.text.contains("Remote API slot has no key")
	_ms._start()
	await _frames(1)
	checks["start_blocked_without_key"] = _started == 0
	await _shot("remote_seat_anthropic")
	await _shot_list(s, "model_list_anthropic_builtin")
	s.provider.show_popup()
	await _shot("remote_seat_provider_menu")
	s.provider.get_popup().hide()
	# each provider, no key: its built-in list, its default preselected, a second model picked without typing
	var per := {}
	for pid in Providers.ORDER:
		_provider(s, pid)
		await _frames(1)
		var ids := Providers.model_ids(pid)
		var ok: bool = s.key_env.text == str(Providers.info(pid).api_key_env) and _items(s) == ids \
			and s.remote_model.text == ids[0] and _selected_id(s) == ids[0] and not s.remote_model_row.visible \
			and str(_config(s).provider) == pid and str(_config(s).model) == ids[0]
		ok = ok and _pick(s, ids[1]) and s.remote_model.text == ids[1] and str(_config(s).model) == ids[1] and not s.remote_model_row.visible
		per[pid] = ok
	checks["each_provider_builtin"] = per.values().all(func(v): return v)
	notes["each_provider_builtin"] = per

	# 2. with a key: the provider's own list
	var mock_seen := {}
	for pid in Providers.ORDER:
		_provider(s, pid)
		_type(s.key_value, FAKE)
		var n0: int = _mock.requests.size()
		var got: bool = await _until(func(): return str(_ms._slot_list(s).status) in ["ok", "failed"], 8000)
		await _frames(1)
		var want := _expected(pid)
		var reqs: Array = _mock.requests.slice(n0)
		var hdr: String = {"anthropic": "x-api-key: " + FAKE, "gemini": "x-goog-api-key: " + FAKE}.get(pid, "Authorization: Bearer " + FAKE)
		mock_seen[pid] = not reqs.is_empty() and reqs.all(func(r): return str(r.headers).contains(hdr) and not str(r.path).contains(FAKE))
		var ok: bool = got and str(_ms._slot_list(s).status) == "ok" and _items(s) == want.map(func(e): return str(e.id)) \
			and s.remote_model.text == ModelList.default_in(pid, want) and _selected_id(s) == s.remote_model.text \
			and s.model_info.text.contains("%d models from %s's list" % [want.size(), Providers.label(pid)]) \
			and not s.model_info.text.contains(FAKE)
		notes["fetched_" + pid] = {"status": _ms._slot_list(s).status, "count": _items(s).size(), "headers": _headers(s), "info": s.model_info.text}
		checks["fetched_" + pid] = ok
		if pid == "anthropic":
			await _shot("remote_seat_list_loaded")
		if pid != "openrouter":
			await _shot_list(s, "model_list_" + pid)
	checks["key_only_in_headers"] = mock_seen.values().all(func(v): return v) and mock_seen.size() == 4
	notes["key_only_in_headers"] = mock_seen
	# a model only the provider's own list has, picked without typing; the key reaches the config only by name
	_provider(s, "openai")
	await _until(func(): return str(_ms._slot_list(s).status) == "ok", 3000)
	var c: Dictionary = {}
	checks["pick_fetched_model"] = _pick(s, "gpt-6.2-astra") and str(_config(s).model) == "gpt-6.2-astra"
	c = _config(s)
	checks["pasted_key_by_name"] = str(c.provider) == "openai" and str(c.api_key_env) == "NEON_BRASS_API_KEY_P2" \
		and not JSON.stringify(c).contains(FAKE) and OS.get_environment("NEON_BRASS_API_KEY_P2") == FAKE
	notes["config_openai"] = c
	# OpenRouter: grouped by vendor, searchable
	_provider(s, "openrouter")
	await _until(func(): return str(_ms._slot_list(s).status) == "ok", 3000)
	await _frames(1)
	checks["openrouter_grouped"] = _headers(s).slice(0, 4) == ["Suggested", "Anthropic", "OpenAI", "Google"] \
		and _headers(s).has("Qwen") and _headers(s).has("MoonshotAI")
	checks["openrouter_find_shown"] = s.model_find_row.visible and _items(s).size() > MatchSetup.FIND_MIN
	await _shot_list(s, "model_list_openrouter")
	_type(s.model_find, "kimi")
	await _frames(1)
	var found := _items(s)
	notes["openrouter_search_kimi"] = found
	checks["openrouter_search"] = found == ["anthropic/claude-sonnet-5.5", "moonshotai/kimi-k3.1-pro", "moonshotai/kimi-k3"] \
		and _selected_id(s) == "anthropic/claude-sonnet-5.5"   # the current pick stays listed; a search does not change it
	await _shot_list(s, "model_list_openrouter_search")
	checks["pick_after_search"] = _pick(s, "moonshotai/kimi-k3.1-pro") and str(_config(s).model) == "moonshotai/kimi-k3.1-pro"
	_type(s.model_find, "")

	# 3. "Custom model id…": the id field, a typed id, kept across a provider switch with a typed env var name
	var last: int = s.remote_pick.item_count - 1
	checks["custom_is_last"] = s.remote_pick.get_item_text(last) == MatchSetup.CUSTOM_MODEL_ITEM
	s.remote_pick.select(last)
	s.remote_pick.item_selected.emit(last)
	await _frames(1)
	checks["custom_reveals_field"] = s.remote_model_row.visible and s.remote_model.text == "moonshotai/kimi-k3.1-pro"
	_type(s.remote_model, "qwen/qwen3.8-flash")
	await _frames(1)
	checks["typed_id_is_custom"] = s.remote_pick.selected == s.remote_pick.item_count - 1 and s.remote_model_row.visible \
		and str(_config(s).model) == "qwen/qwen3.8-flash"
	await _shot("remote_seat_custom_id")
	_type(s.key_env, "MY_ROUTER_KEY")
	_provider(s, "gemini")
	checks["typed_id_and_env_survive_switch"] = s.remote_model.text == "qwen/qwen3.8-flash" and s.key_env.text == "MY_ROUTER_KEY" \
		and s.remote_model_row.visible
	var cq := _config(s)
	checks["typed_id_in_config"] = str(cq.provider) == "gemini" and str(cq.model) == "qwen/qwen3.8-flash"
	await _until(func(): return str(_ms._slot_list(s).status) == "ok", 3000)
	checks["pick_ends_custom"] = _pick(s, "gemini-4-neon") and not s.remote_model_row.visible and str(_config(s).model) == "gemini-4-neon"

	# 4. a list call that fails: the built-in list, and why
	_type(s.key_env, "")
	_mock.routes["/v1/models"] = {"status": 401, "chunks": [JSON.stringify({"error": {"message": "Incorrect API key provided: %s." % FAKE2,
		"type": "invalid_request_error", "param": null, "code": "invalid_api_key"}})]}
	_type(s.key_value, FAKE2)
	_provider(s, "openai")
	var failed: bool = await _until(func(): return str(_ms._slot_list(s).status) == "failed", 8000)
	await _frames(1)
	notes["failed_info"] = s.model_info.text
	checks["failure_falls_back"] = failed and _items(s) == Providers.model_ids("openai") and s.remote_model.text == "gpt-6.2-sol" \
		and s.model_info.text.contains("couldn't load OpenAI's list (key rejected): built-in list") and not s.model_info.text.contains(FAKE2)
	await _shot("remote_seat_list_failed")

	# 5. a key that belongs to another provider
	_type(s.key_value, "sk-ant-api03-" + FAKE)
	await _frames(1)
	var line: String = s.key_status.text
	notes["mismatch_line"] = line
	checks["key_mismatch_named"] = line.contains("looks like a key for Anthropic, but the provider is OpenAI") \
		and not line.contains(FAKE)
	await _shot("remote_seat_key_mismatch")

	# 6. no model blocks START; a remote profile hides the provider and model pickers
	_type(s.key_value, FAKE)
	await _until(func(): return str(_ms._slot_list(s).status) == "ok", 3000)
	last = s.remote_pick.item_count - 1
	s.remote_pick.select(last)
	s.remote_pick.item_selected.emit(last)
	_type(s.remote_model, "")
	checks["no_model_warns"] = _ms._warn.text.contains("has no model")
	_ms._start()
	await _frames(1)
	checks["start_blocked_without_model"] = _started == 0
	checks["start_after_pick"] = _pick(s, "gpt-6-luna") and not s.remote_model_row.visible
	_ms._start()
	await _frames(1)
	checks["start_with_key_and_model"] = _started == 1
	var pi := -1
	for i in _ms._profiles.size():
		if str(_ms._profiles[i].name) == "sonnet-plain":
			pi = i
	var pc: int = MatchSetup.CONTROLLERS.map(func(c): return str(c[0])).find("Bot profile")
	s.ctrl.select(pc)
	s.ctrl.item_selected.emit(pc)
	s.profile.select(pi)
	s.profile.item_selected.emit(pi)
	checks["profile_hides_pickers"] = pi >= 0 and s.remote_box.visible and not s.provider_row.visible \
		and not s.remote_pick_row.visible and not s.remote_model_row.visible and not s.model_find_row.visible \
		and not s.model_info.visible and _ms.remote_provider(s) == "anthropic"
	_ms.queue_free()
	await _frames(1)

	# 7. the online seat pages (Play Online: create, join, quick match; docs/online.md) are this screen with one seat:
	#    the same picker, the same list from the provider, a model picked without typing
	_serve_lists()   # section 4 left OpenAI's list failing
	var online_ok := {}
	for mode in ["create", "join", "quick"]:
		_ms = MatchSetup.new()
		_ms.online = mode
		_ms.profile_dirs = [AiBotProfiles.DIR]
		_ms.list_base_override = {"anthropic": _mock.url(), "openai": _mock.url() + "/v1",
			"gemini": _mock.url() + "/v1beta/openai", "openrouter": _mock.url() + "/api/v1"}
		var emitted: Array = []
		_ms.start.connect(func(cfg: Dictionary): emitted.append(cfg))
		root.add_child(_ms)
		await _frames(2)
		_ms.select_controller(0, "Remote API model")
		await _frames(1)
		var o: Dictionary = _ms._slots[0]
		var ok: bool = not (_ms._slots[1].ctrl as Control).is_visible_in_tree() and (o.remote_pick as Control).is_visible_in_tree() \
			and o.provider_row.visible and o.remote_pick_row.visible and o.model_info.visible and not o.remote_model_row.visible \
			and o.remote_model.text == "claude-sonnet-5-5" and _selected_id(o) == "claude-sonnet-5-5"
		ok = ok and _pick(o, "claude-haiku-5-5") and str(_ms.build_config().players[0].controller.model) == "claude-haiku-5-5"
		if mode == "create":
			_provider(o, "openai")
			_type(o.key_value, FAKE)
			var loaded: bool = await _until(func(): return str(_ms._slot_list(o).status) == "ok", 8000)
			await _frames(1)
			ok = ok and loaded and _items(o) == _expected("openai").map(func(e): return str(e.id)) \
				and o.remote_model.text == "gpt-6.2-sol" and _pick(o, "gpt-6.2-astra") and not o.remote_model_row.visible
			await _shot_list(o, "online_seat_model_list")
			_ms._start()
			await _frames(1)
			var oc: Dictionary = emitted[0].players[0].controller if emitted.size() == 1 else {}
			ok = ok and str(oc.get("provider", "")) == "openai" and str(oc.get("model", "")) == "gpt-6.2-astra" \
				and str(oc.get("api_key_env", "")) == "NEON_BRASS_API_KEY_P1" and not JSON.stringify(oc).contains(FAKE)
			notes["online_create_config"] = oc
		online_ok[mode] = ok
		_ms.queue_free()
		await _frames(1)
	checks["online_seat_pages_pick"] = online_ok.values().all(func(v): return v) and online_ok.size() == 3
	notes["online_seat_pages_pick"] = online_ok
	_mock.stop()
	OS.unset_environment("NEON_BRASS_API_KEY_P2")
	OS.unset_environment("NEON_BRASS_API_KEY_P1")
	var ok := true
	for k in checks:
		ok = ok and bool(checks[k])
	var out := JSON.stringify({"remote_seat_check": "pass" if ok else "fail", "checks": checks, "notes": notes})
	checks["no_key_in_output"] = not out.contains(FAKE) and not out.contains(FAKE2)
	ok = ok and bool(checks.no_key_in_output)
	print(JSON.stringify({"remote_seat_check": "pass" if ok else "fail", "checks": checks, "notes": notes}))
	quit(0 if ok else 1)
