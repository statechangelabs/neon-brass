class_name LlmController
extends "res://ai/controller.gd"
## Spec §8/§10 LLM player: one single-shot call per decision.
## observation -> prompt -> backend chat (async, streamed) -> reasoning capture ->
## tool calls (native or fallback parsers) -> §5 validation (max 12) -> decision.
##
## Config keys (match config controller dict, §6):
##   backend: ollama | llama_server | mlx | openai_compat | remote_api
##   model, base_url, api_key_env (remote), provider ("anthropic"|"openai", remote_api)
##   max_think_ms (default 20000): abort the call after this; commands = []
##   temperature, max_tokens, num_ctx (ollama), think (ollama: true/false/"low"...),
##   native_tools (force true/false), default_wait_ticks (appended when model sends no wait)
##   prompt: "lite" (default: short system prompt + text state + advisor) | "full" (JSON observation)
##     | "rules" (rules only: the same system prompt for every model and faction, the game's rules and
##     stats from game/data, the lite text state, no strategy and no advisor)
##   advisor (lite only, default true), advisor_pick (default true: the model may answer
##   "USE 1,3" to issue numbered advisor suggestions), max_commands (lite default 6, full 12)
##   In lite mode thinking defaults off (config think overrides) and max_tokens defaults to 384.
##   plan (lite, default true): the reply starts with "PLAN: <1-2 sentences>" so spectators see
##   the strategy; the reply text streams into the thinking panel (thinking_partial).
##   ruleset: "v1" | "v2", used only when the observation has no "ruleset" (obs.ruleset wins; spec-v2 §1).
##   In v2 every prompt is rules-only (docs/spec-v2.md, rules-only principle): "lite" and "rules" both give the v2
##   rules prompt and text state with no advisor, "full" the v2 rules prompt with the JSON observation. Tools come
##   from tools_v2.json and validation uses the v2 table.
##   mode: "benchmark" (default) | "strategy" | "coached"; strategy: text or {fields, notes} (docs/orders.md, AiOrders).
##   Player orders never touch the system prompt: the ORDERS block goes at the top of the user message, and only in
##   strategy / coached mode. Benchmark mode ignores strategy and orders, so its prompts are unchanged.

const _Prompt = preload("res://ai/prompt.gd")
const _Tools = preload("res://ai/tools.gd")
const _Reasoning = preload("res://ai/reasoning.gd")
const _Repair = preload("res://ai/repair.gd")
const _Advisor = preload("res://ai/advisor.gd")
const _Rules = preload("res://ai/game_rules.gd")
const _Orders = preload("res://ai/orders.gd")

var client: RefCounted
var notes = _Prompt.Notes.new()
var max_think_ms: int = 20000
var _probe: Dictionary = {}
var _system_hash: String = ""
## Set true while a call is in flight; abort() makes the current call stop.
var busy: bool = false
var _abort_requested := false
var lite := true
var rules_only := false
var use_advisor := true
var advisor_pick := true
var max_commands := 6
var plan := true
var _advice: Dictionary = {}
var _ruleset := "v1"
var _mechs := false   # the match has the v2 mechs setting on (docs/mechs.md): read from obs.mechs each turn
## Player orders (AiOrders): the mode, the configured strategy and the current live order (coached only).
var orders_mode := _Orders.DEFAULT_MODE
var _strategy_cfg: Variant = ""
var order_text := ""
var order_tick := -1
var _orders_block := ""


func _init(p_player: int = 0, p_config: Dictionary = {}, p_faction: String = "", p_client: RefCounted = null) -> void:
	super(p_player, p_config, p_faction)
	client = p_client
	max_think_ms = int(p_config.get("max_think_ms", 20000))
	lite = String(p_config.get("prompt", "lite")) != "full"
	rules_only = String(p_config.get("prompt", "lite")) == "rules"
	use_advisor = lite and not rules_only and bool(p_config.get("advisor", true))
	advisor_pick = use_advisor and bool(p_config.get("advisor_pick", true))
	plan = lite and bool(p_config.get("plan", true))
	max_commands = clampi(int(p_config.get("max_commands", 6 if lite else _Tools.MAX_COMMANDS)), 1, _Tools.MAX_COMMANDS)
	orders_mode = _Orders.mode_of(p_config)
	_strategy_cfg = p_config.get("strategy", "")
	if lite and client != null and String(client.backend) in ["ollama", "llama_server", "mlx"] \
			and typeof(client.get("extra")) == TYPE_DICTIONARY:
		if not client.extra.has("think"):
			client.extra["think"] = false
		if not client.extra.has("max_tokens"):
			client.extra["max_tokens"] = 384


