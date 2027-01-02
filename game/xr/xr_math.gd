class_name XrTabletopMath
extends RefCounted
## Pure tabletop observer math for the VR slice (docs/vr-observer.md).
##
## The pattern comes from Degrees of Freedom (game/headset/headset.gd, look.gd,
## board.gd, veil.gd): a person stands on a level deck and never moves; the
## battle field is placed around them in room metres. `world_scale` is field
## units (here: one map tile of WorldView) per metre, and `place(size,
## room_point, field_point)` puts the field on the room:
##
##   origin = field_point - basis * room_point * world_scale
##   in_field(room) = origin + basis * room * world_scale
##
## Godot caps `XROrigin3D.world_scale` at 1000; larger fields stand farther back
## instead of asking for a bigger scale. Every function here is static, has no
## scene-tree dependency and is covered by game/xr/tests.

const MAX_WORLD_SCALE := 1000.0      ## Godot's XROrigin3D.world_scale ceiling
const MIN_WORLD_SCALE := 2.5
const DEFAULT_WORLD_SCALE := 29.0
const TABLE_SPAN_M := 2.2            ## how wide the whole field lies on the table
const TABLE_AHEAD_M := 1.75
const TABLE_HEIGHT_DROP := 0.30      ## table centre below the eyes
const DETAIL_SCALE := 6.0            ## a jump lands close enough to read units and buildings
const REACH_AT := 2.0                ## metres ahead where a jumped-to point stands
const REACH_DROP := 0.35
const JUMP_PICK_RADIUS := 1.2        ## field units around an entity's centre that count as pointed at
const BOARDS_AT := 0.86              ## metres from the eyes to each below-eye board (DoF)
const BOARDS_UNDER_DEG := 20.5
const BOARDS_BESIDE_DEG := 22.0      ## yaw of each of the two boards either side of centre
const CONSOLE_AT := 0.52             ## metres ahead to the waist-level console
const CONSOLE_BELOW_EYES := 0.42
const CONSOLE_TILT_DEG := 34.0
const DOUBLE_S := 0.32               ## double-trigger window, as with a mouse
const SAME_AT_DEG := 8.0             ## the hand may move this much between the two pulls
const BLINK_IN := 0.10
const BLINK_OUT := 0.22
const STICK_SPEED := 1.8             ## metres a second at full left stick
const TURN_SPEED := deg_to_rad(95.0) ## right stick, both axes, at most
const TURN_SOFT_S := 0.11
const STANDS_S := 0.35               ## head calm and upright before the deck is set up
const STANDS_MOST_S := 3.0
const DARK_FRAMES := 8               ## pictures in the dark for rehearsal (Stage.rehearse)
const STICK_DEADZONE := 0.15
const STICK_GRAB_DEADZONE := 0.25
const TRIGGER_DOWN := 0.5
const TRIGGER_UP := 0.35
const SCALE_STEP_UP := 1.25
const SCALE_STEP_DOWN := 0.8
const SCALE_MIN_SPAN := 0.06         ## hands closer than this give no scale (two-hand gesture)
const MINIMAP_FINE := 4              ## pixels per tile when the terrain texture is made

## Controls, in one table: the labels and the rig both read it (DoF controls.gd).
const ACTIONS := {
	"fly": {"hand": 0, "input": "primary"},
	"boards": {"hand": 0, "input": "primary_click"},
	"turn": {"hand": 1, "input": "primary"},
	"console": {"hand": 1, "input": "primary_click"},
	"table": {"hand": 1, "input": "by_button"},
	"hold": {"hand": -1, "input": "grip"},
	"go": {"hand": -1, "input": "trigger"},
}

## The waist console's logical layout (1024 x 512), shared by the painter and
## the tap/aim hit test. A board board is drawn at FINE x these pixels.
const CONSOLE_PX := Vector2i(1024, 512)
const CONSOLE_QUAD_M := Vector2(0.84, 0.42)
const CONSOLE_MINIMAP_REGION := Rect2(24, 88, 432, 392)
const CONSOLE_BTN_MINUS := Rect2(480, 88, 120, 56)
const CONSOLE_BTN_PLUS := Rect2(608, 88, 120, 56)
const CONSOLE_BTN_TABLE := Rect2(736, 88, 140, 56)
const CONSOLE_NOTES_READ := Rect2(480, 164, 500, 170)
const CONSOLE_NOTE_CHIPS := [
	Rect2(480, 348, 242, 56), Rect2(730, 348, 242, 56),
	Rect2(480, 412, 242, 56), Rect2(730, 412, 242, 56),
]
const NOTE_CHIP_TEXTS := ["Scout the flanks", "Hold the centre", "Push now", "Regroup"]
const STATUS_PX := Vector2i(480, 300)
const COACH_PX := Vector2i(380, 300)
const BOARD_METRE := 0.00125         ## world metres per logical pixel of a board (DoF board.gd)
const BOARD_FINE := 2                ## drawn this much finer, for the lenses


