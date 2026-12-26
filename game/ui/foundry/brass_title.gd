class_name BrassTitle
extends Control
## Words as a sign of cast brass with neon tubes round them (docs/new-look.md, "Pages"). They are set as text, so any word in any
## language works; no picture carries letters.

const SCALE := 2.0              # the text is drawn that much larger, so that a large screen shows clean edges
const PAD := 58.0               # room round the text for its rim and the tubes' glow

var lines: PackedStringArray = []
var _size := 120
var _left := Color(0.10, 0.95, 1.0)
var _right := Color(1.0, 0.18, 0.85)
var _tubes: Array = []          # [from, corner, end, 0 = left color or 1 = right color]
var _neon: ShaderMaterial
var _with_tubes := true
var _pad := PAD
var _mat: ShaderMaterial
var _t := 0.0
var _faulty := 0.0              # a tube with a bad contact goes out for a moment now and then

static func make(text: String, size_px: int, left := Color(0.10, 0.95, 1.0), right := Color(1.0, 0.18, 0.85), centered := false, tubes := true) -> BrassTitle:
	var b := BrassTitle.new()
	b.lines = text.split("\n")
	b._size = size_px
	b._left = left
	b._right = right
	b.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b._with_tubes = tubes
	b._pad = PAD if tubes else maxf(6.0, size_px * 0.12)
	b._build(centered)
	return b

func _build(centered: bool) -> void:
	var font: Font = Art.font("font.sign")
	var wide := 0.0
	var each: Array = []
	for l in lines:
		var w := font.get_string_size(l, HORIZONTAL_ALIGNMENT_LEFT, -1, _size).x
		each.append(w)
		wide = maxf(wide, w)
	var step := _size * 0.92
	var all := Vector2(wide + _pad * 2.0, step * lines.size() + _size * 0.18 + _pad * 2.0)
	custom_minimum_size = all
	size = all
	var view := SubViewport.new()
	view.transparent_bg = true
	view.disable_3d = true
	view.size = Vector2i(all * SCALE)
	view.render_target_update_mode = SubViewport.UPDATE_ONCE
	add_child(view)
	var rows: Array = []
	for i in lines.size():
		var l := Label.new()
		l.text = lines[i]
		l.add_theme_font_override("font", font)
		l.add_theme_font_size_override("font_size", int(_size * SCALE))
		l.add_theme_color_override("font_color", Color.WHITE)
		var x := _pad + ((wide - float(each[i])) * 0.5 if centered else 0.0)
		l.position = Vector2(x, _pad + step * i - _size * 0.10) * SCALE
		view.add_child(l)
		rows.append(Rect2(x, _pad + step * i + _size * 0.09, float(each[i]), _size * 0.72))
	var r := TextureRect.new()
	r.texture = view.get_texture()
	r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	r.size = all
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mat = ShaderMaterial.new()
	_mat.shader = preload("res://ui/foundry/brass.gdshader")
	_mat.set_shader_parameter("px", Vector2.ONE / (all * SCALE))
	_mat.set_shader_parameter("deep", _size * SCALE * 0.036)
	_mat.set_shader_parameter("left", _left)
	_mat.set_shader_parameter("right", _right)
	var metal := "res://assets/ui/foundry/brass_plate.webp"
	if ResourceLoader.exists(metal):
		_mat.set_shader_parameter("metal_tex", load(metal))
	r.material = _mat
	if _with_tubes:
		_lay_tubes(rows)
	var ys := PackedFloat32Array([-1.0, -1.0, -1.0, -1.0])
	for i in mini(4, _tubes.size()):
		ys[i] = float((_tubes[i][0] as Vector2).y) / all.y
	_mat.set_shader_parameter("tubes", ys)
	if _with_tubes:
		var glass := ColorRect.new()                   # behind the letters
		glass.size = all
		glass.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_neon = ShaderMaterial.new()
		_neon.shader = preload("res://ui/foundry/tubes.gdshader")
		_neon.set_shader_parameter("room", all)
		_neon.set_shader_parameter("thick", maxf(1.2, _size * 0.017))
		_neon.set_shader_parameter("left", _left)
		_neon.set_shader_parameter("right", _right)
		_neon.set_shader_parameter("lines", _tubes.map(func(q: Array) -> Vector4: return Vector4(q[0].x, q[0].y, q[1].x, q[1].y)))
		glass.material = _neon
		add_child(glass)
		_light(1.0)
	add_child(r)

## A tube over the first line and one under the last, each in two colors and with bent ends that go behind the letters:
## from the middle, by the corner, to the end.
func _lay_tubes(rows: Array) -> void:
	var first: Rect2 = rows[0]
	var last: Rect2 = rows[-1]
	var gap := _size * 0.115
	var bend := _size * 0.17
	for q in [[first, first.position.y - gap, 1.0], [last, last.end.y + gap, -1.0]]:
		var b: Rect2 = q[0]
		var y: float = q[1]
		var x0 := b.position.x + _size * 0.10
		var x1 := b.end.x - _size * 0.10
		var mid := (x0 + x1) * 0.5
		var hole := _size * 0.16
		var foot := Vector2(0, float(q[2]) * bend)
		_tubes.append([Vector2(mid - hole, y), Vector2(x0, y), Vector2(x0, y) + foot, 0.0])
		_tubes.append([Vector2(mid + hole, y), Vector2(x1, y), Vector2(x1, y) + foot, 1.0])

func _process(delta: float) -> void:
	if not _with_tubes:
		return
	_t += delta
	# steady for some seconds, then a short stutter
	var cycle := fposmod(_t, 9.0)
	var off := 0.0
	if cycle > 7.9 and cycle < 8.35:
		off = 0.85 if sin(cycle * 70.0) > -0.2 else 0.1
	if absf(off - _faulty) > 0.01:
		_faulty = off
		_light(1.0 - _faulty)

func _light(last: float) -> void:
	var ends: Array = []
	for i in _tubes.size():
		var q: Array = _tubes[i]
		ends.append(Vector4(q[2].x, q[2].y, last if i == _tubes.size() - 1 else 1.0, q[3]))
	_neon.set_shader_parameter("ends", ends)
