extends SceneTree
## DEV: the screen in matches of more than two (docs/seats.md): the seat board, who is an enemy, surrender, endings, match
## setup. No window needed; prints one JSON line {"ok", "checks"} and exits 0 when all pass.
##   godot --headless --path game -s res://ui/dev/seats_ui_check.gd [-- --only=watch|ally|alone|setup|places]

const MapGen := preload("res://sim/mapgen.gd")

var checks := {}


func _initialize() -> void:
	_run.call_deferred()


func _check(name: String, got: Variant, want: Variant = true) -> void:
	checks[name] = true if got == want else "got %s, want %s" % [str(got), str(want)]


func _config(types: Array, teams: Array = [], map: String = "") -> Dictionary:
	var pl := []
	for i in types.size():
		pl.append({"faction": "hackers" if i % 2 == 0 else "suits", "controller": {"type": "human"} if types[i] == "human" else {"type": "scripted", "level": types[i]}})
		if i < teams.size():
			pl[i]["team"] = teams[i]
	var c := {"seed": 4, "ruleset": "v2", "max_ticks": 72000, "players": pl, "time_mode": "realtime", "speed": 1.0, "headless": false}
	if map != "":
		c["map"] = map
	return c


func _open(cfg: Dictionary) -> Node:
	var g: Node = load("res://ui/game_screen.gd").new()
	root.add_child(g)
	g.start(cfg)
	await _frames(4)
	g._update_resources()
	return g


func _frames(n: int) -> void:
	for i in n:
		await process_frame


## Play on by n ticks at once, then let the screen catch up.
func _ticks(g: Node, n: int) -> void:
	var until: int = int(g.sim.tick) + n
	while int(g.sim.tick) < until and not g.driver.runner.is_over():
		await g.driver.runner.tick_once()
	g.driver._after_steps()   # what the driver does after its own ticks: observations and events
	await _frames(3)
	g._update_resources()


func _raze(g: Node, p: int) -> void:
	for e in g.sim._order:
		if e.alive and e.owner == p and e.type == "hq":
			g.sim._damage(e, 1000000, -1, -1)
			return


func _close(g: Node) -> void:
	g.driver.end_match()
	g.queue_free()
	await _frames(2)


func _end_text(g: Node) -> PackedStringArray:
	var out := PackedStringArray()
	for l in g.hud._end_panel.find_children("*", "Label", true, false):
		if not l.is_queued_for_deletion():
			out.append(l.text)
	return out


## Who came where, from the last page: lines of text in the first look ("1.  P3 HACKERS …"), columns in the new one ("1.", "P3  Hackers").
func _places(txt: PackedStringArray) -> Array:
	var r := RegEx.create_from_string("([1-4]\\.)\\s+(P[1-4])\\b")
	return r.search_all("\n".join(txt)).map(func(m: RegExMatch) -> String: return m.get_string(1) + " " + m.get_string(2))


func _run() -> void:
	load("res://ui/audio_manager.gd").install(root)
	var only := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--only="):
			only = a.trim_prefix("--only=")
	var parts := {"watch": _watch, "ally": _play_with_ally, "alone": _play_alone, "setup": _setup, "places": _map_places}
	for k in parts:
		if only in ["", k]:
			await parts[k].call()
	var bad: Array = checks.keys().filter(func(k): return checks[k] is String)
	print(JSON.stringify({"ok": bad.is_empty(), "checks": checks}))
	quit(0 if bad.is_empty() else 1)


func _map_places() -> void:
	var g := await _open(_config(["hard", "hard"], [], "new-avenue-110"))
	await _frames(12)
	var mm: Minimap = g.hud.minimap
	_check("place_above_map", not g.hud._place.text.is_empty())
	for mark in g.world.map.landmarks:
		var r: Array = mark.rect
		var tile := Vector2(r[0] + r[2] * 0.5, r[1] + r[3] * 0.5)
		var label := mm._get_tooltip(mm._to_mini(tile))
		_check("place_on_map_" + str(mark.kind), not label.is_empty())
		if Foundry.houses():
			var block: Dictionary = g.world._blocks[g.world._tower_at[Vector2i(tile)]]
			_check("place_model_" + str(mark.kind), block.id, "landmark_" + str(mark.kind))
		if mark.kind == "clock":
			g._on_events([{"type": "alert", "owner": 0, "x": tile.x, "y": tile.y}])
			_check("clock_label", label, "Clock tower")
			_check("clock_alert", g.hud._alerts.get_child(-1).text, "P1 Under attack at the clock tower!")
			_check("clock_alert_cooldown", not g.hud.alert_is_new("P1 Under attack!"))
	_check("clock_present", checks.has("clock_label"))
	await _close(g)


