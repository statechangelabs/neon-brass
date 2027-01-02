extends RefCounted
## Integration checks of XrObserverRig driven through real XRServer trackers
## (XrFakeHeadset) with fixed 1/60 s steps, no OpenXR runtime and no window.

const DT := 1.0 / 60.0


class RigEnv:
	var tree: SceneTree
	var fake: XrFakeHeadset
	var rig: XrObserverRig

	func close() -> void:
		if rig != null and is_instance_valid(rig):
			if rig.get_parent() != null:
				rig.get_parent().remove_child(rig)
			rig.free()
		rig = null
		if fake != null and is_instance_valid(fake):
			fake.uninstall()
			if fake.get_parent() != null:
				fake.get_parent().remove_child(fake)
			fake.free()
		fake = null


func _setup(tree: SceneTree, cfg: Dictionary = {}) -> RigEnv:
	var env := RigEnv.new()
	env.tree = tree
	var fake := XrFakeHeadset.new()
	env.fake = fake
	tree.root.add_child(fake)
	fake.install()
	var rig := XrObserverRig.new()
	rig.auto_process = false
	env.rig = rig
	tree.root.add_child(rig)
	rig.start(cfg)
	return env


func _advance(rig: XrObserverRig, n: int, dt: float = DT) -> void:
	for i in n:
		rig.advance(dt)


func _begin(env: RigEnv, max_frames: int = 240) -> void:
	for i in max_frames:
		env.rig.advance(DT)
		if env.rig._began and env.rig._dark_first == 0 and env.rig._blink < 0.0 and env.rig.veil.dark <= 0.001:
			break
	_advance(env.rig, 3)


func _tap_button(env: RigEnv, h: int, input: String) -> void:
	env.fake.press(h, input, true)
	env.rig.advance(DT)
	env.fake.press(h, input, false)
	env.rig.advance(DT)


func _pull_trigger(env: RigEnv, h: int) -> void:
	env.fake.trigger(h, 0.8)
	env.rig.advance(DT)
	env.fake.trigger(h, 0.0)
	env.rig.advance(DT)


func _run_blink(env: RigEnv, max_frames: int = 80) -> void:
	for i in max_frames:
		env.rig.advance(DT)
		if env.rig._blink < 0.0:
			break
	_advance(env.rig, 2)


func _descendant_of(node: Node, ancestor: Node) -> bool:
	var p := node.get_parent()
	while p != null:
		if p == ancestor:
			return true
		p = p.get_parent()
	return false


func _basis_angle(a: Basis, b: Basis) -> float:
	return a.orthonormalized().get_rotation_quaternion().angle_to(b.orthonormalized().get_rotation_quaternion())


func _aim_console(env: RigEnv, h: int, px: Vector2) -> void:
	var rig := env.rig
	var target := XrTabletopMath.board_target_room(rig.desk.transform, rig.console.transform, px, rig.console.px_size, rig.console.quad_m)
	env.fake.aim_hand_at_room(h, target)


func run(t, tree: SceneTree) -> void:
	_test_startup_and_boards(t, tree)
	_test_place_on_rig(t, tree)
	_test_grip_on_rig(t, tree)
	_test_double_trigger_and_blink(t, tree)
	_test_table_toggle(t, tree)
	_test_veil_and_sticks(t, tree)
	_test_console(t, tree)