## Clamp a requested world scale to what Godot's XROrigin3D can hold. Bad
## values (NaN, infinity) fall to the minimum rather than propagating.
static func clamp_scale(size_: float) -> float:
	if not is_finite(size_):
		return MIN_WORLD_SCALE
	return clampf(size_, MIN_WORLD_SCALE, MAX_WORLD_SCALE)


## The scale that lays the whole map out TABLE_SPAN_M wide on the table.
static func table_scale(map_w: float, map_h: float) -> float:
	return clamp_scale(maxf(map_w, map_h) / TABLE_SPAN_M)


static func _unit(basis: Basis) -> Basis:
	return basis.orthonormalized()


## Room metres -> field units, the inverse of place().
static func room_to_field(room_point: Vector3, origin: Vector3, scale: float, basis: Basis = Basis.IDENTITY) -> Vector3:
	return origin + _unit(basis) * room_point * scale


## Field units -> room metres.
static func field_to_room(field_point: Vector3, origin: Vector3, scale: float, basis: Basis = Basis.IDENTITY) -> Vector3:
	if absf(scale) < 0.000001:
		return Vector3.ZERO
	return _unit(basis).inverse() * (field_point - origin) / scale


## The origin that makes room_point land on field_point at scale (clamped).
static func place_origin(size_: float, room_point: Vector3, field_point: Vector3, basis: Basis = Basis.IDENTITY) -> Vector3:
	var s := clamp_scale(size_)
	return field_point - _unit(basis) * room_point * s


## Everything place(size, room_point, field_point) writes on an XROrigin3D.
static func place_mapping(size_: float, room_point: Vector3, field_point: Vector3, basis: Basis = Basis.IDENTITY) -> Dictionary:
	var s := clamp_scale(size_)
	return {"scale": s, "origin": place_origin(s, room_point, field_point, basis), "basis": _unit(basis)}


## Rescale about a room anchor: whatever field point lies at anchor_room stays
## there. Used by the console's scale buttons so zooming does not slide the
## battlefield sideways.
static func scale_about(new_size: float, anchor_room: Vector3, origin: Vector3, scale: float, basis: Basis = Basis.IDENTITY) -> Dictionary:
	var anchored := room_to_field(anchor_room, origin, scale, basis)
	return place_mapping(new_size, anchor_room, anchored, basis)


## Two hands holding two points: the distance between the held field points
## over the current hand distance gives the new scale (DoF _take_hold). A hand
## span under SCALE_MIN_SPAN keeps the fallback scale.
static func two_hand_scale(field_span: float, room_span: float, fallback: float) -> float:
	if room_span < SCALE_MIN_SPAN or not is_finite(field_span) or not is_finite(room_span):
		return clamp_scale(fallback)
	return clamp_scale(field_span / room_span)


## Full two-hand transform: rotation about the up of the room, scale, and
## translation so the midpoint of the held field points stays between the hands.
static func two_hand_placement(grab0: Vector3, grab1: Vector3, hand0: Vector3, hand1: Vector3, basis: Basis, current_scale: float) -> Dictionary:
	var b := _unit(basis)
	var held := b.inverse() * (grab1 - grab0)
	var is_ := hand1 - hand0
	var new_basis := b
	if Vector2(held.x, held.z).length() > 0.05 * maxf(current_scale, 1.0) and Vector2(is_.x, is_.z).length() > 0.05:
		var angle := atan2(held.x, held.z) - atan2(is_.x, is_.z)
		new_basis = (b * Basis(Vector3.UP, angle)).orthonormalized()
	var new_scale := two_hand_scale(held.length(), is_.length(), current_scale)
	var room_mid := (hand0 + hand1) * 0.5
	var field_mid := (grab0 + grab1) * 0.5
	return {"scale": new_scale, "basis": new_basis, "origin": place_origin(new_scale, room_mid, field_mid, new_basis)}


