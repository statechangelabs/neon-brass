class_name XrObserverRig
extends XROrigin3D
## The tabletop observer's room and rules (docs/vr-observer.md), following
## Degrees of Freedom game/headset/headset.gd:
##
##   left stick             fly the way the left hand points
##   left stick click       bring the below-eye boards to where you stand
##   right stick            turn smoothly on both axes (soft start and stop)
##   right stick click      summon / put away the waist-level minimap + console
##   right B                the whole field, and back (with a blink)
##   grip (either hand)     hold the battle and move it; both hands turn and scale
##   trigger, twice         jump to what the hand points at (a blink)
##   trigger on the console tap the minimap to jump, − / + / Table to scale,
##                          a chip to send a coach note
##
## The observer stands on a level deck and never moves: the battlefield is
## placed around them with `world_scale` (field units per metre) and
## `place(size, room_point, field_point)`. Godot caps world_scale at 1000, so
## larger fields stand farther back. Resting fingers on an Index never grab:
## a squeeze (grip_force) is required. The veil closes in only while flying
## or turning, and a jump is a blink (dark for a tenth of a second).
##
## Everything is driven through `advance(delta)`, which tests call directly
## with fixed steps. `_process` calls it on the normal path.

const BLINK_IN := XrTabletopMath.BLINK_IN
const BLINK_OUT := XrTabletopMath.BLINK_OUT

var host: Node = null
var callbacks: Dictionary = {}
var world: Variant = null
var map_w := 64.0
var map_h := 64.0

var room := Node3D.new()
var desk := Node3D.new()
var camera := XRCamera3D.new()
var veil: XrVeil
var hands: Array[XRController3D] = []
var grip_gates: Array = [XrGripGate.new(), XrGripGate.new()]
var triggers := XrDoubleTrigger.new()
var notes := XrCoachNotes.new()

var boards: Array[XrBoard] = []      ## below-eye: [status, coach]
var console: XrBoard
var console_visible := false
var boards_visible := false
var at_table := false
var open_console := false      ## start with the waist console summoned (--vr-open)
var open_boards := false       ## start with the below-eye boards summoned
var auto_process := true
var active := true

var speed := 0.0
var turned_rate := 0.0
var _table_scale := XrTabletopMath.DEFAULT_WORLD_SCALE
var _up_look := 1.0
var _turn_step := -1.0
var _turned := false
var _turning := Vector2.ZERO
var _go := Vector3.ZERO
var _was := [{}, {}]
var _grab: Array = [null, null]
var _rays: Array[MeshInstance3D] = []
var _aims: Array = [null, null]        ## field point a hand points at (or null)
var _aim_entities: Array = [null, null]
var _hits: Array = [{}, {}]            ## console hit per hand ({zone, px, field...} or {})
var _hover: Dictionary = {}
var _hover_label := ""                 ## zone name the console painter highlights ("chip:2")
var _pings: Array = []
var _terrain: Texture2D = null
var _status_cache: Dictionary = {}
var _status_lines: Array = []
var _match_notes: Array = []
var _console_ctx: Dictionary = {}
var _status_ctx: Dictionary = {}
var _coach_ctx: Dictionary = {}
var _last_panel_ms := -9999
var _last_status_ms := -9999
var _last_hover_key := ""
var _fade_boards := 0.0
var _fade_console := 0.0
var _console_dirty := true

var _began := false
var _ready_ := false
var _dark_first := XrTabletopMath.DARK_FRAMES
var _rehearsal_pose := {}
var _worn_s := 0.0
var _calm_s := 0.0
var _calm_at := Vector3.ZERO
var _eye_high := 1.6
var _blink := -1.0
var _blink_do := Callable()
var _before := {}


static func _pose(tracker: StringName, pose: StringName) -> Transform3D:
	var t := XRServer.get_tracker(tracker) as XRPositionalTracker
	var p: XRPose = t.get_pose(pose) if t != null else null
	return p.transform if p != null else Transform3D.IDENTITY


