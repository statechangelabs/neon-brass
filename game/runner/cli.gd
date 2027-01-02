class_name RunnerCli
extends RefCounted
# CLI parsing for spec §7 (`godot --path game [--headless] -- <args>`).
#
#   --match=<config.json | default>     run a match (default = built-in scripted-vs-scripted config)
#   --verify-replay=<replay.json>       headless determinism check: re-run replay, compare final_hash
#   --replay=<replay.json>              (rendered playback is the UI lane's; headless => verify)
# Overrides applied on top of the config:
#   --seed=N --speed=F --time-mode=realtime|fast|fixed --max-ticks=N --fixed-latency=N
#   --p0=<controller> --p1=<controller>   JSON object, or shorthand:
#        scripted[:easy|normal|hard] | human | dev_bot | dev_llm[:latency_ms]
#        llm:<backend>:<model...>       e.g. llm:ollama:qwen2.5:7b-instruct
#        remote_api:<model>             claude-* plays on Anthropic, anything else on OpenAI
#        remote:<provider>:<model>      provider anthropic | openai | gemini | openrouter (ai/llm/providers.gd); also
#                                       llm:remote:<provider>:<model> and remote_api:<provider>:<model>,
#                                       e.g. llm:remote:openrouter:anthropic/claude-sonnet-5.5
#        profile:<name>                 a bot profile (game/ai/profiles/<name>.md, docs/profiles.md)
#        --p2= and --p3= add a third and a fourth seat (v2, docs/seats.md); a seat not named is scripted:normal
#   --seats=2|3|4   how many seats; --teams=ffa|2v2 or one name per seat, e.g. --teams=a,b,a,b
#   --f0=hackers|suits --f1=...   --trace=<path> --replay-out=<path> --match-id=<id>
#   --map=<res://...json | name | pool> --dev (force dev fake sim + bots) --allow-fake-llm
#   --ruleset=v1|v2   (docs/spec-v2.md §1; v1 removes the key, since a v1 config carries none)
#   --mechs           the mechs prototype on top of ruleset v2 (docs/mechs.md): config "mechs": true
#   --friction=off|low|medium|high   (v2 only, docs/friction.md; off removes the key)
#   --thinking-cost=clock|tokens   charge thinking by wall clock (default) or generated tokens (#119)
#   --tokens-per-second=N  --ticks-per-decision=N  --fallback-tokens=N  --failed-ticks=N
#                                  token-mode rates (set --thinking-cost=tokens unless the config already says so)
#   --airships        airships on top of ruleset v2 (docs/airships.md): config "airships": true
#   --pressure        overpressure on top of ruleset v2 (docs/pressure.md): config "pressure": true
#   --war             the match begins in the middle of a war (docs/warlord.md): more brass, workers and room, masts that pay
#   --scenario=<name | path>   a microscenario (docs/scenarios.md): its map, units, ruleset, factions and tick
#        limit replace the match's; seat 1 plays the scenario's opponent unless --p1 is given, seat 0 defaults to
#        scenario:naive. Works with or without --match (default config).

const U := preload("res://runner/rutil.gd")
const ScenarioScript := preload("res://sim/scenario.gd")
const PROFILES_PATH := "res://ai/bot_profiles.gd"
const PROVIDERS_PATH := "res://ai/llm/providers.gd"


static func parse(args: PackedStringArray) -> Dictionary:
	var out := {}
	for a in args:
		if not a.begins_with("--"):
			continue
		var body := a.substr(2)
		var eq := body.find("=")
		if eq == -1:
			out[body] = true
		else:
			out[body.substr(0, eq)] = body.substr(eq + 1)
	return out


static func default_config() -> Dictionary:
	return {
		"seed": 1234,
		"map": "res://data/maps/district_one.json",
		"max_ticks": 72000,
		"players": [
			{"faction": "hackers", "controller": {"type": "scripted", "level": "normal"}},
			{"faction": "suits", "controller": {"type": "scripted", "level": "normal"}},
		],
		"time_mode": "fast",
		"speed": 1.0,
		"fixed_latency_ticks": 0,
		"trace_path": "traces/run_default.jsonl",
		"replay_path": "recordings/run_default.replay.json",
		"headless": true,
	}


