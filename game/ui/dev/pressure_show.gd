extends "res://ui/dev/new_sides_check.gd"
## DEV: overpressure (docs/pressure.md) in pictures: a factory with its valve open, two gun towers and tanks beside it, from
## half full to the burst. Off screen, a picture every so many seconds, or a film with Movie Maker:
##   scripts/godot_offscreen.py --path game -s res://ui/dev/pressure_show.gd -- --look=foundry --out=/abs/folder
##   scripts/godot_offscreen.py --path game --write-movie /abs/film.avi --fixed-fps 30 -s res://ui/dev/pressure_show.gd -- --look=foundry

func _run() -> void:
	load("res://ui/audio_manager.gd").install(root)
	root.size = Vector2i(1600, 900)
	var out := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--out="):
			out = a.substr(6)
	g = load("res://ui/game_screen.gd").new()
	root.add_child(g)
	g.start({"seed": 4, "ruleset": "v2", "pressure": true, "map": "canal_cross", "max_ticks": 72000, "time_mode": "realtime", "speed": 1.0, "headless": false,
		"players": [{"faction": "suits", "controller": {"type": "human"}}, {"faction": "hackers", "controller": {"type": "scripted", "level": "easy", "tune": {"attack_after": 70000}}}]})
	g.world.cam.edge_scroll = false
	g.driver.paused = true
	await _frames(4)
	g.sim.debug_set_brass(0, 5000)
	var shop: int = g.sim.debug_spawn(0, "factory", 27, 30)
	var tower: int = g.sim.debug_spawn(0, "turret", 32, 30)
	var tanks: Array = [g.sim.debug_spawn(0, "tank", 25.5, 35.5), g.sim.debug_spawn(0, "tank", 34.5, 35.0)]
	var men: Array = []
	for i in 6:
		men.append(g.sim.debug_spawn(0, "infantry", 28.0 + i * 0.8, 34.4))
	for i in 3:
		g.sim.debug_spawn(0, "depot", 4 + 4 * i, 50)      # room for more tanks
	await _ticks(2)
	for i in 4:
		g.driver.submit_human(0, {"tool": "train", "building": shop, "unit": "tank"})
	for id in [shop, tower] + tanks:
		g.driver.submit_human(0, {"tool": "use_ability", "unit": id, "ability": "open_valve"})
	await _ticks(2)
	g.sim.debug_ent(shop).press = 520
	g.sim.debug_ent(tower).press = 720
	g.sim.debug_ent(tower).valve = false
	g.sim.debug_ent(tanks[0]).press = 330
	g.sim.debug_ent(tanks[1]).press = 610
	await _look(30, 32.5)
	g.world.cam.dist = 19.0
	g._set_selection([shop])
	call_group("objective_card", "queue_free")
	await _ticks(1)
	var from: int = g.sim.tick
	g.driver.paused = false
	var next := 0
	var at := [20, 100, 160, 186, 195, 215, 260]      # ticks after the start
	while int(g.sim.tick) - from < 290:
		var now: int = int(g.sim.tick) - from
		var full: int = 176
		if now >= full and g.sim.debug_ent(shop).press > 0 and g.sim.debug_ent(shop).press < 1000 and g.sim.debug_ent(shop).still_until == 0:
			g.sim.debug_ent(shop).press = 1000      # always at the same moment, for the picture
		if out != "" and next < at.size() and now >= at[next]:
			root.get_texture().get_image().save_png("%s/pressure_%d.png" % [out, next])
			next += 1
		await _frames(1)
	quit(0)