func _init() -> void:
	current = true
	camera.current = true
	add_child(camera)
	veil = XrVeil.new()
	camera.add_child(veil)
	add_child(room)
	room.add_child(desk)
	desk.add_child(XrLook.deck(0.80))
	desk.add_child(XrLook.rail(0.80))
	for h in 2:
		var c := XRController3D.new()
		c.tracker = &"left_hand" if h == 0 else &"right_hand"
		c.pose = &"aim"
		add_child(c)
		hands.append(c)
		var ray := MeshInstance3D.new()
		ray.mesh = XrLook.ray_mesh()
		ray.material_override = XrLook.ray_material()
		ray.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		ray.visible = false
		room.add_child(ray)
		_rays.append(ray)
	_make_boards()
	world_scale = XrTabletopMath.DEFAULT_WORLD_SCALE
	_fit()
	desk.visible = false


func _process(delta: float) -> void:
	if auto_process and active:
		advance(delta)


func _make_boards() -> void:
	console = XrBoard.new()
	console.setup(XrTabletopMath.CONSOLE_PX, XrTabletopMath.CONSOLE_QUAD_M, func(canvas: Control, size: Vector2) -> void:
		XrPanels.paint_console(canvas, size, _console_ctx))
	desk.add_child(console)
	console.visible = false
	console.transform = XrTabletopMath.console_transform(1.6)
	var status_px := XrTabletopMath.STATUS_PX
	var coach_px := XrTabletopMath.COACH_PX
	var status := XrBoard.new()
	status.setup(status_px, Vector2(status_px) * XrTabletopMath.BOARD_METRE, func(canvas: Control, size: Vector2) -> void:
		XrPanels.paint_status(canvas, size, _status_ctx))
	desk.add_child(status)
	status.visible = false
	var coach := XrBoard.new()
	coach.setup(coach_px, Vector2(coach_px) * XrTabletopMath.BOARD_METRE, func(canvas: Control, size: Vector2) -> void:
		XrPanels.paint_coach(canvas, size, _coach_ctx))
	desk.add_child(coach)
	coach.visible = false
	boards.append(status)
	boards.append(coach)
	_hang()


## Configure the rig for a screen. Keys: world, map_w, map_h, send_note,
## read_notes, status, tick, rehearse, veil, look, turn. All callbacks optional.
func start(cfg: Dictionary = {}) -> void:
	callbacks = cfg
	world = cfg.get("world")
	map_w = float(cfg.get("map_w", world.W if world != null else 64.0))
	map_h = float(cfg.get("map_h", world.H if world != null else 64.0))
	_table_scale = XrTabletopMath.table_scale(map_w, map_h)
	notes.send_cb = cfg.get("send_note", Callable())
	notes.read_cb = cfg.get("read_notes", Callable())
	veil.mode = str(cfg.get("veil", "soft"))
	_up_look = -1.0 if str(cfg.get("look", "")) == "flip" else 1.0
	_turn_step = float(cfg.get("turn", -1.0))
	var open_ := str(cfg.get("open", ""))
	open_console = open_ in ["console", "both", "all"]
	open_boards = open_ in ["boards", "both", "all"]
	_terrain = XrPanels.build_terrain(world, int(map_w), int(map_h))
	_reset()
	world_scale = _table_scale
	_fit()


func _reset() -> void:
	_began = false
	_ready_ = false
	_dark_first = XrTabletopMath.DARK_FRAMES
	_rehearsal_pose = {}
	_worn_s = 0.0
	_calm_s = 0.0
	_calm_at = Vector3.ZERO
	_blink = -1.0
	_blink_do = Callable()
	_before = {}
	_grab = [null, null]
	_aims = [null, null]
	_aim_entities = [null, null]
	_hits = [{}, {}]
	_hover = {}
	_hover_label = ""
	_go = Vector3.ZERO
	_turning = Vector2.ZERO
	speed = 0.0
	turned_rate = 0.0
	at_table = false
	boards_visible = false
	console_visible = false
	_fade_boards = 0.0
	_fade_console = 0.0
	_pings.clear()
	notes.clear()
	triggers.reset()
	for g in grip_gates:
		g.reset()
	_was = [{}, {}]
	desk.visible = false
	for b in boards:
		b.visible = false
		b.set_opacity(0.0)
	console.visible = false
	console.set_opacity(0.0)
	_hang()