static func controller_from_shorthand(s: String) -> Dictionary:
	var st := s.strip_edges()
	if st.begins_with("{"):
		var v: Variant = JSON.parse_string(st)
		return U.normalize(v) if v is Dictionary else {"type": "invalid", "raw": s}
	var parts := st.split(":")
	var type := parts[0]
	match type:
		"scripted":
			return {"type": "scripted", "level": parts[1] if parts.size() > 1 else "normal"}
		"webmcp":
			# a browser agent (#86, docs/webmcp.md): a model seat answered through the page's tools
			return {"type": "webmcp", "max_think_ms": 30000}
		"dev_llm":
			return {"type": "dev_llm", "latency_ms": int(parts[1]) if parts.size() > 1 else 300}
		"llm":
			if parts.size() > 1 and parts[1] in ["remote", "remote_api"]:
				return remote_controller(":".join(parts.slice(2)))
			var backend := parts[1] if parts.size() > 1 else "ollama"
			var model := ":".join(parts.slice(2)) if parts.size() > 2 else "qwen2.5:7b-instruct"
			return {"type": "llm", "backend": backend, "model": model}
		"remote_api", "remote":
			return remote_controller(":".join(parts.slice(1)))
		"scenario":
			return {"type": "scenario", "policy": parts[1] if parts.size() > 1 else "naive"}
		"profile":
			return profile_controller(":".join(parts.slice(1)))
	return {"type": type}


## "ffa" (or "none"): nobody has allies. "2v2": seats 0 and 1 against 2 and 3. Else one name per seat, comma-separated.
static func teams_from(s: String, n: int) -> PackedStringArray:
	var out := PackedStringArray()
	out.resize(n)
	var parts := s.split(",") if s.contains(",") else (PackedStringArray(["a", "a", "b", "b"]) if s == "2v2" else PackedStringArray())
	for i in mini(n, parts.size()):
		out[i] = parts[i].strip_edges()
	return out


## A Remote API seat from "<provider>:<model>" or "<model>" (#75, docs/ai.md). A first part that names no provider is
## part of the model id, so remote_api:<model> gives the same config it always has.
static func remote_controller(rest: String) -> Dictionary:
	if ResourceLoader.exists(PROVIDERS_PATH):
		return load(PROVIDERS_PATH).shorthand(rest)
	return {"type": "remote_api", "model": rest}


## The controller config of bot profile `name` (docs/profiles.md). An unknown or invalid profile gives
## {"type": "invalid", "error": ...}, which RunnerFactory reports instead of starting the match.
static func profile_controller(name: String) -> Dictionary:
	if not ResourceLoader.exists(PROFILES_PATH):
		return {"type": "invalid", "raw": "profile:" + name, "error": "bot profiles are not in this build"}
	var r: Dictionary = load(PROFILES_PATH).find(name)
	if not r.ok:
		return {"type": "invalid", "raw": "profile:" + name, "error": str(r.error)}
	return (r.profile.controller as Dictionary).duplicate(true)


static func _thinking_cli_int_error(flag: String, v: Variant, minimum: int, maximum: int) -> String:
	var n := 0
	if v is int:
		n = v
	elif v is float:
		if not is_finite(v) or v != floorf(v):
			return "--%s must be a whole number" % flag
		n = int(v)
	elif v is String:
		var s := str(v)
		if not s.is_valid_int():
			return "--%s must be a whole number" % flag
		n = s.to_int()
	else:
		return "--%s must be a whole number" % flag
	if n < minimum or n > maximum:
		return "--%s must be between %d and %d" % [flag, minimum, maximum]
	return ""


## "" when the thinking-cost CLI numeric flags are valid, else the first error message.
static func thinking_flags_error(opts: Dictionary) -> String:
	var flags := {"tokens-per-second": [1, U.MAX_TOKENS_PER_SECOND],
		"ticks-per-decision": [0, U.MAX_THINKING_TICKS],
		"fallback-tokens": [0, U.MAX_THINKING_TOKENS],
		"failed-ticks": [0, U.MAX_THINKING_TICKS]}
	for flag in flags:
		if opts.has(flag):
			var err := _thinking_cli_int_error(str(flag), opts[flag], int(flags[flag][0]), int(flags[flag][1]))
			if err != "":
				return err
	return ""