func _test_startup_and_boards(t, tree: SceneTree) -> void:
	t.section("rig: dark wait, rehearsal, place, boards and console are world-locked")
	var events: Array = []
	var rehearse_cb := func(on: bool) -> void:
		events.append(on)
	var cfg := {"rehearse": rehearse_cb}
	var env := _setup(tree, cfg)
	var rig := env.rig
	t.eq(rig._began, false, "starts before the deck is set")
	t.eq(rig.desk.visible, false, "deck hidden in the dark")
	_advance(rig, 3)
	t.eq(rig._began, false, "still dark while calmer frames are counted")
	t.eq(rig.veil.dark, 1.0, "veil dark before first light")
	t.eq(events.size() >= 1 and events[0] == true, true, "rehearsal begins in the dark")
	_begin(env)
	t.eq(rig._began, true, "observer begins once head is calm and upright")
	t.eq(rig.desk.visible, true, "deck visible at first light")
	t.eq(rig.at_table, true, "starts at the whole-field table")
	t.near(rig.world_scale, XrTabletopMath.table_scale(64, 64), 0.001, "table scale from map size")
	t.check(events.has(true) and events.has(false), "rehearsal runs then restores")
	t.eq(events[0], true, "rehearsal true first")
	t.eq(events[events.size() - 1], false, "rehearsal restored in the dark")
	t.eq(rig.veil.dark <= 0.001, true, "first light after the blink")
	t.eq(rig.veil.visible, false, "veil hidden at rest")
	t.eq(rig.veil.edge, 0.0, "veil open at rest")
	# The table maps the map centre ahead of the eyes.
	var table_room := rig.head() + rig.ahead() * XrTabletopMath.TABLE_AHEAD_M + Vector3.DOWN * XrTabletopMath.TABLE_HEIGHT_DROP
	t.vec_near(rig.in_field(table_room), Vector3(32, 0, 32), 0.001, "whole field centred on table")
	t.eq(rig.boards_visible, false, "below-eye boards start hidden (summonable)")
	t.eq(rig.console_visible, false, "waist console starts hidden (summonable)")
	for b in rig.boards:
		t.eq(_descendant_of(b, rig.camera), false, "below-eye board is not a child of the camera")
	t.eq(_descendant_of(rig.console, rig.camera), false, "console is not a child of the camera")
	t.eq(_descendant_of(rig.veil, rig.camera), true, "veil is on the eyes")

	# Moving the head does not move the boards (never head-locked).
	var before_board := rig.desk.transform * rig.boards[0].transform
	var before_cam := rig.camera.transform
	var moved_eye := Transform3D(Basis(Vector3.UP, 0.45), Vector3(0.35, 1.62, 0.22))
	env.fake.set_eye(moved_eye)
	_advance(rig, 5)
	t.check(rig.camera.transform.is_equal_approx(Transform3D(moved_eye.basis, moved_eye.origin * rig.world_scale)), "camera follows the head pose")
	t.check((rig.desk.transform * rig.boards[0].transform).is_equal_approx(before_board), "board stayed put when the head moved")
	t.eq(before_cam.is_equal_approx(rig.camera.transform), false, "camera actually moved")
	# Left stick click brings the boards to where the observer now stands.
	_tap_button(env, 0, "primary_click")
	_advance(rig, 25)
	t.eq(rig.boards_visible, true, "left stick click summons below-eye boards")
	for i in rig.boards.size():
		var b := rig.boards[i]
		t.eq(b.visible, true, "board %d visible after summon" % i)
		var b_room := rig.desk.transform * b.transform
		t.near(b_room.origin.distance_to(rig.eyes().origin), XrTabletopMath.BOARDS_AT, 0.01, "board %d 86 cm from eyes" % i)
		t.check(b_room.origin.y < rig.eyes().origin.y - 0.2, "board %d sits below eye level" % i)
		t.check(b_room.basis.z.normalized().dot((rig.eyes().origin - b_room.origin).normalized()) > 0.9, "board %d faces the eyes" % i)
	t.check(rig.desk.position.is_equal_approx(Vector3(moved_eye.origin.x, 0.0, moved_eye.origin.z)), "desk came to the observer's floor on summon")
	# Right stick click summons and hides the waist-level minimap + console.
	_tap_button(env, 1, "primary_click")
	_advance(rig, 25)
	t.eq(rig.console_visible, true, "right stick click summons the console")
	t.eq(rig.console.visible, true, "console visible after fade")
	var con_room := rig.desk.transform * rig.console.transform
	var eye := rig.eyes().origin
	var con_local := rig.console.transform
	t.near(con_local.origin.y, rig._eye_high - XrTabletopMath.CONSOLE_BELOW_EYES, 0.01, "console at waist height")
	t.near(con_local.origin.z, -XrTabletopMath.CONSOLE_AT, 0.01, "console in front of the observer")
	t.check(con_local.basis.z.normalized().dot((Vector3(0, rig._eye_high, 0) - con_local.origin).normalized()) > 0.7, "console faces up toward the eyes")
	t.check((eye - con_room.origin).length() > 0.4, "console stands in front of the observer's eyes")
	t.check(not _descendant_of(rig.console, rig.camera), "console remains world-locked")
	_tap_button(env, 1, "primary_click")
	_advance(rig, 25)
	t.eq(rig.console_visible, false, "right stick click again puts the console away")
	t.eq(rig.console.visible, false, "console hidden after fade")
	env.close()


