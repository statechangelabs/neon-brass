class_name OnlineMenu
extends Control
## Main menu › Online (docs/online.md, #74): play another person on another computer.
##   Create match    pick your seat and the rules, get a code to share, wait for the other player
##   Join with code  pick your seat, type the code
##   Quick match     pick your seat, wait in the queue for the next player looking for a match
## Seat pages are MatchSetup in online mode (one seat, yours). Once the server starts the match this emits
## start_online(client, me) and main.gd moves the client into the game screen.

signal start_online(client: OnlineClient, me: Dictionary)
signal back

## The server for this session (the field on the first page changes it); "" = OnlineClient.default_server().
static var server_override := ""

var _page: Control
var _client: OnlineClient
var _me: Dictionary = {}
var _status: Label
var _server_edit: LineEdit
var _http: HTTPRequest
var _lobby_title: Label
var _lobby_code: Label
var _lobby_line: Label
var _lobby_hint: Label
var _lobby_buttons: HBoxContainer
var _lobby_t0 := 0
var _expires_at := 0
var _searching := false
## Test hook (ui/dev and screenshots): open this page first ("create" | "join" | "quick").
var first_page := ""


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if first_page != "":
		_open_setup(first_page)
	else:
		_build_choose()


static func server() -> String:
	return server_override if server_override != "" else OnlineClient.default_server()


func _clear() -> void:
	if _page:
		_page.queue_free()
		_page = null


func _panel(w: float, h: float) -> VBoxContainer:
	_clear()
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", BrassPlate.panel())
	p.set_anchors_preset(Control.PRESET_CENTER)
	p.offset_left = -w * 0.5
	p.offset_right = w * 0.5
	p.offset_top = -h * 0.5
	p.offset_bottom = h * 0.5
	p.grow_horizontal = Control.GROW_DIRECTION_BOTH
	p.grow_vertical = Control.GROW_DIRECTION_BOTH
	add_child(p)
	_page = p
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 14)
	p.add_child(v)
	return v


# ------------------------------------------------------------------ page 1: choose
func _build_choose() -> void:
	var v := _panel(760, 560)
	v.add_child(BrassPlate.heading("Play online", 34, Art.CYAN))
	var intro := UiTheme.label("Play someone on another computer. Each of you picks your own seat on your own machine: play by hand, or field a scripted bot, a local model or a Remote API model with your own key.", UiTheme.FS_BODY, Art.TEXT)
	intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(intro)
	for item in [
		["Create match", func(): _open_setup("create"), "Pick the rules and your seat, then share the code you get"],
		["Join with code", func(): _open_setup("join"), "Type the code another player shared with you"],
		["Quick match", func(): _open_setup("quick"), "Play the next person who is also looking for a match"],
	]:
		var b := UiTheme.button(item[0], item[1], item[2])
		b.custom_minimum_size = Vector2(340, 52)
		b.add_theme_font_size_override("font_size", UiTheme.FS_MENU_BUTTON)
		b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		v.add_child(b)
		var d := UiTheme.label(item[2], UiTheme.FS_SMALL, Art.TEXT_DIM)
		v.add_child(d)
	var sh := HBoxContainer.new()
	sh.add_theme_constant_override("separation", 10)
	sh.add_child(UiTheme.label("Server", UiTheme.FS_SMALL, Art.TEXT_DIM))
	_server_edit = LineEdit.new()
	_server_edit.text = server()
	_server_edit.placeholder_text = "wss://… (docs/online.md)"
	_server_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_server_edit.text_submitted.connect(func(t: String) -> void:
		server_override = t.strip_edges()
		_check_server())
	_server_edit.focus_exited.connect(func() -> void:
		if _server_edit.text.strip_edges() != server():
			server_override = _server_edit.text.strip_edges()
			_check_server())
	sh.add_child(_server_edit)
	v.add_child(sh)
	_status = UiTheme.label("", UiTheme.FS_SMALL, Art.TEXT_DIM)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_status)
	var bk := UiTheme.button("‹ Back", func(): back.emit())
	BrassPlate.dress(bk, false)
	bk.custom_minimum_size = Vector2(130, 42)
	bk.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	v.add_child(bk)
	_check_server()


