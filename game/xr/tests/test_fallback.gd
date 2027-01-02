extends RefCounted
## Safe fallback when OpenXR / SteamVR is absent, plus the host's fake-headset
## integration path and rehearsal callback on a mock screen.


class MockCam extends Node3D:
	var camera := Camera3D.new()
	var edge_scroll := true
	var keys_enabled := true

	func _init() -> void:
		add_child(camera)


class MockWorld extends Node3D:
	var W := 64
	var H := 64
	var visuals := {}
	var cam := MockCam.new()
	var local_player := -1

	func _init() -> void:
		add_child(cam)


class MockScreen extends Node:
	var world := MockWorld.new()
	var hud := CanvasLayer.new()
	var local_player := -1
	var vision := -1
	var driver: Variant = null
	var sim: Variant = null

	func _init() -> void:
		add_child(hud)
		add_child(world)


func run(t, tree: SceneTree) -> void:
	t.section("safe fallback when OpenXR / SteamVR is absent")
	var probe := XrObserverHost.probe_openxr()
	t.check(not bool(probe.get("ok", true)), "headless run reports no OpenXR runtime")
	t.eq(str(probe.get("reason", "")) != "", true, "fallback reason is explained")
	# No runtime, no fake: begin() returns false and leaves the desktop screen untouched.
	var screen := MockScreen.new()
	tree.root.add_child(screen)
	screen.world.cam.camera.current = true
	var host := XrObserverHost.new()
	tree.root.add_child(host)
	t.eq(host.begin(screen, {}), false, "begin fails safely without OpenXR")
	t.eq(host.active, false, "host inactive on fallback")
	t.eq(str(host.fallback_reason) != "", true, "fallback leaves a reason")
	t.eq(screen.hud.visible, true, "desktop HUD stays visible")
	t.eq(screen.world.cam.edge_scroll, true, "desktop camera keeps working")
	t.eq(screen.world.cam.keys_enabled, true, "desktop keys keep working")
	t.eq(screen.world.cam.camera.current, true, "desktop camera stays current")
	t.eq(tree.root.get_viewport().use_xr, false, "viewport not switched to XR")
	t.eq(screen.world.get_child_count(), 1, "no rig added on fallback")
	t.eq(host.begin(null, {"fake": true}), false, "no screen fails safely")
	host.queue_free()

	t.section("host with the made-up headset (--as-headset)")
	var hidden_mesh := MeshInstance3D.new()
	hidden_mesh.mesh = BoxMesh.new()
	hidden_mesh.visible = false
	screen.world.add_child(hidden_mesh)
	var host2 := XrObserverHost.new()
	tree.root.add_child(host2)
	t.eq(host2.begin(screen, {"fake": true}), true, "fake headset starts without OpenXR")
	t.eq(host2.active, true, "host active with fake")
	t.eq(host2.real_xr, false, "fake is not real XR")
	t.eq(screen.hud.visible, false, "desktop HUD hidden under the observer")
	t.eq(screen.world.cam.edge_scroll, false, "desktop edge scroll off")
	t.eq(screen.world.cam.keys_enabled, false, "desktop keys off")
	t.eq(screen.world.cam.camera.current, false, "desktop camera released")
	t.eq(tree.root.get_viewport().use_xr, false, "fake uses the normal viewport")
	t.check(host2.rig != null, "rig created")
	t.eq(XRServer.get_tracker(&"head") != null, true, "fake head tracker published")
	t.eq(XRServer.get_tracker(&"left_hand") != null, true, "fake left hand tracker published")
	t.eq(XRServer.get_tracker(&"right_hand") != null, true, "fake right hand tracker published")
	# The host rehearsal callback uses XrRehearsal on the world and restores it.
	host2._rehearse(true)
	t.eq(hidden_mesh.visible, true, "host rehearsal shows hidden world meshes")
	host2._rehearse(false)
	t.eq(hidden_mesh.visible, false, "host rehearsal restores hidden world meshes")
	# In the fake host, the rig comes up to the table on its own.
	host2.rig.auto_process = false
	for i in 120:
		host2.rig.advance(1.0 / 60.0)
	t.eq(host2.rig._began, true, "host rig began at the table")
	# Status and notes callbacks work with no driver/sim.
	t.eq(host2._tick(), 0, "tick with no sim is 0")
	t.eq(host2._read_notes().size(), 0, "no sim gives no match notes")
	var status := host2._read_status()
	t.check(status.get("status_lines", []).size() >= 1, "status has lines without a sim")
	var send := host2._send_note("Push now")
	t.eq(bool(send.get("ok", true)), false, "sending without a driver fails cleanly")
	# Stopping the host removes the fake trackers.
	tree.root.remove_child(host2)
	host2.free()
	t.eq(XRServer.get_tracker(&"head"), null, "fake head tracker removed on leave")
	t.eq(XRServer.get_tracker(&"left_hand"), null, "fake left tracker removed on leave")
	t.eq(XRServer.get_tracker(&"right_hand"), null, "fake right tracker removed on leave")
	tree.root.remove_child(screen)
	screen.free()
