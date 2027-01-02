class_name GameScreen
extends Node
## One rendered match: Sim + MatchDriver + WorldView + Hud + RTS input.
## Every human action becomes exactly one §5 tool command via MatchDriver.submit_human.

signal exit_requested(to_menu: bool)
signal first_shift_finished(crate: bool)
signal night_shift_finished(night: String, favor: Dictionary)
signal rematch_requested(config: Dictionary)
signal full_match_setup_requested(faction: String)

const SPEEDS := [0.25, 0.5, 1.0, 2.0, 4.0, 8.0, 16.0]
const ERR_TEXT := {
	"cant_afford": "Not enough brass", "pop_cap": "Population cap reached", "bad_placement": "Can't build there",
	"requires_building": "Requires a barracks", "queue_full": "Queue is full", "no_ability": "No ability",
	"on_cooldown": "Ability on cooldown", "not_visible": "Target not visible", "dead": "Unit is gone",
	"not_owner": "Not yours", "no_such_entity": "Target gone", "bad_args": "Invalid order", "bad_tool": "Unknown order",
	"requires_tech": "Requires research", "limit_reached": "Limit reached",   # ruleset v2 codes
}

var config: Dictionary
var sim: Object
var driver: MatchDriver
var world: WorldView
var hud: Hud
var phone_console: PhoneConsole
var local_player := 0          # -1 = spectate
var phone_mode := false        # phone observer presentation uses its own safe-area frame
var me := -1                   # the seat this screen's player had at the start, also once they are out; -1 = only watching
var seat_board: SeatBoard      # matches of more than two, or with allies (docs/seats.md); null otherwise
var spectate := false
var vision := -1               # spectate: -1 all, 0, 1
## Player orders (docs/orders.md): coached seats. With one, spectate vision is locked to its fog so the coach
## cannot pass on what the model cannot see; with two on one screen, F2 cycles P1/P2 only (never "all").
var coached: Array = []
## Voice orders for the coached seats (docs/voice.md): null unless the match has one.
var voice: VoiceCoach
## WebMCP agent seats (docs/webmcp.md): the tools' session and the browser's link to them (null without such a seat).
var agent: RefCounted
var agent_link: RefCounted
## Spectating one agent's seat: view, economy and thinking card stay on it, as the agent could screenshot the page.
var agent_lock := -1
var _agent_wait_t := -1.0       # >= 0: the clock is held until the agent looks (seconds waited so far)
const AGENT_WAIT_S := 120.0
const _AgentSession := preload("res://ui/webmcp/webmcp_session.gd")
const _AgentBridge := preload("res://ui/webmcp/webmcp_bridge.gd")
const Places := preload("res://sim/places.gd")
var factions: Array = ["hackers", "suits"]
var selection: Array = []
var groups: Dictionary = {}
var mode := ""                 # "" | attack_move | build | rally | hijack
var build_type := ""

var _view_tick := -1
var _hud_t := 0.0
var _drag_start := Vector2.ZERO
var _mouse_down := false
var _dragging := false
var _pressed_id := -1
var _press_double := false
var _last_click := 0
var _last_click_id := -1
var _rally_set := {}            # building id -> true once the human set a rally (don't override)
var _last_group := {"slot": -1, "t": 0}
var _last_alert_pos: Variant = null
var _cmd_sig := ""
var _ended := false
## Spectate: auto-follow action camera (Director); C toggles, manual panning switches to free.
var director: Director
## #33 item 5: per-player goal chips, economy/intent overlay, match-start objective card.
var goal_strip: GoalStrip
var shift: ShiftPanel          # the words of a guided shift (docs/first-shift.md); null in every other match
var intent: IntentOverlay
var auto_cam := false
var show_cam_label := true     # MovieMode turns it off (it runs its own camera)
## Hotseat (#20): both players human on one screen. F4 passes the seat: the match pauses
## behind an opaque handover screen, then view, fog, selection, groups and camera switch.
var hotseat := false
var _seat_cam := {}            # player -> [cam position, target dist]
var _seat_groups := {}         # player -> control groups
var _handover: CanvasLayer
var _handover_was_paused := false
## Mechs (docs/mechs.md): the loadout the factory's Mech button trains; the weapon and systems buttons cycle it.
var _mech_design: Array = ["lance", "plating"]
const MechParts := preload("res://sim/mechs.gd")

func start(p_config: Dictionary, run_args: PackedStringArray = PackedStringArray(["--ui"])) -> void:
	driver = MatchDriver.new()
	add_child(driver)
	if not driver.start(p_config, run_args):
		_fail(driver.error)
		return
	_begin()

## Online (docs/online.md, #74): this player's seat of a match the server just started. An AI seat plays while you
## watch, with the fog of your own side; the other seat is the other player's and shows no thinking card.
func start_online(client: OnlineClient, mine: Dictionary) -> void:
	driver = MatchDriver.new()
	add_child(driver)
	if not driver.start_online(client, mine):
		_fail(driver.error)
		return
	_begin()
	hud.set_online()
	var om: RefCounted = driver.online
	var peer: Dictionary = om.peer_seat
	var vs := str(peer.get("label", "")) if str(peer.get("label", "")) != "" else str(peer.get("type", "player"))
	if str(peer.get("model", "")) != "":
		vs += " · " + str(peer.model)
	if multi():
		vs = "%d others" % (factions.size() - 1)
	hud.set_engine_note("ONLINE · %s · you are P%d · vs %s" % [str(client.code), int(om.seat) + 1, vs])
	if spectate:
		_set_vision(int(om.seat))   # your seat is an AI: watch it through its own fog
		set_auto_cam(false, false)  # the follow camera reacts to every event, the other side's fogged ones too
		for id in world.visuals:     # start on your own base (spectate framing starts on seat 0's)
			var v: EntityVisual = world.visuals[id]
			if v.type == "hq" and v.owner_id == int(om.seat):
				look_at_tile(Vector2(v.position.x, v.position.z), false)
				break

## The seats whose economy the top bar and goal strip show: both when spectating, only your own online.
func seats_shown() -> Array:
	if driver != null and driver.online:
		return [int(driver.online.seat)]
	if agent_lock >= 0:
		return [agent_lock]
	return range(factions.size()) if spectate else [local_player]

## Rendered replay playback (spec §13): spectate UI, thinking from the sidecar.
func start_replay(path: String) -> void:
	driver = MatchDriver.new()
	add_child(driver)
	if not driver.start_replay(path):
		_fail(driver.error)
		return
	_begin()
	hud.set_engine_note("REPLAY · " + path.get_file())

## Setup failed (bad config, missing replay): tell the user, then return to the menu.
func _fail(msg: String) -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	var p := UiTheme.panel(Color(1, 0.3, 0.3))
	var pc := PanelContainer.new()
	pc.add_theme_stylebox_override("panel", p)
	pc.set_anchors_preset(Control.PRESET_CENTER)
	pc.position = Vector2(500, 380)
	pc.custom_minimum_size = Vector2(600, 0)
	layer.add_child(pc)
	var v := VBoxContainer.new()
	pc.add_child(v)
	v.add_child(UiTheme.neon_label("CAN'T START MATCH", UiTheme.FS_HEADING, Color(1, 0.35, 0.35)))
	var l := UiTheme.label(msg, UiTheme.FS_BODY, Art.TEXT)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(l)
	v.add_child(UiTheme.button("Main menu", func(): exit_requested.emit(true)))

## Black for the first pictures of a match: behind it the world shows every effect once (WorldView._prewarm), which would
## be seen as a flash of rings and beams.
func _draw_curtain() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 100
	var black := ColorRect.new()
	black.color = Color.BLACK
	black.mouse_filter = Control.MOUSE_FILTER_IGNORE
	black.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(black)
	add_child(layer)
	world.warmed.connect(layer.queue_free)

func _begin() -> void:
	config = driver.config
	sim = driver.sim
	# ruleset first: WorldView, Hud and GameData lookups below depend on it (a v1 match after a
	# v2 one switches back). The sim's own value wins over the config when it has one.
	var rs: Variant = sim.get("ruleset") if sim != null and "ruleset" in sim else null
	GameData.set_ruleset(str(rs) if rs is String and rs != "" else str(config.get("ruleset", "v1")))
	GameData.set_mechs(bool(sim.get("mechs")) if sim != null and "mechs" in sim else bool(config.get("mechs", false)))
	GameData.set_airships(bool(sim.get("airships")) if sim != null and "airships" in sim else bool(config.get("airships", false)))
	GameData.set_pressure(bool(sim.get("pressure")) if sim != null and "pressure" in sim else bool(config.get("pressure", false)))
	GameData.set_sides(int(sim.sides_version) if sim != null and "sides_version" in sim else 2)
	GameData.set_own_rules(sim.own_rules if sim != null and "own_rules" in sim else {})
	GameData.set_false_reports("reports_on" in sim and sim.reports_on)
	var players: Array = config.get("players", [])
	factions = []
	local_player = -1
	for p in driver.n_seats():
		var pc: Dictionary = players[p] if p < players.size() else {}
		factions.append(str(pc.get("faction", "hackers" if p % 2 == 0 else "suits")))
		if local_player == -1 and driver.is_human(p):
			local_player = p
	spectate = local_player == -1
	me = local_player
	hotseat = _human_seats().size() > 1
	var map := SimFactory.load_map(config, sim)
	world = WorldView.new()
	add_child(world)
	world.teams = range(factions.size()).map(team_of)
	world.setup(map, factions, local_player, not spectate)
	if world.warming():
		_draw_curtain()
	hud = Hud.new()
	add_child(hud)
	hud.seats = factions.size()
	hud.allies = has_allies()
	hud.faction = factions[local_player] if local_player >= 0 else ""
	hud.build(world, spectate)
	SlowCard.watch(self, driver, func(text: String) -> void: hud.alert(text, Art.AMBER, 14.0))
	hud.offer_surrender(multi() and not spectate and not hotseat and not is_shift())
	hud.action.connect(_on_hud_action)
	intent = IntentOverlay.new()
	hud.root.add_child(intent)
	hud.root.move_child(intent, hud.overlay.get_index() + 1)
	intent.setup(world, self)
	goal_strip = GoalStrip.new()
	hud.root.add_child(goal_strip)
	hud.root.move_child(goal_strip, intent.get_index() + 1)
	if multi() and not is_shift():
		seat_board = SeatBoard.new()
		hud.root.add_child(seat_board)
		hud.root.move_child(seat_board, goal_strip.get_index() + 1)
	hud.minimap.jump.connect(_minimap_jump)
	hud.minimap.right_clicked.connect(func(t): _right_click_tile(t))
	world.cam.moved.connect(_on_manual_cam)
	world.cam.zoomed.connect(_on_user_zoom)
	world.cam.key_block = func(): return _has_own_units_selected()
	driver.events.connect(_on_events)
	driver.decision.connect(func(p, r): hud.thinking.push(p, r))
	driver.thinking_started.connect(func(p, t): hud.thinking.begin(p, t))
	driver.thinking_partial.connect(func(p, text): hud.thinking.partial(p, text))
	driver.human_result.connect(_on_human_result)
	driver.game_over.connect(_on_game_over)
	coached = []
	var agent_seats: Array = []
	for p in factions.size():
		if not driver.replay_mode and str((players[p] if p < players.size() else {}).get("controller", {}).get("type", "")) == "webmcp":
			agent_seats.append(p)
	agent_lock = agent_seats[0] if spectate and agent_seats.size() == 1 else -1
	# A Circuit match (docs/circuit.md): whoever coaches a seat at this screen sees what that seat may see, as an agent does.
	var circuit: Dictionary = config.get("circuit", {}) if not driver.replay_mode else {}
	if int(circuit.get("coach_seat", -1)) >= 0:
		agent_lock = int(circuit.coach_seat)
	for p in factions.size():
		if driver.replay_mode or not driver.is_human(p):
			if GameData.false_reports and not driver.replay_mode:
				# A live thinking card contains the actual order and the owner's inventory.
				if local_player >= 0 and sim.is_foe(local_player, p):
					continue
				if spectate and p != agent_lock and driver.orders_mode(p) != "coached":
					continue
			if driver.is_online_seat(p) or (agent_lock >= 0 and p != agent_lock):
				continue   # the other player's seat: what it thinks stays on their machine
			var cc: Dictionary = players[p].get("controller", {}) if p < players.size() else {}
			var sub := str(cc.get("type", "scripted"))
			if str(cc.get("provider", "")) != "":   # a Remote API seat's provider (#75): anthropic, openai, gemini, openrouter
				sub += " · " + str(cc.provider)
			if cc.has("model"):
				sub += " · " + str(cc.model)
			elif cc.has("level"):
				sub += " · " + str(cc.level)
			if sub == "webmcp":
				sub = "your agent (WebMCP)"
			if cc.has("profile"):   # a bot profile (docs/profiles.md) names itself first
				sub = str(cc.profile) + " · " + sub
			var om := driver.orders_mode(p)
			if driver.replay_mode:
				om = AiOrders.mode_of(cc)
			if om == "coached" and not circuit.is_empty() and p != agent_lock:
				om = "strategy"   # its coach spoke before the match only
			if om != "benchmark":
				sub += " · " + om
			if om == "coached" and not driver.replay_mode:
				coached.append(p)
			if bool(circuit.get("hold", false)) and p != agent_lock:
				continue   # somebody plays or coaches here: the rival's thoughts stay hidden
			# A replay shows the recorded strategy but takes no orders ("strategy" card: no order box).
			if multi() and sub.begins_with("scripted"):
				continue   # four cards do not fit, and a scripted bot's say the least: the seat board shows how it stands
			hud.thinking.add_player(p, "P%d %s" % [p + 1, factions[p].capitalize()], sub, {"mode": "strategy" if driver.replay_mode and om == "coached" else om,
				"ruleset": GameData.ruleset, "strategy": AiOrders.strategy_text(cc.get("strategy", ""), factions[p], GameData.ruleset)})
			if p == agent_lock and not circuit.is_empty():
				for o in AiOrders.schedule(cc):   # what the coach said beforehand is the first order
					hud.thinking.order_result(p, str(o.text), {"ok": true, "tick": int(o.tick)})
	hud.thinking.order.connect(func(p: int, text: String) -> void: _send_order(p, text))
	if not coached.is_empty():
		_setup_voice()
	# Warlords have little to say and much to show: the picture gets the room, Tab brings their reasons back
	if (is_shift() and not spectate) or hud.thinking.cards.is_empty() or (spectate and players.any(func(pl): return str(pl.get("controller", {}).get("level", "")) == "warlord") \
			and players.all(func(pl): return str(pl.get("controller", {}).get("type", "")) == "scripted")):
		hud.toggle_thinking()
	if spectate and not coached.is_empty():
		_set_vision(coached[0])
	if agent_lock >= 0:
		_set_vision(agent_lock)
	var starts: Array = map.get("starts", [])
	var focus_p := local_player if local_player >= 0 else maxi(agent_lock, 0)
	if is_scenario() and not is_shift():
		# a microscenario's map is small: frame all of it
		var w := float(map.get("width", 32))
		var h := float(map.get("height", 32))
		world.cam.dist = clampf(maxf(w, h * 1.6) * 1.45, 14.0, 60.0)
		world.cam._target_dist = world.cam.dist
		look_at_tile(Vector2(w * 0.5, h * 0.5), false)
	elif is_shift() or focus_p < starts.size():  # an inline scenario sets player starts without map.starts
		# own base, centred in the part of the screen the HUD leaves free
		world.cam.dist = 21.0
		world.cam._target_dist = 21.0
		var hq := start_of(focus_p)
		look_at_tile(hq, false)
	if spectate:
		director = Director.new()
		add_child(director)
		director.setup(world, "follow")
		director.free_center = Vector2(590, 350)
		director.free_rect = Rect2(20, 50, 1150, 600)
		driver.events.connect(func(evs): director.on_events(_seat_events(evs), int(sim.tick)))
		set_auto_cam(not is_scenario() and agent_lock < 0, false)   # a drill's whole map is in frame already; C still toggles follow
	hud.set_engine_note("")
	if local_player >= 0:
		AudioManager.faction = factions[local_player]
	_refresh_view()
	_update_selection_hud()
	AudioManager.music("battle")   # every match path, spectate included, opens with the dark battle piece (#117)
	AudioManager.ambience(["city"])   # the rain and neon_buzz beds of #33 were too loud; rain is back, soft and with a switch (AudioManager.rain)
	if is_shift():                     # it speaks for itself: no card, no line of advice beside it
		goal_strip.visible = false
		if config.scenario.name == "last_ferry":
			var launch = load("res://render/night_ferry.gd").new()
			world.add_child(launch)
			launch.setup(self)
		if not spectate:
			shift = ShiftPanel.new()
			hud.root.add_child(shift)
			hud.root.move_child(shift, goal_strip.get_index() + 1)
			# An unmoved pointer can rest on a corner until the player touches the mouse.
			world.cam.edge_scroll = false
			shift.setup(self)
			_start_economy(local_player, false)
	elif not driver.replay_mode:
		var card := ObjectiveCard.new()
		card.add_to_group("objective_card")
		hud.root.add_child(card)
		card.setup(hud, spectate, scenario_obs(), factions.size(), has_allies(), factions[local_player] if local_player >= 0 else "", factions)
	if not spectate and not is_scenario():   # a scenario sets its own starting orders
		for p in (_human_seats() if hotseat else [local_player]):
			_start_economy(p)
	if hotseat:
		hud.alert("Hotseat: P%d starts. F4 passes the seat to the %s player." % [local_player + 1, "other" if _human_seats().size() == 2 else "next"], Art.team_color(local_player), 5.0)
	if not agent_seats.is_empty():
		_setup_agent()
	if OS.has_feature("ios") or OS.get_cmdline_user_args().has("--phone-ui-preview"):
		var phone_ui := load("res://ui/phone_console.gd").new() as PhoneConsole
		phone_console = phone_ui
		add_child(phone_ui)
		phone_ui.setup(self)

