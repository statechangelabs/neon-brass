extends RefCounted
## Client protocol tests against an in-process mock server (no network, no models).

const Mock = preload("res://ai/tests/mock_llm_server.gd")
const Ollama = preload("res://ai/llm/ollama_client.gd")
const OpenAI = preload("res://ai/llm/openai_client.gd")
const Anthropic = preload("res://ai/llm/anthropic_client.gd")
const Responses = preload("res://ai/llm/openai_responses_client.gd")
const Providers = preload("res://ai/llm/providers.gd")
const ThinkPanel = preload("res://ui/thinking_panel.gd")
const Llm = preload("res://ai/llm_controller.gd")
const Cli = preload("res://runner/cli.gd")
const Factory = preload("res://ai/controller_factory.gd")
const Fixtures = preload("res://ai/dev/fixtures.gd")
const Tools = preload("res://ai/tools.gd")

const MSGS := [{"role": "system", "content": "sys"}, {"role": "user", "content": "obs"}]


static func _sse(obj: Dictionary) -> String:
	return "data: " + JSON.stringify(obj) + "\n\n"


func run(t) -> bool:
	var m = Mock.new()
	t.check(m.start(), "mock server listening")

	# --- Ollama: capabilities probe + NDJSON stream with thinking and tool calls
	m.routes["/api/show"] = {"chunks": [JSON.stringify({"capabilities": ["completion", "tools", "thinking"]})]}
	m.routes["/api/chat"] = {"type": "application/x-ndjson", "delay_frames": 1, "chunks": [
		JSON.stringify({"message": {"role": "assistant", "content": "", "thinking": "Need "}, "done": false}) + "\n",
		JSON.stringify({"message": {"role": "assistant", "content": "", "thinking": "more brass."}, "done": false}) + "\n",
		JSON.stringify({"message": {"role": "assistant", "content": "", "tool_calls": [{"function": {"name": "gather", "arguments": {"units": [10, 11], "node": 55}}}]}, "done": false}) + "\n",
		JSON.stringify({"message": {"role": "assistant", "content": ""}, "done": true, "prompt_eval_count": 1234, "eval_count": 56}) + "\n"]}
	var oc = Ollama.new({"base_url": m.url(), "model": "x"})
	var p: Dictionary = await oc.probe()
	t.check(p.ok and oc.native_tools and oc.supports_thinking, "ollama probe capabilities")
	var partials: Array = []
	var r: Dictionary = await oc.chat(MSGS, Tools.openai_tools(), {"max_ms": 5000, "on_thinking": func(s): partials.append(s)})
	t.check(r.ok, "ollama chat ok: " + str(r.error))
	t.eq(r.thinking, "Need more brass.", "ollama thinking accumulated")
	t.eq(partials, ["Need ", "Need more brass."], "ollama streamed partial thinking")
	t.eq(r.tool_calls, [{"name": "gather", "arguments": {"units": [10.0, 11.0], "node": 55.0}}], "ollama tool calls")
	t.eq(r.tokens.prompt, 1234, "ollama prompt tokens")
	var req: Dictionary = JSON.parse_string(m.requests.back().body)
	t.check(req.think == true and req.stream == true and req.tools.size() == Tools.TOOL_TABLE.size(), "ollama request: think + stream + tools")

	# --- OpenAI-compatible SSE: reasoning_content + tool-call argument deltas + usage
	m.routes["/v1/chat/completions"] = {"type": "text/event-stream", "delay_frames": 1, "chunks": [
		_sse({"choices": [{"delta": {"reasoning_content": "Enemy near. "}}]}),
		_sse({"choices": [{"delta": {"content": "Defend."}}]}),
		_sse({"choices": [{"delta": {"tool_calls": [{"index": 0, "id": "a", "function": {"name": "attack_move", "arguments": "{\"units\": [30"}}]}}]}),
		_sse({"choices": [{"delta": {"tool_calls": [{"index": 0, "function": {"arguments": ", 31], \"x\": 22, \"y\": 19}"}}]}}]}),
		_sse({"choices": [{"delta": {"tool_calls": [{"index": 1, "id": "b", "function": {"name": "wait", "arguments": "{\"ticks\": 40}"}}]}}]}),
		_sse({"choices": [], "usage": {"prompt_tokens": 900, "completion_tokens": 70, "completion_tokens_details": {"reasoning_tokens": 12}}}),
		"data: [DONE]\n\n"]}
	var ac = OpenAI.new({"backend": "mlx", "base_url": m.url(), "model": "mlx-community/x"})
	r = await ac.chat(MSGS, Tools.openai_tools(), {"max_ms": 5000})
	t.check(r.ok, "openai chat ok: " + str(r.error))
	t.eq(r.thinking, "Enemy near. ", "openai reasoning_content")
	t.eq(r.content, "Defend.", "openai content")
	t.eq(r.tool_calls.size(), 2, "openai two tool calls")
	t.eq(r.tool_calls[0].arguments, {"units": [30.0, 31.0], "x": 22.0, "y": 19.0}, "openai streamed argument deltas joined")
	t.eq(r.tokens, {"prompt": 900, "completion": 70, "reasoning": 12, "reasoning_estimated": false}, "openai usage incl. reasoning tokens")
	t.check(m.requests.back().path == "/v1/chat/completions", "base_url without /v1 gets /v1")
	var rc = OpenAI.new({"backend": "remote_api", "base_url": m.url() + "/v1", "model": "x",
		"chat_template_kwargs": {"thinking": false}, "reasoning_effort": "low"})
	await rc.chat(MSGS, Tools.openai_tools(), {"max_ms": 5000})
	var rbody: Dictionary = JSON.parse_string(m.requests.back().body)
	t.eq(rbody.get("chat_template_kwargs"), {"thinking": false}, "config chat_template_kwargs reach a remote server")
	t.eq(rbody.get("reasoning_effort"), "low", "config reasoning_effort passes through")
	m.routes["/v1/chat/completions"] = {"type": "text/event-stream", "chunks": [
		_sse({"choices": [{"delta": {"content": "ok"}}]}),
		_sse({"choices": [], "usage": {"prompt_tokens": 1000, "completion_tokens": 5, "prompt_tokens_details": {"cached_tokens": 800}}}),
		"data: [DONE]\n\n"]}
	var cr: Dictionary = await rc.chat(MSGS, [], {"max_ms": 5000})
	t.eq([cr.tokens.prompt, cr.tokens.get("cache_read", -1)], [200, 800], "cached prompt tokens reported apart")
	t.eq(typeof(rbody.messages[0].content), TYPE_STRING, "no cache marker by default on non-OpenRouter hosts")
	# --- OpenRouter + Claude: system prompt marked as a cache breakpoint; cache writes and cost reported
	m.routes["/v1/chat/completions"] = {"type": "text/event-stream", "chunks": [
		_sse({"choices": [{"delta": {"content": "ok"}}]}),
		_sse({"choices": [], "usage": {"prompt_tokens": 1000, "completion_tokens": 5, "cost": 0.0042,
			"prompt_tokens_details": {"cached_tokens": 0, "cache_write_tokens": 900}}}),
		"data: [DONE]\n\n"]}
	var orc = OpenAI.new({"backend": "remote_api", "base_url": m.url() + "/v1", "model": "anthropic/claude-sonnet-5.5"})
	orc.base_url = "https://openrouter.ai/api/v1"
	t.check(orc._cache_enabled(), "cache on by default for Claude via OpenRouter")
	orc.base_url = m.url() + "/v1"
	orc.extra["cache"] = true
	var ocr: Dictionary = await orc.chat(MSGS, [], {"max_ms": 5000})
	var obody: Dictionary = JSON.parse_string(m.requests.back().body)
	t.eq(obody.messages[0].content, [{"type": "text", "text": MSGS[0].content, "cache_control": {"type": "ephemeral"}}], "system prompt carries cache_control")
	t.eq(typeof(MSGS[0].content), TYPE_STRING, "caller's messages untouched")
	t.eq([ocr.tokens.prompt, ocr.tokens.get("cache_write", -1), ocr.tokens.get("cost_usd", -1.0)], [100, 900, 0.0042], "cache writes and OpenRouter cost reported")

	# --- OpenAI-compatible: server rejects tools -> tools_unsupported
	m.routes["/v1/chat/completions"] = {"status": 400, "chunks": ["{\"error\": \"tools param requires --jinja flag\"}"]}
	r = await ac.chat(MSGS, Tools.openai_tools(), {"max_ms": 5000})
	t.eq(r.error, "tools_unsupported", "tools rejection detected")
	t.check(not ac.native_tools, "client switched to text protocol")

	# --- abort mid-stream (max_think_ms / cancel)
	var slow: Array = []
	for i in 200:
		slow.append(JSON.stringify({"message": {"content": "", "thinking": "x"}, "done": false}) + "\n")
	m.routes["/api/chat"] = {"type": "application/x-ndjson", "delay_frames": 2, "chunks": slow}
	var t0 := Time.get_ticks_msec()
	r = await oc.chat(MSGS, [], {"max_ms": 300})
	t.check(r.timed_out and not r.ok, "ollama call aborted at max_ms")
	t.check(Time.get_ticks_msec() - t0 < 1500, "abort is prompt (%d ms)" % (Time.get_ticks_msec() - t0))
	t.check(r.thinking.length() > 0, "partial thinking kept after abort")

	# --- Anthropic Messages API (non-streaming)
	m.routes["/v1/messages"] = {"chunks": [JSON.stringify({"stop_reason": "tool_use", "content": [
		{"type": "thinking", "thinking": "Push now."},
		{"type": "text", "text": "Attacking."},
		{"type": "tool_use", "id": "t1", "name": "attack", "input": {"units": [30], "target": 88}}],
		"usage": {"input_tokens": 1500, "output_tokens": 80}})]}
	OS.set_environment("NB_TEST_KEY", "test-key-not-real")
	var an = Anthropic.new({"base_url": m.url(), "api_key_env": "NB_TEST_KEY"})
	t.eq(an.model, "claude-sonnet-5-5", "anthropic default model")
	r = await an.chat(MSGS, Tools.openai_tools(), {"max_ms": 5000})
	t.check(r.ok, "anthropic ok: " + str(r.error))
	t.eq(r.thinking, "Push now.", "anthropic thinking block")
	t.eq(r.tool_calls, [{"name": "attack", "arguments": {"units": [30.0], "target": 88.0}}], "anthropic tool_use")
	var areq: Dictionary = JSON.parse_string(m.requests.back().body)
	t.check(typeof(areq.system) == TYPE_ARRAY and areq.system[0].text == "sys" and areq.system[0].cache_control.type == "ephemeral" \
		and areq.messages.size() == 1 and areq.tools[0].has("input_schema"), "anthropic request shape (system cached)")
	t.eq(areq.thinking, {"type": "adaptive", "display": "summarized"}, "anthropic adaptive thinking")
	t.check(m.requests.back().headers.contains("x-api-key: test-key-not-real"), "key from env var header")
	var no_key = Anthropic.new({"base_url": m.url(), "api_key_env": "NB_DEFINITELY_UNSET_VAR"})
	r = await no_key.chat(MSGS, [], {})
	t.eq(r.error, "missing_api_key", "missing key is a clean error")

	# --- Full LlmController decision through the mock (text-protocol model)
	m.routes["/api/show"] = {"chunks": [JSON.stringify({"capabilities": ["completion"]})]}
	m.routes["/api/chat"] = {"type": "application/x-ndjson", "chunks": [
		JSON.stringify({"message": {"content": "Barracks first.\n<tool_call>{\"name\": \"train\", \"arguments\": {\"building\": \"barracks\", \"unit\": \"infantry\"}}</tool_call>\n<tool_call>{\"name\": \"note\", \"arguments\": {\"text\": \"tech to factory\"}}</tool_call>"}, "done": false}) + "\n",
		JSON.stringify({"message": {"content": ""}, "done": true, "prompt_eval_count": 10, "eval_count": 5}) + "\n"]}
	var ctl = Factory.create({"type": "llm", "backend": "ollama", "model": "m", "base_url": m.url()}, 0)
	var obs: Dictionary = Fixtures.load_fixture("mid_game")
	var d: Dictionary = await ctl.decide(obs, {"tick": 3000, "last_cost": {"ms": 0, "ticks": 0}, "time_mode": "fast"})
	t.eq(d.commands, [{"tool": "note", "text": "tech to factory"}, {"tool": "train", "building": 9, "unit": "infantry", "count": 1}], "decision: note + repaired train")
	t.eq(d.thinking, "Barracks first.", "decision thinking from prose")
	t.check(d.prompt_meta.system_prompt.contains("<tool_call>"), "text protocol in system prompt for non-tool model")
	t.check(d.prompt_meta.user_prompt.contains("Tick 3000") and d.prompt_meta.user_prompt.contains("ADVISOR"), "lite user prompt recorded with advisor")
	t.eq(d.raw.repairs, ["train.building 'barracks' -> 9"], "repair logged")
	obs.erase("last_decision")  # runner normally injects it; fall back to ctx.last_cost
	var d2: Dictionary = await ctl.decide(obs, {"tick": 3100, "last_cost": {"ms": 500, "ticks": 10}, "time_mode": "fast"})
	var up: String = d2.prompt_meta.user_prompt
	t.check(up.contains("tech to factory") and up.contains("500 ms = 10 ticks"), "rolling notes + last cost in next prompt")
	t.check(ctl.has_method("cancel"), "controller exposes cancel()")

	# --- Lite PLAN line: required by the prompt, streamed to the panel, recorded in raw.plan
	m.routes["/api/chat"] = {"type": "application/x-ndjson", "delay_frames": 2, "chunks": [
		JSON.stringify({"message": {"content": "PLAN: Economy first, then a barracks"}, "done": false}) + "\n",
		JSON.stringify({"message": {"content": " at 6 workers.\nUSE 1\n<tool_call>{\"name\": \"wait\", \"arguments\": {\"ticks\": 60}}</tool_call>"}, "done": false}) + "\n",
		JSON.stringify({"message": {"content": ""}, "done": true, "prompt_eval_count": 10, "eval_count": 5}) + "\n"]}
	var parts: Array = []
	ctl.thinking_partial.connect(func(_p, txt): parts.append(txt))
	var d3: Dictionary = await ctl.decide(obs, {"tick": 3200, "time_mode": "fast"})
	t.check(d3.prompt_meta.system_prompt.contains("PLAN:") and d3.prompt_meta.get("plan", false), "lite system prompt asks for a PLAN line")
	t.eq(d3.raw.get("plan", ""), "Economy first, then a barracks at 6 workers.", "raw.plan extracted")
	t.check(String(d3.thinking).begins_with("PLAN: Economy first"), "decision thinking shows the plan: " + String(d3.thinking))
	t.check(parts.size() >= 2 and String(parts[0]) == "PLAN: Economy first, then a barracks", "plan streamed to the panel in parts: " + str(parts))
	t.check(not parts.any(func(x): return String(x).contains("tool_call")), "tool-call blocks are not streamed as thinking")
	var off = Factory.create({"type": "llm", "backend": "ollama", "model": "m", "base_url": m.url(), "plan": false}, 0)
	var d4: Dictionary = await off.decide(obs, {"tick": 3300, "time_mode": "fast"})
	t.check(not d4.prompt_meta.system_prompt.contains("PLAN:") and not d4.prompt_meta.get("plan", true), "plan:false keeps the old one-sentence prompt")
	await _providers(t, m, obs)
	m.stop()
	return true