## What the player's words were in the prompt of the latest decision: {"strategy", "order", "order_tick"} (-1 = no order).
## The live order (order_text, order_tick) may be newer: a coach can speak while the model still thinks.
var told := {}
var order_revision := 0   # identical words can be spoken twice at the same tick
## The metadata of the last prompt built, frozen before the model call (#177). prompt_meta() reads this snapshot
## so an order (or any other controller change) while the model thinks cannot rewrite the decision record.
var _prompt_meta_snap: Dictionary = {}
## Ownership token for decide(): a cancelled or superseded call must not clear cancellation, overwrite the
## shared prompt snapshot, or publish a decision after it resumes from an await.
var _call_seq: int = 0
var _active_call: int = 0
var _cancelled_call: int = 0


func describe() -> String:
	return "%s:%s" % [client.backend if client else "?", client.model if client else "?"]


func prompt_meta() -> Dictionary:
	if not _prompt_meta_snap.is_empty():
		return _prompt_meta_snap.duplicate(true)
	return _prompt_meta_now()


func _prompt_meta_now() -> Dictionary:
	var pm := {"backend": client.backend if client else "", "model": client.model if client else "",
		"system_hash": _system_hash, "native_tools": client.native_tools if client else false,
		"prompt_style": "rules" if rules_only else ("lite" if lite else "full"), "advisor": use_advisor, "plan": plan}
	if _ruleset == "v2":
		pm["ruleset"] = "v2"
		pm["prompt_style"] = "full" if not lite else "rules"
		pm["advisor"] = false
	if _mechs:   # only with the setting on, so v2 prompt_meta stays as it was
		pm["mechs"] = true
	if orders_mode != _Orders.DEFAULT_MODE:   # benchmark prompt_meta stays as it was
		pm["orders_mode"] = orders_mode
		pm["orders_block"] = _orders_block
		if int(told.get("order_tick", -1)) >= 0:   # the order in this prompt, not one that came while the model was thinking (#177)
			pm["order"] = told.order
			pm["order_tick"] = told.order_tick
	return pm


## Live order from the player (coached mode only; "" clears it). Returns false when this seat's mode does not take
## live orders. The order reaches the model on its next decision (MatchRunner.submit_order also wakes the seat).
func set_order(text: String, tick: int) -> bool:
	if orders_mode != "coached":
		return false
	order_revision += 1
	order_text = _Orders.clean(text, _Orders.ORDER_MAX_CHARS)
	order_tick = tick if order_text != "" else -1
	return true


## This seat's strategy text for its faction and ruleset ("" in benchmark mode).
func strategy_text(ruleset: String = "") -> String:
	if orders_mode == _Orders.DEFAULT_MODE:
		return ""
	return _Orders.strategy_text(_strategy_cfg, faction, ruleset if ruleset != "" else _ruleset)


## The ORDERS block for this turn ("" in benchmark mode or with nothing to say). `order_snap` freezes the
## live order, tick and revision captured when a decision started; empty uses the live state (direct callers).
func orders_block(obs: Dictionary, ctx: Dictionary, order_snap: Dictionary = {}) -> String:
	if orders_mode == _Orders.DEFAULT_MODE:
		return ""
	var now := int(obs.get("tick", ctx.get("tick", 0)))
	var o_text: String = str(order_snap.get("order", order_text))
	var o_tick: int = int(order_snap.get("order_tick", order_tick))
	var o_rev: int = int(order_snap.get("revision", order_revision))
	var live := orders_mode == "coached" and o_tick >= 0
	told = {"strategy": strategy_text(ruleset_for(obs, ctx)), "order": o_text if live else "", "order_tick": o_tick if live else -1,
		"revision": o_rev, "tick": now}
	return _Orders.block(told.strategy, o_text if live else "", o_tick if live else -1, now)