## WebMCP agent seats (docs/webmcp.md): register the page's tools; a local match waits for the agent to look first.
func _setup_agent() -> void:
	agent = _AgentSession.new()
	agent.setup(driver.runner)
	agent.paused = func() -> bool: return driver.paused
	agent_link = _AgentBridge.new()
	if not agent_link.attach(agent) and OS.has_feature("web"):
		hud.alert("This browser has no WebMCP: your agent cannot connect (see the match setup screen)", Color(1, 0.45, 0.45), 8.0)
	if driver.online:
		return   # both machines run one clock: nothing to hold
	driver.paused = true
	_agent_wait_t = 0.0
	agent.joined.connect(func() -> void:
		if _agent_wait_t >= 0.0:
			driver.paused = false)

## The banner while the clock is held; it starts on the agent's first look, on P, or after two minutes.
func _agent_frame(delta: float) -> void:
	agent.poll()
	if _agent_wait_t < 0.0:
		return
	_agent_wait_t += delta
	if driver.paused and _agent_wait_t < AGENT_WAIT_S:
		hud.set_net_status("Waiting for your agent: tell it to play Neon Brass with the neonbrass tools (P or %d s starts anyway)" % int(ceilf(AGENT_WAIT_S - _agent_wait_t)), Art.CYAN)
		return
	driver.paused = false
	_agent_wait_t = -1.0
	hud.set_net_status("")

## A live order for a coached seat, typed, clicked or spoken: the runner takes it (docs/orders.md) and the card shows it.
func _send_order(p: int, text: String) -> Dictionary:
	var r := driver.submit_order(p, text)
	hud.thinking.order_result(p, text, r)
	if bool(r.get("ok", false)):
		AudioManager.ui("ui.click")
	return r

## Voice orders (docs/voice.md): the MIC button and the live transcript on each coached card; M / hold V in spectate.
func _setup_voice() -> void:
	voice = VoiceCoach.new()
	voice.name = "VoiceCoach"
	voice.keys_enabled = spectate
	add_child(voice)
	voice.edit_for = hud.thinking.order_edit
	voice.state_changed.connect(hud.thinking.voice_state)
	voice.heard.connect(hud.thinking.voice_heard)
	hud.thinking.voice.connect(func(p: int) -> void: voice.toggle(p))
	hud.thinking.voice_action.connect(func(_p: int, action: String) -> void: voice.do_action(action))
	driver.game_over.connect(func(_w) -> void: voice.stop())
	voice.setup(coached, driver.orders_mode, _send_order)

## Human player: starting workers go to the nearest brass and the HQ rallies new workers
## there too (two ordinary §5 commands, so they are traced and replayed like any click).
## `dig` false: only the rally, the workers wait for a first order (a guided shift).
func _start_economy(p: int, dig := true) -> void:
	# from the player's own view (in hotseat the other seat's base is under fog here)
	var ents: Array = sim.view(p).get("entities", [])
	var hq := {}
	var workers: Array = []
	for e in ents:
		if int(e.get("owner", -1)) == p and str(e.get("type", "")) == "hq":
			hq = e
		elif int(e.get("owner", -1)) == p and str(e.get("type", "")) == "worker":
			workers.append(int(e.id))
	if hq.is_empty():
		return
	var hp := Vector2(float(hq.x), float(hq.y))
	var node := {}
	var bd := 1e9
	for e in ents:
		if str(e.get("kind", "")) == "resource" and Vector2(float(e.x), float(e.y)).distance_to(hp) < bd:
			bd = Vector2(float(e.x), float(e.y)).distance_to(hp)
			node = e
	if node.is_empty():
		return
	if dig and not workers.is_empty():
		driver.submit_human(p, {"tool": "gather", "units": workers, "node": int(node.id)})
	driver.submit_human(p, {"tool": "set_rally", "building": int(hq.id), "x": snappedf(float(node.x), 0.1), "y": snappedf(float(node.y), 0.1), "node": int(node.id)})

# ------------------------------------------------------------------ frame
func _process(delta: float) -> void:
	if sim == null:
		return
	if agent != null:
		_agent_frame(delta)
	if int(sim.tick) != _view_tick:
		var pt := Perf.t0()
		_refresh_view()
		Perf.add("view_sync", pt)
	if Engine.get_process_frames() % 12 == 0 and world.map.has("gen"):
		var look := world.cam.focus_tile()
		hud.show_place(Places.name_at(world.map, look.x, look.y))
	world.alpha = driver.alpha if not driver.paused else 1.0
	AudioManager.rain(world.raining())
	hud.overlay.selection = selection
	hud.overlay.show_all_bars = Input.is_key_pressed(KEY_ALT)
	hud.overlay.mode_hint = _mode_hint()
	hud.set_clock(int(sim.tick), driver.speed, driver.paused)
	if auto_cam and director:
		if phone_mode:
			var screen := get_viewport().get_visible_rect().size
			var design_scale := Vector2(1600.0, 900.0) / screen
			var bottom := 200.0 if screen.y > screen.x else 138.0
			# Director stores its free rect in the legacy 1600x900 reference space and converts once.
			# Convert the phone viewport into that space here to avoid scaling it a second time.
			director.free_rect = Rect2(Vector2(12, 60) * design_scale,
				Vector2(maxf(1, screen.x - 24), maxf(1, screen.y - bottom - 72)) * design_scale)
			director.free_center = director.free_rect.get_center()
		else:
			director.free_center = Vector2(590, 350) if hud.thinking_visible() else Vector2(800, 430)
		director.update(delta, int(sim.tick))
	var ph := Perf.t0()
	_hud_t += delta
	if _hud_t > 0.2:
		_hud_t = 0.0
		_update_resources()
		_update_selection_hud()
		if driver.online:
			_net_status()
	_update_hover()
	Perf.add("hud_input", ph)
	if hud.debug_visible():
		hud.set_debug("fps %d · tick %d · entities %d · speed %s · %s" % [Engine.get_frames_per_second(), int(sim.tick), world.visuals.size(), Hud._fmt_speed(driver.speed),
			"replay" if driver.replay_mode else "runner"])

func _exit_tree() -> void:
	UiTheme.set_cursor("ui.cursor.default")
	if agent != null:
		agent.close()
		agent_link.detach()

## Online: say when the match is waiting on the network, and for how long the other player can still come back.
func _net_status() -> void:
	var om: RefCounted = driver.online
	if om.is_over():
		hud.set_net_status("")
	elif om.reconnecting:
		hud.set_net_status("Connection lost: reconnecting… (%d s)" % int(ceilf(om.client.reconnect_secs_left())), Color(1, 0.45, 0.45))
	elif om.peer_away:
		hud.set_net_status(("The other player lost their connection: %d s for them to come back, then you win" if factions.size() == 2 else
			_seat_list(om.away_seats()) + " lost the connection: %d s to come back, then their side gives up") % int(ceilf(om.peer_secs_left())))
	elif om.waiting_secs() > 0.6:
		hud.set_net_status("Waiting for %s… %d s" % ["the other player's game" if factions.size() == 2 else "the game of " + _seat_list(om.waiting_for()), int(om.waiting_secs())], Art.TEXT_DIM)
	else:
		hud.set_net_status("")

static func _seat_list(seats: Array) -> String:
	return ", ".join(PackedStringArray(seats.map(func(p): return "P%d" % (int(p) + 1))))

func _refresh_view() -> void:
	_view_tick = int(sim.tick)
	var who := local_player if not spectate else vision
	var pv := Perf.t0()
	var vw: Dictionary = sim.view(who)
	Perf.add("sim_view", pv)
	world.sync(vw)
	AudioManager.on_view(vw.get("entities", []), world.cam.focus_tile(), world.cam.dist, factions)
	# A press cannot follow a contact through fog, even if it returns before release.
	if _pressed_id >= 0 and not _selectable(_pressed_id):
		_pressed_id = -1
	# drop dead / no-longer-visible ids from selection
	var keep: Array = []
	for id in selection:
		if _selectable(id):
			keep.append(id)
	if keep.size() != selection.size():
		selection = keep
		world.set_selected(selection)
		_cmd_sig = ""

func _seat_events(evs: Array) -> Array:
	if not GameData.false_reports:
		return evs
	var eye := vision if spectate else local_player
	var out := []
	for ev in evs:
		var shown: Dictionary = sim.event_for(eye, ev)
		if not shown.is_empty():
			out.append(shown)
	return out


func _on_events(evs: Array) -> void:
	evs = _seat_events(evs)
	var pt := Perf.t0()
	world.play_events(evs, driver.speed)
	Perf.add("events_vfx", pt)
	pt = Perf.t0()
	AudioManager.on_events(_audible(evs) if GameData.is_v2() else evs, world.cam.focus_tile(), factions, 26.0, world.cam.dist)
	Perf.add("events_audio", pt)
	# Spectating one agent's seat: announce only that side's events (the others would tell it what its fog hides).
	var told := evs if agent_lock < 0 else evs.filter(func(e): return int(e.get("owner", -1)) == agent_lock)
	if GameData.is_v2():
		_on_events_v2(told)
	for ev in told:
		var owner := int(ev.get("owner", -1))
		var pos := Vector2(float(ev.get("x", 0)), float(ev.get("y", 0)))
		match str(ev.type):
			"alert":
				if owner == local_player or spectate:
					if not spectate and hud.alert_is_new("Under attack!"):
						AudioManager.sfx("ack.under_attack", -2.0, 0.0)
					var who := "P%d " % (owner + 1) if spectate else ""
					var place := Places.at(world.map, pos.x, pos.y)
					hud.alert(who + ("Under attack!" if place == "" else "Under attack %s!" % place),
						Color(1, 0.3, 0.3) if not (spectate and multi()) else Art.team_color(owner).lightened(0.2), 3.0, who + "Under attack!")
					hud.minimap.ping(pos, Color(1, 0.3, 0.3))
					_last_alert_pos = pos
			"build_done":
				if owner == local_player:
					hud.alert("%s complete" % GameData.display_name(str(ev.get("unit_type", "")), factions[owner]), Art.LIME, 2.0)
					hud.minimap.ping(pos, Art.LIME)
				if owner == local_player or (hotseat and owner >= 0):
					_default_rally(int(ev.get("to", -1)), str(ev.get("unit_type", "")), pos, owner)
			"train_done":
				pass
			"death":
				if owner == local_player and str(ev.get("unit_type", "")) in ["hq", "barracks", "factory", "depot", "lab", "turret", "refinery"]:
					hud.alert("%s destroyed!" % GameData.display_name(str(ev.unit_type), factions[owner]), Color(1, 0.3, 0.3))
			"ability":
				if str(ev.get("unit_type", "hijack")) != "hijack":
					continue   # v2 jam / sweep: _on_events_v2
				if owner == local_player:
					hud.alert("Worker hijacked!", Art.LIME, 2.0)
				elif not spectate:
					hud.alert("A worker was hijacked!", Color(1, 0.3, 0.3))
					hud.minimap.ping(pos, Color(1, 0.3, 0.3))

func _on_human_result(cmd: Dictionary, r: Dictionary) -> void:
	if not bool(r.get("ok", true)):
		var e := str(r.get("error", ""))
		var txt: String = ERR_TEXT.get(e, e)
		if GameData.is_v2() and str(r.get("detail", "")) != "":
			txt = "%s: %s" % [txt, str(r.detail)]   # v2 rejections say why and what would fix it
		hud.alert(txt, Color(1, 0.35, 0.35), 2.6 if GameData.is_v2() else 1.8)
		AudioManager.ui("ui.error")

# ------------------------------------------------------------------ seats (docs/seats.md)
## More than two seats, or allies: the seat board, and endings by place.
func multi() -> bool:
	return sim != null and "multi" in sim and bool(sim.multi)

func team_of(p: int) -> int:
	return int(sim.team_of(p)) if sim != null and sim.has_method("team_of") else p

func has_allies() -> bool:
	return range(factions.size()).any(func(p): return team_of(p) != p)

