class_name ShiftPanel
extends Control
## What a guided shift says on the screen (docs/first-shift.md): the step's name, a line in the voice of the game, and one
## sentence on what to do now, which follows what the player has in hand. It also points at the thing that is meant, with an
## arrow at the edge when it is out of the picture. The words are in the shift's file (game/data/shifts/); names, prices and
## keys in them are {tokens}, filled here from the rules and the key tables. It only reads the match and never writes to it.

const FIRST := "res://data/shifts/first_shift.json"
const FERRY := "res://data/shifts/last_ferry.json"
const SCRAP := "res://data/shifts/scrap_rate.json"
const MOVING := "res://data/shifts/moving_day.json"
const DUES := "res://data/shifts/falling_due.json"
const NIGHTS := [FIRST, FERRY, SCRAP, MOVING, DUES]
const TITLES := {"first_shift": "First Shift", "last_ferry": "Last Ferry", "scrap_rate": "Scrap Rate",
	"moving_day": "Moving Day", "falling_due": "Falling Due"}
const WIDE := 470.0
const SECOND_CUE := 20 * Sim.TICKS_PER_SEC
const SAID_SECS := 7.0           # how long the word on the last step stays
const AMBER := Color(1.0, 0.78, 0.40)

var gs: GameScreen
var _box: PanelContainer
var _said: Label
var _title: Label
var _quay: Label
var _say: Label
var _do: Label
var _bar: ProgressBar
var _step := -1
var _hint := {}
var _hint_since := 0
var _last_help := -1
var _said_at := -1
var _t := 0.0
var _marks: Array = []           # [Vector3, ...] to point at
var _ring := {}                  # zone of the step's order, {} for none
var _again := 0.0
var _map_mark := Control.new()


## A guided match with the human in seat 0. The handoff is copied into its scenario, so the replay is self-contained.
static func config(night := FIRST, favor: Variant = false) -> Dictionary:
	var loaded: Dictionary = preload("res://sim/scenario.gd").load_spec(night)
	if str(loaded.get("error", "")) != "":
		return {}
	var spec: Dictionary = loaded.spec.duplicate(true)
	var carry: Dictionary = _carry(favor, str(spec.get("name", "")))
	var changed := false
	match str(spec.get("name", "")):
		"last_ferry":
			if bool(carry.get("crate", false)):
				spec.sides[0].brass += int(preload("res://sim/lamplighters.gd").lamp().lamplighters.cost)
				spec.steps[0].say = spec.crate
				changed = true
		"scrap_rate":
			if bool(carry.get("brass", false)):
				spec.sides[0].brass += int(spec.get("favor_brass", 420))
				spec.steps[0].say = str(spec.get("favor_line", spec.steps[0].say))
				changed = true
		"moving_day":
			if bool(carry.get("crew", false)):
				spec.sides[0].units.append_array(spec.get("favor_units", []))
				spec.steps[0].say = str(spec.get("favor_line", spec.steps[0].say))
				changed = true
		"falling_due":
			if bool(carry.get("outriders", false)):
				spec.sides[0].units.append_array(spec.get("favor_units", []))
				spec.steps[0].say = str(spec.get("favor_line", spec.steps[0].say))
				changed = true
	var c := MatchSetup.quick_config(str(spec.sides[0].faction), "suits", {"type": "human"}, {})
	c["scenario"] = spec if changed else night
	if str(spec.get("name", "")) in ["first_shift", "last_ferry"]:
		c["pressure"] = true
	if str(spec.get("name", "")) == "falling_due":
		c["airships"] = true
	c.erase("map")
	c["trace_path"] = str(c.trace_path).replace("/ui_", "/shift_")
	c["replay_path"] = str(c.replay_path).replace("/ui_", "/shift_")
	return c


static func _carry(value: Variant, night: String) -> Dictionary:
	if value is Dictionary:
		return value.duplicate(true)
	# Keep Monday's original call shape available to the existing start and menu paths.
	return {"crate": bool(value)} if night == "last_ferry" else {}


