extends RefCounted
## Pure math checks: world_scale clamping, place(size, room_point, field_point),
## minimap tap-to-world mapping, board ray hits, two-hand scale, veil and
## comfort helpers, coach notes. No scene tree needed.


class Dummy extends Node3D:
	var height := 2.0
	var footprint := 1.5
	var kind := "unit"
	var owner_id := 0
	var type := "tank"


func run(t, _tree: SceneTree) -> void:
	_test_clamp(t)
	_test_place(t)
	_test_scale_controls(t)
	_test_minimap(t)
	_test_board_ray(t)
	_test_board_layout(t)
	_test_ray_and_pick(t)
	_test_comfort(t)
	_test_coach_notes(t)


func _test_clamp(t) -> void:
	t.section("world_scale clamp (Godot caps XR world_scale at 1000)")
	t.eq(XrTabletopMath.MAX_WORLD_SCALE, 1000.0, "ceiling is 1000")
	t.eq(XrTabletopMath.clamp_scale(5000.0), 1000.0, "5000 clamps to 1000")
	t.eq(XrTabletopMath.clamp_scale(1000.0), 1000.0, "1000 stays 1000")
	t.eq(XrTabletopMath.clamp_scale(1000.001), 1000.0, "1000.001 clamps to 1000")
	t.eq(XrTabletopMath.clamp_scale(0.0), XrTabletopMath.MIN_WORLD_SCALE, "zero clamps to minimum")
	t.eq(XrTabletopMath.clamp_scale(-12.0), XrTabletopMath.MIN_WORLD_SCALE, "negative clamps to minimum")
	t.eq(XrTabletopMath.clamp_scale(NAN), XrTabletopMath.MIN_WORLD_SCALE, "NaN falls to minimum")
	t.eq(XrTabletopMath.clamp_scale(INF), XrTabletopMath.MIN_WORLD_SCALE, "infinity falls to minimum")
	t.eq(XrTabletopMath.clamp_scale(31.5), 31.5, "in-range scale untouched")
	t.near(XrTabletopMath.table_scale(64, 64), 64.0 / 2.2, 0.0001, "64-tile map lays out 2.2 m wide")
	t.near(XrTabletopMath.table_scale(48, 96), 96.0 / 2.2, 0.0001, "table scale uses the longer axis")
	t.eq(XrTabletopMath.table_scale(99999, 1), 1000.0, "huge map still clamps at 1000")


func _test_place(t) -> void:
	t.section("place(size, room_point, field_point) math")
	var basis := (Basis(Vector3.UP, 0.7) * Basis(Vector3.RIGHT, 0.22)).orthonormalized()
	var room_point := Vector3(0.12, 1.34, -1.75)
	var field_point := Vector3(32.0, 0.0, 20.0)
	for size_ in [30.0, 1000.0, 2.5, 5000.0, -3.0]:
		var m := XrTabletopMath.place_mapping(size_, room_point, field_point, basis)
		t.check(float(m.scale) <= 1000.0 and float(m.scale) >= XrTabletopMath.MIN_WORLD_SCALE, "place clamps scale for %s" % str(size_))
		t.eq(float(m.scale), XrTabletopMath.clamp_scale(size_), "place scale = clamp(%s)" % str(size_))
		t.vec_near(XrTabletopMath.room_to_field(room_point, m.origin, m.scale, m.basis), field_point, 0.0001, "room_point maps to field_point at %s" % str(size_))
		t.vec_near(XrTabletopMath.field_to_room(field_point, m.origin, m.scale, m.basis), room_point, 0.0001, "field_point maps back to room_point at %s" % str(size_))
	# Round-trip a second room point through the same placement.
	var m := XrTabletopMath.place_mapping(40.0, room_point, field_point, basis)
	var other_room := Vector3(-0.3, 0.9, 0.4)
	var other_field := XrTabletopMath.room_to_field(other_room, m.origin, m.scale, m.basis)
	t.vec_near(XrTabletopMath.field_to_room(other_field, m.origin, m.scale, m.basis), other_room, 0.0001, "arbitrary room point round-trips")
	# scale_about holds the anchor field point still.
	var anchor_room := Vector3(0.05, 1.1, -1.4)
	var before := XrTabletopMath.room_to_field(anchor_room, m.origin, m.scale, m.basis)
	for size_ in [55.0, 12.0, 5000.0, -1.0]:
		var s := XrTabletopMath.scale_about(size_, anchor_room, m.origin, m.scale, m.basis)
		t.eq(float(s.scale), XrTabletopMath.clamp_scale(size_), "scale_about clamps to %s" % str(size_))
		t.vec_near(XrTabletopMath.room_to_field(anchor_room, s.origin, s.scale, s.basis), before, 0.0001, "scale_about keeps the anchor field point for %s" % str(size_))


