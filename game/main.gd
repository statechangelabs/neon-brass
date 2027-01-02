extends Node
## Entry point (spec §7). Headless/CLI matches and replay verification belong to the
## HARNESS lane's Runner; everything rendered (menu, play, spectate, rendered replay)
## is handled here.
##
## UI flags (after `--`):
##   (none)                    main menu
##   --play                    quick battle: human (P1 hackers) vs scripted suits
##   --spectate                AI vs AI (scripted vs scripted unless --p0/--p1 given)
##   --match=<cfg.json>        rendered match when the config has "headless": false
##   --replay=<replay.json> [--replay-from=<tick>]   rendered replay playback (thinking from the sidecar)
##   --seed= --p0= --p1= --f0= --f1= --speed=   overrides (same syntax as runner/cli.gd)
##   --close-after=<sec>       with --match: quit this long after the match is decided (unattended Circuit matches,
##                             docs/circuit.md); without it the window stays on the result
##   --scenario=<name|path>    a microscenario (docs/scenarios.md): watch it (seat 0 = scenario:naive unless
##                             --p0 is given), or play seat 0 yourself with --play. Seat 1 is the scenario's
##                             opponent unless --p1 is given. Names: game/data/scenarios/*.json
##   --shift[=monday|tuesday|wednesday|thursday|friday]  a guided night (docs/night-shifts.md)
##   --vr-observer             OpenXR / SteamVR tabletop observer over a match (docs/vr-observer.md):
##                             add --play/--spectate/--replay/--match as usual; alone it spectates.
##                             With no OpenXR runtime it says so and keeps the desktop window.
##   --as-headset              with --vr-observer: use the made-up headset and hands (offline, no runtime)
##   --vr-open=console|boards|both   with --vr-observer: start with the minimap console / eye boards summoned
##   --online=create|quick|join:<CODE>   play online (docs/online.md) from the command line: seat --p0 (default human)
##                             as faction --f0; --online-server=<url> overrides data/online.json and $NB_ONLINE_SERVER
##   --seats=3|4 --teams=2v2   --play / --spectate with more than two players (docs/seats.md); --p2 --p3 say who sits there
##   --ruleset=v1|v2           --play / --spectate / --online=create under this ruleset (docs/spec-v2.md); v2 (Depth)
##                             is the default, v1 is Rush. With v2 the map
##                             defaults to rules.default_map (district_two); --map=<name|path|pool>
##                             picks another. v1 (no flag) is unchanged.
##   --mechs                   with --ruleset=v2: the mechs prototype (docs/mechs.md); a scripted seat
##                             trains mechs given e.g. --p0='{"type":"scripted","mech_loadout":["lance","plating"]}'
##   --friction=low|medium|high   with --ruleset=v2: seeded late orders, production variance and failures,
##                             building wear (docs/friction.md); off (the default) is unchanged.
##   --ui-selftest[=<png>]    DEV: drive the UI with synthetic input, print pass/fail JSON
##   --playtest=<dir> [--playtest-speed=4]   DEV: play a full match through the UI, screenshots + JSON
##   --perf[=<secs>] [--perf-label=x] [--perf-exp=a,b]  DEV: frame-time profile, one JSON line
##                                    (toggles and scenarios: ui/dev/perf_run.gd)
##   --hotseat-check[=dir]            DEV: --play --p1=human, F4 handover through real input (#20)
##   --v2-ui-check[=dir]              DEV: --play --ruleset=v2 [--f0=suits]: v2 HUD through real input
##   --panel-fit[=png]                DEV: thinking cards stay on screen with worst-case text (#28)
##   --orders-check[=dir]             DEV: --spectate [--ruleset=v2]: P1 is a coached LLM (mock server); player
##                                    orders through the real UI (#51, docs/orders.md)
##   --voice-check[=dir] [--voice-wav=<wav>]  DEV: like --orders-check, with orders spoken (#61, docs/voice.md): a
##                                    scripted speech-to-text engine, or the downloaded Whisper model fed by the WAV
##   --online-check[=dir] [--online-server=<url>]  DEV: an online match through the real menus and a match server (#74)
##   --perf-census                    DEV: count meshes/casters/lights per entity type
##   --screenshot=<png> [--shot-after=<sec>] [--cam=x,y[,dist]]  save a frame and quit (verification)
##   --look-off=<a,b|all>      A/B the look-dev pass (#49): value, lightmap, ink, mist, grade,
##                             vignette, grain, discs, detail, marks, debris (render/look.gd)
##   --movie                   video capture mode for --replay / --spectate (see docs/video.md):
##        [--movie-cam=follow|overview|x,y[,dist]] [--movie-speed=4] [--movie-duration=<sec>]
##        [--movie-start=auto|<tick>] [--intro=3] [--outro=3] [--title=<text>]
##        [--movie-hud=cinematic|full|none]   combine with Godot --write-movie <out.avi>

