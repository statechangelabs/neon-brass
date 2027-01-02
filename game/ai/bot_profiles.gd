class_name AiBotProfiles
extends RefCounted
## Bot profiles (docs/profiles.md, issue #57): a bot is one small text file, its model plus its strategy prompt.
##
##   ---
##   name: qwen3-rusher                  # must match the file name (qwen3-rusher.md)
##   model: qwen3-1.7b                   # a catalog id, or ollama:<tag>, local:<file.gguf>, openai_compat:<model>, remote:<provider>:<model>
##   backend: llama_server               # catalog ids only: which of the entry's backends to use
##   description: Qwen3 1.7B told to rush.
##   ---
##   Open aggressively: build infantry early and attack their hq before they are set up.
##
## The text after the second '---' is the strategy prompt. It reaches the model the way a player's strategy does
## (AiOrders, docs/orders.md): an ORDERS block at the top of each user message. The system prompt is never touched:
## every profile plays with the rules-only eval seat's settings (SEAT), so its system_hash is the one every eval
## seat and training row has. A profile without a prompt plays benchmark mode: the eval seat byte for byte.
##
## Files live in res://ai/profiles (shipped, in the repo) and user://profiles (the player's own). load_all() reads
## both; a bad file is reported in "errors" and skipped, never fatal.

const _Catalog = preload("res://ai/model_catalog.gd")
const _Factory = preload("res://ai/controller_factory.gd")
const _Orders = preload("res://ai/orders.gd")
const _Providers = preload("res://ai/llm/providers.gd")

const DIR := "res://ai/profiles"
const USER_DIR := "user://profiles"
const EXT := "md"

## Settings a profile may set. Anything else is an error, so a typo never passes silently.
const KEYS := ["name", "model", "backend", "base_url", "api_key_env", "mode", "decision_interval", "max_think_ms",
	"temperature", "max_tokens", "description"]
## The rules-only eval seat (harness/batches/eval_v2_*.json): every profile gets these and cannot change them, so the
## system prompt is the same for every profile, every model and both sides.
const SEAT := {"prompt": "rules", "plan": true, "max_commands": 12, "advisor": false, "advisor_pick": false}
## Model references besides catalog ids (AiFactory.parse_shorthand reads them).
const MODEL_HEADS := ["ollama", "llama_server", "mlx", "openai_compat", "remote"]
## Remote providers the profile format knows, with their key env var and base URL ("" = the client's default):
## anthropic, openai, gemini, openrouter (ai/llm/providers.gd, the table match setup and the CLI use too).
const PROVIDERS := _Providers.TABLE
const NAME_MAX := 48
const DESCRIPTION_MAX := 160
const MAX_THINK_RANGE := [1000, 120000]
const INTERVAL_RANGE := [1, 200]   # MatchRunner WAIT_MIN..WAIT_MAX: the longest wait() a seat can take
const LOCAL_MAX_THINK_MS := 20000  # the game's defaults (match setup, MatchRunner)
const REMOTE_MAX_THINK_MS := 30000


## Every profile in `dirs`: {"profiles": [profile, ...] sorted by name, "errors": [{"file", "error"}, ...]}.
## A file that fails to parse or names a profile already loaded is skipped with an error.
static func load_all(dirs: Array = [DIR, USER_DIR]) -> Dictionary:
	var out := {"profiles": [], "errors": []}
	var seen := {}
	var cat = _Catalog.new()
	for d in dirs:
		for path in list_files(String(d)):
			var r := load_file(path, cat)
			if not r.ok:
				out.errors.append({"file": path, "error": String(r.error)})
				continue
			var p: Dictionary = r.profile
			if seen.has(p.name):
				out.errors.append({"file": path, "error": "name '%s' is already used by %s" % [p.name, seen[p.name]]})
				continue
			seen[p.name] = path
			out.profiles.append(p)
	out.profiles.sort_custom(func(a, b): return String(a.name) < String(b.name))
	return out


## The profile called `name` in `dirs`: {"ok": true, "profile"} or {"ok": false, "error"}.
static func find(name: String, dirs: Array = [DIR, USER_DIR]) -> Dictionary:
	var all := load_all(dirs)
	for p in all.profiles:
		if String(p.name) == name:
			return {"ok": true, "profile": p}
	for e in all.errors:
		if String(e.file).get_file().get_basename() == name:
			return {"ok": false, "error": "bot profile '%s' is invalid: %s" % [name, e.error]}
	var names: Array = all.profiles.map(func(p): return String(p.name))
	return {"ok": false, "error": "no bot profile named '%s' (have: %s)" % [name, ", ".join(names) if not names.is_empty() else "none"]}


