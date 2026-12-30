class_name ObjectiveCard
extends PanelContainer
## Match-start "how this game works" card (#31, #33 item 5 R7): four icon rows explaining
## brass -> buildings -> army -> destroy the HQ. Stays ~9 s or until any click / key, never
## blocks input (mouse filter ignore; it only listens). Not shown in replays or video runs
## (it frees itself as soon as the HUD goes cinematic). legend_box() is reused by the F1 panel.

const SHOW_SECS := 9.0

var hud: Hud
var _t := 0.0
var _show := SHOW_SECS
var _closing := false

## [icon id, text] rows; spectate swaps the controls row for a viewer's legend.
## `sides`: who plays, for somebody who watches: what is special about the newer sides among them.
static func rows(spectate: bool, seats: int = 2, allies: bool = false, faction: String = "", sides: Array = []) -> Array:
	var r := _rules_rows(spectate, seats, allies)
	if spectate and sides.has("caravan"):
		r.insert(1, ["ui.icon.build", "The CARAVAN's whole base WALKS through the streets: it leaves a field that is dug out, or a place where the blow will land. On its legs a building is helpless."])
	if faction == "caravan":   # docs/caravan.md
		r.insert(1, ["ui.icon.build", "All your buildings can WALK: select one, press J and click where it settles. On its legs it does nothing else, and tank hunters hurt it most. No street, no way."])
	if spectate and sides.has("breakers"):
		r.insert(1, ["ui.icon.resource.brass", "The BREAKERS have no depots: they cut up whatever dies, and their CRAWLER, a smelter on wheels, rolls to where the brass is."])
	if spectate and sides.has("lamplighters"):
		r.insert(1, ["ui.icon.build", "The LAMPLIGHTERS are strong in their light and weak outside it. Watch their chain of LAMPS grow: when one in the middle falls, all beyond it goes dark."])
	if faction == "breakers":   # docs/breakers.md
		r[0] = ["ui.icon.resource.brass", "Workers mine BRASS and carry it to the HQ or a CRAWLER: a smelter on wheels that you build at the HQ (V). Each adds +10 population (max %d)." % GameData.pop_max()]
		r.insert(1, ["ui.icon.resource.brass", "Whatever dies leaves a WRECK for a minute. Right-click it with workers and they cut it up for brass."])
	if faction == "lamplighters":   # docs/lamplighters.md
		r.insert(1, ["ui.icon.build", "Your people are strong in your LIGHT and weak outside it. Put up LAMPS (worker, N), each within reach of the one before. Cut one, and all beyond it goes dark."])
	if GameData.airships:   # docs/airships.md
		var text := "AIRSHIPS come from the factory once a lab stands. They wreck guns and buildings under them. Rifles set them on fire, and they crash on whatever is below."
		if faction == "breakers":
			text = "The others may send AIRSHIPS. They wreck guns and buildings under them. A touch of your Cutters' torch sets them on fire, and they crash on whatever is below."
		elif faction == "lamplighters":
			text = "The others may send AIRSHIPS. They wreck guns and buildings under them. Your Searchlights see them from afar, your Lampmen's rifles set them on fire, and they crash on whatever is below."
		r.insert(r.size() - 1, ["ui.icon.attack", text])
	if GameData.pressure:   # docs/pressure.md
		r.insert(r.size() - 1, ["ui.icon.build", "OVERPRESSURE: open the valve of a workshop, tank or tower%s and it works a third faster, until it bursts. Shut it before the red%s. Fire at what steams." % [
			"" if spectate else " (O)", "" if spectate else ", or right-click it with a worker"]])
	return r

