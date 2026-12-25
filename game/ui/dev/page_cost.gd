extends SceneTree
## What the start page asks of a graphics card, the way pixel_cost.gd asks it of a battle: the page is drawn at growing sizes until
## the card is busy with pixels and nothing else.
##   scripts/godot_offscreen.py --path game -s res://ui/dev/page_cost.gd -- --look=<first|foundry>
const SIZES := [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(3840, 2160), Vector2i(7680, 4320)]
const EACH := 16
var view: SubViewport
var n := 0
var last := 0
var times := {}

func _initialize() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	view = SubViewport.new()
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	view.msaa_3d = root.msaa_3d
	view.size = SIZES[0]
	root.add_child(view)
	(func(): view.add_child(MainMenu.new())).call_deferred()

func _process(_d: float) -> bool:
	n += 1
	if n < 60:
		return false
	var now := Time.get_ticks_usec()
	if (n - 60) % EACH > 5:                  # the first frames of a size still carry the last one
		if not times.has(view.size):
			times[view.size] = []
		times[view.size].append((now - last) / 1000.0)
	last = now
	var i := (n - 60) / EACH
	if (n - 60) % EACH == 0:
		view.size = SIZES[i % SIZES.size()]
	if i < SIZES.size() * 6:
		return false
	for s: Vector2i in SIZES:
		var l: Array = times[s]
		l.sort()
		print("page %s, %.1f million: tenth %.2f ms, middle %.2f ms" % [s, s.x * s.y / 1e6, l[l.size() / 10], l[l.size() / 2]])
	return true
