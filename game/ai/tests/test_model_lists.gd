extends RefCounted
## Model lists for Remote API seats (#77, ai/llm/model_list.gd): each provider's built-in list, and its list-models call
## against the in-process mock server (paths, key headers, paging, which models are kept, the merged order), plus the
## failures that leave match setup on the built-in list. The key is a fake one; nothing here reaches a real API.

const Mock = preload("res://ai/tests/mock_llm_server.gd")
const Providers = preload("res://ai/llm/providers.gd")
const ModelList = preload("res://ai/llm/model_list.gd")

const KEY := "nbfake-list-0123456789abcdef"


static func _ids(models: Array) -> Array:
	return models.map(func(e): return String(e.id))


static func _by_id(models: Array, id: String) -> Dictionary:
	for e in models:
		if String(e.id) == id:
			return e
	return {}


## The provider fixtures, from the shapes in each provider's API reference (checked 2026-12-14).
static func _am(id: String, name: String, created: String, life: String, line: String) -> Dictionary:
	return {"type": "model", "id": id, "display_name": name, "created_at": created, "lifecycle": life,
		"line": line if line != "" else null, "deprecated_at": null if life == "active" else "2026-11-23T00:00:00Z",
		"max_input_tokens": 1000000, "max_tokens": 128000, "capabilities": null}


static func anthropic_pages() -> Array:
	return [
		{"data": [_am("claude-fable-5-2", "Claude Fable 5.2", "2026-11-09T19:49:41Z", "active", "fable"),
			_am("claude-mythos-5-2", "Claude Mythos 5.2", "2026-11-08T00:00:00Z", "active", "mythos"),
			_am("claude-haiku-5-5", "Claude Haiku 5.5", "2026-10-07T18:31:23Z", "active", "haiku"),
			_am("claude-sonnet-5-5", "Claude Sonnet 5.5", "2026-09-28T18:04:46Z", "active", "sonnet"),
			_am("claude-opus-5-5", "Claude Opus 5.5", "2026-09-22T16:32:12Z", "active", "opus"),
			_am("claude-fable-5-1", "Claude Fable 5.1", "2026-09-01T00:00:00Z", "active", "fable"),
			_am("claude-opus-5", "Claude Opus 5", "2026-06-01T00:00:00Z", "active", "opus")],
			"has_more": true, "first_id": "claude-fable-5-2", "last_id": "claude-opus-5"},
		{"data": [_am("claude-sonnet-5", "Claude Sonnet 5", "2026-05-01T00:00:00Z", "active", "sonnet"),
			_am("claude-opus-4-5-20251101", "Claude Opus 4.5", "2025-11-01T00:00:00Z", "deprecated", "opus"),
			_am("claude-haiku-4-5-20251001", "Claude Haiku 4.5", "2025-10-01T00:00:00Z", "active", "haiku")],
			"has_more": false, "first_id": "claude-sonnet-5", "last_id": "claude-haiku-4-5-20251001"}]


static func _om(id: String, created: int, shutdown: Variant) -> Dictionary:
	return {"id": id, "object": "model", "created": created, "owned_by": "system", "shutdown_date": shutdown}


static func openai_list() -> Dictionary:
	return {"object": "list", "data": [
		_om("gpt-6.2-sol", 1795000000, null), _om("gpt-6.2-sol-2026-11-17", 1795000001, null), _om("gpt-6-luna", 1790000000, null),
		_om("gpt-6.1-terra", 1792000000, null), _om("gpt-6.3-astra", 1796996550, null), _om("gpt-6.2-astra", 1795000002, null),
		_om("gpt-6.1-sol-2026-09-01", 1788000000, null), _om("ft:gpt-6-luna:acme::abc123", 1796000000, null),
		_om("gpt-5", 1754000000, "2026-12-11"), _om("o3", 1744000000, "2026-12-11"), _om("gpt-4.1", 1744000001, "2027-01-14"),
		_om("gpt-image-2.6-flare", 1796000001, null), _om("gpt-realtime-2.1", 1796000002, null), _om("gpt-live-1.1", 1796000003, null),
		_om("gpt-audio-1.5", 1796000004, null), _om("tts-1", 1700000000, null), _om("whisper-1", 1700000001, null),
		_om("gpt-4o-mini-transcribe", 1740000000, null), _om("text-embedding-3-small", 1700000002, null),
		_om("omni-moderation-latest", 1700000003, null), _om("sora-2", 1760000000, null), _om("gpt-5.4-cyber", 1780000000, null),
		_om("gpt-6.2-sol-search-preview", 1795000003, null), _om("codex-mini-latest", 1750000000, null), _om("dall-e-3", 1700000004, null),
		_om("babbage-002", 1690000000, null), _om("gpt-3.5-turbo-instruct", 1690000001, null)]}


