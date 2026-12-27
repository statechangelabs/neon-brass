extends SceneTree
## Takes the pictures of the game's own screen that the website's cards show (docs/web.md, "The flight").
##
##   scripts/godot_offscreen.py --path game -s ../scripts/web_shots.gd -- --out=<dir> --plan=<cards.json> [--replay=<file>] [--only=<shot>]
##
## The plan is a list of shots. Each names a replay, a tick, a place to look at, and who looks:
##   {"name": "build", "replay": "<file>", "tick": 4080, "at": [58, 60], "dist": 20, "seat": 1, "pick": "worker"}
## (without "replay" the one from the command line). "match" names a replay kept beside the plan. "light" is one of game/data/light.json or a mix: ["dusk", "night", 0.5].
## "seat" 0 or 1 shows the screen the person in that seat has: their fog, their command card, their picks.
## The orders come from the replay, so the match on the screen is the one that was played. Without "seat" it
## is the replay screen a spectator sees. "pick" selects units: a type, or "army" for all who fight and are near.
##
##   --live=<live.json>   instead: play a match with a coached model in real time, type it orders, and
##                        photograph the screen after each of its decisions. Needs the model's server.
## Add --look=foundry for the new look.

class SeatDriver extends MatchDriver:
	## The replay of a match, sat down to in one of its seats.
	var seat := 0

	func is_human(p: int) -> bool:
		return p == seat

	func submit_human(_player: int, _cmd: Dictionary) -> Dictionary:
		return {"ok": true}   # the recorded orders move this match

var out := ""
var g: GameScreen
var poses := {}


func _initialize() -> void:
	_run.call_deferred()


## A light of game/data/light.json, or a mix of two: ["night", "dawn", 0.35].
func _light(spec: Variant) -> void:
	var all: Dictionary = Hours.data().lights
	var l: Dictionary = (all[spec] as Dictionary).duplicate() if spec is String else Hours._mix(all[spec[0]], all[spec[1]], float(spec[2]))
	l["wet"] = 1.0
	g.world.set_light(l)


func _run() -> void:
	var o := {}
	for a in OS.get_cmdline_user_args():
		var kv := a.trim_prefix("--").split("=", true, 1)
		o[kv[0]] = kv[1] if kv.size() > 1 else "true"
	out = str(o.get("out", ""))
	if out == "":
		printerr("web_shots: --out=<dir> is needed")
		quit(2)
		return
	DirAccess.make_dir_recursive_absolute(out)
	AudioManager.install(root)
	Settings.apply()
	Settings.apply_render_scale()
	if o.has("live"):
		await _live(JSON.parse_string(FileAccess.get_file_as_string(str(o.live))))
	else:
		var plan: Variant = JSON.parse_string(FileAccess.get_file_as_string(str(o.plan)))
		var only := str(o.get("only", ""))
		for shot in (plan.shots if plan is Dictionary else plan):
			if only != "" and shot.name != only:
				continue
			if shot.has("live"):
				continue   # taken in the match with a model (--live)
			if shot.has("match"):   # another match than the plan's, kept beside it
				shot["replay"] = str(o.plan).get_base_dir().path_join(str(shot.match))
			if not shot.has("replay"):
				shot["replay"] = str(o.get("replay", ""))
			await _shot(shot)
	quit()


func _shot(s: Dictionary) -> void:
	g = GameScreen.new()
	root.add_child(g)
	if s.has("seat"):
		var d := SeatDriver.new()
		d.seat = int(s.seat)
		g.driver = d
		g.add_child(d)
		if not d.start_replay(str(s.replay)):
			quit(1)
			return
		d.replay_mode = false   # the screen is laid out as for the person who played
		g._begin()
		d.replay_mode = true
	else:
		g.start_replay(str(s.replay))
	for c in g.hud.root.get_children():
		if c is ObjectiveCard:
			c.queue_free()
	if s.has("coach"):
		_coached(s.coach)
	g.set_auto_cam(false, false)
	g.show_cam_label = false
	if s.has("light"):
		_light(s.light)
	g.driver.set_speed(float(s.get("speed", 1.0)))
	g.driver.seek(int(s.tick) - int(s.get("lead", 30 * g.driver.speed)))
	g._refresh_view()
	g.world.cam.edge_scroll = false   # no mouse here, which reads as one in the corner
	g.world.cam.keys_enabled = false
	g.world.cam.dist = float(s.get("dist", 21.0))
	g.world.cam._target_dist = g.world.cam.dist
	g.look_at_tile(Vector2(s.at[0], s.at[1]), false)
	_pick(s)
	while int(g.sim.tick) < int(s.tick):
		if s.has("coach") and not s.coach.has("said") and s.coach.has("order") and int(g.sim.tick) >= int(s.coach.order.tick):
			s.coach["said"] = true
			g.hud.thinking.order_result(int(s.coach.seat), str(s.coach.order.text), {"ok": true, "tick": int(s.coach.order.tick)})
		await process_frame
	g.driver.paused = false
	await _save(str(s.name))
	g.queue_free()
	g = null
	for i in 4:
		await process_frame


## A replay keeps a coach's orders to itself: its cards have no order box. "coach": {"seat", "order": {"text", "tick"}} gives
## the seat the card its coach had, with the strategy of the recorded match and the order that was given in it.
func _coached(c: Dictionary) -> void:
	var panel: ThinkingPanel = g.hud.thinking
	var seat := int(c.seat)
	var who: Dictionary = g.config.get("players", [])[seat]
	var cc: Dictionary = who.get("controller", {})
	var old: Control = panel.cards[seat]
	panel.add_player(seat, "P%d %s" % [seat + 1, str(who.faction).capitalize()], "%s · %s · coached" % [cc.get("type", ""), cc.get("model", "")],
		{"mode": "coached", "ruleset": GameData.ruleset, "strategy": AiOrders.strategy_text(cc.get("strategy", ""), str(who.faction), GameData.ruleset)})
	panel.move_child(panel.cards[seat], old.get_index())
	old.queue_free()
	g.hud.set_engine_note("")          # the line that names the file of a replay: its coach had none


