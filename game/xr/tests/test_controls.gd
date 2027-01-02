extends RefCounted
## Pure control-state checks: grip/squeeze gating (resting fingers never grab),
## double-trigger jump window and aim tolerance, rehearsal snapshot/restore.


class Probe:
	var downs: Array = []
	var ups: Array = []
	var jumps: Array = []
	var model: XrDoubleTrigger
	var aim_way := Vector3(0, 0, -1)
	var target: Variant = null
	var on_board := false

	func on_down(h: int) -> void:
		downs.append(h)
		if on_board:
			model.down(h, aim_way, true)
			return
		var got: Variant = model.down(h, aim_way, false)
		if got != null:
			jumps.append(got)

	func on_up(h: int) -> void:
		ups.append(h)
		if model.board_touch[h]:
			model.up(h, aim_way, null, true)
			return
		model.up(h, aim_way, target, false)

	func step(delta: float, t0: float, t1: float) -> void:
		model.poll([t0, t1], delta, Callable(self, "on_down"), Callable(self, "on_up"))


func _probe() -> Probe:
	var p := Probe.new()
	p.model = XrDoubleTrigger.new()
	return p


func run(t, _tree: SceneTree) -> void:
	_test_grip(t)
	_test_double_trigger(t)
	_test_rehearsal(t)


func _test_grip(t) -> void:
	t.section("grip / squeeze gating (resting fingers never grab)")
	var g := XrGripGate.new()
	var index := XrFakeHeadset.INDEX_PROFILE
	var generic := XrFakeHeadset.GENERIC_PROFILE
	# Index: resting fingers read as a closed hand (grip 1) with almost no force.
	t.eq(g.update(1.0, 0.05, index), false, "Index resting hand does not grab")
	t.eq(g.update(1.0, 0.30, index), false, "Index light touch (force 0.30) does not grab")
	t.eq(g.update(1.0, 0.38, index), false, "Index just below squeeze threshold (0.38) does not grab")
	t.eq(g.update(1.0, 0.40, index), true, "Index squeeze above 0.7/1.8 grabs")
	t.eq(g.update(0.0, 0.26, index), true, "held hand stays held above release threshold")
	t.eq(g.update(0.0, 0.24, index), false, "held hand releases below hysteresis threshold")
	t.eq(g.update(1.0, 0.05, index), false, "back to rest")
	# Other controllers: grip value itself, same hysteresis.
	var g2 := XrGripGate.new()
	t.eq(g2.update(0.5, 0.0, generic), false, "generic grip 0.5 does not grab")
	t.eq(g2.update(0.71, 0.0, generic), true, "generic grip above 0.7 grabs")
	t.eq(g2.update(0.5, 0.0, generic), true, "generic held above 0.45")
	t.eq(g2.update(0.4, 0.0, generic), false, "generic released below 0.45")
	# A non-index profile ignores grip_force.
	t.eq(g2.update(0.1, 1.0, generic), false, "generic ignores force")
	g2.held = true
	g2.reset()
	t.eq(g2.held, false, "reset releases")
	t.eq(XrGripGate.profile_is_index(index), true, "Index profile recognized")
	t.eq(XrGripGate.profile_is_index(generic), false, "generic profile recognized")


