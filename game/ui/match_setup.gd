class_name MatchSetup
extends Control
## Match setup: faction + controller per slot, model picker (AI lane catalog),
## seed/map/speed. Start builds the spec §6 config dict.
## Player orders (docs/orders.md): an LLM slot picks a mode (benchmark / strategy / coached) and, unless benchmark,
## a strategy from a preset, the form fields and free notes. The preview shows the exact text the model gets each
## turn. Benchmark slots add nothing to the config.
## Bot profiles (docs/profiles.md, #57): the "Bot profile" controller lists every profile file in res://ai/profiles and
## user://profiles (read each time this screen opens; bad files are skipped and named in the warning line). A profile
## brings its own model and strategy prompt, so its slot hides the model picker and the orders form.

signal start(config: Dictionary)
signal back

## Remote API providers (#75): Anthropic, OpenAI, Google Gemini, OpenRouter, with their key env vars and built-in model
## lists. Model picker (#77): each provider's list of models that can play, by name; once the seat has a key, the
## provider's own list (ai/llm/model_list.gd), with the built-in list as the fallback. "Custom model id…" at the
## bottom reveals the free-text field.
const _Providers = preload("res://ai/llm/providers.gd")
const _ModelList = preload("res://ai/llm/model_list.gd")
const CUSTOM_MODEL_ITEM := "Custom model id…"
## A model list longer than this gets a search field above it (OpenRouter's has hundreds).
const FIND_MIN := 20
## Seconds a key must stay unchanged before its provider's list is fetched (so typing a key fetches once).
const LIST_DELAY := 0.4

const CONTROLLERS := [
	["Human", {"type": "human"}],
	["Scripted · easy", {"type": "scripted", "level": "easy"}],
	["Scripted · normal", {"type": "scripted", "level": "normal"}],
	["Scripted · hard", {"type": "scripted", "level": "hard"}],
	["Scripted · warlord", {"type": "scripted", "level": "warlord"}],   # docs/warlord.md
	["Local LLM", {"type": "llm"}],
	["Remote API model", {"type": "remote_api"}],
	["Bot profile", {"type": "profile"}],
	["Your agent (WebMCP)", {"type": "webmcp"}],   # browser build only (#86, docs/webmcp.md)
]
const _WebMcp = preload("res://ui/webmcp/webmcp_bridge.gd")
const _SaveToCircuit = preload("res://ai/save_to_circuit.gd")
## How long a browser agent has for one turn (the Remote API seats' limit).
const AGENT_THINK_MS := 30000

var spectate_preset := false
var sides_preset := 0          # entry of SIDES the page opens with
var bots_preset := false       # spectate_preset: scripted bots and no model
var war_preset := false        # docs/warlord.md: the bots are Warlords, and "At war" is on
var faction_preset := ""       # a guided shift can leave the player on its side with the full options visible
## Online matches (docs/online.md, #74): "create" | "join" | "quick" shows only this player's seat (the other player picks
## theirs on their own machine). "create" also sets the rules, map and seed; "join" asks for the code. START emits the
## same config as ever; its seat 0 is this player's seat, and online_rules() / online_code() say the rest.
var online := ""
const ONLINE_TITLES := {"create": "ONLINE · CREATE A MATCH", "join": "ONLINE · JOIN WITH A CODE", "quick": "ONLINE · QUICK MATCH"}
const ONLINE_START := {"create": "CREATE MATCH ›", "join": "JOIN MATCH ›", "quick": "FIND A MATCH ›"}
var _online_code: LineEdit
const ORDER_MODES := [
	["Benchmark: rules only", "benchmark", "The model gets the rules and the state, nothing else (rated play, evals)."],
	["Strategy: my plan, fixed", "strategy", "Your strategy is added to every turn's message; it is fixed for the match."],
	["Coached: plan + live orders", "coached", "Your strategy plus live orders from the thinking panel during the match (unrated). Your view is locked to this side's fog."],
]
## How many play and who with whom (docs/seats.md): [label, seats, teams]. Rush (v1) and online matches have two seats.
const SIDES := [
	["2 players", 2, false],
	["3 players, everyone alone", 3, false],
	["4 players, everyone alone", 4, false],
	["4 players, 2 against 2", 4, true],
]
var _sides: OptionButton
var _sides_lbl: Label
var _air: CheckBox            # docs/airships.md; Depth only, not online yet
var _press: CheckBox          # docs/pressure.md; the same, and off
var _war: CheckBox            # docs/warlord.md; the same
var _reports: CheckBox
const _WarStart = preload("res://runner/war_start.gd")
var _cards: Array = []         # the four seat cards; the first seats() of them show
var _all_slots: Array = []     # their slots; _slots holds the ones that play
var _pages: Control
var _slots: Array = []     # [{faction:OptionButton, ctrl:OptionButton, model:OptionButton, model_box, remote_box, provider:OptionButton, remote_pick:OptionButton, remote_model:LineEdit, key_env:LineEdit}]
## Fetched model lists (#77), by provider + the key's hash (in memory only; the key itself is never kept here):
## {status: loading|ok|failed, models, error}.
var _lists := {}
## Test hook (ui/dev/remote_seat_check.gd): provider -> base URL of a mock API for the list-models call.
var list_base_override := {}
## False once this screen leaves the tree: list-models calls still running abort and report nowhere.
var _alive := {"on": true}
var _catalog: Array = []
var _seed: SpinBox
var _card: MapCard             # which map, its seed, its picture (ui/map_card.gd)
var _ruleset: OptionButton     # 0 = Depth (v2, the default), 1 = Rush (v1)
var _speed: OptionButton
var _warn: Label
## Bot profiles (AiBotProfiles.load_all): the list every profile slot picks from, and the files skipped.
var _profiles: Array = []
var _profile_errors: Array = []
## Test hook (ui/dev/profiles_check.gd): read profiles from these folders instead of the defaults.
var profile_dirs: Array = []
## "Save to Circuit" dialog (docs/circuit.md): export an ad-hoc bot as circuit.save-to-circuit/v1 JSON.
var _save_panel: PanelContainer
var _save_name: LineEdit
var _save_maker: LineEdit
var _save_story: LineEdit
var _save_soul: TextEdit
var _save_addendum: TextEdit
var _save_info: Label
var _save_status: Label
var _save_ctx := {}

# --- "Get model" (#29): AiModelDownloader.ensure() per slot, with progress and the free-space guard
## Installed state per catalog choice index: {status: checking|ready|missing|unavailable|
## downloading|error, msg, done, total, phase}. Downloads keep running if the slot switches model.
var _model_state := {}
var _backends := {}          # AiModelDownloader.detect_backends() result; empty while checking
var _overrides := {}         # choice index -> controller config from ensure() (llama-server port)
var _downloads := {}         # choice index -> AiModelDownloader while running
## Test hooks (ui/dev/model_get_check.gd): point at a mock Ollama, force the space guard.
var ollama_url_override := ""
var min_free_override := -1
## llama-server processes started from this screen; main.gd stops them on quit.
static var spawned_pids: Array = []

static func quick_config(f0: String, f1: String, c0: Dictionary = {"type": "human"}, c1: Dictionary = {"type": "scripted", "level": "normal"}, seed: int = -1) -> Dictionary:
	var ts := Time.get_datetime_string_from_system().replace(":", "").replace("-", "").replace("T", "_")
	return {
		"seed": seed if seed >= 0 else randi() % 100000,
		"map": default_map(),
		"max_ticks": 72000,
		"players": [{"faction": f0, "controller": c0}, {"faction": f1, "controller": c1}],
		"time_mode": "realtime",
		"speed": 1.0,
		"fixed_latency_ticks": 0,
		"trace_path": "traces/ui/ui_%s.jsonl" % ts,
		"replay_path": "recordings/ui/ui_%s.replay.json" % ts,
		"headless": false,
	}

## The ruleset a player gets unless they pick another: Depth (v2). Rush (v1) stays one choice away. Training, harness
## and eval configs do not read this: a config without "ruleset" is still v1 (spec-v2 §1).
const DEFAULT_RULESET := "v2"

## quick_config under the player-facing default ruleset (main menu Quick Battle, --play, --spectate).
static func default_quick_config(f0: String, f1: String, c0: Dictionary = {"type": "human"}, c1: Dictionary = {"type": "scripted", "level": "normal"}) -> Dictionary:
	var c := quick_config(f0, f1, c0, c1)
	return as_v2(c) if DEFAULT_RULESET == "v2" else c

## v1 maps: every res://data/maps/*.json except ruleset v2 maps ("ruleset": "v2"), which a v1
## match must never pick (they carry masts / sites the v1 rules don't use).
static func list_maps() -> Array:
	var out: Array = []
	var d := DirAccess.open("res://data/maps")
	if d:
		for f in d.get_files():
			if f.ends_with(".json") and not _is_v2_map("res://data/maps/" + f):
				out.append("res://data/maps/" + f)
	out.sort()
	return out

static func _is_v2_map(path: String) -> bool:
	var fa := FileAccess.open(path, FileAccess.READ)
	if fa == null:
		return false
	var d = JSON.parse_string(fa.get_as_text())
	return d is Dictionary and str(d.get("ruleset", "")) == "v2"

## Ruleset v2 map choices: [label, config "map" value]. Named maps from rules.map_pool, then "pool" (the sim picks
## map_pool[seed % n]), and last a new map: an experiment that nobody gets without choosing it (docs/generated-maps.md).
## A missing map file is still listed (the sim lane's error explains it at start); _refresh warns about it.
static func v2_map_choices(seats: int = 2, teams: bool = false) -> Array:
	var out: Array = []
	if seats > 2:   # docs/seats.md: the maps with that many starts
		for m in GameData.v2_seat_maps(seats, teams):
			out.append([str(m).replace("_", " ").capitalize(), str(m)])
		if not out.is_empty():
			out.append(["Pool by seed", "pool"])
		out.append([MapCard.NEW_LABEL, MapCard.NEW])
		return out
	for m in GameData.v2_map_pool():
		out.append([str(m).replace("_", " ").capitalize(), str(m)])
	for m in GameData.v2_extra_maps():
		out.append([str(m).replace("_", " ").capitalize() + (" (large)" if str(m) == "frontier" else ""), str(m)])
	out.append(["Pool by seed", "pool"])
	out.append([MapCard.NEW_LABEL, MapCard.NEW])
	return out

