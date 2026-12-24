extends Node
## The Circuit's commands inside the game itself, so that an installed copy can play without Python or a checkout:
##
##   "Neon Brass" --headless -- circuit run|window|verify|replay <match.json> <folder> [--close-after=S] [--silent]
##
## It does what harness/circuit.py does for a checkout and leaves the same files (docs/circuit.md). A change to one
## belongs in the other; harness/tests/test_installed.py plays the same match files through both and compares.
## The match itself is played by a second copy of this program, started with the config that is made here.

const U := preload("res://runner/rutil.gd")
const Profiles := preload("res://ai/bot_profiles.gd")
const EventsScript := preload("res://runner/circuit_events.gd")
const ReplayIOScript := preload("res://runner/replay_io.gd")
const HOSTED := {"anthropic": "anthropic", "openai": "openai", "google": "gemini", "openrouter": "openrouter"}
const LEFT := ["events.jsonl", "result.json", "replay.json", "replay.thinking.jsonl", "trace.jsonl"]
const WATCH_AFTER_S := 20.0

var game: Dictionary
var args: PackedStringArray
var problem := ""        # why it cannot go on; everything after the first one is left alone
var because := "other"   # which of the agreement's reasons for a stopped match that is


static func wanted(all: PackedStringArray) -> bool:
	return all.size() > 0 and all[0] == "circuit"


func _ready() -> void:
	get_tree().quit(_main())


func _main() -> int:
	var o := {"close-after": "", "silent": false}
	var words: Array[String] = []
	for a in args.slice(1):
		if a == "--silent":
			o.silent = true
		elif a.begins_with("--close-after="):
			o["close-after"] = a.get_slice("=", 1)
		else:
			words.append(a)
	game = _description()
	if not need(not game.is_empty(), "circuit.json is not beside the game"):
		return _end()
	if not need(words.size() == 3 and words[0] in ["run", "window", "verify", "replay"], "say run, window, verify or replay, the match file and the match's folder"):
		return _end()
	var out := U.resolve_path(words[2])
	if words[0] == "replay":
		return _start(["--replay=" + out.path_join("replay.json")], false, false)[0]
	var m := load_match(U.resolve_path(words[1]))
	if problem != "":
		return _end()
	if words[0] == "verify":
		var got := verify(m, out)
		if problem != "":
			return _end()
		print("the same match again: %d s, final state %s" % [int(got.ticks) * U.TICK_MS / 1000, got.got])
		return 0
	var result := play(m, out, words[0] == "window", str(o["close-after"]), o.silent)
	if problem != "":
		result = {"circuit": 1, "match": m.id, "game": game.game, "game_version": game.version, "state": "stopped", "seed": m.seed, "why": problem, "because": because}
	DirAccess.make_dir_recursive_absolute(out)
	U.write_json(out.path_join("result.json"), result, " ")
	if problem != "":
		return _end()
	print(result.headline)
	return 0


func _end() -> int:
	printerr("error: " + problem)
	return 1


func need(ok: bool, why: String, reason := "other") -> bool:
	if not ok and problem == "":
		problem = why
		because = reason
	return ok


## circuit.json: inside the app on a Mac, beside the program elsewhere, and in the repository for a checkout.
func _description() -> Dictionary:
	var here := OS.get_executable_path().get_base_dir()
	var places := [here.path_join("../Resources/circuit.json").simplify_path(), here.path_join("circuit.json")]
	if not OS.has_feature("template"):
		places = [ProjectSettings.globalize_path("res://").path_join("../circuit.json").simplify_path()]
	for p in places:
		if FileAccess.file_exists(p):
			var v: Variant = U.read_json(p)
			return v if v is Dictionary else {}
	return {}


# ---------------------------------------------------------------- the match file

## 63 bits for one kind of luck, from the whole seed.
static func dice(match_seed: String, luck: String) -> int:
	var h := (match_seed + ":" + luck).sha256_buffer()
	var n := 0
	for i in 8:
		n = (n << 8) | h[i]
	return (n >> 1) & 0x7fffffffffffffff