## The .md files of one folder, sorted ([] when the folder does not exist).
static func list_files(dir: String) -> Array:
	var out: Array = []
	var d := DirAccess.open(dir)
	if d == null:
		return out
	for f in d.get_files():
		if String(f).get_extension().to_lower() == EXT and not String(f).begins_with("."):
			out.append(dir.path_join(f))
	out.sort()
	return out


static func load_file(path: String, cat: RefCounted = null) -> Dictionary:
	if not FileAccess.file_exists(path):
		return _err("file not found: %s" % path)
	var text := FileAccess.get_file_as_string(path)
	if text == "" and FileAccess.get_open_error() != OK:
		return _err("cannot read %s" % path)
	return parse(text, path, cat)


## Parse one profile file's text. `path` names the file (its name must match the profile's); `cat` is a model catalog
## to resolve ids against (default: the game's). Returns {"ok": true, "profile": {...}} or {"ok": false, "error"}.
## profile = {name, file, description, model, mode, prompt, prompt_tokens, controller, backend, kind (local | network),
##            paid (remote API), custom_url (the file sets base_url), catalog_id?, ollama?, gguf?, provider?};
##            controller is the §6 controller config the profile plays with; gguf is the model file a llama-server needs.
static func parse(text: String, path: String = "", cat: RefCounted = null) -> Dictionary:
	var lines := text.replace("\r\n", "\n").trim_prefix("﻿").split("\n")
	var i := 0
	while i < lines.size() and lines[i].strip_edges() == "":
		i += 1
	if i >= lines.size() or lines[i].strip_edges() != "---":
		return _err("the file must start with a '---' line, then its settings (key: value), then another '---' line, then the prompt")
	i += 1
	var f := {}
	var closed := false
	while i < lines.size():
		var ln := lines[i].strip_edges()
		i += 1
		if ln == "---":
			closed = true
			break
		if ln == "" or ln.begins_with("#"):
			continue
		var c := ln.find(":")
		if c <= 0:
			return _err("line %d: expected 'key: value', got '%s'" % [i, ln])
		var key := ln.substr(0, c).strip_edges().to_lower()
		if not key in KEYS:
			return _err("line %d: unknown setting '%s' (settings: %s)" % [i, key, ", ".join(KEYS)])
		if f.has(key):
			return _err("line %d: '%s' is set twice" % [i, key])
		f[key] = _value(ln.substr(c + 1))
	if not closed:
		return _err("the settings never end: add a '---' line after them")
	var body := "\n".join(lines.slice(i))
	return _build(f, body, path, cat if cat != null else _Catalog.new())


