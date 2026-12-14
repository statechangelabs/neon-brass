extends RefCounted
## Remote API providers (#75): the one table that match setup, bot profiles, the CLI shorthands and AiFactory read.
##
##   provider     client                                   key env var          endpoint
##   anthropic    anthropic_client.gd (Messages API)       ANTHROPIC_API_KEY    https://api.anthropic.com
##   openai       openai_responses_client.gd (Responses)   OPENAI_API_KEY       https://api.openai.com/v1
##   gemini       openai_client.gd (Chat Completions)      GEMINI_API_KEY       https://generativelanguage.googleapis.com/v1beta/openai
##   openrouter   openai_client.gd (Chat Completions)      OPENROUTER_API_KEY   https://openrouter.ai/api/v1
##
## Why these clients (docs/ai.md, Remote providers):
## - OpenAI: its current models take function calls on Chat Completions only in some cases (GPT-6 Astra and 6.1 Sol
##   not at all, GPT-6 Luna only with reasoning_effort "none"), while the Responses API takes them on every model and
##   returns reasoning summaries for the thinking panel. Any other host behind provider "openai" (a base_url that is
##   not api.openai.com) keeps Chat Completions, as before.
## - Gemini: its OpenAI-compatible endpoint covers what a seat needs (streaming, tools with tool_choice "auto",
##   reasoning_effort, usage), so no native client. Thinking cannot be turned off on Gemini 3 and 4, so the seat asks
##   for "low"; temperature is left out (ignored on Gemini 3.6+ and 4, and Google says to remove it).
## - OpenRouter: OpenAI-compatible by design. Its seats keep the settings the Sonnet data was collected with.
##
## Model lists (#77): each provider's built-in list below is what match setup shows before it has a key, and what it
## falls back to when the provider's own list-models call fails (ai/llm/model_list.gd fetches and filters that list).
## Ids, names and notes were checked against each provider's docs on CHECKED (Anthropic models overview, OpenAI models
## page, Gemini models page and model cards, OpenRouter /api/v1/models?supported_parameters=tools): current chat models
## that take tool calls. Any other model id still works: match setup's "Custom model id…", profiles and the CLI send it
## as is.

## Provider ids in menu order.
const ORDER := ["anthropic", "openai", "gemini", "openrouter"]

## When the built-in model lists were last checked against the providers' docs (docs/ai.md, Remote providers).
const CHECKED := "2026-12-14"