## The ruleset to play: obs.ruleset (spec-v2 §1), else ctx.ruleset, else this controller's config "ruleset", else v1.
func ruleset_for(obs: Dictionary, ctx: Dictionary = {}) -> String:
	return _Rules.ruleset_of(obs, _Rules.ruleset_of(ctx, String(config.get("ruleset", "v1"))))


func prepare() -> Dictionary:
	_probe = await client.probe()
	return _probe


## Spec §15: runner calls cancel() on max_think_ms; aborts the in-flight HTTP request.
func cancel() -> void:
	_abort_requested = true
	if _active_call > 0:
		_cancelled_call = _active_call


func abort() -> void:
	cancel()


func _begin_call() -> int:
	_call_seq += 1
	_active_call = _call_seq
	_cancelled_call = 0
	_abort_requested = false
	return _call_seq


func _call_live(call_id: int) -> bool:
	return call_id == _active_call and call_id != _cancelled_call


func _finish_call(call_id: int) -> void:
	if call_id == _active_call:
		busy = false


func build_messages(obs: Dictionary, ctx: Dictionary, order_snap: Dictionary = {}) -> Array:
	var f := faction if faction != "" else String(obs.get("faction", "hackers"))
	_ruleset = ruleset_for(obs, ctx)
	_mechs = _ruleset == "v2" and _Rules.mechs_of(obs)
	_orders_block = orders_block(obs, ctx, order_snap)
	# A microscenario's SCENARIO block (docs/scenarios.md) goes first, then the ORDERS block; both "" in a normal
	# benchmark match, so its prompts are unchanged.
	var top := _Prompt.scenario_block(obs)
	if _orders_block != "":
		top = _orders_block if top == "" else top + "\n" + _orders_block
	var sys: String
	var user: String
	if lite:
		var opts := {"native_tools": client.native_tools,
			"hybrid_prompt": client.hybrid_prompt, "max_commands": max_commands, "advisor": use_advisor,
			"advisor_pick": advisor_pick, "plan": plan, "rules": rules_only}
		if _ruleset == "v2":
			opts["ruleset"] = "v2"
		if top != "":
			opts["orders"] = top
		var lm := lite_messages(obs, ctx, f, notes.get_all(), opts)
		_advice = lm.advice
		sys = lm.system
		user = lm.user
	elif _ruleset == "v2":
		sys = _Prompt.system_prompt(f, client.native_tools, client.hybrid_prompt, "v2", _friction_of(obs), _mechs, _Rules.seats_of(obs), _Rules.extras_of(obs), _Rules.own_rules_of(obs))
		user = _with_orders(top, _Prompt.user_message(obs, ctx, notes.get_all()))
	else:
		sys = _Prompt.system_prompt(f, client.native_tools, client.hybrid_prompt)
		user = _with_orders(top, _Prompt.user_message(obs, ctx, notes.get_all()))
	_system_hash = str(sys.hash())
	_prompt_meta_snap = _prompt_meta_now()
	return [{"role": "system", "content": sys}, {"role": "user", "content": user}]


## The lite prompt an LLM in this seat gets: {system, user, advice}. Shared with ScriptedBot's
## record_prompt mode, so a scripted teacher's trace rows carry exactly the student's input.
## opts: native_tools (true), hybrid_prompt (false), max_commands (6), advisor (true),
## advisor_pick (true), plan (true), rules (false: the rules-only prompt, no advisor),
## ruleset (default obs.ruleset, else v1). v2 is always the rules-only prompt with no advisor (spec-v2 rules-only principle);
## a v2 observation with "mechs" (docs/mechs.md) adds the MECHS section and the train tool's loadout.
## orders ("": AiOrders.block, docs/orders.md): the player's ORDERS block; it goes in the user message, never the system.
static func lite_messages(obs: Dictionary, ctx: Dictionary, f: String, note_list: Array, opts: Dictionary) -> Dictionary:
	var ob := String(opts.get("orders", ""))
	var native: bool = bool(opts.get("native_tools", true))
	var hybrid: bool = bool(opts.get("hybrid_prompt", false))
	var adv_on: bool = bool(opts.get("advisor", true))
	var pick: bool = adv_on and bool(opts.get("advisor_pick", true))
	var pl: bool = bool(opts.get("plan", true))
	var mc: int = clampi(int(opts.get("max_commands", 6)), 1, _Tools.MAX_COMMANDS)
	if _Rules.ruleset_of(obs, String(opts.get("ruleset", "v1"))) == "v2":
		return {"system": _Prompt.system_prompt_rules(native, hybrid, mc, pl, "v2", false, _friction_of(obs), _Rules.mechs_of(obs), _Rules.seats_of(obs), _Rules.extras_of(obs),
			_Rules.own_rules_of(obs)),
			"user": _Prompt.user_message_rules(obs, ctx, note_list, f, pl, ob), "advice": {}}
	if bool(opts.get("rules", false)):
		return {"system": _Prompt.system_prompt_rules(native, hybrid, mc, pl),
			"user": _Prompt.user_message_rules(obs, ctx, note_list, f, pl, ob), "advice": {}}
	var advice: Dictionary = _Advisor.advise(obs) if adv_on else {}
	if pick and not advice.is_empty():
		advice["pick"] = true
	return {"system": _Prompt.system_prompt_lite(f, native, hybrid, mc, pick, pl),
		"user": _with_orders(ob, _Prompt.user_message_lite(obs, ctx, note_list, advice, (not native) or hybrid, pl)),
		"advice": advice}


