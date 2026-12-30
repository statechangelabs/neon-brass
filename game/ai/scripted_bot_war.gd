extends "res://ai/scripted_bot_v2.gd"
## The Warlord (docs/warlord.md): a bot that puts everything to work at once. It builds its heavy shops first, forms small
## mixed groups instead of one crowd, and has up to three of them fighting at different places, with airships on top. It
## shares its economy, its building and its senses with the Depth bot (scripted_bot_v2.gd) and replaces how that one leads
## its army, defends, flies and moves house. The Depth bot itself is not changed by it.

## On top of the Depth bot's "hard".
const WAR := {
	"every": 20, "reissue": 60,
	"workers": 30, "workers_per_node": 3, "depot_slack": 3, "expand_at": 1500, "max_bases": 3, "safe_expand": false, "expand_sat": 0.6,
	"barracks_at": 0, "max_barracks": 2, "factory_at": 0, "max_factory": 3, "lab_at": 500, "doctrine_at": 2600,
	"upgrades": ["weapons", "mobility", "armor"], "doctrine": "auto",
	"comp": {"infantry": 1.2, "antiarmor": 0.8, "tank": 3, "siege": 1.4, "drone": 0, "raider": 0.8}, "counter": 0.25,
	"turrets": 1, "turret_at": 1500, "bastions": 1, "bastion_at": 3000, "def_spread": true, "def_core": 1, "hold_home": false,
	"mast_squad": 0, "harass": 0, "home_guard": 2, "scout_at": -1, "attack_after": 1100, "first_wave": 8,
	"airships": 3, "airship_at": 1400, "valve": 78,
}
const KIN := {
	"hackers": {"doctrine": "overclock", "scout_at": -1},
	"suits": {"doctrine": "drone_wing", "max_barracks": 2, "comp": {"infantry": 1.0, "antiarmor": 0.8, "tank": 3, "siege": 1.2, "drone": 1.0, "raider": 0.6}},
	"breakers": {"doctrine": "patchwork"},
	"lamplighters": {"doctrine": "limelight"},
	"caravan": {"doctrine": "long_strides", "comp": {"infantry": 1.0, "antiarmor": 1.0, "tank": 2.4, "siege": 1.2, "drone": 0, "raider": 1.2}},
}

const FRONTS := 3
const GROUP := 340.0        # brass a group is worth before it marches
const REMNANT := 160.0      # what is left of a group and worth less joins the nearest other one
const APART := 14.0         # tiles between the goals of two groups
const STUCK := 1500         # ticks after which a group that sees nobody looks for another goal
const HOPELESS := 2.6       # a group falls back when the enemy around it is worth this many times itself

## What a group goes for: brass it is worth going there, before the way is taken off.
const GOALS := {"hq": 60.0, "factory": 72.0, "barracks": 58.0, "lab": 62.0, "depot": 66.0, "refinery": 70.0, "turret": 48.0,
	"bastion": 48.0, "lamp": 40.0}

var _asked := {}
var _fronts: Array = []     # {"n": number, "ids": [], "goal": Vector2, "what": String, "since": tick, "met": tick, "t": tick}
var _front_n := 0
var _been: Array = []       # [place, tick]: where a group found nobody
var _no_walk := {}          # building -> tick before which it is not asked to walk again
var _march_at := 0
var _no_tower := {}         # "turret" / "bastion" -> tick before which no place for one is looked for again
var _over := {}             # airship -> the roof it is on its way to


func _init(p_player: int = 0, p_config: Dictionary = {}, p_faction: String = "") -> void:
	if typeof(p_config.get("tune")) == TYPE_DICTIONARY:
		_asked = p_config.tune.duplicate(true)
	super(p_player, _with_war(p_config, p_faction), p_faction)
	level = "warlord"


func _with_war(cfg: Dictionary, fac: String) -> Dictionary:
	var c := cfg.duplicate(true)
	var t: Dictionary = WAR.duplicate(true)
	t.merge(KIN.get(fac, {}), true)
	t.merge(_asked, true)
	c["level"] = "hard"
	c["tune"] = t
	return c


