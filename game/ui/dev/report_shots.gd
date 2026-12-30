extends SceneTree
## One seat's actual view. Run via scripts/godot_offscreen.py --path game -s res://ui/dev/report_shots.gd -- --look=first --out=/abs/folder
## Repeat with --look=foundry. The units are staged, then the sim decides what is visible and starts the fight.
func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var out := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--out="):
			out = arg.trim_prefix("--out=")
	if out.is_empty():
		quit(2)
		return
	DirAccess.make_dir_recursive_absolute(out)
	load("res://ui/audio_manager.gd").install(root)
	var g := GameScreen.new()
	root.add_child(g)
	g.start({"ruleset":"v2", "map":"district_two", "seed":7, "false_reports":true, "time_mode":"realtime",
		"players":[{"faction":"hackers","controller":{"type":"human"}},{"faction":"suits","controller":{"type":"scripted"}}]})
	g.driver.set_process(false)
	call_group("objective_card", "close")
	if g.hud.thinking.visible:
		g.hud.toggle_thinking()
	var s: Sim = g.sim
	var cam := g.world.cam
	cam.edge_scroll = false
	cam.keys_enabled = false
	cam.dist = 26.0
	cam._target_dist = cam.dist
	cam.focus(Vector2(25,31))
	var scout := s.debug_spawn(0,"worker",30.5,29.5)
	var tank := s.debug_spawn(1,"tank",30.5,32.5)
	s.debug_spawn(1,"barracks",32,25)
	s.step()
	s.ents[scout].x = 10500
	s.ents[scout].y = 10500
	# Withdraw sight first. Moving the tank while its old tile is still lit would clear that report.
	for k in int(s.rules.fog_interval):
		s.step()
	if not s.view(0).reports.any(func(r): return r.id == tank):
		printerr("expected the scout to lose the tank on the next fog update")
		quit(1)
		return
	s.ents[tank].x = 42500
	s.ents[tank].y = 42500
	for k in 500:
		s.step()
	for p in 2:
		for i in 10:
			s.debug_spawn(p, "tank" if i == 0 else "infantry", 16.5 + p * 5 + i % 2, 29.0 + i / 2 * 1.2)
	for frame in 48:
		var t := s.tick
		s.step()
		g._refresh_view()
		g.world.play_events(s.events_since(t), 1.0)
		await process_frame
		RenderingServer.force_draw(false)
	if not g.world.reports.any(func(r): return r.id == tank) or g.world.visuals.has(tank):
		printerr("expected a hidden tank report, got ", g.world.reports, " tank visible ", g.world.visuals.has(tank))
		quit(1)
		return
	var file := out.path_join("foundry.png" if Foundry.on() else "first.png")
	print("overlay size ", g.hud.overlay.size, " viewport ", g.hud.overlay.get_viewport_rect(), " anchor ", cam.tile_to_screen(Vector2(30.5, 32.5)))
	print("reports ", g.world.reports, " frame ", file)
	var err := root.get_texture().get_image().save_png(file)
	g.driver.end_match()
	g.queue_free()
	await process_frame
	quit(int(err != OK))