func _human_seats() -> Array:
	return range(factions.size()).filter(func(p): return driver.is_human(p))

## HQ position of seat p, which need not sit on the map's start of the same number.
func start_of(p: int) -> Vector2:
	if sim != null and "players" in sim and p >= 0 and p < sim.players.size():
		return Vector2(sim.players[p].start_x, sim.players[p].start_y)
	var starts: Array = world.map.get("starts", [])
	return Vector2(float(starts[p].x), float(starts[p].y)) if p >= 0 and p < starts.size() else Vector2(world.W * 0.5, world.H * 0.5)

## What a watcher calls seat p: its name in a Circuit match, a bot profile's name, its model, or what kind of bot it is.
func seat_name(p: int) -> String:
	var named: Array = config.get("circuit", {}).get("names", [])
	if p < named.size():
		return str(named[p])
	var players: Array = config.get("players", [])
	var c: Dictionary = players[p].get("controller", {}) if p < players.size() else {}
	if str(c.get("profile", "")) != "":
		return str(c.profile)
	if str(c.get("model", "")) != "":
		return str(c.model).get_file()
	match str(c.get("type", "scripted")):
		"human": return "Player %d" % (p + 1) if hotseat else "Human"
		"webmcp": return "Your agent"
		"online": return "Online player"
	return "%s bot" % str(c.get("preset", c.get("level", "normal"))).replace("_", " ").capitalize()

## Whether whoever sits here may see seat p's brass, army and headquarters: their own side's, and all when they only watch.
func viewer_knows(p: int) -> bool:
	var eye := local_player
	if driver.online:
		eye = int(driver.online.seat)
	elif agent_lock >= 0:
		eye = agent_lock
	return eye < 0 or team_of(p) == team_of(eye)

## The seat holding mast `m` of an observation (which says only you, ally or enemy), -1 for nobody.
func mast_owner(m: Dictionary) -> int:
	var v: EntityVisual = world.visuals.get(int(m.get("id", -1)))
	return v.owner_id if v else -1

## Give up: this side leaves and the others play on. Whoever sat here goes on watching.
func _surrender() -> void:
	if not multi() or local_player < 0 or _ended:
		return
	var r := driver.submit_human(local_player, {"tool": "surrender"})
	if not bool(r.get("ok", false)):
		hud.alert("Can't surrender: %s" % str(r.get("detail", r.get("error", ""))), Color(1, 0.35, 0.35))

## Seat p has left the match while others play on.
func _seat_out(p: int, reason: String) -> void:
	var why: String = {"hq": "lost their headquarters", "elimination": "has nothing left to fight with", "surrender": "gave up"}.get(reason, "is out")
	if p != local_player:
		hud.alert("P%d %s %s" % [p + 1, seat_name(p), why], Art.team_color(p), 4.0)
		AudioManager.sfx("announce.defeat" if me >= 0 and team_of(p) == team_of(me) else "ui.confirm", -4.0, 0.0)
		return
	_cancel_mode()
	_set_selection([])
	hud.offer_surrender(false)
	AudioManager.sfx("announce.defeat", 0.0, 0.0)
	var ally_in: bool = range(factions.size()).any(func(q): return q != p and team_of(q) == team_of(p) and sim.out_since(q) < 0)
	hud.alert("You are out. %s" % ("Your ally fights on: you win if they do." if ally_in else "Keep watching, or leave from the menu (Esc)."), Art.AMBER, 6.0)
	if hotseat:
		return
	spectate = true
	local_player = -1
	# with an ally in the match the fog stays: whoever is out may still talk to them
	_set_vision(p if ally_in else -1)

## "P2 + P3 WIN", or "P2 SUITS WINS" for a side of one.
func winner_title(w: int) -> String:
	var side: Array = sim.winners() if sim.has_method("winners") else [w]
	if side.size() > 1:
		return " + ".join(PackedStringArray(side.map(func(p): return "P%d" % (p + 1)))) + " WIN"
	return "P%d %s WINS" % [w + 1, factions[w].to_upper()]

## Microscenarios (docs/scenarios.md): the match runs a scenario.
func is_scenario() -> bool:
	return config.get("scenario") != null and not (config.get("scenario") is String and str(config.scenario) == "")

## A guided shift (docs/first-shift.md): a scenario whose goal is its steps.
func is_shift() -> bool:
	return config.get("scenario") is Dictionary and config.scenario.get("goal", {}).get("type") == "steps"

## Seat 0's observe().scenario block ({} outside a scenario): brief, goal, fail conditions, zones, status.
func scenario_obs() -> Dictionary:
	if not is_scenario() or driver == null:
		return {}
	var sc: Variant = driver.obs_cache[0].get("scenario", null)
	if not (sc is Dictionary) and sim != null:
		sc = sim.observe(0).get("scenario", null)
	return sc if sc is Dictionary else {}

func _on_game_over(w: int) -> void:
	world.match_won()
	if _ended:
		return
	_ended = true
	get_tree().call_group("objective_card", "close")       # a match given up at once ends under its first page of advice
	var sr: Dictionary = sim.scenario_result() if sim.has_method("scenario_result") else {}
	if sr.has("shift") and not spectate:
		_shift_over(sr)
		return
	if not sr.is_empty():
		_scenario_over(sr)
		return
	_score(w)
	var review := preload("res://ui/moment_review.gd").new()
	review.name = "MomentReview"
	add_child(review)
	review.begin(self, w)

## Keep the existing result until the record is ready. Then use the timeline's
## names on both halves of the page, without replaying the victory cues.
func _score(w: int, words: RefCounted = null) -> void:
	var stats: Dictionary = sim.stats()
	var lines: Array = []
	var places: Array = sim.places() if multi() else []
	var by_place := range(factions.size())
	if not places.is_empty():
		by_place.sort_custom(func(a, b): return places[a] < places[b] or (places[a] == places[b] and a < b))
	var table: Array = []          # the same for a page with columns: place, name, color, four numbers
	for p in by_place:
		var s: Dictionary = stats.get(str(p), stats.get(p, {}))
		var label := "P%d  %s" % [p + 1, seat_name(p) if not places.is_empty() else factions[p].capitalize()]
		if words:
			label = words.score_name(p)
		table.append([str(places[p]) + "." if not places.is_empty() else "", label, Art.team_color(p),
			[int(s.get("resources_gathered", 0)), int(s.get("units_built", 0)), int(s.get("units_lost", 0)), int(s.get("kills", 0))]])
		if words:
			lines.append("%s%s — gathered %d · built %d · lost %d · kills %d" % [str(places[p]) + ".  " if not places.is_empty() else "", label,
				int(s.get("resources_gathered", 0)), int(s.get("units_built", 0)), int(s.get("units_lost", 0)), int(s.get("kills", 0))])
			continue
		if not places.is_empty():
			lines.append("%d.  P%d %s (%s) — gathered %d · built %d · lost %d · kills %d" % [places[p], p + 1, seat_name(p), factions[p].capitalize(), int(s.get("resources_gathered", 0)), int(s.get("units_built", 0)), int(s.get("units_lost", 0)), int(s.get("kills", 0))])
			continue
		lines.append("P%d %s — gathered %d · built %d · lost %d · kills %d" % [p + 1, factions[p].capitalize(), int(s.get("resources_gathered", 0)), int(s.get("units_built", 0)), int(s.get("units_lost", 0)), int(s.get("kills", 0))])
	var seat_lines := lines.size()
	lines.append("Match length " + _clock(int(sim.tick)) if words else "Match length %s (%d ticks)" % [_clock(int(sim.tick)), int(sim.tick)])
	if GameData.is_v2() and sim.has_method("win_reason"):
		var why := {"hq": "HQ destroyed", "elimination": "Elimination", "mast": "Mast victory: held most Neon Masts for %s" % _clock(int(GameData.mast_rules().get("victory_ticks", 3600))),
			"tick_cap": "Time limit reached", "surrender": "Surrender"}
		var wr := str(sim.win_reason())
		if why.has(wr):
			lines.append(why[wr])
	var rest := lines.slice(seat_lines)
	var title := "DRAW"
	var col := Art.AMBER
	var seat := me     # the player of this screen, -1 when nobody plays here
	var decided := w >= 0 and w < factions.size()
	var res: Dictionary = driver.online_result
	if driver.online:
		seat = int(driver.online.seat)
		if bool(res.get("off_board", false)):
			lines = [str(res.get("message", ""))] + lines
			rest = [str(res.get("message", ""))] + rest
			if not decided:
				title = "NO RESULT"
	var won := decided and seat >= 0 and team_of(w) == team_of(seat)
	if decided and seat >= 0 and not hotseat:
		title = "VICTORY" if won else "DEFEAT"
		col = Art.LIME if won else Color(1, 0.25, 0.3)
		if not won and not has_allies() and factions.size() > 2 and not places.is_empty():
			title = "%s PLACE" % ["", "1ST", "2ND", "3RD", "4TH"][places[seat]]
			col = Art.AMBER if places[seat] == 2 else Color(1, 0.25, 0.3)
	elif decided:
		title = winner_title(w)
		col = Art.team_color(w)
	if words:
		if decided and (seat < 0 or hotseat):
			title = words.win_title(w)
		if TitleArt.there():
			_present_end(title, col, rest, table, false)
		else:
			_present_end(title, col, lines, [], false)
		return
	AudioManager.music("victory" if (won or seat < 0 or hotseat) else "defeat")
	AudioManager.duck(10.0, 3.0)
	if seat >= 0 and not hotseat:
		AudioManager.sfx("announce.victory" if won else ("announce.draw" if not decided else "announce.defeat"), 0.0, 0.0)
	if TitleArt.there():
		_present_end(title, col, rest, table)
	else:
		_present_end(title, col, lines)

func _present_end(title: String, color: Color, lines: Array, table: Array = [], fade := true) -> void:
	hud.show_end(title, color, lines, table, fade)
	if phone_mode and phone_console != null:
		phone_console.show_result(title, color, lines)

## End panel for a microscenario: the drill's result and score for seat 0.
func _scenario_over(sr: Dictionary) -> void:
	var res := str(sr.get("result", ""))
	var title := str({"win": "DRILL PASSED", "lose": "DRILL FAILED", "timeout": "TIME UP"}.get(res, "DRILL OVER"))
	var col: Color = Art.LIME if res == "win" else (Art.AMBER if res == "timeout" else Color(1, 0.25, 0.3))
	var lines: Array = [
		"%s · %s" % [str(sr.get("title", "")), str(sr.get("skill", ""))],
		"%s: %s" % [res.capitalize(), str(sr.get("reason", ""))],
		"Score %d / 100 · goal %d%% done · %d%% of your units' value kept" % [int(sr.get("score", 0)), int(sr.get("progress", 0)), int(sr.get("preserved", 0))],
		"%s of %s (%d ticks)" % [_clock(int(sr.get("ticks", sim.tick))), _clock(int(sr.get("tick_limit", 0))), int(sr.get("ticks", sim.tick))],
	]
	AudioManager.music("menu")
	AudioManager.duck(10.0, 3.0)
	_present_end(title, col, lines)

## The last word of a guided shift, and the way into a real match.
func _shift_over(sr: Dictionary) -> void:
	var won := str(sr.get("result", "")) == "win"
	var w := ShiftPanel.last_words(config.scenario, sr)
	var s: Dictionary = sim.stats()[0]
	AudioManager.music("menu")
	AudioManager.duck(10.0, 3.0)
	var current := str(config.scenario.get("name", ""))
	var next := ShiftPanel.next_id(current)
	var favor := ShiftPanel.handoff(config.scenario, sim)
	hud.end_shift = ShiftPanel.title_for(next)
	hud.shift_favor = favor
	if current == "first_shift":
		hud.shift_crate = bool(favor.get("crate", false))
		first_shift_finished.emit(hud.shift_crate)
	night_shift_finished.emit(current, favor)
	hud.end_next = w[2]
	hud.end_again = w[3]
	_present_end(w[0], Art.LIME if won else Color(1, 0.25, 0.3), [w[1], "%s on the clock · %d brass dug · %d hired · %d lost · %d of theirs down" % [_clock(int(sim.tick)),
		int(s.get("resources_gathered", 0)), int(s.get("units_built", 0)), int(s.get("units_lost", 0)), int(s.get("kills", 0))]])

func _clock(t: int) -> String:
	var s := t / 20
	return "%02d:%02d" % [s / 60, s % 60]

# ------------------------------------------------------------------ HUD text
func _update_resources() -> void:
	var parts: PackedStringArray = []
	var who: Array = seats_shown()
	for p in who:
		var o: Dictionary = driver.obs_cache[p]
		var r: Dictionary = o.get("resources", {})
		var c := Art.team_color(p).to_html(false)
		var line := "[color=#%s]P%d %s[/color]  [color=#ffc25a]◆ %d[/color] brass   [color=#9fe8ff]● %d/%d[/color]" % [c, p + 1, factions[p].capitalize(), int(r.get("brass", 0)), int(r.get("pop", 0)), int(r.get("pop_cap", 40))]
		if GameData.is_v2():   # v2: the cap grows with depots up to pop_max
			line += " [color=#8c96b8](max %d)[/color]" % int(r.get("pop_max", GameData.pop_max()))
		parts.append(line)
	if multi() and who.size() > 1:   # four economies do not fit in one line: the seat board has them
		var how := "Everyone for themselves" if factions.size() > 2 else " against ".join(PackedStringArray(factions.map(func(f): return str(GameData.faction_info(f).get("name", f)))))
		if has_allies():
			var sides := {}
			for p in factions.size():
				sides[team_of(p)] = (sides.get(team_of(p), []) as Array) + ["P%d" % (p + 1)]
			how = " against ".join(PackedStringArray(sides.values().map(func(x): return " + ".join(PackedStringArray(x)))))
		parts = PackedStringArray(["[color=#ffc25a]%s[/color]   %s" % [SimFactory.map_title(world.map), how]])
	hud.set_resources_text("      ".join(parts))
	goal_strip.refresh(self)
	if seat_board:
		seat_board.refresh(self)
		seat_board.offset_top = goal_strip.offset_top + (goal_strip.get_combined_minimum_size().y + 6.0)
	if spectate and driver.online:
		hud.set_vision_text("vision: your side (P%d)" % (vision + 1) + (" · Enter: order · M: mic" if not coached.is_empty() else ""))
	elif agent_lock >= 0:
		hud.set_vision_text("vision: your agent's side (P%d)" % (agent_lock + 1) + (" · Enter: order · M: mic" if not coached.is_empty() else ""))
	elif spectate:
		hud.set_vision_text(("" if not show_cam_label else ("cam: follow [C]   " if auto_cam else "cam: free [C]   ")) + "vision: " + ("all" if vision < 0 else "P%d" % (vision + 1)) + (" (coach) · Enter: order · M: mic" if coached.size() == 1 else " [F2] · Enter: order · M: mic" if coached.size() > 1 else (" [F2]" if me < 0 or not has_allies() else "")))