## A v1 quick config switched to ruleset v2 (main.gd --ruleset=v2, match setup).
static func as_v2(cfg: Dictionary, map: String = "") -> Dictionary:
	var c := cfg.duplicate(true)
	c["ruleset"] = "v2"
	c["map"] = map if map != "" else GameData.v2_default_map()
	return c

## The browser build (#8) has no processes, no localhost model server and no environment
## variables, so it offers human and scripted seats only.
static func web_build() -> bool:
	return OS.has_feature("web")

static func default_map() -> String:
	var maps := list_maps()
	if "res://data/maps/district_one.json" in maps or maps.is_empty():
		return "res://data/maps/district_one.json"
	return maps[0]

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_catalog = SimFactory.model_choices()
	_load_profiles()
	var slots := GridContainer.new()   # two seats side by side, four in two rows
	slots.columns = 2
	slots.add_theme_constant_override("h_separation", 20)
	slots.add_theme_constant_override("v_separation", 12)
	_card = MapCard.new()
	_seed = _card.seed_box
	_card.visible = online in ["", "create"]      # joining and quick match: the other player's map, or the default one
	_card.changed.connect(func(): _refresh())
	for i in (2 if online != "" else 4):
		_cards.append(_slot_card(i))
		slots.add_child(_cards[i])
	_all_slots = _slots
	_slots = _all_slots.slice(0, 2)
	_warn = UiTheme.label("", UiTheme.FS_BODY, Art.AMBER)
	_warn.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var opts := _options()
	_show_seats()  # the overview reads all active seats, including four-seat presets
	if online == "":
		_pages = preload("res://ui/setup_pages.gd").new()
		add_child(_pages)
		_pages.build(self, slots, opts)
	else:
		_build_online(slots, opts)
	_build_save_panel()
	_refresh()
	if not web_build():
		_detect_backends()

func _options() -> HBoxContainer:
	var opts := HBoxContainer.new()
	opts.add_theme_constant_override("separation", 14)
	_sides_lbl = UiTheme.label("Players", UiTheme.FS_BODY, Art.TEXT_DIM)
	opts.add_child(_sides_lbl)
	_sides = OptionButton.new()
	for sd in SIDES:
		_sides.add_item(str(sd[0]))
	_sides.select(sides_preset)
	_sides.item_selected.connect(func(_i): _show_seats(); _fill_maps(); _refresh())
	opts.add_child(_sides)
	opts.add_child(UiTheme.label("   Rules", UiTheme.FS_BODY, Art.TEXT_DIM))
	_ruleset = OptionButton.new()
	_ruleset.add_item("Depth (v2)")
	_ruleset.add_item("Rush (v1)")
	_ruleset.set_item_tooltip(0, "Depth: depots, turrets, lab research and doctrines, siege, drones, sensors, Neon Masts (default)")
	_ruleset.set_item_tooltip(1, "Rush: the original fast rules, ruleset v1")
	_ruleset.select(0)
	_ruleset.item_selected.connect(func(_i): _show_seats(); _fill_maps(); _refill_orders(); _refresh())
	opts.add_child(_ruleset)
	_air = CheckBox.new()
	_air.text = "Airships"
	_air.tooltip_text = "Hackers, Suits and the Caravan can build one at the factory, once they have a lab: strong against guns and buildings, weak against rifles, and it burns. New: how strong they are has not been measured yet"
	_air.button_pressed = true
	opts.add_child(_air)
	_press = CheckBox.new()
	_press.text = "Overpressure"
	_press.tooltip_text = "Every workshop, tank and gun tower gets a valve (O). Open, it works a third faster and its pressure climbs. In the red it may burst, and every hit drives it further. New: how it changes the balance has not been measured yet"
	_press.button_pressed = false
	opts.add_child(_press)
	_war = CheckBox.new()
	_war.text = "At war"
	_war.tooltip_text = "Begins in the middle of a war: %d brass, %d workers, room for %d, and masts that pay four times" % [
		_WarStart.RULES.start_brass, _WarStart.RULES.start_workers, _WarStart.RULES.pop_max]
	_war.button_pressed = war_preset
	opts.add_child(_war)
	_reports = CheckBox.new()
	_reports.text = "False reports"
	_reports.tooltip_text = "Grey clocks mark lost contacts for up to 60 seconds. Build sheet-metal tanks and factories to mislead the enemy. Inspect them within 3 tiles, in lamplight or with a hit."
	opts.add_child(_reports)
	_fill_maps()
	var speed_lbl := UiTheme.label("   Speed", UiTheme.FS_BODY, Art.TEXT_DIM)
	speed_lbl.visible = online == ""
	opts.add_child(speed_lbl)
	_speed = OptionButton.new()
	for s in ["0.5x", "1x", "2x", "4x", "8x"]:
		_speed.add_item(s)
	_speed.select(1)
	opts.add_child(_speed)
	return opts

func _build_online(slots: GridContainer, opts: HBoxContainer) -> void:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", BrassPlate.panel())
	p.set_anchors_preset(Control.PRESET_CENTER)
	p.offset_left = -700 if online == "create" else -560
	p.offset_right = 700 if online == "create" else 560
	p.offset_top = -430   # tall enough for the orders form (docs/orders.md); cards scroll past that
	p.offset_bottom = 430
	add_child(p)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 14)
	p.add_child(v)
	v.add_child(BrassPlate.heading(ONLINE_TITLES[online], UiTheme.FS_HEADING, Art.CYAN))
	var body := HBoxContainer.new()   # the seats, and beside them the map
	body.add_theme_constant_override("separation", 20)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.size_flags_stretch_ratio = 12.0
	v.add_child(body)
	body.add_child(slots)
	slots.size_flags_vertical = Control.SIZE_EXPAND_FILL
	slots.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(_card)
	_cards[1].visible = false
	slots.add_child(_online_card())
	_speed.visible = false
	opts.visible = online == "create"
	v.add_child(opts)
	if online == "join":
		v.add_child(_online_code_row())
	v.add_child(_warn)
	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(spacer)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)
	v.add_child(row)
	var bk := UiTheme.button("‹ Back", func(): back.emit())
	bk.custom_minimum_size = Vector2(140, 44)
	BrassPlate.dress(bk, false)
	bk.focus_mode = Control.FOCUS_ALL
	row.add_child(bk)
	var sp2 := Control.new()
	sp2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(sp2)
	var go := UiTheme.button(ONLINE_START.get(online, "START MATCH ›"), func(): _start())
	go.custom_minimum_size = Vector2(240, 48)
	go.add_theme_font_size_override("font_size", UiTheme.FS_MENU_BUTTON)
	BrassPlate.dress(go, true)
	go.focus_mode = Control.FOCUS_ALL
	row.add_child(go)

func _exit_tree() -> void:
	_alive.on = false
	for dl in _downloads.values():
		dl.cancel()

## The faction a slot has picked. Rush (v1) has the first two only.
static func slot_faction(slot: Dictionary) -> String:
	return str(slot.faction.get_selected_metadata())

## How many seats play: the "Players" choice under Depth, always two under Rush and online.
func seats() -> int:
	return int(SIDES[_sides.selected][1]) if _sides != null and online in ["", "create"] and is_v2() else 2

## Two against two.
func in_teams() -> bool:
	return seats() == 4 and bool(SIDES[_sides.selected][2])

## Shows the cards of the seats that play and says who is with whom.
func _show_seats() -> void:
	_sides.visible = online in ["", "create"] and is_v2()
	_sides_lbl.visible = _sides.visible
	_air.visible = online == "" and is_v2()
	_press.visible = _air.visible
	_war.visible = _air.visible
	_reports.visible = _air.visible
	for slot in _all_slots:     # Rush has the first two sides only, and so do online matches: their server knows no others yet
		for k in range(2, slot.faction.item_count):
			slot.faction.set_item_disabled(k, not is_v2() or online != "")
			slot.faction.set_item_tooltip(k, "Not in online matches yet" if online != "" else "")
	if online != "":
		return
	var n := seats()
	for i in _cards.size():
		var fac: OptionButton = _all_slots[i].faction
		if not is_v2() and fac.selected > 1:
			fac.select(i % 2)
		_cards[i].visible = i < n
		_all_slots[i].title.text = "PLAYER %d" % (i + 1) + ("" if not in_teams() else ("  ·  TEAM A" if i < 2 else "  ·  TEAM B"))
	_slots = _all_slots.slice(0, n)

## The maps to choose from under the selected ruleset (Rush v1: the original maps, district_one first-choice).
func _fill_maps() -> void:
	if is_v2():
		var made: bool = str(_card.picked()) == MapCard.NEW      # chosen once, it stays chosen for another number of seats
		_card.offer(v2_map_choices(seats(), in_teams()), MapCard.NEW if made else GameData.v2_default_map(), seats(), in_teams(), true)
		return
	var maps := list_maps()
	if maps.is_empty():
		maps = [default_map()]
	_card.offer(maps.map(func(m): return [str(m).get_file().get_basename().replace("_", " ").capitalize(), m]), default_map(), 2, false, false)

func is_v2() -> bool:
	return _ruleset != null and _ruleset.selected == 0

## True once the sim understands config "ruleset" (spec-v2 §1); before the v2 sim lands a v2
## pick would silently play v1 rules, so setup warns.
static func v2_sim_ready() -> bool:
	var s: Script = load("res://sim/sim.gd")
	if s == null:
		return false
	for p in s.get_script_property_list():
		if str(p.get("name", "")) == "ruleset":
			return true
	return false

## Problems with the v2 selection ("" when fine): the v2 sim, the map files.
func v2_warning() -> String:
	if not is_v2():
		return ""
	if not v2_sim_ready():
		return "Ruleset v2 needs the v2 sim, which isn't in this build yet: the match would play v1 rules."
	var sel := str(_card.picked())
	if sel == MapCard.NEW:
		return ""
	var need: Array = [sel] if sel != "pool" else (GameData.v2_map_pool() if seats() == 2 else GameData.v2_seat_maps(seats(), in_teams()))
	for m in need:
		if not FileAccess.file_exists(SimFactory.map_path(str(m))):
			return "Map %s is missing (%s)." % [str(m), SimFactory.map_path(str(m))]
	return ""

