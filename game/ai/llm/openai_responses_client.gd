extends "res://ai/llm/llm_client.gd"
## OpenAI Responses API (POST /v1/responses), one non-streaming call per decision, as the Anthropic client does.
## remote_api provider "openai" on api.openai.com (ai/llm/providers.gd). Why not Chat Completions: OpenAI's current
## models take function calls there only in some cases (GPT-6 Astra and 6.1 Sol not at all, GPT-6 Luna only with
## reasoning_effort "none"); the Responses API takes them on every model and returns reasoning summaries, which the
## thinking panel shows. Other OpenAI-compatible hosts keep openai_client.gd.
##
## Key from the env var named in "api_key_env" (default OPENAI_API_KEY), never from files.
## Config: reasoning_effort (default "low": think time costs game time), max_tokens (max_output_tokens, which counts
## reasoning tokens too; default 16000), temperature (sent only when the config sets one: reasoning models may refuse
## it). Requests set store: false, so OpenAI keeps no copy of the game's prompts.

const DEFAULT_MODEL := "gpt-6.2-sol"

## Ask for reasoning summaries. Cleared for the rest of the match when the API refuses them (an organization that is
## not verified for summaries gets a 400), and the call is retried once without.
var summaries := true


func _init(cfg: Dictionary = {}) -> void:
	backend = "openai"
	var c := cfg.duplicate()
	if not c.has("api_key_env"):
		c["api_key_env"] = "OPENAI_API_KEY"
	if String(c.get("model", "")) == "":
		c["model"] = DEFAULT_MODEL
	super(c)
	native_tools = true


func default_base_url() -> String:
	return "https://api.openai.com/v1"


func probe() -> Dictionary:
	if api_key == "":
		return {"ok": false, "error": "missing_api_key (set env %s)" % String(extra.get("api_key_env", "OPENAI_API_KEY"))}
	return {"ok": true, "native_tools": true}


func _endpoint() -> String:
	var b := base_url.strip_edges()
	while b.ends_with("/"):
		b = b.substr(0, b.length() - 1)
	return (b if b.ends_with("/v1") else b + "/v1") + "/responses"


## OpenAI function tools ({"type": "function", "function": {...}}) -> Responses function tools (flat).
static func responses_tools(tools: Array) -> Array:
	var out: Array = []
	for t in tools:
		var f: Dictionary = t.get("function", t)
		out.append({"type": "function", "name": f.name, "description": f.get("description", ""),
			"parameters": f.get("parameters", {"type": "object"})})
	return out


## System messages -> instructions; the rest -> input items.
static func _convert(messages: Array) -> Dictionary:
	var system := PackedStringArray()
	var input: Array = []
	for m in messages:
		if String(m.role) == "system":
			system.append(String(m.content))
		else:
			input.append({"role": String(m.role), "content": String(m.content)})
	return {"instructions": "\n\n".join(system), "input": input}


func _payload(messages: Array, tools: Array) -> Dictionary:
	var conv := _convert(messages)
	var reasoning := {"effort": String(extra.get("reasoning_effort", extra.get("effort", "low")))}
	if summaries:
		reasoning["summary"] = "auto"
	var p := {"model": model, "input": conv.input, "store": false, "reasoning": reasoning,
		"max_output_tokens": int(extra.get("max_tokens", 16000))}
	if String(conv.instructions) != "":
		p["instructions"] = conv.instructions
	if extra.get("temperature") != null:
		p["temperature"] = float(extra.temperature)
	if native_tools and not tools.is_empty():
		p["tools"] = responses_tools(tools)
		p["tool_choice"] = "auto"
	return p


func chat(messages: Array, tools: Array, opts: Dictionary = {}) -> Dictionary:
	var res := empty_result()
	if api_key == "":
		res.ok = false
		res.error = "missing_api_key"
		return res
	var t0 := Time.get_ticks_msec()
	var max_ms := int(opts.get("max_ms", 60000))
	var headers := PackedStringArray(["Authorization: Bearer " + api_key])
	var r: Dictionary = {}
	for attempt in 2:
		r = await _Http.post_json(_endpoint(), _payload(messages, tools), maxi(max_ms - (Time.get_ticks_msec() - t0), 1),
			headers, {"should_abort": opts.get("should_abort", Callable())})
		# An organization that may not get reasoning summaries: drop them and ask again.
		var low := String(r.body).to_lower()
		if attempt == 0 and summaries and not r.ok and int(r.status) == 400 and low.contains("summar"):
			summaries = false
			continue
		break
	res.latency_ms = Time.get_ticks_msec() - t0
	res.aborted = r.aborted
	res.timed_out = r.timed_out
	if not r.ok:
		res.ok = false
		res.error = http_error(r)
		return res
	var j: Variant = r.json
	if typeof(j) != TYPE_DICTIONARY:
		res.ok = false
		res.error = "bad_json"
		return res
	var thinking := PackedStringArray()
	var content := PackedStringArray()
	var refusal := ""
	for item in j.get("output", []):
		match String(item.get("type", "")):
			"reasoning":
				for s in item.get("summary", []):
					thinking.append(String(s.get("text", "")))
			"message":
				for c in item.get("content", []):
					match String(c.get("type", "")):
						"output_text":
							content.append(String(c.get("text", "")))
						"refusal":
							refusal = String(c.get("refusal", ""))
			"function_call":
				res.tool_calls.append({"name": String(item.get("name", "")), "arguments": parse_args(item.get("arguments", "{}"))})
	res.thinking = "\n".join(thinking).strip_edges()
	res.content = "\n".join(content).strip_edges()
	var on_thinking: Callable = opts.get("on_thinking", Callable())
	if on_thinking.is_valid() and res.thinking != "":
		on_thinking.call(res.thinking)
	var status := String(j.get("status", "completed"))
	var err: Variant = j.get("error")
	if typeof(err) == TYPE_DICTIONARY:
		res.ok = false
		res.error = stream_error(err, false)
	elif status == "failed":
		res.ok = false
		res.error = "failed"
	elif res.tool_calls.is_empty() and res.content == "":
		if refusal != "":
			res.ok = false
			res.error = "refusal"
			res.content = refusal
		elif status == "incomplete":
			var det: Variant = j.get("incomplete_details")
			res.ok = false
			res.error = "incomplete: %s" % (String(det.get("reason", "")) if typeof(det) == TYPE_DICTIONARY else "unknown")
	var u: Dictionary = j.get("usage", {}) if typeof(j.get("usage")) == TYPE_DICTIONARY else {}
	var cached := 0
	if typeof(u.get("input_tokens_details")) == TYPE_DICTIONARY and u.input_tokens_details.get("cached_tokens") != null:
		cached = int(u.input_tokens_details.cached_tokens)
	var reasoning := -1
	if typeof(u.get("output_tokens_details")) == TYPE_DICTIONARY and u.output_tokens_details.get("reasoning_tokens") != null:
		reasoning = int(u.output_tokens_details.reasoning_tokens)
	res.tokens = {"prompt": maxi(0, int(u.get("input_tokens", 0)) - cached), "completion": int(u.get("output_tokens", 0)),
		"reasoning": reasoning if reasoning >= 0 else estimate_tokens(res.thinking), "reasoning_estimated": reasoning < 0}
	if cached > 0:
		res.tokens["cache_read"] = cached
	return res
