extends SceneTree
## DEV: airships (docs/airships.md), Breakers (docs/breakers.md) Lamplighters (docs/lamplighters.md) and the Caravan (docs/caravan.md) played by hand: every order is a click, a key or a
## button. Units and buildings are put on the map with the sim's test helpers. No window needed; prints one JSON line
## {"ok", "checks"} and exits 0 when all pass.
##   godot --headless --path game -s res://ui/dev/new_sides_check.gd [-- --only=dividend|moonshiner|breakers|lamplighters|caravan|pressure]

var checks := {}
var g: Node
var sent: Array = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	load("res://ui/audio_manager.gd").install(root)
	root.size = Vector2i(1600, 900)
	var only := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--only="):
			only = a.trim_prefix("--only=")
	var parts := {"dividend": _dividend, "moonshiner": _moonshiner, "breakers": _breakers, "lamplighters": _lamplighters, "caravan": _caravan, "pressure": _pressure}
	for k in parts:
		if only in ["", k]:
			await parts[k].call()
	var bad: Array = checks.keys().filter(func(k): return checks[k] is String)
	print(JSON.stringify({"ok": bad.is_empty(), "checks": checks}))
	quit(0 if bad.is_empty() else 1)


func _check(name: String, got: Variant, want: Variant = true) -> void:
	checks[name] = true if got == want else "got %s, want %s" % [str(got), str(want)]


func _frames(n: int) -> void:
	for i in n:
		await process_frame


## The other seat is a person too, so nothing happens that the check did not ask for.
func _open(faction: String, against: String, more := {}) -> void:
	g = load("res://ui/game_screen.gd").new()
	root.add_child(g)
	var cfg := {"seed": 4, "ruleset": "v2", "airships": true, "map": "canal_cross", "max_ticks": 72000, "time_mode": "realtime", "speed": 1.0, "headless": false,
		"players": [{"faction": faction, "controller": {"type": "human"}}, {"faction": against, "controller": {"type": "scripted", "level": "easy", "tune": {"attack_after": 70000}}}]}
	cfg.merge(more, true)
	g.start(cfg)
	sent.clear()
	g.driver.human_result.connect(func(cmd, r): sent.append("%s:%s" % [cmd.tool, "ok" if r.get("ok", false) else str(r.get("error", "?"))]))
	g.world.cam.edge_scroll = false
	g.driver.paused = true   # time moves only in _ticks
	await _frames(4)
	g.sim.debug_set_brass(0, 5000)
	await _ticks(2)


func _close() -> void:
	g.driver.end_match()
	g.queue_free()
	await _frames(2)


func _ticks(n: int) -> void:
	var until: int = int(g.sim.tick) + n
	while int(g.sim.tick) < until and not g.driver.runner.is_over():
		await g.driver.runner.tick_once()
	g.driver._after_steps()
	await _frames(30)   # after a jump the units slide to where they are now
	g._update_resources()


func _mouse(btn: MouseButton, pos: Vector2, pressed: bool) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = btn
	e.pressed = pressed
	e.position = pos
	e.global_position = pos
	root.push_input(e, true)


func _move(pos: Vector2, mask := 0) -> void:
	var e := InputEventMouseMotion.new()
	e.position = pos
	e.global_position = pos
	e.button_mask = mask
	root.push_input(e, true)


func _click(pos: Vector2, btn := MOUSE_BUTTON_LEFT) -> void:
	_move(pos)
	await _frames(1)
	_mouse(btn, pos, true)
	await _frames(1)
	_mouse(btn, pos, false)
	await create_timer(0.32).timeout   # or two clicks become a double click
	await _frames(2)


func _box(from: Vector2, to: Vector2) -> void:
	_move(from)
	_mouse(MOUSE_BUTTON_LEFT, from, true)
	await _frames(1)
	for k in [0.3, 0.7, 1.0]:
		_move(from.lerp(to, k), MOUSE_BUTTON_MASK_LEFT)
		await _frames(1)
	_mouse(MOUSE_BUTTON_LEFT, to, false)
	await _frames(3)


func _key(k: Key) -> void:
	for pressed in [true, false]:
		var e := InputEventKey.new()
		e.keycode = k
		e.physical_keycode = k
		e.pressed = pressed
		root.push_input(e, true)
		await _frames(1)
	await _frames(2)


