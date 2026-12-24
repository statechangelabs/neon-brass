class_name Director
extends Node
## Automatic camera for spectating and video capture.
##   mode "follow":   chase the action. Sim events (shots, hits, deaths, abilities,
##                    building/HQ losses) are heat points that decay over ~4 s of game time;
##                    the hottest cluster wins. An airship that burns is followed until it lies on
##                    the ground, and after LONG_SHOT seconds in one place the camera looks at
##                    another fight, if there is one worth it. With no fighting it goes where two
##                    enemies are about to meet, then to the biggest army, else it cuts between the
##                    bases. Shots are held >= hold_sec before a cut so the video doesn't twitch,
##                    or shorter once nothing happens any more; within a shot it drifts smoothly.
##   mode "overview": whole map.
##   mode "fixed":    a given tile + distance.
## Feed it events with on_events() and call update(delta) every frame (GameScreen does both).

const WEIGHTS := {"shot": 1.0, "hit": 0.4, "death": 4.0, "ability": 3.0, "build_done": 1.0,
	"hq_destroyed": 30.0, "build_start": 0.6,
	# ruleset v2 (events v1 never emits): a jam happens beside the jammed building, a sweep at
	# the swept spot, a capture at its mast. mast_victory (map centre) ends the match: no heat.
	"jam": 2.5, "sweep": 1.5, "mast_capture": 4.0,
	# docs/airships.md, docs/caravan.md, docs/lamplighters.md
	"ignite": 12.0, "crash": 26.0, "rise": 2.5, "flare": 1.5}
const SPLASH := 1.2             # a shell or bomb that hurt something, on top of a hit
const DECAY_TICKS := 80.0
const CLUSTER_R := 7.0
const CELL := 3.5
const LONG_SHOT := 11.0
const LOOK_EVERY := 0.12        # seconds between two looks at where it is hottest
const FALL_TICKS := 110         # how long a lost airship is watched when no crash is reported

var world: WorldView
var mode := "follow"
var fixed_focus := Vector2(32, 32)
var fixed_dist := 30.0
var hold_sec := 2.5
## Screen-space centre of the area the HUD leaves free (pixels in the 1600x900 canvas).
var free_center := Vector2(590, 450)
## Screen area the "overview" shot must fit the whole map into (1600x900 canvas pixels).
var free_rect := Rect2(20, 50, 1150, 830)
## User wheel zoom while following: multiplies the director's framing distance.
var zoom_bias := 1.0
var _overview_dist := -1.0
var enabled := true

var _points: Array = []         # [pos: Vector2, w: float, tick: int]
var _target := Vector2(32, 32)
var _target_dist := 30.0
var _hold := 0.0
var _focus := Vector2(32, 32)
var _have_focus := false
var _base_t := 0.0
var _base_i := 0
var _shot := 0.0                # seconds since the last cut
var _look_t := 0.0
var _hot := {"pos": Vector2.ZERO, "heat": 0.0, "spread": 0.0}
var _here := 0.0                # heat of what is in the picture
var _meet_t := 0.0
var _meet: Variant = null
var _alight := {}               # airship on fire -> tick it caught fire
var _down := {}                 # {"pos", "until"}: one that fell a moment ago

func setup(p_world: WorldView, p_mode: String = "follow") -> void:
	world = p_world
	mode = p_mode
	_focus = world.cam.focus_tile()
	_target = _focus
	_target_dist = world.cam.dist

func on_events(evs: Array, tick: int) -> void:
	for ev in evs:
		var w := float(WEIGHTS.get(str(ev.get("type", "")), 0.0))
		if w <= 0.0:
			continue
		var ut := str(ev.get("unit_type", ""))
		var at := Vector2(float(ev.get("x", 0)), float(ev.get("y", 0)))
		if str(ev.type) == "hit" and float(ev.get("splash", 0.0)) > 0.0 and int(ev.get("damage", 0)) > 0:
			w += SPLASH
		elif str(ev.type) == "ignite":
			_alight[int(ev.get("to", -1))] = int(ev.get("tick", tick))
		elif str(ev.type) == "crash":
			_down = {"pos": at, "until": int(ev.get("tick", tick)) + 40}
		if str(ev.type) == "death":
			if ut == "airship":
				w = 14.0
				if _alight.erase(int(ev.get("to", -1))):
					_down = {"pos": at, "until": int(ev.get("tick", tick)) + FALL_TICKS}
			if ut in ["hq", "barracks", "factory", "depot", "lab"]:
				w = 12.0
			elif ut == "turret" or ut == "bastion" or ut == "refinery":
				w = 8.0
			elif ut == "worker":
				w = 2.0
		_points.append([at, w, int(ev.get("tick", tick))])
	if _points.size() > 600:
		_points = _points.slice(_points.size() - 600)

