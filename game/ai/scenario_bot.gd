extends "res://ai/controller.gd"
## Controller for microscenarios (docs/scenarios.md, #58). Config {"type": "scenario", "policy": ...}:
##   "script" (seat 1's default): plays the scenario's opponent timeline, config "script":
##            [{"tick": 40, "tool": "attack_move", "units": "all" | "army" | ["tag", ...], "x": 10, "y": 6}, ...]
##            Units and "target" name scenario tags (resolved through observe().scenario.tags); dead ones are
##            skipped. Every other key is passed through as a §5 command argument.
##   "naive": a baseline with no tactics: army attack-moves at the goal (the targets, the hold zone, the zone it
##            must defend, else the enemy start); idle workers mine. It never focuses fire or pulls units back.
##   "idle":  issues no commands (units still auto-acquire): the floor any bot should beat.
## It only reads the observation, so it plays the same way in a live match and in a replay.

const POLICIES := ["script", "naive", "idle"]
const NAIVE_EVERY := 20

var policy := "script"
var _script: Array = []
var _next := 0


func _init(p_player: int = 0, p_config: Dictionary = {}, p_faction: String = "") -> void:
	super(p_player, p_config, p_faction)
	policy = String(p_config.get("policy", "script"))
	if not policy in POLICIES:
		push_warning("scenario controller: unknown policy '%s', using idle" % policy)
		policy = "idle"
	var sc: Variant = p_config.get("script", [])
	if sc is Array:
		for c in sc:
			if c is Dictionary and c.has("tool"):
				_script.append(c.duplicate(true))
	_script.sort_custom(func(a, b): return int(a.get("tick", 0)) < int(b.get("tick", 0)))


func describe() -> String:
	return "scenario:" + policy


func prompt_meta() -> Dictionary:
	return {"backend": "scenario", "model": "scenario:" + policy}


func decide(obs: Dictionary, ctx: Dictionary) -> Dictionary:
	var tick := int(obs.get("tick", ctx.get("tick", 0)))
	match policy:
		"script":
			return _decide_script(obs, tick)
		"naive":
			return _decide_naive(obs)
	return make_decision([{"tool": "wait", "ticks": 200}], "", 0)


# ---------------------------------------------------------------- script

func _decide_script(obs: Dictionary, tick: int) -> Dictionary:
	var cmds: Array = []
	var said: PackedStringArray = []
	while _next < _script.size() and int(_script[_next].get("tick", 0)) <= tick:
		var c := resolve(_script[_next], obs)
		_next += 1
		if not c.is_empty():
			cmds.append(c)
			said.append(String(c.tool))
	var wait := 200
	if _next < _script.size():
		wait = clampi(int(_script[_next].get("tick", 0)) - tick, 1, 200)
	cmds.append({"tool": "wait", "ticks": wait})
	return make_decision(cmds, ("script: " + ", ".join(said)) if not said.is_empty() else "", 0)


## A script entry -> a §5 command for this observation ({} when nothing it names is alive).
static func resolve(entry: Dictionary, obs: Dictionary) -> Dictionary:
	var tags: Dictionary = obs.get("scenario", {}).get("tags", {})
	var c := {}
	for k in entry:
		if k != "tick":
			c[k] = entry[k]
	if entry.has("units"):
		var ids := _unit_ids(entry["units"], obs, tags)
		if ids.is_empty():
			return {}
		c["units"] = ids
	if entry.has("target") and entry["target"] is String:
		if not tags.has(entry["target"]):
			return {}
		c["target"] = int(tags[entry["target"]])
	return c


static func _unit_ids(v: Variant, obs: Dictionary, tags: Dictionary) -> Array:
	var out: Array = []
	if v is String and (v == "all" or v == "army"):
		for u in _own_units(obs):
			if v == "all" or String(u.get("type", "")) != "worker":
				out.append(int(u.id))
	elif v is Array:
		for t in v:
			if t is String and tags.has(t):
				out.append(int(tags[t]))
			elif t is int or t is float:
				out.append(int(t))
	return out


static func _own_units(obs: Dictionary) -> Array:
	var out: Array = []
	for u in obs.get("own", {}).get("units", []):
		if u is Dictionary and u.has("id"):
			out.append(u)
	return out


# ---------------------------------------------------------------- naive baseline

func _decide_naive(obs: Dictionary) -> Dictionary:
	var sc: Dictionary = obs.get("scenario", {})
	var army: Array = []
	var idle_army: Array = []
	var idle_workers: Array = []
	for u in _own_units(obs):
		if String(u.get("type", "")) == "worker":
			if String(u.get("orders", "")) == "idle":
				idle_workers.append(int(u.id))
		else:
			army.append(int(u.id))
			if String(u.get("orders", "")) == "idle" and String(u.get("state", "")) == "idle":
				idle_army.append(int(u.id))
	var cmds: Array = []
	var why := ""
	var goal := _naive_goal(obs, sc)
	if not idle_army.is_empty() and goal.x >= 0.0:
		cmds.append({"tool": "attack_move", "units": idle_army, "x": snappedf(goal.x, 0.1), "y": snappedf(goal.y, 0.1)})
		why = "attack-move %d unit(s) to (%.1f,%.1f)" % [idle_army.size(), goal.x, goal.y]
	if not idle_workers.is_empty():
		var node := _nearest_node(obs, idle_workers)
		if node >= 0:
			cmds.append({"tool": "gather", "units": idle_workers, "node": node})
			why += ("; " if why != "" else "") + "mine with %d worker(s)" % idle_workers.size()
	cmds.append({"tool": "wait", "ticks": NAIVE_EVERY})
	return make_decision(cmds, why, 0)


## Where the naive army goes: visible destroy targets, else the hold zone, else the zone to defend, else a
## visible enemy, else the enemy start.
static func _naive_goal(obs: Dictionary, sc: Dictionary) -> Vector2:
	var gt := String(sc.get("goal_type", ""))
	var zones: Dictionary = sc.get("zones", {})
	if gt == "destroy":
		var tg: Array = sc.get("targets", [])
		var sx := 0.0
		var sy := 0.0
		var n := 0
		for e in obs.get("visible_enemies", []):
			if tg.has(int(e.get("id", -1))):
				sx += float(e.x)
				sy += float(e.y)
				n += 1
		if n > 0:
			return Vector2(sx / n, sy / n)
	if gt == "hold" and zones.has(String(sc.get("hold", ""))):
		var z: Dictionary = zones[String(sc["hold"])]
		return Vector2(float(z.x), float(z.y))
	for zn in sc.get("defend", []):
		if zones.has(zn):
			return Vector2(float(zones[zn].x), float(zones[zn].y))
	var es: Array = obs.get("visible_enemies", [])
	if not es.is_empty():
		return Vector2(float(es[0].x), float(es[0].y))
	var st: Variant = obs.get("map", {}).get("enemy_start", null)
	if st is Array and st.size() == 2:
		return Vector2(float(st[0]) + 0.5, float(st[1]) + 0.5)
	return Vector2(-1, -1)


static func _nearest_node(obs: Dictionary, workers: Array) -> int:
	var c := Vector2.ZERO
	var n := 0
	for u in _own_units(obs):
		if workers.has(int(u.id)):
			c += Vector2(float(u.x), float(u.y))
			n += 1
	if n == 0:
		return -1
	c /= n
	var best := -1
	var bd := INF
	for r in obs.get("visible_resources", []):
		if int(r.get("amount", 0)) <= 0:
			continue
		var d := c.distance_squared_to(Vector2(float(r.x), float(r.y)))
		if d < bd:
			bd = d
			best = int(r.id)
	return best
