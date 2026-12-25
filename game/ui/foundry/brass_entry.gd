class_name BrassEntry
extends Button
## An entry of the start page in the new look: a word in brass behind a short neon tube that lights up under the mouse.

var _tube := Color.WHITE
var _lit := 0.0
var _tag := 0.0

static func make(word: String, does: Callable, hint: String, tube: Color) -> BrassEntry:
	var b := BrassEntry.new()
	b.text = word
	b.tooltip_text = hint
	b.focus_mode = Control.FOCUS_NONE
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.custom_minimum_size = Vector2(330, 47)
	b._tube = tube
	b._tag = randf() * 9.0
	for state in ["normal", "hover", "pressed", "focus", "disabled", "hover_pressed"]:
		var e := StyleBoxEmpty.new()
		e.content_margin_left = 48.0
		b.add_theme_stylebox_override(state, e)
	var f := Art.font("font.sign")
	if f:
		b.add_theme_font_override("font", f)
	b.add_theme_font_size_override("font_size", 37)
	b.add_theme_color_override("font_color", Color(0.80, 0.62, 0.38))
	b.add_theme_color_override("font_hover_color", Color(1.0, 0.92, 0.76))
	b.add_theme_color_override("font_pressed_color", tube.lightened(0.45))
	b.add_theme_color_override("font_outline_color", Color(0.01, 0.01, 0.015, 0.95))
	b.add_theme_constant_override("outline_size", 9)
	if does.is_valid():
		b.pressed.connect(does)
	b.pressed.connect(func(): AudioManager.ui("ui.click"))
	return b

func _process(delta: float) -> void:
	_tag += delta
	var want := 1.0 if is_hovered() else 0.0
	if not is_equal_approx(_lit, want):
		_lit = move_toward(_lit, want, delta * 6.0)
		queue_redraw()

func _draw() -> void:
	var y := size.y * 0.5 + 1.0
	var a := Vector2(4.0, y)
	var b := Vector2(30.0 + 6.0 * _lit, y)
	draw_line(a - Vector2(5, 0), b + Vector2(5, 0), Color(0.05, 0.05, 0.06), 9.0)          # its iron clamps
	for x in [a.x - 3.0, b.x]:
		draw_rect(Rect2(x, y - 6.0, 4.0, 12.0), Color(0.36, 0.27, 0.16))
	var k := 0.45 + 0.55 * _lit
	for g in [[17.0, 0.07], [10.0, 0.13], [5.5, 0.45]]:
		draw_line(a, b, Color(_tube.r, _tube.g, _tube.b, float(g[1]) * (0.35 + 1.1 * _lit)), float(g[0]))
	draw_line(a, b, _tube.lerp(Color.WHITE, 0.55 * _lit) * Color(k, k, k, 1.0), 3.0)