## Returns {pos, heat, spread} of the hottest event cluster (heat 0 when quiet); with `but` given, of the hottest that is not
## in that picture. Events are gathered in cells first, because a big battle has hundreds of them every second.
func hotspot(tick: int, but: Variant = null) -> Dictionary:
	_points = _points.filter(func(p): return float(tick - int(p[2])) < DECAY_TICKS * 2.5)
	var live: Array = []
	var cells := {}
	for p in _points:
		if but != null and (p[0] as Vector2).distance_to(but) < CLUSTER_R * 2.0:
			continue
		var h := float(p[1]) * exp(-maxf(float(tick - int(p[2])), 0.0) / DECAY_TICKS)
		live.append([p[0], h])
		var c := Vector2i((p[0] as Vector2) / CELL)
		cells[c] = float(cells.get(c, 0.0)) + h
	var best := Vector2i(-1, -1)
	var best_h := 0.0
	for c: Vector2i in cells:
		var h := 0.0
		for dy in range(-2, 3):
			for dx in range(-2, 3):
				h += float(cells.get(c + Vector2i(dx, dy), 0.0))
		if h > best_h:
			best_h = h
			best = c
	if best.x < 0:
		return {"pos": Vector2.ZERO, "heat": 0.0, "spread": 0.0}
	var mid := (Vector2(best) + Vector2(0.5, 0.5)) * CELL
	var c := Vector2.ZERO
	var sw := 0.0
	for q in live:
		if (q[0] as Vector2).distance_to(mid) <= CLUSTER_R:
			c += q[0] * q[1]
			sw += q[1]
	if sw <= 0.0:
		return {"pos": mid, "heat": best_h, "spread": 0.0}
	c /= sw
	var spread := 0.0
	for q in live:
		if (q[0] as Vector2).distance_to(mid) <= CLUSTER_R and float(q[1]) > 0.05 * best_h / maxf(1.0, live.size()):
			spread = maxf(spread, (q[0] as Vector2).distance_to(c))
	return {"pos": c, "heat": best_h, "spread": spread}

## How much goes on around a place.
func heat_at(at: Vector2, tick: int) -> float:
	var h := 0.0
	for p in _points:
		if (p[0] as Vector2).distance_to(at) <= CLUSTER_R * 1.4:
			h += float(p[1]) * exp(-maxf(float(tick - int(p[2])), 0.0) / DECAY_TICKS)
	return h

## The burning airship nearest its end, and where one just came down: {"pos", "now"}; "now" = its last seconds.
func falling(tick: int) -> Dictionary:
	if not _down.is_empty():
		if tick < int(_down.until):
			return {"pos": _down.pos, "now": true}
		_down = {}
	var best := {}
	var least := 2.0
	for id in _alight.keys():
		var v: EntityVisual = world.visuals.get(id)
		if v == null or tick - int(_alight[id]) > 600:
			_alight.erase(id)
			continue
		var left := float(v.data.get("hp", 0)) / maxf(1.0, float(v.data.get("max_hp", 1)))
		if left < least:
			least = left
			best = {"pos": Vector2(v.position.x, v.position.z), "now": left < 0.28}
	return best

## Where two enemies are closest to each other and near enough to meet soon, or null.
func _about_to_meet() -> Variant:
	var men: Array = []
	for id in world.visuals:
		var v: EntityVisual = world.visuals[id]
		if v.kind == "unit" and not v.type in ["worker", "crawler"]:
			men.append([Vector2(v.position.x, v.position.z), world.teams[v.owner_id] if v.owner_id < world.teams.size() else v.owner_id])
	var best: Variant = null
	var bd := 18.0
	for i in men.size():
		for j in i:
			if men[i][1] != men[j][1]:
				var d: float = (men[i][0] as Vector2).distance_to(men[j][0])
				if d < bd:
					bd = d
					best = ((men[i][0] as Vector2) + (men[j][0] as Vector2)) * 0.5
	return best

## Centroid of the largest group of combat units (either side).
func biggest_army() -> Dictionary:
	var pts: Array = []
	for id in world.visuals:
		var v: EntityVisual = world.visuals[id]
		if v.kind == "unit" and v.type != "worker":
			pts.append(Vector2(v.position.x, v.position.z))
	var best := -1
	var best_n := 0
	for i in pts.size():
		var n := 0
		for q in pts:
			if (q as Vector2).distance_to(pts[i]) <= 8.0:
				n += 1
		if n > best_n:
			best_n = n
			best = i
	if best < 0 or best_n < 3:
		return {}
	var c := Vector2.ZERO
	var k := 0
	for q in pts:
		if (q as Vector2).distance_to(pts[best]) <= 8.0:
			c += q
			k += 1
	return {"pos": c / k, "n": best_n}

