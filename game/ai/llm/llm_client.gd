extends RefCounted
## Base for LLM backends. Subclasses implement chat() as a coroutine.
##
## chat(messages, tools, opts) -> {
##   "ok": bool, "error": String,
##   "content": String, "thinking": String,
##   "tool_calls": [{"name": String, "arguments": Dictionary}],
##   "tokens": {"prompt": int, "completion": int, "reasoning": int, "reasoning_estimated": bool},
##   "latency_ms": int, "first_token_ms": int, "aborted": bool, "timed_out": bool,
##   "native_tools": bool, "model": String, "backend": String
## }
## opts: {"max_ms": int, "on_thinking": Callable(String full_so_far), "on_content": Callable(String),
##        "should_abort": Callable() -> bool, "temperature": float, "max_tokens": int}

const _Http = preload("res://ai/net/ai_http.gd")

var backend: String = ""
var base_url: String = ""
var model: String = ""
var api_key: String = ""
var extra: Dictionary = {}
## Whether the model accepts the OpenAI `tools` list. Updated by probe()/fallbacks.
var native_tools: bool = true
var supports_thinking: bool = false
## Unknown tool support: send native tools AND describe the <tool_call> text protocol.
var hybrid_prompt: bool = false


func _init(cfg: Dictionary = {}) -> void:
	backend = String(cfg.get("backend", backend))
	base_url = String(cfg.get("base_url", default_base_url()))
	model = String(cfg.get("model", ""))
	extra = cfg
	var env_name := String(cfg.get("api_key_env", ""))
	if env_name != "":
		api_key = OS.get_environment(env_name)
	if cfg.has("native_tools"):
		native_tools = bool(cfg.native_tools)


func default_base_url() -> String:
	return "http://127.0.0.1:8080"


## Check server reachable + model capabilities. Coroutine. Returns {"ok", "error", ...}.
func probe() -> Dictionary:
	return {"ok": true}


func chat(_messages: Array, _tools: Array, _opts: Dictionary = {}) -> Dictionary:
	return empty_result("not_implemented")


func empty_result(error: String = "") -> Dictionary:
	return {"ok": error == "", "error": error, "content": "", "thinking": "", "tool_calls": [],
		"tokens": {"prompt": 0, "completion": 0, "reasoning": 0, "reasoning_estimated": false},
		"latency_ms": 0, "first_token_ms": -1, "aborted": false, "timed_out": false,
		"native_tools": native_tools, "model": model, "backend": backend}


## Rough token estimate (chars/4) when a backend gives no count.
static func estimate_tokens(text: String) -> int:
	return int(ceil(text.length() / 4.0))


## A failed HTTP call as one line for the trace and the thinking panel: "http_401: <the API's own words>". Timeouts,
## aborts and empty bodies keep the transport error alone.
static func http_error(r: Dictionary) -> String:
	var e := String(r.get("error", ""))
	var body := String(r.get("body", ""))
	if body == "" or bool(r.get("timed_out", false)) or bool(r.get("aborted", false)):
		return _Http.redact_error(e)
	return _Http.redact_error("%s: %s" % [e, error_message(body)])


## Active-key redaction happens before this client applies the display/trace size cap.
func safe_http_error(r: Dictionary) -> String:
	var e := String(r.get("error", ""))
	var body := String(r.get("body", ""))
	var combined := e
	if body != "" and not bool(r.get("timed_out", false)) and not bool(r.get("aborted", false)):
		combined = "%s: %s" % [e, error_message(body)]
	return sanitize_error(combined)


## The message in an API's JSON error body, tagged with its type / code / status words, e.g.
## "invalid_request_error model_not_found: The model `x` does not exist". The error shapes: OpenAI and OpenRouter
## {"error": {...}}, Gemini [{"error": {...}}], Anthropic {"type": "error", "error": {...}}. Else the body's start.
static func error_message(body: String) -> String:
	var j: Variant = _Http.parse_json(body)
	if typeof(j) == TYPE_ARRAY and not (j as Array).is_empty():
		j = j[0]
	if typeof(j) == TYPE_DICTIONARY and typeof(j.get("error")) == TYPE_DICTIONARY:
		return stream_error(j.error, false)
	return redact(body.strip_edges())


## Key-like strings (sk-..., AIza..., Circuit broker cbk_...) in an API's error text, masked before it reaches a trace
## or the screen: OpenAI quotes part of a rejected key back ("Incorrect API key provided: sk-proj-...").
static func redact(text: String) -> String:
	return _Http.redact_error(text).replace("[redacted]", "[key]")


## Scrub the key this client actually used as well as generic bearer / provider key shapes.
func sanitize_error(text: String) -> String:
	return _Http.redact_error(text, api_key).substr(0, 300)


## The error a remote seat gives when its key variable is empty. A Circuit broker seat (circuit_runtime_env) names
## neither its URL nor its key variable name, so no trace can carry them.
func missing_key_error(env_name: String) -> String:
	if bool(extra.get("circuit_runtime_env", false)):
		return "missing_api_key"
	return "missing_api_key (set env %s)" % env_name


## An error object ({"code", "message", "type", "status", "metadata"}) as one line. with_http: a numeric code becomes
## "http_<code>" (an error sent inside a stream that began with HTTP 200 still says what status it stands for).
static func stream_error(e: Dictionary, with_http: bool = true) -> String:
	var tags := PackedStringArray()
	for k in ["type", "code", "status"]:
		var v: Variant = e.get(k)
		if v == null or str(v) == "":
			continue
		if typeof(v) in [TYPE_INT, TYPE_FLOAT]:
			if with_http:
				tags.append("http_%d" % int(v))
			continue
		if not tags.has(str(v)):
			tags.append(str(v))
	var md: Variant = e.get("metadata")
	if typeof(md) == TYPE_DICTIONARY and md.get("error_type") != null and not tags.has(str(md.error_type)):
		tags.append(str(md.error_type))
	var msg := redact(String(e.get("message", "")).strip_edges())
	if tags.is_empty():
		return msg if msg != "" else "error"
	return "%s: %s" % [" ".join(tags), msg]


## Reasoning text from OpenRouter's reasoning_details items (reasoning.text / reasoning.summary; encrypted ones carry
## none).
static func details_text(details: Array) -> String:
	var out := ""
	for d in details:
		if typeof(d) != TYPE_DICTIONARY:
			continue
		for k in ["text", "summary"]:
			if typeof(d.get(k)) == TYPE_STRING:
				out += String(d[k])
	return out


static func parse_args(a: Variant) -> Dictionary:
	if typeof(a) == TYPE_DICTIONARY:
		return a
	if typeof(a) == TYPE_STRING:
		var v: Variant = _Http.parse_json(a)
		if typeof(v) == TYPE_DICTIONARY:
			return v
		return {"_unparsed": a}
	return {}
