class_name AiFactory
extends RefCounted
## Builds a Controller from a §6 controller config dict.
## Spec §15: static create(cfg, player) -> Controller (faction optional; controllers
## otherwise read it from the first observation).
##   AiFactory.create({"type":"scripted","level":"hard"}, 1)
##   AiFactory.create({"type":"llm","backend":"ollama","model":"qwen2.5:7b-instruct"}, 0, "hackers")
## Also parses CLI shorthands for --p0= / --p1= (spec §7):
##   "human", "webmcp" (a browser agent, docs/webmcp.md), "scripted", "scripted:hard", "ollama:gemma3:4b", "llama_server", "mlx:<model>",
##   "openai_compat:<model>@http://host:port", "remote:<provider>:<model>" (anthropic, openai, gemini, openrouter:
##   ai/llm/providers.gd), e.g. "remote:anthropic:claude-sonnet-5-5", or a JSON object.

const _Controller = preload("res://ai/controller.gd")
const _Scripted = preload("res://ai/scripted_bot.gd")
const _Llm = preload("res://ai/llm_controller.gd")
const _Ollama = preload("res://ai/llm/ollama_client.gd")
const _OpenAI = preload("res://ai/llm/openai_client.gd")
const _Anthropic = preload("res://ai/llm/anthropic_client.gd")
const _Responses = preload("res://ai/llm/openai_responses_client.gd")
const _Providers = preload("res://ai/llm/providers.gd")
const _Catalog = preload("res://ai/model_catalog.gd")
const _ScenarioBot = preload("res://ai/scenario_bot.gd")
const _WebMcp = preload("res://ai/llm/webmcp_client.gd")

const LLM_BACKENDS := ["ollama", "llama_server", "mlx", "openai_compat"]


static func make_client(cfg: Dictionary) -> RefCounted:
	var backend := String(cfg.get("backend", "ollama"))
	if String(cfg.get("type", "")) == "remote_api":
		# The provider picks the client (ai/llm/providers.gd): Anthropic's Messages API, OpenAI's Responses API, or
		# Chat Completions for Gemini, OpenRouter and any other OpenAI-compatible host. An unknown provider keeps the
		# old default: Chat Completions at api.openai.com unless the config names its base_url.
		match _Providers.client_kind(cfg):
			"anthropic":
				return _Anthropic.new(cfg)
			"responses":
				return _Responses.new(_Providers.with_defaults(cfg))
		var c := _Providers.with_defaults(cfg)
		c["backend"] = "remote_api"
		if not c.has("api_key_env"):
			c["api_key_env"] = "OPENAI_API_KEY"
		if not c.has("base_url"):
			c["base_url"] = "https://api.openai.com/v1"
		return _OpenAI.new(c)
	match backend:
		"ollama":
			return _Ollama.new(cfg)
		_:
			return _OpenAI.new(cfg)


static func create(cfg: Dictionary, player: int, faction: String = "") -> RefCounted:
	var c := resolve_runtime(cfg, player)
	var t := String(c.get("type", "scripted"))
	match t:
		"scripted":
			return _Scripted.new(player, c, faction)
		"llm", "remote_api":
			return _Llm.new(player, c, faction, make_client(c))
		"webmcp":
			# the player's own browser agent (#86, docs/webmcp.md): a model seat whose replies come from the page's tools
			return _Llm.new(player, c, faction, _WebMcp.new(c))
		"scenario":
			# microscenarios (docs/scenarios.md): the opponent's script, or the naive / idle baselines
			return _ScenarioBot.new(player, c, faction)
		_:
			# human (UI submits directly) or unknown: inert controller used only for tracing.
			return _Controller.new(player, c, faction)


## The Circuit's local broker handoff (docs/circuit.md, docs/entrant-profiles.md): the match config carries only the
## marker `circuit_runtime_env`, and this process's environment carries the seat's server URL and the name of the
## variable holding its ephemeral token. The returned copy is in memory only; the match config, trace and replay keep
## the marker and none of the address or key variable name. Standalone configs (no marker) are returned unchanged.
static func resolve_runtime(cfg: Dictionary, player: int) -> Dictionary:
	if not bool(cfg.get("circuit_runtime_env", false)):
		return cfg
	var c := cfg.duplicate(true)
	var url := OS.get_environment("NEON_BRASS_RUNTIME_BASE_URL_%d" % player)
	var key_env := OS.get_environment("NEON_BRASS_RUNTIME_KEY_ENV_%d" % player)
	if url != "":
		c["base_url"] = url
	elif not c.has("base_url") and String(c.get("type", "")) == "llm":
		var backend := String(c.get("backend", "ollama"))
		c["base_url"] = String(_Catalog.DEFAULT_URLS.get(backend, _Catalog.DEFAULT_URLS.ollama))
	if key_env != "":
		c["api_key_env"] = key_env
	return c


static func parse_shorthand(s: String) -> Dictionary:
	var str_ := s.strip_edges()
	if str_.begins_with("{"):
		var j := JSON.new()
		if j.parse(str_) == OK and typeof(j.data) == TYPE_DICTIONARY:
			return j.data
	var base_url := ""
	var at := str_.rfind("@http")
	if at >= 0:
		base_url = str_.substr(at + 1)
		str_ = str_.substr(0, at)
	var head := str_.get_slice(":", 0)
	var rest := str_.substr(head.length() + 1) if str_.contains(":") else ""
	var out := {}
	match head:
		"human":
			out = {"type": "human"}
		"webmcp":
			out = {"type": "webmcp", "max_think_ms": 30000}
		"scripted", "bot":
			out = {"type": "scripted", "level": rest if rest in ["easy", "normal", "hard", "warlord"] else "normal"}
		"scenario":
			out = {"type": "scenario", "policy": rest if rest != "" else "naive"}
		"remote", "remote_api":
			# remote:<provider>:<model>; a profile's own provider (base_url + api_key_env) is any word before the
			# first colon. remote:<model> alone guesses the provider (claude-* -> anthropic, else openai).
			if rest.contains(":"):
				var provider := rest.get_slice(":", 0)
				out = {"type": "remote_api", "provider": provider, "model": rest.substr(provider.length() + 1)}
			else:
				out = {"type": "remote_api", "provider": "", "model": rest}
		"llm":
			return parse_shorthand(rest + ("@" + base_url if base_url != "" else ""))
		_:
			if head in LLM_BACKENDS:
				out = {"type": "llm", "backend": head, "model": rest}
			else:
				out = {"type": "scripted", "level": "normal"}
	if base_url != "":
		out["base_url"] = base_url
	return out