# ---------------------------------------------------------------------------- poses and mapping

func eyes() -> Transform3D:
	return _pose(&"head", &"default")


func head() -> Vector3:
	return eyes().origin


func hand(h: int) -> Transform3D:
	return _pose(hands[h].tracker, &"aim").orthonormalized()


func ahead() -> Vector3:
	return XrTabletopMath.ahead_of(eyes())


func in_field(room_point: Vector3) -> Vector3:
	return global_position + global_basis.orthonormalized() * room_point * world_scale


## Give the battlefield a size and put one field point at one room point.
func place(size_: float, room_point: Vector3, field_point: Vector3) -> void:
	var m := XrTabletopMath.place_mapping(size_, room_point, field_point, global_basis)
	world_scale = m.scale
	global_position = m.origin
	_fit()


func _after_place() -> void:
	_fit()


func _fit() -> void:
	world_scale = XrTabletopMath.clamp_scale(world_scale)
	room.scale = Vector3.ONE * world_scale
	veil.scale = Vector3.ONE * world_scale
	camera.near = maxf(0.01, 0.05 * world_scale)
	camera.far = maxf(300.0, maxf(map_w, map_h) * 8.0 + 4.0 * world_scale)
	_apply_head_pose()


func _apply_head_pose() -> void:
	var h := eyes()
	camera.transform = Transform3D(h.basis.orthonormalized(), h.origin * world_scale)


## The whole field, upright and centred ahead (DoF table()).
func table() -> void:
	_upright()
	at_table = true
	var center := Vector3(map_w * 0.5, 0.0, map_h * 0.5)
	var room_point := head() + ahead() * XrTabletopMath.TABLE_AHEAD_M + Vector3.DOWN * XrTabletopMath.TABLE_HEIGHT_DROP
	place(_table_scale, room_point, center)


## Jump to a field point, standing it straight ahead where the observer looks.
func go_to(field_point: Vector3, size_: float = XrTabletopMath.DETAIL_SCALE) -> void:
	at_table = false
	var target := Vector3(field_point.x, 0.0, field_point.z)
	var room_point := head() + ahead() * XrTabletopMath.REACH_AT + Vector3.DOWN * XrTabletopMath.REACH_DROP
	place(size_, room_point, target)


## The room point scale buttons keep fixed while zooming.
func zoom_anchor_room() -> Vector3:
	return head() + ahead() * 1.4 + Vector3.DOWN * 0.25


## Scale cleanly about the anchor in front of the observer.
func scale_by(factor: float) -> void:
	var anchor := zoom_anchor_room()
	var m := XrTabletopMath.scale_about(world_scale * factor, anchor, global_position, world_scale, global_basis)
	global_position = m.origin
	world_scale = m.scale
	at_table = at_table and absf(world_scale - _table_scale) <= _table_scale * 0.05
	_fit()


## The battle lies level again; what was ahead stays ahead (DoF _upright).
func _upright() -> void:
	var f := global_basis.orthonormalized() * ahead()
	if Vector2(f.x, f.z).length() < 0.2:
		f = global_basis.orthonormalized().y * -signf(f.y)
	var me := ahead()
	global_basis = Basis(Vector3.UP, atan2(f.x, f.z) - atan2(me.x, me.z))


## A bit of default close-up target: seat 0's HQ, or the middle of the map.
func _first_sight() -> Vector3:
	if world != null and world.get("visuals") != null:
		var visuals: Dictionary = world.visuals
		var want_owner := int(world.get("local_player")) if world.get("local_player") != null else 0
		if want_owner < 0:
			want_owner = 0
		for id in visuals:
			var v: Variant = visuals[id]
			if str(v.get("type")) == "hq" and int(v.get("owner_id")) == want_owner:
				return Vector3(v.position.x, 0.0, v.position.z)
		for id in visuals:
			var v2: Variant = visuals[id]
			if str(v2.get("type")) == "hq":
				return Vector3(v2.position.x, 0.0, v2.position.z)
		for id in visuals:
			var v3: Variant = visuals[id]
			return Vector3(v3.position.x, 0.0, v3.position.z)
	return Vector3(map_w * 0.5, 0.0, map_h * 0.5)