static func path_for(id: String) -> String:
	var aliases := {"": "first_shift", "true": "first_shift", "first": "first_shift", "monday": "first_shift",
		"ferry": "last_ferry", "tuesday": "last_ferry", "scrap": "scrap_rate", "wednesday": "scrap_rate",
		"moving": "moving_day", "thursday": "moving_day", "dues": "falling_due", "friday": "falling_due"}
	var wanted := str(aliases.get(id.to_lower(), id.to_lower()))
	for path in NIGHTS:
		var loaded: Dictionary = preload("res://sim/scenario.gd").load_spec(path)
		if str(loaded.get("error", "")) == "" and str(loaded.spec.get("name", "")) == wanted:
			return path
	return FIRST


static func next_id(id: String) -> String:
	var order := ["first_shift", "last_ferry", "scrap_rate", "moving_day", "falling_due"]
	var at := order.find(id)
	return str(order[at + 1]) if at >= 0 and at + 1 < order.size() else ""


static func title_for(id: String) -> String:
	return str(TITLES.get(id, ""))


static func handoff(spec: Dictionary, sim: Object) -> Dictionary:
	match str(spec.get("name", "")):
		"first_shift":
			return {"crate": sim._order.any(func(e): return e.alive and e.owner == 0 and e.type == "barracks" and e.done)}
		"last_ferry":
			return {"brass": sim._order.any(func(e): return e.alive and e.owner == 0 and e.type == "depot" and e.done)}
		"scrap_rate":
			return {"crew": sim._order.any(func(e): return e.alive and e.owner == 0 and e.type == "crawler")}
		"moving_day":
			var z: Dictionary = spec.get("handoff_zone", {})
			var zone := [int(roundf(float(z.get("x", -100)) * Sim.MT)), int(roundf(float(z.get("y", -100)) * Sim.MT)), int(roundf(float(z.get("r", 0)) * Sim.MT))]
			return {"outriders": sim._order.any(func(e): return e.alive and e.owner == 0 and e.type == "depot" and e.done and not e.walking and _inside(e.x, e.y, zone))}
	return {}


static func _inside(x: int, y: int, z: Array) -> bool:
	var dx := x - int(z[0])
	var dy := y - int(z[1])
	return dx * dx + dy * dy <= int(z[2]) * int(z[2])

## The match that is offered after it.
static func next_match(side := "hackers") -> Dictionary:
	return MatchSetup.default_quick_config(side, "suits", {"type": "human"}, {"type": "scripted", "level": "easy"})

func setup(p_gs: GameScreen) -> void:
	gs = p_gs
	_map_mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	gs.hud.minimap.add_child(_map_mark)
	_map_mark.draw.connect(_draw_destination)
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
	if _spec().has("quay"):
		var heading := HBoxContainer.new()
		heading.mouse_filter = Control.MOUSE_FILTER_IGNORE
		v.add_child(heading)
		_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		heading.add_child(_title)
		_quay = UiTheme.label("", 16)
		_quay.add_theme_font_override("font", UiTheme.bold_font())
		heading.add_child(_quay)
	else:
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
	if _quay:
		_quay.text = "QUAY LIT" if b.quay_lit else "QUAY DARK"
		_quay.add_theme_color_override("font_color", Art.LIME if b.quay_lit else Color("ff8363"))
	if i != _step:
		_step = i
		_hint = {}
		_title.text = fill(str(s.title), s, b)
		var line := "say_hq" if b.burst == "hq" else ("say_stall" if gs.config.get("pressure", false) else "say")
		_say.text = fill(str(s.get(line, s.say)), s, b)
		if i > 0:
			AudioManager.sfx("ui.confirm", -6.0, 0.0)
			_box.modulate = Color(1.6, 1.5, 1.3)
			_box.create_tween().tween_property(_box, "modulate", Color.WHITE, 0.7)
	if int(b.last_help) > _last_help:
		_last_help = int(b.last_help)
		var helped: Dictionary = steps[_last_help]
		_said.text = fill(str(helped.get("help", "")), helped, b)
		_said_at = gs.sim.tick
	_said.visible = _said.text != "" and gs.sim.tick - _said_at < SAID_SECS * Sim.TICKS_PER_SEC
	var n := pick(s, b)
	if n != _hint:
		_hint = n
		_hint_since = gs.sim.tick
	var second: bool = n.has("later") and gs.sim.tick - _hint_since >= SECOND_CUE
	_do.text = fill(str(n.later if second else n.get("text", "")), s, b)
	_do.visible = _do.text != ""
	_find_marks(str(n.get("mark", "")))
	_map_mark.queue_redraw()
	_bar.max_value = int(b.get("need", 1))
	_bar.value = int(b.get("have", 0))
	_bar.visible = b.has("need")
	_box.reset_size()

