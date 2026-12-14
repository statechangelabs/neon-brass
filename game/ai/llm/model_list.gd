extends RefCounted
## Model lists for Remote API seats (#77): a provider's own list-models endpoint, filtered to the models that can play
## (current chat models that take tool calls) and merged with its built-in list (ai/llm/providers.gd).
##
##   provider     list call (docs checked 2026-12-14)                    key header                     kept
##   anthropic    GET /v1/models?limit=1000, then &after_id=<last_id>    x-api-key + anthropic-version  lifecycle "active"; not Mythos (limited availability)
##   openai       GET /v1/models                                         Authorization: Bearer          gpt-<n>… and o<n>… chat models without a shutdown_date; no image, audio, realtime, tts, transcribe, search, codex, embedding, moderation…; a dated snapshot only when its alias is not listed
##   gemini       GET /v1beta/models?pageSize=1000, then &pageToken=…    x-goog-api-key                 gemini-… with generateContent; no image, tts, live, embedding, robotics…
##   openrouter   GET /api/v1/models?supported_parameters=tools          Authorization: Bearer          "tools" in supported_parameters; serves /api/v1/chat/completions; text in and out; no expiration_date; no :batch
##
## Every current Claude, GPT-6 and Gemini chat model takes tool calls (each provider's docs say so), so for those three
## the filter only drops other kinds of model; OpenRouter says per model.
##
## The key: fetch() gets it from match setup, puts it in one request's headers (never in a URL) and drops it. Nothing
## here prints, logs or stores it; a failed call's error text has key-like strings and the key itself masked.

const _Http = preload("res://ai/net/ai_http.gd")
const _Client = preload("res://ai/llm/llm_client.gd")
const _Providers = preload("res://ai/llm/providers.gd")
const _Anthropic = preload("res://ai/llm/anthropic_client.gd")

const TIMEOUT_MS := 10000
## Anthropic and Gemini page their lists; a list longer than this many pages is cut there.
const MAX_PAGES := 5
## OpenRouter's vendors listed first, in this order; the rest follow alphabetically.
const FEATURED_VENDORS := ["Anthropic", "OpenAI", "Google"]

const _OPENAI_SKIP := "(image|dall-e|realtime|live|audio|tts|transcribe|whisper|search|computer-use|codex|deep-research|cyber|rosalind|moderation|embedding|sora|instruct|chat-latest|babbage|davinci)"
const _GEMINI_SKIP := "(image|banana|tts|live|translate|native-audio|transcribe|embedding|robotics|computer-use|omni|genie|lyria|deep-research|antigravity|decision|imagen|veo|gemma|aqa|learnlm)"


## The URL of a provider's list-models call. base_url: the endpoint the seat plays on ("" = the provider's own, as in
## providers.gd); page: the page token or cursor from the previous page.
static func list_url(pid: String, base_url: String = "", page: String = "") -> String:
	var b := base_url.strip_edges()
	if b == "":
		b = String(_Providers.info(pid).get("base_url", ""))
	if b == "" and pid == "anthropic":
		b = "https://api.anthropic.com"
	while b.ends_with("/"):
		b = b.substr(0, b.length() - 1)
	match pid:
		"anthropic":
			return b.trim_suffix("/v1") + "/v1/models?limit=1000" + ("&after_id=" + page.uri_encode() if page != "" else "")
		"openai":
			return b + "/models"
		"gemini":
			# The seat plays on .../v1beta/openai (the OpenAI-compatible root); the native list, with display names and
			# generation methods, is .../v1beta/models.
			return b.trim_suffix("/openai") + "/models?pageSize=1000" + ("&pageToken=" + page.uri_encode() if page != "" else "")
		"openrouter":
			return b + "/models?supported_parameters=tools"
	return ""


static func headers(pid: String, key: String) -> PackedStringArray:
	match pid:
		"anthropic":
			return PackedStringArray(["x-api-key: " + key, "anthropic-version: " + _Anthropic.API_VERSION])
		"gemini":
			return PackedStringArray(["x-goog-api-key: " + key])
	return PackedStringArray(["Authorization: Bearer " + key])


## Fetch a provider's list with `key` (coroutine). -> {"ok", "models" (merge()'s list), "count", "error"}. ok is false
## when the call fails or keeps no model; the caller then shows the built-in list. should_abort: polled every frame.
static func fetch(pid: String, key: String, base_url: String = "", should_abort: Callable = Callable()) -> Dictionary:
	if key == "":
		return {"ok": false, "models": [], "count": 0, "error": "missing_api_key"}
	if not _Providers.has(pid):
		return {"ok": false, "models": [], "count": 0, "error": "unknown provider"}
	var found: Array = []
	var page := ""
	for _i in MAX_PAGES:
		var r: Dictionary = await _Http.request(HTTPClient.METHOD_GET, list_url(pid, base_url, page), headers(pid, key), "",
			{"timeout_ms": TIMEOUT_MS, "should_abort": should_abort})
		if not r.ok:
			return {"ok": false, "models": [], "count": 0, "error": mask(_Client.http_error(r), key)}
		var p := parse(pid, _Http.parse_json(String(r.body)))
		if not bool(p.valid):
			return {"ok": false, "models": [], "count": 0, "error": "bad reply: not a model list"}
		found.append_array(p.models)
		page = String(p.next)
		if page == "":
			break
	if found.is_empty():
		return {"ok": false, "models": [], "count": 0, "error": "no model that can play in the list"}
	var merged := merge(pid, found)
	return {"ok": true, "models": merged, "count": merged.size(), "error": ""}