## Turn the person about their own head: sideways about the up of the deck,
## up and down about the line through their ears (DoF turn/turn_about).
func turn(right: float, upward: float) -> void:
	var a := ahead()
	turn_about(right, upward, atan2(a.x, -a.z))


func turn_about(right: float, upward: float, ahead_: float) -> void:
	var pivot := in_field(head())
	var ears := Vector3(sin(ahead_), 0.0, -cos(ahead_)).cross(Vector3.UP).normalized()
	global_basis = (global_basis.orthonormalized() * Basis(Vector3.UP, -right) * Basis(ears, upward)).orthonormalized()
	place(world_scale, head(), pivot)


## B toggles the whole field and back: non-table view -> table; table with a
## remembered view -> that view; table with none -> a close-up of the start.
func toggle_table() -> void:
	blink(func() -> void:
		if at_table and not _before.is_empty():
			place(float(_before.size), head(), _before.at)
			at_table = false
			_before = {}
		elif at_table:
			go_to(_first_sight())
		else:
			_before = {"size": world_scale, "at": in_field(head())}
			table()
	)


## The moment of dark with the change hidden inside it.
func blink(what: Callable) -> void:
	if _blink >= 0.0:
		return
	_blink = 0.0
	_blink_do = what


func overcome_blink(delta: float) -> void:
	if _blink >= 0.0:
		_blink += minf(delta, 0.03)
		if _blink >= BLINK_IN and _blink_do.is_valid():
			_blink_do.call()
			_blink_do = Callable()
			_blink = BLINK_IN
			_go = Vector3.ZERO
			_turning = Vector2.ZERO
		if _blink > BLINK_IN + BLINK_OUT:
			_blink = -1.0


# ---------------------------------------------------------------------------- every frame

func advance(delta: float) -> void:
	if not active:
		return
	delta = minf(delta, 0.04)
	_tick_pings(delta)
	_apply_head_pose()
	if not _ready_:
		if head() == Vector3.ZERO:
			veil.update(delta, 0.0, 0.0, 1.0)
			return
		_ready_ = true
	if not _began:
		_dark_phase(delta)
		veil.update(delta, 0.0, 0.0, 1.0)
		_refresh_panels(delta, false)
		_come(delta)
		return
	_buttons()
	_take_hold()
	_update_aims()
	_fly(delta)
	_turn_by_stick(delta)
	overcome_blink(delta)
	veil.update(delta, speed, maxf(turned_rate, _turning.length() / XrTabletopMath.TURN_SPEED), XrTabletopMath.blink_dark(_blink))
	_update_rays()
	_come(delta)
	_refresh_panels(delta, false)


## Before the first light: wait for a valid head pose, warm the close view in
## the dark (Stage.rehearse's pattern), then set up the deck once the head is
## calm and upright (DoF _stands / _begin).
func _dark_phase(delta: float) -> void:
	if _dark_first > 0:
		if _rehearsal_pose.is_empty():
			_rehearsal_pose = {"scale": world_scale, "basis": global_basis, "origin": global_position}
			world_scale = XrTabletopMath.DETAIL_SCALE
			var center := _first_sight()
			place(world_scale, head() + ahead() * XrTabletopMath.REACH_AT + Vector3.DOWN * XrTabletopMath.REACH_DROP, center)
		if _dark_first == XrTabletopMath.DARK_FRAMES:
			_call("rehearse", [true])
		_refresh_panels(0.0, true)
		_dark_first -= 1
		if _dark_first == 0:
			_call("rehearse", [false])
			if not _rehearsal_pose.is_empty():
				global_basis = _rehearsal_pose.basis
				world_scale = _rehearsal_pose.scale
				global_position = _rehearsal_pose.origin
				_rehearsal_pose = {}
			_fit()
	if _dark_first != 0:
		return
	_worn_s += delta
	var e := eyes()
	var calm := e.origin.distance_to(_calm_at) < 0.4 * maxf(delta, 0.005) and e.basis.y.y > 0.75
	_calm_s = _calm_s + delta if calm else 0.0
	_calm_at = e.origin
	if _calm_s > XrTabletopMath.STANDS_S or _worn_s > XrTabletopMath.STANDS_MOST_S:
		_begin()