const Cli := preload("res://runner/cli.gd")
const Http := preload("res://ai/net/ai_http.gd")

var _screen: Node
var _args: PackedStringArray
var _shot_path := ""
var _shot_after := 3.0
var _shot_t := 0.0
var _cam_override: Variant = null

func _ready() -> void:
	if Runner.run_from_args(OS.get_cmdline_user_args()):
		return
	_args = OS.get_cmdline_user_args()
	AudioManager.install(self)  # lives through screen changes, ready before the first one loads
	var mic_note := MicInput.startup_check()   # voice orders: input was on but the microphone is gone (docs/voice.md)
	if mic_note != "":
		printerr("[voice] ", mic_note)
	_set_cursor()
	get_window().title = "Neon Brass"
	var opts := _opts()
	_fit_window(opts)
	get_window().size_changed.connect(func():
		_apply_phone_scale()
		Settings.apply_render_scale()
	)
	_apply_phone_scale()
	Settings.apply_render_scale()
	if opts.has("screenshot"):
		_shot_path = str(opts.screenshot)
		_shot_after = float(opts.get("shot-after", 3.0))
	if opts.has("cam"):
		var p := str(opts.cam).split(",")
		_cam_override = [float(p[0]), float(p[1]), float(p[2]) if p.size() > 2 else -1.0]
	if opts.has("replay"):
		_start_replay(str(opts.replay))
		if opts.has("replay-from") and _screen is GameScreen and _screen.driver.error == "":
			(_screen as GameScreen).driver.seek(int(opts["replay-from"]))
	elif opts.has("match"):
		_start_match({}, _args)
		if opts.has("close-after"):
			_close_after(float(opts["close-after"]))
	elif opts.has("shift"):
		_start_match(ShiftPanel.config(ShiftPanel.path_for(str(opts.shift).to_lower() if str(opts.shift) not in ["", "true"] else "first_shift")), _args)
	elif opts.has("scenario"):
		_start_match(scenario_config(str(opts.scenario), opts.has("play")), _args)
	elif opts.has("online"):
		_online_from_flags(opts)
	elif opts.has("spectate") or (opts.has("vr-observer") and not opts.has("play")):
		var c0: Dictionary = {"type": "scripted", "level": "normal"}
		var c1: Dictionary = {"type": "scripted", "level": "hard"}
		if opts.has("orders-check") or opts.has("voice-check"):
			# ui/dev/orders_check.gd (voice_check.gd) points this seat at its mock server before the first decision.
			# The strategy only uses options of the ruleset being run: Fast expand and the masts are v2 only, so v1
			# opens with Economy first. orders_check.gd expects that opening (#79).
			var fields: Dictionary = {"opening": "boom", "masts": "contest"} if str(opts.get("ruleset", MatchSetup.DEFAULT_RULESET)) == "v2" else {"opening": "eco"}
			c0 = {"type": "llm", "backend": "openai_compat", "model": "mock", "base_url": "http://127.0.0.1:9/v1",
				"max_think_ms": 8000, "mode": "coached",
				"strategy": {"fields": fields, "notes": "Scout at 3:00."}}
			c1 = {"type": "scripted", "level": "normal"}
		_start_match(_ruleset_cfg(MatchSetup.quick_config(str(opts.get("f0", "hackers")), str(opts.get("f1", "suits")), c0, c1), opts), _args)
	elif opts.has("play"):
		_start_match(_ruleset_cfg(MatchSetup.quick_config(str(opts.get("f0", "hackers")), str(opts.get("f1", "suits"))), opts), _args)
	else:
		_show_menu()
	if opts.has("movie") and _screen is GameScreen:
		var mm := MovieMode.new()
		_screen.add_child(mm)
		mm.setup(_screen, {
			"cam": str(opts.get("movie-cam", "follow")), "speed": float(opts.get("movie-speed", 4.0)),
			"duration": float(opts.get("movie-duration", 0.0)), "start": str(opts.get("movie-start", "auto")),
			"intro": float(opts.get("intro", 3.0)), "outro": float(opts.get("outro", 3.0)),
			"title": str(opts.get("title", "")) if opts.has("title") else "",
			"hud": str(opts.get("movie-hud", "cinematic"))})
	if opts.has("debug") and _screen is GameScreen:
		(_screen as GameScreen).hud.toggle_debug()
	if opts.has("playtest") and _screen is GameScreen:
		var pt: Node = load("res://ui/dev/playtest.gd").new()
		pt.out_dir = str(opts.playtest) if str(opts.playtest) != "true" else ""
		pt.speed = float(opts.get("playtest-speed", 4.0))
		add_child(pt)
	if opts.has("perf"):
		var pr: Node = load("res://ui/dev/perf_run.gd").new()
		pr.secs = float(opts.perf) if str(opts.perf) != "true" else 20.0
		pr.label = str(opts.get("perf-label", ""))
		pr.exp = str(opts.get("perf-exp", ""))
		add_child(pr)
	if opts.has("hotseat-check"):
		var hc: Node = load("res://ui/dev/hotseat_check.gd").new()
		if str(opts["hotseat-check"]) != "true":
			hc.out_dir = str(opts["hotseat-check"])
		add_child(hc)
	if opts.has("v2-ui-check"):
		var vc: Node = load("res://ui/dev/v2_ui_check.gd").new()
		if str(opts["v2-ui-check"]) != "true":
			vc.out_dir = str(opts["v2-ui-check"])
		add_child(vc)
	if opts.has("panel-fit"):
		var pf: Node = load("res://ui/dev/panel_fit.gd").new()
		if str(opts["panel-fit"]) != "true":
			pf.out_png = str(opts["panel-fit"])
		add_child(pf)
	if opts.has("orders-check"):
		var oc: Node = load("res://ui/dev/orders_check.gd").new()
		if str(opts["orders-check"]) != "true":
			oc.out_dir = str(opts["orders-check"])
		add_child(oc)
	if opts.has("voice-check"):
		var vck: Node = load("res://ui/dev/voice_check.gd").new()
		if str(opts["voice-check"]) != "true":
			vck.out_dir = str(opts["voice-check"])
		vck.wav = str(opts.get("voice-wav", ""))
		add_child(vck)
	if opts.has("online-check"):
		var olc: Node = load("res://ui/dev/online_check.gd").new()
		if str(opts["online-check"]) != "true":
			olc.out_dir = str(opts["online-check"])
		olc.server = str(opts.get("online-server", ""))
		add_child(olc)
	if opts.has("perf-census"):
		add_child(load("res://ui/dev/perf_census.gd").new())
	if opts.has("ui-selftest"):
		var t: Node = load("res://ui/dev/ui_selftest.gd").new()
		if str(opts["ui-selftest"]) != "true":
			t.out_png = str(opts["ui-selftest"])
		t.e2e = opts.has("ui-e2e")
		add_child(t)
	if opts.has("vr-observer") and _screen is GameScreen:
		var xr_host: Node = load("res://xr/xr_observer_host.gd").new()
		add_child(xr_host)
		xr_host.begin(_screen, {"fake": opts.has("as-headset"), "veil": str(opts.get("veil", "soft")),
			"look": str(opts.get("look", "")), "turn": float(opts.get("turn", -1.0)),
			"open": str(opts.get("vr-open", ""))})