func describe() -> String:
	return "scripted:warlord"


func prompt_meta() -> Dictionary:
	return {"model": "scripted:warlord", "backend": "scripted", "system_hash": ""}


func _begin(obs: Dictionary, ctx: Dictionary) -> void:
	var first := not _tuned
	if first:          # its faction is known now
		var f := faction if faction != "" else String(obs.get("faction", "hackers"))
		_cfg = _with_war(_cfg.merged({"tune": _asked}, true), f)
		P = config_for("hard", _cfg, f)
		P.erase("_preset")
	super(obs, ctx)
	_attack_active = not _fronts.is_empty()
	P["every"] = int(_asked.get("every", WAR.every)) + (5 * player if first else 0)     # four of them take turns and do not think in the same moment


# --- groups --------------------------------------------------------------------------------------------------------------

func _in_squad(id: int) -> bool:
	return super(id) or _fronts.any(func(f): return f.ids.has(id))


func _of(f: Dictionary) -> Array:
	return _army_all.filter(func(u): return f.ids.has(int(u.id)))


## No crowd that waits for its number: whoever stands at the staging point and is worth a group leaves, and those who come
## later follow the group that needs them most.
func _army() -> void:
	_siege_kite(_army_all)
	for f in _fronts:
		f.ids = _ids(_of(f))
	_fronts = _fronts.filter(func(f): return not f.ids.is_empty())
	_join_remnants()
	var free := _free(_main_army())
	if _t >= int(P.attack_after) and not free.is_empty():
		var v := _value(free, faction)
		var heavy := free.any(func(u): return String(u.type) in ["tank", "siege"])
		if _fronts.size() < FRONTS and v >= GROUP * (1.0 if heavy else 1.35):
			_front_n += 1
			var f := {"n": _front_n, "ids": _ids(free), "goal": Vector2(-1, -1), "what": "", "since": _t, "met": _t, "t": -100000}
			_fronts.append(f)
			_waves_sent += 1
			free = []
		elif _fronts.size() == FRONTS and v >= GROUP * 0.6:
			var weak: Dictionary = _fronts[0]
			for f in _fronts:
				if _value(_of(f), faction) < _value(_of(weak), faction):
					weak = f
			weak.ids.append_array(_ids(free))
			weak.t = -100000
			free = []
	for f in _fronts:
		_lead(f)
	_attack_active = not _fronts.is_empty()
	if not free.is_empty():
		_hold_staging(free)


## Nobody marches on a factory alone.
func _join_remnants() -> void:
	for f in _fronts.duplicate():
		if _fronts.size() < 2 or _value(_of(f), faction) >= REMNANT:
			continue
		var c := _centroid(_of(f))
		var near: Dictionary = {}
		for g in _fronts:
			if g != f and (near.is_empty() or _centroid(_of(g)).distance_to(c) < _centroid(_of(near)).distance_to(c)):
				near = g
		near.ids.append_array(f.ids)
		near.t = -100000
		_fronts.erase(f)