func _slot_card(i: int) -> Control:
	var col := Art.team_color(i)
	var pc := PanelContainer.new()
	pc.add_theme_stylebox_override("panel", UiTheme.panel(col.darkened(0.3)))
	pc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pc.custom_minimum_size = Vector2(0, 225 if online == "" else 300)
	pc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	# Scrolls when the orders form makes the card taller than the panel.
	var sc := ScrollContainer.new()
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.follow_focus = true
	pc.add_child(sc)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 10)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.add_child(v)
	var head := UiTheme.neon_label("YOUR SEAT" if online != "" else "PLAYER %d" % (i + 1), UiTheme.FS_HEADING, col)
	v.add_child(head)
	var slot := {}
	var banner: FactionBanner = FactionBanner.make() if TitleArt.there() else null   # new look: who leads the side one picks
	if banner:
		v.add_child(banner)
	var fh := HBoxContainer.new()
	fh.add_child(_lbl("Faction"))
	var fac := OptionButton.new()
	for f in GameData.faction_ids_v2():
		var fi := GameData.faction_info(f)
		var trial := bool(fi.get("experiment", false))
		fac.add_item("%s%s — %s" % [str(fi.get("name", f)), " (experiment)" if trial else "", str(fi.get("blurb", ""))])
		if trial:
			fac.set_item_tooltip(fac.item_count - 1, "An experiment: how strong this side is against the others has not been measured")
		fac.set_item_metadata(fac.item_count - 1, f)
	fac.select(i if war_preset and i < fac.item_count else i % 2)   # at war every seat has a side of its own, as far as there are sides
	if i == 0 and faction_preset != "":
		for k in fac.item_count:
			if str(fac.get_item_metadata(k)) == faction_preset:
				fac.select(k)
				break
	fac.fit_to_longest_item = false
	fac.clip_text = true
	fac.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fh.add_child(fac)
	v.add_child(fh)
	var how := UiTheme.label("", UiTheme.FS_BODY, Art.TEXT_DIM)   # how that side plays
	how.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(how)
	var tell := func(k: int) -> void: how.text = str(GameData.faction_info(str(fac.get_item_metadata(k))).get("how", ""))
	fac.item_selected.connect(tell)
	tell.call(fac.selected)
	var ch := HBoxContainer.new()
	ch.add_child(_lbl("Controller"))
	var ctrl := OptionButton.new()
	for c in CONTROLLERS:
		# Item ids are CONTROLLERS indices: the browser build leaves out the model seats (a profile names a model
		# too, so it needs a server or a key) and the desktop build the agent seat.
		if (web_build() and c[1].type in ["llm", "remote_api", "profile"]) or (not web_build() and c[1].type == "webmcp"):
			continue
		ctrl.add_item(c[0], CONTROLLERS.find(c))
	ctrl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if spectate_preset:
		ctrl.select((4 if war_preset else 3) if bots_preset else 2 if i in [0, 2] else 5 if i == 1 and not _catalog.is_empty() and not web_build() else 3)
	else:
		ctrl.select(0 if i == 0 else 4 if war_preset else 2)
	ch.add_child(ctrl)
	v.add_child(ch)
	var role := UiTheme.label("", UiTheme.FS_BODY, Art.TEXT)
	role.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(role)
	var ab := _agent_box() if web_build() else {}
	if not ab.is_empty():
		v.add_child(ab.box)
	var pb := VBoxContainer.new()
	pb.add_theme_constant_override("separation", 6)
	var ph := HBoxContainer.new()
	ph.add_child(_lbl("Profile"))
	var prof := OptionButton.new()
	for pr in _profiles:
		prof.add_item(AiBotProfiles.label(pr))
	if _profiles.is_empty():
		prof.add_item("No bot profiles found")
		prof.set_item_disabled(0, true)
	prof.fit_to_longest_item = false
	prof.clip_text = true
	prof.custom_minimum_size = Vector2(200, 0)
	prof.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ph.add_child(prof)
	pb.add_child(ph)
	var pn := UiTheme.label("", UiTheme.FS_BODY, Art.TEXT_DIM)
	pn.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	pb.add_child(pn)
	v.add_child(pb)
	var mb := HBoxContainer.new()
	mb.add_child(_lbl("Model"))
	var model := OptionButton.new()
	for e in _catalog:
		model.add_item(str(e.label))
	# Long model labels must not widen the card past the panel; the popup still shows them whole.
	model.fit_to_longest_item = false
	model.clip_text = true
	model.custom_minimum_size = Vector2(200, 0)
	model.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mb.add_child(model)
	v.add_child(mb)
	var mh := UiTheme.label("Checking which models are installed…", UiTheme.FS_BODY, Art.TEXT_DIM)
	mh.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(mh)
	var gr := HBoxContainer.new()
	gr.add_theme_constant_override("separation", 10)
	var get_btn := UiTheme.button("Get model", func(): _on_get_pressed(i))
	get_btn.focus_mode = Control.FOCUS_ALL
	get_btn.custom_minimum_size = Vector2(150, 34)
	gr.add_child(get_btn)
	var gv := VBoxContainer.new()
	gv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	gv.add_theme_constant_override("separation", 2)
	var bar := ProgressBar.new()
	bar.custom_minimum_size = Vector2(0, 12)
	bar.show_percentage = false
	bar.max_value = 1.0
	gv.add_child(bar)
	var gst := UiTheme.label("", UiTheme.FS_BODY, Art.TEXT_DIM)
	gst.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	gv.add_child(gst)
	gr.add_child(gv)
	v.add_child(gr)
	var note := UiTheme.label("", UiTheme.FS_BODY, Art.TEXT_DIM)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(note)
	var rb := VBoxContainer.new()
	var r0 := HBoxContainer.new()
	r0.add_child(_lbl("Provider"))
	var prov_btn := OptionButton.new()
	for pid in _Providers.ORDER:
		prov_btn.add_item(_Providers.label(pid))
	prov_btn.select(0)
	prov_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r0.add_child(prov_btn)
	rb.add_child(r0)
	var rf := HBoxContainer.new()
	rf.add_child(_lbl("Find"))
	var find := LineEdit.new()
	find.placeholder_text = "search models: name, vendor or id"
	find.clear_button_enabled = true
	find.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rf.add_child(find)
	rb.add_child(rf)
	var rp := HBoxContainer.new()
	rp.add_child(_lbl("Model"))
	var pick := OptionButton.new()
	pick.fit_to_longest_item = false
	pick.clip_text = true
	pick.custom_minimum_size = Vector2(200, 0)
	pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rp.add_child(pick)
	rb.add_child(rp)
	var mi := UiTheme.label("", UiTheme.FS_BODY, Art.TEXT_DIM)
	mi.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rb.add_child(mi)
	var r1 := HBoxContainer.new()
	r1.add_child(_lbl("Model id"))
	var rm := LineEdit.new()
	rm.text = _Providers.default_model(_Providers.ORDER[0])
	rm.placeholder_text = "any model id this provider serves"
	rm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r1.add_child(rm)
	rb.add_child(r1)
	var r3 := HBoxContainer.new()
	r3.add_child(_lbl("API key"))
	var kv := LineEdit.new()
	kv.secret = true
	kv.placeholder_text = "paste a key (kept in memory only)"
	kv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r3.add_child(kv)
	rb.add_child(r3)
	var r2 := HBoxContainer.new()
	r2.add_child(_lbl("or env var"))
	var ke := LineEdit.new()
	ke.text = "ANTHROPIC_API_KEY"
	ke.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r2.add_child(ke)
	rb.add_child(r2)
	var ks := UiTheme.label("", UiTheme.FS_BODY, Art.TEXT_DIM)
	ks.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rb.add_child(ks)
	rb.add_child(UiTheme.label("Only the variable name is saved. The key stays in memory.", UiTheme.FS_SMALL, Art.TEXT_DIM))
	v.add_child(rb)
	slot = {"title": head, "role": role, "how": how, "banner": banner, "faction": fac, "ctrl": ctrl, "model": model, "model_box": mb, "note": note,
		"get_row": gr, "get_btn": get_btn, "bar": bar, "get_status": gst, "remote_box": rb, "remote_model": rm,
		"key_env": ke, "key_value": kv, "key_status": ks, "model_hint": mh, "model_touched": false,
		"remote_model_row": r1, "provider": prov_btn, "provider_row": r0, "remote_pick": pick, "remote_pick_row": rp,
		"model_find": find, "model_find_row": rf, "model_info": mi,
		# model_typed: the id came from the custom field, not a list; custom_open: "Custom model id…" was picked.
		# list_models: what the picker lists (built-in or fetched); list_shown / list_wait: which list it shows / awaits.
		"model_typed": false, "custom_open": false, "list_models": _Providers.models(_Providers.ORDER[0]),
		"list_shown": "", "list_wait": "",
		"profile_box": pb, "profile": prof, "profile_note": pn, "agent": ab}
	_fill_remote_models(slot)
	v.add_child(_orders_section(slot))
	v.add_child(_save_to_circuit_section(slot, i))
	fac.item_selected.connect(func(_i): _fill_orders(slot); _refresh())
	ctrl.item_selected.connect(func(_i):
		_apply_profile(slot)
		_refresh())
	prof.item_selected.connect(func(_i):
		_apply_profile(slot)
		_refresh())
	model.item_selected.connect(func(_i):
		slot.model_touched = true
		_refresh())
	kv.text_changed.connect(func(_t): _refresh())
	ke.text_changed.connect(func(_t): _refresh())
	prov_btn.item_selected.connect(func(_i): set_remote_provider(slot, remote_provider(slot)))
	pick.item_selected.connect(func(i: int) -> void: pick_remote_model(slot, i))
	rm.text_changed.connect(func(_t: String) -> void:
		slot.model_typed = true
		_sync_remote_pick(slot)
		_refresh())
	find.text_changed.connect(func(_t: String) -> void: _fill_remote_models(slot))
	find.text_submitted.connect(func(_t: String) -> void: pick.show_popup())
	_slots.append(slot)
	return pc

# ------------------------------------------------------------------ player orders (docs/orders.md)
## Mode, preset, form fields, notes and preview for one LLM slot. Adds its controls to `slot`.
func _orders_section(slot: Dictionary) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	box.add_child(UiTheme.label("ORDERS FROM YOU", UiTheme.FS_BODY, Art.TEXT_DIM))
	var mr := HBoxContainer.new()
	mr.add_child(_lbl("Mode"))
	var mode := OptionButton.new()
	for i in ORDER_MODES.size():
		mode.add_item(ORDER_MODES[i][0])
		mode.set_item_tooltip(i, ORDER_MODES[i][2])
	mode.select(0)
	mode.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mr.add_child(mode)
	box.add_child(mr)
	var form := VBoxContainer.new()
	form.add_theme_constant_override("separation", 6)
	var pr := HBoxContainer.new()
	pr.add_child(_lbl("Preset"))
	var preset := OptionButton.new()
	preset.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pr.add_child(preset)
	form.add_child(pr)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 6)
	form.add_child(grid)
	var nr := HBoxContainer.new()
	nr.add_child(_lbl("Notes"))
	var notes := LineEdit.new()
	notes.placeholder_text = "your own instructions (optional)"
	notes.max_length = AiOrders.NOTES_MAX_CHARS
	notes.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	nr.add_child(notes)
	form.add_child(nr)
	box.add_child(form)
	var prev := UiTheme.label("", UiTheme.FS_BODY, Art.TEXT_DIM)
	prev.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(prev)
	slot.merge({"orders_box": box, "order_mode": mode, "order_form": form, "order_preset": preset,
		"order_grid": grid, "order_fields": {}, "order_notes": notes, "order_preview": prev})
	mode.item_selected.connect(func(_i): _refresh())
	preset.item_selected.connect(func(i: int) -> void:
		_apply_preset(slot, i)
		_refresh())
	notes.text_changed.connect(func(_t): _refresh())
	_fill_orders(slot)
	return box