## HiDPI (#33): project.godot's 1600x900 is in physical pixels, so on a 2x Retina display the
## window would open at a quarter of the screen with half-size text. Interactive runs open at
## 1600x900 x screen scale, shrunk to fit the usable screen. Dev/capture runs keep 1600x900.
const DEV_FLAGS := ["movie", "screenshot", "playtest", "ui-selftest", "panel-fit", "hotseat-check", "perf", "perf-census", "v2-ui-check", "orders-check", "voice-check", "online-check"]

func _fit_window(opts: Dictionary) -> void:
	for f in DEV_FLAGS:
		if opts.has(f):
			return
	for a in OS.get_cmdline_args():
		if a.begins_with("--write-movie") or a == "--resolution" or a.begins_with("--fullscreen") or a.begins_with("--maximized"):
			return
	# In a browser the page owns the canvas size; resizing the window there shrinks the
	# drawing into the canvas's lower-left corner and misaligns clicks (#8).
	if OS.has_feature("web"):
		return
	var w := get_window()
	var sc := DisplayServer.screen_get_scale(w.current_screen)
	if DisplayServer.get_name() == "headless" or sc <= 1.0 or w.mode != Window.MODE_WINDOWED:
		return
	var usable := DisplayServer.screen_get_usable_rect(w.current_screen)
	var want := Vector2(1600, 900) * sc
	var k := minf(1.0, minf(usable.size.x * 0.96 / want.x, usable.size.y * 0.92 / want.y))
	w.size = Vector2i(want * k)
	w.position = usable.position + (usable.size - w.size) / 2

