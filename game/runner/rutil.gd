class_name RunnerUtil
extends RefCounted
# Shared helpers for the runner: JSON canonicalisation, file IO, path resolution.
# Everything here is static. Other runner scripts preload this file (no reliance on the
# class_name cache, so `-s` scripts work in a fresh clone).

const TICK_MS := 50
# Thinking-cost rule (#119, docs/harness.md Scheduling). Absent/"clock" is the original wall-clock charge;
# "tokens" is opt-in and charges generated tokens at a fixed rate plus a fixed part per decision.
const THINKING_COST_MODES := ["clock", "tokens"]
const DEFAULT_TOKENS_PER_SECOND := 50
const DEFAULT_TICKS_PER_DECISION := 2
const DEFAULT_FALLBACK_TOKENS := 128
const DEFAULT_FAILED_TICKS := 20
# Upper bounds keep every rate/charge in int64 with safe arithmetic (#119 review).
const MAX_TOKENS_PER_SECOND := 1000000
const MAX_THINKING_TOKENS := 1000000
const MAX_THINKING_TICKS := 1000000
# Keys whose values are floats in the §5 command schema (except for `build`, where x/y are ints).
const FLOAT_KEYS := ["x", "y"]
# Rulesets a match config may name (docs/spec-v2.md §1). A config without "ruleset" is v1.
const RULESETS := ["v1", "v2"]
# Written into a packaged desktop game by scripts/desktop_bundle.sh: {"version", "commit"} (docs/downloads.md).
const BUILD_INFO := "res://build_info.json"


## The config's ruleset ("v1" when the key is missing).
static func ruleset_of(config: Dictionary) -> String:
	return str(config.get("ruleset", "v1"))


## Friction levels a match config may name (docs/friction.md, issue #59). A config without "friction" has none.
const FRICTION_LEVELS := ["off", "low", "medium", "high"]


## True when the config plays a microscenario (docs/scenarios.md).
static func has_scenario(config: Dictionary) -> bool:
	var s: Variant = config.get("scenario", null)
	return s != null and not (s is String and s == "")


## The configured friction level: config "friction" as a level name or {"level": ...}; "off" when missing.
static func friction_of(config: Dictionary) -> String:
	var f: Variant = config.get("friction", null)
	if f == null:
		return "off"
	if f is Dictionary:
		return str(f.get("level", "off"))
	return str(f) if str(f) != "" else "off"


## "" when config "friction" is valid, else why not: an unknown level, or friction asked of a v1 match.
static func friction_error(config: Dictionary) -> String:
	var f: Variant = config.get("friction", null)
	if f == null:
		return ""
	if not (f is String or f is Dictionary):
		return "bad friction: a level name or {\"level\": ..., <effect>: {...}}"
	var lv := friction_of(config)
	if not lv in FRICTION_LEVELS:
		return "bad friction level '%s' (%s)" % [lv, ", ".join(FRICTION_LEVELS)]
	var on: bool = lv != "off" or (f is Dictionary and f.size() > (1 if f.has("level") else 0))
	if on and ruleset_of(config) != "v2":
		return "friction needs ruleset v2 (docs/friction.md)"
	return ""


static func _thinking_num_error(spec: Dictionary, key: String, minimum: int, maximum: int) -> String:
	if not spec.has(key):
		return ""
	var v: Variant = spec[key]
	if typeof(v) == TYPE_BOOL or not (typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT):
		return "thinking_cost.%s must be a whole number" % key
	var fv := float(v)
	if not is_finite(fv) or fv != floorf(fv):
		return "thinking_cost.%s must be a whole number" % key
	if fv < float(minimum):
		return "thinking_cost.%s must be >= %d" % [key, minimum]
	if fv > float(maximum):
		return "thinking_cost.%s must be <= %d" % [key, maximum]
	return ""


## "" when config "thinking_cost" is valid, else why not. Missing, "clock" or {"mode": "clock"} is the
## default wall-clock rule; "tokens" or {"mode": "tokens", ...} is opt-in.
static func thinking_cost_error(config: Dictionary) -> String:
	var raw: Variant = config.get("thinking_cost", null)
	if raw == null:
		return ""
	if raw is String:
		var s := str(raw)
		if s in ["", "clock"]:
			return ""
		if s == "tokens":
			return ""
		return "bad thinking_cost '%s' (clock or tokens)" % s
	if not (raw is Dictionary):
		return "bad thinking_cost: \"clock\", \"tokens\" or {\"mode\": ...}"
	var spec: Dictionary = raw
	var mode := str(spec.get("mode", ""))
	if not mode in THINKING_COST_MODES:
		return "bad thinking_cost mode '%s' (clock or tokens)" % mode
	if mode == "clock":
		return ""
	for pair in [["tokens_per_second", 1, MAX_TOKENS_PER_SECOND],
			["ticks_per_decision", 0, MAX_THINKING_TICKS],
			["fallback_tokens", 0, MAX_THINKING_TOKENS],
			["failed_ticks", 0, MAX_THINKING_TICKS]]:
		var err := _thinking_num_error(spec, str(pair[0]), int(pair[1]), int(pair[2]))
		if err != "":
			return err
	return ""


