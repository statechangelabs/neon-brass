extends RefCounted
## Token-based thinking cost (issue #119): the opt-in rule, its rates and fallbacks, the default
## wall-clock rule left untouched, and the rule/charge recorded in traces, replays and summaries.

const U := preload("res://runner/rutil.gd")
const Cli := preload("res://runner/cli.gd")
const Runner := preload("res://runner/match_runner.gd")
const ReplayIO := preload("res://runner/replay_io.gd")


class StubSeat extends RefCounted:
	var latency_ms := 0
	var tokens: Variant = {"prompt": 900, "completion": 60, "reasoning": 10}
	var error := ""
	var calls := 0
	var seen_last: Array = []

	func decide(obs: Dictionary, _ctx: Dictionary) -> Dictionary:
		calls += 1
		var ld: Variant = obs.get("last_decision", {})
		seen_last.append(ld.duplicate(true) if ld is Dictionary else {})
		var d := {"commands": [{"tool": "wait", "ticks": 10}], "thinking": "plan", "latency_ms": latency_ms}
		if tokens is Dictionary:
			d["tokens"] = tokens.duplicate(true)
		if error != "":
			d["raw"] = {"error": error}
		return d


static func _rule(rate: int = 50, fixed: int = 2, fallback: int = 128, failed: int = 20) -> Dictionary:
	return {"mode": "tokens", "tokens_per_second": rate, "ticks_per_decision": fixed,
		"fallback_tokens": fallback, "failed_ticks": failed}


func _cfg(extra: Dictionary = {}) -> Dictionary:
	var cfg := {
		"seed": 7, "max_ticks": 120, "time_mode": "fast", "headless": true,
		"trace_path": "", "replay_path": "", "dev_fakes": true,
		"players": [
			{"faction": "hackers", "controller": {"type": "llm", "model": "stub0"}},
			{"faction": "suits", "controller": {"type": "llm", "model": "stub1"}},
		],
	}
	cfg.merge(extra, true)
	return cfg


func _setup(cfg: Dictionary, stubs: Array = []) -> Dictionary:
	var r = Runner.new()
	var err: String = r.setup(cfg)
	if err != "":
		return {"error": err, "runner": null}
	for i in stubs.size():
		if stubs[i] != null:
			r.agents[i]["controller"] = stubs[i]
	return {"error": "", "runner": r}


func _stub(latency_ms: int = 0, tokens: Variant = null, error: String = "") -> StubSeat:
	var s := StubSeat.new()
	s.latency_ms = latency_ms
	if tokens != null:
		s.tokens = tokens
	s.error = error
	return s


func _rows(path: String) -> Array:
	var out: Array = []
	if path == "" or not FileAccess.file_exists(path):
		return out
	for line in FileAccess.get_file_as_string(path).strip_edges().split("\n"):
		if line.strip_edges() != "":
			var v: Variant = U.normalize(JSON.parse_string(line))
			if v is Dictionary:
				out.append(v)
	return out


func _total_matches(d: Dictionary) -> bool:
	var tc: Variant = d.get("thinking_cost", null)
	return tc is Dictionary and int(tc.get("total_ticks", -1)) == int(d.get("cost_ticks", -2))


func _source_ok(d: Dictionary) -> bool:
	var tc: Variant = d.get("thinking_cost", null)
	return tc is Dictionary and str(tc.get("token_source", "")) in ["reported", "fallback", "scripted", "error", "timeout", "human", "online"]


func _cleanup(dir: String) -> void:
	for f in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(f))