func _lead(f: Dictionary) -> void:
	var all := _of(f)
	var men := _free(all)
	if men.is_empty():
		return
	var c := _body_center(all)
	var foes: Array = _enemies.filter(func(e): return String(e.get("kind", "unit")) != "building" and ARMY.has(String(e.get("type", ""))) and _v(e).distance_to(c) < 10.0)
	var walls: Array = _enemies.filter(func(e): return String(e.get("kind", "unit")) == "building" and _v(e).distance_to(c) < 13.0)
	var mine := _value(all, faction)
	if not foes.is_empty() or not walls.is_empty():
		f.met = _t
	if c.distance_to(_staging) > 9.0 and _value(foes, _efac()) > HOPELESS * mine:
		_order(PR_ARMY, "move", _ids(men), _sp(_staging), "group %d falls back from %d enemies" % [f.n, foes.size()])
		f.ids = []       # they are free again and leave with the next group
		return
	# a goal that is taken, gone or empty is replaced
	if f.what == "" or not _goal_stands(f) or (foes.is_empty() and walls.is_empty() and (c.distance_to(f.goal) < 3.5 or _t - int(f.met) > STUCK)):
		if f.what != "" and foes.is_empty() and walls.is_empty():
			_been.append([f.goal, _t])
		_choose(f, c)
		f.t = -100000
	# the big guns take the walls from afar, towers first
	var guns: Array = men.filter(func(u): return String(u.type) == "siege")
	if not guns.is_empty() and not walls.is_empty():
		var w := _worst_wall(walls, _centroid(guns))
		if _fresh("guns%d" % f.n, _v(w), _ids(guns), 160):
			_order(PR_ARMY, "attack", _ids(guns), {"target": int(w.id)}, "group %d: %d guns on the %s" % [f.n, guns.size(), String(w.type)])
		else:
			for u in guns:
				_claim(int(u.id))
	# nobody left to stop them: tanks and tank hunters break the house, riflemen look around
	if foes.is_empty() and not walls.is_empty():
		var hard: Array = _free(all).filter(func(u): return String(u.type) in ["tank", "antiarmor"])
		var w := _worst_wall(walls, c)
		if not hard.is_empty() and _v(w).distance_to(c) < 10.0:
			if _fresh("break%d" % f.n, _v(w), _ids(hard), 160):
				_order(PR_ARMY, "attack", _ids(hard), {"target": int(w.id)}, "group %d breaks the %s" % [f.n, String(w.type)])
			else:
				for u in hard:
					_claim(int(u.id))
	men = _free(all)
	if men.is_empty() or _t - int(f.t) < int(P.reissue):
		return
	f.t = _t
	var why := "group %d, %d units, to %s (%d,%d)" % [f.n, all.size(), f.what, f.goal.x, f.goal.y]
	if foes.is_empty() and c.distance_to(f.goal) > 12.0:       # stay together on the way
		var lag: Array = men.filter(func(u): return _v(u).distance_to(c) > 6.5)
		var lead: Array = men.filter(func(u): return _v(u).distance_to(c) <= 6.5)
		if lag.size() * 3 > men.size():
			_order(PR_ARMY, "attack_move", _ids(lead), _sp(c + (f.goal - c).normalized() * 4.0))
			_order(PR_ARMY, "attack_move", _ids(lag), _sp(c + (f.goal - c).normalized() * 2.0), why)
			return
	_order(PR_ARMY, "attack_move", _ids(men), _sp(f.goal), why)


## Towers before all else, then what is nearest.
func _worst_wall(walls: Array, from: Vector2) -> Dictionary:
	var best: Dictionary = walls[0]
	var bd := INF
	for w in walls:
		var d := _v(w).distance_to(from) - (6.0 if String(w.type) in ["turret", "bastion"] else 0.0)
		if d < bd - 0.001:
			bd = d
			best = w
	return best


func _goal_stands(f: Dictionary) -> bool:
	if f.what == "mast":
		return _masts().any(func(m): return _v(m).distance_to(f.goal) < 3.0 and (String(m.get("owner", "")) != "you" or _s(m.get("capturing", "")) == "enemy"))
	if GOALS.has(f.what):
		return _known().any(func(b): return _v(b).distance_to(f.goal) < 2.5)
	return true


## Every enemy building we know of, whoever's it is.
func _known() -> Array:
	return _o.get("known_enemy_buildings", [])


