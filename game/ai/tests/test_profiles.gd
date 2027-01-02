extends RefCounted
## Bot profiles (docs/profiles.md, #57): parsing, validation, the controller config a profile plays with, folder
## loading (bad files skipped, never fatal), the CLI shorthand, and the prompt invariants: a profile never changes the
## system prompt (it is the eval seat's, same system_hash), and its prompt reaches the model only as the ORDERS block.

const Profiles = preload("res://ai/bot_profiles.gd")
const Orders = preload("res://ai/orders.gd")
const Ctl = preload("res://ai/llm_controller.gd")
const Cli = preload("res://runner/cli.gd")
const RFactory = preload("res://runner/factory.gd")
const Fixtures = preload("res://ai/dev/fixtures.gd")

const TMP := "user://profiles_test"
## The eval seat (harness/batches/eval_v2_*.json): what every profile's system prompt must equal.
const EVAL_SEAT := {"type": "llm", "backend": "ollama", "model": "stub", "prompt": "rules", "plan": true, "max_commands": 12,
	"advisor": false, "advisor_pick": false}
## sha256 (first 16 hex) of that seat's v1 system prompt, native tools (docs/orders.md "Benchmark identity"). v1 is
## frozen, so the hash is too; v2's rules text follows game/data/v2 (balance rounds move it), so v2 is checked against
## the eval seat built from the same data instead.
const EVAL_SYSTEM_SHA_V1 := "bead8d586d568d53"


class StubClient extends RefCounted:
	var backend := "stub"
	var model := "stub"
	var native_tools := true
	var hybrid_prompt := false
	var extra := {}


static func _doc(settings: String, prompt: String = "") -> String:
	return "---\n" + settings + "\n---\n" + prompt


static func _p(settings: String, prompt: String = "", path: String = "res://ai/profiles/x.md") -> Dictionary:
	return Profiles.parse(_doc(settings, prompt), path)


func _bad(t, settings: String, prompt: String, want: String, what: String) -> void:
	var r := _p(settings, prompt)
	t.check(not r.ok and String(r.get("error", "")).contains(want), "%s -> error containing '%s' (got %s)" % [what, want, r])


