class_name XrFakeHeadset
extends Node
## A made-up headset and two hands for offline tests and `--as-headset`
## (pattern from Degrees of Freedom tests/headset.gd): poses and inputs are
## published to XRServer as real trackers, so the observer reads them exactly
## as it reads a Valve Index / OpenXR headset. No OpenXR runtime is needed.

const INDEX_PROFILE := "/interaction_profiles/valve/index_controller"
const GENERIC_PROFILE := "/interaction_profiles/khr/generic_controller"

var eye := Transform3D(Basis.IDENTITY, Vector3(0.0, 1.6, 0.0))
var hand_poses: Array[Transform3D] = [
	Transform3D(Basis.IDENTITY, Vector3(-0.22, 1.15, -0.35)),
	Transform3D(Basis.IDENTITY, Vector3(0.22, 1.15, -0.35)),
]
var _head: XRPositionalTracker
var _hands: Array[XRControllerTracker] = []
var _installed := false


func _ready() -> void:
	if not _installed:
		install()


func install() -> void:
	if _installed:
		return
	# Never fight a tracker that is already there (another fake, or a headset):
	# remove it so ours is the one the observer reads.
	for name_: StringName in [&"head", &"left_hand", &"right_hand"]:
		var old := XRServer.get_tracker(name_)
		if old != null:
			XRServer.remove_tracker(old)
	_head = XRPositionalTracker.new()
	_head.type = XRServer.TRACKER_HEAD
	_head.name = &"head"
	XRServer.add_tracker(_head)
	for h in 2:
		var t := XRControllerTracker.new()
		t.type = XRServer.TRACKER_CONTROLLER
		t.name = &"left_hand" if h == 0 else &"right_hand"
		t.hand = XRPositionalTracker.TRACKER_HAND_LEFT if h == 0 else XRPositionalTracker.TRACKER_HAND_RIGHT
		t.profile = INDEX_PROFILE
		_hands.append(t)
		XRServer.add_tracker(t)
	_installed = true
	push()


func uninstall() -> void:
	if not _installed:
		return
	if _head != null and XRServer.get_tracker(&"head") == _head:
		XRServer.remove_tracker(_head)
	for t in _hands:
		if t != null:
			var n: StringName = t.name
			if XRServer.get_tracker(n) == t:
				XRServer.remove_tracker(t)
	_hands.clear()
	_head = null
	_installed = false


func _exit_tree() -> void:
	uninstall()


func push() -> void:
	if not _installed:
		return
	_head.set_pose(&"default", eye, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	for h in 2:
		for p: StringName in [&"aim", &"default"]:
			_hands[h].set_pose(p, hand_poses[h], Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)


func set_eye(xf: Transform3D) -> void:
	eye = xf
	push()


func set_hand_pose(h: int, xf: Transform3D) -> void:
	hand_poses[h] = xf
	push()


func move_hand(h: int, offset: Vector3) -> void:
	hand_poses[h].origin += offset
	push()


func set_profile(h: int, profile: String) -> void:
	_hands[h].profile = profile
	push()


## Aim hand `h`'s -Z at a point in room metres, optionally moving its origin.
func aim_hand_at_room(h: int, target_room: Vector3, origin: Variant = null) -> void:
	var from: Vector3 = hand_poses[h].origin if origin == null else origin
	var to := target_room - from
	if to.length() < 0.0001:
		return
	var up := Vector3.UP if absf(to.normalized().y) < 0.98 else Vector3.RIGHT
	hand_poses[h] = Transform3D(Basis.looking_at(to, up), from)
	push()


## Aim hand `h` at a point of the battlefield, through the rig's current mapping.
func aim_hand_at_field(h: int, rig: XROrigin3D, field_point: Vector3, origin: Variant = null) -> void:
	var target_room := XrTabletopMath.field_to_room(field_point, rig.global_position, rig.world_scale, rig.global_basis)
	aim_hand_at_room(h, target_room, origin)


func set_input(h: int, name_: String, value: Variant) -> void:
	_hands[h].set_input(name_, value)
	push()


func clear_inputs(h: int) -> void:
	for name_ in ["trigger", "grip", "grip_force", "primary", "primary_click", "by_button", "ax_button", "secondary"]:
		_hands[h].set_input(name_, 0.0 if name_ in ["trigger", "grip", "grip_force"] else (Vector2.ZERO if name_ in ["primary", "secondary"] else false))
	push()


func trigger(h: int, value: float) -> void:
	set_input(h, "trigger", value)


func grip(h: int, value: float, force: float = -1.0) -> void:
	set_input(h, "grip", value)
	if force >= 0.0:
		set_input(h, "grip_force", force)
	elif not str(_hands[h].profile).contains("index"):
		set_input(h, "grip_force", 0.0)


func stick(h: int, value: Vector2) -> void:
	set_input(h, "primary", value)


func press(h: int, name_: String, down: bool = true) -> void:
	set_input(h, name_, down)
