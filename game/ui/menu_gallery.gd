extends Control
## A scene lives only as long as its shot. The only overlap is the dissolve.
## All shots are silent game captures. Labels stay live, like the rest of the menu.

const DIR := "res://assets/ui/gallery/"
const SHOTS := [
	["fall", "Hackers vs Suits", "Bring down a gunship"],
	["build", "Breakers", "Build a base"],
	["lamps", "Lamplighters vs Caravan", "Hold the light"],
	["orders", "Language model", "Orders from the Suits"],
	["walk", "Caravan", "Move your headquarters"],
	["wrecks", "Breakers", "Salvage the wrecks"],
]
const OPEN := 2.6
const HOLD := 4.65
const FADE := 0.85
const SHADE := preload("res://ui/gallery.gdshader")

var city: Variant  # the opening picture or the first look's 3D city
var notice_visible: Callable
var _slide := -1
var _first := 0
var _elapsed := 0.0
var _current: Control
var _outgoing: Control
var _caption: VBoxContainer
var _order: PanelContainer
var _stills := false
var _painting: TextureRect
var _sample := 0.0
var _frames := 0

func reduced() -> bool:
	return _stills

func _exit_tree() -> void:
	if is_instance_valid(city):
		city.show()

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_stills = OS.has_feature("web") or Settings.get_value("render", "reduce_motion", false) or Settings.get_value("render", "slow_card", false)
	if _stills and city is TitleArt:
		# Show just the painting, without the falling ship, camera drift or lightning.
		_painting = TextureRect.new()
		_painting.texture = load(TitleArt.DIR + "title_street.webp")
		_painting.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_painting.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		_painting.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_painting.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		add_child(_painting)
		city.hide()
	_caption = VBoxContainer.new()
	_caption.z_index = 1  # above the first look's menu gradient
	_caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_caption.position = Vector2(555, 727)
	_caption.size = Vector2(470, 118)
	_caption.add_theme_constant_override("separation", 0)
	add_child(_caption)
	for i in 2:
		var l := UiTheme.label("", 24 if i == 0 else 40, Art.CYAN if i == 0 else Color("ffe1a8"))
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		if i == 1 and Art.font("font.sign"):
			l.add_theme_font_override("font", Art.font("font.sign"))
		l.add_theme_constant_override("outline_size", 6)
		l.add_theme_color_override("font_outline_color", Color("070c14"))
		_caption.add_child(l)

# The replay is filmed without a HUD. Typeset one recorded decision in the free
# corner so it stays legible even on a small screen. Excerpt from the Suits’ plan at
# tick 6620 and their attack_move at tick 7178, targeting the Hackers’ HQ.
func _order_card() -> PanelContainer:
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_theme_stylebox_override("panel", UiTheme.panel(Art.MAGENTA))
	panel.position = Vector2(1040, 125)
	panel.size = Vector2(490, 0)
	var v := VBoxContainer.new()
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_theme_constant_override("separation", 10)
	panel.add_child(v)
	var heading := UiTheme.label("P2  Suits     ·     qwen3.5:4b", 26, Art.MAGENTA.lightened(0.35))
	v.add_child(heading)
	var plan := UiTheme.label('"... a decisive assault on the enemy HQ ..."', 28, Art.TEXT)
	plan.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	plan.custom_minimum_size.x = 450
	v.add_child(plan)
	v.add_child(UiTheme.label("Attack move    (10, 10)", 24, Art.CYAN))
	return panel

func _process(delta: float) -> void:
	_elapsed += delta
	# Ignore startup and occasional bad frames. A slow stretch switches the next shot to stills.
	if not _stills and (_slide >= 0 or _elapsed > 0.5):
		_sample += delta
		_frames += 1
		if _sample >= 2.0:
			_stills = _frames / _sample < 22.0
			_sample = 0.0
			_frames = 0
	if _elapsed >= (OPEN if _slide < 0 else HOLD):
		_advance()
	var a := smoothstep(0.0, FADE, _elapsed)
	if _current:
		_current.modulate.a = a
		if a >= 1.0 and city.visible:
			city.hide()
	if _outgoing:
		if not _current:
			_outgoing.modulate.a = 1.0 - a
		if a >= 1.0:
			_outgoing.queue_free()
			_outgoing = null
	if _slide >= 0:
		_caption.modulate.a = smoothstep(0.15, FADE, _elapsed) * smoothstep(0.0, 0.42, HOLD - _elapsed)
	else:
		_caption.modulate.a = 0.0
	if _order:
		_order.visible = not notice_visible.call()
		_order.modulate.a = _caption.modulate.a

func _advance() -> void:
	_elapsed = 0.0
	_outgoing = _current
	_current = null
	if _order:
		_order.queue_free()
		_order = null
	_slide += 1
	if _slide == SHOTS.size():
		if not _painting:
			city.show()
		_slide = -1
		_first = (_first + 3) % SHOTS.size()
		return
	var shot: Array = SHOTS[(_first + _slide) % SHOTS.size()]
	var path := DIR + str(shot[0])
	if _stills or not ResourceLoader.exists(path + ".ogv"):
		var picture := TextureRect.new()
		picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		picture.texture = load(path + ".webp")
		_current = picture
	else:
		var player := VideoStreamPlayer.new()
		player.expand = true
		player.stream = load(path + ".ogv")
		player.autoplay = true
		_current = player
	_current.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_current.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var shade := ShaderMaterial.new()
	shade.shader = SHADE
	_current.material = shade
	add_child(_current)
	if shot[0] == "orders":
		_order = _order_card()
		add_child(_order)
	for i in 2:
		(_caption.get_child(i) as Label).text = shot[i + 1]