## The match file with its seed drawn, its rules filled in and its roles dealt.
func load_match(path: String) -> Dictionary:
	var v: Variant = U.read_json(path)
	if not need(v is Dictionary, "cannot read the match file " + path):
		return {}
	var m: Dictionary = v
	need(m.get("circuit") == 1, "the match file must say \"circuit\": 1")
	need(m.get("game") == game.game, "this match is for %s, not %s" % [m.get("game"), game.game])
	need(str(m.get("id", "")) != "", "the match needs an id")
	if m.get("seed") == null:
		m.seed = Crypto.new().generate_random_bytes(16).hex_encode()
	var hex := RegEx.create_from_string("^[0-9a-f]{32}$")
	need(m.seed is String and hex.search(m.seed) != null, "seed must be a text of 32 hexadecimal digits")
	var rules := {}
	for k in game.rules:
		rules[k] = game.rules[k].default
	for k in (m.get("rules") if m.get("rules") is Dictionary else {}):
		if not need(game.rules.has(k), "unknown rules: %s (known: %s)" % [k, ", ".join(PackedStringArray(game.rules.keys()))]):
			return m
		var value: Variant = m.rules[k]
		var allowed: Array = game.rules[k].get("values", [])
		need(value in allowed if not allowed.is_empty() else (value is int and value > 0), "rule %s cannot be %s" % [k, value])
		rules[k] = value
	m.rules = rules
	var seats: Array = m.get("seats") if m.get("seats") is Array else []
	need(seats.size() >= int(game.seats.min) and seats.size() <= int(game.seats.max), "Neon Brass takes %d to %d seats, numbered from 0" % [game.seats.min, game.seats.max])
	need(seats.size() == 2 or rules.ruleset == "v2", "Rush (v1) takes two seats")
	var roles: Array = game.roles.map(func(r): return r.id)
	for i in seats.size():
		var s: Dictionary = seats[i]
		if not need(s.get("seat") == i, "Neon Brass takes %d to %d seats, numbered from 0" % [game.seats.min, game.seats.max]):
			return m
		if not need(s.get("contestant") is Dictionary and s.contestant.get("player") is Dictionary, "seat %d needs a contestant" % i):
			return m
		for k in ["id", "version", "name", "player"]:   # before the match is played, not when its result is written
			need(true if s.contestant.get(k) else false, "seat %d: the contestant needs %s" % [i, k])
		var role := str(s.get("role", ""))
		need(role == "" or role in roles, "seat %d: there is no role %s (roles: %s)" % [i, role, ", ".join(PackedStringArray(roles))])
	if problem != "":
		return m
	# A role named stays; the seed deals the others, each faction as seldom as it can be.
	var first := dice(m.seed, "roles")
	for s in seats:
		if str(s.get("role", "")) == "":
			var taken: Array = seats.filter(func(t): return str(t.get("role", "")) != "").map(func(t): return t.role)
			var best := ""
			var rank := []
			for i in roles.size():
				var mine := [taken.count(roles[i]), posmod(i - first, roles.size())]
				if best == "" or mine < rank:
					best = roles[i]
					rank = mine
			s.role = best
	_set_teams(seats, rules)
	m.seats = seats
	return m


## Who plays with whom: the seats' own "team", else the rule "teams". Contradictions are refused.
func _set_teams(seats: Array, rules: Dictionary) -> void:
	var named: Array = seats.map(func(s): return s.get("team"))
	var sizes := {}
	for t in named:
		need(t == null or (t is String and t.length() > 0 and t.length() <= 24), "a seat's team is a short text")
		if t != null:
			sizes[t] = int(sizes.get(t, 0)) + 1
	if rules.teams == "2v2":
		need(seats.size() == 4, "two against two needs four seats")
		if sizes.is_empty():
			for i in seats.size():
				seats[i].team = "a" if i < 2 else "b"
		else:
			need(null not in named and sizes.values() == [2, 2], "the rule says two against two, and the seats' teams say something else")
	var sides := {}
	for i in seats.size():
		sides[seats[i].get("team", i) if seats[i].get("team") != null else i] = true
	need(sides.size() > 1, "everybody is on the same team, so there is nobody to play against")
	need(rules.ruleset == "v2" or not sizes.values().any(func(n): return n > 1), "Rush (v1) has no allies")