## One hand holding a field point: move the field with the hand, keep scale.
static func one_hand_placement(scale_: float, hand_room: Vector3, grab_field: Vector3, basis: Basis) -> Dictionary:
	return {"scale": clamp_scale(scale_), "origin": place_origin(scale_, hand_room, grab_field, basis), "basis": _unit(basis)}


## The level direction the eyes face, in room metres (DoF ahead()).
static func ahead_of(eye: Transform3D) -> Vector3:
	var b := eye.basis
	var f := -b.z
	if Vector2(f.x, f.z).length() < 0.15:       # looking at the floor or straight up
		f = b.y * -signf(f.y)
	return Vector3(f.x, 0.0, f.z).normalized()


## A ray in field units against the ground plane (y = 0). null if it does not
## reach the ground ahead of the ray.
static func ray_to_ground(field_origin: Vector3, field_dir: Vector3) -> Variant:
	if absf(field_dir.y) < 0.00001:
		return null
	var t := -field_origin.y / field_dir.y
	if t <= 0.0:
		return null
	var hit := field_origin + field_dir * t
	return Vector3(hit.x, 0.0, hit.z)


## Nearest visual entity within JUMP_PICK_RADIUS of the field ray, or null.
## `visuals` is WorldView.visuals (id -> EntityVisual) or any array of objects
## with `position` and optional `footprint` / `height`.
static func pick_entity(field_origin: Vector3, field_dir: Vector3, visuals: Variant) -> Variant:
	if visuals == null:
		return null
	var values: Array = visuals.values() if visuals is Dictionary else visuals
	var best: Variant = null
	var best_t := INF
	var best_slack := INF
	for v in values:
		if v == null or not (v is Node3D):
			continue
		var pos: Vector3 = (v as Node3D).position
		if v.get("drift") != null:
			pos += Vector3((v.drift as Vector2).x, 0.0, (v.drift as Vector2).y)
		var height := float(v.get("height")) if v.get("height") != null else 1.0
		var center := pos + Vector3(0.0, clampf(height * 0.45, 0.15, 2.0), 0.0)
		var to := center - field_origin
		var along := to.dot(field_dir)
		if along <= 0.0:
			continue
		var perp := (to - field_dir * along).length()
		var radius := clampf(float(v.get("footprint")) if v.get("footprint") != null else 1.0, 0.6, 4.0) * 0.6 + JUMP_PICK_RADIUS * 0.5
		var slack := perp - radius
		if slack <= 0.0 and (along < best_t - 0.001 or (absf(along - best_t) <= 0.001 and slack < best_slack)):
			best = v
			best_t = along
			best_slack = slack
	return best


## Vignette target from DoF veil.gd: edges close only while flying or turning.
static func veil_edge(speed: float, turning: float, mode: String = "soft") -> float:
	match mode:
		"soft":
			return maxf(smoothstep(0.5, 3.0, speed) * 0.85, smoothstep(0.05, 0.8, turning) * 0.7)
		"strong":
			return maxf(smoothstep(0.1, 1.5, speed), smoothstep(0.02, 0.4, turning))
	return 0.0


static func veil_step(edge: float, want: float, delta: float) -> float:
	return move_toward(edge, want, delta * 3.0)


## Right stick -> turn rate in radians a second, both axes, with a soft start
## and stop (DoF _turn_by_stick). `up` flips the look axis.
static func turn_want(stick: Vector2, up: float = 1.0, turn_step: float = -1.0, latched: bool = false) -> Vector2:
	if turn_step >= 0.0:
		if stick.length() > 0.7 and not latched:
			var step := deg_to_rad(turn_step)
			return Vector2(signf(stick.x) * step if absf(stick.x) > absf(stick.y) else 0.0,
				signf(stick.y) * step * up if absf(stick.y) >= absf(stick.x) else 0.0)
		return Vector2.ZERO
	if stick.length() <= STICK_DEADZONE or latched:
		return Vector2.ZERO
	var push := (stick.length() - STICK_DEADZONE) / (1.0 - STICK_DEADZONE)
	var want := stick.normalized() * pow(minf(push, 1.0), 1.6) * TURN_SPEED
	want.y *= up
	return want