func _begin() -> void:
	_began = true
	desk.visible = true
	settle()
	table()
	_blink = BLINK_IN
	_blink_do = Callable()
	print("[vr-observer] deck at %.2f, %.2f, eyes %.2f high, %.1f s after looking" % [head().x, head().z, _eye_high, _worn_s])
	if open_boards:
		call_boards()
	if open_console:
		toggle_console()
	_call("begun", [])


## Desk and boards come to where the observer stands and looks; never to the
## camera (DoF settle). All boards stay in room metres under the desk.
func settle() -> void:
	var h := head()
	if h == Vector3.ZERO:
		return
	desk.position = Vector3(h.x, 0.0, h.z)
	desk.basis = Basis.looking_at(ahead(), Vector3.UP)
	_eye_high = clampf(h.y, 0.80, 2.10)
	_hang()


func _hang() -> void:
	var sizes: Array = []
	for b in boards:
		sizes.append(b.quad_m)
	var xfs := XrTabletopMath.board_transforms(_eye_high, sizes)
	for i in boards.size():
		boards[i].transform = xfs[i]
	console.transform = XrTabletopMath.console_transform(_eye_high)


func _call(name_: String, args: Array = []) -> Variant:
	var cb: Variant = callbacks.get(name_)
	if cb is Callable and (cb as Callable).is_valid():
		return (cb as Callable).callv(args)
	return null


func _haptic(h: int, amplitude: float, duration: float) -> void:
	if h < 0 or h >= hands.size():
		return
	if hands[h].get_is_active():
		hands[h].trigger_haptic_pulse("haptic", 0.0, amplitude, duration, 0.0)


func _pressed_now(h: int, input: String) -> bool:
	var now := hands[h].is_button_pressed(input)
	var was: bool = _was[h].get(input, false)
	_was[h][input] = now
	return now and not was


func _buttons() -> void:
	if _pressed_now(1, "by_button"):
		toggle_table()
		_haptic(1, 0.3, 0.02)
	if _pressed_now(0, "primary_click"):
		call_boards()
		_haptic(0, 0.3, 0.03)
	if _pressed_now(1, "primary_click"):
		toggle_console()
		_haptic(1, 0.3, 0.03)


## Bring the below-eye boards to where the observer stands and show them.
func call_boards() -> void:
	if not _began:
		return
	settle()
	boards_visible = true
	_fade_boards = maxf(_fade_boards, 0.01)
	_console_dirty = true


## Summon or put away the waist-level minimap + console.
func toggle_console() -> void:
	if not _began:
		return
	if console_visible:
		console_visible = false
	else:
		settle()
		console_visible = true
		_fade_console = maxf(_fade_console, 0.01)
		_call("console_summoned", [])
	_console_dirty = true


## How many hands hold the battlefield (0, 1 or 2).
func holds() -> int:
	return int(_grab[0] != null) + int(_grab[1] != null)