## (Re)build the preset list and field menus for the slot's faction and the selected ruleset, keeping choices
## that still exist.
func _fill_orders(slot: Dictionary) -> void:
	if not slot.has("order_grid"):
		return
	var rs := "v2" if is_v2() else "v1"
	var fac := slot_faction(slot)
	var keep := order_fields(slot)
	var preset: OptionButton = slot.order_preset
	preset.clear()
	for pz in AiOrders.presets_for(rs):
		preset.add_item(str(pz[0]))
	preset.select(0)
	var grid: GridContainer = slot.order_grid
	for c in grid.get_children():
		grid.remove_child(c)
		c.queue_free()
	var fields := {}
	for f in AiOrders.fields_for(rs):
		var ob := OptionButton.new()
		ob.fit_to_longest_item = false
		ob.clip_text = true
		ob.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var opts := AiOrders.options(f, fac, rs)
		var sel := 0
		for j in opts.size():
			ob.add_item("%s: %s" % [AiOrders.FIELDS[f].label, opts[j][1]])
			ob.set_item_metadata(j, str(opts[j][0]))
			ob.set_item_tooltip(j, str(opts[j][2]) if str(opts[j][2]) != "" else "The model decides; nothing is added.")
			if str(opts[j][0]) == str(keep.get(f, "")):
				sel = j
		ob.select(sel)
		ob.item_selected.connect(func(_i): _refresh())
		grid.add_child(ob)
		fields[f] = ob
	slot.order_fields = fields

func _refill_orders() -> void:
	for s in _slots:
		_fill_orders(s)

func _apply_preset(slot: Dictionary, idx: int) -> void:
	var presets := AiOrders.presets_for("v2" if is_v2() else "v1")
	if idx <= 0 or idx >= presets.size():
		return
	var want: Dictionary = presets[idx][1]
	for f in slot.order_fields:
		var ob: OptionButton = slot.order_fields[f]
		var target := str(want.get(f, ""))
		for j in ob.item_count:
			if str(ob.get_item_metadata(j)) == target:
				ob.select(j)
				break

## The slot's form: {field: value} for the fields set (model-decides fields left out).
func order_fields(slot: Dictionary) -> Dictionary:
	var out := {}
	for f in slot.get("order_fields", {}):
		var ob: OptionButton = slot.order_fields[f]
		var val := str(ob.get_item_metadata(ob.selected)) if ob.selected >= 0 else ""
		if val != "":
			out[f] = val
	return out

func order_mode(slot: Dictionary) -> String:
	var m: OptionButton = slot.get("order_mode")
	return str(ORDER_MODES[m.selected][1]) if m != null and m.selected >= 0 else "benchmark"

## The strategy text this slot's model will get each turn ("" in benchmark mode or with an empty form).
func order_strategy(slot: Dictionary) -> String:
	if order_mode(slot) == "benchmark":
		return ""
	return AiOrders.compile(order_fields(slot), str(slot.order_notes.text), slot_faction(slot),
		"v2" if is_v2() else "v1")

func _refresh_orders(slot: Dictionary, is_llm: bool) -> void:
	slot.orders_box.visible = is_llm
	var m := order_mode(slot)
	slot.order_form.visible = m != "benchmark"
	var prev: Label = slot.order_preview
	if m == "benchmark":
		prev.text = "The model gets the rules and the game state, nothing else."
		return
	var txt := order_strategy(slot)
	if txt == "":
		prev.text = "No strategy set: pick a preset or fields, or type notes." + (" Live orders still work." if m == "coached" else "")
	else:
		prev.text = "Sent at the top of every turn (~%d tokens): %s" % [AiOrders.approx_tokens(txt), txt]

# ------------------------------------------------------------------ your agent (docs/webmcp.md, browser build)
func _seat_kind(s: Dictionary) -> Dictionary:
	return CONTROLLERS[s.ctrl.get_selected_id()][1]

## Under the controller row: why the agent seat is off, the button for agents outside the browser, and what to do
## once it is picked.
func _agent_box() -> Dictionary:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	var note := UiTheme.label("", UiTheme.FS_BODY, Art.TEXT_DIM)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(note)
	var btn := UiTheme.button("Connect a local agent", func(): _connect_agent())
	btn.tooltip_text = "For Claude Code or Claude Desktop: the page looks for a WebMCP relay on this computer (docs: playing with your own agent)"
	btn.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	btn.custom_minimum_size = Vector2(220, 30)
	box.add_child(btn)
	return {"box": box, "note": note, "btn": btn}

func _connect_agent() -> void:
	_WebMcp.connect_local_agent()
	_refresh()

func _refresh_agent(s: Dictionary) -> void:
	var st := _WebMcp.status()
	var ok := str(st.get("api", "")) != ""
	var bridge := str(st.get("bridge", "off"))
	var ctrl: OptionButton = s.ctrl
	var picked: bool = str(_seat_kind(s).type) == "webmcp"
	for i in ctrl.item_count:
		if str(CONTROLLERS[ctrl.get_item_id(i)][1].type) == "webmcp":
			ctrl.set_item_disabled(i, not ok)
			ctrl.set_item_text(i, "Your agent (WebMCP)" + ("" if ok else ": not available"))
	var note: Label = s.agent.note
	if not ok:
		note.text = "Your agent (WebMCP) is off: turn on chrome://flags/#enable-webmcp-testing (Chrome 149+), or connect a local agent."
		if bridge == "failed":
			note.text = "Could not load the local relay script. Reload the page and try again."
	elif picked:
		note.text = "Start the match, then tell your agent: \"Play Neon Brass with the neonbrass tools.\" The clock starts when it first looks."
	elif bridge == "on":
		note.text = "Local relay loaded: Your agent (WebMCP) can be picked."
	else:
		note.text = ""
	note.visible = note.text != ""
	s.agent.btn.visible = bridge in ["off", "failed"] and (not ok or picked)
	if bridge == "loading" and is_inside_tree():
		get_tree().create_timer(0.4).timeout.connect(func(): if is_inside_tree(): _refresh(), CONNECT_ONE_SHOT)

# ------------------------------------------------------------------ Save to Circuit (docs/circuit.md)
## The button under each model or bot-profile slot: exports the ad-hoc bot as portable Circuit JSON.
func _save_to_circuit_section(slot: Dictionary, i: int) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	var btn := UiTheme.button("Save to Circuit", func(): _open_save_to_circuit(slot, i))
	btn.tooltip_text = "Export this ad-hoc bot as circuit.save-to-circuit/v1 JSON for The Circuit (no keys or endpoints)."
	btn.focus_mode = Control.FOCUS_ALL
	btn.custom_minimum_size = Vector2(180, 30)
	btn.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	box.add_child(btn)
	var note := UiTheme.label("", UiTheme.FS_SMALL, Art.TEXT_DIM)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(note)
	slot.merge({"save_box": box, "save_btn": btn, "save_note": note})
	return box

func _build_save_panel() -> void:
	_save_panel = PanelContainer.new()
	_save_panel.add_theme_stylebox_override("panel", BrassPlate.panel())
	_save_panel.set_anchors_preset(Control.PRESET_CENTER)
	_save_panel.offset_left = -360
	_save_panel.offset_right = 360
	_save_panel.offset_top = -330
	_save_panel.offset_bottom = 330
	_save_panel.z_index = 20
	_save_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	_save_panel.visible = false
	add_child(_save_panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	_save_panel.add_child(v)
	v.add_child(BrassPlate.heading("SAVE TO CIRCUIT", UiTheme.FS_HEADING, Art.CYAN))
	var intro := UiTheme.label("Export this bot as circuit.save-to-circuit/v1 JSON. Keys, tokens and local endpoints are never included.", UiTheme.FS_BODY, Art.TEXT_DIM)
	intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(intro)
	_save_name = _save_field(v, "Name")
	_save_maker = _save_field(v, "Maker")
	_save_story = _save_field(v, "Story")
	v.add_child(_lbl("Core Soul"))
	_save_soul = TextEdit.new()
	_save_soul.custom_minimum_size = Vector2(0, 70)
	_save_soul.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_save_soul.placeholder_text = "Portable personality and reasoning (sent to every game)."
	v.add_child(_save_soul)
	var add_lbl := _lbl("Neon Brass addendum")
	v.add_child(add_lbl)
	_save_addendum = TextEdit.new()
	_save_addendum.custom_minimum_size = Vector2(0, 70)
	_save_addendum.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_save_addendum.placeholder_text = "Game-specific strategy (optional)."
	v.add_child(_save_addendum)
	_save_info = UiTheme.label("", UiTheme.FS_SMALL, Art.TEXT_DIM)
	_save_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_save_info)
	_save_status = UiTheme.label("", UiTheme.FS_BODY, Art.LIME)
	_save_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_save_status)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	v.add_child(row)
	var cancel := UiTheme.button("Cancel", func(): _save_panel.visible = false)
	cancel.custom_minimum_size = Vector2(120, 38)
	row.add_child(cancel)
	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(sp)
	var save_btn := UiTheme.button("Save JSON", func(): _save_dialog_save())
	save_btn.custom_minimum_size = Vector2(170, 38)
	row.add_child(save_btn)

func _save_field(parent: Control, title: String) -> LineEdit:
	parent.add_child(_lbl(title))
	var e := LineEdit.new()
	e.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(e)
	return e

func _slot_save_controller(slot: Dictionary) -> Dictionary:
	var i := _slots.find(slot)
	if i < 0:
		return {}
	var cfg := build_config()
	if i >= cfg.players.size():
		return {}
	return (cfg.players[i].controller as Dictionary).duplicate(true)