func _opts() -> Dictionary:
	var o := {}
	for a in _args:
		if not a.begins_with("--"):
			continue
		var body := a.substr(2)
		var eq := body.find("=")
		if eq < 0:
			o[body] = true
		else:
			o[body.substr(0, eq)] = body.substr(eq + 1)
	return o

## --scenario=<name>: a rendered microscenario. The runner (MatchRunner.setup -> Scenario.match_config) fills in its
## map, units, ruleset, factions, tick limit and seat 1's opponent; a bad name shows the setup error screen.
static func scenario_config(scenario: String, play: bool) -> Dictionary:
	var c0: Dictionary = {"type": "human"} if play else {"type": "scenario", "policy": "naive"}
	var cfg := MatchSetup.quick_config("hackers", "suits", c0, {})
	cfg["scenario"] = scenario
	cfg.erase("map")
	var nm := scenario.get_file().get_basename()
	cfg["trace_path"] = str(cfg.trace_path).replace("/ui_", "/scenario_%s_" % nm)
	cfg["replay_path"] = str(cfg.replay_path).replace("/ui_", "/scenario_%s_" % nm)
	return cfg

## --ruleset=v2: switch a quick config to v2 with the v2 default map (a --map= flag still
## overrides it in Runner.prepare_match). Without the flag (or with v1) the config is untouched.
## --mechs (with --ruleset=v2): the mechs prototype on (docs/mechs.md).
func _ruleset_cfg(cfg: Dictionary, opts: Dictionary) -> Dictionary:
	if str(opts.get("ruleset", MatchSetup.DEFAULT_RULESET)) != "v2":
		return cfg
	var out := MatchSetup.as_v2(cfg, str(opts.map) if opts.has("map") else "")
	if not opts.has("map") and (int(opts.get("seats", 2)) > 2 or ["p2", "p3", "f2", "f3"].any(func(k): return opts.has(k))):
		out.erase("map")   # three or four seats (docs/seats.md): the sim picks a map with room for them
	if opts.has("mechs") and not str(opts.mechs) in ["false", "0", "off"]:
		out["mechs"] = true
	if opts.has("airships") and not str(opts.airships) in ["false", "0", "off"]:   # docs/airships.md
		out["airships"] = true
	if opts.has("pressure") and not str(opts.pressure) in ["false", "0", "off"]:   # docs/pressure.md
		out["pressure"] = true
	if opts.has("war") and not str(opts.war) in ["false", "0", "off"]:   # docs/warlord.md
		load("res://runner/war_start.gd").apply(out)
	if opts.has("false-reports") and not str(opts["false-reports"]) in ["false", "0", "off"]:
		out["false_reports"] = true
	return out

func _set_cursor() -> void:
	UiTheme.set_cursor("ui.cursor.default")

func _clear() -> void:
	if _screen:
		_screen.queue_free()
		_screen = null