## id -> label, api_key_env, base_url ("" = the client's own default), client ("anthropic" | "responses" | "chat"),
## models (the built-in list, [{id, name, note}] plus OpenRouter's vendor; the first is the default), key_prefix (how
## the provider's keys start, to warn about a key pasted under the wrong provider; "" = no check), defaults (controller
## settings a config may override).
const TABLE := {
	"anthropic": {"label": "Anthropic", "api_key_env": "ANTHROPIC_API_KEY", "base_url": "", "client": "anthropic",
		"key_prefix": "sk-ant-",
		"models": [
			{"id": "claude-sonnet-5-5", "name": "Claude Sonnet 5.5", "note": "balanced"},
			{"id": "claude-haiku-5-5", "name": "Claude Haiku 5.5", "note": "fastest, cheapest"},
			{"id": "claude-opus-5-5", "name": "Claude Opus 5.5", "note": "strong"},
			{"id": "claude-fable-5-2", "name": "Claude Fable 5.2", "note": "strongest, priciest"}],
		"defaults": {}},
	"openai": {"label": "OpenAI", "api_key_env": "OPENAI_API_KEY", "base_url": "https://api.openai.com/v1", "client": "responses",
		"key_prefix": "sk-",
		"models": [
			{"id": "gpt-6.2-sol", "name": "GPT-6.2 Sol", "note": "balanced"},
			{"id": "gpt-6-luna", "name": "GPT-6 Luna", "note": "fastest, cheapest"},
			{"id": "gpt-6.1-terra", "name": "GPT-6.1 Terra", "note": "fast"},
			{"id": "gpt-6.3-astra", "name": "GPT-6.3 Astra", "note": "strongest, priciest"}],
		"defaults": {}},
	"gemini": {"label": "Google Gemini", "api_key_env": "GEMINI_API_KEY",
		"base_url": "https://generativelanguage.googleapis.com/v1beta/openai", "client": "chat", "key_prefix": "AIza",
		"models": [
			{"id": "gemini-4-hydrogen", "name": "Gemini 4 Hydrogen", "note": "balanced"},
			{"id": "gemini-3.5-flash-lite", "name": "Gemini 3.5 Flash-Lite", "note": "fastest, cheapest"},
			{"id": "gemini-3.8-flash", "name": "Gemini 3.8 Flash", "note": "fast"},
			{"id": "gemini-4-neon", "name": "Gemini 4 Neon", "note": "strong, fast"},
			{"id": "gemini-4-carbon", "name": "Gemini 4 Carbon", "note": "strongest"}],
		"defaults": {"native_tools": true, "reasoning_effort": "low", "temperature": null, "max_tokens": 8192}},
	"openrouter": {"label": "OpenRouter", "api_key_env": "OPENROUTER_API_KEY", "base_url": "https://openrouter.ai/api/v1",
		"client": "chat", "key_prefix": "sk-or-",
		"models": [
			{"id": "anthropic/claude-sonnet-5.5", "name": "Claude Sonnet 5.5", "vendor": "Anthropic", "note": "balanced"},
			{"id": "anthropic/claude-haiku-5.5", "name": "Claude Haiku 5.5", "vendor": "Anthropic", "note": "fast, cheap"},
			{"id": "openai/gpt-6.2-sol", "name": "GPT-6.2 Sol", "vendor": "OpenAI", "note": "balanced"},
			{"id": "openai/gpt-6-luna", "name": "GPT-6 Luna", "vendor": "OpenAI", "note": "fast, cheap"},
			{"id": "google/gemini-4-hydrogen", "name": "Gemini 4 Hydrogen", "vendor": "Google", "note": "balanced"},
			{"id": "google/gemini-3.8-flash", "name": "Gemini 3.8 Flash", "vendor": "Google", "note": "fast"},
			{"id": "deepseek/deepseek-v4.1-flash", "name": "DeepSeek V4.1 Flash", "vendor": "DeepSeek", "note": "fast, cheapest"},
			{"id": "x-ai/grok-4.7", "name": "Grok 4.7", "vendor": "SpaceXSI", "note": ""},
			{"id": "moonshotai/kimi-k3.1-pro", "name": "Kimi K3.1 Pro", "vendor": "MoonshotAI", "note": ""},
			{"id": "qwen/qwen4-max", "name": "Qwen4 Max", "vendor": "Qwen", "note": ""},
			{"id": "z-ai/glm-5.4", "name": "GLM 5.4", "vendor": "Z.ai", "note": ""},
			{"id": "mistralai/mistral-large-4-0", "name": "Mistral Large 4", "vendor": "Mistral", "note": ""}],
		"defaults": {}},
}

const OPENAI_URL := "https://api.openai.com/v1"


static func has(id: String) -> bool:
	return TABLE.has(id)


static func info(id: String) -> Dictionary:
	return TABLE.get(id, {})


static func label(id: String) -> String:
	return String(info(id).get("label", id))


static func default_model(id: String) -> String:
	var ms: Array = info(id).get("models", [])
	return String(ms[0].id) if not ms.is_empty() else ""


static func model_ids(id: String) -> Array:
	return (info(id).get("models", []) as Array).map(func(m): return String(m.id))


## A provider's built-in model list, [{id, name, note, vendor}] (a copy; vendor "" except on OpenRouter).
static func models(id: String) -> Array:
	var out: Array = []
	for m in info(id).get("models", []):
		var e: Dictionary = (m as Dictionary).duplicate()
		e["vendor"] = String(e.get("vendor", ""))
		out.append(e)
	return out


## A model's readable name in a provider's built-in list ("" when it is not there).
static func model_name(id: String, model: String) -> String:
	for m in info(id).get("models", []):
		if String(m.id) == model:
			return String(m.name)
	return ""