static func _thinking_cli_int(v: Variant) -> Variant:
	if v is int:
		return v
	if v is String and str(v).is_valid_int():
		return str(v).to_int()
	if v is float and is_finite(v) and v == floorf(v):
		return int(v)
	return v  # invalid values stay as-is for MatchRunner's config validation to refuse


## Returns {"config": Dictionary, "error": String}
static func build_config(opts: Dictionary) -> Dictionary:
	var tc_flag_err := thinking_flags_error(opts)
	if tc_flag_err != "":
		return {"config": {}, "error": tc_flag_err}
	var src := str(opts.get("match", "default"))
	var cfg: Dictionary
	if src == "default" or src == "true" or src == "":
		cfg = default_config()
	else:
		var v: Variant = U.read_json(src)
		if not (v is Dictionary):
			return {"config": {}, "error": "cannot read match config '%s' (resolved %s)" % [src, U.resolve_path(src)]}
		cfg = v
	cfg = apply_overrides(cfg, opts)
	if src in ["default", "true", ""] and not opts.has("map") and cfg["players"].size() > 2:
		cfg.erase("map")   # the default map has two starts: the sim picks one with room (docs/seats.md)
	if opts.has("scenario"):
		return with_scenario(cfg, opts)
	return {"config": cfg, "error": ""}


## --scenario=<name|path>: the scenario's match config on top of cfg (overrides already applied). Seat 0 keeps a
## --p0 controller (default scenario:naive); seat 1 is the scenario's opponent unless --p1 names one. Default
## trace and replay paths get the scenario's name. Returns {"config", "error"}.
static func with_scenario(cfg: Dictionary, opts: Dictionary) -> Dictionary:
	var ld := ScenarioScript.load_spec(str(opts["scenario"]))
	if ld["error"] != "":
		return {"config": {}, "error": ld["error"]}
	var c := cfg.duplicate(true)
	if not opts.has("p0"):
		c["players"][0]["controller"] = {"type": "scenario", "policy": "naive"}
	var nm := str(ld["spec"]["name"])
	if not opts.has("trace") and str(c.get("trace_path", "")) == str(default_config()["trace_path"]):
		c["trace_path"] = "traces/scenario_%s.jsonl" % nm
	if not opts.has("replay-out") and str(c.get("replay_path", "")) == str(default_config()["replay_path"]):
		c["replay_path"] = "recordings/scenario_%s.replay.json" % nm
	return {"config": ScenarioScript.match_config(ld["spec"], c, opts.has("p1")), "error": ""}