## Soften the turn rate toward `want` over dt (exponential, frame-rate independent).
static func soften_turn(current: Vector2, want: Vector2, delta: float) -> Vector2:
	var next := current.lerp(want, 1.0 - exp(-delta / TURN_SOFT_S))
	if want == Vector2.ZERO and next.length() < 0.005:
		return Vector2.ZERO
	return next


## Left stick -> flight velocity in room metres a second, in the room's frame
## (DoF _fly). The stick moves the battle in the direction the left hand points.
static func fly_want(hand_basis: Basis, stick: Vector2) -> Vector3:
	if stick.length() <= STICK_DEADZONE:
		return Vector3.ZERO
	var b := hand_basis.orthonormalized()
	var side := Vector3(b.x.x, 0.0, b.x.z).normalized()
	if side.length() < 0.5:
		side = Vector3.RIGHT
	return (-b.z * stick.y + side * stick.x) * STICK_SPEED * stick.length()


## The soft velocity ramp while flying.
static func soften_go(current: Vector3, want: Vector3, delta: float) -> Vector3:
	var next := current.lerp(want, 1.0 - exp(-delta * 14.0))
	if want == Vector3.ZERO and next.length() < 0.02:
		return Vector3.ZERO
	return next


## Blink dark level from its timer (DoF advance()).
static func blink_dark(blink: float) -> float:
	if blink < 0.0:
		return 0.0
	if blink <= BLINK_IN:
		return clampf(blink / BLINK_IN, 0.0, 1.0)
	return clampf(1.0 - (blink - BLINK_IN) / BLINK_OUT, 0.0, 1.0)


## Pose of each below-eye board in desk space, from DoF _hang(): equally far
## from the eyes (BOARDS_AT), facing them, below the battle. The two boards sit
## either side of centre; the waist console is separate.
static func board_transforms(eyes_high: float, quad_sizes_m: Array) -> Array:
	var eye := Vector3(0.0, eyes_high, 0.0)
	var out: Array = []
	var count := quad_sizes_m.size()
	for i in count:
		var q: Vector2 = quad_sizes_m[i]
		var under := deg_to_rad(BOARDS_UNDER_DEG) + asin(q.y * 0.5 / BOARDS_AT)
		var yaw := deg_to_rad(BOARDS_BESIDE_DEG * (1.0 - 2.0 * float(i) / maxf(count - 1, 1))) if count > 1 else 0.0
		var way := Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, -under)
		out.append(Transform3D(way, eye + way * Vector3(0.0, 0.0, -BOARDS_AT)))
	return out


## Pose of the waist-level minimap + console in desk space. It floats below
## the eyes and in front, tilted up toward them; it is a child of the desk,
## not of the camera, so it is never head-locked.
static func console_transform(eyes_high: float) -> Transform3D:
	var tilt := Basis(Vector3.RIGHT, -deg_to_rad(CONSOLE_TILT_DEG))
	return Transform3D(tilt, Vector3(0.0, eyes_high - CONSOLE_BELOW_EYES, -CONSOLE_AT))


## Logical pixel rectangle of the map inside a console's minimap region,
## aspect-fitted and centred.
static func minimap_rect(region: Rect2, map_w: float, map_h: float) -> Rect2:
	if map_w <= 0.0 or map_h <= 0.0:
		return Rect2()
	var s := minf(region.size.x / map_w, region.size.y / map_h)
	var fitted := Vector2(map_w, map_h) * s
	return Rect2(region.position + (region.size - fitted) * 0.5, fitted)


## Tap/pointer pixel on the console -> field point on the ground, or null if
## outside the mapped rectangle.
static func minimap_px_to_field(px: Vector2, rect: Rect2, map_w: float, map_h: float) -> Variant:
	if rect.size.x <= 0.0 or rect.size.y <= 0.0 or not rect.has_point(px):
		return null
	var u := (px.x - rect.position.x) / rect.size.x
	var v := (px.y - rect.position.y) / rect.size.y
	return Vector3(clampf(u, 0.0, 1.0) * map_w, 0.0, clampf(v, 0.0, 1.0) * map_h)