## One page of a provider's reply -> {"valid": bool (it was a model list), "models": [{id, name, vendor, created}],
## "next": the next page's token or cursor, "" for the last page}. Only models that can play are kept (table above).
static func parse(pid: String, json: Variant) -> Dictionary:
	var out := {"valid": false, "models": [], "next": ""}
	if typeof(json) != TYPE_DICTIONARY:
		return out
	var items: Variant = json.get("models" if pid == "gemini" else "data")
	if typeof(items) != TYPE_ARRAY:
		return out
	out.valid = true
	var ids := {}
	for m in items:
		if typeof(m) != TYPE_DICTIONARY:
			continue
		var e := {}
		match pid:
			"anthropic":
				e = _anthropic(m)
			"openai":
				e = _openai(m)
			"gemini":
				e = _gemini(m)
			"openrouter":
				e = _openrouter(m)
		if not e.is_empty() and not ids.has(e.id):
			ids[e.id] = true
			out.models.append(e)
	if pid == "openai":
		# A dated snapshot (gpt-6.2-sol-2026-11-17) is listed only when its alias (gpt-6.2-sol) is not.
		var rx := RegEx.create_from_string("^(.+)-\\d{4}-\\d{2}-\\d{2}$")
		out.models = out.models.filter(func(e):
			var mm := rx.search(String(e.id))
			return mm == null or not ids.has(mm.get_string(1)))
	if pid == "anthropic" and json.get("has_more") == true:
		out.next = _s(json.get("last_id"))
	elif pid == "gemini":
		out.next = _s(json.get("nextPageToken"))
	return out


static func _anthropic(m: Dictionary) -> Dictionary:
	var id := _s(m.get("id"))
	var life := _s(m.get("lifecycle"))
	if not id.begins_with("claude-") or (_s(m.get("type")) not in ["", "model"]):
		return {}
	# lifecycle: "active", "deprecated" (callable until it retires) or "retired"; replies without it count as active.
	if life not in ["", "active"] or (life == "" and _s(m.get("deprecated_at")) != ""):
		return {}
	if _s(m.get("line")) == "mythos" or id.contains("mythos"):
		return {}   # limited availability (Anthropic's Cyber Verification Program)
	return {"id": id, "name": _name_or(_s(m.get("display_name")), id), "vendor": "", "created": _s(m.get("created_at"))}


static func _openai(m: Dictionary) -> Dictionary:
	var id := _s(m.get("id"))
	if _s(m.get("shutdown_date")) != "":
		return {}   # deprecated: OpenAI announced its shutdown
	var base := id.substr(3).get_slice(":", 0) if id.begins_with("ft:") else id   # a fine-tune of a chat model plays too
	if not RegEx.create_from_string("^(gpt-\\d|o\\d)").search(base) or RegEx.create_from_string(_OPENAI_SKIP).search(base):
		return {}
	var known := _Providers.model_name("openai", id)
	return {"id": id, "name": known if known != "" else pretty_name(id), "vendor": "", "created": int(m.get("created", 0))}


static func _gemini(m: Dictionary) -> Dictionary:
	var id := _s(m.get("name")).trim_prefix("models/")
	if not id.begins_with("gemini-") or RegEx.create_from_string(_GEMINI_SKIP).search(id):
		return {}
	var methods: Variant = m.get("supportedGenerationMethods")
	if typeof(methods) == TYPE_ARRAY and not (methods as Array).has("generateContent"):
		return {}
	return {"id": id, "name": _name_or(_s(m.get("displayName")), id), "vendor": "", "created": ""}


static func _openrouter(m: Dictionary) -> Dictionary:
	var id := _s(m.get("id"))
	if id == "" or id.ends_with(":batch") or _s(m.get("expiration_date")) != "":
		return {}
	var params: Variant = m.get("supported_parameters")
	if typeof(params) != TYPE_ARRAY or not (params as Array).has("tools"):
		return {}
	var eps: Variant = m.get("endpoints")
	if typeof(eps) == TYPE_ARRAY and not (eps as Array).has("/api/v1/chat/completions"):
		return {}
	var arch: Variant = m.get("architecture")
	if typeof(arch) == TYPE_DICTIONARY:
		var outm: Variant = arch.get("output_modalities")
		var inm: Variant = arch.get("input_modalities")
		if typeof(outm) == TYPE_ARRAY and outm != ["text"]:
			return {}   # image and audio models
		if typeof(inm) == TYPE_ARRAY and not (inm as Array).has("text"):
			return {}
	# "Anthropic: Claude Sonnet 5.5" -> vendor "Anthropic", name "Claude Sonnet 5.5"
	var full := _name_or(_s(m.get("name")), id)
	var vendor := full.get_slice(": ", 0) if full.contains(": ") else id.get_slice("/", 0).capitalize()
	var name := full.substr(full.find(": ") + 2) if full.contains(": ") else full
	return {"id": id, "name": name, "vendor": vendor, "created": int(m.get("created", 0))}