## Testable defaults for a slot: a saved profile's prompt maps to Core Soul (single prompt rule); an ad-hoc model
## slot's orders-form strategy maps to the Neon Brass addendum; no endpoint or key field is ever copied.
func save_to_circuit_defaults(slot: Dictionary, i: int) -> Dictionary:
	var p := slot_profile(slot) if is_profile_slot(slot) else {}
	var ctrl := _slot_save_controller(slot)
	var nm := str(p.get("name", "")) if not p.is_empty() else "Neon Brass Bot %d" % (i + 1)
	return {"name": nm, "maker": "", "story": "", "soul": str(p.get("prompt", "")) if not p.is_empty() else "",
		"addendum": "" if is_profile_slot(slot) else order_strategy(slot), "controller": ctrl}

## The exact input passed to AiSaveToCircuit.serialize for a slot plus optional dialog fields.
func build_save_to_circuit(slot: Dictionary, i: int, fields: Dictionary = {}) -> Dictionary:
	var d := save_to_circuit_defaults(slot, i)
	var input := {"name": fields.get("name", d.name), "maker": fields.get("maker", d.maker), "story": fields.get("story", d.story),
		"soul": fields.get("soul", d.soul), "addendum": fields.get("addendum", d.addendum), "controller": d.controller}
	for k in ["temperature", "max_tokens"]:
		if d.controller.has(k):
			input[k] = d.controller[k]
	return input

## {"ok", "payload", "error"} for a slot form, without writing anything.
func save_to_circuit_payload(slot: Dictionary, i: int, fields: Dictionary = {}) -> Dictionary:
	return _SaveToCircuit.serialize(build_save_to_circuit(slot, i, fields))

func _open_save_to_circuit(slot: Dictionary, i: int) -> void:
	var d := save_to_circuit_defaults(slot, i)
	var payload := _SaveToCircuit.compose(build_save_to_circuit(slot, i))
	_save_ctx = {"slot": slot, "i": i}
	_save_name.text = str(payload.get("name", ""))
	_save_maker.text = str(payload.get("maker", ""))
	_save_story.text = str(payload.get("story", ""))
	_save_soul.text = str(payload.get("soul", ""))
	_save_addendum.text = str(payload.get("addendum", ""))
	_save_info.text = "Model %s on %s · saved under user://circuit-exports/" % [str(payload.get("model", "?")), str(payload.get("service", "?"))]
	_save_status.text = ""
	_save_panel.visible = true
	if _save_name.text.strip_edges() == "":
		_save_name.grab_focus.call_deferred()
	else:
		_save_soul.grab_focus.call_deferred()

func _save_dialog_save() -> void:
	if _save_ctx.is_empty():
		return
	var slot: Dictionary = _save_ctx.slot
	var i := int(_save_ctx.i)
	var fields := {"name": _save_name.text, "maker": _save_maker.text, "story": _save_story.text,
		"soul": _save_soul.text, "addendum": _save_addendum.text}
	var r := _SaveToCircuit.write_file(build_save_to_circuit(slot, i, fields))
	if r.ok:
		_save_status.add_theme_color_override("font_color", Art.LIME)
		_save_status.text = "Saved " + str(r.path)
		if slot.has("save_note"):
			slot.save_note.text = "Saved to Circuit: " + str(r.path)
	else:
		_save_status.add_theme_color_override("font_color", Color(1, 0.45, 0.45))
		_save_status.text = "Not saved: " + str(r.error)

# ------------------------------------------------------------------ bot profiles (docs/profiles.md)
## Read every profile file (res://ai/profiles, user://profiles); a bad file is skipped and named in the warning line.
func _load_profiles() -> void:
	var r: Dictionary = AiBotProfiles.load_all(profile_dirs if not profile_dirs.is_empty() else [AiBotProfiles.DIR, AiBotProfiles.USER_DIR])
	_profiles = r.profiles
	_profile_errors = r.errors
	for e in _profile_errors:
		push_warning("bot profile skipped: %s: %s" % [e.file, e.error])

func is_profile_slot(s: Dictionary) -> bool:
	return str(_seat_kind(s).type) == "profile"

## The profile a slot plays ({} when it is not a profile slot or there are no profiles).
func slot_profile(s: Dictionary) -> Dictionary:
	if not is_profile_slot(s) or _profiles.is_empty():
		return {}
	var i: int = s.profile.selected
	return _profiles[i] if i >= 0 and i < _profiles.size() else {}

## What a slot plays as: human, scripted, llm or remote_api (a profile slot: its model's type; "profile" when none).
func slot_type(s: Dictionary) -> String:
	if is_profile_slot(s):
		var p := slot_profile(s)
		return str(p.controller.type) if not p.is_empty() else "profile"
	return str(_seat_kind(s).type)

## A slot's orders mode: the profile's for a profile slot, else the orders form's.
func slot_mode(s: Dictionary) -> String:
	return str(slot_profile(s).get("mode", "benchmark")) if is_profile_slot(s) else order_mode(s)

## The model-picker choice (_catalog index) behind a slot, so its install state and Get model row apply: a Local LLM
## slot's pick, or a profile's model when it is a catalog id, a local GGUF or an Ollama tag on the default server.
func slot_model_idx(s: Dictionary) -> int:
	if is_profile_slot(s):
		return profile_choice(slot_profile(s))
	if str(_seat_kind(s).type) != "llm" or s.model.selected >= _catalog.size():
		return -1
	return s.model.selected

func profile_choice(p: Dictionary) -> int:
	if p.is_empty() or str(p.controller.type) != "llm" or p.get("custom_url", false):
		return -1
	for i in _catalog.size():
		var ch: Dictionary = _catalog[i]
		var e: Dictionary = ch.get("entry", {})
		if p.has("catalog_id") or str(p.model).begins_with("local:"):
			if str(e.get("id", "")) == str(p.get("catalog_id", p.model)) and str(ch.backend) == str(p.backend):
				return i
		elif p.has("ollama") and str(ch.backend) == "ollama" and str(e.get("ollama", "")) == str(p.ollama):
			return i
	return -1

## Picking a remote profile fills the slot's key fields with the env var it names; the key itself comes from that
## env var or the paste box, never from the file.
func _apply_profile(s: Dictionary) -> void:
	var p := slot_profile(s)
	if p.is_empty() or str(p.controller.type) != "remote_api":
		return
	var pid := _Providers.resolve(p.controller)
	if pid != "":
		s.provider.select(_Providers.ORDER.find(pid))
	s.remote_model.text = str(p.controller.model)
	s.model_typed = not (str(p.controller.model) in _Providers.model_ids(pid))
	s.key_env.text = str(p.controller.get("api_key_env", ""))
	s.list_shown = ""

## What the profile slot shows under its picker: description, model, mode, and the exact prompt the model gets.
func _profile_note(p: Dictionary) -> String:
	if p.is_empty():
		return "No bot profiles found: add one to game/ai/profiles (docs/profiles.md)." if _profiles.is_empty() else ""
	var lines := PackedStringArray()
	if str(p.description) != "":
		lines.append(str(p.description))
	lines.append("Model %s · %s · %s%s · mode %s" % [p.model, str(p.backend).replace("_", "-"), p.kind, " (paid per decision)" if p.paid else "", p.mode])
	if str(p.prompt) != "":
		lines.append("Prompt, at the top of every turn (~%d tokens): %s" % [int(p.prompt_tokens), p.prompt])
	else:
		lines.append("No prompt: the model gets the rules and the game state, nothing else.")
	lines.append(str(p.file))
	return "\n".join(lines)

## The controller config of a profile slot: the profile's, plus a llama-server this screen started for its model and
## the key handling of a Remote API slot.
func _profile_config(s: Dictionary, si: int) -> Dictionary:
	var p := slot_profile(s)
	if p.is_empty():
		return {"type": "invalid", "error": "no bot profile picked"}
	var c: Dictionary = (p.controller as Dictionary).duplicate(true)
	var idx := slot_model_idx(s)
	if idx >= 0 and _overrides.has(idx):
		c.merge(_overrides[idx], true)
	if str(c.type) == "remote_api":
		c["api_key_env"] = _api_key_env(s, si)
	return c

func _lbl(t: String) -> Label:
	var l := UiTheme.label(t, UiTheme.FS_BODY, Art.TEXT_DIM)
	l.custom_minimum_size = Vector2(110, 0)
	return l

