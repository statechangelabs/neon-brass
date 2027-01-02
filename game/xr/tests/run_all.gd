extends SceneTree
## Offline tests for the XR tabletop observer slice (docs/vr-observer.md).
##   godot --headless --path game -s res://xr/tests/run_all.gd [-- --only=math,controls,rig,fallback]
## Exit code 0 = every check passed. No headset, SteamVR or OpenXR runtime is
## needed; the rig tests drive real XRServer trackers with XrFakeHeadset.

const SUITES := {
	"math": "res://xr/tests/test_math.gd",
	"controls": "res://xr/tests/test_controls.gd",
	"rig": "res://xr/tests/test_rig.gd",
	"fallback": "res://xr/tests/test_fallback.gd",
}


class T:
	var checks := 0
	var fails := 0
	var section_name := ""

	func section(name_: String) -> void:
		section_name = name_
		print("[xr] ", name_)

	func check(cond: bool, what: String) -> void:
		checks += 1
		if not cond:
			fails += 1
			print("  FAIL [%s]: %s" % [section_name, what])

	func eq(a: Variant, b: Variant, what: String) -> void:
		check(a == b, "%s (got %s, want %s)" % [what, str(a), str(b)])

	func near(a: float, b: float, eps: float, what: String) -> void:
		check(absf(a - b) <= eps, "%s (got %f, want %f +/- %f)" % [what, a, b, eps])

	func vec_near(a: Vector3, b: Vector3, eps: float, what: String) -> void:
		check(a.distance_to(b) <= eps, "%s (got %s, want %s +/- %f)" % [what, str(a), str(b), eps])

	func vec2_near(a: Vector2, b: Vector2, eps: float, what: String) -> void:
		check(a.distance_to(b) <= eps, "%s (got %s, want %s +/- %f)" % [what, str(a), str(b), eps])


var _started_ms := 0
var _finished := false


func _initialize() -> void:
	_started_ms = Time.get_ticks_msec()
	# A script error in a test aborts its coroutine; make sure the headless
	# runner still exits with a failure instead of idling for ever.
	process_frame.connect(func() -> void:
		if not _finished and Time.get_ticks_msec() - _started_ms > 60000:
			printerr("XR SELFTEST FAIL: timed out (a suite aborted before finishing)")
			_finished = true
			quit(2))
	_run.call_deferred()


func _arg(args: PackedStringArray, key: String, def: String) -> String:
	for a in args:
		if a.begins_with(key + "="):
			return a.substr(key.length() + 1)
	return def


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var only := _arg(args, "--only", "")
	var t0 := Time.get_ticks_msec()
	var t := T.new()
	var names: Array = []
	for k in SUITES:
		if only == "" or k in only.split(","):
			names.append(k)
	for k in names:
		var script: Script = load(SUITES[k])
		if script == null:
			t.section(k)
			t.check(false, "could not load suite " + str(SUITES[k]))
			continue
		await script.new().run(t, self)
	_finished = true
	print("")
	print("XR SELFTEST %s: %d checks, %d failed (%.1fs)" % ["PASS" if t.fails == 0 and t.checks > 0 else "FAIL",
		t.checks, t.fails, (Time.get_ticks_msec() - t0) / 1000.0])
	quit(0 if t.fails == 0 and t.checks > 0 else 1)