## Spectate vision: -1 = all, else that seat's fog.
func _set_vision(v: int) -> void:
	vision = v
	world.local_player = vision
	world.set_fog_enabled(vision >= 0)
	world.fog_enabled = vision >= 0
	hud.overlay.local_player = vision
	_refresh_view()


func _own_building_obs(id: int) -> Dictionary:
	if local_player < 0 and not spectate:
		return {}
	for p in ([local_player] if not spectate else range(factions.size())):
		var own: Dictionary = driver.obs_cache[p].get("own", {})
		for b in own.get("buildings", []):
			if int(b.id) == id:
				return b
		var hq: Dictionary = own.get("hq", {})
		if not hq.is_empty() and int(hq.get("id", -1)) == id:
			return hq
	return {}

func _update_selection_hud() -> void:
	var info := {}
	if selection.size() == 1 and world.visuals.has(selection[0]):
		var v: EntityVisual = world.visuals[selection[0]]
		var d := v.data
		var fac: String = factions[v.owner_id] if v.owner_id >= 0 else ""
		info.title = GameData.display_name(v.type, fac) if v.kind != "resource" or v.type == "wreck" else "Brass Node"
		info.subtitle = ("P%d %s" % [v.owner_id + 1, fac.capitalize()]) if v.owner_id >= 0 else "neutral"
		info.color = Art.team_color(v.owner_id)
		info.icon = "%s_%s" % [v.type, fac] if fac != "" else ""
		var lines: Array = []
		if v.kind == "resource":
			lines.append("Brass remaining: %d" % int(d.get("amount", 0)))
		elif v.kind == "mast":   # v2 Neon Mast: no hp, it can't be attacked
			info.color = v.mast_color()
			lines.append_array(_mast_lines(v))
		else:
			info.hp = int(d.get("hp", 0))
			info.max_hp = int(d.get("max_hp", 1))
			var dsc := intent.describe(v)
			if str(dsc.text) != "":
				lines.append(dsc)
			if d.has("valve") and (float(d.get("pressure", 0.0)) > 0.0 or bool(d.valve) or bool(d.get("burst", false))):
				lines.append(_pressure_line(v))
			if float(d.get("progress", 1.0)) < 1.0:
				lines.append("Under construction: %d%%" % int(float(d.progress) * 100))
		if d.get("loadout") is Array and not (d.loadout as Array).is_empty():
			lines.append("Loadout: " + _mech_label(d.loadout))
		var bl := GameData.blurb(v.type)
		if bl != "":
			lines.append(bl)
		info.lines = lines
		if v.kind == "building":
			var ob := _own_building_obs(v.id)
			var q: Array = ob.get("queue", d.get("queue", []))
			var qi: Array = []
			for item in q:
				var ut := str(item.get("unit", "")) if item is Dictionary else str(item)
				var e := {"label": GameData.display_name(ut, fac), "icon": "%s_%s" % [ut, fac]}
				if item is Dictionary and item.get("loadout") is Array and not (item.loadout as Array).is_empty():
					e.label += " (%s)" % MechParts.label(item.loadout)
				if qi.is_empty() and d.has("train_progress"):
					e.frac = clampf(float(d.train_progress), 0.0, 1.0)
				elif item is Dictionary and item.has("left_ticks"):
					var tot := float(GameData.train_ticks(ut, fac) if GameData.is_v2() else GameData.FALLBACK_UNITS.get(ut, {}).get("time", 300))
					e.frac = clampf(1.0 - float(item.left_ticks) / tot, 0.0, 1.0)
				qi.append(e)
			if GameData.is_v2():
				qi = _queue_v2(v, ob, qi)
			info.queue = qi
	elif selection.size() > 1:
		var counts := {}
		var owner := -1
		for id in selection:
			var v: EntityVisual = world.visuals.get(id)
			if v:
				counts[v.type] = counts.get(v.type, 0) + 1
				owner = v.owner_id
		var fac: String = factions[owner] if owner >= 0 else ""
		info.title = "%d selected" % selection.size()
		info.subtitle = ("P%d" % (owner + 1)) if owner >= 0 else ""
		info.color = Art.team_color(owner)
		var gs: Array = []
		for t in counts:
			gs.append({"type": t, "icon": "%s_%s" % [t, fac], "label": GameData.display_name(t, fac), "count": counts[t], "color": Art.team_color(owner).lightened(0.3)})
		info.groups = gs
	hud.watching = spectate
	hud.watch_hint.text = "Click a unit or building to see what it does   ·   %sTab: AI thinking   ·   F1: how it works" % (
		"" if driver.online else "C: follow the action   ·   F2: switch vision   ·   ")
	hud.set_selection(info)
	_update_command_card()

func _update_command_card() -> void:
	if GameData.is_v2():
		_update_command_card_v2()
		return
	var cmds: Array = []
	var title := "COMMANDS"
	var mine := _own_selected()
	var res: Dictionary = driver.obs_cache[local_player].get("resources", {}) if local_player >= 0 else {}
	var brass := int(res.get("brass", 0))
	var pop_left := int(res.get("pop_cap", 40)) - int(res.get("pop", 0))   # pop counts queued units too
	var fac: String = factions[local_player] if local_player >= 0 else ""
	if not mine.is_empty():
		var types := {}
		for id in mine:
			types[world.visuals[id].type] = true
		var kinds := {}
		for id in mine:
			kinds[world.visuals[id].kind] = true
		if kinds.has("unit"):
			cmds.append({"id": "attack_move", "label": "Attack-move", "hotkey": "A", "tooltip": "Move, engaging enemies on the way"})
			cmds.append({"id": "stop", "label": "Stop", "hotkey": "S"})
			if types.has("worker"):
				title = "WORKER"
				for b in ["barracks", "factory"]:
					var c := GameData.cost(b, fac)
					var req := GameData.requires(b)
					var ok := brass >= c and (req == "" or _has_own_building(req))
					cmds.append({"id": "build", "arg": b, "label": "%s\n%d◆" % [GameData.display_name(b, fac), c], "hotkey": "B" if b == "barracks" else "F", "enabled": ok,
						"tooltip": GameData.blurb(b) + ("" if req == "" else "  Requires: " + GameData.display_name(req, fac))})
			if types.has("infantry") and fac == "hackers":
				cmds.append({"id": "hijack", "label": "Hijack", "hotkey": "H", "tooltip": "Convert an enemy worker in range (long cooldown)"})
		if kinds.has("building"):
			title = "STRUCTURE"
			var btypes := {}
			for id in mine:
				if world.visuals[id].kind == "building" and float(world.visuals[id].data.get("progress", 1.0)) >= 1.0:
					btypes[world.visuals[id].type] = true
			for bt in btypes:
				for ut in GameData.trains(bt):
					var c := GameData.cost(ut, fac)
					var pop_full := pop_left < int(GameData.FALLBACK_UNITS.get(ut, {}).get("pop", 1))
					cmds.append({"id": "train", "arg": ut, "label": "%s\n%d◆" % [GameData.display_name(ut, fac), c], "hotkey": "Q", "enabled": brass >= c and not pop_full,
						"tooltip": ("Population cap reached" if pop_full else GameData.blurb(ut))})
			cmds.append({"id": "rally", "label": "Set rally", "hotkey": "R", "tooltip": "Right-click also sets rally"})
	var sig := str(cmds)
	if sig != _cmd_sig:
		_cmd_sig = sig
		if local_player >= 0:
			hud.card_side = factions[local_player]
			hud.card_color = Art.team_color(local_player)
		hud.set_commands(title, cmds)

func _has_own_building(t: String) -> bool:
	for id in world.visuals:
		var v: EntityVisual = world.visuals[id]
		if v.owner_id == local_player and v.type == t and float(v.data.get("progress", 1.0)) >= 1.0:
			return true
	return false

# ------------------------------------------------------------------ selection helpers
func _own_selected() -> Array:
	if local_player < 0:
		return []
	return selection.filter(func(id): return world.visuals.has(id) and world.visuals[id].owner_id == local_player)

func _own_units_selected(type: String = "") -> Array:
	return _own_selected().filter(func(id): return world.visuals[id].kind == "unit" and (type == "" or world.visuals[id].type == type))

func _has_own_units_selected() -> bool:
	return not _own_units_selected().is_empty()

func _set_selection(ids: Array, sound := true) -> void:
	selection = ids
	world.set_selected(ids)
	_cmd_sig = ""
	_update_selection_hud()
	if sound and not ids.is_empty():
		AudioManager.sfx("ack.select", -6.0)

func _selectable(id: int) -> bool:
	return world.visuals.has(id) and not world.visuals[id].last_known

func _select_click(id: int, additive: bool, double: bool) -> void:
	if not _selectable(id):
		_last_click_id = -1
		if not additive:
			_set_selection([], false)
		return
	var v: EntityVisual = world.visuals[id]
	double = double and id == _last_click_id   # a double-click is two clicks on the same thing
	_last_click_id = id
	if double and v.owner_id == local_player and v.kind != "mast":
		var r := get_viewport().get_visible_rect()
		var same := world.entities_in_rect(r).filter(func(i): return world.visuals[i].type == v.type and world.visuals[i].owner_id == local_player)
		_set_selection(same)
		return
	if additive and v.owner_id == local_player and v.owner_id >= 0 and v.kind != "mast":
		var s := selection.duplicate()
		if id in s:
			s.erase(id)
		else:
			s.append(id)
		_set_selection(s)
	else:
		_set_selection([id])

func _select_box(r: Rect2, additive: bool) -> void:
	var ids := world.entities_in_rect(r.abs())
	var owner := local_player if local_player >= 0 else (vision if vision >= 0 else 0)
	var units := ids.filter(func(i): return world.visuals[i].owner_id == owner and world.visuals[i].kind == "unit")
	if spectate:
		units = ids.filter(func(i): return world.visuals[i].kind == "unit")
	var pick := units
	if pick.is_empty():
		pick = ids.filter(func(i): return world.visuals[i].owner_id == owner and world.visuals[i].kind == "building")
	if additive:
		for i in selection:
			if not i in pick:
				pick.append(i)
	_set_selection(pick)

# ------------------------------------------------------------------ input
func _unhandled_input(event: InputEvent) -> void:
	if sim == null:
		return
	if _handover:
		if event is InputEventKey and event.pressed and not event.echo and (event as InputEventKey).keycode in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE]:
			_take_seat()
		return
	if event is InputEventMouseButton:
		_mouse_button(event)
	elif event is InputEventMouseMotion:
		if shift and not world.cam.edge_scroll and event.relative != Vector2.ZERO:
			world.cam.edge_scroll = get_viewport().get_visible_rect().grow(-world.cam.edge_margin).has_point(event.position)
		if _mouse_down:
			var mm := event as InputEventMouseMotion
			if not _dragging and mm.position.distance_to(_drag_start) > 6.0 and mode == "":
				_dragging = true
			if _dragging:
				hud.overlay.dragging = true
				hud.overlay.drag_rect = Rect2(_drag_start, mm.position - _drag_start)
	elif event is InputEventKey and event.pressed and not event.echo:
		_key(event)

func _mouse_button(mb: InputEventMouseButton) -> void:
	if mb.button_index == MOUSE_BUTTON_LEFT:
		if mb.pressed:
			if mode != "":
				_mode_click(mb.position, mb.shift_pressed)
				return
			_mouse_down = true
			_dragging = false
			_drag_start = mb.position
			# Pick from the player's picture now. Only release tells us whether this was a box.
			_pressed_id = world.entity_at_screen(mb.position)
			var now := Time.get_ticks_msec()
			_press_double = mb.double_click or now - _last_click < 300
			_last_click = now
		else:
			if not _mouse_down:
				return
			_mouse_down = false
			if _dragging:
				_last_click_id = -1
				_select_box(Rect2(_drag_start, mb.position - _drag_start), mb.shift_pressed)
			else:
				_select_click(_pressed_id, mb.shift_pressed, _press_double)
			_pressed_id = -1
			_dragging = false
			hud.overlay.dragging = false
	elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
		if mode != "":
			_cancel_mode()
			return
		_right_click(mb.position)

func _key(k: InputEventKey) -> void:
	var kc := k.keycode
	if kc == KEY_ESCAPE:
		if mode != "":
			_cancel_mode()
		elif not hud.close_modals():
			hud.toggle_menu()
		return
	if kc >= KEY_0 and kc <= KEY_9:
		var slot := kc - KEY_0
		if k.ctrl_pressed or k.meta_pressed:
			_set_group(slot)
		else:
			_recall_group(slot)
		return
	if GameData.is_v2() and _key_v2(kc):
		return
	match kc:
		KEY_F1: hud.toggle_help()
		KEY_F3: hud.toggle_debug()
		KEY_F4: pass_seat()
		KEY_F2:
			if driver.online:
				hud.alert("Online: you see what your side sees", Art.AMBER, 1.6)
			elif agent_lock >= 0:
				hud.alert("Vision is locked to your agent's side (P%d)" % (agent_lock + 1), Art.AMBER, 1.6)
			elif spectate and coached.size() == 1:
				hud.alert("Vision is locked to the coached side (P%d)" % (coached[0] + 1), Art.AMBER, 1.6)
			elif spectate and coached.size() > 1:
				_set_vision(coached[(coached.find(vision) + 1) % coached.size()])
			elif spectate and me >= 0 and has_allies():
				hud.alert("Your ally is still playing: you see what your side sees", Art.AMBER, 1.6)
			elif spectate:
				_set_vision(vision + 1 if vision < factions.size() - 1 else -1)
		KEY_ENTER, KEY_KP_ENTER:
			if spectate and not coached.is_empty():
				if phone_mode and phone_console != null:
					phone_console.focus_order()
				else:
					hud.thinking.focus_order()
		KEY_TAB: hud.toggle_thinking()
		KEY_C:
			if director and not driver.online and agent_lock < 0:   # online: no follow camera (it would show fogged fights)
				set_auto_cam(not auto_cam)
		KEY_P, KEY_PAUSE: _toggle_pause()
		KEY_EQUAL, KEY_PLUS, KEY_KP_ADD: _speed_step(1)
		KEY_MINUS, KEY_KP_SUBTRACT: _speed_step(-1)
		KEY_SPACE:
			if _last_alert_pos != null:
				look_at_tile(_last_alert_pos)
		KEY_HOME, KEY_BACKSPACE: _jump_hq()
		KEY_PERIOD: _idle_worker()
		KEY_A:
			if _has_own_units_selected():
				_enter_mode("attack_move")
		KEY_S:
			if _has_own_units_selected():
				_submit({"tool": "stop", "units": _own_units_selected()})
		KEY_H:
			if not _own_units_selected("infantry").is_empty() and local_player >= 0 and factions[local_player] == "hackers":
				_enter_mode("hijack")
		KEY_B:
			if not _own_units_selected("worker").is_empty():
				_enter_build("barracks")
		KEY_F:
			if not _own_units_selected("worker").is_empty():
				_enter_build("factory")
		KEY_Q: _train_selected()
		KEY_R:
			if _own_selected().any(func(i): return world.visuals[i].kind == "building"):
				_enter_mode("rally")