func _refresh() -> void:
	var humans := 0
	for s in _slots:
		var t := slot_type(s)
		var room: bool = seats() == 2 and t in ["human", "scripted"]
		if s.banner:
			(s.banner as FactionBanner).show_side(slot_faction(s), 155.0 if room else 0.0)
			s.banner.visible = room
		s.how.visible = room
		s.role.text = controller_hint(s)
		var prof := is_profile_slot(s)
		var idx := slot_model_idx(s)
		_refresh_orders(s, t in ["llm", "remote_api"] and not prof)
		if s.has("save_box"):
			s.save_box.visible = not web_build() and t in ["llm", "remote_api", "profile"]
		s.profile_box.visible = prof
		s.profile_note.text = _profile_note(slot_profile(s)) if prof else ""
		s.model_box.visible = t == "llm" and not prof
		s.model_hint.visible = t == "llm" and not prof
		s.remote_box.visible = t == "remote_api"
		if t == "remote_api" and not prof:
			_update_remote_list(s)
		s.provider_row.visible = not prof
		s.remote_pick_row.visible = not prof
		s.model_info.visible = not prof
		s.model_find_row.visible = not prof and (s.list_models as Array).size() > FIND_MIN
		s.remote_model_row.visible = not prof and _custom_shown(s)
		s.get_row.visible = t == "llm" and idx >= 0 and idx < _catalog.size()
		s.note.text = ""
		if t == "llm" and idx >= 0 and idx < _catalog.size():
			if not prof:
				s.note.text = str(_catalog[idx].note)
			_show_model_state(s, idx)
		if not (s.agent as Dictionary).is_empty():
			_refresh_agent(s)
		if t == "human":
			humans += 1
		if t == "remote_api":
			var k := remote_key(s)
			s.key_status.text = str(k.msg)
			var col := Art.LIME if k.key != "" else Color(1, 0.45, 0.45)
			if k.key != "" and str(k.get("warn", "")) != "":
				col = Color(1, 0.8, 0.3)
			s.key_status.add_theme_color_override("font_color", col)
	var w: PackedStringArray = []
	if online != "":
		humans = 1   # the hidden second seat is not on this screen: no hotseat or spectate notes
		var mine := slot_type(_slots[0])
		if mine == "human":
			w.append("Online: you play this seat yourself; your orders reach the other player about a quarter of a second later.")
		else:
			w.append("Online: this seat runs on this machine%s; only its orders cross the network. You watch through its fog." % (
				" with your key, which never leaves it" if mine == "remote_api" else ""))
	if humans > 2:
		w.append("Hotseat: %d players share this screen. F4 passes the seat to the next (the match pauses and the screen is hidden while you swap)." % humans)
	elif humans == 2:
		w.append("Hotseat: both players share this screen. F4 passes the seat (the match pauses and the screen is hidden while you swap).")
	if humans == 0:
		w.append("No human: spectate mode (free camera, both thinking panels, F2 cycles vision).")
	for s in _slots:
		var idx := slot_model_idx(s)
		if slot_type(s) == "llm" and idx >= 0 and str(model_state(idx).status) in ["missing", "error"] \
				and not model_state(idx).get("downloaded", false):
			w.append("A Local LLM slot's model is not installed yet: press Get model (or ollama pull <tag> yourself).")
			break
	if not _downloads.is_empty():
		w.append("Downloading a model: START waits until it finishes or you cancel it.")
	for s in _slots:
		if slot_type(s) == "remote_api" and remote_key(s).key == "":
			w.append("A Remote API slot has no key: paste one (or set its env var and relaunch). START is blocked until then.")
			break
	for s in _slots:
		if slot_type(s) == "remote_api" and not is_profile_slot(s) and s.remote_model.text.strip_edges() == "":
			w.append("A Remote API slot has no model: pick one from its list (or type an id under Custom model id). START is blocked until then.")
			break
	if _slots.any(func(s): return is_profile_slot(s)):
		if _profiles.is_empty():
			w.append("No bot profiles to pick: add a .md file to game/ai/profiles (docs/profiles.md). START is blocked until then.")
		if not _profile_errors.is_empty():
			w.append("Skipped %d bad bot profile file%s: %s." % [_profile_errors.size(), "" if _profile_errors.size() == 1 else "s",
				"; ".join(_profile_errors.map(func(e): return "%s (%s)" % [str(e.file).get_file(), AiOrders.clean(e.error, 90)]))])
	var n_coached := 0
	for s in _slots:
		if slot_type(s) in ["llm", "remote_api"] and slot_mode(s) == "coached":
			n_coached += 1
	if n_coached > 0 and online != "":
		w.append("Coached: give your own model live orders from its thinking card during the match.")
	elif n_coached > 0 and humans > 0:
		w.append("Coaching works when you spectate (no human player): set both Controllers to AI to coach.")
	elif n_coached > 2:
		w.append("%d coached AIs on one screen: F2 switches between their views; no side's fog is private." % n_coached)
	elif n_coached == 2:
		w.append("Two coached AIs on one screen: F2 switches between their views; neither side's fog is private.")
	elif n_coached == 1:
		w.append("Coached AI: your view is locked to its side's fog; give orders from its thinking card (Enter focuses the order box). Coached games are unrated.")
	if _ruleset != null and is_v2():
		var vw := v2_warning()
		if vw != "":
			w.append(vw)
	_warn.text = "  ".join(w)
	if _pages:
		_pages.refresh()

static func controller_hint(s: Dictionary) -> String:
	var kind: Dictionary = CONTROLLERS[s.ctrl.get_selected_id()][1]
	match str(kind.type):
		"human": return "You give the orders. Share the screen with F4 if another human joins."
		"scripted":
			match str(kind.level):
				"easy": return "This bot gives you time to get your base running."
				"normal": return "A bot runs this army. You can play without a model or a connection."
				"hard": return "A tougher bot builds an army and fights for the map."
				"warlord": return "The Warlord leads a full army. Try At war to skip the opening build."
		"llm": return "A model on this computer gives the orders. Pick an installed model or get one."
		"remote_api": return "A model at a provider gives the orders. Calls use your key and can cost money."
		"profile": return "A saved bot brings its own model and orders."
		"webmcp": return "A connected browser agent plays this seat."
	return ""

## Where a Remote API slot's key comes from: {key, env, msg, warn}. A key pasted into either field
## wins; otherwise the env var named in "or env var" is read from this process's environment. "warn" is set when the
## key clearly belongs to another provider (sk-ant- under OpenAI, say): START still works, the line turns amber.
func remote_key(s: Dictionary) -> Dictionary:
	var pasted := str(s.key_value.text).strip_edges()
	var env := str(s.key_env.text).strip_edges()
	if pasted == "" and _looks_like_key(env):
		pasted = env   # a key pasted into the env var field by mistake
		env = ""
	var pid := _slot_provider(s)
	if pasted != "":
		var warn := _Providers.key_mismatch(pid, pasted)
		return {"key": pasted, "env": "", "warn": warn, "msg": ("✓ Using the pasted key (…%s)." % pasted.right(4)) \
			+ (" ⚠ %s: the API will refuse it." % warn if warn != "" else "")}
	if env == "":
		return {"key": "", "env": "", "msg": "✗ No key: paste one above, or name the env var that holds it."}
	var v := OS.get_environment(env)
	if v != "":
		var warn := _Providers.key_mismatch(pid, v)
		return {"key": v, "env": env, "warn": warn, "msg": ("✓ Found $%s in the environment (…%s)." % [env, v.right(4)]) \
			+ (" ⚠ %s: the API will refuse it." % warn if warn != "" else "")}
	return {"key": "", "env": env, "msg": "✗ $%s is not set in this game's environment (apps opened from Finder or the dock don't see shell exports). Paste the key above, or launch from a shell where it is set." % env}

## The provider a Remote API slot picked (a profile slot: its profile's provider; "" for one the table does not know).
func remote_provider(s: Dictionary) -> String:
	var i: int = s.provider.selected
	return str(_Providers.ORDER[i]) if i >= 0 and i < _Providers.ORDER.size() else str(_Providers.ORDER[0])

func _slot_provider(s: Dictionary) -> String:
	if is_profile_slot(s):
		var p := slot_profile(s)
		return _Providers.resolve(p.controller) if not p.is_empty() else ""
	return remote_provider(s)

## Switch a Remote API slot to provider `pid`: its model list, and its usual key env var and default model unless the
## player typed their own (an env var name, or a model id under "Custom model id…"; another provider's built-in model
## counts as not typed).
func set_remote_provider(s: Dictionary, pid: String) -> void:
	var i := _Providers.ORDER.find(pid)
	if i < 0:
		return
	if s.provider.selected != i:
		s.provider.select(i)
	var env := str(s.key_env.text).strip_edges()
	if env == "" or env in _Providers.key_envs():
		s.key_env.text = str(_Providers.info(pid).api_key_env)
	var m := str(s.remote_model.text).strip_edges()
	var builtin := false
	for p in _Providers.ORDER:
		if m in _Providers.model_ids(p):
			builtin = true
	# A list that failed to load is tried again when its provider is picked again.
	for sig in _lists.keys():
		if str(_lists[sig].status) == "failed":
			_lists.erase(sig)
	var l := _slot_list(s)
	s.list_models = l.models
	if m == "" or builtin or not s.model_typed:
		s.remote_model.text = _ModelList.default_in(pid, l.models)
		s.model_typed = false
		s.custom_open = false
	s.model_find.text = ""
	s.list_shown = ""
	_refresh()

## The player picked item `i` of a Remote API slot's model list: a model (its id becomes the slot's model), or
## "Custom model id…" (shows the id field, keeping the current id to edit).
func pick_remote_model(s: Dictionary, i: int) -> void:
	var pick: OptionButton = s.remote_pick
	var id: Variant = pick.get_item_metadata(i) if i >= 0 and i < pick.item_count else null
	if typeof(id) != TYPE_STRING:
		return
	if str(id) == "":
		s.custom_open = true
		s.remote_model_row.visible = true
		s.remote_model.grab_focus.call_deferred()
	else:
		s.custom_open = false
		s.model_typed = false
		s.remote_model.text = str(id)
	_refresh()

## Whether the slot shows its model id field: "Custom model id…" picked, or a model id its list does not have.
func _custom_shown(s: Dictionary) -> bool:
	return bool(s.custom_open) or not _list_has(s.list_models, str(s.remote_model.text).strip_edges())

static func _list_has(models: Array, id: String) -> bool:
	return id != "" and models.any(func(e): return str(e.id) == id)

## What a Remote API slot's picker lists now: {models, status, error}. status: builtin (no key), waiting / loading
## (its provider's list is on its way), ok (fetched), failed (the built-in list, and why).
func _slot_list(s: Dictionary) -> Dictionary:
	var pid := remote_provider(s)
	var key := str(remote_key(s).key)
	var builtin := {"models": _Providers.models(pid), "status": "builtin", "error": ""}
	if key == "" or web_build():
		return builtin
	var e: Dictionary = _lists.get(_list_sig(pid, key), {})
	if e.is_empty():
		builtin.status = "waiting"
	elif str(e.status) == "ok":
		return {"models": e.models, "status": "ok", "error": ""}
	else:
		builtin.status = str(e.status)
		builtin.error = str(e.get("error", ""))
	return builtin

## A fetched list's cache key: provider, the key's hash (never the key) and the endpoint.
func _list_sig(pid: String, key: String) -> String:
	return "%s|%d|%s" % [pid, key.hash(), str(list_base_override.get(pid, ""))]

## Keep a Remote API slot's picker in step with its provider and key: fetch the provider's list once a key is there,
## show it when it arrives (the built-in list until then, or if it fails), and say where the list came from.
func _update_remote_list(s: Dictionary) -> void:
	var pid := remote_provider(s)
	var key := str(remote_key(s).key)
	var sig := _list_sig(pid, key) if key != "" else "%s|builtin" % pid
	if key != "" and not web_build() and not _lists.has(sig) and str(s.list_wait) != sig and is_inside_tree():
		s.list_wait = sig
		get_tree().create_timer(LIST_DELAY).timeout.connect(_fetch_list.bind(s, sig, pid, key))
	var l := _slot_list(s)
	var shown := "%s|%s" % [sig, l.status]
	if shown != str(s.list_shown):
		s.list_shown = shown
		s.list_models = l.models
		var cur := str(s.remote_model.text).strip_edges()
		if not s.model_typed and not _list_has(l.models, cur):
			# The model was picked from a list that no longer has it: the provider's default in this list.
			s.remote_model.text = _ModelList.default_in(pid, l.models)
			s.custom_open = false
		_fill_remote_models(s)
	s.model_info.text = _list_note(s, l)