## The list a seat shows, from a provider's fetched models: its built-in models that the provider listed first (built-in
## order, with their notes; group "Suggested"), then the rest newest first (group "More models", or OpenRouter's
## vendor: Anthropic, OpenAI and Google first, then A-Z). Built-in models the provider did not list are left out.
static func merge(pid: String, fetched: Array) -> Array:
	var by_id := {}
	for e in fetched:
		by_id[String(e.id)] = e
	var out: Array = []
	for b in _Providers.models(pid):
		if by_id.has(String(b.id)):
			var e: Dictionary = b.duplicate()
			e["group"] = "Suggested"
			if String(e.vendor) == "":
				e["vendor"] = String(by_id[b.id].get("vendor", ""))
			out.append(e)
			by_id.erase(String(b.id))
	var rest: Array = []
	for i in fetched.size():
		var e: Dictionary = fetched[i]
		if not by_id.has(String(e.id)):
			continue
		by_id.erase(String(e.id))   # once each
		var g := String(e.vendor) if pid == "openrouter" and String(e.vendor) != "" else "More models"
		rest.append({"id": String(e.id), "name": String(e.name), "note": "", "vendor": String(e.vendor), "group": g,
			"_created": e.get("created", ""), "_i": i})
	rest.sort_custom(func(a, b):
		var ra := _vendor_rank(String(a.group))
		var rb := _vendor_rank(String(b.group))
		if ra != rb:
			return ra < rb
		if a.group != b.group:
			return String(a.group).naturalnocasecmp_to(String(b.group)) < 0
		if typeof(a._created) == typeof(b._created) and a._created != b._created:
			return a._created > b._created   # newest first (Unix seconds, or ISO dates)
		return int(a._i) < int(b._i))
	for e in rest:
		e.erase("_created")
		e.erase("_i")
		out.append(e)
	return out


static func _vendor_rank(group: String) -> int:
	var i := FEATURED_VENDORS.find(group)
	return i if i >= 0 else FEATURED_VENDORS.size()


## The model a list preselects: the provider's default when the list has it, else the list's first.
static func default_in(pid: String, models: Array) -> String:
	var d := _Providers.default_model(pid)
	for e in models:
		if String(e.id) == d:
			return d
	return String(models[0].id) if not models.is_empty() else d


## A readable name for a model id no list names: "gpt-6.2-sol-pro" -> "GPT-6.2 Sol Pro", "o4-mini" stays.
static func pretty_name(id: String) -> String:
	if id.begins_with("ft:") or RegEx.create_from_string("^o\\d").search(id):
		return id
	var date := ""
	var base := id
	var dm := RegEx.create_from_string("^(.+)-(\\d{4}-\\d{2}-\\d{2})$").search(id)
	if dm:
		base = dm.get_string(1)
		date = dm.get_string(2)
	var parts := base.split("-")
	var words := PackedStringArray()
	var i := 0
	if parts.size() >= 2 and parts[0] == "gpt":
		words.append("GPT-" + parts[1])
		i = 2
	for j in range(i, parts.size()):
		var p: String = parts[j]
		words.append(p.substr(0, 1).to_upper() + p.substr(1))
	return " ".join(words) + (" (%s)" % date if date != "" else "")


## A failed list call in a few words, for match setup's line under the model picker.
static func describe_error(err: String) -> String:
	var e := err.to_lower()
	if e.begins_with("missing_api_key"):
		return "no key"
	if e.contains("http_401") or e.contains("api key not valid") or e.contains("invalid_api_key") or e.contains("authentication_error"):
		return "key rejected"
	if e.contains("http_403") or e.contains("permission"):
		return "this key may not list models"
	if e.contains("http_429"):
		return "rate limited"
	if e.begins_with("timeout"):
		return "timed out"
	if e.begins_with("connect_failed") or e.begins_with("no_response") or e.begins_with("request_failed"):
		return "no connection"
	if e.begins_with("http_5"):
		return "the API is down"
	return err.substr(0, 80)


## An error line with the key itself and key-like strings masked.
static func mask(text: String, key: String) -> String:
	var t := text
	if key.length() >= 6:
		t = t.replace(key, "[key]")
	return _Client.redact(t)


static func _s(v: Variant) -> String:
	return "" if v == null else str(v)


static func _name_or(name: String, id: String) -> String:
	return name.strip_edges() if name.strip_edges() != "" else id