static func _rules_rows(spectate: bool, seats: int, allies: bool) -> Array:
	var r := [
		["ui.icon.resource.brass", "Workers mine BRASS from the glowing nodes and carry it to the HQ (+N pops up)."],
		["ui.icon.build", "Brass buys a barracks (trains infantry), then a factory (trains tanks)."],
		["ui.icon.attack", "Armies attack in waves. Destroy the enemy HQ to win."],
	]
	if GameData.is_v2():   # ruleset v2: supply, tech and the mast race
		var vt := int(GameData.mast_rules().get("victory_ticks", 3600))
		r = [
			["ui.icon.resource.brass", "Workers mine BRASS and carry it to the HQ or a depot. Depots also add +10 population (max %d)." % GameData.pop_max()],
			["ui.icon.build", "Barracks and factory train the army; a lab researches upgrades and ONE doctrine per game."],
			["ui.icon.attack", ("Win by destroying the enemy HQ, or by holding most NEON MASTS for %s: park army units beside a mast to capture it." % GoalStrip._mmss(vt)) if vt > 0
				else "Destroy the enemy HQ to win. NEON MASTS pay brass and give vision: park army units beside one to capture it."],
		]
	if seats > 2 or allies:   # docs/seats.md
		r[2] = ["ui.icon.attack", "%s Whoever loses their HQ is out; the last side standing wins. Holding most NEON MASTS wins too." % (
			"Your ally shares what they see, and you win or lose together." if allies and not spectate else ("Allies share a frame top-left." if allies else "Everyone for themselves."))]
		if spectate:
			r.append(["ui.icon.info", "Each side has its colour. Top-left: who leads, with brass, army and HQ health. F2 looks through one side's eyes."])
		else:
			r.append(["ui.icon.info", "Select a worker and press B to build. Top-left: who is who. F1: all controls."])
		return r
	if spectate:
		r.append(["ui.icon.info", "Cyan = P1, magenta = P2. Top-left: what each side is working toward. Click anything to see what it is doing."])
	else:
		r.append(["ui.icon.info", "Select a worker and press B to build. Top-left tells you what to do next. F1: all controls."])
	return r

static func legend_box(spectate: bool, size: int = 15, seats: int = 2, allies: bool = false, faction: String = "", sides: Array = []) -> VBoxContainer:
	return _rows_box(rows(spectate, seats, allies, faction, sides), size)

static func _rows_box(row_list: Array, size: int) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for row in row_list:
		var h := HBoxContainer.new()
		h.add_theme_constant_override("separation", 10)
		h.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var tex := IntentOverlay.icon_tex(str(row[0]))
		if tex:
			var tr := TextureRect.new()
			tr.texture = tex
			tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			tr.custom_minimum_size = Vector2(size * 2, size * 2)
			tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
			if str(row[0]) != "ui.icon.resource.brass":
				tr.modulate = Art.AMBER
			h.add_child(tr)
		var l := UiTheme.label(str(row[1]), size, Art.TEXT)
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		h.add_child(l)
		v.add_child(h)
	return v

## A microscenario's card (docs/scenarios.md): the drill's brief, goal and fail conditions instead of the match rules.
static func scenario_rows(sc: Dictionary) -> Array:
	var r: Array = []
	if str(sc.get("brief", "")) != "":
		r.append(["ui.icon.info", str(sc.brief)])
	r.append(["ui.icon.attack", "Goal: " + str(sc.get("goal", ""))])
	var fails: Array = sc.get("fail", [])
	if not fails.is_empty():
		r.append(["ui.icon.info", " ".join(fails)])
	return r

func setup(p_hud: Hud, spectate: bool, scenario: Dictionary = {}, seats: int = 2, allies: bool = false, faction: String = "", sides: Array = []) -> void:
	hud = p_hud
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_stylebox_override("panel", UiTheme.panel(Art.CYAN.darkened(0.3)))
	set_anchors_preset(Control.PRESET_CENTER)
	offset_left = -330
	offset_right = 330
	offset_top = 10           # lower half of the view: keeps the bases at screen centre visible
	offset_bottom = 190
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(v)
	var head := HBoxContainer.new()
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(UiTheme.neon_label("HOW IT WORKS" if scenario.is_empty() else "DRILL: " + str(scenario.get("title", "")).to_upper(), 22, Art.CYAN))
	var hint := UiTheme.label("click to close · F1 shows this again", 13, Art.TEXT_DIM)
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	head.add_child(hint)
	v.add_child(head)
	if scenario.is_empty():
		v.add_child(legend_box(spectate, 16, seats, allies, faction, sides))
	else:
		offset_left = -380
		offset_right = 380
		_show = 16.0   # a drill's brief is longer: keep it up longer
		v.add_child(_rows_box(scenario_rows(scenario), 16))
	modulate.a = 0.0
	create_tween().tween_property(self, "modulate:a", 1.0, 0.4)

func _process(delta: float) -> void:
	if hud and hud.cinematic:
		queue_free()
		return
	_t += delta
	if _t > _show:
		close()

func _input(event: InputEvent) -> void:
	if _t > 0.5 and ((event is InputEventMouseButton and event.pressed) or (event is InputEventKey and event.pressed)):
		close()

func close() -> void:
	if _closing:
		return
	_closing = true
	var tw := create_tween()
	tw.tween_property(self, "modulate:a", 0.0, 0.4)
	tw.tween_callback(queue_free)