func _test_place_on_rig(t, tree: SceneTree) -> void:
	t.section("rig: place(size, room_point, field_point) and the 1000 cap")
	var env := _setup(tree, {})
	var rig := env.rig
	_begin(env)
	var basis := (Basis(Vector3.UP, 0.8) * Basis(Vector3.RIGHT, -0.25)).orthonormalized()
	rig.global_basis = basis
	var room_point := Vector3(0.15, 1.25, -1.6)
	var field_point := Vector3(12.0, 0.0, 34.0)
	rig.place(5000.0, room_point, field_point)
	t.eq(rig.world_scale, 1000.0, "rig place clamps world_scale at 1000")
	t.check(rig.world_scale <= 1000.0, "never above 1000")
	t.check(rig.room.scale.is_equal_approx(Vector3.ONE * rig.world_scale), "room scales with world_scale")
	t.check(rig.veil.scale.is_equal_approx(Vector3.ONE * rig.world_scale), "veil uses room scale")
	t.vec_near(rig.in_field(room_point), field_point, 0.001, "room_point lands on field_point")
	t.vec_near(rig.camera.position, rig.head() * rig.world_scale, 0.001, "camera local pose scaled by world_scale")
	var cam_world := rig.global_transform * rig.camera.transform
	var expected := rig.in_field(rig.head())
	t.vec_near(cam_world.origin, expected, 0.01, "camera world position double-check")
	rig.place(-5.0, room_point, field_point)
	t.eq(rig.world_scale, XrTabletopMath.MIN_WORLD_SCALE, "rig place clamps at minimum")
	rig.place(30.0, room_point, field_point)
	t.near(rig.world_scale, 30.0, 0.0001, "in-range scale kept")
	t.vec_near(rig.in_field(room_point), field_point, 0.001, "arbitrary placement exact with rotated basis")
	t.check(rig.camera.near > 0.0 and rig.camera.far > rig.camera.near, "camera clip planes follow scale")
	env.close()