func _test_scale_controls(t) -> void:
	t.section("scale controls: grips, two-hand draw, console steps")
	t.near(XrTabletopMath.two_hand_scale(6.0, 0.2, 30.0), 30.0, 0.0001, "field span / hand span")
	t.near(XrTabletopMath.two_hand_scale(6.0, 0.4, 30.0), 15.0, 0.0001, "drawing hands apart makes the battle larger (smaller units/m)")
	t.near(XrTabletopMath.two_hand_scale(6.0, 0.1, 30.0), 60.0, 0.0001, "bringing hands together makes it smaller")
	t.eq(XrTabletopMath.two_hand_scale(100000.0, 1.0, 30.0), 1000.0, "two-hand scale clamps at 1000")
	t.eq(XrTabletopMath.two_hand_scale(0.01, 1.0, 30.0), XrTabletopMath.MIN_WORLD_SCALE, "two-hand scale clamps at minimum")
	t.eq(XrTabletopMath.two_hand_scale(6.0, 0.02, 30.0), 30.0, "hands too close keep the fallback scale")
	# Single-hand move keeps the grabbed field point under the hand.
	var moved := XrTabletopMath.one_hand_placement(30.0, Vector3(0.2, 1.0, -0.4), Vector3(12.0, 0.0, 9.0), Basis.IDENTITY)
	t.eq(float(moved.scale), 30.0, "one-hand move keeps scale")
	t.vec_near(XrTabletopMath.room_to_field(Vector3(0.2, 1.0, -0.4), moved.origin, moved.scale, moved.basis), Vector3(12.0, 0.0, 9.0), 0.0001, "one hand holds its grabbed point")
	# Two-hand draw: both grabbed points stay under the hands, scale becomes 15.
	var grab0 := Vector3(10.0, 0.0, 10.0)
	var grab1 := Vector3(10.0, 0.0, 16.0)
	var h0 := Vector3(-0.2, 1.1, -0.3)
	var h1 := Vector3(0.2, 1.1, -0.3)
	var two := XrTabletopMath.two_hand_placement(grab0, grab1, h0, h1, Basis.IDENTITY, 30.0)
	t.near(float(two.scale), 6.0 / 0.4, 0.0001, "two-hand placement scale from current hand span")
	t.vec_near(XrTabletopMath.room_to_field(h0, two.origin, two.scale, two.basis), grab0, 0.001, "first grabbed field point stays under hand")
	t.vec_near(XrTabletopMath.room_to_field(h1, two.origin, two.scale, two.basis), grab1, 0.001, "second grabbed field point stays under hand")
	# Draw apart to twice the span (0.4 -> 0.8 m) -> half the scale.
	var h0b := Vector3(-0.4, 1.1, -0.3)
	var h1b := Vector3(0.4, 1.1, -0.3)
	var apart := XrTabletopMath.two_hand_placement(grab0, grab1, h0b, h1b, Basis.IDENTITY, 30.0)
	t.near(float(apart.scale), 7.5, 0.0001, "drawing apart to twice the span halves the scale")
	# Rotation about the up of the room follows the hands (0.2 m span -> scale 30).
	var rot := XrTabletopMath.two_hand_placement(Vector3(0, 0, 0), Vector3(0, 0, 6), Vector3(0.1, 0, 0), Vector3(-0.1, 0, 0), Basis.IDENTITY, 30.0)
	t.near(float(rot.scale), 30.0, 0.001, "rotating the hands keeps scale when the span is unchanged")
	t.vec_near(XrTabletopMath.room_to_field(Vector3(0.1, 0, 0), rot.origin, rot.scale, rot.basis), Vector3(0, 0, 0), 0.001, "rotated placement holds the first grab")
	t.vec_near(XrTabletopMath.room_to_field(Vector3(-0.1, 0, 0), rot.origin, rot.scale, rot.basis), Vector3(0, 0, 6), 0.001, "rotated placement holds the second grab")
	# Console buttons clamp through scale steps.
	var up := XrTabletopMath.clamp_scale(950.0 * XrTabletopMath.SCALE_STEP_UP)
	t.eq(up, 1000.0, "console + at the ceiling clamps at 1000")
	var down := XrTabletopMath.clamp_scale(3.0 * XrTabletopMath.SCALE_STEP_DOWN)
	t.eq(down, XrTabletopMath.MIN_WORLD_SCALE, "console − at the floor clamps at minimum")