func _show_menu() -> void:
	if _phone_surface():
		if OS.get_cmdline_user_args().has("--phone-coach-setup-preview"):
			_phone_coach_setup()
		else:
			_show_phone_home()
		return
	_clear()
	var m := MainMenu.new()
	m.offer_shift = not bool(Settings.get_value("shift", "offered", false))
	m.shift_favors = {"crate": bool(Settings.get_value("shift", "crate", false)),
		"brass": bool(Settings.get_value("shift", "brass", false)), "crew": bool(Settings.get_value("shift", "crew", false)),
		"outriders": bool(Settings.get_value("shift", "outriders", false))}
	m.shift_answered.connect(func(): Settings.save_value("shift", "offered", true))
	m.start.connect(func(cfg): _start_match(cfg, PackedStringArray(["--ui"])))
	m.quit.connect(func(): GameExit.request(get_tree()))
	m.start_online.connect(_start_online)
	add_child(m)
	_screen = m

func _phone_surface() -> bool:
	return OS.has_feature("ios") or OS.get_cmdline_user_args().has("--phone-ui-preview")

## Give phone controls a logical base that follows the current orientation without
## changing the desktop or web canvas size.
func _apply_phone_scale() -> void:
	if not _phone_surface():
		return
	var screen := DisplayServer.screen_get_size()
	var portrait := OS.get_cmdline_user_args().has("--phone-ui-portrait") or screen.y >= screen.x
	var base := Vector2i(430, 932) if portrait else Vector2i(932, 430)
	var window := get_window()
	window.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	window.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
	window.content_scale_size = base

func _show_phone_home() -> void:
	_clear()
	var home = load("res://ui/phone_lobby.gd").new()
	home.watch_bots.connect(_phone_watch_bots)
	home.night_shift.connect(_phone_night_shift)
	home.coach_setup.connect(_phone_coach_setup)
	add_child(home)
	_screen = home

func _phone_watch_bots() -> void:
	var c := MatchSetup.default_quick_config("hackers", "suits", {"type": "scripted", "level": "normal"}, {"type": "scripted", "level": "hard"})
	_start_match(c, PackedStringArray(["--ui"]))

func _phone_night_shift() -> void:
	var c := ShiftPanel.config()
	var players: Array = c.get("players", [])
	if players.size() >= 2:
		players[0].controller = {"type": "scripted", "level": "hard"}
		players[1].controller = {"type": "scripted", "level": "normal"}
	_start_match(c, PackedStringArray(["--ui"]))

func _phone_coach_setup() -> void:
	_clear()
	var setup = load("res://ui/phone_coach_setup.gd").new()
	setup.back.connect(_show_phone_home)
	setup.start_match.connect(_phone_start_coached)
	add_child(setup)
	_screen = setup

func _phone_start_coached(options: Dictionary) -> void:
	var endpoint := Http.validate_base_url(str(options.get("base_url", "")))
	var model := str(options.get("model", "")).strip_edges()
	if not bool(endpoint.ok) or not Http.valid_model_id(model):
		push_error("phone coach setup refused an invalid endpoint or model ID")
		return
	var controller := {
		"type": "llm", "backend": "openai_compat",
		"base_url": str(endpoint.url),
		"model": model,
		"mode": "coached", "max_think_ms": 20000,
		"strategy": {"notes": str(options.get("strategy", "")).strip_edges().substr(0, AiOrders.NOTES_MAX_CHARS)}
	}
	var api_key := str(options.get("api_key", ""))
	const KEY_ENV := "NEON_BRASS_PHONE_API_KEY"
	if api_key != "":
		OS.set_environment(KEY_ENV, api_key)
		controller["api_key_env"] = KEY_ENV
	var cfg := MatchSetup.default_quick_config("hackers", "suits", controller, {"type": "scripted", "level": "normal"})
	_start_match(cfg, PackedStringArray(["--ui"]))
	if api_key != "":
		OS.set_environment(KEY_ENV, "")

## Online (docs/online.md): the match server started a match; this player's seat is `me` {faction, controller}.
func _start_online(client: OnlineClient, me: Dictionary) -> void:
	if client.get_parent() != null:
		client.get_parent().remove_child(client)
	_clear()
	var g := GameScreen.new()
	add_child(g)
	g.start_online(client, me)
	g.exit_requested.connect(func(to_menu): _show_menu() if to_menu or MatchSetup.web_build() else GameExit.request(get_tree()))
	_screen = g
	_apply_cam()