## The first hint of a step whose moment it is.
func pick(s: Dictionary, b: Dictionary) -> Dictionary:
	for n: Dictionary in s.get("now", []):
		if holds(str(n.when), b):
			var group := str(n.get("mark", ""))
			if group in ["build", "hire"]:
				for m: Dictionary in _spec().hints[group]:
					if holds(str(m.when), b):
						return m
			return n
	return {}

func _missing(b: Dictionary) -> int:
	var need := int(b.get("need", 0)) - int(b.get("have", 0))
	for shop: EntityVisual in _mine("barracks"):
		need -= shop.data.get("queue", []).count("infantry")
	return maxi(0, need)

func holds(when: String, b: Dictionary) -> bool:
	var what := when.get_slice(" ", 1) if " " in when else ""
	match when.get_slice(" ", 0):
		"": return true
		"lit": return int(b.get("have", 0)) > 0
		"island":
			var pier: Dictionary = _spec().zones.pier
			return _mine("depot").any(func(v: EntityVisual) -> bool:
				return float(v.data.progress) >= 1.0 and Vector2(v.data.x, v.data.y).distance_to(Vector2(pier.x, pier.y)) <= GameData.light_radius("depot", _side()))
		"placing": return gs.mode == "build" and gs.build_type == what
		"few_miners": return holds("digging", b) and not _mine("idle_workers").is_empty()
		"guarded": return holds("none army", b) and holds("covered", b)
		"covered": return not holds("none turret", b)
		"last_stand": return holds("none army", b) and holds("none barracks", b)
		"wreck": return _has_crawler_wreck()
		"reinforce": return holds("none army", b) and _mine("barracks").any(func(v: EntityVisual) -> bool:
			return float(v.data.progress) >= 1.0 and not v.data.get("burst", false))
		"idle": return holds("short barracks", b) and not holds("digging", b)
		"ready": return _missing(b) == 0
		"full":
			var r: Dictionary = gs.driver.obs_cache[0].resources
			return int(r.pop) >= int(r.pop_cap) and _missing(b) > 0
		"valve", "open":
			return _mine("barracks").any(func(v: EntityVisual) -> bool:
				return v.id in gs.selection and v.data.has("valve") and (when == "valve" or v.data.valve))
		"aiming": return gs.mode == "attack_move"
		"digging": return _mine("worker").any(func(v: EntityVisual) -> bool: return str(v.data.get("state", "")) in ["gathering", "returning"] or _orders(v.id) == "gather")
		"picked": return gs.selection.any(func(id: int) -> bool: return _is(id, what))
		"none": return not _has_crawler_wreck() if what == "wreck" else \
			not _mine(what).any(func(v: EntityVisual) -> bool: return v.kind == "unit" or float(v.data.get("progress", 1.0)) >= 1.0)
		"site": return _site(what) != null
		"left":
			var v := _site(what)
			return v != null and gs._own_building_obs(v.id).get("builder", 0) == null
		"short": return _brass() < GameData.cost(what, _side())
		"training": return _mine("hq").any(_trains.bind(what)) or _mine("barracks").any(_trains.bind(what))
		"marching": return _mine("army").any(func(v: EntityVisual) -> bool: return _orders(v.id) in ["move", "attack_move"])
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
	if what == "idle_workers":
		return _mine("worker").filter(func(v: EntityVisual) -> bool: return _orders(v.id) == "idle")
	return gs.world.visuals.values().filter(func(v: EntityVisual) -> bool: return _is(v.id, what))


func _has_crawler_wreck() -> bool:
	return gs.world.visuals.values().any(func(v: EntityVisual) -> bool:
		return v.kind == "resource" and v.type == "wreck" and str(v.data.get("of", "")) == "crawler")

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
	return [str(w[0]), tokens(str(w[1]), str(spec.sides[0].faction)), str(e.get("next", "")), str(e.get("again", ""))]

