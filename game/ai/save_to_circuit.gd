class_name AiSaveToCircuit
extends RefCounted
## "Save to Circuit" (docs/entrant-profiles.md §5): turns an ad-hoc bot configured in Neon Brass into a portable
## `circuit.save-to-circuit/v1` payload for The Circuit's promote command.
##
## Output is built from a whitelist of portable fields. API keys, tokens, local endpoints and their variable names
## are never copied, and `assert_no_secrets` mirrors Circuit's own rejection rules so a payload saved here is accepted
## there. Core Soul and the Neon Brass addendum stay separate fields (`soul`, `addendum`).

const SCHEMA := "circuit.save-to-circuit/v1"
const SOURCE_GAME := "neon-brass"
const ALLOWED_SERVICES := ["ollama", "omlx", "llama_server", "openai_compat", "anthropic", "openai", "google", "openrouter"]
## Same forbidden key names and pattern as the-circuit lib/profiles.js assertNoSecrets (plus token-count exceptions).
const FORBIDDEN_KEYS := ["api_key", "apikey", "api-key", "secret", "secrets", "token", "bearer", "password",
	"credentials", "authorization", "base_url", "baseurl", "key_env", "keyenv", "headers"]
const SAFE_TOKEN_KEYS := ["max_tokens", "max_completion_tokens", "prompt_tokens", "completion_tokens", "total_tokens", "tokens"]
const SERVICE_ALIASES := {"gemini": "google", "mlx": "omlx"}


## Builds the portable payload from form fields and/or a Neon Brass controller config. Never returns forbidden fields.
static func compose(input: Dictionary) -> Dictionary:
	var ctrl: Dictionary = input.get("controller", {}) if typeof(input.get("controller")) == TYPE_DICTIONARY else {}
	var payload := {"schema": SCHEMA, "source_game": SOURCE_GAME}
	payload["name"] = _text(input.get("name", ctrl.get("profile", ""))).strip_edges()
	for k in ["maker", "story"]:
		var v := _text(input.get(k, "")).strip_edges()
		if v != "":
			payload[k] = v
	var service := canonical_service(_text(input.get("service", service_of_controller(ctrl))))
	payload["service"] = service
	payload["model"] = _text(input.get("model", ctrl.get("model", ""))).strip_edges()
	var pinned := _text(input.get("pinned_model", "")).strip_edges()
	if pinned != "":
		payload["pinned_model"] = pinned
	payload["soul"] = normalize_soul(_text(input.get("soul", input.get("core_soul", input.get("prompt", "")))))
	var addendum := normalize_soul(_text(input.get("addendum", input.get("strategy", ""))))
	if addendum != "":
		payload["addendum"] = addendum
	var ip := {}
	var raw_src: Variant = input.get("inference_params", input.get("settings", {}))
	var src: Dictionary = raw_src if typeof(raw_src) == TYPE_DICTIONARY else {}
	for k in ["temperature", "max_tokens"]:
		var v: Variant = input.get(k, src.get(k, null))
		if v != null:
			ip[k] = v
	if not ip.is_empty():
		payload["inference_params"] = ip
	return payload


## Circuit's service name for a Neon Brass controller config.
static func service_of_controller(ctrl: Dictionary) -> String:
	var t := str(ctrl.get("type", "")).to_lower()
	if t == "remote_api":
		var p := str(ctrl.get("provider", "")).to_lower()
		var known := canonical_service(p)
		if p != "" and known in ALLOWED_SERVICES:
			return known
		var url := str(ctrl.get("base_url", ""))
		var model := str(ctrl.get("model", ""))
		if url.contains("anthropic.com") or model.begins_with("claude"): return "anthropic"
		if url.contains("generativelanguage.googleapis.com"): return "google"
		if url.contains("openrouter.ai"): return "openrouter"
		return "openai_compat"
	if t == "llm":
		var b := str(ctrl.get("backend", "ollama")).to_lower()
		return canonical_service(b)
	return ""


static func canonical_service(service: String) -> String:
	var s := service.strip_edges().to_lower()
	return str(SERVICE_ALIASES.get(s, s))


## Mirrors Circuit's markdown normalization: \r\n / \r -> \n and trim leading/trailing whitespace.
static func normalize_soul(text: String) -> String:
	return text.replace("\r\n", "\n").replace("\r", "\n").strip_edges()


