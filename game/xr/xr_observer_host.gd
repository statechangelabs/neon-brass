class_name XrObserverHost
extends Node
## Opt-in bridge between a rendered GameScreen and the XR tabletop observer
## (docs/vr-observer.md). Main makes one only for `--vr-observer`; normal
## desktop play, replays and headless runs never construct one.
##
## Safe fallback: when OpenXR / SteamVR is not there (or the display is
## headless) `begin` returns false before touching the screen, so the normal
## desktop match keeps running unchanged. With `fake: true` (`--as-headset`)
## a made-up headset and hands stand in for the hardware, exactly as in the
## Degrees of Freedom tests.

var screen: Node = null
var rig: XrObserverRig = null
var fake: XrFakeHeadset = null
var active := false
var real_xr := false
var fallback_reason := ""
var _rehearsal_saved := {}
var _rehearsal_on := false


## Find an OpenXR runtime without assuming there is one. Never throws; a
## missing SteamVR is reported as {ok: false, reason}.
static func probe_openxr() -> Dictionary:
	if DisplayServer.get_name() == "headless":
		return {"ok": false, "reason": "headless display cannot present OpenXR"}
	var xr := XRServer.find_interface("OpenXR")
	if xr == null:
		return {"ok": false, "reason": "OpenXR interface unavailable"}
	if not xr.is_initialized() and not xr.initialize():
		return {"ok": false, "reason": "no OpenXR runtime responded (start SteamVR first)"}
	return {"ok": true, "reason": ""}


## Start observing `p_screen`. opts: fake (use XrFakeHeadset), veil, look, turn.
## Returns false and leaves the screen untouched if the runtime is absent and
## fake is not requested.
func begin(p_screen: Node, opts: Dictionary = {}) -> bool:
	var fake_mode := bool(opts.get("fake", false))
	if p_screen == null:
		fallback_reason = "no match screen"
		active = false
		return false
	if not fake_mode:
		var probe := probe_openxr()
		if not bool(probe.get("ok", false)):
			fallback_reason = str(probe.get("reason", "OpenXR unavailable"))
			active = false
			print("[vr-observer] %s - continuing on the desktop." % fallback_reason)
			return false
	screen = p_screen
	real_xr = not fake_mode
	active = true
	var world: Variant = screen.get("world")
	if world == null:
		active = false
		fallback_reason = "match has no world"
		return false
	if screen.get("hud") != null:
		screen.hud.visible = false
	screen.set_process_unhandled_input(false)
	if world.get("cam") != null:
		world.cam.edge_scroll = false
		world.cam.keys_enabled = false
		if world.cam.get("camera") != null:
			world.cam.camera.current = false
	if fake_mode:
		fake = XrFakeHeadset.new()
		add_child(fake)
		fake.install()
	else:
		var vp := get_viewport()
		vp.use_xr = true
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	rig = XrObserverRig.new()
	rig.host = self
	world.add_child(rig)
	rig.start({
		"world": world,
		"map_w": float(world.W),
		"map_h": float(world.H),
		"send_note": Callable(self, "_send_note"),
		"read_notes": Callable(self, "_read_notes"),
		"status": Callable(self, "_read_status"),
		"tick": Callable(self, "_tick"),
		"rehearse": Callable(self, "_rehearse"),
		"veil": str(opts.get("veil", "soft")),
		"look": str(opts.get("look", "")),
		"turn": float(opts.get("turn", -1.0)),
		"open": str(opts.get("open", "")),
	})
	rig.camera.make_current()
	return true


func _rehearse(on: bool) -> void:
	if screen == null:
		return
	var world: Variant = screen.get("world")
	if world == null:
		return
	if on:
		if not _rehearsal_on:
			_rehearsal_saved = XrRehearsal.snapshot(world)
			_rehearsal_on = true
			XrRehearsal.begin(_rehearsal_saved)
	elif _rehearsal_on:
		XrRehearsal.restore(_rehearsal_saved)
		_rehearsal_saved = {}
		_rehearsal_on = false


func _observed_seat() -> int:
	if screen == null:
		return 0
	var lp := int(screen.get("local_player")) if screen.get("local_player") != null else -1
	if lp >= 0:
		return lp
	var vision := int(screen.get("vision")) if screen.get("vision") != null else -1
	return vision if vision >= 0 else 0


func _coached_seat() -> int:
	if screen == null or screen.get("driver") == null:
		return -1
	var driver: Variant = screen.driver
	if not driver.has_method("orders_mode") or not driver.has_method("n_seats"):
		return -1
	for p in int(driver.n_seats()):
		if str(driver.orders_mode(p)) == "coached":
			return p
	return -1


func _send_note(text: String) -> Dictionary:
	if screen == null or screen.get("driver") == null:
		return {"ok": false, "error": "no_match"}
	var seat := _coached_seat()
	if seat < 0:
		return {"ok": false, "error": "no_coached_seat"}
	var r: Variant = screen.driver.submit_order(seat, text)
	if r is Dictionary:
		return r
	return {"ok": bool(r)}


func _read_notes() -> Array[String]:
	var out: Array[String] = []
	if screen == null or screen.get("sim") == null:
		return out
	var sim: Variant = screen.sim
	var players: Variant = sim.get("players")
	var seat := _observed_seat()
	if not (players is Array) or seat < 0 or seat >= (players as Array).size():
		return out
	var pl: Variant = players[seat]
	var arr: Variant = pl.get("notes") if pl != null else null
	if not (arr is Array):
		return out
	for i in range((arr as Array).size() - 1, -1, -1):
		var nt: Variant = arr[i]
		if nt is Array and (nt as Array).size() >= 2:
			out.append("t=%d  %s" % [int(nt[0]), str(nt[1])])
		else:
			out.append(str(nt))
		if out.size() >= 8:
			break
	return out


static func _clock(tick: int) -> String:
	var s := int(floor(float(tick) / 20.0))
	return "%d:%02d" % [s / 60, s % 60]


func _read_status() -> Dictionary:
	var out := {"status_lines": ["Waiting for the match..."], "match_notes": [], "tick": 0}
	if screen == null or screen.get("sim") == null:
		return out
	var sim: Variant = screen.sim
	var tick := int(sim.get("tick")) if sim.get("tick") != null else 0
	out.tick = tick
	out.match_notes = _read_notes()
	var lines: Array = []
	lines.append("Clock %s  ·  tick %d" % [_clock(tick), tick])
	var seat := _observed_seat()
	var players: Variant = sim.get("players")
	var count := 0
	if players is Array:
		count = (players as Array).size()
		for p in count:
			var pl: Variant = players[p]
			var fac := str(pl.get("faction")) if pl != null else "?"
			var brass := int(pl.get("brass")) if pl != null and pl.get("brass") != null else 0
			var mark := "> " if p == seat else "  "
			lines.append("%sP%d %s  ·  %d brass" % [mark, p + 1, fac, brass])
	if sim.has_method("winner"):
		var w := int(sim.winner())
		if w >= 0:
			lines.append("Draw" if w >= count else "Winner: P%d" % (w + 1))
		else:
			lines.append("Spectating — the match goes on")
	out.status_lines = lines
	return out


func _tick() -> int:
	if screen == null or screen.get("sim") == null:
		return 0
	var v: Variant = screen.sim.get("tick")
	return int(v) if v != null else 0


func _exit_tree() -> void:
	if _rehearsal_on:
		_rehearse(false)
	if fake != null:
		fake.uninstall()
	if real_xr and is_inside_tree():
		var vp := get_viewport()
		if vp != null:
			vp.use_xr = false
	if rig != null and is_instance_valid(rig):
		rig.active = false