func _test_grip_on_rig(t, tree: SceneTree) -> void:
	t.section("rig: grip/squeeze gating, one-hand move, two-hand scale/rotate")
	var env := _setup(tree, {})
	var rig := env.rig
	var fake := env.fake
	_begin(env)
	var scale0 := rig.world_scale
	# Index resting hand: grip 1, force 0.05 -> no grab, no movement.
	fake.grip(0, 1.0, 0.05)
	_advance(rig, 4)
	t.eq(rig.holds(), 0, "resting Index fingers do not grab")
	var was_pos := rig.global_position
	var was_scale := rig.world_scale
	fake.move_hand(0, Vector3(0.08, 0.0, 0.0))
	_advance(rig, 5)
	t.eq(rig.global_position.is_equal_approx(was_pos), true, "moving a resting hand moves nothing")
	t.eq(rig.world_scale, was_scale, "scale unchanged while resting")
	# Squeeze: grab and move with one hand.
	fake.set_hand_pose(0, Transform3D(Basis.IDENTITY, Vector3(-0.2, 1.1, -0.3)))
	fake.grip(0, 1.0, 0.8)
	rig.advance(DT)
	t.eq(rig.holds(), 1, "squeezing one Index grip holds the battle")
	var grabbed: Vector3 = rig._grab[0]
	fake.move_hand(0, Vector3(0.05, 0.02, -0.03))
	_advance(rig, 2)
	t.vec_near(rig.in_field(fake.hand_poses[0].origin), grabbed, 0.002, "one hand carries its grabbed field point")
	t.near(rig.world_scale, scale0, 0.0001, "one hand keeps the scale")
	fake.grip(0, 0.0, 0.0)
	rig.advance(DT)
	t.eq(rig.holds(), 0, "releasing lets go")
	# Two hands: draw apart, scale changes about the grabbed midpoint.
	fake.set_hand_pose(0, Transform3D(Basis.IDENTITY, Vector3(-0.2, 1.1, -0.3)))
	fake.set_hand_pose(1, Transform3D(Basis.IDENTITY, Vector3(0.2, 1.1, -0.3)))
	fake.grip(0, 1.0, 0.8)
	fake.grip(1, 1.0, 0.8)
	rig.advance(DT)
	t.eq(rig.holds(), 2, "both grips hold")
	var g0: Vector3 = rig._grab[0]
	var g1: Vector3 = rig._grab[1]
	t.near(g0.distance_to(g1), scale0 * 0.4, 0.01, "grabbed field span = 0.4 m at table scale")
	var span_before := 0.4
	# Draw hands apart to 0.6 m: scale * 0.4 / 0.6.
	fake.set_hand_pose(0, Transform3D(Basis.IDENTITY, Vector3(-0.3, 1.1, -0.3)))
	fake.set_hand_pose(1, Transform3D(Basis.IDENTITY, Vector3(0.3, 1.1, -0.3)))
	_advance(rig, 2)
	t.near(rig.world_scale, scale0 * span_before / 0.6, 0.002, "drawing apart scales the field")
	t.vec_near(rig.in_field(fake.hand_poses[0].origin), g0, 0.005, "two-hand scale keeps first grab under hand")
	t.vec_near(rig.in_field(fake.hand_poses[1].origin), g1, 0.005, "two-hand scale keeps second grab under hand")
	# Rotate the hands about the midpoint: basis turns, grabs stay under hands.
	var scale_rot := rig.world_scale
	var basis_before := rig.global_basis.orthonormalized()
	var mid := Vector3(0.0, 1.1, -0.3)
	var ang := deg_to_rad(35.0)
	var off := Basis(Vector3.UP, ang) * Vector3(0.3, 0.0, 0.0)
	fake.set_hand_pose(0, Transform3D(Basis.IDENTITY, mid - off))
	fake.set_hand_pose(1, Transform3D(Basis.IDENTITY, mid + off))
	_advance(rig, 2)
	t.check(_basis_angle(basis_before, rig.global_basis) > 0.15, "two-hand rotation turns the field")
	t.near(rig.world_scale, scale_rot, 0.005, "rotation keeps scale")
	t.vec_near(rig.in_field(fake.hand_poses[0].origin), g0, 0.01, "rotated grabs stay under hands 1")
	t.vec_near(rig.in_field(fake.hand_poses[1].origin), g1, 0.01, "rotated grabs stay under hands 2")
	# Huge field + drawing hands close clamps the scale at 1000.
	fake.grip(0, 0.0, 0.0)
	fake.grip(1, 0.0, 0.0)
	_advance(rig, 2)
	t.eq(rig.holds(), 0, "released both grips")
	rig.place(500.0, Vector3(0, 1.2, -1.5), Vector3(32, 0, 32))
	fake.set_hand_pose(0, Transform3D(Basis.IDENTITY, Vector3(-0.2, 1.1, -0.3)))
	fake.set_hand_pose(1, Transform3D(Basis.IDENTITY, Vector3(0.2, 1.1, -0.3)))
	fake.grip(0, 1.0, 0.8)
	fake.grip(1, 1.0, 0.8)
	rig.advance(DT)
	t.eq(rig.holds(), 2, "grabbed at scale 500")
	fake.set_hand_pose(0, Transform3D(Basis.IDENTITY, Vector3(-0.05, 1.1, -0.3)))
	fake.set_hand_pose(1, Transform3D(Basis.IDENTITY, Vector3(0.05, 1.1, -0.3)))
	_advance(rig, 2)
	t.eq(rig.world_scale, 1000.0, "two-hand draw clamps scale at 1000")
	t.check(rig.world_scale <= 1000.0, "two-hand scale never exceeds 1000")
	# Generic controller profile uses grip value itself.
	fake.grip(0, 0.0, 0.0)
	fake.grip(1, 0.0, 0.0)
	_advance(rig, 2)
	rig.place(scale0, Vector3(0, 1.2, -1.5), Vector3(32, 0, 32))
	fake.set_profile(0, XrFakeHeadset.GENERIC_PROFILE)
	fake.set_profile(1, XrFakeHeadset.GENERIC_PROFILE)
	fake.grip(0, 0.5)
	fake.grip(1, 0.5)
	_advance(rig, 3)
	t.eq(rig.holds(), 0, "generic grip 0.5 does not grab")
	fake.grip(0, 0.8)
	_advance(rig, 2)
	t.eq(rig.holds(), 1, "generic grip above 0.7 grabs")
	fake.grip(0, 0.0)
	env.close()


