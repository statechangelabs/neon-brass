extends RefCounted
## Circuit adoption (docs/circuit.md): Save to Circuit serialization, Core Soul + addendum composition without touching
## the rules-only system prompt, and the env-only broker handoff (seat.server.base_url / key_env never in config).

const Save := preload("res://ai/save_to_circuit.gd")
const Orders := preload("res://ai/orders.gd")
const Profiles := preload("res://ai/bot_profiles.gd")
const Ctl := preload("res://ai/llm_controller.gd")
const Factory := preload("res://ai/controller_factory.gd")
const ReplayIO := preload("res://runner/replay_io.gd")
const Fixtures := preload("res://ai/dev/fixtures.gd")

const EVAL_SEAT := {"type": "llm", "backend": "ollama", "model": "stub", "prompt": "rules", "plan": true, "max_commands": 12,
	"advisor": false, "advisor_pick": false}


class StubClient extends RefCounted:
	var backend := "stub"
	var model := "stub"
	var native_tools := true
	var hybrid_prompt := false
	var extra := {}


func run(t) -> bool:
	# --- Core Soul + optional Neon Brass addendum -------------------------------------------------------------------
	t.eq(Orders.entrant_strategy("Be bold.", "Rush."), "Core soul: Be bold. Neon Brass addendum: Rush.", "soul and addendum labelled")
	t.eq(Orders.entrant_strategy("Be bold.", ""), "Be bold.", "soul alone")
	t.eq(Orders.entrant_strategy("", "Rush."), "Rush.", "addendum alone")
	t.eq(Orders.entrant_strategy("  Only   soul. ", ""), "Only soul.", "whitespace collapsed")
	t.check(Orders.entrant_strategy("x".repeat(300), "y".repeat(300)).length() <= Orders.STRATEGY_MAX_CHARS, "a full 600-character entrant fits")
	var prof := Profiles.parse("---\nname: entrant\nmodel: ollama:qwen3:1.7b\n---\n" + Orders.entrant_strategy("Stay calm.", "Rush their base.") + "\n", "entrant.md")
	t.check(prof.ok, "a composed entrant is a valid profile: %s" % str(prof.get("error", "")))
	for cs in [["v1", "mid_game", "suits"], ["v2", "v2_mid_game", "hackers"]]:
		var obs: Dictionary = Fixtures.load_fixture(cs[1])
		var ctx := {"tick": int(obs.get("tick", 0)), "max_ticks": 36000}
		var eval = Ctl.new(0, EVAL_SEAT, cs[2], StubClient.new())
		var esys: String = eval.build_messages(obs, ctx)[0].content
		var c = Ctl.new(0, prof.profile.controller, cs[2], StubClient.new())
		var msgs: Array = c.build_messages(obs, ctx)
		t.eq(msgs[0].content, esys, "%s: rules-only system prompt is byte-identical" % cs[0])
		t.eq(c.prompt_meta().system_hash, eval.prompt_meta().system_hash, "%s: same system_hash" % cs[0])
		t.check(String(msgs[1].content).contains("- Strategy: Core soul: Stay calm. Neon Brass addendum: Rush their base."), "%s: composed strategy in ORDERS" % cs[0])
		t.check(not String(msgs[0].content).contains("Stay calm"), "%s: soul never enters system prompt" % cs[0])

	# --- Save to Circuit -------------------------------------------------------------------------------------------
	var controller := {"type": "remote_api", "provider": "anthropic", "model": "claude-sonnet-4-5",
		"api_key_env": "ANTHROPIC_API_KEY", "base_url": "http://127.0.0.1:9999/v1", "api_key": "sk-secret-do-not-export",
		"headers": {"Authorization": "Bearer sk-secret-do-not-export"}}
	var r: Dictionary = Save.serialize({"name": "Velvet Bluff", "maker": "Ray", "story": "Born in a late-night session.",
		"controller": controller, "soul": " Stay calm.\r\nQuantify odds. ", "addendum": "Raise aggressively when holding three matching digits.",
		"temperature": 0.5, "max_tokens": 800})
	t.check(r.ok, "valid bot serializes: %s" % str(r.error))
	var p: Dictionary = r.payload
	t.eq([p.schema, p.source_game, p.name, p.service, p.model], ["circuit.save-to-circuit/v1", "neon-brass", "Velvet Bluff", "anthropic", "claude-sonnet-4-5"], "schema and identity")
	t.eq(p.soul, "Stay calm.\nQuantify odds.", "soul normalized like Circuit")
	t.eq(p.addendum, "Raise aggressively when holding three matching digits.", "addendum stays separate")
	t.eq(p.inference_params, {"temperature": 0.5, "max_tokens": 800}, "inference params carried")
	t.eq(Save.assert_no_secrets(p), "", "payload has no secrets or endpoints")
	var txt := JSON.stringify(p)
	for bad in ["sk-secret", "127.0.0.1", "ANTHROPIC_API_KEY", "base_url", "api_key_env", "api_key", "headers", "key_env"]:
		t.check(not txt.contains(bad), "payload has no %s" % bad)
	# forbidden input keys never get copied
	var dirty: Dictionary = Save.serialize({"name": "Dirty", "service": "openrouter", "model": "m", "soul": "s", "addendum": "a",
		"api_key": "sk-abc", "base_url": "http://10.0.0.9:8000/v1", "key_env": "MY_SECRET", "token": "tok", "headers": {"X": "y"}}).payload
	t.eq(Save.assert_no_secrets(dirty), "", "stripped payload is clean")
	t.check(not JSON.stringify(dirty).contains("sk-abc") and not JSON.stringify(dirty).contains("10.0.0.9"), "dirty inputs stripped")
	t.eq(Save.service_of_controller({"type": "remote_api", "provider": "gemini"}), "google", "gemini provider -> google service")
	t.eq(Save.service_of_controller({"type": "llm", "backend": "mlx"}), "omlx", "mlx -> omlx")
	t.check(not Save.serialize({"name": "", "service": "anthropic", "model": "m"}).ok, "name required")
	t.check(not Save.serialize({"name": "x", "service": "acme", "model": "m"}).ok, "service must be supported")
	t.check(not Save.serialize({"name": "x", "service": "openai", "model": ""}).ok, "model required")
	t.check(not Save.serialize({"name": "x", "service": "openai", "model": "m", "temperature": 3}).ok, "temperature range")
	t.check(Save.assert_no_secrets({"inference_params": {"max_tokens": 10}}) == "", "max_tokens is a safe count field")
	t.check(Save.assert_no_secrets({"base_url": "http://x"}).contains("base_url"), "base_url rejected by assert_no_secrets")
	var folder := "user://save_to_circuit_test"
	var w: Dictionary = Save.write_file({"name": "Velvet Bluff", "service": "anthropic", "model": "claude-sonnet-4-5", "soul": "Stay calm.", "addendum": "Raise."}, folder)
	t.check(w.ok and FileAccess.file_exists(w.path), "writes a JSON file: %s" % str(w.get("error", "")))
	if w.ok:
		var back: Variant = JSON.parse_string(FileAccess.get_file_as_string(w.path))
		t.check(back is Dictionary and back.schema == Save.SCHEMA and not str(back).contains("http"), "file holds the portable payload")
		DirAccess.remove_absolute(w.path)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(folder))

	# --- verify_from replay config strips private seat data --------------------------------------------------------
	var rc := {"seed": 7, "circuit": {"names": ["A", "B"]}, "ruleset": "v2",
		"players": [
			{"faction": "hackers", "team": "a", "controller": {"type": "llm", "backend": "openai_compat", "model": "m",
				"prompt": "rules", "base_url": "http://127.0.0.1:9/v1", "api_key_env": "TOKEN_ENV", "api_key": "k",
				"headers": {"X": "y"}, "strategy": "secret strategy", "orders": [{"tick": 0, "text": "secret order"}],
				"memory": "m", "coaching": "c", "skills": [{"name": "s", "text": "t"}], "profile": "p",
				"temperature": 0.7, "max_tokens": 256, "effort": "high", "settings": {"temperature": 0.7}, "max_think_ms": 20000}},
			{"faction": "suits", "controller": {"type": "scripted", "level": "hard"}},
		]}
	var pub: Dictionary = ReplayIO.public_config(rc)
	var pc: Dictionary = pub.players[0].controller
	for k in ["base_url", "api_key_env", "api_key", "headers", "token", "strategy", "orders", "memory", "coaching", "skills",
			"temperature", "max_tokens", "effort", "settings"]:
		t.check(not pc.has(k), "verify_from replay config has no %s" % k)
	t.eq(pc.get("model"), "m", "public controller keeps the model")
	t.eq(pc.get("prompt"), "rules", "rules-only prompt style stays")
	t.eq(pub.players[0].get("faction"), "hackers", "public config keeps factions for verification")
	t.eq(pub.players[0].get("team"), "a", "public config keeps teams for verification")
	var standalone := {"players": [{"faction": "hackers", "controller": {"type": "llm", "temperature": 0.5, "strategy": "keep"}}]}
	t.eq(ReplayIO.public_config(standalone), standalone, "standalone replays are unchanged")

	# --- broker runtime handoff: env only, never in config ---------------------------------------------------------
	var url_key := "NEON_BRASS_RUNTIME_BASE_URL_0"
	var env_key := "NEON_BRASS_RUNTIME_KEY_ENV_0"
	var token_env := "NB_TEST_RUNTIME_TOKEN"
	var old_url := OS.get_environment(url_key)
	var old_env := OS.get_environment(env_key)
	var old_tok := OS.get_environment(token_env)
	var token := "cbk_" + "ab".repeat(32)
	OS.set_environment(url_key, "http://127.0.0.1:54321/v1")
	OS.set_environment(env_key, token_env)
	OS.set_environment(token_env, token)
	var cfg := {"type": "llm", "backend": "openai_compat", "model": "claude-sonnet-4-5", "prompt": "rules", "plan": true,
		"max_commands": 12, "advisor": false, "advisor_pick": false, "circuit_runtime_env": true}
	var ctl = Factory.create(cfg, 0)
	t.eq(ctl.client.base_url, "http://127.0.0.1:54321/v1", "broker base_url resolved from environment")
	t.eq(ctl.client.api_key, token, "ephemeral token read from its env var")
	t.check(not cfg.has("base_url") and not cfg.has("api_key_env"), "the match config is not mutated")
	var missing_env := "MISSING_CIRCUIT_SECRET_VAR"
	OS.set_environment("NEON_BRASS_RUNTIME_KEY_ENV_1", missing_env)
	var rcfg := {"type": "remote_api", "provider": "anthropic", "model": "claude-sonnet-5-5", "circuit_runtime_env": true}
	var resolved: Dictionary = Factory.resolve_runtime(rcfg, 1)
	t.eq(resolved.get("api_key_env"), missing_env, "key env resolved in memory")
	var cli: RefCounted = Factory.make_client(resolved)
	var probe: Dictionary = await cli.probe()
	t.eq(probe.get("error"), "missing_api_key", "missing broker token names no env var")
	t.check(not String(probe.get("error", "")).contains(missing_env), "no key_env leaks in the error")
	# Direct hosted seat (circuit/matches/hosted.json): its named key env survives the Python filter and resolves.
	var anth_key := "ANTHROPIC_API_KEY"
	var anth_env := "NEON_BRASS_RUNTIME_KEY_ENV_2"
	var old_anth := OS.get_environment(anth_key)
	var old_anth_env := OS.get_environment(anth_env)
	OS.set_environment(anth_key, "sk-ant-direct-test")
	OS.set_environment(anth_env, anth_key)
	var direct_cfg := {"type": "remote_api", "provider": "anthropic", "model": "claude-sonnet-5-5",
		"circuit_runtime_env": true}
	var direct_ctl = Factory.create(direct_cfg, 2)
	t.eq(direct_ctl.client.api_key, "sk-ant-direct-test", "direct hosted seat reads its exact named key env")
	var direct_probe: Dictionary = await direct_ctl.client.probe()
	t.eq(direct_probe.get("ok"), true, "direct hosted anthropic seat is not missing_api_key")
	OS.set_environment(anth_key, old_anth)
	OS.set_environment(anth_env, old_anth_env)
	OS.set_environment(url_key, old_url)
	OS.set_environment(env_key, old_env)
	OS.set_environment(token_env, old_tok)
	OS.set_environment("NEON_BRASS_RUNTIME_KEY_ENV_1", "")
	return true