## LIST_DELAY after the key or provider changed, if they are still the same: the provider's list-models call
## (ai/llm/model_list.gd). The key is only passed to it; the result is kept under the key's hash.
func _fetch_list(s: Dictionary, sig: String, pid: String, key: String) -> void:
	if not is_inside_tree() or str(s.list_wait) != sig or _lists.has(sig):
		return
	_lists[sig] = {"status": "loading", "models": [], "error": ""}
	_refresh()
	_fetch_job(pid, key, str(list_base_override.get(pid, "")), _alive, _list_done.bind(sig))

func _list_done(r: Dictionary, sig: String) -> void:
	if not is_inside_tree():
		return
	_lists[sig] = {"status": "ok" if r.ok else "failed", "models": r.models, "error": str(r.error)}
	_refresh()

## The call runs in a static coroutine, not in one of this screen's: leaving the screen mid-call (Back frees it) turns
## alive.on false, which aborts the request, and nothing is left to resume on a freed screen.
static func _fetch_job(pid: String, key: String, base: String, alive: Dictionary, done: Callable) -> void:
	var r: Dictionary = await _ModelList.fetch(pid, key, base, func(): return not bool(alive.on))
	if bool(alive.on) and done.is_valid():
		done.call(r)

## The dim line under the picker: the model id, and where the list came from.
func _list_note(s: Dictionary, l: Dictionary) -> String:
	var pid := remote_provider(s)
	var who := _Providers.label(pid)
	var cur := str(s.remote_model.text).strip_edges()
	var src := ""
	match str(l.status):
		"builtin":
			src = "built-in list (checked %s); with a key it loads %s's own list" % [_Providers.CHECKED, who]
		"waiting", "loading":
			src = "loading %s's model list…" % who
		"ok":
			src = "%d models from %s's list%s" % [(l.models as Array).size(), who, " (models that take tools)" if pid == "openrouter" else ""]
		"failed":
			src = "couldn't load %s's list (%s): built-in list" % [who, _ModelList.describe_error(str(l.error))]
	return ("%s  ·  %s" % [cur, src]) if cur != "" else src

## The slot's model picker: its list (filtered by the Find field), grouped under headers when it has more than one
## group (Suggested, then More models, or OpenRouter's vendors), then "Custom model id…". The current model always
## stays in the list, so a search never changes the pick.
func _fill_remote_models(s: Dictionary) -> void:
	var pick: OptionButton = s.remote_pick
	var all: Array = s.list_models
	var cur := str(s.remote_model.text).strip_edges()
	var words := str(s.model_find.text).strip_edges().to_lower().split(" ", false)
	var shown := all.filter(func(e): return str(e.id) == cur or _model_matches(e, words))
	var groups := {}
	for e in shown:
		groups[str(e.get("group", ""))] = true
	pick.clear()
	var last := "\n"   # no group is called that, so the first item opens a group
	for e in shown:
		var g := str(e.get("group", ""))
		if groups.size() > 1 and g != last:
			pick.add_separator(g)
		last = g
		pick.add_item(_model_label(e))
		pick.set_item_metadata(pick.item_count - 1, str(e.id))
		pick.set_item_tooltip(pick.item_count - 1, str(e.id))
	pick.add_separator("%d of %d models match" % [shown.size(), all.size()] if shown.size() < all.size() else "")
	pick.add_item(CUSTOM_MODEL_ITEM)
	pick.set_item_metadata(pick.item_count - 1, "")
	pick.set_item_tooltip(pick.item_count - 1, "Type any model id this provider serves.")
	_sync_remote_pick(s)

static func _model_matches(e: Dictionary, words: PackedStringArray) -> bool:
	var hay := ("%s %s %s %s" % [e.get("name", ""), e.id, e.get("vendor", ""), e.get("note", "")]).to_lower()
	for w in words:
		if not hay.contains(w):
			return false
	return true

## "Claude Sonnet 5.5  ·  balanced"; an OpenRouter model outside its vendor's group is "Anthropic: Claude Sonnet 5.5".
static func _model_label(e: Dictionary) -> String:
	var n := str(e.get("name", e.id))
	var vendor := str(e.get("vendor", ""))
	if vendor != "" and str(e.get("group", "")) in ["", "Suggested"]:
		n = "%s: %s" % [vendor, n]
	var note := str(e.get("note", ""))
	return n + ("  ·  " + note if note != "" else "")

## Select the listed model whose id the slot plays, or "Custom model id…" for one its list does not have.
func _sync_remote_pick(s: Dictionary) -> void:
	var pick: OptionButton = s.remote_pick
	var cur := str(s.remote_model.text).strip_edges()
	var sel := pick.item_count - 1
	for i in pick.item_count:
		var id: Variant = pick.get_item_metadata(i)
		if cur != "" and not pick.is_item_separator(i) and typeof(id) == TYPE_STRING and str(id) == cur:
			sel = i
			break
	if pick.selected != sel:
		pick.select(sel)
	s.remote_model_row.visible = s.remote_pick_row.visible and _custom_shown(s)

static func _looks_like_key(t: String) -> bool:
	return t.begins_with("sk-") or (t.length() >= 32 and not t.contains(" ") and t != t.to_upper())

## The env var name a remote slot's config carries. A pasted key is handed to the client through a process-local
## env var, so the config (and every trace/replay written from it) holds only the name.
func _api_key_env(s: Dictionary, si: int) -> String:
	var k := remote_key(s)
	if k.key != "" and k.env == "":
		var name := "NEON_BRASS_API_KEY_P%d" % (si + 1)
		OS.set_environment(name, str(k.key))
		return name
	return str(k.env) if str(k.env) != "" else s.key_env.text.strip_edges()

func build_config() -> Dictionary:
	var f: Array = []
	var c: Array = []
	for si in _slots.size():
		var s: Dictionary = _slots[si]
		f.append(slot_faction(s))
		var base: Dictionary = (_seat_kind(s) as Dictionary).duplicate()
		match str(base.type):
			"llm":
				if s.model.selected >= 0 and s.model.selected < _catalog.size():
					base.merge(_catalog[s.model.selected].controller, true)
					if _overrides.has(s.model.selected):
						base.merge(_overrides[s.model.selected], true)
				base["max_think_ms"] = 20000
			"remote_api":
				base["provider"] = remote_provider(s)
				base["model"] = s.remote_model.text.strip_edges()
				base["api_key_env"] = _api_key_env(s, si)
				base["max_think_ms"] = 30000
			"webmcp":
				base["max_think_ms"] = AGENT_THINK_MS
			"profile":
				# The profile's own config: model, rules-only seat, mode and strategy (docs/profiles.md).
				base = _profile_config(s, si)
		if str(base.type) in ["llm", "remote_api"] and not is_profile_slot(s) and order_mode(s) != "benchmark":
			# Benchmark slots add nothing, so their configs stay as before (docs/orders.md).
			base["mode"] = order_mode(s)
			base["strategy"] = {"fields": order_fields(s), "notes": AiOrders.clean(s.order_notes.text, AiOrders.NOTES_MAX_CHARS)}
		c.append(base)
	var cfg := quick_config(f[0], f[1], c[0], c[1], int(_seed.value))
	for si in range(2, _slots.size()):
		cfg["players"].append({"faction": f[si], "controller": c[si]})
	if in_teams() and online == "":
		for si in 4:
			cfg["players"][si]["team"] = "a" if si < 2 else "b"
	if is_v2():   # v2 only: a v1 config carries no "ruleset" key (spec-v2 §1)
		cfg = as_v2(cfg, str(_card.value()))
		if _air.visible and _air.button_pressed:
			cfg["airships"] = true
		if _press.visible and _press.button_pressed:
			cfg["pressure"] = true
		if _war.visible and _war.button_pressed:
			_WarStart.apply(cfg)
		if _reports.visible and _reports.button_pressed:
			cfg["false_reports"] = true
	else:
		cfg["map"] = _card.value()
	cfg["speed"] = [0.5, 1.0, 2.0, 4.0, 8.0][_speed.selected]
	return cfg

func _start() -> void:
	if not _downloads.is_empty():
		_refresh()
		return
	if online == "join" and online_code() == "":
		_warn.text = "Type the 6-character code the other player shared with you."
		_online_code.grab_focus()
		return
	for s in _slots:
		if (slot_type(s) == "remote_api" and remote_key(s).key == "") or slot_type(s) == "profile" \
				or (slot_type(s) == "remote_api" and not is_profile_slot(s) and s.remote_model.text.strip_edges() == ""):
			_refresh()
			return
	# llama-server models already on disk but not served yet: launch them before the match.
	for s in _slots:
		var idx := slot_model_idx(s)
		if slot_type(s) != "llm" or idx < 0 or idx >= _catalog.size():
			continue
		if str(_catalog[idx].backend) == "llama_server" and not _overrides.has(idx) and model_state(idx).get("downloaded", false):
			await _get_model(idx)
			if not is_inside_tree() or not _overrides.has(idx):
				_refresh()   # the slot shows why the server did not start
				return
	start.emit(build_config())

# ------------------------------------------------------------------ online (docs/online.md)
## Where the second seat card would be: what the other player does, and what leaves this machine.
func _online_card() -> Control:
	var pc := PanelContainer.new()
	pc.add_theme_stylebox_override("panel", UiTheme.panel(Art.team_color(1).darkened(0.5)))
	pc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 12)
	pc.add_child(v)
	v.add_child(UiTheme.neon_label("THE OTHER PLAYER", UiTheme.FS_HEADING, Art.team_color(1)))
	var lines := {
		"create": "You get a code to share. The other player types it in Online › Join with code, picks their own seat on their own machine, and the match starts.",
		"join": "Type the code the other player shared. They already picked the rules and the map; you pick your seat here.",
		"quick": "You wait in the queue and play the next player who is also looking for a match. Quick matches use the Depth rules on the default Depth map.",
	}
	for t in [str(lines.get(online, "")),
			"Each player's seat runs on their own machine: a human, a scripted bot, a local model or a Remote API model with that player's own key.",
			"Only orders and match state cross the network. Keys, prompts and model output stay on the machine that owns them.",
			"Both machines run the whole match, so a modified game could see through the fog: play people you trust."]:
		var l := UiTheme.label(t, UiTheme.FS_BODY, Art.TEXT)
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		v.add_child(l)
	return pc