func _test_double_trigger_and_blink(t, tree: SceneTree) -> void:
	t.section("rig: double-trigger jump and blink comfort")
	# Single pull does nothing; slow second pull does nothing.
	var env := _setup(tree, {})
	var rig := env.rig
	var fake := env.fake
	_begin(env)
	var center := rig.in_field(rig.head() + rig.ahead() * XrTabletopMath.TABLE_AHEAD_M + Vector3.DOWN * XrTabletopMath.TABLE_HEIGHT_DROP)
	fake.aim_hand_at_field(1, rig, center)
	rig.advance(DT)
	t.check(rig._aims[1] != null, "hand points at a field point")
	var goal: Vector3 = rig._aims[1]
	_pull_trigger(env, 1)
	t.eq(rig.triggers.pending(), true, "single pull opens window without moving")
	t.eq(rig.at_table, true, "single pull does not jump")
	_advance(rig, 30)
	t.eq(rig.triggers.pending(), false, "window closed after 0.32 s")
	fake.trigger(1, 0.8)
	rig.advance(DT)
	fake.trigger(1, 0.0)
	_advance(rig, 5)
	t.eq(rig.at_table, true, "slow second pull does not jump")
	t.eq(rig._blink < 0.0, true, "no blink on a slow second pull")
	env.close()

	# Aim moved too far: no jump.
	env = _setup(tree, {})
	rig = env.rig
	fake = env.fake
	_begin(env)
	center = rig.in_field(rig.head() + rig.ahead() * XrTabletopMath.TABLE_AHEAD_M + Vector3.DOWN * XrTabletopMath.TABLE_HEIGHT_DROP)
	fake.aim_hand_at_field(1, rig, center)
	rig.advance(DT)
	_pull_trigger(env, 1)
	# turn the hand aim 20 degrees away
	fake.hand_poses[1].basis = Basis(Vector3.UP, deg_to_rad(20.0)) * fake.hand_poses[1].basis
	fake.push()
	rig.advance(DT)
	fake.trigger(1, 0.8)
	rig.advance(DT)
	t.eq(rig.triggers.pending(), true, "moved aim does not complete the jump")
	t.eq(rig.at_table, true, "still at the table after moved aim")
	fake.trigger(1, 0.0)
	_advance(rig, 5)
	t.eq(rig._blink < 0.0, true, "moved aim caused no blink")
	env.close()

	# Other hand does not complete the gesture.
	env = _setup(tree, {})
	rig = env.rig
	fake = env.fake
	_begin(env)
	center = rig.in_field(rig.head() + rig.ahead() * XrTabletopMath.TABLE_AHEAD_M + Vector3.DOWN * XrTabletopMath.TABLE_HEIGHT_DROP)
	fake.aim_hand_at_field(1, rig, center)
	fake.aim_hand_at_field(0, rig, center)
	rig.advance(DT)
	_pull_trigger(env, 1)
	fake.trigger(0, 0.8)
	rig.advance(DT)
	t.eq(rig.at_table, true, "other hand does not jump")
	fake.trigger(0, 0.0)
	_advance(rig, 5)
	t.eq(rig._blink < 0.0, true, "other hand caused no blink")
	env.close()

	# Correct double pull: jumps to the aimed point with a blink; dark at the change.
	env = _setup(tree, {})
	rig = env.rig
	fake = env.fake
	_begin(env)
	center = rig.in_field(rig.head() + rig.ahead() * XrTabletopMath.TABLE_AHEAD_M + Vector3.DOWN * XrTabletopMath.TABLE_HEIGHT_DROP)
	fake.aim_hand_at_field(1, rig, center)
	rig.advance(DT)
	goal = rig._aims[1]
	_pull_trigger(env, 1)
	_advance(rig, 3)
	fake.trigger(1, 0.8)
	rig.advance(DT)
	t.check(rig._blink >= 0.0, "second pull starts the blink")
	fake.trigger(1, 0.0)
	rig.advance(DT)
	var changed := false
	var max_light_change := 0.0
	for i in 90:
		var before_pos := rig.global_position
		var before_scale := rig.world_scale
		var before_table := rig.at_table
		rig.advance(DT)
		var moved := rig.global_position.distance_to(before_pos) > 0.01 or absf(rig.world_scale - before_scale) > 0.001 or rig.at_table != before_table
		if moved:
			if not changed:
				changed = true
				t.check(rig.veil.dark >= 0.999, "view changes only while fully dark (dark=%.3f)" % rig.veil.dark)
			else:
				max_light_change += 1.0
		if rig._blink < 0.0:
			break
	t.eq(changed, true, "jump did change the view")
	t.eq(rig.at_table, false, "jump leaves the table")
	t.near(rig.world_scale, XrTabletopMath.DETAIL_SCALE, 0.001, "jump lands at detail scale")
	var target_room := rig.head() + rig.ahead() * XrTabletopMath.REACH_AT + Vector3.DOWN * XrTabletopMath.REACH_DROP
	t.vec_near(rig.in_field(target_room), goal, 0.01, "jumped-to point stands straight ahead")
	t.check(rig.veil.dark <= 0.001, "blink lightens again")
	env.close()