# ---------------------------------------------------------------- the seats

## A model contestant as a bot profile file: its model, where it is served, its settings and its prompt.
func profile_text(name_: String, c: Dictionary, server: Dictionary, turn_seconds: Variant) -> String:
	var service := str(c.player.get("service", ""))
	var model := str(c.player.get("model", ""))
	need(service in game.services, "%s: Neon Brass cannot reach %s (services: %s)" % [c.name, service, ", ".join(PackedStringArray(game.services))])
	need(model != "", "%s: the player needs a model" % c.name)
	var url := str(server.get("base_url", ""))
	var key := str(server.get("key_env", ""))
	var head := {"name": name_}
	if HOSTED.has(service):
		head.model = "remote:%s:%s" % [HOSTED[service], model]
	elif service == "ollama":
		head.model = "ollama:" + model
	elif service == "llama_server" and url == "":
		head.model = "local:" + model if model.ends_with(".gguf") else model
		if not model.ends_with(".gguf"):
			head.backend = "llama_server"
	elif key != "":
		need(url != "", "%s: %s with a key needs its base_url" % [c.name, service])
		head.model = "remote:%s:%s" % [service, model]
	else:
		head.model = "openai_compat:" + model
	if url != "":
		head.base_url = url
	if key != "" and str(head.model).begins_with("remote:"):
		head.api_key_env = key
	if c.get("settings") is Dictionary and c.settings.get("temperature") != null:
		head.temperature = c.settings.temperature
	if turn_seconds:
		head.max_think_ms = clampi(roundi(float(turn_seconds) * 1000.0), 1000, 120000)
	var text := "---\n"
	for k in head:
		var one := str(head[k])
		need(not (one.contains("\n") or one.contains("\r") or one.contains("\"")), "%s: %s must be one plain line" % [c.name, k])
		text += "%s: \"%s\"\n" % [k, one]
	var says := PackedStringArray()
	var here: Variant = c.get("games", {}).get(game.game) if c.get("games") is Dictionary else null
	for t in [c.get("prompt"), here.get("strategy") if here is Dictionary else null]:
		if t:
			says.append(str(t))
	return text + "---\n" + "\n".join(says) + "\n"


func make_seat(seat: Dictionary, out: String, turn_seconds: Variant) -> Dictionary:
	var c: Dictionary = seat.contestant
	var coached: bool = seat.get("coach") == "person"
	match str(c.player.get("kind", "")):
		"person":
			return {"type": "human"}
		"script":
			var level := str(c.player.get("script", ""))
			need(level in game.scripts, "%s: there is no script %s (scripts: %s)" % [c.name, level, ", ".join(PackedStringArray(game.scripts))])
			need(not coached, "%s is a scripted player and takes no coach" % c.name)
			return {"type": "scripted", "level": level}
		"model":
			pass
		var kind:
			need(false, "%s: Neon Brass does not seat a player of kind %s" % [c.name, kind])
			return {}
	var coaching := " ".join(str(seat.get("coaching", "") if seat.get("coaching") else "").replace("\n", " ").replace("\t", " ").replace("\r", " ").split(" ", false))
	need(coaching.length() <= int(game.coaching_limit), "%s: the coaching is %d characters; the limit is %d" % [c.name, coaching.length(), game.coaching_limit])
	var file := out.path_join("profiles/seat-%d.md" % seat.seat)
	var text := profile_text("seat-%d" % seat.seat, c, seat.get("server") if seat.get("server") is Dictionary else {}, turn_seconds)
	if problem != "":
		return {}
	DirAccess.make_dir_recursive_absolute(file.get_base_dir())
	var f := FileAccess.open(file, FileAccess.WRITE)
	if not need(f != null, "cannot write " + file, "computer"):
		return {}
	f.store_string(text)
	f.close()
	var r: Dictionary = Profiles.load_file(file)
	if not need(r.ok, "%s: %s" % [c.name, r.get("error", "")]):
		return {}
	var controller: Dictionary = r.profile.controller.duplicate(true)
	# The harness starts llama.cpp for such a seat. An installed copy leaves servers to their owner.
	need(controller.get("backend") != "llama_server" or str(r.profile.get("gguf", "")) == "" or r.profile.get("custom_url", false),
		"%s plays on llama.cpp, and the installed game starts no server of its own: start one and give its base_url, or play on Ollama" % c.name, "computer")
	if coaching != "" or coached:
		controller.mode = "coached"
		controller.orders = [{"tick": 0, "text": coaching}] if coaching != "" else []
	return controller