## observe().friction (v2, docs/friction.md), {} when the match has none: the rules prompt states it only then.
static func _friction_of(obs: Dictionary) -> Dictionary:
	var fr: Variant = obs.get("friction", {})
	return fr if fr is Dictionary else {}


## Paths without a side line (v1 lite, JSON observation): the ORDERS block opens the user message.
static func _with_orders(block: String, user: String) -> String:
	return user if block == "" else block + "\n" + user


func decide(obs: Dictionary, ctx: Dictionary) -> Dictionary:
	var call_id := _begin_call()
	busy = true
	told = {}
	_prompt_meta_snap = {}
	_orders_block = ""
	_system_hash = ""
	_advice = {}
	# Freeze the live order at decision entry: a coach order arriving while the probe runs or a capability retry
	# is pending belongs to the next decision, not this one (its say tick is after this decision's tick).
	var order_snap := {"order": order_text, "order_tick": order_tick, "revision": order_revision}
	if faction == "":
		faction = String(obs.get("faction", ""))
	# Static seat metadata is set before the first probe await so a prompt_meta read while that probe is in
	# flight (or after its timeout) already describes this seat's ruleset/mechs rather than the v1 defaults.
	_ruleset = ruleset_for(obs, ctx)
	_mechs = _ruleset == "v2" and _Rules.mechs_of(obs)
	if _probe.is_empty():
		var pr: Variant = await client.probe()
		if not _call_live(call_id):
			_finish_call(call_id)
			return {}
		_probe = pr if pr is Dictionary else {}
	var t0 := Time.get_ticks_msec()
	var tools: Array = _Tools.openai_tools(PackedStringArray(), _ruleset, _mechs, _ruleset == "v2" and not _Rules.seats_of(obs).is_empty(), _Rules.extras_of(obs))
	var attempts := 0
	var res: Dictionary = {}
	var messages: Array = []
	# The exact prompt metadata sent on the last attempt, snapshotted before the model call (#177).
	var sent_meta: Dictionary = {}
	# Reasoning tokens stream as thinking; without them (lite mode) the reply prose streams instead.
	var streamed := {"thinking": false, "prose": ""}
	while true:
		attempts += 1
		messages = build_messages(obs, ctx, order_snap)
		sent_meta = prompt_meta()
		sent_meta["system_prompt"] = String(messages[0].content) if not messages.is_empty() else ""
		sent_meta["user_prompt"] = String(messages[1].content) if messages.size() > 1 else ""
		sent_meta["tools_hash"] = str(JSON.stringify(tools).hash())
		var remaining: int = max_think_ms - (Time.get_ticks_msec() - t0)
		res = await client.chat(messages, tools, {
			"max_ms": max(remaining, 1),
			"on_thinking": func(t: String) -> void:
				if not _call_live(call_id):
					return
				streamed.thinking = true
				thinking_partial.emit(player, t),
			"on_content": func(t: String) -> void:
				if not _call_live(call_id) or streamed.thinking:
					return
				var pr := _Prompt.stream_prose(t)
				if pr != "" and pr != streamed.prose:
					streamed.prose = pr
					thinking_partial.emit(player, pr),
			"should_abort": func() -> bool: return _abort_requested or not _call_live(call_id),
		})
		if not _call_live(call_id):
			_finish_call(call_id)
			return {}
		var raw_error := str(res.get("error", ""))
		res["error"] = client.call("sanitize_error", raw_error) if client.has_method("sanitize_error") else AiHttp.redact_error(raw_error)
		# Capability mismatch discovered at call time: rebuild prompt and retry once.
		if not res.ok and attempts < 2 and String(res.error) in ["tools_unsupported", "thinking_unsupported"]:
			continue
		break
	_finish_call(call_id)
	var latency: int = Time.get_ticks_msec() - t0
	var timed_out: bool = bool(res.get("timed_out", false)) or latency >= max_think_ms
	var cr := commands_from_reply(String(res.get("thinking", "")), String(res.get("content", "")), res.get("tool_calls", []),
		obs, _advice if advisor_pick else {}, bool(config.get("repair", true)), max_commands, _ruleset)
	var ex: Dictionary = cr.ex
	var used: Array = cr.used
	var repairs: Array = cr.repairs
	var batch: Dictionary = cr.batch
	var commands: Array = batch.commands
	if timed_out or res.get("aborted", false):
		# Spec §8: max_think_ms aborts a call (cost = max, commands = []).
		commands = []
		latency = max(latency, max_think_ms) if timed_out else latency
	elif not bool(res.get("ok", false)) and commands.is_empty():
		# The call failed outright (no key, HTTP error, refusal). Back off instead of re-calling
		# every tick: long for errors that will not fix themselves, short for transient ones.
		commands = [{"tool": "wait", "ticks": backoff_ticks(String(res.get("error", "")))}]
	else:
		var dw := int(config.get("default_wait_ticks", 0))
		if dw > 0 and not commands.any(func(c): return c.tool == "wait"):
			commands.append({"tool": "wait", "ticks": clampi(dw, 1, 200)})
	if ex.thinking == "" and not batch.notes.is_empty():
		ex.thinking = "(note) " + String(batch.notes.back())
	# Rules-only seats (every v2 seat) leave wait() out of their note, as the scripted teachers' rules recordings do
	# (scripted_bot.gd, scripted_bot_v2.gd): a waiting turn reads "did: nothing | PLAN ...", the form every SFT row's
	# "Your recent notes" line has. Before 2026-12-12 the seat wrote "did: wait", a string no training row contains
	# (Fable data review, #50).
	var noted: Array = commands
	if rules_only or _ruleset == "v2":
		noted = commands.filter(func(c): return String(c.get("tool", "")) != "wait")
	var note_text: String = batch.notes.back() if not batch.notes.is_empty() else _Prompt.summarize(ex.thinking, noted)
	notes.push(int(obs.get("tick", ctx.get("tick", 0))), note_text)
	var tokens: Dictionary = res.get("tokens", {})
	var raw := {
		"backend": client.backend, "model": client.model, "ok": res.get("ok", false),
		"error": res.get("error", ""), "timed_out": timed_out, "aborted": res.get("aborted", false),
		"parser": ex.parser, "native_tools": client.native_tools,
		"content": String(res.get("content", "")).substr(0, 4000),
		"tool_calls_raw": ex.calls, "plan": _Prompt.extract_plan(String(res.get("content", ""))), "rejected": batch.rejected, "dropped": batch.dropped,
		"notes": batch.notes, "repairs": repairs, "repair_version": _Repair.VERSION if bool(config.get("repair", true)) else 0, "first_token_ms": res.get("first_token_ms", -1), "attempts": attempts,
	}
	if use_advisor and _ruleset != "v2":
		raw["advisor_used"] = used
		raw["advisor_calls"] = _advice.get("calls", [])
		raw["advisor_followed"] = _followed(_advice.get("calls", []), commands)
	var d := make_decision(commands, ex.thinking, latency, tokens, raw)
	# Spec §15: exact prompt for HALO export, frozen before the call so a mid-flight order cannot change it (#177).
	d["prompt_meta"] = sent_meta
	decision_made.emit(player, d)
	return d