func _take_hold() -> void:
	for h in 2:
		var tracker := XRServer.get_tracker(hands[h].tracker) as XRControllerTracker
		var profile := tracker.profile if tracker != null else ""
		var held: bool = (grip_gates[h] as XrGripGate).update(hands[h].get_float("grip"), hands[h].get_float("grip_force"), profile)
		if not held:
			_grab[h] = null
		elif _grab[h] == null:
			_grab[h] = in_field(hand(h).origin)
			if _grab[1 - h] != null:
				_grab[1 - h] = in_field(hand(1 - h).origin)
			_haptic(h, 0.3, 0.02)
	if _grab[0] != null and _grab[1] != null:
		var m := XrTabletopMath.two_hand_placement(_grab[0], _grab[1], hand(0).origin, hand(1).origin, global_basis, world_scale)
		global_basis = m.basis
		world_scale = m.scale
		global_position = m.origin
		at_table = at_table and world_scale >= _table_scale * 0.6
		_after_place()
	elif _grab[0] != null or _grab[1] != null:
		var h := 0 if _grab[0] != null else 1
		var m := XrTabletopMath.one_hand_placement(world_scale, hand(h).origin, _grab[h], global_basis)
		world_scale = m.scale
		global_position = m.origin
		_after_place()


# ---------------------------------------------------------------------------- aiming and console

func _update_aims() -> void:
	for h in 2:
		_hits[h] = {}
		_aims[h] = null
		_aim_entities[h] = null
		if not hands[h].get_is_active():
			continue
		var t := hand(h)
		var origin := t.origin
		var dir := (-t.basis.z).normalized()
		if console_visible:
			var board_xf := desk.transform * console.transform
			var hit := XrTabletopMath.ray_to_board(origin, dir, board_xf, console.quad_m, console.px_size)
			if bool(hit.get("hit", false)):
				var zone := XrTabletopMath.console_zone(hit.px, map_w, map_h)
				_hits[h] = zone
				_hits[h]["distance"] = float(hit.get("distance", 0.0))
				continue
		var from := in_field(origin)
		var way := (global_basis.orthonormalized() * dir).normalized()
		var visuals: Variant = world.visuals if world != null and world.get("visuals") != null else null
		var ent: Variant = XrTabletopMath.pick_entity(from, way, visuals)
		var target: Variant = null
		if ent != null:
			var ep: Vector3 = (ent as Node3D).position
			if ent.get("drift") != null:
				ep += Vector3((ent.drift as Vector2).x, 0.0, (ent.drift as Vector2).y)
			target = Vector3(ep.x, 0.0, ep.z)
			_aim_entities[h] = ent
		else:
			target = XrTabletopMath.ray_to_ground(from, way)
		_aims[h] = target
	_update_hover()


func _update_hover() -> void:
	var hit: Dictionary = {}
	var hand_i := -1
	for h in [1, 0]:
		if not (_hits[h] as Dictionary).is_empty():
			hit = _hits[h]
			hand_i = h
			break
	_hover = hit
	var zone := str(hit.get("zone", ""))
	_hover_label = ("chip:%d" % int(hit.get("index", -1))) if zone == "chip" else zone
	var px: Variant = hit.get("px")
	var px_key := ""
	if px is Vector2:
		px_key = "%d:%d" % [int((px as Vector2).x / 8.0), int((px as Vector2).y / 8.0)]
	var key := "%s|%s|%s" % [_hover_label, px_key, str(hand_i if hand_i >= 0 else -1)]
	if key != _last_hover_key:
		_last_hover_key = key
		_console_dirty = true


func _is_console_hit(hit: Dictionary) -> bool:
	return not hit.is_empty() and str(hit.get("zone", "")) != ""


func _fly(delta: float) -> void:
	var s := hands[0].get_vector2("primary")
	var want := XrTabletopMath.fly_want(hand(0).basis, s)
	_go = XrTabletopMath.soften_go(_go, want, delta)
	speed = _go.length()
	if speed > 0.0:
		global_position += global_basis.orthonormalized() * _go * delta * world_scale
		_after_place()
	triggers.poll([hands[0].get_float("trigger"), hands[1].get_float("trigger")], delta, _trigger_down, _trigger_up)


func _trigger_down(h: int) -> void:
	var way := (-hand(h).basis.z).normalized()
	if _is_console_hit(_hits[h]):
		triggers.down(h, way, true)
		return
	var target: Variant = triggers.down(h, way, false)
	if target != null:
		_start_jump(target as Vector3, h)


