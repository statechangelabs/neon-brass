extends SceneTree
## Offscreen exercise of an enemy's view immediately before and after a scout approaches.
## scripts/godot_offscreen.py --path game -s res://ui/dev/decoy_shots.gd -- --look=foundry --out=/abs/folder
const D = preload("res://sim/decoys.gd")
var g: GameScreen
var folder := ""
var checks := 0
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		print("FAIL ", what)


func _frames(n: int) -> void:
	for i in n:
		await process_frame
		RenderingServer.force_draw(false)


func _shot(name: String) -> void:
	await _frames(4)
	var file := folder.path_join(("foundry-" if Foundry.on() else "first-") + name + ".png")
	check(root.get_texture().get_image().save_png(file) == OK, "save " + name)


func _pick(id: int) -> String:
	var v: EntityVisual = g.world.visuals[id]
	var pos := g.world.cam.camera.unproject_position(v.aim_world())
	for down in [true, false]:
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.position = pos
		click.pressed = down
		root.push_input(click, true)
	check(g.selection == [id], "click on %s %d" % [v.type, id])
	await _frames(2)
	var labels := PackedStringArray()
	for l: Label in g.hud._sel_box.find_children("*", "Label", true, false):
		if not l.is_queued_for_deletion():
			labels.append(l.text)
	return " ".join(labels)


## Two minutes of idle animation at the simulation cadence. The camera can see
## both models. Neither has an aim target or damage to produce smoke.
func _idle(v: EntityVisual) -> void:
	var want := -atan2(36.0 - float(v.data.y), 36.0 - float(v.data.x))
	check(is_equal_approx(-v._facing, want), "heading from placement on district_two")
	var turret := v._turret.rotation.y if v._turret else 0.0
	var steady := true
	for i in 2400:
		v.interpolate(1.0, 0.05, null)
		if v._fire[0] != -1 or v._recoil > 0 or (v._turret and not is_equal_approx(turret, v._turret.rotation.y)):
			steady = false
	check(steady and v.data.target == -1 and v.data.state == "idle", "idle turret, no damage smoke or recoil")
	check(absf(angle_difference(v._model_root.rotation.y, want)) < 0.001, "parked hull holds its angle")


func _run() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			folder = arg.trim_prefix("--out=")
	if folder == "":
		quit(2)
		return
	DirAccess.make_dir_recursive_absolute(folder)
	load("res://ui/audio_manager.gd").install(root)
	g = GameScreen.new()
	root.add_child(g)
	g.start({"ruleset":"v2","seed":7,"map":"district_two","time_mode":"realtime","false_reports":true,"pressure":true,
		"players":[{"faction":"hackers","controller":{"type":"human"}},{"faction":"suits","controller":{"type":"scripted"}}]})
	g.driver.set_process(false)
	call_group("objective_card", "close")
	var s: Sim = g.sim
	var cam := g.world.cam
	cam.edge_scroll = false
	cam.keys_enabled = false
	cam.dist = 18.0
	cam._target_dist = 18.0
	cam.focus(Vector2(33.5,30.5))
	var factory := s.debug_spawn(1,"factory",29,26)
	var shell := s.debug_spawn(1,D.FACTORY,35,26)
	var real := s.debug_spawn(1,"tank",30.5,32.5)
	var fake := s.debug_spawn(1,D.TANK,36,32)
	s.players[0].reveals.append([35500,30500,16000,1000])
	s.step()
	g.driver._refresh_obs()
	g._refresh_view()
	await _frames(24)
	check(g.hud.thinking.cards.is_empty(), "opponent build orders are private")
	_idle(g.world.visuals[real])
	_idle(g.world.visuals[fake])
	var direction: float = g.world.visuals[fake]._facing
	for pair in [[real,fake],[factory,shell]]:
		var a: EntityVisual = g.world.visuals[pair[0]]
		var b: EntityVisual = g.world.visuals[pair[1]]
		check(a.type == b.type and a.kind == b.kind and a.footprint == b.footprint, "minimap inputs agree")
		check(a.data.hp == b.data.hp and a.data.max_hp == b.data.max_hp and a.data.progress == b.data.progress, "health and progress")
		var aa := await _pick(pair[0])
		var bb := await _pick(pair[1])
		check(aa == bb and not bb.contains("metal") and not bb.contains("decoy"), "same selection text: %s / %s" % [aa,bb])
		var events := g._seat_events([{"type":"death","owner":1,"unit_type":s.ents[b.id].type,"kind":"building","to":b.id}])
		check(AudioManager.event_sfx(events[0],g.factions) == AudioManager.event_sfx({"type":"death","owner":1,"unit_type":a.type},g.factions), "same sound")
		if "pressure" in s:
			check(b.data.has("pressure") and not b.data.valve and b.data.pressure == 0, "cold gauge")
	check(g._seat_events([{"type":"build_start","owner":1,"unit_type":D.TANK}]).is_empty(), "no sound for assembling the tank")
	await _pick(fake)
	await _shot("before")
	var scout := s.debug_spawn(0,"worker",36.5,30.0)
	s.step()
	g.driver._refresh_obs()
	g._refresh_view()
	await _frames(4)
	check(g.world.visuals[fake].type == D.TANK and g.world.visuals[shell].type == D.FACTORY, "rebuild both models after inspection")
	check(absf(angle_difference(g.world.visuals[fake]._model_root.rotation.y, PI - direction)) < 0.001, "exposed barrel keeps its heading")
	await _pick(fake)
	await _shot("after")
	g._set_selection([scout], false)
	g._update_command_card_v2()
	await _shot("worker")
	for bt in D.TYPES:
		var slot := -1
		for i in g.hud.commands.size():
			var cmd: Dictionary = g.hud.commands[i]
			if cmd.id == "build" and cmd.arg == bt and cmd.enabled:
				slot = i
		check(slot >= 0, "build button " + bt)
		if slot < 0:
			continue
		var button: Button = g.hud._cmd_grid.get_child(slot)
		check(button.is_visible_in_tree() and not button.disabled, "live worker card control " + bt)
		button.pressed.emit()
		check(g.mode == "build" and g.build_type == bt, "enter placement " + bt)
		var at := Vector2i(41,31) if bt == D.TANK else Vector2i(40,26)
		var centre := Vector2(at) + Vector2.ONE * GameData.footprint(bt) * 0.5
		g._mode_click(cam.tile_to_screen(centre), false)
		s.step()
		var site := s._building_at(at.x, at.y)
		check(site != null and site.type == bt and site.owner == 0, "placement submits a build " + bt)
	g.driver.end_match()
	g.queue_free()
	await process_frame
	print("DECOY UI CHECKS ", checks, " failed ", failures)
	quit(int(failures != 0))