## Where a thing is drawn: an airship is picked up in the air, not on the ground below it.
func _at(id: int) -> Vector2:
	var v: Node3D = g.world.visuals[id]
	return g.world.cam.camera.unproject_position(v.global_position + Vector3(0, v.pick_height(v.height * 0.4), 0))


func _look(x: float, y: float) -> void:
	g.look_at_tile(Vector2(x, y))
	for i in 60:
		await _frames(1)


func _button(id: String, arg: Variant = null) -> Dictionary:
	for c in g.hud.commands:
		if c.id == id and (arg == null or c.get("arg") == arg):
			return c
	return {}


func _press(id: String, arg: Variant = null) -> void:
	var i: int = g.hud.commands.find(_button(id, arg))
	var live: Array = g.hud._cmd_grid.get_children().filter(func(b): return not b.is_queued_for_deletion())
	if i >= 0 and i < live.size():
		await _click(live[i].get_global_rect().get_center())


func _mine(type: String) -> Array:
	return g.world.visuals.keys().filter(func(id): return g.world.visuals[id].type == type and g.world.visuals[id].owner_id == 0)


func _hp(id: int) -> int:
	var e = g.sim.ents.get(id)
	return int(e.hp) if e != null and e.alive else 0


func _title() -> String:
	var l: Array = g.hud._sel_box.find_children("*", "Label", true, false).filter(func(x): return not x.is_queued_for_deletion() and not x.get_parent().is_queued_for_deletion())
	return "" if l.is_empty() else str(l[0].text).to_lower()


## Valves by key, by button and by a worker's right click; without the option there is no button and O does nothing (docs/pressure.md).
func _pressure() -> void:
	await _open("suits", "hackers")
	var plain: int = g.sim.debug_spawn(0, "factory", 26, 30)
	await _ticks(2)
	await _look(28, 32)
	await _click(_at(plain))
	await _key(KEY_O)
	_check("no_valve_without_the_option", [_button("valve").is_empty(), sent, g.world.visuals[plain].data.has("valve")], [true, [], false])
	await _close()
	await _open("suits", "hackers", {"pressure": true})
	var shop: int = g.sim.debug_spawn(0, "factory", 26, 30)
	var tank: int = g.sim.debug_spawn(0, "tank", 32.5, 33.5)
	var man: int = g.sim.debug_spawn(0, "worker", 29.5, 34.5)
	await _ticks(2)
	await _look(29, 33)
	await _click(_at(shop))
	_check("valve_offered", [_button("valve").get("label"), _button("valve").get("hotkey")], ["Open valve\n+33% speed", "O"])
	await _key(KEY_O)
	await _ticks(2)
	_check("o_opens", [sent, g.sim.debug_ent(shop).valve], [["use_ability:ok"], true])
	g._update_command_card()
	await _frames(3)
	_check("then_it_can_be_shut", _button("valve").get("label"), "Shut valve\nlet it cool")
	await _press("valve")
	await _ticks(2)
	_check("the_button_shuts", g.sim.debug_ent(shop).valve, false)
	sent.clear()
	g._set_selection([shop, tank])
	await _key(KEY_O)
	await _ticks(2)
	_check("o_opens_all_selected", [sent.size(), g.sim.debug_ent(shop).valve, g.sim.debug_ent(tank).valve], [2, true, true])
	g.sim.debug_ent(shop).press = 500
	await _ticks(2)
	await _click(_at(man))
	sent.clear()
	await _click(_at(shop), MOUSE_BUTTON_RIGHT)
	_check("a_worker_is_sent", [g.selection, sent], [[man], ["use_ability:ok"]])
	await _ticks(160)
	_check("and_lets_the_steam_off", [g.sim.debug_ent(shop).press, g.sim.debug_ent(shop).valve], [0, false])
	g.sim.debug_ent(tank).press = 1000
	await _ticks(2)
	g._set_selection([tank])
	g._update_command_card()
	await _frames(3)
	_check("a_burst_one_cannot_be_opened", [g.world.visuals[tank].data.burst, _button("valve").get("enabled")], [true, false])
	await _close()