## GET <server>/v1/status: shows whether the server answers and how many players are in the quick-match queue.
func _check_server() -> void:
	if _status == null:
		return
	var base := server()
	if base == "":
		_status.text = "No match server is set: type its address above (docs/online.md)."
		_status.add_theme_color_override("font_color", Art.AMBER)
		return
	var url := base.replace("wss://", "https://").replace("ws://", "http://").trim_suffix("/")
	if not url.begins_with("http"):
		url = "https://" + url
	_status.text = "Checking %s…" % url
	_status.add_theme_color_override("font_color", Art.TEXT_DIM)
	if _http == null:
		_http = HTTPRequest.new()
		_http.timeout = 8.0
		add_child(_http)
		_http.request_completed.connect(_on_status)
	_http.cancel_request()
	_http.request(url + "/v1/status")


func _on_status(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if _status == null or not is_instance_valid(_status):
		return
	var d: Variant = JSON.parse_string(body.get_string_from_utf8()) if result == HTTPRequest.RESULT_SUCCESS else null
	if code == 200 and d is Dictionary and bool(d.get("ok", false)):
		var n := int(d.get("searching", 0))
		_status.text = "● Server online · %s" % ("1 player is waiting for a quick match" if n == 1 else "%d players waiting for a quick match" % n)
		_status.add_theme_color_override("font_color", Art.LIME)
		if int(d.get("proto", OnlineClient.PROTO)) != OnlineClient.PROTO:
			_status.text = "The server speaks a different online protocol: update the game."
			_status.add_theme_color_override("font_color", Art.AMBER)
	else:
		_status.text = "✗ Can't reach the match server (%s). Check your connection or the address." % (
			"HTTP %d" % code if code > 0 else "no answer")
		_status.add_theme_color_override("font_color", Color(1, 0.45, 0.45))


# ------------------------------------------------------------------ page 2: your seat
func _open_setup(mode: String) -> void:
	_clear()
	var s := MatchSetup.new()
	s.online = mode
	s.start.connect(func(cfg: Dictionary) -> void: _go(mode, s, cfg))
	s.back.connect(_build_choose)
	add_child(s)
	_page = s
	for arg in OS.get_cmdline_user_args():   # screenshots: --online-seat="Remote API model"
		if arg.begins_with("--online-seat="):
			s.select_controller(0, arg.substr(14))


func _go(mode: String, setup: MatchSetup, cfg: Dictionary) -> void:
	var p0: Dictionary = cfg.players[0]
	_me = {"faction": str(p0.faction), "controller": (p0.controller as Dictionary).duplicate(true)}
	var rules := setup.online_rules()
	var code := setup.online_code()
	_client = OnlineClient.new()
	_client.server = server()
	add_child(_client)
	_client.lobby.connect(_on_lobby)
	_client.failed.connect(_on_failed)
	_client.started.connect(_on_started)
	var seat := OnlineClient.seat_summary(_me.faction, _me.controller, _seat_label(_me.controller))
	_build_lobby(mode, code)
	match mode:
		"create": _client.create(seat, rules)
		"join": _client.join(code, seat)
		"quick": _client.quick(seat)


## A short description of a seat for the other player's screen.
static func _seat_label(c: Dictionary) -> String:
	match str(c.get("type", "human")):
		"human": return "Human"
		"scripted": return "Scripted bot"
		"llm": return "Local model"
		"remote_api": return "Remote API · %s" % str(c.get("provider", "")).capitalize()
		"webmcp": return "AI agent (WebMCP)"
	return str(c.get("type", ""))


# ------------------------------------------------------------------ page 3: lobby
func _build_lobby(mode: String, code: String) -> void:
	var v := _panel(720, 460)
	_lobby_t0 = Time.get_ticks_msec()
	_searching = mode == "quick"
	_lobby_title = UiTheme.neon_label({"create": "YOUR MATCH CODE", "join": "JOINING", "quick": "QUICK MATCH"}.get(mode, ""), 30, Art.CYAN)
	v.add_child(_lobby_title)
	_lobby_code = UiTheme.neon_label(code if mode == "join" else "", 72, Art.MAGENTA)
	_lobby_code.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(_lobby_code)
	_lobby_line = UiTheme.label("Connecting to the match server…", UiTheme.FS_BODY, Art.TEXT)
	_lobby_line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_lobby_line.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(_lobby_line)
	_lobby_hint = UiTheme.label("", UiTheme.FS_SMALL, Art.TEXT_DIM)
	_lobby_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_lobby_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(_lobby_hint)
	var sp := Control.new()
	sp.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(sp)
	_lobby_buttons = HBoxContainer.new()
	_lobby_buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	_lobby_buttons.add_theme_constant_override("separation", 14)
	v.add_child(_lobby_buttons)
	_set_buttons([["Cancel", _cancel]])


func _set_buttons(items: Array) -> void:
	for c in _lobby_buttons.get_children():
		c.queue_free()
	for it in items:
		var b := UiTheme.button(it[0], it[1])
		b.custom_minimum_size = Vector2(180, 46)
		_lobby_buttons.add_child(b)


func _cancel() -> void:
	if _client:
		_client.cancel()
		_client.queue_free()
		_client = null
	_build_choose()


func _on_lobby(state: String, info: Dictionary) -> void:
	if _lobby_line == null or not is_instance_valid(_lobby_line):
		return
	match state:
		"connecting":
			_lobby_line.text = "Connecting to %s…" % str(info.get("server", "the match server"))
		"waiting":
			_lobby_code.text = str(info.code)
			_expires_at = Time.get_ticks_msec() + int(info.get("expires_ms", 600000))
			_lobby_line.text = ("Share this code with the other player. They open Online › Join with code and type it." if int(info.get("seats", 2)) == 2
				else "Share this code with the %d other players. They open Online › Join with code and type it." % (int(info.seats) - 1))
			_set_buttons([["Copy code", func(): DisplayServer.clipboard_set(str(info.code)); _lobby_hint.text = "Copied."], ["Cancel", _cancel]])
		"peer_joined":
			_lobby_line.text = "The other player is in: starting…"
			_expires_at = 0
		"joined_some":   # three or four seats (docs/seats.md)
			_lobby_line.text = "%d of %d players are here. The match starts when all are." % [int(info.filled), int(info.seats)]
		"peer_left":
			_lobby_line.text = "The other player left before the start. The code still works: share it again."
			_expires_at = Time.get_ticks_msec() + 60000 if _expires_at == 0 else _expires_at
		"searching":
			_lobby_line.text = "Searching for an opponent…"
		"matched":
			_searching = false
			_lobby_code.text = str(info.get("code", ""))
			_lobby_line.text = "Found one: starting…"


func _on_failed(_error: String, message: String) -> void:
	if _lobby_line == null or not is_instance_valid(_lobby_line):
		return
	_searching = false
	_expires_at = 0
	_lobby_title.text = "CAN'T START"
	_lobby_title.add_theme_color_override("font_color", Color(1, 0.35, 0.35))
	_lobby_line.text = message
	_lobby_hint.text = "Server: %s" % server()
	_set_buttons([["‹ Back", _cancel]])


func _on_started(_msg: Dictionary) -> void:
	_searching = false
	_expires_at = 0
	var c := _client
	_client = null
	remove_child(c)
	start_online.emit(c, _me)


func _process(_delta: float) -> void:
	if _lobby_hint == null or not is_instance_valid(_lobby_hint):
		return
	var now := Time.get_ticks_msec()
	if _expires_at > 0:
		var left := maxi(0, (_expires_at - now) / 1000)
		_lobby_hint.text = "Waiting for the other player · the code expires in %d:%02d" % [left / 60, left % 60]
	elif _searching:
		var secs := (now - _lobby_t0) / 1000
		_lobby_hint.text = "Waiting %d:%02d · the server pairs you with the next player who looks for a match (gives up after 10 minutes)" % [secs / 60, secs % 60]