func _test_minimap(t) -> void:
	t.section("minimap tap-to-world-point mapping")
	var region := XrTabletopMath.CONSOLE_MINIMAP_REGION
	var rect := XrTabletopMath.minimap_rect(region, 64.0, 64.0)
	t.near(rect.size.x, 392.0, 0.001, "square map fills the region height")
	t.near(rect.size.y, 392.0, 0.001, "square map side")
	t.near(rect.position.x + rect.size.x * 0.5, region.position.x + region.size.x * 0.5, 0.001, "square map centred in region")
	var px := rect.position + Vector2(0.25, 0.75) * rect.size
	var field: Variant = XrTabletopMath.minimap_px_to_field(px, rect, 64.0, 64.0)
	t.check(field is Vector3, "tap inside map gives a field point")
	if field is Vector3:
		t.vec_near(field, Vector3(16.0, 0.0, 48.0), 0.0001, "tap maps to the right tile")
		var back := XrTabletopMath.field_to_minimap_px(field, rect, 64.0, 64.0)
		t.vec2_near(back, px, 0.001, "field -> minimap pixel is the inverse")
	t.eq(XrTabletopMath.minimap_px_to_field(region.position, rect, 64.0, 64.0), null, "tap outside the fitted map rect is ignored")
	t.eq(XrTabletopMath.minimap_px_to_field(Vector2(900, 400), rect, 64.0, 64.0), null, "tap on the console panel is not the map")
	# Non-square map (aspect fitted, letterboxed).
	var rect2 := XrTabletopMath.minimap_rect(region, 96.0, 48.0)
	t.near(rect2.size.x, 432.0, 0.001, "wide map uses full region width")
	t.near(rect2.size.y, 216.0, 0.001, "wide map keeps 2:1 aspect")
	t.near(rect2.position.y + rect2.size.y * 0.5, region.position.y + region.size.y * 0.5, 0.001, "wide map centred vertically")
	var p2 := rect2.position + Vector2(0.5, 0.25) * rect2.size
	var f2: Variant = XrTabletopMath.minimap_px_to_field(p2, rect2, 96.0, 48.0)
	t.vec_near(f2, Vector3(48.0, 0.0, 12.0), 0.0001, "wide map tap maps with its own dimensions")
	# Console zones from pixels.
	var plus_center := XrTabletopMath.CONSOLE_BTN_PLUS.get_center()
	t.eq(XrTabletopMath.console_zone(plus_center, 64.0, 64.0).zone, "plus", "plus button zone")
	t.eq(XrTabletopMath.console_zone(XrTabletopMath.CONSOLE_BTN_MINUS.get_center(), 64.0, 64.0).zone, "minus", "minus button zone")
	t.eq(XrTabletopMath.console_zone(XrTabletopMath.CONSOLE_BTN_TABLE.get_center(), 64.0, 64.0).zone, "table", "table button zone")
	t.eq(XrTabletopMath.console_zone(XrTabletopMath.CONSOLE_NOTE_CHIPS[2].get_center(), 64.0, 64.0).zone, "chip", "note chip zone")
	t.eq(XrTabletopMath.console_zone(XrTabletopMath.CONSOLE_NOTE_CHIPS[2].get_center(), 64.0, 64.0).text, "Push now", "note chip text")
	t.eq(XrTabletopMath.console_zone(Vector2(60, 400), 64.0, 64.0).zone, "minimap", "map region zone")
	var zone := XrTabletopMath.console_zone(rect.position + Vector2(0.5, 0.5) * rect.size, 64.0, 64.0)
	t.eq(zone.zone, "minimap", "centre of map is minimap zone")
	t.vec_near(zone.field, Vector3(32.0, 0.0, 32.0), 0.05, "centre of map is map centre")