## The Suits build an airship, it wrecks a gun, and riflemen set it on fire.
func _dividend() -> void:
	await _open("suits", "hackers")
	var works: int = g.sim.debug_spawn(0, "factory", 26, 30)
	await _ticks(2)
	await _look(28, 32)
	await _click(_at(works))
	_check("factory_selected", g.selection, [works])
	_check("airship_waits_for_the_lab", [_button("train", "airship").get("enabled"), str(_button("train", "airship").get("tooltip")).contains("R&D Floor")], [false, true])
	g.sim.debug_spawn(0, "lab", 20, 30)
	await _ticks(2)
	g._update_command_card()
	await _frames(3)
	_check("airship_offered", _button("train", "airship").get("enabled"))
	var cam: bool = g.auto_cam
	await _key(KEY_C)
	_check("airship_ordered_with_c", [sent, g.auto_cam], [["train:ok"], cam])
	await _ticks(960)
	_check("airship_built", _mine("airship").size(), 1)
	if _mine("airship").is_empty():
		return
	var ship: int = _mine("airship")[0]
	var gun: int = g.sim.debug_spawn(1, "turret", 33, 32)
	await _ticks(2)
	var v: Node3D = g.world.visuals[ship]
	await _look(v.position.x, v.position.z)
	await _click(_at(ship))
	_check("airship_selected_in_the_air", g.selection, [ship])
	_check("its_name", _title(), "dividend")
	await _look(32, 32)
	sent.clear()
	var before := _hp(gun)
	await _click(_at(gun), MOUSE_BUTTON_RIGHT)
	_check("bombing_ordered", sent, ["attack:ok"])
	await _ticks(260)
	_check("the_gun_is_hit", _hp(gun) < before)
	for i in 10:
		g.sim.debug_spawn(1, "infantry", 30 + i % 5, 35 + i / 5)
	var burnt := false
	var fell := false
	for i in 60:
		await _ticks(10)
		if g.world.visuals.has(ship):
			burnt = burnt or bool(g.world.visuals[ship].data.get("burning", false))
		else:
			fell = true
			break
	_check("riflemen_bring_it_down", [burnt, fell], [true, true])
	await _ticks(100)
	_check("nothing_left_selected", g.selection, [])
	await _close()


## The Hackers let theirs fall with J, and riflemen are sent at one with a right click.
func _moonshiner() -> void:
	await _open("hackers", "suits")
	var ship: int = g.sim.debug_spawn(0, "airship", 30, 31)
	var men := []
	for i in 4:
		men.append(g.sim.debug_spawn(0, "infantry", 26 + i, 36))
	var foe: int = g.sim.debug_spawn(1, "airship", 32, 38)
	await _ticks(2)
	await _look(30, 34)
	await _click(_at(ship))
	_check("fall_offered", [g.selection, _button("crash").get("hotkey", "")], [[ship], "J"])
	await _key(KEY_J)
	_check("fall_ordered", sent, ["use_ability:ok"])
	await _ticks(90)
	_check("it_fell", _hp(ship), 0)
	await create_timer(1.5).timeout   # the crash shakes the camera
	sent.clear()
	var r := Rect2(_at(men[0]), Vector2.ZERO)
	for m in men:
		r = r.expand(_at(m))
	r = r.grow(12)
	await _box(r.position, r.end)
	var out := men.filter(func(m): return not m in g.selection)
	_check("riflemen_boxed", "" if out.is_empty() else "%s missing; box %s to %s, they are at %s" % [out, r.position, r.end, men.map(func(m): return _at(m))], "")
	var before := _hp(foe)
	await _click(_at(foe), MOUSE_BUTTON_RIGHT)
	_check("shoot_at_it", sent, ["attack:ok"])
	await _ticks(80)
	_check("it_is_hit", _hp(foe) < before)
	await _close()