## The game's own match config (docs/spec.md §6).
func game_config(m: Dictionary, controllers: Array, out: String, window: bool) -> Dictionary:
	var r: Dictionary = m.rules
	var coach_seat := -1
	var players := []
	for i in m.seats.size():
		var s: Dictionary = m.seats[i]
		if coach_seat < 0 and s.get("coach") == "person":
			coach_seat = i
		var p := {"faction": s.role, "controller": controllers[i]}
		if s.get("team"):
			p.team = s.team
		players.append(p)
	# The battle's seed is text because a JSON number read by the game keeps only 53 bits; the sim reads it whole.
	var cfg := {"match_id": str(m.id), "seed": str(dice(m.seed, "battle")), "map": r.map, "max_ticks": r.max_ticks, "players": players,
		"time_mode": "realtime" if window else "fast", "speed": 1.0, "headless": not window,
		"trace_path": out.path_join("trace.jsonl"), "replay_path": out.path_join("replay.json"),
		"circuit": {"events": out.path_join("events.jsonl"), "names": m.seats.map(func(s): return s.contestant.name),
			"hold": coach_seat >= 0 or controllers.any(func(c): return c.get("type") == "human"), "coach_seat": coach_seat}}
	if r.ruleset != "v1":
		cfg.ruleset = r.ruleset
	elif r.map == "pool":
		cfg.map = "res://data/maps/district_one.json"
	if r.friction != "off":
		cfg.friction = r.friction
	return cfg


# ---------------------------------------------------------------- playing

## Starts this program once more and waits for it. Returns [exit code, what it printed].
func _start(user_args: Array, headless: bool, silent: bool) -> Array:
	var all := PackedStringArray()
	if not OS.has_feature("template"):
		all.append_array(["--path", ProjectSettings.globalize_path("res://")])
	if headless:
		all.append("--headless")
	if silent:
		all.append_array(["--audio-driver", "Dummy"])
	all.append("--")
	all.append_array(PackedStringArray(user_args))
	var said := []
	var code := OS.execute(OS.get_executable_path(), all, said, true)
	return [code, str(said[0]) if said.size() else ""]


func play(m: Dictionary, out: String, window: bool, close_after: String, silent: bool) -> Dictionary:
	DirAccess.make_dir_recursive_absolute(out)
	for f in LEFT:   # an earlier match in this folder must never pass for this one
		if FileAccess.file_exists(out.path_join(f)):
			DirAccess.remove_absolute(out.path_join(f))
	var person: bool = m.seats.any(func(s): return s.contestant.player.get("kind") == "person")
	var coached: int = m.seats.filter(func(s): return s.get("coach") == "person").size()
	need(window or not (person or coached > 0), "a person plays or coaches in this match: use the window command")
	need(coached + int(person) <= 1, "one screen can show one side: coach one seat, and nobody plays another")
	var controllers := []
	for s in m.seats:
		if problem != "":
			return {}
		controllers.append(make_seat(s, out, m.get("turn_seconds")))
	if problem != "":
		return {}
	var cfg := out.path_join("game_config.json")
	need(U.write_json(cfg, game_config(m, controllers, out, window), " "), "cannot write " + cfg, "computer")
	var user_args := ["--match=" + cfg]
	if window and close_after == "" and not person:
		close_after = str(WATCH_AFTER_S)
	if window and close_after != "":
		user_args.append("--close-after=" + close_after)
	var said: Array = _start(user_args, not window, silent)
	var log_ := FileAccess.open(out.path_join("game.log"), FileAccess.WRITE)
	if log_ != null:
		log_.store_string(said[1])
		log_.close()
	var trace := out.path_join("trace.jsonl")
	if not (FileAccess.file_exists(trace) and FileAccess.file_exists(out.path_join("replay.json"))):
		need(false, _summary(said[1]).get("error", "the game stopped before the match was over; see " + out.path_join("game.log")), "computer")
		return {}
	return build_result(m, read_lines(trace))