func _test_board_ray(t) -> void:
	t.section("ray to board quad and tap mapping")
	var board_xf := Transform3D(Basis.IDENTITY, Vector3(0.0, 1.2, -0.6))
	var quad := Vector2(0.84, 0.42)
	var px_size := Vector2i(1024, 512)
	var eye := Vector3(0.0, 1.6, 0.0)
	var target_px := Vector2(300.0, 180.0)
	var target_room := XrTabletopMath.board_target_room(Transform3D.IDENTITY, board_xf, target_px, px_size, quad)
	var dir := (target_room - eye).normalized()
	var hit := XrTabletopMath.ray_to_board(eye, dir, board_xf, quad, px_size)
	t.check(bool(hit.hit), "ray from the eyes hits the board")
	if bool(hit.hit):
		t.vec2_near(hit.px, target_px, 0.05, "hit pixel matches the aimed pixel")
		t.near(float(hit.distance), eye.distance_to(target_room), 0.001, "hit distance")
	t.check(bool(XrTabletopMath.ray_to_board(Vector3(0, 1.2, 0), Vector3(0, 0, -1), board_xf, quad, px_size).get("hit", false)), "ray straight ahead hits the board")
	t.eq(bool(XrTabletopMath.ray_to_board(Vector3(0, 1.6, 0), Vector3(1, 0, 0), board_xf, quad, px_size).hit), false, "ray outside quad misses")
	t.eq(bool(XrTabletopMath.ray_to_board(Vector3(0, 1.2, -1.0), Vector3(0, 0, 1), board_xf, quad, px_size).hit), false, "ray from behind the board misses")
	# A tap pixel -> console zone -> field point -> field -> pixel round trip.
	var px := Vector2(160.0, 260.0)
	var rect := XrTabletopMath.minimap_rect(XrTabletopMath.CONSOLE_MINIMAP_REGION, 64.0, 64.0)
	var zone := XrTabletopMath.console_zone(px, 64.0, 64.0)
	t.eq(zone.zone, "minimap", "pixel in map region is a minimap tap")
	t.vec_near(zone.field, XrTabletopMath.minimap_px_to_field(px, rect, 64.0, 64.0), 0.0001, "zone field matches minimap mapping")
	# Ray aimed at that pixel from a hand yields the same zone and field.
	var aim_room := XrTabletopMath.board_target_room(Transform3D.IDENTITY, board_xf, px, px_size, quad)
	var hand_origin := Vector3(0.22, 1.15, -0.35)
	var hdir := (aim_room - hand_origin).normalized()
	var hhit := XrTabletopMath.ray_to_board(hand_origin, hdir, board_xf, quad, px_size)
	t.check(bool(hhit.hit), "hand ray hits the console")
	t.eq(XrTabletopMath.console_zone(hhit.px, 64.0, 64.0).zone, "minimap", "hand hit pixel lands in map")
	t.vec_near(XrTabletopMath.console_zone(hhit.px, 64.0, 64.0).field, zone.field, 0.05, "hand tap maps to the same field point")


func _test_board_layout(t) -> void:
	t.section("summoned board layout (not head-locked)")
	var eye_high := 1.65
	var sizes := [Vector2(XrTabletopMath.STATUS_PX) * XrTabletopMath.BOARD_METRE, Vector2(XrTabletopMath.COACH_PX) * XrTabletopMath.BOARD_METRE]
	var xfs := XrTabletopMath.board_transforms(eye_high, sizes)
	t.eq(xfs.size(), 2, "two below-eye boards")
	var eye := Vector3(0, eye_high, 0)
	for i in xfs.size():
		var xf: Transform3D = xfs[i]
		t.near(xf.origin.distance_to(eye), XrTabletopMath.BOARDS_AT, 0.001, "board %d is 86 cm from the eyes" % i)
		t.check(xf.origin.y < eye.y - 0.2, "board %d is below eye level" % i)
		var toward := (eye - xf.origin).normalized()
		t.check(xf.basis.z.normalized().dot(toward) > 0.95, "board %d faces the eyes" % i)
	t.check((xfs[0].origin.x) * (xfs[1].origin.x) < 0.0, "boards sit on either side of centre")
	var con := XrTabletopMath.console_transform(eye_high)
	t.near(con.origin.y, eye_high - XrTabletopMath.CONSOLE_BELOW_EYES, 0.001, "console at waist height below the eyes")
	t.near(con.origin.z, -XrTabletopMath.CONSOLE_AT, 0.001, "console in front")
	t.check(con.basis.z.normalized().dot((eye - con.origin).normalized()) > 0.7, "console is tilted up toward the eyes")