func _online_code_row() -> Control:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 14)
	h.add_child(UiTheme.label("Match code", UiTheme.FS_BODY, Art.TEXT_DIM))
	_online_code = LineEdit.new()
	_online_code.placeholder_text = "e.g. K7Q2MX"
	_online_code.max_length = 9
	_online_code.custom_minimum_size = Vector2(220, 40)
	_online_code.add_theme_font_size_override("font_size", UiTheme.FS_SUBTITLE)
	_online_code.text_submitted.connect(func(_t): _start())
	h.add_child(_online_code)
	return h

## Test hook (screenshots, ui/dev): pick seat i's controller by its CONTROLLERS label, as a click would.
func select_controller(i: int, label: String) -> void:
	var ctrl: OptionButton = _slots[i].ctrl
	for j in ctrl.item_count:
		if ctrl.get_item_text(j) == label:
			ctrl.select(j)
			ctrl.item_selected.emit(j)
			return

## The code typed on the join page: upper case, separators dropped ("" when it cannot be one).
func online_code() -> String:
	if _online_code == null:
		return ""
	var c := _online_code.text.strip_edges().to_upper().replace("-", "").replace(" ", "")
	return c if c.length() == 6 else ""

## The rules a created match is played under (the server clamps them; quick match uses its defaults).
func online_rules() -> Dictionary:
	var r := {"ruleset": "v2" if is_v2() else "v1", "seed": int(_seed.value), "speed": 1.0}
	r["map"] = str(_card.value())
	if seats() > 2:
		r["seats"] = seats()
	if in_teams():
		r["teams"] = "2v2"
	return r

# ------------------------------------------------------------------ Get model (#29)
func _downloader() -> AiModelDownloader:
	var dl := AiModelDownloader.new()
	if ollama_url_override != "":
		dl.ollama_url = ollama_url_override
	if min_free_override >= 0:
		dl.min_free_after = min_free_override
	return dl

func _detect_backends() -> void:
	_backends = {}
	_refresh()
	var r: Dictionary = await _downloader().detect_backends()
	if not is_inside_tree():
		return
	_backends = r
	_model_state.clear()
	_sort_installed_first()
	_refresh()

## Installed models first (● in the list), then the ones that need a download, so nobody has to
## scroll the whole catalog to find what is already on disk. Ollama models that are installed but
## not in the catalog are added too. Choice indices change, so this runs only before any download.
func _sort_installed_first() -> void:
	if not _downloads.is_empty() or not _overrides.is_empty():
		return
	var known := {}
	for ch in _catalog:
		if str(ch.backend) == "ollama":
			known[str(ch.entry.get("ollama", ""))] = true
	var ol: Dictionary = _backends.get("ollama", {})
	var extra: Array = []
	for m in ol.get("models", []):
		var tag := str(m)
		if tag == "" or known.has(tag) or known.has(tag.trim_suffix(":latest")):
			continue
		known[tag] = true
		var url := ollama_url_override if ollama_url_override != "" else str(AiModelCatalog.DEFAULT_URLS.ollama)
		extra.append({"label": "%s · ollama" % tag, "extra": true, "backend": "ollama",
			"note": "%s @ %s · installed in Ollama, not in the benchmarked catalog (tool support is detected at match start)." % [tag, url],
			"controller": {"type": "llm", "backend": "ollama", "base_url": url, "model": tag},
			"entry": {"id": tag, "ollama": tag, "display_name": tag}})
	var prev: Array = []
	for s in _slots:
		prev.append(_catalog[s.model.selected] if s.model.selected >= 0 and s.model.selected < _catalog.size() else null)
	var installed: Array = []
	var rest: Array = []
	for ch in _catalog + extra:
		if _is_installed(ch):
			installed.append(ch)
		else:
			rest.append(ch)
	_catalog = installed + rest
	for si in _slots.size():
		var s: Dictionary = _slots[si]
		s.model.clear()
		for ch in _catalog:
			s.model.add_item(("● %s   (installed)" % ch.label) if _is_installed(ch) else ("    %s" % ch.label))
		var keep: int = _catalog.find(prev[si]) if s.model_touched and prev[si] != null else -1
		s.model.select(keep if keep >= 0 else 0)
		s.model_hint.text = ("● %d installed, listed first · %d more can be downloaded with Get model." % [installed.size(), rest.size()]) if not installed.is_empty() \
			else "No local models installed yet: pick one and press Get model."

func _is_installed(ch: Dictionary) -> bool:
	var e: Dictionary = ch.get("entry", {})
	if e.get("placeholder", false):
		return false
	match str(ch.get("backend", "ollama")):
		"ollama":
			var tag := str(e.get("ollama", ""))
			for m in _backends.get("ollama", {}).get("models", []):
				if str(m) == tag or str(m) == tag + ":latest":
					return true
		"llama_server":
			return AiModelCatalog.new().is_downloaded(e)
	return false

func model_state(idx: int) -> Dictionary:
	if _model_state.has(idx):
		return _model_state[idx]
	return _compute_state(idx)

## Installed/missing/unavailable for one catalog choice, from the detected backends.
func _compute_state(idx: int) -> Dictionary:
	if idx < 0 or idx >= _catalog.size():
		return {"status": "unavailable", "msg": ""}
	var ch: Dictionary = _catalog[idx]
	var e: Dictionary = ch.get("entry", {})
	var gb := float(e.get("size_gb", 0))
	if _backends.is_empty():
		return {"status": "checking", "msg": "Checking installed models…"}
	if e.get("placeholder", false):
		return {"status": "unavailable", "msg": "Placeholder: this fine-tune is not published yet."}
	match str(ch.get("backend", "ollama")):
		"ollama":
			var ol: Dictionary = _backends.get("ollama", {})
			if not ol.get("running", false):
				return {"status": "unavailable", "msg": "Ollama is installed but not running: start the Ollama app or run `ollama serve`, then reopen this screen." if ol.get("installed", false) else "Ollama not found: install it from ollama.com, or pick a llama-server entry."}
			var tag := str(e.get("ollama", ""))
			for m in ol.get("models", []):
				if str(m) == tag or str(m) == tag + ":latest":
					return {"status": "ready", "msg": "Installed in Ollama (%s)." % tag}
			return {"status": "missing", "msg": "Not installed: %.1f GB download, %s free." % [gb, _free_text(AiModelDownloader.ollama_models_dir())]}
		"llama_server":
			var ls: Dictionary = _backends.get("llama_server", {})
			if not ls.get("installed", false):
				return {"status": "unavailable", "msg": "llama-server not found: install llama.cpp (brew install llama.cpp), or pick an Ollama entry."}
			if AiModelCatalog.new().is_downloaded(e):
				if _overrides.has(idx):
					return {"status": "ready", "msg": "Downloaded; llama-server running at %s." % _overrides[idx].base_url}
				return {"status": "missing", "msg": "On disk. START launches llama-server with it (or press Start server now).", "downloaded": true}
			return {"status": "missing", "msg": "Not downloaded: %.1f GB from Hugging Face, %s free." % [gb, _free_text(AiModelCatalog.MODELS_DIR)]}
	return {"status": "unavailable", "msg": ""}

func _free_text(path: String) -> String:
	var f := AiModelDownloader.free_bytes(path)
	return "%.1f GB" % (f / 1e9) if f >= 0 else "unknown space"

func _show_model_state(s: Dictionary, idx: int) -> void:
	var st := model_state(idx)
	var status := str(st.status)
	s.get_status.text = str(st.get("msg", ""))
	s.get_status.add_theme_color_override("font_color", {"ready": Art.LIME, "error": Color(1, 0.45, 0.45), "unavailable": Art.AMBER}.get(status, Art.TEXT_DIM))
	s.bar.visible = status == "downloading"
	if status == "downloading" and float(st.get("total", 0)) > 0:
		s.bar.value = float(st.done) / float(st.total)
	s.get_btn.visible = status in ["missing", "downloading", "error"]
	s.get_btn.disabled = false
	if status == "downloading":
		s.get_btn.text = "Cancel"
	elif st.get("downloaded", false):
		s.get_btn.text = "Start server"
	else:
		s.get_btn.text = "Retry" if status == "error" else "Get model"

func _on_get_pressed(slot_i: int) -> void:
	var s: Dictionary = _slots[slot_i]
	var idx: int = s.model.selected
	if idx < 0 or idx >= _catalog.size():
		return
	if _downloads.has(idx):
		_downloads[idx].cancel()
		return
	_get_model(idx)

## Runs AiModelDownloader.ensure() for one catalog choice (Ollama pull, or GGUF download +
## llama-server). The downloader refuses when the disk would drop under 2 GB free.
func _get_model(idx: int) -> void:
	var ch: Dictionary = _catalog[idx]
	var e: Dictionary = ch.entry
	var backend := str(ch.backend)
	var dl := _downloader()
	_downloads[idx] = dl
	_model_state[idx] = {"status": "downloading", "msg": "Starting…", "done": 0, "total": 0}
	dl.progress.connect(func(_id: String, done: int, total: int, phase: String) -> void:
		if not is_inside_tree():
			return
		var txt := phase if phase != "" else "downloading"
		if total > 0:
			txt = "%s  %.2f / %.2f GB  (%d%%)" % [txt, done / 1e9, total / 1e9, int(100.0 * done / total)]
		_model_state[idx] = {"status": "downloading", "msg": txt, "done": done, "total": total}
		_refresh())
	_refresh()
	var cfg: Dictionary
	if backend == "llama_server" and AiModelCatalog.new().is_downloaded(e):
		_model_state[idx].msg = "Starting llama-server…"
		_refresh()
		var sv: Dictionary = await dl.spawn_llama_server(AiModelCatalog.new().local_gguf_path(e))
		cfg = AiModelCatalog.new().controller_config(str(e.id), "llama_server", sv.base_url) if sv.ok else {"error": sv.error}
		if sv.ok:
			cfg["server_pid"] = sv.pid
	else:
		cfg = await dl.ensure(e, backend)
	spawned_pids.append_array(dl.spawned_pids)
	if not is_inside_tree():
		return
	_downloads.erase(idx)
	if cfg.has("error"):
		var err := str(cfg.error)
		if dl.cancelled:
			err = "Cancelled." + (" Partial files are kept so the next try resumes." if backend == "llama_server" else "")
		_model_state[idx] = {"status": "error", "msg": err}
	else:
		if backend == "llama_server":
			_overrides[idx] = cfg
			_model_state.erase(idx)
		else:
			var ol: Dictionary = _backends.get("ollama", {})
			if ol.has("models"):
				ol.models.append(str(e.get("ollama", "")))
			_model_state.erase(idx)
	_refresh()