func _watch() -> void:
	var g := await _open(_config(["hard", "normal", "easy", "hard"]))
	_check("watch_board", [g.seat_board != null, g.seat_board._rows.size(), g.seat_board._heads.size()], [true, 4, 0])
	_check("watch_no_shapes", range(4).map(func(p): return g.world.team_shape(p)), [-1, -1, -1, -1])
	_check("watch_masts", [g.seat_board._masts.holders.size(), g.seat_board._masts.need, g.seat_board._race.text], [8, 5, "5 of 8 for 4:00 wins"])
	_check("watch_strength", g.seat_board._strength.visible and g.seat_board._strength.parts.size() == 4)
	_check("watch_sees_all", g.seat_board.standings(g).all(func(s): return s.known))
	_check("watch_names", range(4).map(func(p): return g.seat_name(p)), ["Hard bot", "Normal bot", "Easy bot", "Hard bot"])
	_check("watch_top_line", g.hud._res_label.get_parsed_text().contains("Turbine") and g.hud._res_label.get_parsed_text().contains("Everyone for themselves"))
	_check("watch_room", [g.hud._sel_panel.visible, g.hud._cmd_panel.visible, g.hud.watch_hint.visible], [false, false, true])
	_check("watch_no_scripted_cards", g.hud.thinking.cards.size(), 0)
	var seen := []
	for i in 6:
		seen.append(g.vision)
		var k := InputEventKey.new()
		k.keycode = KEY_F2
		k.pressed = true
		g._key(k)
	_check("watch_f2_goes_round", seen, [-1, 0, 1, 2, 3, -1])
	g._set_vision(-1)
	await _ticks(g, 40)
	_raze(g, 1)
	await _ticks(g, 10)
	_check("watch_out", [g.driver.finished, g.seat_board._rows[1].note.text], [false, "OUT"])
	_check("watch_out_gone", g.world.visuals.values().filter(func(v): return v.owner_id == 1).size(), 0)
	_raze(g, 0)
	await _ticks(g, 10)
	_raze(g, 3)
	await _ticks(g, 3)
	g._on_game_over(int(g.sim.winner()))
	var txt := _end_text(g)
	_check("watch_winner", txt[0], "P3 HACKERS WINS")
	_check("watch_places", _places(txt), ["1. P3", "2. P4", "3. P1", "4. P2"])
	await _close(g)


func _play_with_ally() -> void:
	var g := await _open(_config(["human", "normal", "hard", "hard"], ["a", "a", "b", "b"]))
	_check("ally_map", str(g.world.map.name), "both_banks")
	_check("ally_frames", [g.seat_board._rows.size(), g.seat_board._heads.size()], [4, 2])
	_check("ally_shapes", range(4).map(func(p): return g.world.team_shape(p)), [0, 0, 4, 4])
	_check("ally_head", g.seat_board._heads[0].text, "YOUR TEAM    0 of 8 masts")
	_check("ally_known", range(4).map(func(p): return g.viewer_knows(p)), [true, true, false, false])
	_check("ally_first", g.seat_board.standings(g).map(func(s): return s.seat), [0, 1, 2, 3])
	_check("ally_not_hostile", range(4).map(func(p): return g.world.hostile(p)), [false, false, true, true])
	var ally_hq := -1
	for id in g.world.visuals:
		if g.world.visuals[id].type == "hq" and g.world.visuals[id].owner_id == 1:
			ally_hq = id
	_check("ally_seen", ally_hq >= 0 and not g._is_enemy(ally_hq))
	_check("ally_surrender_offered", g.hud._surrender_btn.visible)
	await _ticks(g, 20)
	g._on_hud_action("surrender", null)
	await _ticks(g, 5)
	_check("ally_out", [g.sim.out_since(0) >= 0, g.driver.finished, g.spectate, g.vision, g.world.fog_enabled, g.me], [true, false, true, 0, true, 0])
	_check("ally_still_seen", g.world.visuals.values().any(func(v): return v.type == "hq" and v.owner_id == 1))
	_raze(g, 2)
	await _ticks(g, 5)
	_raze(g, 3)
	await _ticks(g, 3)
	g._on_game_over(int(g.sim.winner()))
	_check("ally_wins_for_both", _end_text(g)[0], "VICTORY")
	await _close(g)


func _play_alone() -> void:
	var g := await _open(_config(["human", "normal", "hard"]))
	_check("alone_map", str(g.world.map.name), "tripod")
	_check("alone_known", range(3).map(func(p): return g.viewer_knows(p)), [true, false, false])
	_check("alone_hidden", [g.seat_board._rows[1].hq.modulate.a, g.seat_board._rows[1].brass.text, g.seat_board._strength.visible], [0.0, "?", false])
	await _ticks(g, 20)
	g._on_hud_action("surrender", null)
	await _ticks(g, 5)
	_check("alone_out_sees_all", [g.vision, g.world.fog_enabled], [-1, false])
	_raze(g, 1)
	await _ticks(g, 3)
	g._on_game_over(int(g.sim.winner()))
	_check("alone_place", _end_text(g)[0], "3RD PLACE")
	await _close(g)