func _test_double_trigger(t) -> void:
	t.section("double-trigger jump")
	var dt := 1.0 / 60.0
	# Two pulls of the right hand at the same aim within DOUBLE_S jump.
	var p := _probe()
	p.target = Vector3(12, 0, 34)
	for i in 4:
		p.step(dt, 0.0, 0.8)
	t.eq(p.downs, [1], "trigger pull down fires once")
	t.eq(p.ups, [], "no release while held")
	t.check(not p.model.pending(), "window opens on release, not while held")
	for i in 3:
		p.step(dt, 0.0, 0.0)
	t.eq(p.ups, [1], "trigger release fires once")
	t.check(p.model.pending(), "first pull opens the jump window")
	t.eq(p.jumps.size(), 0, "one pull alone does not jump")
	# Pull again within the window.
	for i in 4:
		p.step(dt, 0.0, 0.8)
	t.eq(p.jumps, [Vector3(12, 0, 34)], "second pull within 0.32 s jumps to the target")
	t.check(not p.model.pending(), "window consumed by the jump")
	# Releasing after the jump must not arm another jump.
	for i in 3:
		p.step(dt, 0.0, 0.0)
	t.check(not p.model.pending(), "release after jump does not re-arm")
	# Holding the trigger continuously is one pull, not two.
	var held := _probe()
	held.target = Vector3(1, 0, 2)
	for i in 60:
		held.step(dt, 0.0, 0.9)
	t.eq(held.downs, [1], "continuous hold registers one press")
	t.eq(held.jumps.size(), 0, "continuous hold does not jump")
	# Slow second pull: window closed after DOUBLE_S.
	var slow := _probe()
	slow.target = Vector3(5, 0, 5)
	for i in 4:
		slow.step(dt, 0.0, 0.8)
	for i in 4:
		slow.step(dt, 0.0, 0.0)
	for i in 30:
		slow.step(dt, 0.0, 0.0)
	t.check(not slow.model.pending(), "jump window closes after 0.32 s")
	for i in 4:
		slow.step(dt, 0.0, 0.8)
	t.eq(slow.jumps.size(), 0, "slow second pull does not jump")
	# Aim moved more than SAME_AT_DEG between pulls: no jump.
	var moved := _probe()
	moved.target = Vector3(9, 0, 9)
	moved.aim_way = Vector3(0, 0, -1)
	for i in 4:
		moved.step(dt, 0.0, 0.8)
	for i in 3:
		moved.step(dt, 0.0, 0.0)
	moved.aim_way = Basis(Vector3.UP, deg_to_rad(XrTabletopMath.SAME_AT_DEG + 4.0)) * Vector3(0, 0, -1)
	for i in 4:
		moved.step(dt, 0.0, 0.8)
	t.eq(moved.jumps.size(), 0, "aim moved more than 8 degrees does not jump")
	# Within the tolerance still jumps.
	var ok := _probe()
	ok.target = Vector3(3, 0, 3)
	for i in 4:
		ok.step(dt, 0.0, 0.8)
	for i in 3:
		ok.step(dt, 0.0, 0.0)
	ok.aim_way = Basis(Vector3.UP, deg_to_rad(XrTabletopMath.SAME_AT_DEG - 2.0)) * Vector3(0, 0, -1)
	for i in 4:
		ok.step(dt, 0.0, 0.8)
	t.eq(ok.jumps.size(), 1, "aim moved under 8 degrees still jumps")
	# A pull that starts and ends on a console board is a click, never arms a jump.
	var board := _probe()
	board.target = Vector3(7, 0, 7)
	board.on_board = true
	for i in 4:
		board.step(dt, 0.0, 0.8)
	for i in 4:
		board.step(dt, 0.0, 0.0)
	t.check(not board.model.pending(), "board click does not arm a jump")
	board.on_board = false
	for i in 4:
		board.step(dt, 0.0, 0.8)
	for i in 4:
		board.step(dt, 0.0, 0.0)
	for i in 4:
		board.step(dt, 0.0, 0.8)
	t.eq(board.jumps.size(), 1, "field double-pull still works after a board click")
	# Different hand for the second pull does not jump.
	var hands := _probe()
	hands.target = Vector3(4, 0, 4)
	for i in 4:
		hands.step(dt, 0.0, 0.8)
	for i in 4:
		hands.step(dt, 0.0, 0.0)
	for i in 4:
		hands.step(dt, 0.8, 0.0)
	t.eq(hands.jumps.size(), 0, "other hand does not complete the gesture")
	# Trigger hysteresis: resting at 0.4 after release does not re-press.
	var hyst := _probe()
	hyst.target = Vector3(2, 0, 2)
	for i in 6:
		hyst.step(dt, 0.0, 0.8)
	t.eq(hyst.downs, [1], "pressed once")
	for i in 3:
		hyst.step(dt, 0.0, 0.0)
	t.eq(hyst.ups, [1], "released once at 0.8 -> 0")
	for i in 20:
		hyst.step(dt, 0.0, 0.4)
	t.eq(hyst.downs, [1], "resting at 0.4 does not press again")
	for i in 3:
		hyst.step(dt, 0.0, 0.6)
	t.eq(hyst.downs, [1, 1], "crossing 0.5 presses again")


func _test_rehearsal(t) -> void:
	t.section("rehearsal snapshot / restore (Stage.rehearse pattern)")
	var root := Node3D.new()
	var mi := MeshInstance3D.new()
	mi.mesh = BoxMesh.new()
	mi.visible = false
	mi.custom_aabb = AABB(Vector3(1, 2, 3), Vector3(4, 5, 6))
	mi.lod_bias = 0.35
	root.add_child(mi)
	var mmi := MultiMeshInstance3D.new()
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.instance_count = 4
	mm.visible_instance_count = 4
	mmi.multimesh = mm
	mmi.visible = false
	root.add_child(mmi)
	# find_children needs the nodes in the tree for owned? not owned: include_internal true finds them regardless.
	var saved := XrRehearsal.snapshot(root)
	t.check(XrRehearsal.active(saved), "snapshot records meshes")
	t.eq(saved.mesh.size(), 1, "one mesh recorded")
	t.eq(saved.multimesh.size(), 1, "one multimesh recorded")
	XrRehearsal.begin(saved)
	t.eq(mi.visible, true, "rehearsal shows the mesh")
	t.check(mi.custom_aabb.size.x > 1000.0, "rehearsal widens the mesh AABB")
	t.check(mi.lod_bias >= 100.0, "rehearsal raises LOD bias")
	t.eq(mmi.visible, true, "rehearsal shows the multimesh")
	t.eq(mm.visible_instance_count, 1, "rehearsal draws one multimesh instance")
	XrRehearsal.restore(saved)
	t.eq(mi.visible, false, "restore hides the mesh again")
	t.vec_near(mi.custom_aabb.position, Vector3(1, 2, 3), 0.0001, "restore custom AABB position")
	t.vec_near(mi.custom_aabb.size, Vector3(4, 5, 6), 0.0001, "restore custom AABB size")
	t.near(mi.lod_bias, 0.35, 0.0001, "restore LOD bias")
	t.eq(mmi.visible, false, "restore hides the multimesh")
	t.eq(mm.visible_instance_count, 4, "restore multimesh count")
	root.free()