## A goal of its own for each group: the first goes for the nearest walls, the second for what feeds the enemy, the third for
## the masts, and none where another already is.
func _choose(f: Dictionary, from: Vector2) -> void:
	_been = _been.filter(func(b): return _t - int(b[1]) < 1800)
	var others: Array = _fronts.filter(func(g): return g != f and g.what != "").map(func(g): return g.goal)
	var lane := int(f.n) % FRONTS
	var best := -INF
	var at := _estart
	var what := "their start"
	var cands: Array = []
	for b in _known():
		var k := String(b.get("type", ""))
		if GOALS.has(k):
			cands.append([_v(b), float(GOALS[k]) + (18.0 if lane == 2 and k in ["depot", "refinery"] else 0.0), k])
	for m in _masts():
		if String(m.get("owner", "")) != "you" or _s(m.get("capturing", "")) == "enemy":
			cands.append([_mast_point(m), 34.0 + (34.0 if lane == 0 else 0.0) + (10.0 if String(m.get("owner", "")) == "enemy" else 0.0), "mast"])
	for s in _enemy_spots():
		cands.append([s, 44.0, "their ground"])
	for c in cands:
		var p: Vector2 = c[0]
		var s: float = float(c[1]) - 0.7 * p.distance_to(from)
		if others.any(func(q): return Vector2(q).distance_to(p) < APART):
			s -= 45.0
		if _been.any(func(q): return Vector2(q[0]).distance_to(p) < 5.0):
			s -= 60.0
		if s > best + 0.001:
			best = s
			at = p
			what = c[2]
	f.goal = at
	f.what = what
	f.since = _t
	f.met = _t


# --- at home -------------------------------------------------------------------------------------------------------------

## An attack is met by whoever is near it. The groups that are out stay out, unless the headquarters itself is falling.
func _defend() -> void:
	var threats: Array = []
	for e in _enemies:
		if String(e.get("kind", "unit")) == "building" or String(e.get("type", "")) == "airship":
			continue
		var ep := _v(e)
		if _bld.any(func(b): return String(b.type) != "sensor" and ep.distance_to(_v(b)) <= 11.0):
			threats.append(e)
	if threats.is_empty():
		return
	_defending = true
	var falling := not _hq.is_empty() and float(_hq.get("hp", 1)) < 0.5 * float(_hq.get("max_hp", 1)) \
			and threats.any(func(e): return _v(e).distance_to(_home) < 12.0)
	var taken := {}
	for turn in 2:          # the two worst places
		var left: Array = threats.filter(func(e): return not taken.has(int(e.id)))
		if left.is_empty():
			return
		var at := _body_center(left)
		var here: Array = left.filter(func(e): return _v(e).distance_to(at) <= 10.0)
		if here.is_empty():
			here = [left[0]]
			at = _v(left[0])
		var tv := 0.0
		for e in here:
			taken[int(e.id)] = true
			tv += maxf(20.0, _value([e], _efac()))
		var reach := 60.0 if falling else 17.0
		var pool: Array = _free(_army_all).filter(func(u): return _v(u).distance_to(at) <= (reach if _in_squad(int(u.id)) else 45.0))
		pool.sort_custom(func(a, b): return _v(a).distance_to(at) < _v(b).distance_to(at))
		var picked: Array = []
		var pv := 0.0
		for u in pool:
			if pv >= 1.8 * tv and picked.size() >= 2:
				break
			picked.append(u)
			pv += _Rules.cost(String(u.type), faction, RS)
		if picked.is_empty():
			continue
		if _fresh("home%d" % turn, at, _ids(picked), 50):
			_order(PR_DEFEND, "attack_move", _ids(picked), _sp(at), "defend: %d enemies, %d go to (%d,%d)" % [here.size(), picked.size(), at.x, at.y])
		else:
			for u in picked:
				_claim(int(u.id))


## Riflemen who stay with the shops: airships burn a base down that has none. More of them once one has been seen.
func _home_guard() -> void:
	P["home_guard"] = 0 if not _air_on else (int(_asked.get("home_guard", WAR.home_guard)) + (2 if _t - _e_air_seen < 2400 else 0))
	super()


## The masts are one group's work, and an ally gets help by our being everywhere.
func _mast_alarm() -> void:
	pass


func _help_ally() -> void:
	pass


# --- what is built -------------------------------------------------------------------------------------------------------

const RICH := 1100         # brass with which several things go up at once