func _trigger_up(h: int) -> void:
	var way := (-hand(h).basis.z).normalized()
	if triggers.board_touch[h]:
		if _is_console_hit(_hits[h]):
			_click_console(h, _hits[h])
		triggers.up(h, way, null, true)
		return
	triggers.up(h, way, _aims[h], false)


func _start_jump(target: Vector3, h: int) -> void:
	blink(func() -> void: go_to(target))
	_haptic(h, 0.6, 0.04)


func _click_console(h: int, hit: Dictionary) -> void:
	var zone := str(hit.get("zone", ""))
	match zone:
		"minimap":
			var field: Variant = hit.get("field")
			if field is Vector3:
				_add_ping(field, XrPanels.AMBER)
				blink(func() -> void: go_to(field))
				_haptic(h, 0.4, 0.03)
		"minus":
			scale_by(XrTabletopMath.SCALE_STEP_DOWN)
			_haptic(h, 0.3, 0.02)
		"plus":
			scale_by(XrTabletopMath.SCALE_STEP_UP)
			_haptic(h, 0.3, 0.02)
		"table":
			blink(func() -> void: table())
			_haptic(h, 0.3, 0.02)
		"chip":
			var text := str(hit.get("text", ""))
			notes.send(text, _current_tick())
			_haptic(h, 0.3, 0.02)
	_console_dirty = true


func _current_tick() -> int:
	var t: Variant = _call("tick", [])
	if t is int or t is float:
		return int(t)
	return int(_status_cache.get("tick", 0))


func _turn_by_stick(delta: float) -> void:
	var s := hands[1].get_vector2("primary")
	if holds() == 2:
		_turned = true
	elif s.length() < XrTabletopMath.STICK_GRAB_DEADZONE:
		_turned = false
	if holds() == 2:
		s = Vector2.ZERO
	var want := Vector2.ZERO
	if _turn_step >= 0.0:
		if s.length() > 0.7 and not _turned:
			_turned = true
			var step := deg_to_rad(_turn_step)
			turn(signf(s.x) * step if absf(s.x) > absf(s.y) else 0.0,
				signf(s.y) * step * _up_look if absf(s.y) >= absf(s.x) else 0.0)
	elif s.length() > XrTabletopMath.STICK_DEADZONE and not _turned:
		want = XrTabletopMath.turn_want(s, _up_look, -1.0, false)
	_turning = XrTabletopMath.soften_turn(_turning, want, delta)
	turned_rate = _turning.length() / XrTabletopMath.TURN_SPEED
	if _turning != Vector2.ZERO:
		turn(_turning.x * delta, _turning.y * delta)


func _update_rays() -> void:
	if not _began:
		for r in _rays:
			r.visible = false
		return
	for h in 2:
		var active_now := hands[h].get_is_active()
		_rays[h].visible = active_now
		if not active_now:
			continue
		var t := hand(h)
		var far := 0.5
		if _is_console_hit(_hits[h]):
			far = clampf(float(_hits[h].get("distance", 0.5)), 0.1, 20.0)
		elif _aims[h] != null:
			far = clampf(in_field(t.origin).distance_to(_aims[h]) / world_scale, 0.1, 60.0)
		var mat := _rays[h].material_override as ShaderMaterial
		var has_target := _aims[h] != null or _is_console_hit(_hits[h])
		mat.set_shader_parameter("has", float(has_target))
		mat.set_shader_parameter("tint", Color(1.0, 0.78, 0.35) if _is_console_hit(_hits[h]) else Color(0.55, 0.80, 1.0))
		_rays[h].transform = Transform3D(t.basis.orthonormalized().scaled_local(Vector3(1.0, 1.0, far)), t.origin)


# ---------------------------------------------------------------------------- panels

func _tick_pings(delta: float) -> void:
	for p in _pings:
		p.age = float(p.age) + delta
	_pings = _pings.filter(func(p: Dictionary) -> bool: return float(p.age) < 1.5)


func _add_ping(field: Vector3, color: Color) -> void:
	_pings.append({"field": Vector3(field.x, 0.0, field.z), "age": 0.0, "color": color})