## The Breakers cut up a wreck, build a Crawler, drive it, and set a turret beside it.
func _breakers() -> void:
	await _open("breakers", "suits")
	var hq: int = _mine("hq")[0]
	var hv: Node3D = g.world.visuals[hq]
	var at := Vector2(hv.position.x, hv.position.z)
	var side := Vector2(1 if at.x < 32 else -1, 1 if at.y < 32 else -1)
	g.sim._leave_wreck("tank", 210, 40, int((at.x + side.x * 5) * 1000), int((at.y + side.y * 5) * 1000))
	await _ticks(2)
	await _look(at.x + side.x * 2, at.y + side.y * 2)
	var wreck := -1
	for id in g.world.visuals:
		if g.world.visuals[id].type == "wreck":
			wreck = id
	_check("wreck_drawn", wreck >= 0)
	var men := _mine("worker")
	await _click(_at(men[0]))
	_check("worker_selected", g.selection, [men[0]])
	await _click(_at(wreck), MOUSE_BUTTON_RIGHT)
	_check("cut_it_up", sent, ["gather:ok"])
	await _ticks(500)
	var left = g.sim.ents.get(wreck)
	_check("brass_from_it", left == null or not left.alive or left.amount < 84)
	await _click(_at(hq))
	_check("hq_offers_a_crawler", [g.selection, _button("train", "crawler").get("enabled"), _button("train", "crawler").get("hotkey")], [[hq], true, "V"])
	sent.clear()
	await _press("train", "crawler")
	_check("crawler_ordered", sent, ["train:ok"])
	await _ticks(480)
	_check("crawler_built", _mine("crawler").size(), 1)
	if _mine("crawler").is_empty():
		return
	var c: int = _mine("crawler")[0]
	var cv: Node3D = g.world.visuals[c]
	await _look(cv.position.x, cv.position.z)
	await _click(_at(c))
	_check("crawler_selected", g.selection, [c])
	sent.clear()
	var goal := Vector2(at.x + side.x * 13, at.y + side.y * 4)
	await _click(g.world.cam.tile_to_screen(goal), MOUSE_BUTTON_RIGHT)
	_check("crawler_sent", sent, ["move:ok"])
	await _ticks(400)
	_check("crawler_there", Vector2(cv.position.x, cv.position.z).distance_to(goal) < 3.0)
	g.sim.debug_spawn(0, "barracks", int(at.x + side.x * 1), int(at.y + side.y * 7))
	await _ticks(2)
	await _look(cv.position.x, cv.position.z)
	g.selection = [men[1]]
	sent.clear()
	await _key(KEY_T)
	_check("turret_mode", g.mode, "build")
	for off in [Vector2(3, 0), Vector2(0, 3), Vector2(-3, 3), Vector2(3, 3), Vector2(-4, 0), Vector2(0, -4)]:
		var sp: Vector2 = g.world.cam.tile_to_screen(Vector2(cv.position.x, cv.position.z) + off)
		_move(sp)
		await _frames(2)
		var gt = g._ghost_tile(sp)
		if gt != null and g._placement_ok(gt):
			await _click(sp)
			break
	_check("turret_beside_the_crawler", sent, ["build:ok"])
	await _close()


## Does this one light the ground on the screen? In the first look it has a disc of its own; in the new one the sheet of its team
## has to show and to hold its place and reach.
func _lights_up(v: EntityVisual) -> bool:
	if not Foundry.on():
		return v._light != null and v._light.visible
	var sheet: Array = g.world.lit_ground._sheets.get(g.world._team(v.owner_id), [])
	if sheet.is_empty() or not (sheet[0] as MeshInstance3D).visible:
		return false
	var m: ShaderMaterial = sheet[1]
	return (m.get_shader_parameter("lights") as Array).slice(0, int(m.get_shader_parameter("count"))).any(func(q: Vector4) -> bool:
		return Vector2(q.x, q.y).distance_to(Vector2(v.position.x, v.position.z)) < 0.2 and is_equal_approx(q.z, GameData.light_radius(v.type, v.faction)))

func _lantern_burns(v: EntityVisual) -> bool:
	return v._foundry_state.x > 0.0 if v._foundry else v._lantern.visible


