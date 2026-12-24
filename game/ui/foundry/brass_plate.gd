class_name BrassPlate
extends RefCounted
## Iron and brass for the panels and buttons of the new look (docs/new-look.md, "Pages"): drawn frames that stretch between their
## corners. The words on them stay text.

const FRAME := TitleArt.DIR + "ui_frame.webp"
const PLATE := TitleArt.DIR + "ui_plate.webp"

static var _boxes := {}

static func there() -> bool:
	return Look.on("foundry") and ResourceLoader.exists(FRAME) and ResourceLoader.exists(PLATE)

## A picture stretched between its corners: `edge` pixels of it stay as they are on each side.
static func _box(pic: String, edge: Vector2, inside: Vector2, tint := Color.WHITE) -> StyleBoxTexture:
	var key := "%s %s" % [pic, tint.to_html()]
	if not _boxes.has(key):
		var b := StyleBoxTexture.new()
		b.texture = load(pic)
		b.texture_margin_left = edge.x
		b.texture_margin_right = edge.x
		b.texture_margin_top = edge.y
		b.texture_margin_bottom = edge.y
		b.content_margin_left = inside.x
		b.content_margin_right = inside.x
		b.content_margin_top = inside.y
		b.content_margin_bottom = inside.y
		b.modulate_color = tint
		_boxes[key] = b
	return _boxes[key]

## The frame of a page's panel, with dark glass in it; in the first look the panel it always had.
static func panel(accent := Art.CYAN.darkened(0.4)) -> StyleBox:
	return UiTheme.panel(accent) if not there() else _box(FRAME, Vector2(30, 30), Vector2(30, 24))

## A plate of iron by itself, for the clock.
static func plate() -> StyleBox:
	return _box(PLATE, Vector2(24, 20), Vector2(26, 6), Color(1.05, 1.0, 0.92))

## A button becomes a plate of iron; the main one of a page is larger and of brighter brass.
static func dress(b: Button, main: bool) -> void:
	if not there():
		return
	var inside := Vector2(34 if main else 24, 12 if main else 9)
	var e := Vector2(24, 20)
	b.add_theme_stylebox_override("normal", _box(PLATE, e, inside, Color(1.25, 1.12, 0.92) if main else Color(0.92, 0.92, 0.95)))
	b.add_theme_stylebox_override("hover", _box(PLATE, e, inside, Color(1.75, 1.55, 1.25)))
	b.add_theme_stylebox_override("pressed", _box(PLATE, e, inside, Color(0.7, 0.68, 0.66)))
	var f := Art.font("font.sign")
	if f:
		b.add_theme_font_override("font", f)
	b.add_theme_font_size_override("font_size", 34 if main else 25)
	b.add_theme_color_override("font_color", Color(1.0, 0.82, 0.52) if main else Color(0.80, 0.70, 0.56))
	b.add_theme_color_override("font_hover_color", Color(1.0, 0.94, 0.82))
	b.add_theme_color_override("font_outline_color", Color(0.01, 0.01, 0.015, 0.9))
	b.add_theme_constant_override("outline_size", 6)
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER

## The same frame round the panels of a running match, close to what they hold.
static func small() -> StyleBox:
	var key := "small"
	if not _boxes.has(key):
		var b := (panel() as StyleBoxTexture).duplicate() as StyleBoxTexture
		b.content_margin_left = 19.0
		b.content_margin_right = 19.0
		b.content_margin_top = 18.0
		b.content_margin_bottom = 18.0
		_boxes[key] = b
	return _boxes[key]

## The heading of a page.
static func heading(text: String, size_px: int, color: Color) -> Control:
	if not there():
		return UiTheme.neon_label(text, size_px, color)
	var h := BrassTitle.make(text.to_upper(), int(size_px * 1.4), color, color, false, false)
	h.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	return h