## As the Depth bot plans, and a second and third shop as soon as there is brass for them, not once it lies about. With a full
## chest the first two barracks, the first two factories and the houses for their soldiers go up side by side.
func _build_plan(cnt: Dictionary, done: Dictionary) -> Array:
	var plan := super(cnt, done).filter(func(it): return _t >= int(_no_tower.get(it[0], 0)))
	var spare := _brass - _reserve
	var nf := int(cnt.get("factory", 0))
	var nb := int(cnt.get("barracks", 0))
	if spare >= RICH:
		if nb < 2:
			plan.append(["barracks", "home", true, {}, true])
		if int(done.get("barracks", 0)) > 0 and nf < 2:
			plan.append(["factory", "home", true, {}, true])
		if _future_cap() < _pop_max and _future_cap() - _pop <= 14:
			plan.append(["depot", "home", true, {"supply": true}, true])
	if int(done.get("barracks", 0)) == 0 or int(cnt.get("lab", 0)) == 0 or nf == 0:
		return plan
	if int(done.get("factory", 0)) == nf and nf < int(P.max_factory) and spare >= _cost("factory") + 220 * nf:
		plan.append(["factory", "home", false, {}, false])
	elif int(done.get("barracks", 0)) == nb and nb < int(P.max_barracks) and spare >= _cost("barracks") + 260:
		plan.append(["barracks", "home", false, {}, false])
	return plan


## The Breakers' Crawlers are what depots are to the others: with a full chest two are built at once.
func _get_crawler() -> bool:
	if _brass - _reserve < RICH:
		return super()
	var queued := 0
	var at := -1
	var least := 3
	var can: Dictionary = _o.get("available", {}).get("train", {})
	for b in _bld:
		queued += _queued_of(b, "crawler")
		if Array(can.get(str(int(b.id)), [])).has("crawler") and _queue_len(b) - (1 if String(b.type) == "factory" else 0) < least:
			at = int(b.id)
			least = _queue_len(b) - (1 if String(b.type) == "factory" else 0)
	if queued >= 2 or at < 0 or _crawlers.size() + queued >= _Rules._Breakers.most(_pop_max):
		return true
	_add(PR_BUILD, {"tool": "train", "building": at, "unit": "crawler", "count": 1}, "build a crawler")
	_brass -= int(_Rules.breakers_stat("cost"))
	return true


func _place(bt: String, where: String, extra: Variant) -> bool:
	var ok := super(bt, where, extra)
	if not ok and bt in ["turret", "bastion"]:
		_no_tower[bt] = _t + 300
	return ok


## The mix stays a mix: an airship over us brings a few more riflemen and not a third of the army.
func _comp_weights() -> Dictionary:
	var seen := _e_air_seen
	_e_air_seen = -100000
	var w := super()
	_e_air_seen = seen
	if _air_on and _t - seen < 3600:
		for t in ARMY:
			w[t] = float(w[t]) * 0.86 + (0.14 if t == "infantry" else 0.0)
	return w


# --- airships ------------------------------------------------------------------------------------------------------------

## The first comes as soon as the laboratory stands, then there is always a next one.
func _build_airship() -> void:
	_air_hold = 0
	var pop := _Rules.airship_stat(faction, "pop")
	var c := _Rules.airship_stat(faction, "cost")
	if int(P.airships) <= 0 or _t < int(P.airship_at) or c <= 0:
		return
	var n := _ships(_units).size()
	var at := -1
	var bq := 99
	for b in _bld:
		n += _queued_of(b, "airship")
		if Array(_o.get("available", {}).get("train", {}).get(str(int(b.id)), [])).has("airship") and _queue_len(b) < mini(bq, 3):
			at = int(b.id)
			bq = _queue_len(b)
	if at < 0 or n >= int(P.airships) or _army_all.size() < 3 + 4 * n:
		return
	_air_hold = pop
	if _pop + pop > _cap:
		return
	if _brass - _reserve < c:
		_reserve += c / 2
		return
	_add(PR_TRAIN, {"tool": "train", "building": at, "unit": "airship", "count": 1}, "build an airship")
	_brass -= c
	_pop += pop
	_air_hold = 0