func _toggle_pause() -> void:
	if driver.online:
		hud.alert("Online matches can't be paused", Art.AMBER, 1.4)
		return
	driver.toggle_pause()

func _speed_step(dir: int) -> void:
	if driver.online:
		return
	var i := SPEEDS.find(driver.speed)
	if i == -1:
		i = 2
	i = clampi(i + dir, 0, SPEEDS.size() - 1)
	driver.set_speed(SPEEDS[i])
	hud.alert("Speed " + Hud._fmt_speed(SPEEDS[i]), Art.CYAN, 0.8)

func _on_hud_action(name: String, arg: Variant) -> void:
	match name:
		"speed_up": _speed_step(1)
		"speed_down": _speed_step(-1)
		"pause": _toggle_pause()
		"attack_move": _enter_mode("attack_move")
		"stop": _submit({"tool": "stop", "units": _own_units_selected()})
		"hijack": _enter_mode("hijack")
		"build": _enter_build(str(arg))
		"train": _train_selected(str(arg))
		"mech_weapon": _mech_cycle("weapon")     # mechs: cycle the design's weapon
		"mech_systems": _mech_cycle("system")    # mechs: cycle its systems
		"rally": _enter_mode("rally")
		"research": _research(str(arg))           # v2: arg "<building id>:<tech>"
		"sweep": _enter_mode("sweep")             # v2 Suits HQ
		"jam": _enter_mode("jam")                 # v2 Hackers tank (Overclock)
		"crash": _crash_airships()                # Hackers airship (docs/airships.md)
		"walk": _start_walk()                     # Caravan building (docs/caravan.md)
		"valve": _turn_valves()                   # docs/pressure.md
		"cancel":
			var b := _own_selected().filter(func(i): return world.visuals[i].kind == "building")
			if not b.is_empty():
				_submit({"tool": "cancel", "building": b[0], "index": int(arg)})
		"select_type":
			_set_selection(selection.filter(func(i): return world.visuals.has(i) and world.visuals[i].type == str(arg)))
		"surrender":
			_surrender()
		"quit_to_menu":
			driver.end_match()
			exit_requested.emit(true)
		"exit":
			driver.end_match()
			exit_requested.emit(false)
		"next_shift":
			var next := ShiftPanel.next_id(str(config.scenario.get("name", "")))
			if next != "":
				driver.end_match()
				rematch_requested.emit(ShiftPanel.config(ShiftPanel.path_for(next), hud.shift_favor))
		"next_match":                     # after a guided shift
			driver.end_match()
			if str(config.scenario.get("name", "")) == "falling_due":
				full_match_setup_requested.emit(factions[0])
			else:
				rematch_requested.emit(ShiftPanel.next_match(factions[0]))
		"rematch":
			driver.end_match()
			rematch_requested.emit(config)

# ------------------------------------------------------------------ modes
func _enter_mode(m: String) -> void:
	mode = m
	build_type = ""
	world.hide_ghost()
	_hide_rings()

func _enter_build(t: String) -> void:
	if local_player < 0:
		return
	if GameData.is_v2():
		var why := _build_block_reason(t)
		if why != "":
			hud.alert(why, Color(1, 0.35, 0.35), 2.0)
			AudioManager.ui("ui.error")
			return
	var c := GameData.cost(t, factions[local_player])
	var brass := int(driver.obs_cache[local_player].get("resources", {}).get("brass", 0))
	if brass < c:
		hud.alert("Not enough brass (%d needed)" % c, Color(1, 0.35, 0.35), 1.5)
		AudioManager.ui("ui.error")
		return
	mode = "build"
	build_type = t

func _cancel_mode() -> void:
	mode = ""
	build_type = ""
	world.hide_ghost()
	_hide_rings()

func _mode_hint() -> String:
	match mode:
		"attack_move": return "ATTACK-MOVE: left-click target"
		"hijack": return "HIJACK: click an enemy worker"
		"rally": return "RALLY: click ground or brass"
		"build":
			if local_player < 0:
				return ""
			if GameData.anchor_radius(build_type) > 0.0:   # v2 turret
				return "Place %s inside a ring: within %d tiles of your %s (Shift: keep placing)" % [GameData.display_name(build_type, factions[local_player]), int(_anchor_reach()), _anchor_names(build_type)]
			return "Place %s (Shift: keep placing)" % GameData.display_name(build_type, factions[local_player])
		"sweep": return "SWEEP: click the map or minimap (%d◆)" % _sweep_cost()
		"jam": return "JAM: click an enemy turret or HQ"
		"walk": return "WALK: click where %s settles. On its legs it does nothing else, and tank hunters hurt it most" % GameData.display_name(build_type, factions[local_player])
	return ""

func _ghost_tile(sp: Vector2) -> Variant:
	var t = world.cam.screen_to_tile(sp)
	if t == null:
		return null
	var fp := GameData.footprint(build_type)
	return Vector2i(int(floor(t.x - fp * 0.5 + 0.5)), int(floor(t.y - fp * 0.5 + 0.5)))

func _placement_ok(tile: Vector2i) -> bool:
	if local_player >= 0 and sim.has_method("placement_error"):
		return str(sim.placement_error(local_player, build_type, tile.x, tile.y)) == ""
	var fp := GameData.footprint(build_type)
	if tile.x < 0 or tile.y < 0 or tile.x + fp > world.W or tile.y + fp > world.H:
		return false
	for y in range(tile.y, tile.y + fp):
		for x in range(tile.x, tile.x + fp):
			if world.tile_blocked(x, y):
				return false
	var r := Rect2(Vector2(tile), Vector2(fp, fp))
	for id in world.visuals:
		var v: EntityVisual = world.visuals[id]
		if v.kind == "unit":
			continue
		var half := v.footprint * 0.5 if v.kind == "building" else 0.5
		var er := Rect2(Vector2(v.position.x - half, v.position.z - half), Vector2(half * 2, half * 2))
		if r.intersects(er):
			return false
	return true

const HOVER_EVERY := 100        # ms between two looks at what is under a mouse that rests: it takes the outline of every house
var _hover_at := Vector2.INF
var _hover_ms := 0

func _update_hover() -> void:
	var mp := get_viewport().get_mouse_position()
	if mode in ["build", "walk"]:
		world.hovered_id = -1
	elif mp != _hover_at or Time.get_ticks_msec() - _hover_ms >= HOVER_EVERY or (world.hovered_id >= 0 and not world.visuals.has(world.hovered_id)):
		_hover_at = mp
		_hover_ms = Time.get_ticks_msec()
		world.hovered_id = world.entity_at_screen(mp)
	var cur := "ui.cursor.default"
	match mode:
		"attack_move": cur = "ui.cursor.attack"
		"hijack": cur = "ui.cursor.ability"
		"build": cur = "ui.cursor.build"
		"rally", "walk": cur = "ui.cursor.move"
		"sweep", "jam": cur = "ui.cursor.ability"
		_:
			if world.hovered_id >= 0 and not _own_selected().is_empty():
				var hv: EntityVisual = world.visuals[world.hovered_id]
				if _is_enemy(world.hovered_id):
					cur = "ui.cursor.attack"
				elif hv.kind == "resource" and not _own_units_selected("worker").is_empty():
					cur = "ui.cursor.gather"
			elif world.hovered_id >= 0:
				cur = "ui.cursor.select"
	UiTheme.set_cursor(cur)
	if mode == "build":
		var gt = _ghost_tile(mp)
		if gt != null:
			world.show_ghost(build_type, gt, _placement_ok(gt), factions[local_player])
	elif mode == "walk":
		var gt = _ghost_tile(mp)
		if gt != null:
			world.show_ghost(build_type, gt, _settle_why(gt) == "", factions[local_player])
	if GameData.is_v2():
		_update_rings(mp)

func _mode_click(sp: Vector2, shift: bool) -> void:
	var t = world.cam.screen_to_tile(sp)
	var target := world.entity_at_screen(sp)
	match mode:
		"attack_move":
			var units := _own_units_selected()
			if target >= 0 and _is_enemy(target):
				_submit({"tool": "attack", "units": units, "target": target})
				_marker(world.visuals[target].position, Color(1, 0.3, 0.3))
			elif t != null:
				_submit({"tool": "attack_move", "units": units, "x": snappedf(t.x, 0.1), "y": snappedf(t.y, 0.1)})
				_marker(Vector3(t.x, 0, t.y), Color(1, 0.4, 0.3))
			AudioManager.sfx("ack.attack", -4.0)
		"hijack":
			var inf := _own_units_selected("infantry")
			if target >= 0 and _is_enemy(target) and world.visuals[target].type == "worker" and not inf.is_empty():
				_submit({"tool": "use_ability", "unit": _closest(inf, world.visuals[target].position), "ability": "hijack", "target": target})
			else:
				hud.alert("Hijack needs an enemy worker", Color(1, 0.35, 0.35), 1.5)
		"rally":
			if t != null:
				_rally(t, target)
		"sweep":
			if t != null:
				_sweep_at(t)
		"walk":
			var gt = _ghost_tile(sp)
			var b := _walker()
			if gt != null and b >= 0:
				var why := _settle_why(gt)
				if why != "":
					hud.alert("It cannot settle there: %s" % why, V2_RED, 1.8)
					AudioManager.ui("ui.error")
					return
				_submit({"tool": "use_ability", "unit": b, "ability": "walk", "x": gt.x, "y": gt.y})
				_marker(Vector3(gt.x + GameData.footprint(build_type) * 0.5, 0, gt.y + GameData.footprint(build_type) * 0.5), Art.AMBER)
		"jam":
			var tanks := _own_units_selected("tank")
			if target >= 0 and _is_enemy(target) and _jammable(world.visuals[target]) and not tanks.is_empty():
				_submit({"tool": "use_ability", "unit": _closest(tanks, world.visuals[target].position), "ability": "jam", "target": target})
				_marker(world.visuals[target].position, Art.LIME)
			else:
				hud.alert("Jam needs an enemy turret or HQ", Color(1, 0.35, 0.35), 1.5)
		"build":
			var gt = _ghost_tile(sp)
			var workers := _own_units_selected("worker")
			if gt != null and not workers.is_empty():
				if not _placement_ok(gt):
					hud.alert(_anchor_why(gt) if GameData.is_v2() else "Can't build there", Color(1, 0.35, 0.35), 1.6 if GameData.is_v2() else 1.2)
					AudioManager.ui("ui.error")
					return
				var fp := GameData.footprint(build_type)
				var w := _closest(workers, Vector3(gt.x + fp * 0.5, 0, gt.y + fp * 0.5))
				_submit({"tool": "build", "unit": w, "building": build_type, "x": gt.x, "y": gt.y})
				_marker(Vector3(gt.x + fp * 0.5, 0, gt.y + fp * 0.5), Art.AMBER)
				if shift:
					return
	_cancel_mode()

func _closest(ids: Array, p: Vector3) -> int:
	var best: int = ids[0]
	var bd := 1e9
	for id in ids:
		var d: float = world.visuals[id].position.distance_squared_to(p)
		if d < bd:
			bd = d
			best = id
	return best

func _is_enemy(id: int) -> bool:
	var v: EntityVisual = world.visuals.get(id)
	# a v2 Neon Mast held by the enemy is not a target: it is captured, never attacked
	return v != null and world.hostile(v.owner_id) and v.kind != "mast"

func _right_click(sp: Vector2) -> void:
	if local_player < 0:
		return
	var target := world.entity_at_screen(sp)
	var t = world.cam.screen_to_tile(sp)
	if target >= 0:
		var v: EntityVisual = world.visuals[target]
		var units := _own_units_selected()
		if _is_enemy(target) and not units.is_empty():
			_submit({"tool": "attack", "units": units, "target": target})
			_marker(v.position, Color(1, 0.3, 0.3))
			AudioManager.sfx("ack.attack", -4.0)
			return
		if GameData.is_v2() and v.kind == "building" and v.owner_id == local_player and float(v.data.get("progress", 1.0)) < 1.0:
			# v2: a worker resumes an own unfinished building (build of the same type at its top-left, free)
			var builders := _own_units_selected("worker")
			if not builders.is_empty():
				_submit({"tool": "build", "unit": _closest(builders, v.position), "building": v.type,
					"x": int(v.data.get("tx", 0)), "y": int(v.data.get("ty", 0))})
				_marker(v.position, Art.AMBER)
				return
		if GameData.pressure and v.owner_id == local_player and float(v.data.get("pressure", 0.0)) > 0.0:
			var crew := _own_units_selected("worker")   # one of them lets the steam off (docs/pressure.md)
			if not crew.is_empty():
				_submit({"tool": "use_ability", "unit": _closest(crew, v.position), "ability": "vent", "target": target})
				_marker(v.position, Art.AMBER)
				return
		if v.kind == "resource":
			var workers := _own_units_selected("worker")
			if not workers.is_empty():
				_submit({"tool": "gather", "units": workers, "node": target})
				_marker(v.position, Art.AMBER)
			var others := units.filter(func(i): return not i in workers)
			if not others.is_empty():
				_submit({"tool": "move", "units": others, "x": v.position.x, "y": v.position.z})
			if units.is_empty():
				_rally(Vector2(v.position.x, v.position.z), target)
			return
	if t != null:
		_command_ground(t)

func _command_ground(t: Vector2) -> void:
	if local_player < 0:
		return
	var units := _own_units_selected()
	if not units.is_empty():
		_submit({"tool": "move", "units": units, "x": snappedf(t.x, 0.1), "y": snappedf(t.y, 0.1)})
		_marker(Vector3(t.x, 0, t.y), Color(0.3, 1.0, 0.5))
		AudioManager.sfx("ack.move", -4.0)
	elif _own_selected().any(func(i): return world.visuals[i].kind == "building"):
		_rally(t, -1)