static func _build(f: Dictionary, body: String, path: String, cat: RefCounted) -> Dictionary:
	# --- name and description
	var name := String(f.get("name", ""))
	if name == "":
		return _err("'name' is missing")
	if not RegEx.create_from_string("^[a-z0-9][a-z0-9._-]*$").search(name) or name.length() > NAME_MAX:
		return _err("name '%s' must be lowercase letters, digits, '.', '_' or '-' (at most %d)" % [name, NAME_MAX])
	if path != "" and path.get_file().get_basename() != name:
		return _err("name '%s' must match the file name (%s.%s)" % [name, name, EXT])
	var desc := _Orders.clean(f.get("description", ""), 100000)
	if desc.length() > DESCRIPTION_MAX:
		return _err("description is %d characters; keep it under %d" % [desc.length(), DESCRIPTION_MAX])
	# --- the prompt (HTML comments are notes for people and are not sent)
	var prompt := _Orders.clean(RegEx.create_from_string("<!--[\\s\\S]*?-->").sub(body, " ", true), 100000)
	if prompt.length() > _Orders.STRATEGY_MAX_CHARS:
		return _err("the prompt is %d characters; the limit is %d (about %d tokens), the same cap as a player's strategy (docs/orders.md)" \
			% [prompt.length(), _Orders.STRATEGY_MAX_CHARS, _Orders.STRATEGY_MAX_CHARS / 4])
	# --- mode
	var mode := String(f.get("mode", "strategy" if prompt != "" else "benchmark")).to_lower()
	if not mode in _Orders.MODES:
		return _err("mode '%s' must be one of %s" % [mode, ", ".join(_Orders.MODES)])
	if mode == "benchmark" and prompt != "":
		return _err("mode benchmark ignores the prompt: remove the prompt, or use mode strategy")
	# --- model
	var m := _model(f, cat)
	if not m.ok:
		return m
	var cfg: Dictionary = m.cfg
	cfg.merge(SEAT, true)
	var remote := String(cfg.type) == "remote_api"
	cfg["max_think_ms"] = REMOTE_MAX_THINK_MS if remote else LOCAL_MAX_THINK_MS
	# --- optional controller settings
	if f.has("max_think_ms"):
		var r := _int(f, "max_think_ms", MAX_THINK_RANGE)
		if not r.ok:
			return r
		cfg["max_think_ms"] = r.value
	if f.has("decision_interval"):
		var r := _int(f, "decision_interval", INTERVAL_RANGE)
		if not r.ok:
			return r
		cfg["default_wait_ticks"] = r.value
	if f.has("temperature"):
		var t := String(f.temperature)
		if not t.is_valid_float() or float(t) < 0.0 or float(t) > 2.0:
			return _err("temperature '%s' must be a number from 0 to 2" % t)
		cfg["temperature"] = float(t)
	if f.has("max_tokens"):
		var mt := String(f.max_tokens)
		if not mt.is_valid_int() or int(mt) < 1:
			return _err("max_tokens '%s' must be a whole number of 1 or more" % mt)
		cfg["max_tokens"] = int(mt)
	if mode != _Orders.DEFAULT_MODE:
		cfg["mode"] = mode
		if prompt != "":
			cfg["strategy"] = prompt
	cfg["profile"] = name
	var p := {"name": name, "file": path, "description": desc, "model": String(f.model), "mode": mode, "prompt": prompt,
		"prompt_tokens": _Orders.approx_tokens(prompt), "controller": cfg, "backend": String(cfg.get("backend", cfg.type)),
		"kind": "network" if remote or not _is_local_url(String(cfg.get("base_url", ""))) else "local", "paid": remote,
		"custom_url": f.has("base_url")}
	for k in ["catalog_id", "ollama", "gguf", "provider"]:
		if m.has(k):
			p[k] = m[k]
	return {"ok": true, "profile": p}