func _test_ray_and_pick(t) -> void:
	t.section("ground ray and entity pick")
	var g: Variant = XrTabletopMath.ray_to_ground(Vector3(5, 10, 5), Vector3(0, -1, 0))
	t.vec_near(g, Vector3(5, 0, 5), 0.0001, "down ray hits ground")
	t.eq(XrTabletopMath.ray_to_ground(Vector3(5, 10, 5), Vector3(0, 1, 0)), null, "up ray misses ground")
	t.eq(XrTabletopMath.ray_to_ground(Vector3(5, 10, 5), Vector3(1, 0, 0)), null, "horizontal ray misses ground")
	var a := Dummy.new()
	a.position = Vector3(10, 0, 10)
	var b := Dummy.new()
	b.position = Vector3(16, 0, 10)
	var visuals := {1: a, 2: b}
	var from := Vector3(10, 8, 20)
	var way := (Vector3(10, 1, 10) - from).normalized()
	t.eq(XrTabletopMath.pick_entity(from, way, visuals), a, "ray picks the entity it points at")
	var miss := (Vector3(30, 0, 30) - from).normalized()
	t.eq(XrTabletopMath.pick_entity(from, miss, visuals), null, "ray away from entities picks nothing")
	a.free()
	b.free()
	t.eq(XrTabletopMath.pick_entity(Vector3.ZERO, Vector3(0, 0, -1), null), null, "no world picks nothing")


