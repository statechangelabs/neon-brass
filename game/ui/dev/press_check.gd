extends SceneTree
## Press on a walking worker, let the real match advance, then release without moving the pointer.
## godot --headless --audio-driver Dummy --path game --fixed-fps 12 -s res://ui/dev/press_check.gd
## Also run at 60, 30 and 8 FPS, or use scripts/godot_offscreen.py for a rendered run.
const Decoys = preload("res://sim/decoys.gd")

var g: GameScreen
var sim: Sim
var orders := []
var failures := []
var checks := 0
var hits := 0
var misses := 0
var wrong := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)


func _button(at: Vector2, down: bool, button := MOUSE_BUTTON_LEFT, shift := false) -> void:
	var e := InputEventMouseButton.new()
	e.position = at
	e.global_position = at
	e.button_index = button
	e.pressed = down
	e.shift_pressed = shift
	root.push_input(e, true)


func _point(id: int) -> Vector2:
	var v: EntityVisual = g.world.visuals[id]
	var at := g.world.cam.camera.unproject_position(v.aim_world())
	_check(g.world.entity_at_screen(at) == id, "fixture can pick %d" % id)
	return at


func _sync() -> void:
	sim.step()
	g.driver.alpha = 1.0
	g.driver._refresh_obs()
	g._refresh_view()
	await process_frame
	await process_frame


func _walking() -> void:
	# Parallel lanes. In the second lane a different worker will cross the pressed point.
	var lead := sim.debug_spawn(0, "worker", 26.5, 30.5)
	var pair := sim.debug_spawn(0, "worker", 26.5, 33.5)
	var follower := sim.debug_spawn(0, "worker", 25.5, 33.5)
	for id in [lead, pair, follower]:
		var r := sim.submit(0, {"tool": "move", "units": [id], "x": 45.5, "y": 30.5 if id == lead else 33.5})
		_check(r.ok, "send worker down lane")
	await _sync()
	g.driver.set_process(true)
	var cleared := false
	var replaced := false
	for frames in [1, 2, 3, 4, 0]:
		for id in [lead, pair]:
			g._set_selection([], false)
			var pos := _point(id)
			var tick := sim.tick
			_button(pos, true)
			_check(g._mouse_down and g.selection.is_empty(), "press leaves the box choice open")
			if frames > 0:
				for i in frames:
					await process_frame
			else:
				# A long click walks clear of the pick radius even on a fast display.
				for i in 600:
					if sim.tick - tick >= 10:
						break
					await process_frame
				_check(sim.tick - tick >= 10, "worker had time to walk")
			var under := g.world.entity_at_screen(pos)
			cleared = cleared or under < 0
			replaced = replaced or under == follower
			_button(pos, false)
			if g.selection == [id]:
				hits += 1
			elif g.selection.is_empty():
				misses += 1
			else:
				wrong += 1
			_check(g.selection == [id], "worker %d after %d ticks, release over %d" % [id, sim.tick - tick, under])
	g.driver.set_process(false)
	_check(cleared, "worker walked clear of the press")
	_check(replaced, "another worker walked under the pointer")
	_check(orders.is_empty(), "selection sent no orders")


func _gestures() -> void:
	g.world.cam.focus(Vector2(31.5, 24.5))
	var a := sim.debug_spawn(0, "worker", 29.5, 23.5)
	var b := sim.debug_spawn(0, "worker", 32.5, 25.5)
	await _sync()
	var start := _point(a)
	var finish := _point(b) + Vector2(24, 24)
	_button(start, true)
	var motion := InputEventMouseMotion.new()
	motion.position = finish
	motion.global_position = finish
	motion.relative = finish - start
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	root.push_input(motion, true)
	_check(g.hud.overlay.dragging, "drag draws a box")
	_button(finish, false)
	_check(not g.hud.overlay.dragging and b in g.selection, "box takes another worker")
	for i in 2:
		_button(start, true)
		_button(start, false)
	var on_screen := g.world.entities_in_rect(root.get_visible_rect()).filter(func(id):
		var v: EntityVisual = g.world.visuals[id]
		return v.owner_id == 0 and v.type == "worker")
	_check(on_screen.size() >= 2 and g.selection == on_screen, "double click takes only on-screen workers")
	_button(_point(b), true, MOUSE_BUTTON_LEFT, true)
	_button(_point(b), false, MOUSE_BUTTON_LEFT, true)
	_check(a in g.selection and b not in g.selection, "Shift removes one worker")

	_button(start, true)
	sim._damage(sim.debug_ent(a), 100000, -1, -1)
	var other := sim.debug_spawn(0, "infantry", 29.5, 23.5)
	await _sync()
	_check(g.world.entity_at_screen(start) == other, "another unit has taken the dead worker's place")
	_button(start, false)
	_check(g.selection.is_empty() and orders.is_empty(), "a dead target cannot select its replacement or give an order")
	var empty := g.world.cam.tile_to_screen(Vector2(34.5, 24.5))
	_check(g.world.entity_at_screen(empty) < 0, "press on empty ground")
	_button(empty, true)
	sim.debug_spawn(0, "worker", 34.5, 24.5)
	await _sync()
	_check(g.world.entity_at_screen(empty) >= 0, "a unit now occupies the ground")
	_button(empty, false)
	_check(g.selection.is_empty(), "no accidental selection on release")


