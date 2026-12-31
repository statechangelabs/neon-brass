class_name MapCard
extends PanelContainer
## The map in match setup: which one, and what it looks like from above. A new map comes from the seed, the size and the
## kind of ground; the same three give the same map again (docs/generated-maps.md). The picture shows what everybody
## knows at the start, so no brass.

signal changed
signal preview_changed

var mast_count := -1

const MapGen := preload("res://sim/mapgen.gd")
const Picture := preload("res://ui/map_picture.gd")
const NEW := "new"
const NEW_LABEL := "New map (experiment)"      # not shown to be fair: docs/generated-maps.md, "Does the measure predict who wins?"
const SIDE := 236
const SIZE_NAMES := {"small": "Small", "medium": "Normal", "large": "Large", "huge": "Huge"}
const GROUND_NAMES := {"": "Any kind", "square": "Great square", "railway": "Rail yard", "harbour": "Harbour", "avenue": "Avenues", "basin": "Basin",
	"river": "River", "canals": "Canals", "oldtown": "Old town", "common": "Common"}
const SEED_ROOF := 900000        # seeds it offers by itself lie below the ones kept for evaluation (harness/eval_split.json)

var maps := OptionButton.new()
var seed_box := SpinBox.new()
var _size := OptionButton.new()
var _ground := OptionButton.new()
var _again: Button
var _pic := TextureRect.new()
var _name := UiTheme.label("", 15, Art.TEXT)
var _facts := UiTheme.label("", UiTheme.FS_BODY, Art.TEXT_DIM)
var _made_row := HBoxContainer.new()
var _values: Array = []
var _seats := 2
var _teams := false
var _v2 := true
var _shown := ""                 # the config value the picture is of
var _task := -1                  # a map being made in the background
var _result: Array = []          # [wish, {map, report}] of that task
static var _walk := {}           # made map -> walk to the nearest enemy, in tenths of a tile


func _init() -> void:
	add_theme_stylebox_override("panel", UiTheme.panel(Art.BRASS_DARK))
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	add_child(v)
	v.add_child(UiTheme.neon_label("THE MAP", 20, Art.AMBER))
	v.add_child(maps)
	_pic.custom_minimum_size = Vector2(SIDE, SIDE)
	_pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_pic.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	v.add_child(_pic)
	for l in [_name, _facts]:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size.x = SIDE
		v.add_child(l)
	_made_row.add_theme_constant_override("separation", 8)
	for s in MapGen.SIZES:
		_size.add_item(SIZE_NAMES[s])
	_size.select(1)
	for c in GROUND_NAMES:
		_ground.add_item(GROUND_NAMES[c])
	for o in [_size, _ground]:
		o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_made_row.add_child(o)
	v.add_child(_made_row)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.add_child(UiTheme.label("Seed", UiTheme.FS_BODY, Art.TEXT_DIM))
	seed_box.max_value = 999999999
	seed_box.value = randi() % SEED_ROOF
	seed_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(seed_box)
	_again = UiTheme.button("Another", another, "A new seed, and with it a new map")
	_again.focus_mode = FOCUS_ALL
	row.add_child(_again)
	v.add_child(row)
	maps.item_selected.connect(func(_i): _refresh(); changed.emit())
	_size.item_selected.connect(func(_i): _refresh())
	_ground.item_selected.connect(func(_i): _refresh())
	seed_box.value_changed.connect(func(_x): _refresh())


func _ready() -> void:
	# The setup can offer the map list before putting this card into a page.
	if not _values.is_empty():
		_refresh()


## The maps to choose from: [[label, config "map" value], ..], for this many seats.
func offer(choices: Array, chosen: String, seats: int, teams: bool, v2: bool) -> void:
	_seats = seats
	_teams = teams
	_v2 = v2
	_values = []
	maps.clear()
	for c in choices:
		maps.add_item(str(c[0]))
		_values.append(c[1])
	maps.select(maxi(0, _values.find(chosen)))
	_refresh()


