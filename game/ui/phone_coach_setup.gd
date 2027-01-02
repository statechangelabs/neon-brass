extends Control
## Small, phone-safe setup for a coached OpenAI-compatible model seat.

signal start_match(options: Dictionary)
signal back

const Http := preload("res://ai/net/ai_http.gd")

var _panel: PanelContainer
var _base_url: LineEdit
var _model: LineEdit
var _key: LineEdit
var _strategy: LineEdit
var _validation: Label
var _back: Button
var _start: Button

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	theme = UiTheme.get_theme()
	_panel = PanelContainer.new()
	_panel.add_theme_stylebox_override("panel", UiTheme.box(Color(0.025, 0.035, 0.065, 0.96), Art.BRASS_DARK, 1, 6, 12))
	add_child(_panel)
	var stack := VBoxContainer.new()
	stack.add_theme_constant_override("separation", 8)
	_panel.add_child(stack)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	stack.add_child(scroll)
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 8)
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(body)
	var title := UiTheme.neon_label("COACH A MODEL", 30, Art.CYAN)
	body.add_child(title)
	var intro := UiTheme.label("Connect to a reachable OpenAI-compatible model server. This phone sends match observations and your coach orders to that endpoint.", 15, Art.TEXT)
	intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(intro)
	_base_url = _field(body, "Server URL", "https://your-model-server/v1", false, 2048)
	_model = _field(body, "Model ID", "model-id", false, 256)
	_key = _field(body, "API key (optional)", "Only used for this match; never saved", true, 1024)
	_strategy = _field(body, "Starting strategy (optional)", "What should this model prioritize?", false, AiOrders.NOTES_MAX_CHARS)
	_validation = UiTheme.label("", 12, Art.TEXT_DIM)
	_validation.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_validation.visible = false
	body.add_child(_validation)
	var local := UiTheme.label("Use an endpoint reachable from this phone. No request is sent until Start. Remote providers can charge; a local server can run without a key.", 13, Art.TEXT_DIM)
	local.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_child(local)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	stack.add_child(row)
	_back = UiTheme.button("‹ Back", func(): back.emit())
	_back.custom_minimum_size = Vector2(120, 48)
	row.add_child(_back)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(spacer)
	_start = UiTheme.button("START COACHED MATCH ›", _start_match_now)
	_start.custom_minimum_size = Vector2(240, 50)
	_start.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_start.disabled = true
	row.add_child(_start)
	_base_url.text_changed.connect(func(_text): _refresh_start())
	_model.text_changed.connect(func(_text): _refresh_start())
	get_viewport().size_changed.connect(_layout)
	_layout()

func _field(body: VBoxContainer, title: String, placeholder: String, secret: bool, limit: int) -> LineEdit:
	var wrap := VBoxContainer.new()
	wrap.add_theme_constant_override("separation", 4)
	body.add_child(wrap)
	var label := UiTheme.label(title, 15, Art.AMBER)
	wrap.add_child(label)
	var field := LineEdit.new()
	field.placeholder_text = placeholder
	field.secret = secret
	field.custom_minimum_size = Vector2(0, 44)
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	field.max_length = limit
	wrap.add_child(field)
	return field

func _refresh_start() -> void:
	if _start != null:
		var endpoint := Http.validate_base_url(_base_url.text)
		var model_ok := Http.valid_model_id(_model.text)
		_start.disabled = not bool(endpoint.ok) or not model_ok
		_validation.text = str(endpoint.error) if not endpoint.ok else ("Enter a valid model ID." if not model_ok else "")
		_validation.visible = _validation.text != ""

func _start_match_now() -> void:
	var url := _base_url.text.strip_edges()
	var model := _model.text.strip_edges()
	var endpoint := Http.validate_base_url(url)
	if not bool(endpoint.ok) or not Http.valid_model_id(model):
		return
	start_match.emit({"base_url": str(endpoint.url), "model": model, "api_key": _key.text,
		"strategy": _strategy.text.strip_edges().substr(0, AiOrders.NOTES_MAX_CHARS)})

func _layout() -> void:
	if _panel == null:
		return
	var view := get_viewport_rect().size
	var safe := _safe_rect(view)
	var w := minf(640.0, maxf(280.0, safe.size.x - 32.0))
	var h := minf(640.0, maxf(260.0, safe.size.y - 32.0))
	_back.custom_minimum_size.x = 90.0 if safe.size.x < safe.size.y else 120.0
	_start.custom_minimum_size.x = 0.0 if safe.size.x < safe.size.y else 240.0
	_panel.position = safe.position + (safe.size - Vector2(w, h)) * 0.5
	_panel.size = Vector2(w, h)

func _safe_rect(view: Vector2) -> Rect2:
	if not OS.has_feature("ios"):
		return Rect2(Vector2(18, 18), Vector2(maxf(1, view.x - 36), maxf(1, view.y - 36)))
	var screen := DisplayServer.screen_get_size()
	var safe := DisplayServer.get_display_safe_area()
	if screen.x <= 0 or screen.y <= 0 or safe.size.x <= 0 or safe.size.y <= 0:
		return Rect2(Vector2(18, 18), Vector2(maxf(1, view.x - 36), maxf(1, view.y - 36)))
	var scale := view / Vector2(screen)
	return Rect2(Vector2(safe.position) * scale, Vector2(safe.size) * scale)