## --online=create|quick|join:<CODE>: the lobby without the menu (testing, screenshots, two windows on one machine).
func _online_from_flags(opts: Dictionary) -> void:
	var how := str(opts.online)
	var ccfg := Cli.controller_from_shorthand(str(opts.get("p0", "human")))
	var me := {"faction": str(opts.get("f0", "hackers")), "controller": ccfg}
	var client := OnlineClient.new()
	client.server = str(opts.get("online-server", OnlineClient.default_server()))
	add_child(client)
	client.lobby.connect(func(st, info): print("[online] ", st, " ", JSON.stringify(info)))
	client.failed.connect(func(err, msg):
		printerr("[online] ", err, ": ", msg)
		client.queue_free()
		_show_menu())
	client.started.connect(func(_m): _start_online(client, me))
	var seat := OnlineClient.seat_summary(me.faction, ccfg, OnlineMenu._seat_label(ccfg))
	if how == "create":
		client.create(seat, {"ruleset": str(opts.get("ruleset", MatchSetup.DEFAULT_RULESET)), "seed": int(opts.get("seed", randi() % 1000000))})
	elif how == "quick":
		client.quick(seat)
	elif how.begins_with("join:"):
		client.join(how.substr(5), seat)
	else:
		printerr("[online] --online takes create, quick or join:<CODE>")
		_show_menu()

func _start_match(cfg: Dictionary, args: PackedStringArray) -> void:
	_clear()
	var g := GameScreen.new()
	add_child(g)
	if not Runner.is_headless():
		g.first_shift_finished.connect(func(crate: bool): Settings.save_value("shift", "crate", crate))
		g.night_shift_finished.connect(func(_night: String, favor: Dictionary):
			for key in ["brass", "crew", "outriders"]:
				if favor.has(key):
					Settings.save_value("shift", key, bool(favor[key]))
		)
		g.full_match_setup_requested.connect(func(side: String):
			_show_menu()
			if _screen is MainMenu:
				(_screen as MainMenu).open_match_setup(side)
		)
	g.start(cfg, args)
	g.exit_requested.connect(func(to_menu): _show_menu() if to_menu or MatchSetup.web_build() else GameExit.request(get_tree()))
	g.rematch_requested.connect(_rematch)
	_screen = g
	_apply_cam()

func _close_after(secs: float) -> void:
	var d: MatchDriver = (_screen as GameScreen).driver
	if d.error != "":   # the match never started: nobody is there to press the button on the error card
		printerr("match error: ", d.error)
		GameExit.request(get_tree(), 1)
		return
	d.game_over.connect(func(_w): get_tree().create_timer(secs).timeout.connect(func(): GameExit.request(get_tree())))

func _start_replay(path: String) -> void:
	_clear()
	var g := GameScreen.new()
	add_child(g)
	g.start_replay(path)
	g.exit_requested.connect(func(to_menu): _show_menu() if to_menu or MatchSetup.web_build() else GameExit.request(get_tree()))
	_screen = g
	_apply_cam()

func _rematch(cfg: Dictionary) -> void:
	var c := cfg.duplicate(true)
	var fresh := MatchSetup.quick_config("hackers", "suits")
	c.erase("match_id")
	c["trace_path"] = fresh.trace_path
	c["replay_path"] = fresh.replay_path
	_start_match(c, PackedStringArray(["--ui"]))

func _apply_cam() -> void:
	if _cam_override == null or not (_screen is GameScreen):
		return
	var g := _screen as GameScreen
	if g.auto_cam:
		g.set_auto_cam(false, false)   # a fixed --cam: spectate's follow camera would move it away
	g.world.cam.edge_scroll = false   # so would the mouse, which rests in a corner when there is no window
	g.world.cam.focus(Vector2(_cam_override[0], _cam_override[1]))
	if _cam_override[2] > 0:
		g.world.cam.dist = _cam_override[2]
		g.world.cam._target_dist = _cam_override[2]

## llama-server processes started by the model picker's "Get model" (#29) die with the game.
func _exit_tree() -> void:
	for pid in MatchSetup.spawned_pids:
		if OS.is_process_running(int(pid)):
			OS.kill(int(pid))

func _process(delta: float) -> void:
	if _shot_path == "":
		return
	_shot_t += delta
	if _shot_t >= _shot_after:
		var img := get_viewport().get_texture().get_image()
		img.save_png(_shot_path)
		print("[ui] screenshot saved ", _shot_path)
		_shot_path = ""
		GameExit.request(get_tree())