func _collect_entities() -> Array:
	var out: Array = []
	if world == null or world.get("visuals") == null:
		return out
	var visuals: Dictionary = world.visuals
	for id in visuals:
		var v: Variant = visuals[id]
		if v == null:
			continue
		var pos: Vector3 = (v as Node3D).position
		if v.get("drift") != null:
			pos += Vector3((v.drift as Vector2).x, 0.0, (v.drift as Vector2).y)
		var kind := str(v.get("kind"))
		var owner_id := int(v.get("owner_id")) if v.get("owner_id") != null else -1
		var col := XrPanels.AMBER if kind == "resource" else Art.team_color(owner_id) if owner_id >= 0 else XrPanels.DIM
		out.append({"field": Vector3(pos.x, 0.0, pos.z), "kind": kind, "type": str(v.get("type")),
			"owner": owner_id, "color": col, "footprint": float(v.get("footprint")) if v.get("footprint") != null else 1.0})
	return out


func _read_status() -> Dictionary:
	var st: Variant = _call("status", [])
	return st if st is Dictionary else {}


## The field point the observer is looking at, for the minimap's view ring:
## the map centre at the table, the point straight ahead at detail scale.
func _focus_field() -> Vector3:
	if at_table:
		return Vector3(map_w * 0.5, 0.0, map_h * 0.5)
	var room_pt := head() + ahead() * XrTabletopMath.REACH_AT + Vector3.DOWN * XrTabletopMath.REACH_DROP
	var f := in_field(room_pt)
	return Vector3(f.x, 0.0, f.z)


func _set_contexts() -> void:
	var notes_lines: Array = []
	var recent := notes.recent(2)
	for line in recent:
		notes_lines.append(line)
	var events := notes.read_lines(2)
	for ev in events:
		notes_lines.append("match: " + ev)
	var hover_zone := _hover_label
	var hover_px: Variant = _hover.get("px")
	var cursor: Variant = null
	for h in [1, 0]:
		if not (_hits[h] as Dictionary).is_empty():
			cursor = _hits[h].get("px")
			break
	_console_ctx = {
		"map_w": map_w, "map_h": map_h, "terrain": _terrain,
		"entities": _collect_entities(), "scale": world_scale, "at_table": at_table,
		"hover_zone": hover_zone, "hover_px": hover_px, "cursor": cursor,
		"notes_lines": notes_lines.slice(0, 4), "pings": _pings, "head_field": _focus_field(),
	}
	_status_ctx = {
		"status_lines": _status_lines, "match_notes": _match_notes,
	}
	_coach_ctx = {
		"coach_lines": notes.recent(3), "send_status": _send_status(),
	}


func _send_status() -> String:
	if notes.notes.is_empty():
		return ""
	var last: Dictionary = notes.notes[notes.notes.size() - 1]
	return "%s  [%s]" % [str(last.text), str(last.status)]


func _refresh_panels(delta: float, force: bool = false) -> void:
	var now := Time.get_ticks_msec()
	var changed := force or _console_dirty
	if not changed and now - _last_panel_ms < 100:
		return
	_last_panel_ms = now
	if changed or now - _last_status_ms >= 200:
		_last_status_ms = now
		_status_cache = _read_status()
		_status_lines = _status_cache.get("status_lines", [])
		_match_notes = notes.read_lines(4)
	_set_contexts()
	_console_dirty = false
	# SubViewports keep their own 5 Hz throttle unless we are in the dark
	# (force) where they are warmed once.
	if force or _fade_boards > 0.001:
		for b in boards:
			b.refresh(force)
	if force or _fade_console > 0.001:
		console.refresh(force)


func _come(delta: float) -> void:
	_fade_boards = move_toward(_fade_boards, 1.0 if boards_visible else 0.0, delta / 0.25)
	_fade_console = move_toward(_fade_console, 1.0 if console_visible else 0.0, delta / 0.25)
	for b in boards:
		b.visible = _fade_boards > 0.01
		b.set_opacity(_fade_boards)
	console.visible = _fade_console > 0.01
	console.set_opacity(_fade_console)


func _exit_tree() -> void:
	pass