## The Lamplighters put up two lamps with N, are told when a place is out of reach, and see their chain cut.
func _lamplighters() -> void:
	await _open("lamplighters", "suits")
	var hv: Node3D = g.world.visuals[_mine("hq")[0]]
	var at := Vector2(hv.position.x, hv.position.z)
	var side := Vector2(1 if at.x < 32 else -1, 1 if at.y < 32 else -1)
	_check("the_ground_is_lit", _lights_up(hv))
	await _look(at.x + side.x * 5, at.y + side.y * 5)
	var men := _mine("worker")
	g.selection = [men[0]]
	sent.clear()
	await _key(KEY_N)
	_check("lamp_mode", [g.mode, g.build_type], ["build", "lamp"])
	var far: Vector2 = g.world.cam.tile_to_screen(at + side * 7.5)
	await _click(far)
	_check("too_far_is_refused", [sent, g._anchor_why(Vector2i(at + side * 7.5)).begins_with("Too far: a Lamp must be within 6 tiles")], [[], true])
	var one := await _put_lamp(at, side, [Vector2(3.4, 3.4), Vector2(4.4, 2.2), Vector2(2.2, 4.4), Vector2(4.6, 0.4)])
	_check("first_lamp", [sent, one >= 0], [["build:ok"], true])
	if one < 0:
		return
	await _ticks(260)
	var lv: Node3D = g.world.visuals[one]
	_check("it_burns", [lv.data.get("lit"), _lights_up(lv), _lantern_burns(lv)], [true, true, true])
	sent.clear()
	g.selection = [men[0]]
	await _key(KEY_N)
	var two := await _put_lamp(Vector2(lv.position.x, lv.position.z), side, [Vector2(3.6, 3.6), Vector2(4.6, 2.0), Vector2(2.0, 4.6), Vector2(5.0, 0.2)])
	_check("second_lamp", [sent, two >= 0], [["build:ok"], true])
	if two < 0:
		return
	await _ticks(260)
	_check("the_chain_grows", g.world.visuals[two].data.get("lit"))
	g.sim._damage(g.sim.ents[one], 9999, 1, -1)
	await _ticks(12)
	var tv: Node3D = g.world.visuals[two]
	_check("cut_it_goes_dark", [tv.data.get("lit"), _lights_up(tv), _lantern_burns(tv)], [false, false, false])
	_check("and_one_is_told", g.hud._alerts.get_children().any(func(l): return str(l.get("text")).contains("chain is cut")))
	await _close()


## Clicks on the first of these places that the ghost accepts; the new lamp's id, -1 when there is none.
func _put_lamp(from: Vector2, side: Vector2, offs: Array) -> int:
	var had := _mine("lamp")
	for off in offs:
		var sp: Vector2 = g.world.cam.tile_to_screen(from + Vector2(off.x * side.x, off.y * side.y))
		_move(sp)
		await _frames(2)
		var gt = g._ghost_tile(sp)
		if gt != null and g._placement_ok(gt):
			await _click(sp)
			await _ticks(2)
			var now := _mine("lamp").filter(func(id): return not id in had)
			return now[0] if not now.is_empty() else -1
	return -1


## The Caravan's Flagship is sent off with J and a click, walks on its legs, and settles where it was sent.
func _caravan() -> void:
	await _open("caravan", "suits")
	var hq: int = _mine("hq")[0]
	var v: Node3D = g.world.visuals[hq]
	var at := Vector2(v.position.x, v.position.z)
	var side := Vector2(1 if at.x < 32 else -1, 1 if at.y < 32 else -1)
	for i in g.sim.players[0].explored.size():
		g.sim.players[0].explored[i] = 1
	await _look(at.x + side.x * 4, at.y + side.y * 3)
	await _click(_at(hq))
	_check("walk_offered", [g.selection, _button("walk").get("hotkey", "")], [[hq], "J"])
	_check("it_stands", v._legs_on.size() == 8 and v.lift < 0.01 and not v._legs_on[0].parts[0].visible)
	sent.clear()
	await _key(KEY_J)
	_check("walk_mode", [g.mode, g.build_type], ["walk", "hq"])
	var goal := at
	for off in [Vector2(9, 3), Vector2(8, 5), Vector2(6, 7), Vector2(10, 0), Vector2(7, 2)]:
		var sp: Vector2 = g.world.cam.tile_to_screen(at + Vector2(off.x * side.x, off.y * side.y))
		_move(sp)
		await _frames(2)
		var gt = g._ghost_tile(sp)
		if gt != null and g._settle_why(gt) == "":
			goal = Vector2(gt) + Vector2(2, 2)
			await _click(sp)
			break
	_check("sent_off", [sent, g.mode], [["use_ability:ok"], ""])
	await _ticks(30)
	await create_timer(1.2).timeout
	_check("it_walks_on_its_legs", [v.data.get("walking", false), v.lift > v._walk_alt * 0.9, v._legs_on[0].parts[0].visible], [true, true, true])
	await _ticks(260)
	await create_timer(1.2).timeout
	_check("it_settled_there", [v.data.get("walking", false), v.lift < 0.1, Vector2(v.position.x, v.position.z).distance_to(goal) < 0.6], [false, true, true])
	_check("its_feet_came_along", v._legs_on.all(func(l): return (l.foot as Vector3).distance_to(v.position + Vector3(l.hip.x, 0, l.hip.z)) < 0.1))
	await _click(_at(hq))
	sent.clear()
	await _key(KEY_J)
	_check("it_rests_first", [g.mode, sent], ["", []])
	await _close()