## Keep a provider's echoed credentials out of the decision, UI and all downstream trace/replay writers.
func sanitize_error(text: String) -> String:
	return str(client.call("sanitize_error", text)) if client != null and client.has_method("sanitize_error") else AiHttp.redact_error(text)


## Reply -> commands, the LLM seat's whole post-processing path: reasoning/tool-call extraction,
## advisor `USE n` picks (when `pick_advice` is the advisor dict; {} = off), observation-aware
## repair, then §5 validate_batch. Shared with the GRPO branch server (runner/branch_server.gd), so a
## scored reply is turned into exactly the commands the game would submit.
## `ruleset` "" = obs.ruleset (v1 when absent); v2 validates against the v2 tool table, with mech training when the
## observation has "mechs" (docs/mechs.md).
## Returns {"ex": extract() dict, "used": [advisor picks], "repairs": [String], "batch": validate_batch() dict}.
static func commands_from_reply(thinking_field: String, content: String, native_calls: Array, obs: Dictionary,
		pick_advice: Dictionary, do_repair: bool, max_cmds: int, ruleset: String = "") -> Dictionary:
	var rs := ruleset if ruleset in _Rules.RULESETS else _Rules.ruleset_of(obs)
	var ex := _Reasoning.extract(thinking_field, content, native_calls)
	var map: Dictionary = obs.get("map", {})
	var calls: Array = ex.calls
	var used: Array = []
	if not pick_advice.is_empty():
		used = parse_use(String(ex.visible), pick_advice.get("calls", []).size())
		var picked: Array = []
		for i in used:
			picked.append(pick_advice.calls[i - 1].duplicate(true))
		calls = picked + calls
	var repairs: Array = []
	if do_repair:
		var fixed := _Repair.repair_batch(calls, obs, rs)
		calls = fixed.calls
		repairs = fixed.repairs
	var batch := _Tools.validate_batch(calls, int(map.get("w", 64)), int(map.get("h", 64)), max_cmds, rs,
		rs == "v2" and _Rules.mechs_of(obs), rs == "v2" and not _Rules.seats_of(obs).is_empty(), _Rules.extras_of(obs))
	return {"ex": ex, "used": used, "repairs": repairs, "batch": batch}