static func read_lines(path: String) -> Array:
	var rows := []
	for line in FileAccess.get_file_as_string(path).split("\n", false):
		var v: Variant = JSON.parse_string(line)
		if v is Dictionary:
			rows.append(U.normalize(v))
	return rows


## The last line of a run that is a JSON object: the runner prints exactly one.
static func _summary(text: String) -> Dictionary:
	var lines := text.split("\n", false)
	lines.reverse()
	for l in lines:
		if l.strip_edges().begins_with("{"):
			var v: Variant = JSON.parse_string(l)
			if v is Dictionary:
				return v
	return {}


# ---------------------------------------------------------------- trace -> result

static func _raw_error(d: Dictionary) -> bool:
	return d.get("raw") is Dictionary and d.raw.get("error", null) != null and str(d.raw.error) != ""


## Every seat's place from a match's last trace line or its replay. A match of two says only who won.
static func places_of(end: Dictionary, n: int) -> Array:
	if end.get("places"):
		return end.places.map(func(p): return int(p))
	var out := []
	for p in n:
		out.append(1 if int(end.winner) in [p, n, -1] else 2)
	return out


static func score_of(p: int, places: Array, seats: Array) -> float:
	var team: Variant = seats[p].get("team")
	var sum := 0.0
	var rivals := 0
	for i in places.size():
		if i == p or (team and seats[i].get("team") == team):
			continue
		rivals += 1
		sum += 0.5 if places[i] == places[p] else float(places[i] > places[p])
	return snappedf(sum / rivals, 0.001)


static func listed(names: Array) -> String:
	return names[0] if names.size() == 1 else ", ".join(PackedStringArray(names.slice(0, -1))) + " and " + str(names[-1])


