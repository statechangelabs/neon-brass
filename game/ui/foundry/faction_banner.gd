class_name FactionBanner
extends Control
## The leader of a side and its name in brass, on the match setup page of the new look (docs/new-look.md, "Pages").

const FACES := {"suits": 0.36, "hackers": 0.42, "breakers": 0.42, "lamplighters": 0.50, "caravan": 0.42}   # how far down the drawing the eyes are

var _side := ""
var _tall := 0.0
var _face := TextureRect.new()
var _name: BrassTitle

static func make() -> FactionBanner:
	var b := FactionBanner.new()
	b.clip_contents = true
	b.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b._face.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	b._face.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	b._face.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	b._face.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(b._face)
	b.resized.connect(b._fit)
	return b

func show_side(side: String, tall: float) -> void:
	if side == _side and is_equal_approx(tall, _tall):
		return
	_tall = tall
	custom_minimum_size.y = tall
	var pic := TitleArt.DIR + "portrait_%s.webp" % side
	visible = ResourceLoader.exists(pic)
	if side != _side and visible:
		var a := AtlasTexture.new()
		a.atlas = load(pic)
		_face.texture = a
	_side = side
	_fit()

## The head stays in the picture, whatever the banner's shape.
func _fit() -> void:
	if size.x <= 0.0 or _face.texture == null:
		return
	var a := _face.texture as AtlasTexture
	var full: Vector2 = a.atlas.get_size()
	var h := minf(full.y, full.x * size.y / size.x)
	a.region = Rect2(0, clampf(full.y * float(FACES.get(_side, 0.4)) - h * 0.5, 0.0, full.y - h), full.x, h)
	# the name takes the empty right side of the drawing, as large as it fits
	var words := str(GameData.faction_info(_side).get("title", _side.to_upper())).replace(" ", "\n")
	var tall_letters := 60 if _tall > 120.0 else 34
	var room := size.x * 0.44
	var wide := 0.0
	for w in words.split("\n"):
		wide = maxf(wide, (Art.font("font.sign") as Font).get_string_size(w, HORIZONTAL_ALIGNMENT_LEFT, -1, tall_letters).x)
	var letters := int(tall_letters * minf(1.0, room / maxf(wide, 1.0)))
	if _name == null or _name.name != StringName("%s_%d" % [_side, letters]):
		if _name:
			_name.queue_free()
		_name = BrassTitle.make(words, letters, Art.CYAN, Art.MAGENTA, false, false)
		_name.name = "%s_%d" % [_side, letters]
		add_child(_name)
	_name.position = Vector2(size.x * 0.54, (size.y - _name.size.y) * 0.5)
