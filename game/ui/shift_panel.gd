class_name ShiftPanel
extends Control
## What a guided shift says on the screen (docs/first-shift.md): the step's name, a line in the voice of the game, and one
## sentence on what to do now, which follows what the player has in hand. It also points at the thing that is meant, with an
## arrow at the edge when it is out of the picture. The words are in the shift's file (game/data/shifts/); names, prices and
## keys in them are {tokens}, filled here from the rules and the key tables. It only reads the match and never writes to it.

const FIRST := "res://data/shifts/first_shift.json"
const WIDE := 470.0
const SAID_SECS := 7.0           # how long the word on the last step stays
const AMBER := Color(1.0, 0.78, 0.40)

var gs: GameScreen
var _box: PanelContainer
var _said: Label
var _title: Label
var _say: Label
var _do: Label
var _bar: ProgressBar
var _step := -1
var _late := false
var _said_t := 0.0
var _t := 0.0
var _marks: Array = []           # [Vector3, ...] to point at
var _ring := {}                  # zone of the step's order, {} for none
var _again := 0.0


## The config of the guided first match, for a human in seat 0.
static func config() -> Dictionary:
	var c := MatchSetup.quick_config("hackers", "suits", {"type": "human"}, {})
	c["scenario"] = FIRST
	c.erase("map")
	c["trace_path"] = str(c.trace_path).replace("/ui_", "/shift_")
	c["replay_path"] = str(c.replay_path).replace("/ui_", "/shift_")
	return c

## The match that is offered after it.
static func next_match() -> Dictionary:
	return MatchSetup.default_quick_config("hackers", "suits", {"type": "human"}, {"type": "scripted", "level": "easy"})

func setup(p_gs: GameScreen) -> void:
	gs = p_gs
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_box = PanelContainer.new()
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.add_theme_stylebox_override("panel", MatchPanels.card(AMBER) if MatchPanels.there() else UiTheme.panel(Art.BRASS))
	_box.position = Vector2(12, 62 if MatchPanels.there() else 52)
	_box.custom_minimum_size = Vector2(WIDE, 0)
	add_child(_box)
	var v := VBoxContainer.new()
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_theme_constant_override("separation", 6)
	_box.add_child(v)
	_said = _line(v, 16, Art.LIME)
	_title = UiTheme.neon_label("", 26, AMBER)
	var f := Art.font("font.sign") if MatchPanels.there() else null
	if f:
		_title.add_theme_font_override("font", f)
		_title.add_theme_font_size_override("font_size", 32)
	v.add_child(_title)
	_say = _line(v, 17, Color(0.80, 0.80, 0.78))
	_do = _line(v, 20, Color(1.0, 0.93, 0.80))
	_do.add_theme_font_override("font", UiTheme.bold_font())
	_bar = ProgressBar.new()
	_bar.custom_minimum_size = Vector2(0, 8)
	_bar.show_percentage = false
	_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bar.add_theme_stylebox_override("background", UiTheme.box(Color(0.05, 0.05, 0.06), Art.BRASS_DARK, 1, 2, 0))
	_bar.add_theme_stylebox_override("fill", UiTheme.box(AMBER, AMBER, 0, 2, 0))
	v.add_child(_bar)
	refresh()

func _line(under: Control, px: int, color: Color) -> Label:
	var l := UiTheme.label("", px, color)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.custom_minimum_size = Vector2(WIDE - 26, 0)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	under.add_child(l)
	return l

func _spec() -> Dictionary:
	return gs.config.get("scenario", {}) if gs.config.get("scenario") is Dictionary else {}

func _process(delta: float) -> void:
	_t += delta
	_said_t -= delta
	_again -= delta
	if _again <= 0.0:
		_again = 0.15
		refresh()
	queue_redraw()

func refresh() -> void:
	var b: Dictionary = gs.sim.scenario_result().get("shift", {})
	var steps: Array = _spec().get("steps", [])
	var i := int(b.get("index", 0))
	visible = not gs.hud.cinematic and not gs._ended and i < steps.size()
	if not visible:
		return
	var s: Dictionary = steps[i]
	if i != _step:
		_step = i
		_late = false
		_title.text = fill(str(s.title), s, b)
		_say.text = fill(str(s.get("say_hq", s.say) if str(b.burst) == "hq" else s.say), s, b)
		if i > 0:
			AudioManager.sfx("ui.confirm", -6.0, 0.0)
			_box.modulate = Color(1.6, 1.5, 1.3)
			_box.create_tween().tween_property(_box, "modulate", Color.WHITE, 0.7)
	if bool(b.late) and not _late:
		_late = true
		_said.text = fill(str(s.get("help", "")), s, b)
		_said_t = SAID_SECS
	_said.visible = _said_t > 0.0 and _said.text != ""
	var n := pick(s, b)
	_do.text = fill(str(n.get("text", "")), s, b)
	_do.visible = _do.text != ""
	_find_marks(str(n.get("mark", "")), b)
	_bar.max_value = int(b.get("need", 1))
	_bar.value = int(b.get("have", 0))
	_bar.visible = b.has("need")
	_box.reset_size()