static func _text(v: Variant) -> String:
	return "" if v == null else str(v)


## Rejects any secret or endpoint key anywhere in a value. Returns "" when clean, else what is wrong.
static func assert_no_secrets(value: Variant, where: String = "promote") -> String:
	if typeof(value) == TYPE_DICTIONARY:
		for k in value:
			var key := str(k)
			if _forbidden_key(key):
				return "%s.%s is not allowed in a portable entrant profile (must hold no secrets or endpoints)" % [where, key]
			var err := assert_no_secrets(value[k], "%s.%s" % [where, key])
			if err != "":
				return err
	elif typeof(value) == TYPE_ARRAY:
		for i in (value as Array).size():
			var err := assert_no_secrets(value[i], "%s[%d]" % [where, i])
			if err != "":
				return err
	return ""


static func _forbidden_key(key: String) -> bool:
	var lower := key.to_lower()
	if lower in SAFE_TOKEN_KEYS:
		return false
	if lower in FORBIDDEN_KEYS:
		return true
	return RegEx.create_from_string("api[-_]?key|secret|token|password|credential|authorization|base[-_]?url|key[-_]?env|bearer|headers").search(lower) != null


## What is wrong with a composed payload ("" when it can be sent to `circuit promote`).
static func validate(payload: Dictionary) -> String:
	var leak := assert_no_secrets(payload, "promote")
	if leak != "":
		return leak
	if str(payload.get("schema", "")) != SCHEMA:
		return "expected schema \"%s\"" % SCHEMA
	if str(payload.get("source_game", "")) != SOURCE_GAME:
		return "source_game must be \"%s\"" % SOURCE_GAME
	if str(payload.get("name", "")) == "":
		return "entrant name is required"
	if not (str(payload.get("service", "")) in ALLOWED_SERVICES):
		return "unsupported model service \"%s\"" % str(payload.get("service", ""))
	if str(payload.get("model", "")) == "":
		return "model name is required"
	var ip: Variant = payload.get("inference_params", {})
	if typeof(ip) == TYPE_DICTIONARY:
		if ip.has("temperature") and (not (ip.temperature is int or ip.temperature is float) or float(ip.temperature) < 0.0 or float(ip.temperature) > 2.0):
			return "inference_params.temperature must be a number from 0 to 2"
		if ip.has("max_tokens") and (not (ip.max_tokens is int or ip.max_tokens is float) or int(ip.max_tokens) < 1 or float(ip.max_tokens) != float(int(ip.max_tokens))):
			return "inference_params.max_tokens must be a whole number of 1 or more"
	return ""


## {"ok": true, "payload", "error": ""} or {"ok": false, "payload": {}, "error"}.
static func serialize(input: Dictionary) -> Dictionary:
	var payload := compose(input)
	var err := validate(payload)
	if err != "":
		return {"ok": false, "payload": {}, "error": err}
	return {"ok": true, "payload": payload, "error": ""}


## Pretty JSON for a payload input, or "" when it is invalid (use serialize() to see why).
static func to_json(input: Dictionary) -> String:
	var r := serialize(input)
	if not r.ok:
		return ""
	return JSON.stringify(r.payload, "  ") + "\n"


## Write one portable JSON file under user://circuit-exports (or `folder`), with no secret or endpoint anywhere.
static func write_file(input: Dictionary, folder: String = "user://circuit-exports") -> Dictionary:
	var r := serialize(input)
	if not r.ok:
		return r
	var stem := _slug(str(r.payload.name))
	if stem == "":
		stem = "neon-brass-bot"
	DirAccess.make_dir_recursive_absolute(folder)
	var path := folder.path_join(stem + ".save-to-circuit.json")
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return {"ok": false, "payload": {}, "error": "cannot write %s" % path}
	f.store_string(JSON.stringify(r.payload, "  ") + "\n")
	f.close()
	return {"ok": true, "payload": r.payload, "error": "", "path": ProjectSettings.globalize_path(path)}


static func _slug(name: String) -> String:
	var s := name.to_lower()
	var re := RegEx.create_from_string("[^a-z0-9]+")
	s = re.sub(s, "-", true).strip_edges()
	while s.begins_with("-"):
		s = s.substr(1)
	while s.ends_with("-"):
		s = s.left(s.length() - 1)
	return s.left(48)
