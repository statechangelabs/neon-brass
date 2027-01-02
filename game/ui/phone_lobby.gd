extends Control
## Phone-first entry for watching bot matches, the night shift, and configured model coaches.

signal watch_bots
signal night_shift
signal coach_setup

const CITY := "res://assets/ui/foundry/title_street.webp"

var _stack: VBoxContainer
var _buttons: Array[Button] = []
var _footer: Label

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	theme = UiTheme.get_theme()
	var painting := TextureRect.new()
	painting.texture = load(CITY)
	painting.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	painting.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	painting.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	painting.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(painting)
	var shade := ColorRect.new()
	shade.color = Color(0.015, 0.02, 0.045, 0.78)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(shade)
	_stack = VBoxContainer.new()
	_stack.add_theme_constant_override("separation", 10)
	_stack.alignment = BoxContainer.ALIGNMENT_CENTER
	_stack.set_anchors_preset(Control.PRESET_TOP_LEFT)
	add_child(_stack)
	var title := UiTheme.neon_label("NEON BRASS", 38, Art.MAGENTA)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_stack.add_child(title)
	var intro := UiTheme.label("A city at war. Two commanders. Your view.", 16, Art.TEXT)
	intro.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_stack.add_child(intro)
	_add_choice("WATCH TWO BOTS", "Start a Depth match between scripted commanders.", func(): watch_bots.emit())
	_add_choice("COACH A MODEL", "Choose a model and send it live orders.", func(): coach_setup.emit())
	_add_choice("NIGHT SHIFT SKIRMISH", "Watch the canal defence scenario with two bots.", func(): night_shift.emit())
	_footer = UiTheme.label("Drag to orbit and pan  ·  pinch to zoom  ·  double-tap to jump", 13, Art.TEXT_DIM)
	_footer.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_footer.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_stack.add_child(_footer)
	get_viewport().size_changed.connect(_layout)
	_layout()

func _add_choice(title: String, detail: String, action: Callable) -> void:
	var button := UiTheme.button(title + "\n" + detail, action, detail)
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	button.add_theme_font_size_override("font_size", 18)
	button.custom_minimum_size = Vector2(0, 76)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_buttons.append(button)
	_stack.add_child(button)

func _layout() -> void:
	if _stack == null:
		return
	var view := get_viewport_rect().size
	var safe := _safe_rect(view)
	var compact := safe.size.y < 520.0
	var width := minf(620.0, safe.size.x - 32.0)
	var button_height := 61.0 if compact else 76.0
	for button in _buttons:
		button.custom_minimum_size.y = button_height
		button.add_theme_font_size_override("font_size", 15 if compact else 18)
	_stack.add_theme_constant_override("separation", 7 if compact else 10)
	_stack.custom_minimum_size = Vector2(width, 0)
	_stack.size = Vector2(width, _stack.get_combined_minimum_size().y)
	_stack.position = Vector2(safe.position.x + (safe.size.x - width) * 0.5,
		safe.position.y + (safe.size.y - _stack.size.y) * 0.5)

func _safe_rect(view: Vector2) -> Rect2:
	if not OS.has_feature("ios"):
		return Rect2(Vector2(18, 18), Vector2(maxf(1, view.x - 36), maxf(1, view.y - 36)))
	var screen := DisplayServer.screen_get_size()
	var safe := DisplayServer.get_display_safe_area()
	if screen.x <= 0 or screen.y <= 0 or safe.size.x <= 0 or safe.size.y <= 0:
		return Rect2(Vector2(18, 18), Vector2(maxf(1, view.x - 36), maxf(1, view.y - 36)))
	var scale := view / Vector2(screen)
	return Rect2(Vector2(safe.position) * scale, Vector2(safe.size) * scale)