static func _thinking_int_of(spec: Dictionary, key: String, default: int, minimum: int, maximum: int) -> int:
	if not spec.has(key):
		return default
	var v: Variant = spec[key]
	if typeof(v) == TYPE_BOOL or not (typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT):
		return default
	var fv := float(v)
	if not is_finite(fv):
		return default
	if fv < float(minimum):
		return minimum
	if fv > float(maximum):
		return maximum
	return int(fv)


## The resolved thinking-cost rule: {"mode": "clock"} for the default (nothing is recorded for it), or
## {"mode": "tokens", tokens_per_second, ticks_per_decision, fallback_tokens, failed_ticks}.
static func thinking_cost_of(config: Dictionary) -> Dictionary:
	var raw: Variant = config.get("thinking_cost", null)
	if raw is String:
		if str(raw) == "tokens":
			return {"mode": "tokens", "tokens_per_second": DEFAULT_TOKENS_PER_SECOND,
				"ticks_per_decision": DEFAULT_TICKS_PER_DECISION, "fallback_tokens": DEFAULT_FALLBACK_TOKENS,
				"failed_ticks": DEFAULT_FAILED_TICKS}
		return {"mode": "clock"}
	if raw is Dictionary and str(raw.get("mode", "")) == "tokens":
		return {
			"mode": "tokens",
			"tokens_per_second": _thinking_int_of(raw, "tokens_per_second", DEFAULT_TOKENS_PER_SECOND, 1, MAX_TOKENS_PER_SECOND),
			"ticks_per_decision": _thinking_int_of(raw, "ticks_per_decision", DEFAULT_TICKS_PER_DECISION, 0, MAX_THINKING_TICKS),
			"fallback_tokens": _thinking_int_of(raw, "fallback_tokens", DEFAULT_FALLBACK_TOKENS, 0, MAX_THINKING_TOKENS),
			"failed_ticks": _thinking_int_of(raw, "failed_ticks", DEFAULT_FAILED_TICKS, 0, MAX_THINKING_TICKS),
		}
	return {"mode": "clock"}


## Generated tokens charged at `tokens_per_second` of game time, rounded up to whole ticks. Exact integer
## arithmetic for normal values; saturated at MAX_THINKING_TICKS so huge input cannot overflow int64.
static func thinking_token_ticks(tokens: int, tokens_per_second: int) -> int:
	if tokens <= 0 or tokens_per_second <= 0:
		return 0
	var rate := mini(tokens_per_second, MAX_TOKENS_PER_SECOND)
	var denom := rate * TICK_MS
	var q := tokens / denom
	var r := tokens % denom
	if q > MAX_THINKING_TICKS / 1000:
		return MAX_THINKING_TICKS
	var out := q * 1000
	if r > 0:
		out += (r * 1000 + denom - 1) / denom
	return mini(out, MAX_THINKING_TICKS)


## The reported generated (output/completion) token count, or 0 when absent/null/non-numeric. Prompt and
## reasoning tokens are not charged here: completion already includes reasoning on backends that report it.
static func completion_tokens_of(tokens: Variant) -> int:
	if not (tokens is Dictionary):
		return 0
	var v: Variant = tokens.get("completion", null)
	if typeof(v) == TYPE_BOOL or not (typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT):
		return 0
	var fv := float(v)
	if not is_finite(fv) or fv <= 0.0:
		return 0
	if fv >= float(MAX_THINKING_TOKENS):
		return MAX_THINKING_TOKENS
	return int(fv)


## Name of the map the sim actually loaded (spec-v2 §1: a v2 config may leave the map to the sim, or say
## "pool"). Prefers a sim accessor, then the sim's `map_name` property, then observe(0).map.name.
static func sim_map_name(sim: Variant) -> String:
	if sim == null:
		return ""
	if sim.has_method("map_name"):
		return str(sim.map_name())
	if "map_name" in sim:
		return str(sim.get("map_name"))
	var o: Variant = sim.observe(0)
	if o is Dictionary and o.get("map") is Dictionary:
		return str(o["map"].get("name", ""))
	return ""