## Wait after a failed call: 200 ticks (10 s game time) for config, auth and billing errors, 60 for transient ones.
static func backoff_ticks(err: String) -> int:
	var e := err.to_lower()
	for k in ["missing_api_key", "http_401", "http_402", "http_403", "http_404", "http_400", "authentication", "permission",
			"not_found", "api key not valid", "insufficient", "credit", "quota", "spend_limit"]:
		if e.contains(k):
			return 200
	return 60


## How many advisor suggestions were issued unchanged (same tool and key arguments).
static func _followed(adv: Array, commands: Array) -> int:
	var n := 0
	for a in adv:
		for c in commands:
			if String(c.get("tool", "")) != String(a.get("tool", "")):
				continue
			var same := true
			for k in a:
				if k != "tool" and str(c.get(k)) != str(a[k]) and not (typeof(a[k]) in [TYPE_INT, TYPE_FLOAT] and typeof(c.get(k)) in [TYPE_INT, TYPE_FLOAT] and int(c[k]) == int(a[k])):
					if typeof(a[k]) == TYPE_ARRAY and typeof(c.get(k)) == TYPE_ARRAY and a[k].size() == c[k].size():
						continue
					same = false
			if same:
				n += 1
				break
	return n


## "USE 1,3" / "use: 2 and 4" / "USE ALL" -> [1, 3] (1-based, unique, in range). Last USE line wins.
static func parse_use(text: String, n: int) -> Array:
	var re := RegEx.create_from_string("(?m)(?:^[ \\t>*\\-]*(?i:use)|\\bUSE)\\b\\s*:?\\s*((?i:all)|\\[?\\d+\\]?(?:\\s*(?:,|and|&|\\s)\\s*\\[?\\d+\\]?)*)")
	var ms := re.search_all(text)
	if ms.is_empty():
		return []
	var g := ms[ms.size() - 1].get_string(1).to_lower()
	var out: Array = []
	if g == "all":
		for i in range(1, n + 1):
			out.append(i)
		return out
	for m in RegEx.create_from_string("\\d+").search_all(g):
		var i := int(m.get_string())
		if i >= 1 and i <= n and not out.has(i):
			out.append(i)
	return out