static func _gm(id: String, name: String, methods: Array) -> Dictionary:
	return {"name": "models/" + id, "baseModelId": id, "version": "4", "displayName": name, "description": "",
		"inputTokenLimit": 1048576, "outputTokenLimit": 65536, "supportedGenerationMethods": methods, "thinking": true}


static func gemini_pages() -> Array:
	var gen := ["generateContent", "countTokens"]
	return [
		{"models": [_gm("gemini-4-carbon", "Gemini 4 Carbon", gen), _gm("gemini-4-neon", "Gemini 4 Neon", gen),
			_gm("gemini-4-hydrogen", "Gemini 4 Hydrogen", gen), _gm("gemini-4-live", "Gemini 4 Live", ["bidiGenerateContent"]),
			_gm("gemini-3.8-flash", "Gemini 3.8 Flash", gen), _gm("gemini-3.8-flash-tts", "Gemini 3.8 Flash TTS", gen),
			_gm("gemini-embedding-2", "Gemini Embedding 2", ["embedContent"])], "nextPageToken": "page/2=="},
		{"models": [_gm("gemini-3.5-flash-lite", "Gemini 3.5 Flash-Lite", gen), _gm("gemini-3.1-pro-preview", "Gemini 3.1 Pro Preview", gen),
			_gm("gemini-nano-banana-3", "Nano Banana 3", gen), _gm("gemini-robotics-er-2-preview", "Gemini Robotics-ER 2 Preview", gen),
			{"name": "models/gemma-4-27b-it", "displayName": "Gemma 4 27B", "supportedGenerationMethods": ["generateContent"]}]}]


static func _rm(id: String, name: String, created: int, extra: Dictionary) -> Dictionary:
	var e := {"id": id, "canonical_slug": id, "name": name, "created": created, "context_length": 1000000,
		"architecture": {"modality": "text->text", "input_modalities": ["text", "image"], "output_modalities": ["text"], "tokenizer": "Other"},
		"pricing": {"prompt": "0.000002", "completion": "0.00001"}, "supported_parameters": ["max_tokens", "tools", "tool_choice"],
		"expiration_date": null, "endpoints": ["/api/v1/chat/completions", "/api/v1/responses"]}
	e.merge(extra, true)
	return e


static func openrouter_list() -> Dictionary:
	return {"data": [
		_rm("openai/gpt-6.3-astra", "OpenAI: GPT-6.3 Astra", 1796996550, {}),
		_rm("openai/gpt-6.3-astra:batch", "OpenAI: GPT-6.3 Astra (batch)", 1796996550, {"endpoints": ["/api/v1/batches"]}),
		_rm("google/gemini-nano-banana-3", "Google: Nano Banana 3", 1796600000,
			{"architecture": {"input_modalities": ["text", "image"], "output_modalities": ["image", "text"]}}),
		_rm("z-ai/glm-5.4", "Z.ai: GLM 5.4", 1796000000, {}),
		_rm("google/gemini-4-hydrogen", "Google: Gemini 4 Hydrogen", 1794500000, {}),
		_rm("anthropic/claude-fable-5.2", "Anthropic: Claude Fable 5.2", 1794200000, {}),
		_rm("anthropic/claude-haiku-5.5", "Anthropic: Claude Haiku 5.5", 1791400000, {}),
		_rm("deepseek/deepseek-v4.1-flash", "DeepSeek: DeepSeek V4.1 Flash", 1789000000, {}),
		_rm("anthropic/claude-sonnet-5.5", "Anthropic: Claude Sonnet 5.5", 1790600000, {}),
		_rm("openai/gpt-6.2-sol", "OpenAI: GPT-6.2 Sol", 1795400000, {}),
		_rm("x-ai/grok-4.7", "SpaceXSI: Grok 4.7", 1790000000, {}),
		_rm("z-ai/glm-4.7", "Z.ai: GLM 4.7", 1760000000, {"expiration_date": "2026-12-31"}),
		_rm("acme/no-tools-1", "Acme: No Tools 1", 1795000000, {"supported_parameters": ["max_tokens"]}),
		_rm("meta/muse-ember:free", "Meta: Muse Ember (free)", 1794000000, {})]}