func fill(text: String, s: Dictionary, b: Dictionary) -> String:
	var left := maxi(0, int(b.get("need", 0)) - int(b.get("have", 0))) / Sim.TICKS_PER_SEC
	var needs: Array = s.get("need", [])
	var t := text.replace("{brass}", str(_brass())).replace("{left}", str(left))
	if "{help_in}" in t:
		var ticks := int(s.get("late", {}).get("ticks", 0)) - int(b.get("ticks", 0))
		t = t.replace("{help_in}", str(maxi(0, gs._secs(ticks))))
	if "{missing}" in t:
		t = t.replace("{missing}", str(_missing(b)))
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
	if what == "walk":
		return "J"      # Caravan building ability, the same key shown by the selected-building command strip.
	if GameScreen.V2_BUILD_KEYS.has(what):
		return GameScreen.V2_BUILD_KEYS[what]
	for b: String in ["hq"] + GameData.buildable(side):
		var i := GameData.trains(b, side).find(what)
		if i >= 0 and i < GameScreen.V2_TRAIN_KEYS.size():
			return GameScreen.V2_TRAIN_KEYS[i]
	for row: Array in Hud.help_rows():
		for i in 2:
			var action := str(row[i * 2 + 1]).replace("-", "_")
			if action.begins_with(what) or (what == "valve" and "valve" in action):
				return str(row[i * 2])
	return "?"

# ------------------------------------------------------------------ pointing

func _find_marks(mark: String) -> void:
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
		"wreck":
			for v: EntityVisual in gs.world.visuals.values():
				if v.kind == "resource" and v.type == "wreck" and str(v.data.get("of", "")) == "crawler":
					_marks.append(v.global_position + Vector3(0, 1.0, 0))
		_:
			for v: EntityVisual in _mine(mark):
				_marks.append(v.global_position + Vector3(0, 1.2 if v.kind == "unit" else 3.2, 0))

## The same target on the map remains clickable even before the player knows how to pan.
func _draw_destination() -> void:
	if not visible or _ring.is_empty() or gs.hud.any_modal_open():
		return
	var mini := gs.hud.minimap
	var at := mini._to_mini(Vector2(_ring.x, _ring.y))
	var r: float = float(_ring.r) * mini._scale().x
	_map_mark.draw_circle(at, r, Color(AMBER, 0.26))
	_map_mark.draw_arc(at, r, 0, TAU, 32, AMBER, 2.5, true)
	_map_mark.draw_circle(at, 3.0, AMBER)

func _draw() -> void:
	if gs == null or gs.hud.any_modal_open():
		return
	var cam: Camera3D = gs.world.cam.camera
	if not _ring.is_empty():
		_draw_ring(cam)
	# Aim at the playable edge above the command tray.
	var room := Rect2(Vector2(24, 92), Vector2(size.x - 48, gs.hud.minimap.get_parent().global_position.y - 112))
	var seen := 0
	var far: Variant = null
	var beat := absf(sin(_t * 3.2)) * 9.0
	for p: Vector3 in _marks:
		if cam.is_position_behind(p):
			continue
		var at := cam.unproject_position(p)
		if room.has_point(at) and not _box.get_rect().has_point(at):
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
		var text := "Pan with %s" % key_of("pan", _side())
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
	if r < 2.0:
		# A lamp is one tile. The pin is the actual click point, even in a foreshortened view.
		var pin := cam.unproject_position(c)
		draw_circle(pin, 8, Color.BLACK)
		draw_circle(pin, 5, AMBER)
	var glow := 0.82 + 0.18 * sin(_t * 2.5)
	for i in range(0, 64, 2):
		var a := c + Vector3(cos(TAU * i / 64.0) * r, 0, sin(TAU * i / 64.0) * r)
		var b := c + Vector3(cos(TAU * (i + 1) / 64.0) * r, 0, sin(TAU * (i + 1) / 64.0) * r)
		if not cam.is_position_behind(a) and not cam.is_position_behind(b):
			var pa := cam.unproject_position(a)
			var pb := cam.unproject_position(b)
			draw_line(pa, pb, Color(0, 0, 0, 0.6), 7.0)
			draw_line(pa, pb, Color(AMBER, glow), 4.0)