func _pick(s: Dictionary) -> void:
	var want := str(s.get("pick", ""))
	if want == "" or not s.has("seat"):
		return
	var at := Vector2(s.at[0], s.at[1])
	var found: Array = []
	for id in g.world.visuals:
		var v: EntityVisual = g.world.visuals[id]
		if v.owner_id != int(s.seat) or v.last_known:
			continue
		var near := Vector2(v.position.x, v.position.z).distance_to(at)
		if near < float(s.get("reach", 14.0)) and (v.type == want or (want == "army" and v.kind == "unit" and v.type != "worker")):
			found.append([near, int(id)])
	found.sort()
	if want != "army":
		found = found.slice(0, int(s.get("count", 1)))
	g._set_selection(found.map(func(f): return f[1]), false)


func _save(name: String) -> void:
	await RenderingServer.frame_post_draw
	var c := g.world.cam
	root.get_texture().get_image().save_png("%s/%s.png" % [out, name])
	poses[name] = {"at": [snappedf(c.position.x, 0.001), snappedf(c.position.z, 0.001)], "dist": snappedf(c.dist, 0.001)}
	var f := FileAccess.open(out + "/shots.json", FileAccess.WRITE)   # after each: a long match may be cut short
	f.store_string(JSON.stringify(poses))
	f.close()
	print(JSON.stringify({"shot": name, "tick": int(g.sim.tick), "pose": poses[name]}))


## A real match with a coached model, in real time: {"config": {...}, "seat": 0, "orders": [{"tick", "text"}], "until": <tick>}
func _live(plan: Dictionary) -> void:
	var cfg := MatchSetup.default_quick_config("hackers", "suits")
	cfg.merge(plan.config, true)
	cfg["replay_path"] = out + "/live.replay.json"
	cfg["trace_path"] = out + "/live.jsonl"
	g = GameScreen.new()
	root.add_child(g)
	g.start(cfg)
	if plan.has("light"):
		_light(plan.light)
	g.world.cam.edge_scroll = false
	g.world.cam.keys_enabled = false
	var seat := int(plan.get("seat", 0))
	var count := [0]
	var due := [false]
	var said := [0]
	var heard := func(p: int, r: Dictionary) -> void:
		if p == seat:
			due[0] = true
			said[0] += int(str(r.get("thinking", "")).strip_edges() != "")
	g.driver.decision.connect(heard)
	# A scripted bot plays the opening at high speed, then hands its side to the model: a position with two armies. "seats" for more than one model.
	if plan.has("opening"):
		var models := {}
		for p: int in (plan.opening.get("seats", [seat]) as Array).map(func(v): return int(v)):
			var agent: Dictionary = g.driver.runner.agents[p]
			models[p] = agent.controller
			agent.controller = load("res://runner/factory.gd").make_controller({"type": "scripted", "level": str(plan.opening.level)}, p, cfg).controller
		g.driver.set_speed(8.0)
		while not g.driver.finished and int(g.sim.tick) < int(plan.opening.until):
			await process_frame
		for p: int in models:
			g.driver.runner.agents[p].controller = models[p]
		g.driver.set_speed(1.0)
		due[0] = false
		said[0] = 0
	g.set_auto_cam(false, false)
	var orders: Array = plan.get("orders", [])
	while not g.driver.finished and int(g.sim.tick) < int(plan.get("until", 9000)):
		await process_frame
		if not orders.is_empty() and int(g.sim.tick) >= int(orders[0].tick):
			var order: Dictionary = orders.pop_front()
			if order.has("light"):
				_light(order.light)
			var text := str(order.text)
			_watch(seat)
			var box: LineEdit = g.hud.thinking.order_edit(seat)
			box.grab_focus()
			for i in text.length():   # typed, so the picture before sending is of a real order too
				var k := InputEventKey.new()
				k.pressed = true
				k.unicode = text.unicode_at(i)
				root.push_input(k)
				await process_frame
			await _save("order_%05d_typed" % int(g.sim.tick))
			var enter := InputEventKey.new()
			enter.pressed = true
			enter.keycode = KEY_ENTER
			root.push_input(enter)
		if due[0]:
			due[0] = false
			count[0] += 1
			if count[0] >= 6 and said[0] == 0:
				printerr("web_shots: the model plays without a word in its panel; try \"native_tools\": false for its seat")
				break
			_watch(seat)
			for i in 12:
				await process_frame
			await _save("turn_%05d" % int(g.sim.tick))
	g.queue_free()   # leaving saves the match
	for i in 6:
		await process_frame


## Look at the seat's army where most of it stands, or at its headquarters.
func _watch(seat: int) -> void:
	var army: Array = []
	var home := Vector2.ZERO
	for v: EntityVisual in g.world.visuals.values():
		if v.owner_id != seat or v.last_known:
			continue
		var at := Vector2(v.position.x, v.position.z)
		if v.type == "hq":
			home = at
		elif v.kind == "unit" and v.type != "worker":
			army.append(at)
	var best := home
	var most := 0
	for a: Vector2 in army:
		var near := army.filter(func(b: Vector2) -> bool: return a.distance_to(b) < 7.0)
		if near.size() > most:
			most = near.size()
			best = near.reduce(func(sum: Vector2, b: Vector2) -> Vector2: return sum + b, Vector2.ZERO) / near.size()
	g.world.cam.dist = 21.0
	g.world.cam._target_dist = 21.0
	g.look_at_tile(best, false)