func _order(at: Vector2, tool: String, fields: Dictionary) -> void:
	orders.clear()
	_button(at, true, MOUSE_BUTTON_RIGHT)
	_check(orders.size() == 1 and orders[0].tool == tool and fields.keys().all(
		func(k): return orders[0].get(k) == fields[k]), "right press " + tool + str(fields))
	_button(at + Vector2(80, 0), false, MOUSE_BUTTON_RIGHT)
	_check(orders.size() == 1, "no second order on release")


func _contacts(soldier: int) -> void:
	g.world.cam.focus(Vector2(46.5, 46.5))
	var tank := sim.debug_spawn(1, "tank", 43.5, 46.5)
	var shell := sim.debug_spawn(1, Decoys.TANK, 48, 46)
	var shop := sim.debug_spawn(1, "factory", 45, 41)
	var sight := [46500, 46500, 10000, 1000]
	sim.players[0].reveals.append(sight)
	await _sync()
	var spot := _point(tank)
	var fake := _point(shell)
	var building := _point(shop)
	for id in [tank, shell]:
		var pos := _point(id)
		_button(pos, true)
		_button(pos, false)
		_check(g.selection == [id] and g.world.visuals[id].type == "tank", "sweep shows a tank")
		g._set_selection([soldier], false)
		_order(pos, "attack", {"target": id})

	_button(spot, true)
	sim.players[0].reveals.clear()
	await _sync()
	_check(g.world.reports.any(func(r): return r.id == tank) and g.world.entity_at_screen(spot) < 0, "report is not a target")
	_button(spot, false)
	_check(g.selection.is_empty(), "lost contact clears the press")
	_check(g.world.visuals[shop].last_known and g.world.entity_at_screen(building) < 0, "remembered shop is not a target")
	g._set_selection([soldier], false)
	_order(spot, "move", {})
	_order(building, "move", {})
	_button(fake, true)
	sim.players[0].reveals.append(sight)
	await _sync()
	_button(fake, false)
	_check(g.selection.is_empty(), "a press on a report cannot acquire the reappearing unit")
	_button(spot, true)
	sim.players[0].reveals.clear()
	await _sync()
	sim.players[0].reveals.append(sight)
	await _sync()
	_button(spot, false)
	_check(g.selection.is_empty(), "losing sight cancels the press even if the tank returns")
	_button(fake, true)
	sim.debug_spawn(0, "worker", 48.5, 44.5)
	await _sync()
	_button(fake, false)
	_check(g.selection == [shell] and g.world.visuals[shell].type == Decoys.TANK, "only inspection exposes the shell")
	g._set_selection([soldier], false)
	orders.clear()
	_button(spot, true, MOUSE_BUTTON_RIGHT)
	sim._damage(sim.debug_ent(tank), 100000, -1, -1)
	await _sync()
	_button(fake, false, MOUSE_BUTTON_RIGHT)
	_check(orders.size() == 1 and orders[0].get("target") == tank, "no retarget after death")


func _run() -> void:
	AudioManager.install(root)
	var rows := []
	rows.resize(64)
	rows.fill(".".repeat(64))
	var map := {"name": "press", "width": 64, "height": 64, "tiles": rows,
		"resources": [{"x": 32, "y": 20}], "starts": [{"x": 7, "y": 7}, {"x": 57, "y": 57}]}
	g = GameScreen.new()
	root.add_child(g)
	g.start({"ruleset": "v2", "seed": 7, "map": map, "pressure": true, "false_reports": true, "rules": {"fog_interval": 1},
		"players": [{"faction": "suits", "controller": {"type": "human"}}, {"faction": "hackers", "controller": {"type": "scripted"}}]})
	sim = g.sim
	g.driver.set_process(false)
	g.driver.human_result.connect(func(c, r):
		orders.append(c)
		_check(r.ok, "accepted " + str(c)))
	call_group("objective_card", "close")
	g.world.cam.edge_scroll = false
	g.world.cam.keys_enabled = false
	g.world.cam.dist = 24.0
	g.world.cam._target_dist = 24.0
	g.world.cam.focus(Vector2(31.5, 31.5))
	await _walking()
	await _gestures()
	var soldier := sim.debug_spawn(0, "infantry", 30.5, 21.5)
	var machine := sim.debug_spawn(0, "tank", 35.5, 21.5)
	sim.debug_ent(machine).press = 500
	var worker := sim.debug_spawn(0, "worker", 33.5, 22.5)
	await _sync()
	g._set_selection([worker], false)
	var node := g.world.visuals.keys().filter(func(id): return g.world.visuals[id].kind == "resource")
	_check(node.size() == 1, "brass field visible")
	if node.size() == 1:
		_order(_point(node[0]), "gather", {"node": node[0]})
	_order(_point(machine), "use_ability", {"target": machine, "ability": "vent"})
	await _contacts(soldier)
	g.driver.end_match()
	g.queue_free()
	await process_frame
	print(JSON.stringify({"hits": hits, "misses": misses, "wrong": wrong, "checks": checks, "failures": failures}))
	quit(0 if failures.is_empty() else 1)