func _setup() -> void:
	var ms: Node = load("res://ui/match_setup.gd").new()
	root.add_child(ms)
	await _frames(2)
	_check("setup_airships", ms.build_config().get("airships"), true)
	_check("setup_pressure_off", ms.build_config().has("pressure"), false)
	ms._press.button_pressed = true
	_check("setup_pressure_on", ms.build_config().get("pressure"), true)
	ms._press.button_pressed = false
	var side_list: OptionButton = ms._slots[0].faction
	var marked := range(side_list.item_count).filter(func(k): return side_list.get_item_text(k).contains("(experiment)")).map(func(k): return str(side_list.get_item_metadata(k)))
	_check("setup_sides_marked_experiment", marked, ["breakers", "lamplighters", "caravan"])
	_check("setup_calm", ms.build_config().has("rules"), false)
	ms._war.button_pressed = true
	_check("setup_at_war", ms.build_config().get("rules", {}).get("start_brass", 0), 4000)
	ms._war.button_pressed = false
	_check("reports_default", [ms._reports.visible, ms.build_config().has("false_reports")], [true, false])
	ms._reports.button_pressed = true
	_check("reports_depth", ms.build_config().get("false_reports"), true)
	_check("setup_new_map_only_by_choice", [ms.build_config().map, ms._card.maps.get_item_text(ms._card.maps.item_count - 1), ms._card._made_row.visible], ["district_two", MapCard.NEW_LABEL, false])
	ms._card.seed_box.value = 5531
	ms._card.maps.select(ms._card.maps.item_count - 1)
	ms._card.maps.item_selected.emit(ms._card.maps.item_count - 1)
	var canals: int = MapCard.GROUND_NAMES.keys().find("canals")
	ms._card._ground.select(canals)
	ms._card._ground.item_selected.emit(canals)
	_check("setup_two", [ms.seats(), ms.build_config().players.size(), ms.build_config().map], [2, 2, "gen%d-2-medium-canals-5531" % MapGen.VERSION])
	for i in 3000:
		if ms._card._facts.text.contains("on foot"):
			break
		await _frames(1)
	_check("setup_new_map_picture", [ms._card._pic.texture != null, ms._card._facts.text.contains("on foot"), ms._card._made_row.visible], [true, true, true])
	_check("setup_says_experiment", [ms._card._facts.text.contains("not shown to be fair"), SimFactory.map_title({"gen": {"seed": 7}}).contains("experiment")], [true, true])
	ms._card.another()
	_check("setup_another_map", ms.build_config().map != "gen%d-2-medium-canals-5531" % MapGen.VERSION and int(ms.build_config().seed) == int(ms._card.seed_box.value))
	ms._card.maps.select(0)
	ms._card.maps.item_selected.emit(0)
	_check("setup_hand_made_map", [ms.build_config().map, ms._card._pic.texture != null, ms._card._made_row.visible], ["district_two", true, false])
	ms._card.seed_box.value = 5531
	ms._card.maps.select(ms._card.maps.item_count - 1)
	ms._card.maps.item_selected.emit(ms._card.maps.item_count - 1)
	ms._sides.select(3)
	ms._sides.item_selected.emit(3)
	var c: Dictionary = ms.build_config()
	_check("setup_2v2", [c.players.map(func(p): return p.get("team", "")), c.map, ms._cards.map(func(x): return x.visible)], [["a", "a", "b", "b"], "gen%d-2v2-medium-canals-5531" % MapGen.VERSION, [true, true, true, true]])
	ms._sides.select(1)
	ms._sides.item_selected.emit(1)
	c = ms.build_config()
	_check("setup_three", [c.players.size(), c.map, c.players.any(func(p): return p.has("team")), ms._cards[3].visible], [3, "gen%d-3-medium-canals-5531" % MapGen.VERSION, false, false])
	var basin: int = MapCard.GROUND_NAMES.keys().find("basin")
	ms._card._ground.select(basin)
	ms._card._size.select(0)
	ms._card._size.item_selected.emit(0)
	_check("setup_no_small_basin_for_three", [ms._card._ground.is_item_disabled(basin), ms._card._ground.selected], [true, 0])
	ms._ruleset.select(1)
	ms._ruleset.item_selected.emit(1)
	c = ms.build_config()
	_check("setup_rush_has_two", [c.players.size(), c.has("ruleset"), ms._sides.visible, c.has("airships")], [2, false, false, false])
	_check("reports_rush", [ms._reports.visible, c.has("false_reports")], [false, false])
	ms.queue_free()
	var om: Node = load("res://ui/match_setup.gd").new()
	om.online = "create"
	root.add_child(om)
	await _frames(2)
	var sides: OptionButton = om._slots[0].faction
	_check("online_has_the_first_two_sides", range(sides.item_count).map(func(k): return sides.is_item_disabled(k)), range(sides.item_count).map(func(k): return k > 1))
	om._reports.button_pressed = true
	_check("reports_online", [om._reports.visible, om.build_config().has("false_reports"), om.online_rules().has("false_reports")], [false, false, false])
	om.queue_free()
	await _frames(1)