static func apply_overrides(cfg_in: Dictionary, opts: Dictionary) -> Dictionary:
	var cfg: Dictionary = cfg_in.duplicate(true)
	if opts.has("seed"):
		cfg["seed"] = int(opts["seed"])
	if opts.has("speed"):
		cfg["speed"] = float(opts["speed"])
	if opts.has("time-mode"):
		cfg["time_mode"] = str(opts["time-mode"])
	if opts.has("max-ticks"):
		cfg["max_ticks"] = int(opts["max-ticks"])
	if opts.has("fixed-latency"):
		cfg["fixed_latency_ticks"] = int(opts["fixed-latency"])
	if opts.has("trace"):
		cfg["trace_path"] = str(opts["trace"])
	if opts.has("replay-out"):
		cfg["replay_path"] = str(opts["replay-out"])
	if opts.has("match-id"):
		cfg["match_id"] = str(opts["match-id"])
	if opts.has("map"):
		cfg["map"] = str(opts["map"])
	if opts.has("ruleset"):
		# MatchRunner.setup rejects anything but v1/v2. v1 is the default, so it leaves the config without the key.
		var rs := str(opts["ruleset"])
		if rs == "v1":
			cfg.erase("ruleset")
		else:
			cfg["ruleset"] = rs
	if opts.has("mechs"):
		# MatchRunner.setup rejects it without ruleset v2. Off is the default, so "--mechs=false" removes the key.
		if str(opts["mechs"]) in ["false", "0", "off"]:
			cfg.erase("mechs")
		else:
			cfg["mechs"] = true
	if opts.has("airships"):   # docs/airships.md; off removes the key, as with mechs
		if str(opts["airships"]) in ["false", "0", "off"]:
			cfg.erase("airships")
		else:
			cfg["airships"] = true
	if opts.has("pressure"):   # docs/pressure.md; the same
		if str(opts["pressure"]) in ["false", "0", "off"]:
			cfg.erase("pressure")
		else:
			cfg["pressure"] = true
	if opts.has("war") and not str(opts["war"]) in ["false", "0", "off"]:   # docs/warlord.md
		load("res://runner/war_start.gd").apply(cfg)
	if opts.has("friction"):
		# docs/friction.md: off removes the key, since a config without friction has none.
		var fr := str(opts["friction"])
		if fr == "off" or fr == "" or fr == "true":
			cfg.erase("friction")
		else:
			cfg["friction"] = fr
	if opts.has("thinking-cost"):
		# docs/harness.md Scheduling (#119): clock is the default, so it removes the key.
		var tc := str(opts["thinking-cost"])
		if tc in ["clock", "off", ""] or str(opts["thinking-cost"]) == "true":
			cfg.erase("thinking_cost")
		else:
			cfg["thinking_cost"] = tc
	var tc_flags := {"tokens-per-second": "tokens_per_second", "ticks-per-decision": "ticks_per_decision",
		"fallback-tokens": "fallback_tokens", "failed-ticks": "failed_ticks"}
	var has_tc_knob := false
	for flag in tc_flags:
		if opts.has(flag):
			has_tc_knob = true
	if has_tc_knob:
		var raw_tc: Variant = cfg.get("thinking_cost", null)
		var spec: Dictionary = {}
		if raw_tc is Dictionary:
			spec = raw_tc.duplicate(true)
		elif raw_tc is String and str(raw_tc) == "tokens":
			spec = {"mode": "tokens"}
		elif opts.has("thinking-cost"):
			spec = {"mode": str(raw_tc) if raw_tc != null and str(raw_tc) != "" else "clock"}
		else:
			spec = {"mode": "tokens"}
		if not opts.has("thinking-cost") and str(spec.get("mode", "")) != "tokens":
			spec["mode"] = "tokens"
		for flag in tc_flags:
			if opts.has(flag):
				spec[tc_flags[flag]] = _thinking_cli_int(opts[flag])
		cfg["thinking_cost"] = spec
	if opts.has("false-reports"):
		if str(opts["false-reports"]) in ["false", "0", "off"]:
			cfg.erase("false_reports")
		else:
			cfg["false_reports"] = true
	if opts.has("dev"):
		cfg["dev_fakes"] = true
	if opts.has("allow-fake-llm"):
		cfg["allow_fake_llm"] = true
	var players: Array = cfg.get("players", [])
	while players.size() < 2:
		players.append({"faction": "hackers" if players.is_empty() else "suits", "controller": {"type": "scripted"}})
	var want := players.size()
	for i in 4:
		if opts.has("p%d" % i) or opts.has("f%d" % i):
			want = maxi(want, i + 1)
	if opts.has("seats"):
		want = clampi(int(opts["seats"]), 2, 4)
	while players.size() < want:
		players.append({"faction": "hackers" if players.size() % 2 == 0 else "suits", "controller": {"type": "scripted", "level": "normal"}})
	players = players.slice(0, want)
	for i in want:
		if opts.has("p%d" % i):
			players[i]["controller"] = controller_from_shorthand(str(opts["p%d" % i]))
		if opts.has("f%d" % i):
			players[i]["faction"] = str(opts["f%d" % i])
	if opts.has("teams"):
		var names := teams_from(str(opts["teams"]), want)
		for i in want:
			if names[i] == "":
				players[i].erase("team")
			else:
				players[i]["team"] = names[i]
	cfg["players"] = players
	return cfg