## The controller base for a profile's model: {"ok", "cfg", catalog_id?, ollama?, gguf?} or {"ok": false, "error"}.
static func _model(f: Dictionary, cat: RefCounted) -> Dictionary:
	var model := String(f.get("model", ""))
	if model == "":
		return _err("'model' is missing")
	var base_url := String(f.get("base_url", ""))
	if base_url != "" and not (base_url.begins_with("http://") or base_url.begins_with("https://")):
		return _err("base_url '%s' must start with http:// or https://" % base_url)
	var key_env := String(f.get("api_key_env", ""))
	if key_env != "" and not RegEx.create_from_string("^[A-Z_][A-Z0-9_]*$").search(key_env):
		return _err("api_key_env must be the NAME of an environment variable (like ANTHROPIC_API_KEY), never the key itself")
	var backend := String(f.get("backend", ""))
	var out := {"ok": true}
	# 1. a catalog id (game/ai/data/model_catalog.json) or a GGUF file in the game's local models folder
	var e := {}
	for x in cat.entries():
		if String(x.id) == model:
			e = x
	var is_local_file := model.begins_with("local:")
	if not e.is_empty() or is_local_file:
		var backends: Array = e.get("backends", ["llama_server"]) if not is_local_file else ["llama_server"]
		if backend == "":
			backend = String(backends[0])
		if not backend in backends:
			return _err("backend '%s' is not one of %s's backends (%s)" % [backend, model, ", ".join(backends)])
		if key_env != "":
			return _err("api_key_env is for remote models only")
		if is_local_file:
			var file := model.substr(6)
			if file == "" or not file.to_lower().ends_with(".gguf") or file.contains("/"):
				return _err("model '%s': local: takes a .gguf file name from the game's local models folder" % model)
			out["cfg"] = {"type": "llm", "backend": "llama_server", "model": file.get_basename(),
				"base_url": String(_Catalog.DEFAULT_URLS.llama_server)}
			out["gguf"] = ProjectSettings.globalize_path(_Catalog.LOCAL_DIR.path_join(file))
		else:
			if e.get("placeholder", false):
				return _err("model '%s' is a placeholder in the catalog (not published yet)" % model)
			out["cfg"] = cat.controller_config(model, backend)
			out["catalog_id"] = model
			if backend == "ollama":
				out["ollama"] = String(e.get("ollama", model))
			elif backend == "llama_server" and e.has("hf"):
				out["gguf"] = ProjectSettings.globalize_path(cat.local_gguf_path(e))
		if base_url != "":
			out.cfg["base_url"] = base_url
			out.erase("gguf")   # the profile names a running server; nothing to start
		return out
	# 2. a model reference the game's controller shorthands already parse
	var head := model.get_slice(":", 0)
	if not head in MODEL_HEADS:
		return _err("model '%s' is not a catalog id (game/ai/data/model_catalog.json) or a model reference (ollama:<tag>, local:<file.gguf>, llama_server, mlx:<model>, openai_compat:<model>, remote:<provider>:<model>)" % model)
	if backend != "":
		return _err("backend is for catalog ids only; '%s' already names its backend" % model)
	var cfg: Dictionary = _Factory.parse_shorthand(model)
	if head == "remote":
		var provider := String(cfg.get("provider", ""))
		if provider == "" or String(cfg.get("model", "")) == "":
			return _err("model '%s': write remote:<provider>:<model>, e.g. remote:anthropic:claude-sonnet-5-5 or remote:gemini:gemini-4-hydrogen" % model)
		var known: Dictionary = PROVIDERS.get(provider, {})
		if known.is_empty() and (base_url == "" or key_env == ""):
			return _err("provider '%s' is not one of %s: give its base_url and api_key_env" % [provider, ", ".join(PROVIDERS.keys())])
		cfg["api_key_env"] = key_env if key_env != "" else String(known.api_key_env)
		var url := base_url if base_url != "" else String(cfg.get("base_url", known.get("base_url", "")))
		if url != "":
			cfg["base_url"] = url
		out["provider"] = provider
	else:
		if key_env != "":
			return _err("api_key_env is for remote models only")
		if head == "ollama":
			if String(cfg.get("model", "")) == "":
				return _err("model '%s': write ollama:<tag>, e.g. ollama:qwen3:1.7b" % model)
			out["ollama"] = String(cfg.model)
		if base_url != "":
			cfg["base_url"] = base_url
		elif not cfg.has("base_url"):
			cfg["base_url"] = String(_Catalog.DEFAULT_URLS.get(head, _Catalog.DEFAULT_URLS.openai_compat))
	out["cfg"] = cfg
	return out


## A setting's value: quotes removed, or a trailing " # comment" cut off.
static func _value(raw: String) -> String:
	var v := raw.strip_edges()
	for q in ["\"", "'"]:
		if v.begins_with(q):
			var end := v.find(q, 1)
			if end > 0:
				return v.substr(1, end - 1)
	var hash := v.find(" #")
	if hash >= 0:
		v = v.substr(0, hash)
	return v.strip_edges()


static func _int(f: Dictionary, key: String, rng: Array) -> Dictionary:
	var s := String(f[key])
	if not s.is_valid_int() or int(s) < int(rng[0]) or int(s) > int(rng[1]):
		return _err("%s '%s' must be a whole number from %d to %d" % [key, s, rng[0], rng[1]])
	return {"ok": true, "value": int(s)}


static func _is_local_url(url: String) -> bool:
	var host := url.get_slice("://", 1).get_slice("/", 0).get_slice(":", 0)
	return url == "" or host in ["127.0.0.1", "localhost", "0.0.0.0", "::1"]


static func _err(msg: String) -> Dictionary:
	return {"ok": false, "error": msg}


## One line for menus: "qwen3-rusher · Qwen3 1.7B · llama-server · strategy".
static func label(p: Dictionary) -> String:
	var what := "prompt %d tok" % int(p.prompt_tokens) if String(p.prompt) != "" else "no prompt"
	return "%s  ·  %s · %s · %s" % [p.name, p.model, String(p.backend).replace("_", "-"), what]