func _test_comfort(t) -> void:
	t.section("veil, sticks, blink")
	t.eq(XrTabletopMath.veil_edge(0.0, 0.0), 0.0, "veil open at rest")
	t.check(XrTabletopMath.veil_edge(1.8, 0.0) > 0.1, "veil closes while flying")
	t.eq(XrTabletopMath.veil_edge(0.3, 0.0), 0.0, "slow drift stays open")
	t.check(XrTabletopMath.veil_edge(0.0, 0.5) > 0.1, "veil closes while turning")
	t.eq(XrTabletopMath.veil_edge(0.0, 0.02), 0.0, "tiny turn stays open")
	t.check(XrTabletopMath.veil_edge(1.0, 0.3, "strong") >= XrTabletopMath.veil_edge(1.0, 0.3, "soft"), "strong mode is stronger")
	t.eq(XrTabletopMath.veil_edge(2.0, 1.0, "off"), 0.0, "veil off stays open")
	var edge := XrTabletopMath.veil_step(0.0, 0.8, 0.1)
	t.near(edge, 0.3, 0.0001, "veil closes over time")
	t.eq(XrTabletopMath.veil_step(1.0, 0.0, 1.0), 0.0, "veil opens fully")
	t.eq(XrTabletopMath.turn_want(Vector2(0.1, 0.0)), Vector2.ZERO, "turn deadzone")
	var full := XrTabletopMath.turn_want(Vector2(1, 0))
	t.near(full.length(), XrTabletopMath.TURN_SPEED, 0.001, "full stick reaches max turn rate")
	var both := XrTabletopMath.turn_want(Vector2(0.7, 0.7))
	t.check(both.x > 0.0 and both.y > 0.0, "both axes turn")
	var flipped := XrTabletopMath.turn_want(Vector2(0, 1), -1.0)
	t.check(flipped.y < 0.0, "--look=flip flips the vertical axis")
	var stepped := XrTabletopMath.turn_want(Vector2(1, 0), 1.0, 30.0, false)
	t.near(stepped.x, deg_to_rad(30.0), 0.0001, "step turning uses the step angle")
	t.eq(XrTabletopMath.turn_want(Vector2(1, 0), 1.0, 30.0, true), Vector2.ZERO, "step turning latches until release")
	var soft := XrTabletopMath.soften_turn(Vector2.ZERO, full, 1.0 / 60.0)
	t.check(soft.length() > 0.0 and soft.length() < full.length(), "turn starts softly")
	for i in 120:
		soft = XrTabletopMath.soften_turn(soft, full, 1.0 / 60.0)
	t.near(soft.length(), full.length(), 0.01, "turn reaches full speed softly")
	for i in 120:
		soft = XrTabletopMath.soften_turn(soft, Vector2.ZERO, 1.0 / 60.0)
	t.eq(soft, Vector2.ZERO, "turn comes to rest")
	var fly_fwd := XrTabletopMath.fly_want(Basis.IDENTITY, Vector2(0, 1))
	t.vec_near(fly_fwd, Vector3(0, 0, -1) * XrTabletopMath.STICK_SPEED, 0.001, "left stick forward flies forward")
	var fly_side := XrTabletopMath.fly_want(Basis.IDENTITY, Vector2(1, 0))
	t.vec_near(fly_side, Vector3(1, 0, 0) * XrTabletopMath.STICK_SPEED, 0.001, "left stick right flies right")
	t.eq(XrTabletopMath.fly_want(Basis.IDENTITY, Vector2.ZERO), Vector3.ZERO, "left stick centred rests")
	t.near(XrTabletopMath.blink_dark(-1.0), 0.0, 0.0001, "no blink: light")
	t.near(XrTabletopMath.blink_dark(0.0), 0.0, 0.0001, "blink begins light")
	t.near(XrTabletopMath.blink_dark(XrTabletopMath.BLINK_IN * 0.5), 0.5, 0.0001, "blink darkens in")
	t.near(XrTabletopMath.blink_dark(XrTabletopMath.BLINK_IN), 1.0, 0.0001, "blink is fully dark at the change")
	t.near(XrTabletopMath.blink_dark(XrTabletopMath.BLINK_IN + XrTabletopMath.BLINK_OUT * 0.5), 0.5, 0.0001, "blink lightens out")
	t.near(XrTabletopMath.blink_dark(XrTabletopMath.BLINK_IN + XrTabletopMath.BLINK_OUT + 0.001), 0.0, 0.0001, "blink ends light")
	t.check(XrTabletopMath.ACTIONS.fly.hand == 0 and XrTabletopMath.ACTIONS.turn.hand == 1, "left flies, right turns")
	t.eq(XrTabletopMath.ACTIONS.table.input, "by_button", "B toggles the whole field")
	t.eq(XrTabletopMath.ACTIONS.go.input, "trigger", "trigger jumps")


func _test_coach_notes(t) -> void:
	t.section("coach notes model")
	var sent: Array = []
	var note := XrCoachNotes.new()
	note.send_cb = func(text: String) -> Dictionary:
		sent.append(text)
		return {"ok": true}
	note.read_cb = func() -> Array: return ["one", "two", "three", "four", "five"]
	var r := note.send("  Scout the flanks  ", 100)
	t.check(bool(r.get("ok", false)), "send succeeds with a sink")
	t.eq(sent, ["Scout the flanks"], "note text trimmed and passed to sink")
	t.eq(note.notes.size(), 1, "note kept in log")
	t.eq(note.notes[0].status, "sent", "status sent")
	note.send("x".repeat(400), 120)
	t.eq(str(note.notes[1].text).length(), XrCoachNotes.MAX_CHARS, "long note trimmed to 200 chars")
	var empty := note.send("   ", 130)
	t.eq(bool(empty.get("ok", true)), false, "empty note rejected")
	var lines := note.recent(3)
	t.eq(lines.size(), 2, "recent note lines")
	t.check(lines[1].contains("xxxxxxxx"), "newest note last")
	var read := note.read_lines(3)
	t.eq(read.size(), 3, "read_lines respects its limit")
	t.eq(read[0], "one", "read_lines passes through match notes")
	var failing := XrCoachNotes.new()
	failing.send_cb = func(_t: String) -> Dictionary: return {"ok": false, "error": "no_coached_seat"}
	failing.send("Push now", 5)
	t.check(failing.notes[0].status.contains("no_coached_seat"), "failed send kept with reason")
	for i in 20:
		note.send("note %d" % i, i)
	t.eq(note.notes.size(), XrCoachNotes.MAX_NOTES, "old notes trimmed from the log")