## The inverse: a field point -> logical pixel on the console minimap.
static func field_to_minimap_px(field_point: Vector3, rect: Rect2, map_w: float, map_h: float) -> Vector2:
	if map_w <= 0.0 or map_h <= 0.0:
		return rect.position
	return Vector2(rect.position.x + clampf(field_point.x / map_w, 0.0, 1.0) * rect.size.x,
		rect.position.y + clampf(field_point.z / map_h, 0.0, 1.0) * rect.size.y)


## Which console control a logical pixel of the board is on, and for the map
## the field point the tap means. Used by hover and click.
static func console_zone(px: Vector2, map_w: float, map_h: float) -> Dictionary:
	var rect := minimap_rect(CONSOLE_MINIMAP_REGION, map_w, map_h)
	if rect.has_point(px):
		var field: Variant = minimap_px_to_field(px, rect, map_w, map_h)
		return {"zone": "minimap", "field": field, "px": px}
	if CONSOLE_BTN_MINUS.has_point(px):
		return {"zone": "minus", "px": px}
	if CONSOLE_BTN_PLUS.has_point(px):
		return {"zone": "plus", "px": px}
	if CONSOLE_BTN_TABLE.has_point(px):
		return {"zone": "table", "px": px}
	for i in CONSOLE_NOTE_CHIPS.size():
		if (CONSOLE_NOTE_CHIPS[i] as Rect2).has_point(px):
			return {"zone": "chip", "index": i, "text": NOTE_CHIP_TEXTS[i], "px": px}
	if CONSOLE_NOTES_READ.has_point(px):
		return {"zone": "notes", "px": px}
	return {"zone": "console", "px": px}


## Board-local logical pixel <-> metres in the board's XY plane (Godot QuadMesh:
## UV (0,0) at top-left, +X right, +Y up).
static func local_px_to_m(px: Vector2, px_size: Vector2i, quad_m: Vector2) -> Vector2:
	return Vector2((px.x / maxf(px_size.x, 1) - 0.5) * quad_m.x, (0.5 - px.y / maxf(px_size.y, 1)) * quad_m.y)


static func local_m_to_px(local: Vector2, px_size: Vector2i, quad_m: Vector2) -> Vector2:
	return Vector2((local.x / maxf(quad_m.x, 0.0001) + 0.5) * px_size.x, (0.5 - local.y / maxf(quad_m.y, 0.0001)) * px_size.y)


static func local_px_to_uv(px: Vector2, px_size: Vector2i) -> Vector2:
	return Vector2(px.x / maxf(px_size.x, 1), px.y / maxf(px_size.y, 1))


## Room-space ray against a board quad (room transform, plane XY, +Z faces
## the viewer). Returns {"hit", "local", "px", "uv", "distance"}.
static func ray_to_board(origin: Vector3, dir: Vector3, board_xf: Transform3D, quad_m: Vector2, px_size: Vector2i) -> Dictionary:
	if dir.length_squared() < 0.0000001:
		return {"hit": false}
	var inv := board_xf.affine_inverse()
	var o := inv * origin
	var d := inv.basis * dir
	# Front of the board only: the viewer stands on the +Z side and looks -Z.
	if o.z <= 0.0 or d.z >= -0.000001:
		return {"hit": false}
	var t := -o.z / d.z
	if t <= 0.0:
		return {"hit": false}
	var local3 := o + d * t
	var half := quad_m * 0.5
	if absf(local3.x) > half.x or absf(local3.y) > half.y:
		return {"hit": false}
	var local2 := Vector2(local3.x, local3.y)
	var px := local_m_to_px(local2, px_size, quad_m)
	return {"hit": true, "local": local2, "px": px, "uv": local_px_to_uv(px, px_size), "distance": t * dir.length()}


## A board's room-space transform: desk and board are laid out in room metres
## and only the room node itself is scaled by world_scale. `desk_xf` and
## `board_local` are exactly what the rig stores.
static func board_room_transform(desk_xf: Transform3D, board_local: Transform3D) -> Transform3D:
	return desk_xf * board_local


## Room-space target a hand must aim at to hit a logical pixel of a board.
static func board_target_room(desk_xf: Transform3D, board_local: Transform3D, px: Vector2, px_size: Vector2i, quad_m: Vector2) -> Vector3:
	var m := local_px_to_m(px, px_size, quad_m)
	return (desk_xf * board_local * Vector3(m.x, m.y, 0.0))