## Every provider's key env var name (match setup follows the provider's own until the user types another).
static func key_envs() -> Array:
	return ORDER.map(func(p): return String(TABLE[p].api_key_env))


## The provider a remote_api config plays on: its "provider" when known; "" for one the table does not know (a
## profile's own base_url and api_key_env); otherwise guessed from base_url and model as the game always has
## (claude-* -> anthropic, anything else -> openai). "openai_compat" (match setup before #75) counts as unset.
static func resolve(cfg: Dictionary) -> String:
	var p := String(cfg.get("provider", "")).strip_edges().to_lower()
	if TABLE.has(p):
		return p
	if p != "" and p != "openai_compat":
		return ""
	var url := String(cfg.get("base_url", ""))
	if url.contains("anthropic.com") or String(cfg.get("model", "")).begins_with("claude"):
		return "anthropic"
	if url.contains("generativelanguage.googleapis.com"):
		return "gemini"
	if url.contains("openrouter.ai"):
		return "openrouter"
	return "openai"


## Which client a remote_api config gets: "anthropic", "responses" or "chat". Config "api": "chat" | "responses"
## overrides for OpenAI-style hosts.
static func client_kind(cfg: Dictionary) -> String:
	var p := resolve(cfg)
	if p == "anthropic":
		return "anthropic"
	var api := String(cfg.get("api", ""))
	if api in ["chat", "responses"]:
		return api
	if p == "openai":
		var url := String(cfg.get("base_url", "")).strip_edges().trim_suffix("/")
		return "responses" if url == "" or url == OPENAI_URL else "chat"
	return "chat"


## A remote_api config with its provider's key env var, endpoint and defaults filled in where the config has none.
static func with_defaults(cfg: Dictionary) -> Dictionary:
	var p := resolve(cfg)
	var i := info(p)
	var out: Dictionary = (i.get("defaults", {}) as Dictionary).duplicate(true)
	out.merge(cfg, true)
	if not out.has("api_key_env") and i.has("api_key_env"):
		out["api_key_env"] = String(i.api_key_env)
	if not out.has("base_url") and String(i.get("base_url", "")) != "":
		out["base_url"] = String(i.base_url)
	return out


## "<provider>:<model>" or "<model>" (the part after remote: / remote_api: in a shorthand) -> remote_api config.
## A first part that is not a known provider is part of the model id; a known one adds its key variable's name.
## "...@http://host:port/v1" sets base_url (a proxy,
## or the mock server in harness/tests/test_remote_providers.py).
static func shorthand(rest: String) -> Dictionary:
	var r := rest
	var base_url := ""
	var at := r.rfind("@http")
	if at >= 0:
		base_url = r.substr(at + 1)
		r = r.substr(0, at)
	var head := r.get_slice(":", 0)
	var out := {"type": "remote_api", "model": r}
	if r.contains(":") and TABLE.has(head):
		# The key variable's name goes in the config, so the trace and replay say where the key came from.
		out = {"type": "remote_api", "provider": head, "model": r.substr(head.length() + 1),
			"api_key_env": String(TABLE[head].api_key_env)}
	if base_url != "":
		out["base_url"] = base_url
	return out


## The provider a key's prefix points to ("" when none does). The longest matching prefix wins, so sk-ant- and sk-or-
## keys are not taken for OpenAI's sk-.
static func provider_of_key(key: String) -> String:
	var best := ""
	var best_len := 0
	for p in ORDER:
		var pre := String(TABLE[p].key_prefix)
		if pre != "" and key.begins_with(pre) and pre.length() > best_len:
			best = p
			best_len = pre.length()
	return best


## A warning when a pasted key clearly belongs to another provider ("" otherwise). Only a positive match counts: a
## key with no known prefix is never flagged, so a provider changing its key format cannot block anyone.
static func key_mismatch(id: String, key: String) -> String:
	var other := provider_of_key(key)
	if other == "" or other == id or not TABLE.has(id):
		return ""
	return "this looks like a key for %s, but the provider is %s" % [label(other), label(id)]