## Not every kind of ground has even places for this many seats at this size: those cannot be picked.
func _only_even_kinds() -> void:
	var fit := MapGen.kinds(_seats, _teams, MapGen.SIZES[_size.selected])
	var names: Array = GROUND_NAMES.keys()
	for i in names.size():
		_ground.set_item_disabled(i, names[i] != "" and not names[i] in fit)
	if _ground.is_item_disabled(_ground.selected):
		_ground.select(0)


func picked() -> Variant:
	return _values[maps.selected] if maps.selected >= 0 and maps.selected < _values.size() else ""


## The config "map": a made map by its full name, so that a match started from these settings is this map.
func value() -> Variant:
	var p: Variant = picked()
	if not (p is String and p == NEW):
		return p
	var c: String = GROUND_NAMES.keys()[_ground.selected]
	var sd := int(seed_box.value)
	return "gen%d-%s-%s-%s-%d" % [MapGen.VERSION, "2v2" if _teams else str(_seats), MapGen.SIZES[_size.selected],
		c if c != "" else MapGen.ground_of(sd, _seats, _teams, MapGen.SIZES[_size.selected]), sd]


func another() -> void:
	seed_box.value = randi() % SEED_ROOF


func _refresh() -> void:
	var is_new: bool = picked() is String and picked() == NEW
	_made_row.visible = is_new
	_again.visible = is_new
	_only_even_kinds()
	var v := str(value())
	if v == "pool":
		var pool := GameData.v2_map_pool() if _seats == 2 else GameData.v2_seat_maps(_seats, _teams)
		if not pool.is_empty():
			v = str(pool[posmod(int(seed_box.value), pool.size())])
	if v == _shown or not is_inside_tree():
		return
	_shown = v
	mast_count = -1
	_name.text = ""
	_facts.text = ""
	if not is_new:
		_pic.texture = null
		if v == "pool":
			_name.text = "One of the maps above"
			_facts.text = "The seed draws it."
			return
		var m: Variant = JSON.parse_string(FileAccess.get_file_as_string(SimFactory.map_path(v))) if FileAccess.file_exists(SimFactory.map_path(v)) else null
		if m is Dictionary:
			_show(m, {})
		return
	if MapGen.known.has(v):
		_show(MapGen.known[v], {})
		return
	_facts.text = "Building the streets…"
	preview_changed.emit()
	_pic.modulate.a = 0.3            # the map before, until this one is there
	_make()


## Makes the wanted map in the background; when the wish has changed meanwhile, the next one follows.
func _make() -> void:
	if _task >= 0:
		return
	var wish := _shown
	var recipe := MapGen.recipe(wish, 0, _seats, _teams)
	_task = WorkerThreadPool.add_task(func(): _result = [wish, recipe if recipe.has("error") else MapGen.make(recipe)], false, "map")


func _process(_delta: float) -> void:
	if _task < 0 or not WorkerThreadPool.is_task_completed(_task):
		return
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	var r: Dictionary = _result[1]
	if _result[0] == _shown:
		if r.has("map"):
			MapGen.known[r.map.name] = r.map     # the match finds it there and need not make it again
			_show(r.map, r.report)
		else:
			_facts.text = str(r.get("error", ""))
			preview_changed.emit()
	elif picked() is String and picked() == NEW:
		_make()


func _exit_tree() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1


func _show(m: Dictionary, report: Dictionary) -> void:
	_pic.modulate.a = 1.0
	if report.has("numbers"):
		_walk[m.name] = int(report.numbers[0].foes[0])
	var im := Picture.image(m, 6)
	im.generate_mipmaps()
	_pic.texture = ImageTexture.create_from_image(im)
	var made := m.has("gen")
	_name.text = MapGen.title(m) if made else str(m.get("name", "")).replace("_", " ").capitalize()
	var f := PackedStringArray(["%d × %d tiles" % [int(m.width), int(m.height)]])
	if _walk.has(m.name):
		# infantry, the slower of the two first factions, walks 2.3 tiles a second
		f.append("%d s on foot to the nearest enemy" % roundi(_walk[m.name] / 23.0))
	if made:
		f.append("An experiment: new, and not shown to be fair, so one start can be better than the other. Brass has to be found.")
	_facts.text = ". ".join(f).replace("..", ".")
	mast_count = m.get("masts", []).size()
	preview_changed.emit()