func _test_table_toggle(t, tree: SceneTree) -> void:
	t.section("rig: B toggles the whole field and back")
	var env := _setup(tree, {})
	var rig := env.rig
	var fake := env.fake
	_begin(env)
	t.eq(rig.at_table, true, "starts at table")
	_tap_button(env, 1, "by_button")
	t.check(rig._blink >= 0.0, "B starts a blink")
	_run_blink(env)
	t.eq(rig.at_table, false, "B from table goes to a close view")
	t.near(rig.world_scale, XrTabletopMath.DETAIL_SCALE, 0.001, "close view at detail scale")
	t.vec_near(rig.in_field(rig.head() + rig.ahead() * XrTabletopMath.REACH_AT + Vector3.DOWN * XrTabletopMath.REACH_DROP), Vector3(32, 0, 32), 0.01, "no world: first sight is map centre")
	_tap_button(env, 1, "by_button")
	_run_blink(env)
	t.eq(rig.at_table, true, "B returns to the whole field")
	t.near(rig.world_scale, XrTabletopMath.table_scale(64, 64), 0.001, "table scale restored")
	# Leave from a custom place, go to table, come back to that place.
	rig.go_to(Vector3(12, 0, 19))
	var saved_at := rig.in_field(rig.head())
	var saved_scale := rig.world_scale
	_advance(rig, 1)
	_tap_button(env, 1, "by_button")
	_run_blink(env)
	t.eq(rig.at_table, true, "B goes to table from a custom place")
	_tap_button(env, 1, "by_button")
	_run_blink(env)
	t.eq(rig.at_table, false, "B comes back from the table")
	t.near(rig.world_scale, saved_scale, 0.001, "returned to the saved scale")
	t.vec_near(rig.in_field(rig.head()), saved_at, 0.01, "returned to the saved place")
	env.close()


func _test_veil_and_sticks(t, tree: SceneTree) -> void:
	t.section("rig: right stick turns smoothly both axes, left stick flies, veil only then")
	# Right stick turn.
	var env := _setup(tree, {})
	var rig := env.rig
	var fake := env.fake
	_begin(env)
	t.eq(rig.veil.edge, 0.0, "veil open at rest")
	var pivot := rig.in_field(rig.head())
	var basis0 := rig.global_basis.orthonormalized()
	fake.stick(1, Vector2(1.0, 0.0))
	_advance(rig, 20)
	t.check(rig.turned_rate > 0.2, "right stick turns")
	t.check(rig.veil.edge > 0.1, "veil closes while turning")
	t.eq(rig.veil.visible, true, "veil visible while turning")
	t.check(_basis_angle(basis0, rig.global_basis) > 0.05, "view turned with the right stick")
	t.vec_near(rig.in_field(rig.head()), pivot, 0.01, "turn pivots on the head")
	fake.stick(1, Vector2.ZERO)
	_advance(rig, 120)
	t.eq(rig.turned_rate < 0.001, true, "turn stops softly")
	t.near(rig.veil.edge, 0.0, 0.001, "veil opens after turning")
	t.eq(rig.veil.visible, false, "veil hides at rest")
	# Both axes.
	var b1 := rig.global_basis.orthonormalized()
	fake.stick(1, Vector2(0.6, 0.6))
	_advance(rig, 15)
	t.check(rig._turning.x != 0.0 and rig._turning.y != 0.0, "both stick axes turn")
	t.check(_basis_angle(b1, rig.global_basis) > 0.02, "two-axis turn changed basis")
	t.check(rig.veil.edge > 0.05, "veil closes on two-axis turn")
	fake.stick(1, Vector2.ZERO)
	_advance(rig, 100)
	env.close()

	# Left stick flies and the veil shows only while moving.
	env = _setup(tree, {})
	rig = env.rig
	fake = env.fake
	_begin(env)
	var start := rig.in_field(rig.head())
	fake.stick(0, Vector2(0.0, 1.0))
	_advance(rig, 30)
	t.check(rig.speed > 0.2, "left stick flies")
	t.check(rig.veil.edge > 0.1, "veil closes while flying")
	t.eq(rig.veil.dark <= 0.001, true, "flying is not dark")
	var moved := rig.in_field(rig.head()) - start
	t.check(moved.z < -0.05 and absf(moved.x) < 0.05, "flying forward moves the view forward in the field")
	fake.stick(0, Vector2.ZERO)
	_advance(rig, 120)
	t.eq(rig.speed < 0.001, true, "flight stops softly")
	t.near(rig.veil.edge, 0.0, 0.001, "veil opens after flying")
	t.eq(rig.veil.visible, false, "veil hidden once stopped")
	env.close()