## The first hint of a step whose moment it is.
func pick(s: Dictionary, b: Dictionary) -> Dictionary:
	for n: Dictionary in s.get("now", []):
		if holds(str(n.when), b):
			if str(n.get("mark", "")) == "build":
				for m: Dictionary in s.get("build", []):
					if holds(str(m.when), b):
						return m
			return n
	return {}

func holds(when: String, _b: Dictionary) -> bool:
	var what := when.get_slice(" ", 1) if " " in when else ""
	match when.get_slice(" ", 0):
		"": return true
		"placing": return gs.mode == "build"
		"aiming": return gs.mode == "attack_move"
		"digging": return _mine("worker").any(func(v: EntityVisual) -> bool: return str(v.data.get("state", "")) in ["gathering", "returning"] or _orders(v.id) == "gather")
		"picked": return gs.selection.any(func(id: int) -> bool: return _is(id, what))
		"none": return not _mine(what).any(func(v: EntityVisual) -> bool: return v.kind == "unit" or float(v.data.get("progress", 1.0)) >= 1.0)
		"site": return _site(what) != null
		"left": 
			var v := _site(what)
			return v != null and gs._own_building_obs(v.id).get("builder", 0) == null
		"short": return _brass() < GameData.cost(what, _side())
		"training": return _mine("hq").any(_trains.bind(what)) or _mine("barracks").any(_trains.bind(what))
		"marching": return _mine("army").any(func(v: EntityVisual) -> bool: return _orders(v.id) in ["attack_move", "move"])
	return false

func _trains(v: EntityVisual, what: String) -> bool:
	return (gs._own_building_obs(v.id).get("queue", []) as Array).any(func(q: Variant) -> bool: return str(q.get("unit", "") if q is Dictionary else q) == what)

func _side() -> String:
	return gs.factions[0]

func _brass() -> int:
	return int(gs.sim.players[0].brass)

func _is(id: int, what: String) -> bool:
	var v: EntityVisual = gs.world.visuals.get(id)
	return v != null and v.owner_id == 0 and (v.type == what or (what == "army" and v.kind == "unit" and v.type != "worker"))

func _mine(what: String) -> Array:
	return gs.world.visuals.values().filter(func(v: EntityVisual) -> bool: return _is(v.id, what))

func _site(what: String) -> EntityVisual:
	for v: EntityVisual in _mine(what):
		if float(v.data.get("progress", 1.0)) < 1.0:
			return v
	return null

func _orders(id: int) -> String:
	for u: Dictionary in gs.driver.obs_cache[0].get("own", {}).get("units", []):
		if int(u.get("id", -1)) == id:
			return str(u.get("orders", ""))
	return ""

# ------------------------------------------------------------------ words

## The words of the end: [title, line, next button, again button].
static func last_words(spec: Dictionary, result: Dictionary) -> Array:
	var e: Dictionary = spec.get("end", {})
	var sh: Dictionary = result.get("shift", {})
	var how := "lost" if str(result.get("result", "")) != "win" else ("carried" if int(sh.get("ran_out", 0)) + int(sh.get("helped", 0)) >= 3 else "won")
	var w: Array = e.get(how, ["", ""])
	return [str(w[0]), tokens(str(w[1]), "hackers"), str(e.get("next", "")), str(e.get("again", ""))]

func fill(text: String, s: Dictionary, b: Dictionary) -> String:
	var left := maxi(0, int(b.get("need", 0)) - int(b.get("have", 0))) / Sim.TICKS_PER_SEC
	var needs: Array = s.get("need", [])
	var t := text.replace("{brass}", str(_brass())).replace("{left}", str(left))
	for i in needs.size():
		t = t.replace("{need}" if i == 0 else "{need%d}" % (i + 1), str(int(needs[i].get("n", 1))))
	return tokens(t, _side())

## {name:x} {cost:x} {key:x}, each for the player's side or, with a second colon, another: {name:raider:suits}.
static func tokens(text: String, side: String) -> String:
	var out := text
	for m in RegEx.create_from_string("\\{(name|cost|key):(\\w+)(?::(\\w+))?\\}").search_all(text):
		var of := m.get_string(3) if m.get_string(3) != "" else side
		var what := m.get_string(2)
		var by := ""
		match m.get_string(1):
			"name": by = GameData.display_name(what, of)
			"cost": by = str(GameData.cost(what, of))
			"key": by = key_of(what, of)
		out = out.replace(m.get_string(), by)
	return out