## New barracks/factory (human): rally a few tiles out toward the enemy HQ so trained units
## gather at a staging point in front of the base instead of idling in the doorway.
func _default_rally(id: int, type: String, pos: Vector2, owner: int = -2) -> void:
	if owner == -2:
		owner = local_player
	var trains_army := type in ["barracks", "factory"]
	if GameData.is_v2() and type == "lab" and owner >= 0:   # v2: the Suits R&D Floor trains drones
		trains_army = not GameData.trains(type, factions[owner]).is_empty()
	if id < 0 or _rally_set.has(id) or owner < 0 or local_player < 0 or not trains_army:
		return
	var enemy := Vector2(world.W * 0.5, world.H * 0.5)
	if not multi():
		enemy = start_of(1 - owner)
	else:   # the nearest enemy still in the match
		var foes: Array = range(factions.size()).filter(func(q): return team_of(q) != team_of(owner) and sim.out_since(q) < 0)
		foes.sort_custom(func(a, b): return start_of(a).distance_to(pos) < start_of(b).distance_to(pos))
		if not foes.is_empty():
			enemy = start_of(foes[0])
	var dir := (enemy - pos).normalized()
	if dir == Vector2.ZERO:
		dir = Vector2(1, 1).normalized()
	var fp := float(GameData.footprint(type))
	var t := pos
	for d in [fp * 0.5 + 3.5, fp * 0.5 + 2.5, fp * 0.5 + 4.5, fp * 0.5 + 1.8]:
		var c: Vector2 = pos + dir * d
		if c.x > 0.5 and c.y > 0.5 and c.x < world.W - 0.5 and c.y < world.H - 0.5 and not world.tile_blocked(int(c.x), int(c.y)):
			t = c
			break
	if t == pos:
		return
	var r := driver.submit_human(local_player, {"tool": "set_rally", "building": id, "x": snappedf(t.x, 0.1), "y": snappedf(t.y, 0.1)})
	if bool(r.get("ok", false)):
		world.vfx.click_marker(Vector3(t.x, 0, t.y), Color(0.3, 1.0, 0.5))

func _rally(t: Vector2, target: int) -> void:
	for id in _own_selected():
		if world.visuals[id].kind != "building":
			continue
		_rally_set[id] = true
		var cmd := {"tool": "set_rally", "building": id, "x": snappedf(t.x, 0.1), "y": snappedf(t.y, 0.1)}
		if target >= 0 and world.visuals.has(target) and world.visuals[target].kind == "resource":
			cmd.node = target
		_submit(cmd)
	_marker(Vector3(t.x, 0, t.y), Color(0.3, 1.0, 0.5))

func _train_selected(unit: String = "") -> void:
	var blds := _own_selected().filter(func(i): return world.visuals[i].kind == "building" and float(world.visuals[i].data.get("progress", 1.0)) >= 1.0)
	if blds.is_empty():
		return
	# pick the least-busy building that can train it
	var best := -1
	var best_q := 99
	var best_unit := unit
	for id in blds:
		var trains := GameData.trains(world.visuals[id].type, factions[local_player])
		if trains.is_empty():
			continue
		var u := unit if unit != "" else str(trains[0])
		if not u in trains:
			continue
		var q: Array = _own_building_obs(id).get("queue", [])
		if q.size() < best_q:
			best_q = q.size()
			best = id
			best_unit = u
	if best >= 0:
		var cmd := {"tool": "train", "building": best, "unit": best_unit, "count": 1}
		if GameData.is_mech(best_unit):
			cmd["loadout"] = _mech_design.duplicate()
		_submit(cmd)

## Mechs: "Lance + Plating" for a loadout.
func _mech_label(lo: Array) -> String:
	var ps := PackedStringArray()
	for p in lo:
		ps.append(str(MechParts.part(str(p)).get("name", str(p).capitalize())))
	return " + ".join(ps)

## Mechs: the next weapon, or the next system combination (none, one, two of a kind, one of each), for the design.
func _mech_cycle(slot: String) -> void:
	var weapons: Array = MechParts.parts_of("weapon")
	var systems: Array = MechParts.parts_of("system")
	var w: Array = _mech_design.filter(func(p): return weapons.has(p))
	var sy: Array = _mech_design.filter(func(p): return systems.has(p))
	if slot == "weapon" and not weapons.is_empty():
		var i := weapons.find(w[0]) if not w.is_empty() else -1
		w = [weapons[(i + 1) % weapons.size()]]
	elif slot == "system":
		var combos: Array = [[]]
		for a in systems.size():
			combos.append([systems[a]])
		var cap := int(MechParts.slots(str(MechParts.chassis_ids()[0])).get("system", 2))
		if cap >= 2:
			for a in systems.size():
				for b in range(a, systems.size()):
					combos.append([systems[a], systems[b]])
		var j := combos.find(sy)
		sy = combos[(j + 1) % combos.size()]
	_mech_design = MechParts.canon(w + sy)
	_cmd_sig = ""
	_update_command_card()

func _submit(cmd: Dictionary) -> void:
	if local_player < 0:
		return
	if cmd.has("units") and (cmd.units as Array).is_empty():
		return
	var r := driver.submit_human(local_player, cmd)
	if bool(r.get("ok", false)) and str(cmd.tool) == "train":
		AudioManager.ui("ui.click")

func _marker(p: Vector3, c: Color) -> void:
	world.vfx.click_marker(Vector3(p.x, 0, p.z), c)

# ------------------------------------------------------------------ groups & jumps
func _set_group(slot: int) -> void:
	var ids := _own_selected()
	if ids.is_empty():
		return
	groups[slot] = ids.duplicate()
	_submit({"tool": "group", "op": "set", "slot": slot, "units": ids})
	hud.alert("Group %d set (%d)" % [slot, ids.size()], Art.CYAN, 1.0)

func _recall_group(slot: int) -> void:
	var ids: Array = groups.get(slot, []).filter(func(i): return world.visuals.has(i))
	if ids.is_empty():
		return
	var now := Time.get_ticks_msec()
	if _last_group.slot == slot and now - int(_last_group.t) < 400:
		var c := Vector3.ZERO
		for i in ids:
			c += world.visuals[i].position
		c /= ids.size()
		look_at_tile(Vector2(c.x, c.z))
	_last_group = {"slot": slot, "t": now}
	_set_selection(ids)

# ------------------------------------------------------------------ camera
## Centre `tile` in the part of the screen the HUD leaves free (not under the bottom panels).
func look_at_tile(tile: Vector2, manual := true) -> void:
	world.cam.focus(tile)
	var view_size := get_viewport().get_visible_rect().size
	var center := view_size * 0.5
	var target := Vector2(590 if hud.thinking_visible() else 800, 340 if not is_shift() or config.scenario.name != "last_ferry" or tile.x < 18 else 450) * (view_size / Vector2(1600, 900))
	if phone_mode and phone_console != null:
		target = phone_console.camera_center()
	var a = world.cam.screen_to_tile(center)
	# Keep the landing and its approaching boat in sight when following the watch to the quay.
	var b = world.cam.screen_to_tile(target)
	if a != null and b != null:
		world.cam.focus(tile + (a as Vector2) - (b as Vector2))
	if manual and auto_cam:
		set_auto_cam(false)

func set_auto_cam(on: bool, announce := true) -> void:
	if director == null:
		return
	if on and (driver.online or agent_lock >= 0):
		return
	auto_cam = on
	world.cam.edge_scroll = not on and not phone_mode
	if on:
		director.setup(world, "follow")
		director.free_center = Vector2(590, 350)
		director.free_rect = Rect2(20, 50, 1150, 600)
	if announce:
		hud.alert("Camera: follow action" if on else "Camera: free  (C = follow action)", Art.CYAN, 1.4)
	_update_resources()

## Wheel while following: scale the follow-cam's framing instead of fighting it.
func _on_user_zoom(f: float) -> void:
	if auto_cam and director:
		director.zoom_bias = clampf(director.zoom_bias * f, 0.35, 3.5)

func _on_manual_cam() -> void:
	if auto_cam:
		set_auto_cam(false)

func _minimap_jump(t: Vector2) -> void:
	# a pending order (attack-move / rally) targets the minimap point instead of moving the camera
	if mode == "attack_move":
		var units := _own_units_selected()
		_submit({"tool": "attack_move", "units": units, "x": snappedf(t.x, 0.1), "y": snappedf(t.y, 0.1)})
		hud.minimap.ping(t, Color(1, 0.4, 0.3))
		AudioManager.sfx("ack.attack", -4.0)
		_cancel_mode()
		return
	if mode == "rally":
		_rally(t, -1)
		hud.minimap.ping(t, Color(0.3, 1.0, 0.5))
		_cancel_mode()
		return
	if mode == "sweep":   # v2: sweep anywhere on the map, minimap included
		_sweep_at(t)
		hud.minimap.ping(t, Art.team_color(local_player))
		_cancel_mode()
		return
	look_at_tile(t)

func _right_click_tile(t: Vector2) -> void:
	if mode != "":
		_cancel_mode()
	_command_ground(t)
	if local_player >= 0 and not _own_selected().is_empty():
		hud.minimap.ping(t, Color(0.3, 1.0, 0.5))

func _jump_hq() -> void:
	for id in world.visuals:
		var v: EntityVisual = world.visuals[id]
		if v.type == "hq" and (v.owner_id == local_player or (spectate and v.owner_id == maxi(vision, 0))):
			look_at_tile(Vector2(v.position.x, v.position.z))
			_set_selection([id])
			return

func _idle_worker() -> void:
	for id in world.visuals:
		var v: EntityVisual = world.visuals[id]
		if v.owner_id == local_player and v.type == "worker" and str(v.data.get("state", "")) == "idle":
			look_at_tile(Vector2(v.position.x, v.position.z))
			_set_selection([id])
			return
	hud.alert("No idle workers", Art.TEXT_DIM, 1.0)

# ------------------------------------------------------------------ hotseat (#20)
## Hide the screen and hand control to the other human. The match is paused until the
## next player takes the seat, so neither sees the other's view or loses time.
func pass_seat() -> void:
	if not hotseat or _handover != null or _ended:
		return
	_seat_cam[local_player] = [world.cam.position, world.cam._target_dist]
	_seat_groups[local_player] = groups
	_cancel_mode()
	selection = []
	_mouse_down = false
	_pressed_id = -1
	_last_click_id = -1
	_dragging = false
	hud.overlay.dragging = false
	_update_selection_hud()
	_handover_was_paused = driver.paused
	driver.paused = true
	var humans := _human_seats().filter(func(p): return not multi() or sim.out_since(p) < 0 or p == local_player)
	var nxt: int = humans[(humans.find(local_player) + 1) % humans.size()]
	if nxt == local_player:
		driver.paused = _handover_was_paused
		return
	var col := Art.team_color(nxt)
	_handover = CanvasLayer.new()
	_handover.layer = 30
	add_child(_handover)
	var bg := ColorRect.new()
	bg.color = Color(0.02, 0.02, 0.05)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_STOP
	bg.theme = UiTheme.get_theme()
	_handover.add_child(bg)
	var v := VBoxContainer.new()
	v.set_anchors_preset(Control.PRESET_CENTER)
	v.offset_left = -420
	v.offset_right = 420
	v.offset_top = -120
	v.offset_bottom = 120
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_theme_constant_override("separation", 18)
	bg.add_child(v)
	var t := UiTheme.neon_label("PLAYER %d · %s" % [nxt + 1, factions[nxt].to_upper()], 40, col)
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(t)
	var l := UiTheme.label("Player %d, look away: the match is paused.\nPlayer %d, take the seat and press Enter or click below." % [local_player + 1, nxt + 1], UiTheme.FS_BODY, Art.TEXT)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(l)
	var b := UiTheme.button("Take the seat ›", func(): _take_seat())
	b.custom_minimum_size = Vector2(260, 52)
	b.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	b.add_theme_font_size_override("font_size", UiTheme.FS_MENU_BUTTON)
	v.add_child(b)
	_handover.set_meta("next", nxt)

func _take_seat() -> void:
	if _handover == null:
		return
	var nxt: int = _handover.get_meta("next")
	_handover.queue_free()
	_handover = null
	local_player = nxt
	world.local_player = nxt
	hud.overlay.local_player = nxt
	AudioManager.faction = factions[nxt]
	groups = _seat_groups.get(nxt, {})
	if _seat_cam.has(nxt):
		world.cam.position = _seat_cam[nxt][0]
		world.cam._target_dist = _seat_cam[nxt][1]
	else:
		world.cam._target_dist = 21.0
		look_at_tile(start_of(nxt), false)
	_refresh_view()
	_update_resources()
	_update_selection_hud()
	driver.paused = _handover_was_paused
	hud.alert("P%d %s at the controls (F4 passes the seat)" % [nxt + 1, factions[nxt].capitalize()], Art.team_color(nxt), 2.5)

func handover_showing() -> bool:
	return _handover != null

# ------------------------------------------------------------------ ruleset v2 (docs/spec-v2.md)
## Everything below runs only when GameData.is_v2(). The command card reads the player's own
## observation (tech, available, resources, own buildings) so a disabled button can say why,
## and every action is one spec-v2 §8 tool command through MatchDriver.submit_human.
const V2_BUILD_KEYS := {"barracks": "B", "factory": "F", "depot": "E", "turret": "T", "lab": "L", "sensor": "N", "bastion": "G", "refinery": "Y", "lamp": "N"}
const V2_TRAIN_KEYS := ["Q", "V", "C"]
const V2_RED := Color(1, 0.35, 0.35)

var _rings_on := false

func _obs() -> Dictionary:
	return driver.obs_cache[local_player] if local_player >= 0 and local_player < driver.obs_cache.size() else {}

func _brass() -> int:
	return int(_obs().get("resources", {}).get("brass", 0))

func _secs(ticks: int) -> int:
	return int(ceil(float(ticks) / 20.0))

## A disabled entry's label shows `short` where the cost would be; its tooltip shows `long`.
func _cmd_label(name: String, block: Dictionary, normal: String) -> String:
	return "%s\n%s" % [name, str(block.get("short", normal)) if not block.is_empty() else normal]