func _test_console(t, tree: SceneTree) -> void:
	t.section("rig: waist console scale controls, minimap tap, coach notes")
	var sent: Array = []
	var send_note := func(text: String) -> Dictionary:
		sent.append(text)
		return {"ok": true}
	var read_notes := func() -> Array: return ["enemy seen north", "expansion ready"]
	var tick_now := func() -> int: return 123
	var cfg := {"send_note": send_note, "read_notes": read_notes, "tick": tick_now}
	var env := _setup(tree, cfg)
	var rig := env.rig
	var fake := env.fake
	_begin(env)
	_tap_button(env, 1, "primary_click")
	_advance(rig, 25)
	t.eq(rig.console_visible, true, "console summoned")
	var px_size := rig.console.px_size
	var quad := rig.console.quad_m

	# Non-control area: tap does nothing.
	_aim_console(env, 1, Vector2(900, 30))
	rig.advance(DT)
	t.eq(rig._hits[1].get("zone", ""), "console", "header is console zone")
	var scale_before := rig.world_scale
	_pull_trigger(env, 1)
	t.near(rig.world_scale, scale_before, 0.0001, "tap outside controls changes nothing")
	t.eq(rig._blink < 0.0, true, "tap outside controls does not jump")

	# Scale +: anchor stays fixed, at_table clears.
	var table_scale := rig._table_scale
	_aim_console(env, 1, XrTabletopMath.CONSOLE_BTN_PLUS.get_center())
	rig.advance(DT)
	t.eq(rig._hits[1].get("zone", ""), "plus", "pointer on + button")
	t.eq(rig._hover_label, "plus", "painted hover follows the + button")
	var anchor_room := rig.zoom_anchor_room()
	var anchor_field := rig.in_field(anchor_room)
	_pull_trigger(env, 1)
	t.near(rig.world_scale, table_scale * XrTabletopMath.SCALE_STEP_UP, 0.01, "+ scales up by 1.25")
	t.vec_near(rig.in_field(anchor_room), anchor_field, 0.01, "+ keeps the anchor field point")
	t.eq(rig.at_table, false, "+ leaves the whole-field state")
	t.eq(rig._blink < 0.0, true, "+ does not blink")

	# Scale −.
	_aim_console(env, 1, XrTabletopMath.CONSOLE_BTN_MINUS.get_center())
	rig.advance(DT)
	t.eq(rig._hits[1].get("zone", ""), "minus", "pointer on − button")
	_pull_trigger(env, 1)
	t.near(rig.world_scale, table_scale, 0.02, "− scales back down by 0.8")

	# Table button: whole field with a blink.
	_aim_console(env, 1, XrTabletopMath.CONSOLE_BTN_PLUS.get_center())
	rig.advance(DT)
	_pull_trigger(env, 1)
	_aim_console(env, 1, XrTabletopMath.CONSOLE_BTN_TABLE.get_center())
	rig.advance(DT)
	t.eq(rig._hits[1].get("zone", ""), "table", "pointer on Table button")
	_pull_trigger(env, 1)
	t.check(rig._blink >= 0.0, "Table starts a blink")
	_run_blink(env)
	t.eq(rig.at_table, true, "Table button returns to whole field")
	t.near(rig.world_scale, table_scale, 0.001, "Table restores table scale")

	# Scale clamp at 1000 through the console.
	rig.place(900.0, rig.head() + rig.ahead() * 1.5 + Vector3.DOWN * 0.2, Vector3(32, 0, 32))
	_aim_console(env, 1, XrTabletopMath.CONSOLE_BTN_PLUS.get_center())
	rig.advance(DT)
	_pull_trigger(env, 1)
	t.eq(rig.world_scale, 1000.0, "console + clamps at 1000")
	t.check(rig.world_scale <= 1000.0, "console never exceeds 1000")
	_aim_console(env, 1, XrTabletopMath.CONSOLE_BTN_TABLE.get_center())
	rig.advance(DT)
	_pull_trigger(env, 1)
	_run_blink(env)
	t.eq(rig.at_table, true, "back at table after clamp test")

	# Minimap tap jumps to the tapped field point.
	var rect := XrTabletopMath.minimap_rect(XrTabletopMath.CONSOLE_MINIMAP_REGION, 64.0, 64.0)
	var tap_field := Vector3(10.0, 0.0, 50.0)
	var tap_px := XrTabletopMath.field_to_minimap_px(tap_field, rect, 64.0, 64.0)
	_aim_console(env, 1, tap_px)
	rig.advance(DT)
	t.eq(rig._hits[1].get("zone", ""), "minimap", "pointer on minimap")
	var hit_field: Variant = rig._hits[1].get("field")
	t.check(hit_field is Vector3, "minimap hit gives a field point")
	if hit_field is Vector3:
		t.vec_near(hit_field, tap_field, 0.05, "minimap tap maps to the right field point")
	_pull_trigger(env, 1)
	t.check(rig._blink >= 0.0, "minimap tap starts a blink jump")
	t.eq(rig._pings.size() >= 1, true, "minimap tap leaves a ping")
	_run_blink(env)
	t.eq(rig.at_table, false, "minimap tap leaves the table")
	t.near(rig.world_scale, XrTabletopMath.DETAIL_SCALE, 0.001, "minimap tap lands at detail scale")
	var target_room := rig.head() + rig.ahead() * XrTabletopMath.REACH_AT + Vector3.DOWN * XrTabletopMath.REACH_DROP
	t.vec_near(rig.in_field(target_room), Vector3(tap_field.x, 0.0, tap_field.z), 0.1, "minimap tap lands on that part of the battlefield")

	# Coach note chip.
	if not rig.console_visible:
		_tap_button(env, 1, "primary_click")
		_advance(rig, 25)
	t.eq(rig.console_visible, true, "console shown for notes")
	var chip_index := 2
	var chip_rect: Rect2 = XrTabletopMath.CONSOLE_NOTE_CHIPS[chip_index]
	_aim_console(env, 1, chip_rect.get_center())
	rig.advance(DT)
	t.eq(rig._hits[1].get("zone", ""), "chip", "pointer on a note chip")
	t.eq(rig._hits[1].get("index", -1), chip_index, "right chip index")
	t.eq(rig._hover_label, "chip:%d" % chip_index, "painted hover follows the chip")
	_pull_trigger(env, 1)
	t.eq(sent, ["Push now"], "chip sends the coach note")
	t.eq(rig.notes.notes.size(), 1, "note recorded")
	t.eq(rig.notes.notes[0].tick, 123, "note gets the current tick")
	t.eq(rig.notes.notes[0].status, "sent", "note status sent")
	_advance(rig, 1)
	var note_lines: Array = rig._console_ctx.get("notes_lines", [])
	var joined := "\n".join(PackedStringArray(note_lines))
	t.check(joined.contains("Push now"), "console read area shows the sent note")
	t.check(joined.contains("enemy seen north"), "console read area shows match notes")

	# Put the console away; aiming where it was no longer hits it.
	_tap_button(env, 1, "primary_click")
	_advance(rig, 25)
	t.eq(rig.console_visible, false, "console hidden again")
	_aim_console(env, 1, XrTabletopMath.CONSOLE_BTN_PLUS.get_center())
	rig.advance(DT)
	t.eq(rig._hits[1].is_empty(), true, "hidden console is not clickable")
	fake.aim_hand_at_field(1, rig, Vector3(32, 0, 32))
	rig.advance(DT)
	t.check(rig._aims[1] != null, "hand points into the field")
	env.close()

	# --vr-open=both starts with both panels already summoned.
	var open_env := _setup(tree, {"open": "both"})
	_begin(open_env)
	t.eq(open_env.rig.boards_visible, true, "--vr-open=both opens boards")
	t.eq(open_env.rig.console_visible, true, "--vr-open=both opens console")
	t.eq(open_env.rig.boards[0].visible, true, "--vr-open boards are visible")
	t.eq(open_env.rig.console.visible, true, "--vr-open console is visible")
	open_env.close()