func run(t) -> bool:
	# --- the shipped examples ------------------------------------------------------------------------------------------
	var all: Dictionary = Profiles.load_all([Profiles.DIR])
	t.eq(all.errors, [], "every shipped profile parses")
	var by := {}
	for p in all.profiles:
		by[p.name] = p
	t.check(by.has("qwen3-plain") and by.has("qwen3-rusher") and by.has("sonnet-plain") and by.has("sonnet-rusher"), "the four example profiles: %s" % [by.keys()])
	t.eq(by["qwen3-plain"].controller.get("model"), by["qwen3-rusher"].controller.get("model"), "same model with and without a prompt")
	t.eq(by["qwen3-plain"].prompt, "", "qwen3-plain has no prompt")
	t.check(String(by["qwen3-rusher"].prompt).length() > 200, "qwen3-rusher has a strong prompt")
	t.eq(by["qwen3-rusher"].kind, "local", "a local model")
	t.eq(by["sonnet-rusher"].kind, "network", "a network model")
	t.eq(by["sonnet-rusher"].prompt, by["qwen3-rusher"].prompt, "local vs network with the prompt held fixed")
	t.check(by["sonnet-rusher"].paid and not by["qwen3-rusher"].paid, "remote models are marked paid")
	for p in all.profiles:
		t.eq(String(p.file).get_file(), p.name + ".md", "profile %s lives in %s.md" % [p.name, p.name])
		t.check(String(p.prompt).length() <= Orders.STRATEGY_MAX_CHARS, "profile %s respects the strategy cap" % p.name)

	# --- parsing ---------------------------------------------------------------------------------------------------------
	var ok := _p("# a comment\nname: x\nmodel: qwen3-1.7b   # trailing comment\ndescription: \"Quoted # not a comment\"\n\nbackend: ollama",
		"<!-- a note for people -->\n  Rush\n\n  them.  ")
	t.check(ok.ok, "comments, quotes and blank lines parse: %s" % [ok])
	if ok.ok:
		t.eq(ok.profile.description, "Quoted # not a comment", "a quoted value keeps its #")
		t.eq(ok.profile.prompt, "Rush them.", "HTML comments dropped, whitespace collapsed")
		t.eq(ok.profile.controller.model, "qwen3:1.7b", "catalog id on ollama -> its tag")
		t.eq(ok.profile.ollama, "qwen3:1.7b", "the ollama tag is recorded")
	var crlf := Profiles.parse("﻿\r\n---\r\nname: x\r\nmodel: qwen3-1.7b\r\n---\r\nGo.\r\n", "x.md")
	t.check(crlf.ok and crlf.profile.prompt == "Go.", "BOM and CRLF line endings")
	t.check(not Profiles.parse("name: x\nmodel: qwen3-1.7b\n", "x.md").ok, "no front matter -> error")
	t.check(String(Profiles.parse("---\nname: x\nmodel: qwen3-1.7b\n", "x.md").get("error", "")).contains("never end"), "unclosed settings -> error")
	_bad(t, "name: x\nmodle: qwen3-1.7b", "", "unknown setting 'modle'", "a typo in a key")
	_bad(t, "name: x\nmodel: qwen3-1.7b\nmodel: qwen3-4b", "", "set twice", "a duplicate key")
	_bad(t, "name: x\njust words", "", "expected 'key: value'", "a line without a colon")
	_bad(t, "model: qwen3-1.7b", "", "'name' is missing", "no name")
	_bad(t, "name: X Bot\nmodel: qwen3-1.7b", "", "lowercase", "a bad name")
	t.check(String(Profiles.parse(_doc("name: other\nmodel: qwen3-1.7b"), "res://ai/profiles/x.md").get("error", "")).contains("must match the file name"), "name must match the file")
	t.check(Profiles.parse(_doc("name: other\nmodel: qwen3-1.7b"), "").ok, "no path (a string) -> no file-name check")
	_bad(t, "name: x", "", "'model' is missing", "no model")
	_bad(t, "name: x\nmodel: gpt-9000", "", "not a catalog id", "an unknown model")
	_bad(t, "name: x\nmodel: neon-brass-qwen3-1.7b-ft", "", "placeholder", "a placeholder catalog model")
	_bad(t, "name: x\nmodel: qwen3-4b-instruct-2507\nbackend: ollama", "", "not one of", "a backend the entry lacks")
	_bad(t, "name: x\nmodel: ollama:qwen3:1.7b\nbackend: ollama", "", "catalog ids only", "backend with a model reference")
	_bad(t, "name: x\nmodel: ollama:", "", "ollama:<tag>", "ollama without a tag")
	_bad(t, "name: x\nmodel: local:notes.txt", "", ".gguf", "local: without a gguf")
	_bad(t, "name: x\nmodel: qwen3-1.7b\nbase_url: 127.0.0.1:8080", "", "http://", "a base_url without a scheme")
	_bad(t, "name: x\nmodel: remote:anthropic:claude-sonnet-5-5\napi_key_env: sk-ant-abc123", "", "NAME of an environment variable", "a key pasted as api_key_env")
	_bad(t, "name: x\nmodel: qwen3-1.7b\napi_key_env: MY_KEY", "", "remote models only", "api_key_env on a local model")
	_bad(t, "name: x\nmodel: remote:anthropic", "", "remote:<provider>:<model>", "remote without a model")
	_bad(t, "name: x\nmodel: remote:acme:big-1", "", "give its base_url and api_key_env", "an unknown provider without an endpoint")
	_bad(t, "name: x\nmodel: qwen3-1.7b\nmode: cheat", "", "mode 'cheat'", "an unknown mode")
	_bad(t, "name: x\nmodel: qwen3-1.7b\nmode: benchmark", "Rush.", "ignores the prompt", "benchmark mode with a prompt")
	_bad(t, "name: x\nmodel: qwen3-1.7b\ndecision_interval: 0", "", "decision_interval", "decision_interval below 1")
	_bad(t, "name: x\nmodel: qwen3-1.7b\ndecision_interval: 500", "", "from 1 to 200", "decision_interval above the wait cap")
	_bad(t, "name: x\nmodel: qwen3-1.7b\ndecision_interval: soon", "", "whole number", "decision_interval not a number")
	_bad(t, "name: x\nmodel: qwen3-1.7b\nmax_think_ms: 10", "", "max_think_ms", "max_think_ms too small")
	_bad(t, "name: x\nmodel: qwen3-1.7b\ntemperature: 3", "", "temperature", "temperature out of range")
	_bad(t, "name: x\nmodel: qwen3-1.7b\nmax_tokens: 0", "", "max_tokens", "max_tokens out of range")
	_bad(t, "name: x\nmodel: qwen3-1.7b\ndescription: " + "d".repeat(Profiles.DESCRIPTION_MAX + 1), "", "description", "a long description")
	var cap := Orders.STRATEGY_MAX_CHARS
	_bad(t, "name: x\nmodel: qwen3-1.7b", "w".repeat(cap + 1), "the limit is %d" % cap, "a prompt over the strategy cap")
	t.check(_p("name: x\nmodel: qwen3-1.7b", "w".repeat(cap)).ok, "a prompt at exactly the cap is fine")

	# --- model references and the controller config -------------------------------------------------------------------
	var c1: Dictionary = _p("name: x\nmodel: qwen3-1.7b\nbackend: llama_server", "Rush.").profile
	var cfg: Dictionary = c1.controller
	for k in Profiles.SEAT:
		t.eq(cfg.get(k), Profiles.SEAT[k], "profile seat key " + k)
	t.eq([cfg.type, cfg.backend, cfg.model, cfg.max_think_ms], ["llm", "llama_server", "Qwen3-1.7B-Q8_0", 20000], "catalog id on llama-server")
	t.eq([cfg.mode, cfg.strategy, cfg.profile], ["strategy", "Rush.", "x"], "a prompt -> strategy mode with the prompt as the strategy")
	t.check(String(c1.gguf).ends_with("Qwen__Qwen3-1.7B-GGUF/Qwen3-1.7B-Q8_0.gguf"), "the GGUF a llama-server needs: " + String(c1.get("gguf", "")))
	var bench: Dictionary = _p("name: x\nmodel: qwen3-1.7b").profile
	t.check(not bench.controller.has("mode") and not bench.controller.has("strategy"), "no prompt -> benchmark, nothing added")
	t.eq(bench.backend, "ollama", "a catalog id defaults to its entry's first backend")
	var co: Dictionary = _p("name: x\nmodel: qwen3-1.7b\nmode: coached\ndecision_interval: 60\nmax_think_ms: 8000\ntemperature: 0.2\nmax_tokens: 512", "Hold.").profile.controller
	t.eq([co.mode, co.strategy, co.default_wait_ticks, co.max_think_ms, co.temperature, co.max_tokens], ["coached", "Hold.", 60, 8000, 0.2, 512], "optional settings")
	var lan: Dictionary = _p("name: x\nmodel: openai_compat:qwen3\nbase_url: http://10.0.0.5:8000/v1").profile
	t.eq([lan.controller.type, lan.controller.backend, lan.controller.model, lan.controller.base_url, lan.kind], ["llm", "openai_compat", "qwen3", "http://10.0.0.5:8000/v1", "network"], "an endpoint on the network")
	t.check(lan.custom_url, "custom_url marks a profile that names its server")
	var srv: Dictionary = _p("name: x\nmodel: qwen3-1.7b\nbackend: llama_server\nbase_url: http://127.0.0.1:18090").profile
	t.check(not srv.has("gguf") and srv.kind == "local", "a catalog model on a named server: nothing to start")
	var loc: Dictionary = _p("name: x\nmodel: local:my-model.gguf").profile
	t.eq([loc.controller.backend, loc.controller.model], ["llama_server", "my-model"], "local: gguf")
	t.check(String(loc.gguf).ends_with("models/local/my-model.gguf"), "local: points at the local models folder")
	var ol: Dictionary = _p("name: x\nmodel: ollama:mistral:7b").profile
	t.eq([ol.controller.backend, ol.controller.model, ol.controller.base_url], ["ollama", "mistral:7b", "http://127.0.0.1:11434"], "ollama:<tag>")
	var an: Dictionary = _p("name: x\nmodel: remote:anthropic:claude-sonnet-5-5").profile.controller
	t.eq([an.type, an.provider, an.model, an.api_key_env, an.max_think_ms, an.has("base_url")], ["remote_api", "anthropic", "claude-sonnet-5-5", "ANTHROPIC_API_KEY", 30000, false], "remote anthropic")
	var orr: Dictionary = _p("name: x\nmodel: remote:openrouter:anthropic/claude-sonnet-5.5").profile.controller
	t.eq([orr.provider, orr.model, orr.api_key_env, orr.base_url], ["openrouter", "anthropic/claude-sonnet-5.5", "OPENROUTER_API_KEY", "https://openrouter.ai/api/v1"], "remote openrouter")
	var gem: Dictionary = _p("name: x\nmodel: remote:gemini:gemini-4-hydrogen").profile
	t.eq([gem.controller.provider, gem.controller.model, gem.controller.api_key_env, gem.controller.base_url, gem.kind, gem.paid],
		["gemini", "gemini-4-hydrogen", "GEMINI_API_KEY", "https://generativelanguage.googleapis.com/v1beta/openai", "network", true], "remote gemini (#75)")
	var oai: Dictionary = _p("name: x\nmodel: remote:openai:gpt-6.2-sol").profile.controller
	t.eq([oai.provider, oai.model, oai.api_key_env, oai.base_url], ["openai", "gpt-6.2-sol", "OPENAI_API_KEY", "https://api.openai.com/v1"], "remote openai")
	t.eq(_p("name: x\nmodel: remote:gemini:gemini-3.5-flash-lite\napi_key_env: MY_GEMINI_KEY").profile.controller.api_key_env, "MY_GEMINI_KEY", "a profile may name its own key env var")
	t.check(_p("name: x\nmodel: remote:acme:big-1\nbase_url: https://api.acme.test/v1\napi_key_env: ACME_KEY").ok, "an unknown provider with its endpoint and key env")
	t.check(String(_p("name: x\nmodel: remote:acme:big-1").error).contains("anthropic, openai, gemini, openrouter"), "the error names all four providers")
	t.check(not JSON.stringify(by["sonnet-rusher"].controller).contains("sk-"), "a profile config carries a key's env var name, never a key")

	# --- folders: bad files are skipped and reported ---------------------------------------------------------------------
	DirAccess.make_dir_recursive_absolute(TMP)
	for f in DirAccess.get_files_at(TMP):
		DirAccess.remove_absolute(TMP.path_join(f))
	_write("good-one.md", _doc("name: good-one\nmodel: qwen3-1.7b", "Expand early."))
	_write("bad-one.md", "not a profile")
	_write("qwen3-plain.md", _doc("name: qwen3-plain\nmodel: qwen3-4b"))   # the shipped name again
	_write("notes.txt", "ignored: not .md")
	var two: Dictionary = Profiles.load_all([Profiles.DIR, TMP])
	t.eq(two.profiles.map(func(p): return p.name).filter(func(n): return n == "good-one"), ["good-one"], "a good file in a second folder loads")
	t.eq(two.errors.size(), 2, "two bad files reported: %s" % [two.errors])
	t.check(two.errors.any(func(e): return String(e.file).ends_with("bad-one.md")), "a broken file is named")
	t.check(two.errors.any(func(e): return String(e.error).contains("already used")), "a duplicate name is named")
	t.eq(by["qwen3-plain"].controller.model, two.profiles.filter(func(p): return p.name == "qwen3-plain")[0].controller.model, "the first folder wins a duplicate name")
	t.check(Profiles.find("good-one", [TMP]).ok, "find by name")
	t.check(String(Profiles.find("bad-one", [TMP]).error).contains("invalid"), "find names an invalid file's problem")
	t.check(String(Profiles.find("nobody", [TMP]).error).contains("no bot profile named 'nobody'"), "find: not found")
	t.eq(Profiles.load_all(["user://no_such_dir"]), {"profiles": [], "errors": []}, "a missing folder is empty, not an error")
	for f in DirAccess.get_files_at(TMP):
		DirAccess.remove_absolute(TMP.path_join(f))
	DirAccess.remove_absolute(TMP)

	# --- CLI: --p0=profile:<name> -----------------------------------------------------------------------------------------
	t.eq(Cli.controller_from_shorthand("profile:qwen3-rusher"), by["qwen3-rusher"].controller, "--p0=profile:<name> gives the profile's config")
	var miss: Dictionary = Cli.controller_from_shorthand("profile:nobody")
	t.check(miss.type == "invalid" and String(miss.error).contains("nobody"), "an unknown profile is an error, not a silent default")
	var made: Dictionary = RFactory.make_controller(miss, 0, {})
	t.check(made.controller == null and String(made.error).contains("nobody"), "the runner refuses it with the reason")

	# --- prompt invariants: the eval seat's system prompt, the prompt only as the ORDERS block -----------------------------
	for cs in [["v1", "mid_game", "suits", 72000], ["v2", "v2_mid_game", "hackers", 24000]]:
		var obs: Dictionary = Fixtures.load_fixture(cs[1])
		var ctx := {"tick": int(obs.get("tick", 0)), "max_ticks": int(cs[3])}
		var seat = Ctl.new(0, EVAL_SEAT, cs[2], StubClient.new())
		var sm: Array = seat.build_messages(obs, ctx)
		if cs[0] == "v1":
			t.eq(String(sm[0].content).sha256_text().left(16), EVAL_SYSTEM_SHA_V1, "v1: eval seat system prompt is the documented one")
		for p in all.profiles:
			var c = Ctl.new(0, p.controller, cs[2], StubClient.new())
			var m: Array = c.build_messages(obs, ctx)
			t.eq(m[0].content, sm[0].content, "%s %s: system prompt = the eval seat's" % [cs[0], p.name])
			t.eq(c.prompt_meta().system_hash, seat.prompt_meta().system_hash, "%s %s: same system_hash" % [cs[0], p.name])
			if String(p.prompt) == "":
				t.eq(m[1].content, sm[1].content, "%s %s: no prompt -> the eval seat's user message byte for byte" % [cs[0], p.name])
				continue
			var block := Orders.block(p.prompt, "", -1, int(obs.get("tick", 0)))
			t.check(String(m[1].content).contains(block), "%s %s: the prompt arrives as the ORDERS block" % [cs[0], p.name])
			t.eq(String(m[1].content).replace(block + "\n", ""), sm[1].content, "%s %s: without the block, the eval seat's user message" % [cs[0], p.name])
			t.eq(c.prompt_meta().get("orders_mode", ""), "strategy", "%s %s: prompt_meta records strategy mode" % [cs[0], p.name])
	return true


func _write(file: String, text: String) -> void:
	var f := FileAccess.open(TMP.path_join(file), FileAccess.WRITE)
	f.store_string(text)
	f.close()