## Where a group of ours fights, or where nobody guards, and never two ships over the same roof. One that burns takes down with
## it what it can still reach.
func _fly() -> void:
	var marks: Array = _known().filter(func(b): return String(b.get("type", "")) != "sensor")
	var over: Array = []
	for u in _ships(_units):
		var id := int(u.id)
		var p := _v(u)
		var burning := bool(u.get("burning", false))
		var under: Array = marks.filter(func(b): return _v(b).distance_to(p) <= 2.2)
		if faction == "hackers" and burning and not under.is_empty() and not _bld.any(func(b): return _v(b).distance_to(p) <= 4.0):
			_add(PR_ABILITY, {"tool": "use_ability", "unit": id, "ability": "crash"}, "airship %d: let it fall on the %s" % [id, String(under[0].type)])
			_claim(id)
			continue
		var best: Dictionary = {}
		var bs := -INF
		for b in marks:
			var bp := _v(b)
			var d := bp.distance_to(p)
			if burning and d > 14.0:
				continue
			var s := 90.0 + (float(GOALS.get(String(b.type), 30.0)) if String(b.type) != "lamp" else 5.0) - 1.1 * d
			if int(_over.get(id, -1)) == int(b.id):
				s += 40.0     # it stays with what it chose
			if not burning:
				s -= 45.0 * _flak(bp)
			if _fronts.any(func(f): return Vector2(f.goal).distance_to(bp) < 10.0):
				s += 40.0
			if over.any(func(q): return Vector2(q).distance_to(bp) < 6.0):
				s -= 70.0
			if s > bs:
				bs = s
				best = b
		_over[id] = int(best.get("id", -1))
		var to := _estart if best.is_empty() else _v(best)
		over.append(to)
		if best.is_empty() and burning:
			_claim(id)
			continue
		if not _fresh("fly%d" % id, to, [id], 200, 1.0):
			_claim(id)
			continue
		var why := "airship %d%s -> %s (%d,%d)" % [id, " on fire" if burning else "", "their start" if best.is_empty() else String(best.type), to.x, to.y]
		if not best.is_empty() and _enemies.any(func(e): return int(e.id) == int(best.id)):
			_order(PR_SQUAD, "attack", [id], {"target": int(best.id)}, why)
		else:
			_order(PR_SQUAD, "attack_move", [id], _sp(to), why)


# --- the Caravan: guns and shops walk to the war ---------------------------------------------------------------------------

## Every half minute one of them gets up: a tower or a shop goes to stand behind the group that is furthest forward. The
## headquarters moves when its field is nearly dug out, as the Depth bot's does.
func _travel() -> void:
	var up := _bld.filter(func(b): return bool(b.get("walking", false)))
	if up.size() >= 2 or _t < _march_at:
		return
	if up.is_empty() and not _defending:
		var before := _cmds.size()
		super()
		if _cmds.size() > before:
			_march_at = _t + 600
			return
	if _t < 2000 or _fronts.is_empty():
		return
	var lead := _staging
	for f in _fronts:
		var c := _body_center(_of(f))
		if c.distance_to(_estart) < lead.distance_to(_estart):
			lead = c
	var post := lead + (_home - lead).normalized() * 8.0
	if _enemies.any(func(e): return ARMY.has(String(e.get("type", ""))) and _v(e).distance_to(post) < 9.0):
		return
	var kinds := ["turret", "turret", "factory", "barracks"]
	for b in _bld:
		var id := int(b.id)
		if not String(b.type) in kinds or not bool(b.get("done", true)) or String(b.get("ability", "")) != "walk" or int(b.get("ability_ready_in", 0)) > 0 \
				or _t < int(_no_walk.get(id, 0)) or _v(b).distance_to(post) < 12.0:
			continue
		if String(b.type) in ["factory", "barracks"] and (_queue_len(b) > 1 or _bld.filter(func(x): return String(x.type) == String(b.type) and bool(x.get("done", true))).size() < 2):
			continue
		_no_walk[id] = _t + 1800
		var tl := _settle_at({"x": int(post.x), "y": int(post.y)}, _fp(String(b.type)))
		if tl.x < 0:
			continue
		_march_at = _t + 500
		_walk_to = ""     # a refusal of this march says nothing about the field a base was last sent to
		_add(PR_BUILD, {"tool": "use_ability", "unit": id, "ability": "walk", "x": tl.x, "y": tl.y}, "%s %d walks to the front at (%d,%d)" % [String(b.type), id, tl.x, tl.y])
		return