## The key for building or training something, or for an order, from the tables the match itself uses.
static func key_of(what: String, side: String) -> String:
	if GameScreen.V2_BUILD_KEYS.has(what):
		return GameScreen.V2_BUILD_KEYS[what]
	for b: String in ["hq"] + GameData.buildable(side):
		var i := GameData.trains(b, side).find(what)
		if i >= 0 and i < GameScreen.V2_TRAIN_KEYS.size():
			return GameScreen.V2_TRAIN_KEYS[i]
	for row: Array in Hud.HELP_ROWS:
		for i in 2:
			if str(row[i * 2 + 1]).replace("-", "_").begins_with(what):
				return str(row[i * 2])
	return "?"

# ------------------------------------------------------------------ pointing

func _find_marks(mark: String, b: Dictionary) -> void:
	_marks = []
	_ring = {}
	var z: Dictionary = {}
	match mark.get_slice(" ", 0):
		"", "-", "build": return
		"zone":
			z = _spec().get("zones", {}).get(mark.get_slice(" ", 1), {})
			_ring = z
			_marks.append(Vector3(float(z.x), 0.4, float(z.y)))
		"wave":
			for v: EntityVisual in gs.world.visuals.values():
				if v.owner_id == 1 and v.kind == "unit" and not v.last_known:
					_marks.append(v.global_position + Vector3(0, 1.0, 0))
		"brass":
			for v: EntityVisual in gs.world.visuals.values():
				if v.kind == "resource":
					_marks.append(v.global_position + Vector3(0, 1.0, 0))
		_:
			for v: EntityVisual in _mine(mark):
				_marks.append(v.global_position + Vector3(0, 1.2 if v.kind == "unit" else 3.2, 0))

func _draw() -> void:
	if gs == null or gs.hud.any_modal_open():
		return
	var cam: Camera3D = gs.world.cam.camera
	if not _ring.is_empty():
		_draw_ring(cam)
	var room := Rect2(Vector2(30, 80), size - Vector2(60, 380))
	var seen := 0
	var far: Variant = null
	var beat := absf(sin(_t * 3.2)) * 9.0
	for p: Vector3 in _marks:
		if cam.is_position_behind(p):
			continue
		var at := cam.unproject_position(p)
		if room.has_point(at):
			seen += 1
			_arrow(at - Vector2(0, 8.0 + beat), Vector2.DOWN)
		elif far == null or room.get_center().distance_to(at) < room.get_center().distance_to(far):
			far = at
	if seen == 0 and far != null:                 # out of the picture: an arrow at the edge says where
		var mid := room.get_center()
		var dir := ((far as Vector2) - mid).normalized()
		var k := minf(room.size.x * 0.5 / maxf(absf(dir.x), 0.001), room.size.y * 0.5 / maxf(absf(dir.y), 0.001))
		var at := mid + dir * k
		_arrow(at - dir * beat, dir, 1.7)
		var font := UiTheme.bold_font()
		var text := "%s moves the view" % str(Hud.HELP_ROWS.filter(func(r: Array) -> bool: return str(r[1]).begins_with("pan"))[0][0])
		var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x
		var tp := Vector2(clampf(at.x - w * 0.5, 20, size.x - w - 20), clampf(at.y + 40.0, 100, size.y - 290))
		draw_string_outline(font, tp, text, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, 6, Color(0, 0, 0, 0.9))
		draw_string(font, tp, text, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, AMBER)

func _arrow(tip: Vector2, dir: Vector2, k := 1.0) -> void:
	var side := dir.orthogonal()
	var pts := PackedVector2Array([tip, tip - dir * 17.0 * k + side * 11.0 * k, tip - dir * 11.0 * k, tip - dir * 17.0 * k - side * 11.0 * k])
	var rim := PackedVector2Array([tip + dir * 4.0, tip - dir * 21.0 * k + side * 16.0 * k, tip - dir * 14.0 * k, tip - dir * 21.0 * k - side * 16.0 * k])
	draw_colored_polygon(rim, Color(0, 0, 0, 0.75))
	draw_colored_polygon(pts, AMBER)

func _draw_ring(cam: Camera3D) -> void:
	var c := Vector3(float(_ring.x), 0.06, float(_ring.y))
	var r := float(_ring.r)
	var glow := 0.6 + 0.4 * sin(_t * 2.5)
	for i in range(0, 64, 2):
		var a := c + Vector3(cos(TAU * i / 64.0) * r, 0, sin(TAU * i / 64.0) * r)
		var b := c + Vector3(cos(TAU * (i + 1) / 64.0) * r, 0, sin(TAU * (i + 1) / 64.0) * r)
		if not cam.is_position_behind(a) and not cam.is_position_behind(b):
			var pa := cam.unproject_position(a)
			var pb := cam.unproject_position(b)
			draw_line(pa, pb, Color(0, 0, 0, 0.6), 7.0)
			draw_line(pa, pb, Color(AMBER, glow), 4.0)