## A longer OpenRouter list for match setup's check and screenshots: the fixture above plus 39 more models from
## OpenRouter's tools-filtered catalog on 2026-12-14 (ids, names and dates as it gave them).
static func openrouter_catalog() -> Dictionary:
	var d: Array = openrouter_list().data
	d.append_array([
		_rm("anthropic/claude-mythos-5.2", "Anthropic: Claude Mythos 5.2", 1794189415, {}),
		_rm("anthropic/claude-mythos-5", "Anthropic: Claude Mythos 5", 1793287254, {}),
		_rm("anthropic/claude-mythos-5.1", "Anthropic: Claude Mythos 5.1", 1793287252, {}),
		_rm("openai/gpt-6.2-astra-pro", "OpenAI: GPT-6.2 Astra Pro", 1794938432, {}),
		_rm("openai/gpt-6.2-astra", "OpenAI: GPT-6.2 Astra", 1794938423, {}),
		_rm("openai/gpt-6.2-sol-pro", "OpenAI: GPT-6.2 Sol Pro", 1794938409, {}),
		_rm("openai/gpt-5.6-cyber", "OpenAI: GPT-5.6 Cyber", 1793287256, {}),
		_rm("openai/gpt-6.1-terra-pro", "OpenAI: GPT-6.1 Terra Pro", 1793038556, {}),
		_rm("google/gemini-4-neon", "Google: Gemini 4 Neon", 1795006977, {}),
		_rm("google/gemini-4-carbon", "Google: Gemini 4 Carbon", 1794326871, {}),
		_rm("google/gemini-4-argon", "Google: Gemini 4 Argon", 1791907477, {}),
		_rm("google/gemini-3.8-flash", "Google: Gemini 3.8 Flash", 1788362056, {}),
		_rm("deepseek/deepseek-v4.1-flash-1017", "DeepSeek: DeepSeek V4.1 Flash 1017", 1792225624, {}),
		_rm("deepseek/deepseek-v4-flash-vision-exp", "DeepSeek: DeepSeek V4 Flash Vision Exp", 1787311563, {}),
		_rm("deepseek/deepseek-v4-pro-0813", "DeepSeek: DeepSeek V4 Pro 0813", 1786549364, {}),
		_rm("x-ai/grok-4.6", "SpaceXSI: Grok 4.6", 1786548957, {}),
		_rm("x-ai/grok-4.5", "SpaceXSI: Grok 4.5", 1783523154, {}),
		_rm("qwen/qwen4-35b-a3b", "Qwen: Qwen4 35B A3B", 1796350868, {}),
		_rm("qwen/qwen4-max", "Qwen: Qwen4 Max", 1794795526, {}),
		_rm("qwen/qwen3.8-max-prime", "Qwen: Qwen3.8 Max Prime", 1790191228, {}),
		_rm("qwen/qwen3.8-omni-flash", "Qwen: Qwen3.8 Omni Flash", 1789959954, {}),
		_rm("qwen/qwen3.8-max-0902", "Qwen: Qwen3.8 Max (0902)", 1788469704, {}),
		_rm("mistralai/mistral-large-4-0", "Mistral: Mistral Large 4", 1791294122, {}),
		_rm("mistralai/mistral-medium-3-5", "Mistral: Mistral Medium 3.5", 1777570439, {}),
		_rm("mistralai/mistral-small-2603", "Mistral: Mistral Small 4", 1773695685, {}),
		_rm("moonshotai/kimi-k3.1-pro", "MoonshotAI: Kimi K3.1 Pro", 1792778188, {}),
		_rm("moonshotai/kimi-k3", "MoonshotAI: Kimi K3", 1784215858, {}),
		_rm("z-ai/glm-5.3-flashx-legal", "Z.ai: GLM 5.3 FlashX Legal", 1793626154, {}),
		_rm("z-ai/glm-5.3-prime", "Z.ai: GLM 5.3 Prime", 1790199651, {}),
		_rm("meta/muse-ember", "Meta: Muse Ember", 1794247648, {}),
		_rm("meta/muse-spark-open", "Meta: Muse Spark Open", 1792087069, {}),
		_rm("nvidia/nemotron-3.5-super-vl", "NVIDIA: Nemotron 3.5 Super VL", 1792076662, {}),
		_rm("nvidia/nemotron-3.5-lightning", "NVIDIA: Nemotron 3.5 Lightning", 1786452751, {}),
		_rm("cohere/command-a-plus", "Cohere: Command A+", 1790102896, {}),
		_rm("cohere/command-a", "Cohere: Command A", 1741894342, {}),
		_rm("amazon/ergo-1.0", "Amazon Ergo", 1796147413, {}),
		_rm("amazon/nova-2-lite-v1", "Amazon: Nova 2 Lite", 1764696672, {}),
		_rm("minimax/minimax-m4", "MiniMax: MiniMax M4", 1796311489, {}),
		_rm("minimax/minimax-m3.1-flash", "MiniMax: MiniMax M3.1 Flash", 1792379569, {})])
	return {"data": d}