func run(t) -> bool:
	# --- rule parsing / validation / math -----------------------------------------------------------------------------
	t.eq(U.thinking_cost_error({}), "", "absent thinking_cost is valid (default clock)")
	t.eq(U.thinking_cost_error({"thinking_cost": "clock"}), "", "clock is valid")
	t.eq(U.thinking_cost_error({"thinking_cost": "tokens"}), "", "tokens shorthand is valid")
	t.eq(U.thinking_cost_error({"thinking_cost": _rule()}), "", "full tokens rule is valid")
	t.check(U.thinking_cost_error({"thinking_cost": "seconds"}).contains("bad thinking_cost"), "unknown mode string refused")
	t.check(U.thinking_cost_error({"thinking_cost": {"mode": "seconds"}}).contains("bad thinking_cost mode"), "unknown dict mode refused")
	t.check(U.thinking_cost_error({"thinking_cost": {"tokens_per_second": 50}}).contains("bad thinking_cost mode"),
		"dict without mode refused (explicit opt-in)")
	for bad in [{"tokens_per_second": 0}, {"tokens_per_second": -5}, {"tokens_per_second": 50.5},
			{"ticks_per_decision": -1}, {"fallback_tokens": -2}, {"failed_ticks": -1}, {"failed_ticks": 2.5}]:
		var rule := _rule()
		rule.merge(bad, true)
		t.check(U.thinking_cost_error({"thinking_cost": rule}) != "", "bad knob refused: " + str(bad))
	t.eq(U.thinking_cost_of({}), {"mode": "clock"}, "missing resolves to clock")
	t.eq(U.thinking_cost_of({"thinking_cost": {"mode": "clock"}}), {"mode": "clock"}, "explicit clock resolves to clock")
	t.eq(U.thinking_cost_of({"thinking_cost": "tokens"}), _rule(), "tokens shorthand uses documented defaults")
	t.eq(U.thinking_cost_of({"thinking_cost": {"mode": "tokens", "tokens_per_second": 100, "ticks_per_decision": 0}}),
		_rule(100, 0), "partial tokens rule fills the other defaults")
	t.eq(U.thinking_token_ticks(60, 50), 24, "60 tokens at 50 tok/s = 1.2 s = 24 ticks")
	t.eq(U.thinking_token_ticks(1, 50), 1, "token ticks round up")
	t.eq(U.thinking_token_ticks(0, 50), 0, "zero tokens cost no token ticks")
	t.eq(U.completion_tokens_of({"prompt": 900, "completion": 60, "reasoning": 10}), 60, "completion tokens charged")
	t.eq(U.completion_tokens_of({"prompt": 900}), 0, "prompt tokens alone are not charged")
	t.eq(U.completion_tokens_of(null), 0, "missing tokens -> 0 (fallback path)")
	var bad_r = Runner.new()
	t.check(bad_r.setup(_cfg({"thinking_cost": "seconds"})).contains("bad thinking_cost"), "runner setup refuses a bad rule")

	# --- CLI overrides -------------------------------------------------------------------------------------------------
	var c := Cli.apply_overrides(Cli.default_config(), {"thinking-cost": "tokens"})
	t.eq(c.get("thinking_cost"), "tokens", "--thinking-cost=tokens opts in")
	c = Cli.apply_overrides(Cli.default_config(), {"thinking-cost": "tokens", "tokens-per-second": "40"})
	t.eq(c.get("thinking_cost"), {"mode": "tokens", "tokens_per_second": 40}, "--tokens-per-second configures the rule")
	c = Cli.apply_overrides(Cli.default_config(), {"tokens-per-second": "40"})
	t.eq(c.get("thinking_cost"), {"mode": "tokens", "tokens_per_second": 40}, "a token knob opts in")
	c = Cli.apply_overrides(Cli.default_config(), {"thinking-cost": "clock"})
	t.check(not c.has("thinking_cost"), "--thinking-cost=clock leaves the config without the key")

	# --- default wall-clock rule unchanged ----------------------------------------------------------------------------
	var tmp := OS.get_temp_dir().path_join("nb_think_cost_%d/" % OS.get_process_id())
	var trace_clock := tmp + "clock.jsonl"
	var replay_clock := tmp + "clock.replay.json"
	var clock_cfg := _cfg({"trace_path": trace_clock, "replay_path": replay_clock, "max_ticks": 80})
	var p0 := _stub(3500)
	var p1 := _stub(3500)
	var mk := _setup(clock_cfg, [p0, p1])
	t.eq(mk["error"], "", "clock-mode runner setup")
	var rc = mk["runner"]
	await rc.tick_once()
	t.eq(rc.agents[1]["last_rec"].get("cost_ticks", -1), 70, "clock mode charges ceil(3500/50) = 70 ticks")
	t.eq(rc.agents[1]["last_rec"].get("apply_tick", -1), 70, "clock mode applies at T + latency ticks")
	t.check(not rc.agents[1]["last_rec"].has("thinking_cost"), "clock decision records no thinking_cost field")
	var clock_summary: Dictionary = await rc.run_headless()
	t.check(not clock_summary.has("thinking_cost"), "clock summary records no thinking_cost rule")
	t.check(not clock_summary.players[1].has("thinking_tokens"), "clock player summary keeps its shape")
	var clock_rows := _rows(trace_clock)
	t.check(clock_rows.size() >= 3 and clock_rows[0].get("type") == "match_start", "clock trace has start/decisions/end")
	t.check(not clock_rows[0].has("thinking_cost"), "clock match_start has no thinking_cost rule")
	t.check(not clock_rows.any(func(r): return r.get("type") == "decision" and r.has("thinking_cost")),
		"clock decisions have no thinking_cost field")
	t.check(not clock_rows[-1].has("thinking_cost"), "clock match_end has no thinking_cost rule")
	var clock_rep: Variant = JSON.parse_string(FileAccess.get_file_as_string(replay_clock))
	t.check(not clock_rep.has("thinking_cost"), "clock replay has no resolved thinking_cost metadata")
	var clock_v: Dictionary = ReplayIO.verify(replay_clock)
	t.check(clock_v.get("ok", false) and clock_v.get("got", "") == clock_summary.final_hash_hex,
		"clock-mode replay verifies to the same hash")

	# --- token mode independent of elapsed wall clock -----------------------------------------------------------------
	var token_rule := _rule()
	var run_a_cfg := _cfg({"thinking_cost": token_rule.duplicate(), "max_ticks": 120})
	var run_b_cfg := _cfg({"thinking_cost": token_rule.duplicate(), "max_ticks": 120})
	var a_p1 := _stub(3500)
	var b_p1 := _stub(18000)
	var a_mk := _setup(run_a_cfg, [_stub(3500), a_p1])
	var b_mk := _setup(run_b_cfg, [_stub(3500), b_p1])
	t.eq(a_mk["error"] + b_mk["error"], "", "token-mode runner setup")
	var ra = a_mk["runner"]
	var rb = b_mk["runner"]
	t.eq(ra.thinking_cost, token_rule, "runner resolves the token rule")
	var sa: Dictionary = await ra.run_headless()
	var sb: Dictionary = await rb.run_headless()
	t.eq(sa.final_hash_hex, sb.final_hash_hex, "identical tokens -> identical match hash at 3.5 s and 18 s latency")
	t.eq(a_p1.seen_last, b_p1.seen_last, "identical tokens -> identical last_decision observations at 3.5 s and 18 s")
	t.eq(a_p1.seen_last[1].get("cost_ms", -1), 26 * U.TICK_MS, "last_decision cost_ms is charged game-time equivalent")
	for pair in [[ra, 3500, "3.5 s"], [rb, 18000, "18 s"]]:
		var r = pair[0]
		var rec: Dictionary = r.agents[1]["last_rec"]
		t.eq(rec.get("latency_ms", -1), int(pair[1]), "actual latency is still recorded (%s)" % pair[2])
		t.eq(rec.get("cost_ticks", -1), 26, "60 tokens at 50 tok/s + 2 = 26 ticks (%s)" % pair[2])
		t.eq(rec.get("apply_tick", -1), int(rec.get("tick", -1)) + 26, "token debit sets apply tick (%s)" % pair[2])
		t.eq(rec.get("thinking_cost", {}), {"mode": "tokens", "charged_tokens": 60, "token_source": "reported",
			"token_ticks": 24, "fixed_ticks": 2, "total_ticks": 26}, "exact token/tick debit recorded (%s)" % pair[2])
	t.eq(sa.players[1].get("avg_cost_ticks", -1.0), sb.players[1].get("avg_cost_ticks", -2.0), "summary cost equal across speeds")
	t.eq(sa.players[1].get("thinking_tokens", -1), sb.players[1].get("thinking_tokens", -2), "summary charged tokens equal")
	t.eq(sa.get("thinking_cost", {}), token_rule, "summary carries the resolved rule")

	# --- missing tokens fallback, prompt tokens ignored, custom rate ----------------------------------------------------
	var fallback_rule := _rule(100, 1, 100, 7)
	var fb_mk := _setup(_cfg({"thinking_cost": fallback_rule.duplicate(), "max_ticks": 40}),
		[_stub(1000, {"prompt": 900}), _stub(1000, {"prompt": 900})])
	var rf = fb_mk["runner"]
	await rf.tick_once()
	var fbrec: Dictionary = rf.agents[1]["last_rec"]
	t.eq(fbrec.get("cost_ticks", -1), 21, "missing completion uses fallback_tokens: 1 + ceil(100/5) = 21")
	t.eq(fbrec.get("thinking_cost", {}).get("token_source", ""), "fallback", "fallback source recorded")
	t.eq(fbrec.get("thinking_cost", {}).get("charged_tokens", -1), 100, "fallback charged tokens recorded")
	var prompt_rule := _rule(100, 1, 100, 7)
	var pr_mk := _setup(_cfg({"thinking_cost": prompt_rule.duplicate(), "max_ticks": 40}),
		[_stub(1000, {"prompt": 5000, "completion": 50, "reasoning": 20}),
		 _stub(1000, {"prompt": 5000, "completion": 50, "reasoning": 20})])
	var rp = pr_mk["runner"]
	await rp.tick_once()
	t.eq(rp.agents[1]["last_rec"].get("cost_ticks", -1), 11, "only completion tokens count: 1 + ceil(50/5) = 11")

	# --- failed call and timeout have their own charge ----------------------------------------------------------------
	var err_rule := _rule(50, 2, 128, 9)
	var err_mk := _setup(_cfg({"thinking_cost": err_rule.duplicate(), "max_ticks": 40}),
		[_stub(500, {"prompt": 900, "completion": 60}, "http_500"),
		 _stub(500, {"prompt": 900, "completion": 60}, "http_500")])
	var re = err_mk["runner"]
	await re.tick_once()
	var erec: Dictionary = re.agents[1]["last_rec"]
	t.eq(erec.get("cost_ticks", -1), 9, "an error call is charged failed_ticks, not token cost")
	t.eq(erec.get("thinking_cost", {}).get("token_source", ""), "error", "error source recorded")
	t.eq(erec.get("thinking_cost", {}).get("total_ticks", -1), 9, "error charge recorded")
	var timeout_cfg := _cfg({"thinking_cost": err_rule.duplicate(), "max_ticks": 40, "players": [
		{"faction": "hackers", "controller": {"type": "scripted", "level": "normal"}},
		{"faction": "suits", "controller": {"type": "dev_llm", "latency_ms": 300, "max_think_ms": 50}}]})
	var to_mk := _setup(timeout_cfg)
	t.eq(to_mk["error"], "", "timeout runner setup")
	var rt = to_mk["runner"]
	await rt.tick_once()
	var trec: Dictionary = rt.agents[1]["last_rec"]
	t.eq(trec.get("timed_out", false), true, "max_think_ms still guards the call in token mode")
	t.eq(trec.get("cost_ticks", -1), 9, "a timeout is charged failed_ticks")
	t.eq(trec.get("thinking_cost", {}).get("token_source", ""), "timeout", "timeout source recorded")
	t.eq(rt.agents[0]["last_rec"].get("cost_ticks", -1), 0, "scripted bots stay free in token mode")
	t.eq(rt.agents[0]["last_rec"].get("thinking_cost", {}).get("token_source", ""), "scripted", "scripted source recorded")

	# --- trace, replay and summary metadata recording ------------------------------------------------------------------
	var trace_tok := tmp + "tokens.jsonl"
	var replay_tok := tmp + "tokens.replay.json"
	var meta_rule := _rule(40, 3, 90, 15)
	var meta_mk := _setup(_cfg({"thinking_cost": meta_rule.duplicate(), "trace_path": trace_tok,
		"replay_path": replay_tok, "max_ticks": 60}), [_stub(18000), _stub(18000)])
	t.eq(meta_mk["error"], "", "metadata runner setup")
	var rm = meta_mk["runner"]
	for i in 2:
		await rm.tick_once()
	var meta_summary: Dictionary = rm.finish()
	var meta_rows := _rows(trace_tok)
	var start: Dictionary = meta_rows[0]
	var decs: Array = meta_rows.filter(func(r): return r.get("type") == "decision")
	var end: Dictionary = meta_rows[-1]
	t.eq(start.get("thinking_cost", {}), meta_rule, "match_start records the resolved thinking-cost rule")
	t.eq(end.get("thinking_cost", {}), meta_rule, "match_end records the resolved thinking-cost rule")
	t.check(not decs.is_empty(), "token trace has decision records")
	t.check(decs.all(func(d): return _total_matches(d)),
		"every decision's thinking_cost.total_ticks equals cost_ticks")
	t.check(decs.all(func(d): return _source_ok(d)),
		"every decision names where its token charge came from")
	var rep: Variant = U.normalize(JSON.parse_string(FileAccess.get_file_as_string(replay_tok)))
	t.eq(rep.get("thinking_cost", {}), meta_rule, "replay records the resolved thinking-cost rule")
	t.eq(rep.get("config", {}).get("thinking_cost", {}), meta_rule, "replay config keeps the opt-in rule")
	t.eq(meta_summary.get("thinking_cost", {}), meta_rule, "summary records the resolved thinking-cost rule")
	t.eq(meta_summary.players[1].get("thinking_tokens", -1), rm.agents[1]["sum_charged_tokens"], "summary totals charged tokens")
	var meta_v: Dictionary = ReplayIO.verify(replay_tok)
	t.check(meta_v.get("ok", false) and meta_v.get("got", "") == meta_summary.final_hash_hex,
		"token-mode replay verifies")
	_cleanup(tmp)
	return true