## Godot's JSON parser yields floats for every number. Convert integral floats to ints,
## recursively, so configs and commands round-trip identically (live run == replay).
static func normalize(v: Variant) -> Variant:
	match typeof(v):
		TYPE_FLOAT:
			var f: float = v
			if is_finite(f) and f == floorf(f) and absf(f) < 9.0e15:
				return int(f)
			return f
		TYPE_DICTIONARY:
			var out := {}
			for k in v:
				out[k] = normalize(v[k])
			return out
		TYPE_ARRAY:
			var arr: Array = []
			for x in v:
				arr.append(normalize(x))
			return arr
	return v


## Canonical form of a §5 command: JSON round-trip, integral floats -> int, except x/y which
## are floats for every tool but `build` (spec §5: build takes int tile coords).
static func canon_cmd(cmd: Variant) -> Dictionary:
	if not (cmd is Dictionary):
		return {"tool": "", "_invalid": str(cmd)}
	var parsed: Variant = JSON.parse_string(JSON.stringify(cmd))
	if not (parsed is Dictionary):
		return {"tool": "", "_invalid": str(cmd)}
	var c: Dictionary = normalize(parsed)
	var is_build := str(c.get("tool", "")) == "build"
	for k in FLOAT_KEYS:
		if c.has(k) and (c[k] is int or c[k] is float):
			c[k] = int(c[k]) if is_build else float(c[k])
	return c


static func repo_root() -> String:
	# A packaged desktop game (docs/downloads.md) has no repo, and its working directory is "/" when it is opened from
	# the Finder, so its traces/ and recordings/ go to the user data folder, next to profiles and models. The browser
	# build keeps relative paths in its in-memory filesystem (docs/web.md).
	if OS.has_feature("template") and not OS.has_feature("web"):
		return OS.get_user_data_dir()
	# game/ is the Godot project; the repo root is its parent.
	return ProjectSettings.globalize_path("res://").trim_suffix("/").get_base_dir()


## Resolve an output/input path: res:// and user:// are globalised, absolute paths kept,
## relative paths are taken relative to $NB_OUT_ROOT or else the repo root.
static func resolve_path(p: String) -> String:
	if p == "":
		return ""
	if p.begins_with("res://") or p.begins_with("user://"):
		return ProjectSettings.globalize_path(p)
	if p.is_absolute_path():
		return p
	var root := OS.get_environment("NB_OUT_ROOT")
	if root == "":
		root = repo_root()
	return root.path_join(p).simplify_path()


static func ensure_dir_for(path: String) -> void:
	var d := path.get_base_dir()
	if d != "" and not DirAccess.dir_exists_absolute(d):
		DirAccess.make_dir_recursive_absolute(d)


static func read_json(path: String) -> Variant:
	var p := path if (path.begins_with("res://") or path.begins_with("user://")) else resolve_path(path)
	if not FileAccess.file_exists(p):
		return null
	var txt := FileAccess.get_file_as_string(p)
	var v: Variant = JSON.parse_string(txt)
	return normalize(v) if v != null else null


static func write_json(path: String, data: Variant, indent: String = "") -> bool:
	ensure_dir_for(path)
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_error("runner: cannot write %s (%s)" % [path, error_string(FileAccess.get_open_error())])
		return false
	f.store_string(JSON.stringify(data, indent, false))
	f.store_string("\n")
	f.close()
	return true


static func hex64(h: int) -> String:
	return "%016x" % h


static func cost_ticks_for(latency_ms: int) -> int:
	return int(ceil(float(latency_ms) / float(TICK_MS)))


static func git_sha() -> String:
	var env := OS.get_environment("NB_GIT_SHA")
	if env != "":
		return env
	if OS.has_feature("web"):
		return "unknown"  # no processes in a browser (#8)
	if OS.has_feature("template"):
		# A packaged desktop game has no repo, and on a Mac without the developer tools `git` opens an install
		# dialog. scripts/desktop_bundle.sh writes the commit it built into res://build_info.json.
		var info: Variant = JSON.parse_string(FileAccess.get_file_as_string(BUILD_INFO)) if FileAccess.file_exists(BUILD_INFO) else null
		return str(info.get("commit", "unknown")) if info is Dictionary else "unknown"
	var out: Array = []
	var code := OS.execute("git", ["-C", repo_root(), "rev-parse", "HEAD"], out, true)
	if code == 0 and not out.is_empty():
		return str(out[0]).strip_edges()
	return "unknown"