func update(delta: float, tick: int) -> void:
	if not enabled or world == null:
		return
	match mode:
		"overview":
			_target = Vector2(world.W * 0.5, world.H * 0.5)
			if _overview_dist < 0.0:
				_overview_dist = _fit_whole_map()
			_target_dist = _overview_dist
		"fixed":
			_target = fixed_focus
			_target_dist = fixed_dist
		_:
			_follow(delta, tick)
	# smooth drift toward the framed point (offset so it lands in the HUD-free area)
	var k := 1.0 - exp(-delta * 2.2)
	_focus = _focus.lerp(_target, k) if _have_focus else _target
	_have_focus = true
	var want := clampf(_target_dist * zoom_bias, world.cam.min_dist, world.cam.max_dist)
	world.cam._target_dist = lerpf(world.cam._target_dist, want, 1.0 - exp(-delta * 1.4))
	world.cam.focus(_focus + _screen_offset())

func _follow(delta: float, tick: int) -> void:
	_hold += delta
	_shot += delta
	_look_t -= delta
	if _look_t <= 0.0:
		_look_t = LOOK_EVERY
		_hot = hotspot(tick)
		_here = heat_at(_target, tick)
		if _shot > LONG_SHOT:
			var other := hotspot(tick, _target)
			if float(other.heat) >= maxf(4.0, 0.35 * float(_hot.heat)):
				_hot = other
	var cand: Variant = null
	var cand_dist := 26.0
	var wait := hold_sec if _here >= 2.0 else minf(hold_sec, 1.0)
	var ship := falling(tick)
	if not ship.is_empty() and (bool(ship.now) or float(_hot.heat) < 14.0):
		cand = ship.pos
		cand_dist = 19.0
		wait = minf(wait, 0.7)
	elif float(_hot.heat) >= 2.5:
		cand = _hot.pos
		cand_dist = clampf(17.0 + float(_hot.spread) * 1.5, 17.0, 31.0)
	else:
		_meet_t -= delta
		if _meet_t <= 0.0:
			_meet_t = 0.6
			_meet = _about_to_meet()
		var army := {} if _meet != null else biggest_army()
		if _meet != null:
			cand = _meet
			cand_dist = 23.0
		elif not army.is_empty():
			cand = army.pos
			cand_dist = clampf(20.0 + float(army.n) * 0.35, 20.0, 32.0)
		else:
			_base_t += delta
			var starts: Array = world.map.get("starts", [])
			if _base_t > 6.0 or _hold > 6.0:
				_base_t = 0.0
				_base_i = (_base_i + 1) % maxi(1, starts.size())
			if _base_i < starts.size():
				cand = Vector2(float(starts[_base_i].x), float(starts[_base_i].y) + 2.0)
				cand_dist = 24.0
	if cand == null:
		return
	var far: bool = (cand as Vector2).distance_to(_target) > 10.0
	if not far:
		_target = cand   # same shot: drift with the action
		_target_dist = lerpf(_target_dist, cand_dist, 0.05)
	elif _hold >= wait:
		_target = cand   # cut to new action (smoothed pan)
		_target_dist = cand_dist
		_hold = 0.0
		_shot = 0.0

## Distance that shows all four map corners inside free_rect (+4% margin).
func _fit_whole_map() -> float:
	var vp := world.get_viewport()
	var sz := vp.get_visible_rect().size if vp else Vector2(1600, 900)
	var k := sz / Vector2(1600, 900)
	var r := Rect2(free_rect.position * k, free_rect.size * k)
	# fit around the screen centre with the free rect's size; _screen_offset() then moves it into place
	var centred := Rect2(sz * 0.5 - r.size * 0.5, r.size)
	return world.cam.fit_dist(Vector2(world.W * 0.5, world.H * 0.5), centred) * 1.04

func _screen_offset() -> Vector2:
	var vp := world.get_viewport()
	if vp == null:
		return Vector2.ZERO
	var sz := vp.get_visible_rect().size
	var fc := free_center * (sz / Vector2(1600, 900))
	var a = world.cam.screen_to_tile(sz * 0.5)
	var b = world.cam.screen_to_tile(fc)
	if a == null or b == null:
		return Vector2.ZERO
	return (a as Vector2) - (b as Vector2)