## The four remote providers (#75): routing, shorthands, each one's request shape, tool calls and errors, against the
## mock server. The key is a fake one in NB_TEST_KEY; nothing here reaches a real API.
func _providers(t, m, obs: Dictionary) -> void:
	OS.set_environment("NB_TEST_KEY", "test-key-not-real")
	# --- routing: provider -> client, key env var and endpoint
	var an = Factory.make_client({"type": "remote_api", "provider": "anthropic", "model": "claude-haiku-5-5"})
	var oa = Factory.make_client({"type": "remote_api", "provider": "openai", "model": "gpt-6.2-sol"})
	var ge = Factory.make_client({"type": "remote_api", "provider": "gemini", "model": "gemini-4-hydrogen"})
	var orr = Factory.make_client({"type": "remote_api", "provider": "openrouter", "model": "openai/gpt-6.2-sol"})
	t.eq([an.backend, an.base_url, an.extra.api_key_env], ["anthropic", "https://api.anthropic.com", "ANTHROPIC_API_KEY"], "anthropic -> Messages API")
	t.eq([oa.backend, oa.base_url, oa.extra.api_key_env, oa._endpoint()], ["openai", "https://api.openai.com/v1", "OPENAI_API_KEY",
		"https://api.openai.com/v1/responses"], "openai -> Responses API")
	t.eq([ge.backend, ge.base_url, ge.extra.api_key_env, ge._endpoint("/chat/completions")], ["remote_api",
		"https://generativelanguage.googleapis.com/v1beta/openai", "GEMINI_API_KEY",
		"https://generativelanguage.googleapis.com/v1beta/openai/chat/completions"], "gemini -> its OpenAI-compatible endpoint")
	t.eq([orr.backend, orr.base_url, orr.extra.api_key_env], ["remote_api", "https://openrouter.ai/api/v1", "OPENROUTER_API_KEY"], "openrouter -> Chat Completions")
	t.check(ge.native_tools and not ge.hybrid_prompt and ge.extra.reasoning_effort == "low", "gemini: native tools, low reasoning")
	var nb = Factory.make_client({"type": "remote_api", "provider": "openai", "model": "x", "base_url": "https://api.tokenfactory.nebius.com/v1", "api_key_env": "NEBIUS_API_KEY"})
	t.eq(nb.backend, "remote_api", "provider openai on another host keeps Chat Completions")
	t.eq(Factory.make_client({"type": "remote_api", "provider": "openai_compat", "model": "gpt-6-luna"}).backend, "openai", "match setup's old openai_compat -> OpenAI")
	t.eq(Factory.make_client({"type": "remote_api", "model": "claude-sonnet-5-5"}).backend, "anthropic", "claude-* with no provider -> Anthropic")
	var acme = Factory.make_client({"type": "remote_api", "provider": "acme", "model": "big-1", "base_url": "https://api.acme.test/v1", "api_key_env": "ACME_KEY"})
	t.eq([acme.backend, acme.base_url], ["remote_api", "https://api.acme.test/v1"], "a profile's own provider plays on its base_url")
	# --- shorthands: AiFactory (profiles), runner CLI (--p0 / --p1)
	t.eq(Factory.parse_shorthand("llm:remote:gemini:gemini-4-hydrogen"), {"type": "remote_api", "provider": "gemini", "model": "gemini-4-hydrogen"}, "factory llm:remote:gemini")
	t.eq(Factory.parse_shorthand("remote:openrouter:deepseek/deepseek-v4.1-flash-1017:tee"), {"type": "remote_api", "provider": "openrouter", "model": "deepseek/deepseek-v4.1-flash-1017:tee"}, "factory remote:openrouter keeps colons in the model")
	t.eq(Cli.controller_from_shorthand("llm:remote:openrouter:anthropic/claude-sonnet-5.5"), {"type": "remote_api", "provider": "openrouter", "model": "anthropic/claude-sonnet-5.5", "api_key_env": "OPENROUTER_API_KEY"}, "cli llm:remote:openrouter")
	t.eq(Cli.controller_from_shorthand("remote:gemini:gemini-3.5-flash-lite"), {"type": "remote_api", "provider": "gemini", "model": "gemini-3.5-flash-lite", "api_key_env": "GEMINI_API_KEY"}, "cli remote:gemini")
	t.eq(Cli.controller_from_shorthand("remote_api:openai:gpt-6-luna"), {"type": "remote_api", "provider": "openai", "model": "gpt-6-luna", "api_key_env": "OPENAI_API_KEY"}, "cli remote_api:<provider>:<model>")
	t.eq(Cli.controller_from_shorthand("remote_api:claude-sonnet-5-5"), {"type": "remote_api", "model": "claude-sonnet-5-5"}, "cli remote_api:<model> unchanged")
	t.eq(Cli.controller_from_shorthand("llm:remote:openai:gpt-6.2-sol@http://127.0.0.1:9/v1"), {"type": "remote_api", "provider": "openai", "model": "gpt-6.2-sol", "api_key_env": "OPENAI_API_KEY", "base_url": "http://127.0.0.1:9/v1"}, "cli @base_url suffix")
	# --- every provider lists models, and a typed id goes through unchanged
	for pid in Providers.ORDER:
		t.check(Providers.model_ids(pid).size() >= 3 and Providers.default_model(pid) == Providers.model_ids(pid)[0], "%s suggests models" % pid)
	t.eq(Factory.make_client({"type": "remote_api", "provider": "gemini", "model": "gemini-9-made-up"}).model, "gemini-9-made-up", "any model id is accepted")
	t.eq([Providers.key_mismatch("openai", "sk-ant-api03-x"), Providers.key_mismatch("openai", "sk-proj-x"), Providers.key_mismatch("gemini", "abc")],
		["this looks like a key for Anthropic, but the provider is OpenAI", "", ""], "a key pasted under the wrong provider is named")

	# --- Gemini: OpenAI-compatible SSE, a tool call with no index (as Gemini sends it whole), no temperature
	m.routes["/v1beta/openai/chat/completions"] = {"type": "text/event-stream", "delay_frames": 1, "chunks": [
		_sse({"choices": [{"delta": {"role": "assistant", "content": "PLAN: Boom, then push."}}]}),
		_sse({"choices": [{"delta": {"tool_calls": [{"id": "g1", "type": "function", "function": {"name": "wait", "arguments": "{\"ticks\":40}"}}]}}]}),
		_sse({"choices": [{"delta": {}, "finish_reason": "tool_calls"}], "usage": {"prompt_tokens": 1200, "completion_tokens": 30, "completion_tokens_details": {"reasoning_tokens": 210}}}),
		"data: [DONE]\n\n"]}
	var gc = Factory.make_client({"type": "remote_api", "provider": "gemini", "model": "gemini-4-hydrogen",
		"base_url": m.url() + "/v1beta/openai", "api_key_env": "NB_TEST_KEY"})
	var r: Dictionary = await gc.chat(MSGS, Tools.openai_tools(), {"max_ms": 5000})
	t.check(r.ok, "gemini chat ok: " + str(r.error))
	t.eq(r.tool_calls, [{"name": "wait", "arguments": {"ticks": 40.0}}], "gemini tool call")
	t.eq([r.content, r.tokens.reasoning], ["PLAN: Boom, then push.", 210], "gemini content + reasoning tokens")
	var greq: Dictionary = m.requests.back()
	var gbody: Dictionary = JSON.parse_string(greq.body)
	t.eq(greq.path, "/v1beta/openai/chat/completions", "gemini path")
	t.check(greq.headers.contains("Authorization: Bearer test-key-not-real"), "gemini key as a bearer token")
	t.check(not gbody.has("temperature") and gbody.reasoning_effort == "low" and int(gbody.max_tokens) == 8192 \
		and gbody.stream == true and gbody.tool_choice == "auto" and gbody.tools.size() == Tools.TOOL_TABLE.size() and gbody.model == "gemini-4-hydrogen", "gemini request shape")
	m.routes["/v1beta/openai/chat/completions"] = {"status": 400, "chunks": [JSON.stringify([{"error": {"code": 400,
		"message": "API key not valid. Please pass a valid API key.", "status": "INVALID_ARGUMENT"}}])]}
	r = await gc.chat(MSGS, [], {"max_ms": 5000})
	t.eq(r.error, "http_400: INVALID_ARGUMENT: API key not valid. Please pass a valid API key.", "gemini bad key error text")
	t.check(ThinkPanel.Card.explain_error(r.error).begins_with("API key rejected") and Llm.backoff_ticks(r.error) == 200, "gemini bad key: clear message, long backoff")
	m.routes["/v1beta/openai/chat/completions"] = {"status": 404, "chunks": [JSON.stringify([{"error": {"code": 404,
		"message": "models/gemini-9 is not found for API version v1beta", "status": "NOT_FOUND"}}])]}
	r = await gc.chat(MSGS, [], {"max_ms": 5000})
	t.check(ThinkPanel.Card.explain_error(r.error).begins_with("model not found"), "gemini unknown model: " + ThinkPanel.Card.explain_error(r.error))
	m.routes["/v1beta/openai/chat/completions"] = {"status": 429, "chunks": [JSON.stringify([{"error": {"code": 429,
		"message": "Resource has been exhausted (e.g. check quota).", "status": "RESOURCE_EXHAUSTED"}}])]}
	r = await gc.chat(MSGS, [], {"max_ms": 5000})
	t.check(not r.ok and ThinkPanel.Card.explain_error(r.error) != "", "gemini 429: " + ThinkPanel.Card.explain_error(r.error))
	var gnk = Factory.make_client({"type": "remote_api", "provider": "gemini", "model": "gemini-4-hydrogen", "base_url": m.url() + "/v1beta/openai", "api_key_env": "NB_DEFINITELY_UNSET_VAR"})
	var nreq: int = m.requests.size()
	r = await gnk.chat(MSGS, [], {"max_ms": 5000})
	t.check(r.error == "missing_api_key" and m.requests.size() == nreq, "gemini with no key: clean error, no request sent")

	# --- OpenRouter: reasoning_details deltas, a mid-stream error (HTTP 200), 402 and an unknown model
	m.routes["/api/v1/chat/completions"] = {"type": "text/event-stream", "delay_frames": 1, "chunks": [
		": OPENROUTER PROCESSING\n\n",
		_sse({"choices": [{"delta": {"reasoning_details": [{"type": "reasoning.text", "text": "Mass first."}]}}]}),
		_sse({"choices": [{"delta": {"tool_calls": [{"index": 0, "id": "o1", "function": {"name": "wait", "arguments": "{\"ticks\": 60}"}}]}}]}),
		_sse({"choices": [{"delta": {}, "finish_reason": "tool_calls"}], "usage": {"prompt_tokens": 800, "completion_tokens": 12, "cost": 0.001}}),
		"data: [DONE]\n\n"]}
	var oc = Factory.make_client({"type": "remote_api", "provider": "openrouter", "model": "deepseek/deepseek-v4.1-flash",
		"base_url": m.url() + "/api/v1", "api_key_env": "NB_TEST_KEY"})
	r = await oc.chat(MSGS, Tools.openai_tools(), {"max_ms": 5000})
	t.check(r.ok, "openrouter chat ok: " + str(r.error))
	t.eq([r.thinking, r.tool_calls, r.tokens.get("cost_usd", -1.0)], ["Mass first.", [{"name": "wait", "arguments": {"ticks": 60.0}}], 0.001], "openrouter reasoning_details, tool call, cost")
	var oreq: Dictionary = m.requests.back()
	var obody: Dictionary = JSON.parse_string(oreq.body)
	t.check(oreq.path == "/api/v1/chat/completions" and oreq.headers.contains("Authorization: Bearer test-key-not-real") \
		and float(obody.temperature) == 0.4 and obody.tools.size() == Tools.TOOL_TABLE.size(), "openrouter request shape (unchanged settings)")
	m.routes["/api/v1/chat/completions"] = {"type": "text/event-stream", "chunks": [
		_sse({"choices": [{"delta": {"content": "PLAN: x"}}]}),
		_sse({"error": {"code": 429, "message": "Rate limit exceeded: upstream", "metadata": {"error_type": "rate_limit"}},
			"choices": [{"delta": {"content": ""}, "finish_reason": "error"}]}),
		"data: [DONE]\n\n"]}
	r = await oc.chat(MSGS, [], {"max_ms": 5000})
	t.eq(r.error, "http_429 rate_limit: Rate limit exceeded: upstream", "openrouter mid-stream error is not lost")
	t.check(not r.ok and ThinkPanel.Card.explain_error(r.error).begins_with("rate limited") and Llm.backoff_ticks(r.error) == 60, "openrouter 429 retries soon")
	m.routes["/api/v1/chat/completions"] = {"status": 402, "chunks": [JSON.stringify({"error": {"code": 402, "message": "Insufficient credits. Add more using https://openrouter.ai/credits"}})]}
	r = await oc.chat(MSGS, [], {"max_ms": 5000})
	t.check(ThinkPanel.Card.explain_error(r.error).begins_with("out of credits") and Llm.backoff_ticks(r.error) == 200, "openrouter 402: " + ThinkPanel.Card.explain_error(r.error))
	m.routes["/api/v1/chat/completions"] = {"status": 400, "chunks": [JSON.stringify({"error": {"code": 400, "message": "nope/model-x is not a valid model ID"}})]}
	r = await oc.chat(MSGS, [], {"max_ms": 5000})
	t.check(ThinkPanel.Card.explain_error(r.error).begins_with("model not found"), "openrouter unknown model: " + ThinkPanel.Card.explain_error(r.error))
	m.routes["/api/v1/chat/completions"] = {"status": 401, "chunks": [JSON.stringify({"error": {"code": 401, "message": "No auth credentials found"}})]}
	r = await oc.chat(MSGS, [], {"max_ms": 5000})
	t.check(ThinkPanel.Card.explain_error(r.error).begins_with("API key rejected"), "openrouter bad key: " + ThinkPanel.Card.explain_error(r.error))

	# --- OpenAI Responses API: flat tools, instructions, reasoning summary, store false, no temperature
	m.routes["/v1/responses"] = {"chunks": [JSON.stringify({"id": "resp_1", "status": "completed", "output": [
		{"id": "rs_1", "type": "reasoning", "summary": [{"type": "summary_text", "text": "Their army is out."}]},
		{"id": "msg_1", "type": "message", "role": "assistant", "content": [{"type": "output_text", "text": "PLAN: Hit the hq."}]},
		{"id": "fc_1", "type": "function_call", "call_id": "call_1", "name": "attack", "arguments": "{\"units\": [30, 31], \"target\": 88}"}],
		"usage": {"input_tokens": 2000, "input_tokens_details": {"cached_tokens": 1500}, "output_tokens": 90, "output_tokens_details": {"reasoning_tokens": 40}}})]}
	var rc = Factory.make_client({"type": "remote_api", "provider": "openai", "api": "responses", "model": "gpt-6.2-sol", "base_url": m.url() + "/v1", "api_key_env": "NB_TEST_KEY"})
	var heard: Array = []
	r = await rc.chat(MSGS, Tools.openai_tools(), {"max_ms": 5000, "on_thinking": func(x): heard.append(x)})
	t.check(r.ok, "openai responses ok: " + str(r.error))
	t.eq([r.thinking, r.content, r.tool_calls], ["Their army is out.", "PLAN: Hit the hq.", [{"name": "attack", "arguments": {"units": [30.0, 31.0], "target": 88.0}}]], "openai responses output parsed")
	t.eq(heard, ["Their army is out."], "openai reasoning summary reaches the thinking panel")
	t.eq(r.tokens, {"prompt": 500, "completion": 90, "reasoning": 40, "reasoning_estimated": false, "cache_read": 1500}, "openai usage with cached input apart")
	var rreq: Dictionary = m.requests.back()
	var rbody: Dictionary = JSON.parse_string(rreq.body)
	t.check(rreq.path == "/v1/responses" and rreq.headers.contains("Authorization: Bearer test-key-not-real"), "openai path and bearer key")
	t.eq([rbody.instructions, rbody.input, rbody.store, rbody.reasoning, int(rbody.max_output_tokens), rbody.has("temperature"), rbody.tool_choice],
		["sys", [{"role": "user", "content": "obs"}], false, {"effort": "low", "summary": "auto"}, 16000, false, "auto"], "openai request shape")
	t.check(rbody.tools.size() == Tools.TOOL_TABLE.size() and rbody.tools[0].type == "function" and rbody.tools[0].has("name") \
		and rbody.tools[0].has("parameters") and not rbody.tools[0].has("function"), "openai tools are flat Responses function tools")
	# an organization that may not get reasoning summaries: one retry without, then never again
	m.routes["/v1/responses"] = {"status": 400, "chunks": [JSON.stringify({"error": {"message": "Your organization must be verified to generate reasoning summaries.", "type": "invalid_request_error", "param": "reasoning.summary", "code": "unsupported_value"}})]}
	nreq = m.requests.size()
	r = await rc.chat(MSGS, [], {"max_ms": 5000})
	t.check(m.requests.size() == nreq + 2 and not rc.summaries and not JSON.parse_string(m.requests.back().body).reasoning.has("summary"), "openai retries without reasoning summaries")
	m.routes["/v1/responses"] = {"status": 401, "chunks": [JSON.stringify({"error": {"message": "Incorrect API key provided: sk-proj-abcd************wxyz. You can find your API key at https://platform.openai.com/account/api-keys.", "type": "invalid_request_error", "param": null, "code": "invalid_api_key"}})]}
	r = await rc.chat(MSGS, [], {"max_ms": 5000})
	t.check(ThinkPanel.Card.explain_error(r.error).begins_with("API key rejected") and not r.error.contains("abcd"), "openai bad key, the quoted key masked: " + r.error)
	m.routes["/v1/responses"] = {"status": 404, "chunks": [JSON.stringify({"error": {"message": "The model `gpt-9` does not exist or you do not have access to it.", "type": "invalid_request_error", "param": null, "code": "model_not_found"}})]}
	r = await rc.chat(MSGS, [], {"max_ms": 5000})
	t.check(ThinkPanel.Card.explain_error(r.error).begins_with("model not found"), "openai unknown model: " + ThinkPanel.Card.explain_error(r.error))
	m.routes["/v1/responses"] = {"status": 429, "chunks": [JSON.stringify({"error": {"message": "You exceeded your current quota.", "type": "insufficient_quota", "param": null, "code": "credit_balance_exhausted"}})]}
	r = await rc.chat(MSGS, [], {"max_ms": 5000})
	t.check(ThinkPanel.Card.explain_error(r.error).begins_with("out of credits") and Llm.backoff_ticks(r.error) == 200, "openai out of credit is not a rate limit: " + ThinkPanel.Card.explain_error(r.error))
	m.routes["/v1/responses"] = {"status": 429, "chunks": [JSON.stringify({"error": {"message": "Rate limit reached for requests", "type": "requests", "param": null, "code": "rate_limit_exceeded"}})]}
	r = await rc.chat(MSGS, [], {"max_ms": 5000})
	t.check(ThinkPanel.Card.explain_error(r.error).begins_with("rate limited") and Llm.backoff_ticks(r.error) == 60, "openai 429: " + ThinkPanel.Card.explain_error(r.error))
	m.routes["/v1/responses"] = {"chunks": [JSON.stringify({"status": "incomplete", "incomplete_details": {"reason": "max_output_tokens"}, "output": [{"type": "reasoning", "summary": []}]})]}
	r = await rc.chat(MSGS, [], {"max_ms": 5000})
	t.check(not r.ok and r.error == "incomplete: max_output_tokens", "openai incomplete reply is an error")
	var onk = Factory.make_client({"type": "remote_api", "provider": "openai", "api": "responses", "model": "gpt-6.2-sol", "base_url": m.url() + "/v1", "api_key_env": "NB_DEFINITELY_UNSET_VAR"})
	t.eq((await onk.chat(MSGS, [], {})).error, "missing_api_key", "openai with no key: clean error")

	# --- Anthropic errors read the same way
	m.routes["/v1/messages"] = {"status": 401, "chunks": [JSON.stringify({"type": "error", "error": {"type": "authentication_error", "message": "invalid x-api-key"}})]}
	var ac = Factory.make_client({"type": "remote_api", "provider": "anthropic", "model": "claude-sonnet-5-5", "base_url": m.url(), "api_key_env": "NB_TEST_KEY"})
	r = await ac.chat(MSGS, [], {"max_ms": 5000})
	t.check(ThinkPanel.Card.explain_error(r.error).begins_with("API key rejected"), "anthropic bad key: " + ThinkPanel.Card.explain_error(r.error))
	m.routes["/v1/messages"] = {"status": 404, "chunks": [JSON.stringify({"type": "error", "error": {"type": "not_found_error", "message": "model: claude-9"}})]}
	r = await ac.chat(MSGS, [], {"max_ms": 5000})
	t.check(ThinkPanel.Card.explain_error(r.error).begins_with("model not found"), "anthropic unknown model")
	m.routes["/v1/messages"] = {"status": 429, "chunks": [JSON.stringify({"type": "error", "error": {"type": "rate_limit_error", "message": "slow down"}})]}
	r = await ac.chat(MSGS, [], {"max_ms": 5000})
	t.check(ThinkPanel.Card.explain_error(r.error).begins_with("rate limited"), "anthropic 429")

	# --- a whole decision per provider: LlmController -> client -> mock -> validated commands
	m.routes["/v1/messages"] = {"chunks": [JSON.stringify({"stop_reason": "tool_use", "content": [{"type": "text", "text": "PLAN: Hold."},
		{"type": "tool_use", "id": "t1", "name": "wait", "input": {"ticks": 30}}], "usage": {"input_tokens": 10, "output_tokens": 5}})]}
	m.routes["/v1/responses"] = {"chunks": [JSON.stringify({"status": "completed", "output": [{"type": "message", "content": [{"type": "output_text", "text": "PLAN: Hold."}]},
		{"type": "function_call", "call_id": "c", "name": "wait", "arguments": "{\"ticks\": 30}"}], "usage": {"input_tokens": 10, "output_tokens": 5}})]}
	var chat_ok := {"type": "text/event-stream", "chunks": [_sse({"choices": [{"delta": {"content": "PLAN: Hold."}}]}),
		_sse({"choices": [{"delta": {"tool_calls": [{"index": 0, "id": "w", "function": {"name": "wait", "arguments": "{\"ticks\": 30}"}}]}}]}),
		_sse({"choices": [], "usage": {"prompt_tokens": 10, "completion_tokens": 5}}), "data: [DONE]\n\n"]}
	m.routes["/v1beta/openai/chat/completions"] = chat_ok
	m.routes["/api/v1/chat/completions"] = chat_ok
	m.routes["/v1beta/openai/models"] = {"chunks": [JSON.stringify({"data": [{"id": "models/gemini-4-hydrogen"}]})]}
	m.routes["/api/v1/models"] = {"chunks": [JSON.stringify({"data": [{"id": "deepseek/deepseek-v4.1-flash"}]})]}
	var urls := {"anthropic": m.url(), "openai": m.url() + "/v1", "gemini": m.url() + "/v1beta/openai", "openrouter": m.url() + "/api/v1"}
	for pid in Providers.ORDER:
		var seat := {"type": "remote_api", "provider": pid, "model": Providers.default_model(pid), "base_url": urls[pid],
			"api_key_env": "NB_TEST_KEY", "max_think_ms": 5000}
		if pid == "openai":
			seat["api"] = "responses"   # the mock is not api.openai.com, which alone gets the Responses API by default
		var ctl = Factory.create(seat, 0)
		var d: Dictionary = await ctl.decide(obs, {"tick": 4000, "time_mode": "fast"})
		t.check(d.raw.ok and d.commands == [{"tool": "wait", "ticks": 30}] and d.raw.plan == "Hold.", "%s seat decides through the mock: %s %s" % [pid, str(d.commands), str(d.raw.error)])
		t.eq(d.prompt_meta.native_tools, true, "%s seat gets the native-tools prompt" % pid if pid != "openrouter" else "openrouter seat: native tools")
	# A failing seat says so and waits instead of sitting idle (#34)
	m.routes["/v1beta/openai/chat/completions"] = {"status": 400, "chunks": [JSON.stringify([{"error": {"code": 400, "message": "API key not valid. Please pass a valid API key.", "status": "INVALID_ARGUMENT"}}])]}
	var bad = Factory.create({"type": "remote_api", "provider": "gemini", "model": "gemini-4-hydrogen", "base_url": urls.gemini, "api_key_env": "NB_TEST_KEY", "max_think_ms": 5000}, 0)
	var bd: Dictionary = await bad.decide(obs, {"tick": 4100, "time_mode": "fast"})
	t.check(not bd.raw.ok and bd.commands == [{"tool": "wait", "ticks": 200}] and String(bd.raw.error).contains("API key not valid"), "a rejected key shows in the decision and backs off")