func run(t) -> bool:
	# --- the built-in lists: readable names, a default first, the date they were checked
	for pid in Providers.ORDER:
		var ms := Providers.models(pid)
		t.check(ms.size() >= 4, "%s has a built-in list" % pid)
		t.check(ms.all(func(e): return String(e.id) != "" and String(e.name) != "" and String(e.name) != String(e.id)),
			"%s: every built-in model has a readable name" % pid)
		t.eq(Providers.default_model(pid), String(ms[0].id), "%s: the first built-in model is the default" % pid)
		t.eq(ModelList.default_in(pid, ms), String(ms[0].id), "%s: default_in picks it" % pid)
	t.eq([Providers.model_name("anthropic", "claude-sonnet-5-5"), Providers.model_name("openai", "gpt-6.1-terra"),
		Providers.model_name("gemini", "gemini-3.5-flash-lite"), Providers.models("openrouter")[0].vendor],
		["Claude Sonnet 5.5", "GPT-6.1 Terra", "Gemini 3.5 Flash-Lite", "Anthropic"], "built-in names as the providers write them")
	t.check(RegEx.create_from_string("^\\d{4}-\\d{2}-\\d{2}$").search(Providers.CHECKED) != null, "the lists carry the date they were checked")

	# --- endpoints and key headers (the key only ever in a header)
	t.eq([ModelList.list_url("anthropic"), ModelList.list_url("openai"), ModelList.list_url("gemini"), ModelList.list_url("openrouter")],
		["https://api.anthropic.com/v1/models?limit=1000", "https://api.openai.com/v1/models",
		"https://generativelanguage.googleapis.com/v1beta/models?pageSize=1000",
		"https://openrouter.ai/api/v1/models?supported_parameters=tools"], "each provider's list-models URL")
	t.eq(ModelList.list_url("gemini", "", "a/b=="), "https://generativelanguage.googleapis.com/v1beta/models?pageSize=1000&pageToken=a%2Fb%3D%3D", "gemini page token, encoded")
	t.eq([ModelList.headers("anthropic", "k"), ModelList.headers("openai", "k"), ModelList.headers("gemini", "k"), ModelList.headers("openrouter", "k")],
		[PackedStringArray(["x-api-key: k", "anthropic-version: 2026-10-21"]), PackedStringArray(["Authorization: Bearer k"]),
		PackedStringArray(["x-goog-api-key: k"]), PackedStringArray(["Authorization: Bearer k"])], "each provider's key header")

	# --- names for ids no list names
	t.eq([ModelList.pretty_name("gpt-6.2-astra"), ModelList.pretty_name("gpt-6.2-sol-pro"), ModelList.pretty_name("o4-mini"),
		ModelList.pretty_name("gpt-6.1-sol-2026-09-01")], ["GPT-6.2 Astra", "GPT-6.2 Sol Pro", "o4-mini", "GPT-6.1 Sol (2026-09-01)"], "pretty names")

	var m = Mock.new()
	t.check(m.start(), "mock server listening")
	var base := {"anthropic": m.url(), "openai": m.url() + "/v1", "gemini": m.url() + "/v1beta/openai", "openrouter": m.url() + "/api/v1"}

	# --- Anthropic: two pages (after_id), only active models, Mythos left out, built-ins first
	var ap := anthropic_pages()
	m.routes["/v1/models?limit=1000"] = {"chunks": [JSON.stringify(ap[0])]}
	m.routes["/v1/models?limit=1000&after_id=claude-opus-5"] = {"chunks": [JSON.stringify(ap[1])]}
	var n0: int = m.requests.size()
	var r: Dictionary = await ModelList.fetch("anthropic", KEY, base.anthropic)
	t.check(r.ok, "anthropic list ok: " + str(r.error))
	t.eq(_ids(r.models), ["claude-sonnet-5-5", "claude-haiku-5-5", "claude-opus-5-5", "claude-fable-5-2",
		"claude-fable-5-1", "claude-opus-5", "claude-sonnet-5", "claude-haiku-4-5-20251001"], "anthropic: kept models, built-ins first then newest")
	t.eq([_by_id(r.models, "claude-sonnet-5-5").note, _by_id(r.models, "claude-sonnet-5-5").group, _by_id(r.models, "claude-opus-5").name,
		_by_id(r.models, "claude-opus-5").group], ["balanced", "Suggested", "Claude Opus 5", "More models"], "anthropic: notes, names, groups")
	t.eq(m.requests.size() - n0, 2, "anthropic: both pages fetched")
	var areq: Dictionary = m.requests[n0]
	t.check(areq.method == "GET" and areq.headers.contains("x-api-key: " + KEY) and areq.headers.contains("anthropic-version: 2026-10-21") \
		and not areq.path.contains(KEY), "anthropic: GET with x-api-key and anthropic-version, key not in the URL")

	# --- OpenAI: chat models only, no deprecated ones, dated snapshots only without their alias
	m.routes["/v1/models"] = {"chunks": [JSON.stringify(openai_list())]}
	n0 = m.requests.size()
	r = await ModelList.fetch("openai", KEY, base.openai)
	t.check(r.ok, "openai list ok: " + str(r.error))
	t.eq(_ids(r.models), ["gpt-6.2-sol", "gpt-6-luna", "gpt-6.1-terra", "gpt-6.3-astra",
		"ft:gpt-6-luna:acme::abc123", "gpt-6.2-astra", "gpt-6.1-sol-2026-09-01"], "openai: kept models, built-ins first then newest")
	t.eq([_by_id(r.models, "gpt-6.2-astra").name, _by_id(r.models, "gpt-6.3-astra").name, _by_id(r.models, "gpt-6.3-astra").note],
		["GPT-6.2 Astra", "GPT-6.3 Astra", "strongest, priciest"], "openai: names for every model")
	t.check(m.requests[n0].headers.contains("Authorization: Bearer " + KEY), "openai: bearer key")

	# --- Gemini: native list (display names, generation methods), two pages, chat models only
	var gp := gemini_pages()
	m.routes["/v1beta/models?pageSize=1000"] = {"chunks": [JSON.stringify(gp[0])]}
	m.routes["/v1beta/models?pageSize=1000&pageToken=page%2F2%3D%3D"] = {"chunks": [JSON.stringify(gp[1])]}
	n0 = m.requests.size()
	r = await ModelList.fetch("gemini", KEY, base.gemini)
	t.check(r.ok, "gemini list ok: " + str(r.error))
	t.eq(_ids(r.models), ["gemini-4-hydrogen", "gemini-3.5-flash-lite", "gemini-3.8-flash", "gemini-4-neon", "gemini-4-carbon",
		"gemini-3.1-pro-preview"], "gemini: kept models, built-ins first")
	t.eq(_by_id(r.models, "gemini-3.1-pro-preview").name, "Gemini 3.1 Pro Preview", "gemini: displayName")
	t.check(m.requests.size() - n0 == 2 and m.requests[n0].headers.contains("x-goog-api-key: " + KEY) and not m.requests[n0].path.contains(KEY),
		"gemini: both pages, key in x-goog-api-key, not in the URL")

	# --- OpenRouter: tools only, chat endpoint, text out, not expiring, grouped by vendor
	m.routes["/api/v1/models?supported_parameters=tools"] = {"chunks": [JSON.stringify(openrouter_list())]}
	n0 = m.requests.size()
	r = await ModelList.fetch("openrouter", KEY, base.openrouter)
	t.check(r.ok, "openrouter list ok: " + str(r.error))
	t.eq(_ids(r.models), ["anthropic/claude-sonnet-5.5", "anthropic/claude-haiku-5.5", "openai/gpt-6.2-sol", "google/gemini-4-hydrogen",
		"deepseek/deepseek-v4.1-flash", "x-ai/grok-4.7", "z-ai/glm-5.4",
		"anthropic/claude-fable-5.2", "openai/gpt-6.3-astra", "meta/muse-ember:free"], "openrouter: kept models, suggested first, then by vendor")
	t.eq(r.models.map(func(e): return String(e.group)), ["Suggested", "Suggested", "Suggested", "Suggested", "Suggested", "Suggested", "Suggested",
		"Anthropic", "OpenAI", "Meta"], "openrouter: groups (Anthropic, OpenAI, Google first, then A-Z)")
	t.eq([_by_id(r.models, "openai/gpt-6.3-astra").name, _by_id(r.models, "openai/gpt-6.3-astra").vendor], ["GPT-6.3 Astra", "OpenAI"], "openrouter: vendor split from the name")
	t.check(m.requests[n0].headers.contains("Authorization: Bearer " + KEY), "openrouter: bearer key")

	# --- failures: match setup keeps the built-in list and says why; the key never shows
	m.routes["/v1/models"] = {"status": 401, "chunks": [JSON.stringify({"error": {"message": "Incorrect API key provided: %s. You can find your API key at https://platform.openai.com/account/api-keys." % KEY,
		"type": "invalid_request_error", "param": null, "code": "invalid_api_key"}})]}
	r = await ModelList.fetch("openai", KEY, base.openai)
	t.check(not r.ok and r.models.is_empty() and String(r.error).begins_with("http_401") and not String(r.error).contains(KEY), "a rejected key: an error, key masked: " + str(r.error))
	t.eq(ModelList.describe_error(r.error), "key rejected", "a rejected key in a few words")
	m.routes["/v1beta/models?pageSize=1000"] = {"status": 400, "chunks": [JSON.stringify([{"error": {"code": 400, "message": "API key not valid. Please pass a valid API key.", "status": "INVALID_ARGUMENT"}}])]}
	r = await ModelList.fetch("gemini", KEY, base.gemini)
	t.check(not r.ok and ModelList.describe_error(r.error) == "key rejected", "gemini's 400 bad key: " + str(r.error))
	m.routes["/api/v1/models?supported_parameters=tools"] = {"status": 503, "chunks": ["<html>down</html>"]}
	r = await ModelList.fetch("openrouter", KEY, base.openrouter)
	t.check(not r.ok and ModelList.describe_error(r.error) == "the API is down", "a 503: " + str(r.error))
	m.routes["/api/v1/models?supported_parameters=tools"] = {"chunks": ["<html>not json</html>"]}
	r = await ModelList.fetch("openrouter", KEY, base.openrouter)
	t.check(not r.ok and String(r.error).begins_with("bad reply"), "a reply that is not a model list: " + str(r.error))
	m.routes["/v1/models?limit=1000"] = {"chunks": [JSON.stringify({"data": [{"type": "model", "id": "claude-mythos-5-2", "line": "mythos", "lifecycle": "active"}], "has_more": false})]}
	r = await ModelList.fetch("anthropic", KEY, base.anthropic)
	t.check(not r.ok and String(r.error).contains("no model that can play"), "a list with nothing that can play: " + str(r.error))
	n0 = m.requests.size()
	r = await ModelList.fetch("anthropic", "", base.anthropic)
	t.check(not r.ok and r.error == "missing_api_key" and m.requests.size() == n0, "no key: no request")
	m.stop()
	r = await ModelList.fetch("openai", KEY, "http://127.0.0.1:9/v1")
	t.check(not r.ok and ModelList.describe_error(r.error) == "no connection", "no server: " + str(r.error))
	t.eq(ModelList.mask("bad key %s and sk-proj-abcdef123" % KEY, KEY), "bad key [key] and [key]", "mask() hides the key and key-like strings")
	return true