func _update_command_card_v2() -> void:
	var cmds: Array = []
	var title := "COMMANDS"
	var mine := _own_selected()
	var fac: String = factions[local_player] if local_player >= 0 else ""
	if not mine.is_empty():
		var types := {}
		var kinds := {}
		for id in mine:
			types[world.visuals[id].type] = true
			kinds[world.visuals[id].kind] = true
		if kinds.has("unit"):
			cmds.append({"id": "attack_move", "label": "Attack-move", "hotkey": "A", "tooltip": "Move, engaging enemies on the way"})
			cmds.append({"id": "stop", "label": "Stop", "hotkey": "S"})
			if types.has("worker"):
				title = "WORKER"
				for b in GameData.buildable(fac):
					var bb := _build_block(b)
					cmds.append({"id": "build", "arg": b, "label": _cmd_label(GameData.display_name(b, fac), bb, "%d◆" % GameData.cost(b, fac)),
						"hotkey": V2_BUILD_KEYS.get(b, ""), "enabled": bb.is_empty(),
						"tooltip": GameData.blurb(b) + ("" if bb.is_empty() else "\n" + str(bb.long))})
			if types.has("infantry") and fac == "hackers":
				cmds.append({"id": "hijack", "label": "Hijack", "hotkey": "H", "tooltip": "Convert an enemy worker in range (long cooldown)"})
			if types.has("tank") and str(GameData.stat("tank", fac, "ability", "")) == "jam":
				var jb := _jam_block()
				cmds.append({"id": "jam", "label": _cmd_label("Jam", jb, "turret / HQ"), "hotkey": "J", "enabled": jb.is_empty(),
					"tooltip": "Jam an enemy turret or HQ: it can't fire for %d s (range %d tiles, %d s cooldown)." % [_secs(int(GameData.stat("tank", fac, "jam_ticks", 200))),
						int(GameData.stat("tank", fac, "ability_range", 7000)) / 1000, _secs(int(GameData.stat("tank", fac, "ability_cooldown", 900)))]
						+ ("" if jb.is_empty() else "\n" + str(jb.long))})
			if types.has("airship") and str(GameData.stat("airship", fac, "ability", "")) == "crash":
				cmds.append({"id": "crash", "label": "Let it fall", "hotkey": "J", "tooltip": "The crew jumps: it falls on what is right below, yours too"})
		if kinds.has("building"):
			title = "STRUCTURE"
			var seen := {}
			var rally := false
			for id in mine:
				var v: EntityVisual = world.visuals[id]
				if v.kind != "building" or float(v.data.get("progress", 1.0)) < 1.0 or seen.has(v.type):
					continue
				seen[v.type] = true
				var tl: Array = GameData.trains(v.type, fac)
				rally = rally or not tl.is_empty()
				for i in tl.size():
					var ut := str(tl[i])
					var tb := _train_block(ut, id)
					if GameData.is_mech(ut):
						_mech_cmds(cmds, ut, fac, tb)
						continue
					cmds.append({"id": "train", "arg": ut, "label": _cmd_label(GameData.display_name(ut, fac), tb, "%d◆" % GameData.cost(ut, fac)),
						"hotkey": V2_TRAIN_KEYS[i] if i < V2_TRAIN_KEYS.size() else "", "enabled": tb.is_empty(),
						"tooltip": GameData.blurb(ut) + ("" if tb.is_empty() else "\n" + str(tb.long))})
				if str(GameData.stat(v.type, fac, "ability", "")) == "walk":
					cmds.append({"id": "walk", "label": "Walk", "hotkey": "J", "tooltip": "It gets up and walks through the streets to where you click. On its legs it does nothing else, and tank hunters hurt it most."})
				if v.type == "hq" and str(GameData.stat("hq", fac, "ability", "")) == "sweep":
					var sb := _sweep_block(id)
					cmds.append({"id": "sweep", "label": _cmd_label("Sweep", sb, "%d◆" % _sweep_cost()), "hotkey": "X", "enabled": sb.is_empty(),
						"tooltip": "Reveal a %d-tile circle anywhere on the map for %d s (%d brass, %d s cooldown). Click the map or the minimap." % [int(_sweep_radius()),
							_secs(int(GameData.stat("hq", fac, "sweep_ticks", 160))), _sweep_cost(), _secs(int(GameData.stat("hq", fac, "ability_cooldown", 900)))]
							+ ("" if sb.is_empty() else "\n" + str(sb.long))})
				for t in GameData.researches(v.type, fac):
					var rb := _research_block(str(t), id)
					var td := GameData.tech(str(t))
					var tip := GameData.tech_summary(str(t), fac) + "  (%d brass, %d s)" % [int(td.get("cost", 0)), _secs(int(td.get("ticks", 0)))]
					if bool(td.get("doctrine", false)):
						tip = "DOCTRINE: one per game; choosing it locks the other.\n" + tip
					cmds.append({"id": "research", "arg": "%d:%s" % [id, t], "label": _cmd_label(GameData.tech_name(str(t)), rb, "%d◆" % int(td.get("cost", 0))),
						"hotkey": "", "enabled": rb.is_empty(), "tooltip": tip + ("" if rb.is_empty() else "\n" + str(rb.long))})
			if rally:
				cmds.append({"id": "rally", "label": "Set rally", "hotkey": "R", "tooltip": "Right-click also sets rally"})
		var vs := _valved_selected()
		if not vs.is_empty():
			var shut := _valves_to_open(vs)
			var still := vs.all(func(i): return bool(world.visuals[i].data.get("burst", false)))
			cmds.append({"id": "valve", "label": "Valve\nburst" if still else ("Open valve\n+33% speed" if not shut.is_empty() else "Shut valve\nlet it cool"), "hotkey": "O", "enabled": not still,
				"tooltip": "Open, it works or fires a third faster and its pressure climbs. From %d%% it may burst: it loses a quarter of its strength, hurts what is beside it and stands still for %d s. A worker sent to it (right-click) lets the steam off." % [
					GameData.pressure_red(), _secs(GameData.pressure_rule("still_ticks"))]})
	var sig := str(cmds)
	if sig != _cmd_sig:
		_cmd_sig = sig
		if local_player >= 0:
			hud.card_side = factions[local_player]
			hud.card_color = Art.team_color(local_player)
		hud.set_commands(title, cmds)

## Mechs (docs/mechs.md): the factory's Mech button (trains the current design) and the two buttons that change it.
func _mech_cmds(cmds: Array, ut: String, fac: String, tb: Dictionary) -> void:
	var c := GameData.mech_cost(ut, fac, _mech_design)
	cmds.append({"id": "train", "arg": ut, "label": _cmd_label(GameData.display_name(ut, fac), tb, "%d◆" % c), "hotkey": "", "enabled": tb.is_empty(),
		"tooltip": "%s: %s.\n%s" % [GameData.display_name(ut, fac), _mech_label(_mech_design), GameData.blurb(ut)] + ("" if tb.is_empty() else "\n" + str(tb.long))})
	var weapons: Array = MechParts.parts_of("weapon")
	var systems: Array = MechParts.parts_of("system")
	var w: Array = _mech_design.filter(func(p): return weapons.has(p))
	var sy: Array = _mech_design.filter(func(p): return systems.has(p))
	cmds.append({"id": "mech_weapon", "label": "Weapon\n%s" % ("/".join(PackedStringArray(w)) if not w.is_empty() else "none"), "hotkey": "",
		"tooltip": "Change the mech's weapon: %s" % ", ".join(PackedStringArray(weapons))})
	cmds.append({"id": "mech_systems", "label": "Systems\n%s" % ("+".join(PackedStringArray(sy)) if not sy.is_empty() else "none"), "hotkey": "",
		"tooltip": "Change the mech's systems (up to two, repeats allowed): %s" % ", ".join(PackedStringArray(systems))})

func _count_own(type: String) -> int:
	var n := 0
	for id in world.visuals:
		var v: EntityVisual = world.visuals[id]
		if v.owner_id == local_player and v.kind == "building" and v.type == type:
			n += 1
	return n

## Why the worker can't start `b` now ({} when it can): requirement, max_count, brass.
func _build_block(b: String) -> Dictionary:
	if local_player < 0:
		return {"short": "", "long": ""}
	if b in GameData.Decoys.TYPES and _count_own("decoy_tank") + _count_own("decoy_factory") >= GameData.Decoys.LIMIT:
		return {"short": "max 6", "long": "Six decoys already standing or under construction"}
	var fac: String = factions[local_player]
	if not GameData.faction_has(b, fac):
		return {"short": "n/a", "long": "%s can't build this" % fac.capitalize()}
	var req := GameData.requires(b)
	if req != "" and not _has_own_building(req):
		return {"short": "needs " + GameData.display_name(req, fac), "long": "Requires a finished %s" % GameData.display_name(req, fac)}
	var mc := GameData.max_count(b)
	if mc > 0 and _count_own(b) >= mc:
		return {"short": "max %d" % mc, "long": "Limit reached: at most %d at a time" % mc}
	var c := GameData.cost(b, fac)
	if _brass() < c:
		return {"short": "%d◆" % c, "long": "Not enough brass (%d needed)" % c}
	return {}

func _build_block_reason(b: String) -> String:
	return str(_build_block(b).get("long", ""))

## Why `bid` can't train `ut` now: tech, queue, population, brass.
func _train_block(ut: String, bid: int) -> Dictionary:
	var fac: String = factions[local_player]
	var o := _obs()
	var rt := GameData.unit_requires_tech(ut, fac)
	if rt != "" and not rt in o.get("tech", {}).get("done", []):
		return {"short": "needs " + GameData.tech_name(rt), "long": "Research %s at your %s first" % [GameData.tech_name(rt), GameData.display_name("lab", fac)]}
	var rb := GameData.unit_requires_building(ut, fac)
	if rb != "" and not _has_own_building(rb):
		return {"short": "needs " + GameData.display_name(rb, fac), "long": "Requires a finished %s" % GameData.display_name(rb, fac)}
	var mq := int(GameData.rules().get("max_queue", 5))
	if (_own_building_obs(bid).get("queue", []) as Array).size() >= mq:
		return {"short": "queue full", "long": "Queue is full (%d)" % mq}
	var res: Dictionary = o.get("resources", {})
	var pop := int(res.get("pop", 0))
	var cap := int(res.get("pop_cap", 0))
	var pmax := int(res.get("pop_max", GameData.pop_max()))
	if pop + GameData.pop(ut, fac) > cap:
		if cap >= pmax:
			return {"short": "pop max", "long": "Population is at the %d maximum" % pmax}
		return {"short": "pop %d/%d" % [pop, cap], "long": "Population %d/%d: finish a %s (+%d, max %d)" % [pop, cap, GameData.display_name(GameData.supply_type(fac), fac),
			int(GameData.stat(GameData.supply_type(fac), fac, "pop_provided", 10)), pmax]}
	var most: int = int(GameData.stat(ut, fac, "max_count", 0)) if ut != "crawler" else int(load("res://sim/breakers.gd").most(pmax, GameData.sides_version))
	if most > 0 and world.visuals.values().filter(func(v): return v.owner_id == local_player and v.type == ut).size() >= most:
		return {"short": "max %d" % most, "long": "At most %d at a time" % most}
	var c := GameData.mech_cost(ut, fac, _mech_design)
	if int(res.get("brass", 0)) < c:
		return {"short": "%d◆" % c, "long": "Not enough brass (%d needed)" % c}
	return {}

## Why `bid` can't start tech `t` now: done, running, doctrine taken, lab busy, brass.
func _research_block(t: String, bid: int) -> Dictionary:
	var fac: String = factions[local_player]
	var tech: Dictionary = _obs().get("tech", {})
	if t in tech.get("done", []):
		return {"short": "✓ done", "long": "Researched"}
	for r in tech.get("researching", []):
		if r is Dictionary and str(r.get("tech", "")) == t:
			var total := maxi(1, int(GameData.tech(t).get("ticks", 1)))
			return {"short": "%d%%" % int(100.0 * (1.0 - float(r.get("left_ticks", 0)) / total)), "long": "Researching: %d s left" % _secs(int(r.get("left_ticks", 0)))}
	var td := GameData.tech(t)
	var doc: Variant = tech.get("doctrine")
	if bool(td.get("doctrine", false)) and doc != null and str(doc) != "" and str(doc) != t:
		return {"short": "locked", "long": "Doctrine already chosen: %s (one per game; cancel it while it researches to switch)" % GameData.tech_name(str(doc))}
	var busy: Variant = _own_building_obs(bid).get("researching")
	if busy is Dictionary:
		return {"short": "lab busy", "long": "This %s is researching %s: wait, or cancel it in the queue" % [GameData.display_name("lab", fac), GameData.tech_name(str(busy.get("tech", "")))]}
	var c := int(td.get("cost", 0))
	if _brass() < c:
		return {"short": "%d◆" % c, "long": "Not enough brass (%d needed)" % c}
	return {}

func _sweep_cost() -> int:
	var fac: String = factions[local_player] if local_player >= 0 else "suits"
	return int(GameData.stat("hq", fac, "ability_cost", 50))

func _sweep_radius() -> float:
	var fac: String = factions[local_player] if local_player >= 0 else "suits"
	return float(GameData.stat("hq", fac, "sweep_radius", 10000)) / 1000.0

func _sweep_block(hq_id: int) -> Dictionary:
	var rdy := int(_own_building_obs(hq_id).get("ability_ready_in", 0))
	if rdy > 0:
		return {"short": "%d s" % _secs(rdy), "long": "Sweep recharging: ready in %d s" % _secs(rdy)}
	if _brass() < _sweep_cost():
		return {"short": "%d◆" % _sweep_cost(), "long": "Not enough brass (%d needed)" % _sweep_cost()}
	return {}

func _own_hq() -> int:
	for id in _own_selected():
		if world.visuals[id].type == "hq":
			return id
	for id in world.visuals:
		var v: EntityVisual = world.visuals[id]
		if v.owner_id == local_player and v.type == "hq" and v.kind == "building":
			return id
	return -1

func _jam_block() -> Dictionary:
	var fac: String = factions[local_player]
	var o := _obs()
	var req := str(GameData.stat("tank", fac, "ability_requires_tech", ""))
	if req != "" and not req in o.get("tech", {}).get("done", []):
		return {"short": "needs " + GameData.tech_name(req), "long": "Research %s (doctrine) at your %s to unlock JAM" % [GameData.tech_name(req), GameData.display_name("lab", fac)]}
	# cooldown: only known while the observation lists tanks one by one (not grouped)
	var tanks := _own_units_selected("tank")
	var best := -1
	for u in o.get("own", {}).get("units", []):
		if u is Dictionary and u.has("id") and int(u.id) in tanks and u.has("ability_ready_in"):
			best = int(u.ability_ready_in) if best < 0 else mini(best, int(u.ability_ready_in))
	if best > 0:
		return {"short": "%d s" % _secs(best), "long": "Jam recharging: ready in %d s" % _secs(best)}
	return {}

## Jam targets: an enemy building that fires (HQ, turret).
func _jammable(v: EntityVisual) -> bool:
	return v != null and v.kind == "building" and int(GameData.stat(v.type, v.faction, "dmg", 0)) > 0

func _sweep_at(t: Vector2) -> void:
	var hq := _own_hq()
	if hq < 0:
		return
	var x := snappedf(clampf(t.x, 0.0, world.W - 0.1), 0.1)
	var y := snappedf(clampf(t.y, 0.0, world.H - 0.1), 0.1)
	_submit({"tool": "use_ability", "unit": hq, "ability": "sweep", "x": x, "y": y})
	_marker(Vector3(x, 0, y), Art.team_color(local_player))

func _research(arg: String) -> void:
	var p := arg.split(":")
	if p.size() != 2:
		return
	_submit({"tool": "research", "building": int(p[0]), "tech": p[1]})

## What the panel says of a machine's pressure; whether its valve is open is told of friends only.
func _pressure_line(v: EntityVisual) -> Dictionary:
	if bool(v.data.get("burst", false)):
		return {"text": "Burst: it stands still", "color": V2_RED}
	var hot := int(float(v.data.get("pressure", 0.0)))
	var t := "Pressure %d%%" % hot
	if spectate or not world.hostile(v.owner_id):
		t += ", valve %s" % ("open" if bool(v.data.valve) else "shut")
	return {"text": t, "color": V2_RED if hot >= GameData.pressure_red() else Art.AMBER}

## Own finished machines in the selection that have a valve (docs/pressure.md).
func _valved_selected() -> Array:
	if not GameData.pressure:
		return []
	return _own_selected().filter(func(i): return world.visuals[i].data.has("valve") and float(world.visuals[i].data.get("progress", 1.0)) >= 1.0)