func build_result(m: Dictionary, rows: Array) -> Dictionary:
	var end: Dictionary = rows[-1] if rows.size() else {}
	if not need(end.get("type") == "match_end" and end.get("end_reason"), "the match was stopped before it was decided", "told_to"):
		return {}
	var n: int = m.seats.size()
	var winner := int(end.winner)
	var winners: Array = end.winners.map(func(w): return int(w)) if end.get("winners") is Array else ([winner] if winner < n else [])
	var places := places_of(end, n)
	var seats := []
	for p in n:
		var s: Dictionary = m.seats[p]
		var c: Dictionary = s.contestant
		var ds := rows.filter(func(r): return r.get("type") == "decision" and int(r.player) == p)
		var st: Dictionary = end.stats[str(p)]
		var given := 0; var refused := 0; var missed := 0; var excused := 0; var ms := 0.0
		var tokens := {"in": 0, "out": 0, "uncounted": 0}
		var told := false
		for d in ds:
			for i in mini(d.commands.size(), d.results.size()):
				if d.commands[i].get("tool") not in ["wait", "note"]:
					given += 1
					refused += int(not d.results[i].get("ok", false))
			missed += int(bool(d.get("timed_out", false)) or _raw_error(d) or d.commands.is_empty())
			excused += int(not d.get("timed_out", false) and _raw_error(d))
			ms += float(d.latency_ms)
			var t: Dictionary = d.tokens if d.get("tokens") is Dictionary else {}
			tokens["in"] += int(t.get("prompt") if t.get("prompt") else 0)
			tokens["out"] += int(t.get("completion") if t.get("completion") else 0)
			tokens["uncounted"] += int(not t.get("prompt"))
			told = told or (d.get("prompt_meta") is Dictionary and int(d.prompt_meta.get("order_tick", 0)) > 0)
		var measures := {}
		for k in game.measures:
			if st.has(k):
				measures[k] = st[k]
		measures.orders_given = given
		measures.orders_refused = refused
		var model: bool = c.player.kind == "model"
		var seat := {"seat": p, "contestant": "%s@%d" % [c.id, c.version], "role": s.role, "place": places[p], "score": score_of(p, places, m.seats),
			"turns": ds.size(), "missed": missed if model else 0, "measures": measures,
			"think_seconds": snappedf(ms / 1000.0, 0.1) if model else null, "tokens": tokens if model else null}
		if s.get("team"):
			seat.team = s.team
		if model:
			seat.excused = excused
			seat.coached = told
		seats.append(seat)
	var names: Array = m.seats.map(func(s): return s.contestant.name)
	var secs := int(end.ticks) * U.TICK_MS / 1000
	var many: bool = n > 2 or winners.size() > 1
	var how: String = {"hq": "destroyed the last enemy headquarters" if many else "destroyed the enemy headquarters",
		"elimination": "left the enemy nothing to fight with", "mast": "held the Neon Masts", "surrender": "saw the enemy give up",
		"tick_cap": "had the healthier headquarters when time ran out"}.get(end.end_reason, end.end_reason)
	var top := range(n).filter(func(p): return p in winners if winners.size() else places[p] == 1).map(func(p): return names[p])
	return {"circuit": 1, "match": m.id, "game": game.game, "game_version": game.version, "state": "finished", "seed": m.seed,
		"clock": "live" if rows[0].get("time_mode") == "realtime" else "charged",
		"headline": ("%s %s after %d:%02d." % [listed(top), how, secs / 60, secs % 60]) if winners.size() else ("%s drew after %d:%02d." % [listed(top), secs / 60, secs % 60]),
		"seats": seats, "map": rows[0].get("map_name", ""), "ended_by": end.end_reason, "hash": end.final_hash_hex}


# ---------------------------------------------------------------- verify

## Plays the replay again, asking no model: the same final state, the same places, the same happenings seen by the
## same seats. Every order in the replay must be one the events tell of.
func verify(m: Dictionary, out: String) -> Dictionary:
	var result: Variant = U.read_json(out.path_join("result.json"))
	var rep: Variant = U.read_json(out.path_join("replay.json"))
	if not need(result is Dictionary and rep is Dictionary, "result.json or replay.json is missing"):
		return {}
	var told := read_lines(out.path_join("events.jsonl"))
	var config: Dictionary = rep.get("config", {})
	var events := EventsScript.new()
	events.open({"names": config.get("circuit", {}).get("names", events.names)}, config)
	var again := []
	var got: Dictionary = ReplayIOScript.verify(out.path_join("replay.json"), func(sim):
		for e in events.world(sim):
			again.append(U.normalize(JSON.parse_string(JSON.stringify(e, "", false)))))
	if not need(not got.has("error"), str(got.get("error", ""))):
		return {}
	need(got.get("ok", false) and got.got == result.hash, "the final state differs: %s, and the result says %s" % [got.get("got"), result.hash])
	need(result.match == m.id and str(dice(result.seed, "battle")) == str(config.get("seed", "")), "the result belongs to another match")
	need(result.seats.map(func(s): return int(s.place)) == places_of(got, m.seats.size()), "the places differ")
	var facts := told.filter(func(e): return e.type == "fact" and e.get("do") not in ["over", "coach"])
	for e in facts:
		e.erase("n")
	need(facts == again, "what happened on the map differs from the events")
	var ordered := told.filter(func(e): return e.type == "action" and e.get("by") != "game").map(func(e): return [int(e.seat), e.data.command])
	var acted: Array = rep.actions.map(func(a): return [int(a.player), U.normalize(a.cmd)])
	need(ordered == acted, "the orders differ from the events")
	return got