func _valves_to_open(ids: Array) -> Array:
	return ids.filter(func(i): return not bool(world.visuals[i].data.valve) and not bool(world.visuals[i].data.get("burst", false)))

## Opens what is shut; when all are open, shuts them.
func _turn_valves() -> void:
	var ids := _valved_selected()
	var shut := _valves_to_open(ids)
	for id in (shut if not shut.is_empty() else ids):
		_submit({"tool": "use_ability", "unit": id, "ability": "open_valve" if not shut.is_empty() else "close_valve"})

## v2 hotkeys: E depot, T turret, L lab, N sensor, G bastion, Y refinery, V second unit, C third unit, X sweep, J jam, O valve.
## B / F / Q / R / H / A / S keep their v1 meaning (handled by _key). True when handled.
func _key_v2(kc: int) -> bool:
	if local_player < 0:
		return false
	var fac: String = factions[local_player]
	match kc:
		KEY_E, KEY_T, KEY_L, KEY_N, KEY_G, KEY_Y:
			var b: String = {KEY_E: "depot", KEY_T: "turret", KEY_L: "lab", KEY_N: "sensor", KEY_G: "bastion", KEY_Y: "refinery"}[kc]
			if b == "sensor" and not b in GameData.buildable(fac):   # N: the small thing a side has
				b = "lamp"
			if b in GameData.buildable(fac) and not _own_units_selected("worker").is_empty():
				_enter_build(b)
			return true
		KEY_V, KEY_C:   # the second and the third unit a building trains (V2_TRAIN_KEYS)
			var nth := 1 if kc == KEY_V else 2
			for id in _own_selected():
				var v: EntityVisual = world.visuals[id]
				var tl: Array = GameData.trains(v.type, fac)
				if v.kind == "building" and tl.size() > nth:
					_train_selected(str(tl[nth]))
					return true
			return kc == KEY_V   # with nothing to train, C is the camera's key
		KEY_O:
			if _valved_selected().is_empty():
				return false
			_turn_valves()
			return true
		KEY_X:
			if str(GameData.stat("hq", fac, "ability", "")) != "sweep":
				return false
			var hq := _own_hq()
			var sb := _sweep_block(hq) if hq >= 0 else {"long": "No HQ"}
			if not sb.is_empty():
				hud.alert(str(sb.long), V2_RED, 1.6)
				AudioManager.ui("ui.error")
			else:
				_enter_mode("sweep")
			return true
		KEY_J:
			if _walker() >= 0:
				_start_walk()
				return true
			if not _own_units_selected("airship").is_empty() and str(GameData.stat("airship", fac, "ability", "")) == "crash":
				_crash_airships()
				return true
			if _own_units_selected("tank").is_empty() or str(GameData.stat("tank", fac, "ability", "")) != "jam":
				return false
			var jb := _jam_block()
			if not jb.is_empty():
				hud.alert(str(jb.long), V2_RED, 1.6)
				AudioManager.ui("ui.error")
			else:
				_enter_mode("jam")
			return true
	return false

## The first selected building of ours that can walk, -1 when there is none (docs/caravan.md).
func _walker() -> int:
	for id in _own_selected():
		var v: EntityVisual = world.visuals[id]
		if v.kind == "building" and float(v.data.get("progress", 1.0)) >= 1.0 and str(GameData.stat(v.type, factions[local_player], "ability", "")) == "walk":
			return id
	return -1

func _start_walk() -> void:
	var b := _walker()
	if b < 0:
		return
	var wait := int(_own_building_obs(b).get("ability_ready_in", 0))
	if wait > 0 and not bool(world.visuals[b].data.get("walking", false)):
		hud.alert("It has just settled: ready in %d s" % _secs(wait), V2_RED, 1.6)
		AudioManager.ui("ui.error")
		return
	_enter_mode("walk")
	build_type = world.visuals[b].type

## Why the building that is about to walk cannot settle at tile `gt`, "" when it can.
func _settle_why(gt: Vector2i) -> String:
	var b := _walker()
	return str(sim._walk_error(local_player, sim.ents[b], gt.x, gt.y)) if b >= 0 and sim.ents.has(b) else "nothing to send"

func _crash_airships() -> void:
	for id in _own_units_selected("airship"):
		_submit({"tool": "use_ability", "unit": id, "ability": "crash"})

## Turret anchor rings while placing (lime = this spot is inside), sweep circle under the cursor.
func _update_rings(mp: Vector2) -> void:
	var rings: Array = []
	if mode == "build" and local_player >= 0 and GameData.anchor_radius(build_type) > 0.0:
		var r := _anchor_reach()
		var at := GameData.anchor_types(build_type, factions[local_player])
		var gt = _ghost_tile(mp)
		var gc := Vector2(-1e6, -1e6)
		if gt != null:
			gc = Vector2(gt) + Vector2.ONE * GameData.footprint(build_type) * 0.5
		var tc := Art.team_color(local_player)
		for id in world.visuals:
			var v: EntityVisual = world.visuals[id]
			if v.owner_id == local_player and v.type in at and float(v.data.get("progress", 1.0)) >= 1.0 and bool(v.data.get("lit", true)):
				var c := Vector2(v.position.x, v.position.z)
				rings.append([c, r, Color(0.55, 1.0, 0.25, 0.7) if c.distance_to(gc) <= r else Color(tc.r, tc.g, tc.b, 0.35)])
	elif mode == "sweep":
		var t = world.cam.screen_to_tile(mp)
		if t != null:
			var tc := Art.team_color(local_player)
			rings.append([t, _sweep_radius(), Color(tc.r, tc.g, tc.b, 0.6)])
	if rings.is_empty():
		_hide_rings()
	else:
		world.show_rings(rings)
		_rings_on = true

## How far from its anchor the building being placed may stand (tiles): for a lamp the sim knows, research changes it.
func _anchor_reach() -> float:
	if build_type == "lamp" and local_player >= 0 and sim.has_method("_lamp_reach"):
		return sim._lamp_reach(local_player) / 1000.0
	return GameData.anchor_radius(build_type)

## "HQ or a depot" / "depot": the building types a v2 building is anchored to, for hints.
func _anchor_names(type: String) -> String:
	var names: Array = []
	for t in GameData.anchor_types(type, factions[local_player] if local_player >= 0 else ""):
		names.append("HQ" if str(t) == "hq" else str(t))
	return " or a ".join(names)

## v2: why a refused spot was refused when it is the turret anchor rule, else the v1 text.
func _anchor_why(gt: Vector2i) -> String:
	var r := _anchor_reach()
	if r <= 0.0 or local_player < 0:
		return "Can't build there"
	var gc := Vector2(gt) + Vector2.ONE * GameData.footprint(build_type) * 0.5
	var at := GameData.anchor_types(build_type, factions[local_player])
	for id in world.visuals:
		var v: EntityVisual = world.visuals[id]
		if v.owner_id == local_player and v.type in at and float(v.data.get("progress", 1.0)) >= 1.0:
			if Vector2(v.position.x, v.position.z).distance_to(gc) <= r:
				return "Can't build there"
	return "Too far: a %s must be within %d tiles of your %s" % [GameData.display_name(build_type, factions[local_player]), int(r), _anchor_names(build_type)]

func _hide_rings() -> void:
	if _rings_on:
		world.hide_rings()
		_rings_on = false

## Training queue with the research in front: cancel index 0 stops research (spec-v2 §8), so
## while a lab researches, its first training slot can't be cancelled from here.
func _queue_v2(v: EntityVisual, ob: Dictionary, qi: Array) -> Array:
	var r: Variant = ob.get("researching")
	if not (r is Dictionary):
		return qi
	var t := str(r.get("tech", ""))
	var total := maxi(1, int(GameData.tech(t).get("ticks", 1)))
	var out: Array = [{"label": "Research: " + GameData.tech_name(t), "frac": clampf(1.0 - float(r.get("left_ticks", 0)) / total, 0.0, 1.0),
		"cancel": 0, "show_frac": true, "tooltip": "Click to cancel the research (refund)", "enabled": v.owner_id == local_player}]
	for i in qi.size():
		var e: Dictionary = qi[i].duplicate()
		e["cancel"] = i
		e["show_frac"] = i == 0
		e["enabled"] = i > 0 and v.owner_id == local_player
		if i == 0:
			e["tooltip"] = "Can't cancel while research runs (cancel stops the research first)"
		out.append(e)
	return out

## Selection panel lines for a Neon Mast.
func _mast_lines(v: EntityVisual) -> Array:
	var mr := GameData.mast_rules()
	var out: Array = [intent.mast_text(v)]
	out.append({"text": "Army units within %d tiles capture it in %d s. Held: +%d brass every %d s, %d-tile vision." % [
		int(mr.get("capture_radius", 3000)) / 1000, _secs(int(mr.get("capture_ticks", 300))), int(mr.get("income", 5)),
		_secs(int(mr.get("income_ticks", 100))), int(mr.get("vision", 6000)) / 1000], "color": Art.TEXT_DIM})
	var hold := mast_hold_text()
	if hold != "":
		out.append({"text": hold, "color": Art.TEXT})
	return out

## "Mast victory: hold 3 of 4 for 03:00 (you 00:42, enemy 00:00)" from the observation.
func mast_hold_text() -> String:
	var p := local_player if local_player >= 0 else 0
	var o: Dictionary = driver.obs_cache[p] if p < driver.obs_cache.size() else {}
	var mh: Dictionary = o.get("mast_hold", {}) if o.get("mast_hold") is Dictionary else {}
	var need := int(mh.get("need", 0))
	if need <= 0:
		return ""
	var n := (o.get("masts", []) as Array).size()
	var a := ("P%d" % (p + 1)) if spectate else "you"
	var b := ("P%d" % (2 - p)) if spectate else "enemy"
	if multi():
		var lead := GoalStrip.mast_lead(o)
		return "Mast victory: hold %d of %d for %s (%s)" % [int(mh.get("majority", 0)), n, _clock(need),
			"nobody holds that many" if lead.is_empty() else "%s has held them for %s" % [str(lead.who), _clock(int(lead.hold))]]
	return "Mast victory: hold %d of %d for %s (%s %s, %s %s)" % [int(mh.get("majority", 0)), n, _clock(need), a, _clock(int(mh.get("you", 0))), b, _clock(int(mh.get("enemy", 0)))]

## Spectators and the sweeping player hear a sweep; the swept side does not.
func _audible(evs: Array) -> Array:
	if spectate:
		return evs
	return evs.filter(func(ev): return not (str(ev.get("type", "")) == "sweep" and int(ev.get("owner", -1)) != local_player))

## Toasts for v2 events: research (owner only), mast captures (public), jams on your buildings.
func _on_events_v2(evs: Array) -> void:
	for ev in evs:
		var owner := int(ev.get("owner", -1))
		var pos := Vector2(float(ev.get("x", 0)), float(ev.get("y", 0)))
		match str(ev.get("type", "")):
			"research_done":
				if owner == local_player or spectate:
					var who := ("P%d " % (owner + 1)) if spectate else ""
					hud.alert("%s%s researched" % [who, GameData.tech_name(str(ev.get("tech", "")))], Art.VIOLET.lightened(0.35), 2.5)
					if owner == local_player:
						AudioManager.ui("ui.confirm")
			"mast_capture":
				if owner < 0:
					continue
				var txt := ("P%d captured a Neon Mast" % (owner + 1)) if spectate or hotseat else ("Neon Mast captured!" if owner == local_player else "The enemy captured a Neon Mast")
				if multi() and owner != local_player:
					txt = "P%d %s took a Neon Mast" % [owner + 1, seat_name(owner)]
				hud.alert(txt, Art.team_color(owner) if (spectate or not world.hostile(owner)) else V2_RED, 2.5)
				hud.minimap.ping(pos, Art.team_color(owner))
			"jam":
				var tv: EntityVisual = world.visuals.get(int(ev.get("to", -1)))
				if spectate:
					continue
				if tv and tv.owner_id == local_player:
					hud.alert("%s jammed: it can't fire!" % GameData.display_name(tv.type, factions[local_player]), V2_RED, 2.5)
					hud.minimap.ping(Vector2(tv.position.x, tv.position.z), V2_RED)
				elif owner == local_player:
					hud.alert("Target jammed", Art.LIME, 1.5)
			"sweep":
				if owner == local_player and not spectate:
					hud.minimap.ping(pos, Art.team_color(owner))
			"ignite":
				var mine := not spectate and owner == local_player
				hud.alert("%s is on fire and will fall: choose where!" % GameData.display_name("airship", factions[owner]) if mine else
					"%s%s is on fire!" % [("P%d " % (owner + 1)) if spectate or multi() else "Enemy ", GameData.display_name("airship", factions[owner])],
					V2_RED if mine else Art.AMBER, 3.0)
				hud.minimap.ping(pos, V2_RED if mine else Art.AMBER)
			"crash":
				hud.minimap.ping(pos, V2_RED)
			"lamp":   # docs/lamplighters.md: one that goes out means the chain is cut somewhere behind it
				if owner == local_player and not spectate and not bool(ev.get("on", true)):
					hud.alert("Your chain is cut: lamps beyond it are dark", V2_RED, 2.5)
					hud.minimap.ping(pos, V2_RED)
			"red", "burst":   # docs/pressure.md
				var nm := GameData.display_name(str(ev.get("unit_type", "")), factions[owner])
				var burst := str(ev.type) == "burst"
				if spectate:
					if burst:
						hud.alert("P%d %s burst!" % [owner + 1, nm], Art.AMBER, 2.2)
						hud.minimap.ping(pos, Art.AMBER)
				elif owner == local_player:
					hud.alert("%s burst: it stands still for %d s" % [nm, _secs(GameData.pressure_rule("still_ticks"))] if burst else "%s in the red: shut its valve or it bursts" % nm,
						V2_RED if burst else Art.AMBER, 2.5)
					hud.minimap.ping(pos, V2_RED if burst else Art.AMBER)
			"seat_out":
				_seat_out(owner, str(ev.get("reason", "")))
			"train_failed", "build_failed":
				# friction (docs/friction.md): the affected side sees what it lost and what came back
				if owner != local_player and not spectate:
					continue
				var nm := GameData.display_name(str(ev.get("unit_type", "")), factions[owner])
				var what := "lost in production" if str(ev.type) == "train_failed" else "site failed to complete"
				hud.alert("%s%s %s (+%d brass back)" % [("P%d " % (owner + 1)) if spectate else "", nm, what,
					int(ev.get("refund", 0))], V2_RED, 2.8)
				hud.minimap.ping(pos, V2_RED)
				if owner == local_player:
					AudioManager.ui("ui.error")
			"wear":
				if owner == local_player and not spectate:
					hud.alert("%s wore down (-%d hp)" % [GameData.display_name(str(ev.get("unit_type", "")), factions[owner]),
						int(ev.get("damage", 0))], Art.AMBER, 1.8)
			"order_late":
				if owner == local_player and not spectate:
					hud.alert("Order delayed (friction)", Art.AMBER, 1.2)
