class_name Sim
extends RefCounted
## Neon Brass deterministic simulation core (docs/spec.md §1-§5, §9; details in docs/sim.md).
##
## Rules of the road inside this file:
##  * integer math only for state (positions in milli-tiles, 1 tile = 1000);
##  * entities are processed in ascending id order; ids are never reused;
##  * the only randomness is `rng`, advanced only inside step();
##  * no Node / SceneTree dependencies.

const Pathfinder := preload("res://sim/pathfinder.gd")
const Mechs := preload("res://sim/mechs.gd")   # mechs prototype (docs/mechs.md); only with config "mechs"
const OwnRules := preload("res://sim/own_rules.gd")
const Airships := preload("res://sim/airships.gd")   # docs/airships.md; only with config "airships"
const Breakers := preload("res://sim/breakers.gd")   # docs/breakers.md; only in a match one of them plays in
const Lamplighters := preload("res://sim/lamplighters.gd")   # docs/lamplighters.md; only in a match one of them plays in
const Caravan := preload("res://sim/caravan.gd")     # docs/caravan.md; only in a match one of them plays in
const Pressure := preload("res://sim/pressure.gd")   # docs/pressure.md; only with config "pressure"
const CLASSIC := ["hackers", "suits"]                # the two sides whose matches of two keep their observations and hashes
const ScenarioScript := preload("res://sim/scenario.gd")
const MapGen := preload("res://sim/mapgen.gd")   # maps made from a seed (docs/generated-maps.md)

const TICK_MS := 50
const Decoys := preload("res://sim/decoys.gd")
const Sides := preload("res://sim/sides.gd")         # which numbers the three newer sides are played by
const TICKS_PER_SEC := 20
const REPORT_TICKS := 60 * TICKS_PER_SEC
const MT := 1000

const K_UNIT := 0
const K_BUILDING := 1
const K_RESOURCE := 2
const K_WRECK := 3                 # docs/breakers.md: what died, for a minute; only in a match with Breakers
const KIND_NAMES := ["unit", "building", "resource", "resource"]

# unit orders
const O_IDLE := 0
const O_MOVE := 1
const O_ATTACK := 2
const O_AMOVE := 3
const O_GATHER := 4
const O_BUILD := 5
const O_ABILITY := 6
const ORDER_NAMES := ["idle", "move", "attack", "attack_move", "gather", "build", "ability"]

# visible state (view/observe "state")
const S_IDLE := 0
const S_MOVING := 1
const S_ATTACKING := 2
const S_GATHERING := 3
const S_BUILDING := 4
const S_CONSTRUCTING := 5
const S_TRAINING := 6
const STATE_NAMES := ["idle", "moving", "attacking", "gathering", "building", "constructing", "training"]

# gather phases
const G_TO_NODE := 0
const G_MINING := 1
const G_TO_DROP := 2

const TYPE_CODES := {"worker": 1, "infantry": 2, "tank": 3, "antiarmor": 4, "siege": 5, "drone": 6, "mech": 7, "raider": 8, "airship": 9, "crawler": 25,
	"hq": 10, "barracks": 11, "factory": 12, "depot": 13, "turret": 14, "lab": 15, "sensor": 16, "bastion": 17, "refinery": 18, "lamp": 19,
	"brass_node": 20, "mast": 21, "wreck": 22, "decoy_tank": 26, "decoy_factory": 27}
const UNIT_TYPES := ["worker", "infantry", "tank"]
const BUILD_TYPES := ["barracks", "factory"]
const TOOLS := ["move", "attack", "attack_move", "stop", "gather", "build", "train", "cancel", "set_rally", "use_ability", "group", "wait", "note"]
# ruleset v2 (docs/spec-v2.md); v1 keeps the lists above
const UNIT_TYPES_V2 := ["worker", "infantry", "antiarmor", "tank", "siege", "drone", "raider"]
const BUILD_TYPES_V2 := ["barracks", "factory", "depot", "turret", "lab", "sensor", "bastion", "refinery"]
const TOOLS_V2 := ["move", "attack", "attack_move", "stop", "gather", "build", "train", "cancel", "set_rally", "use_ability", "group", "wait", "note", "research", "surrender"]
const ARMOR_CODES := {"light": 0, "armoured": 1, "structure": 2, "gasbag": 3}
const MAST_INTERVAL := 10          # mast capture / victory check cadence (ticks)
const EXPANSION_TAKEN_MT := 6000   # observe().available.expansions: a drop-off this close marks a site taken

# Seats (docs/seats.md): a v2 match has 2 to 4, alone or in teams; v1 always has 2, each alone.
const MAX_SEATS := 4
# How a seat sees the map relative to start 0 (the map's "frames"): bit 0 swaps x and y, then bit 1 counts x from the
# right edge, then bit 2 counts y from the bottom edge. Ties are broken in this frame, so equal sides play equally.
const FRAME_SAME := 0
const FRAME_HALF_TURN := 6

const DATA_DIR := "res://data/"
const PATH_BUDGET_PER_TICK := 4    # A* searches per player per tick (per player, so id order gives no side an edge)
const PATH_STEPS := 5000           # one A* search gives up after this many tiles; on maps made from a seed after three
								   # fifths of the map, if that is more
const PATH_TILES := 8000           # made maps: tiles that all searches of one tick may open, shared out evenly among the seats; a
								   # search that needs more goes on in the next tick, and the unit waits for it
const PATH_LOOK := 4000            # made maps: after so many tiles a search asks whether its goal can be reached at all
const POCKET := 1500               # made maps: open ground of fewer tiles with no way out is a pocket: a yard shut by buildings
const NOPATH_WAIT := 20            # v2: ticks a unit waits before searching again after A* found no step


class Ent:
	var id := 0
	var owner := -1
	var kind := 0
	var type := ""
	var tcode := 0
	var guise := ""           # the type shown to an unsuspecting opponent
	var found_by := 0         # bit per team
	var apparent_finish := 0  # a factory's ordinary completion tick for a watcher
	var apparent_builder := -1
	var faction := ""
	var alive := true
	var killer := -1
	var x := 0
	var y := 0
	var hp := 0
	var max_hp := 0
	var armor := 0
	var vision := 0
	var cost := 0
	var pop := 0
	# --- unit
	var speed := 0
	var radius := 0
	var dmg := 0
	var rng := 0
	var cd_max := 0
	var cd := 0
	var proj_ticks := 0
	var splash := 0
	var splash_pct := 0
	var bld_pct := 100
	var slow_pct := 0
	var slow_ticks := 0
	var slowed_until := 0
	var slowed_pct := 0
	var carry_cap := 0
	var gather_ticks := 0
	var carrying := 0
	var order := 0
	var target := -1
	var ox := 0                # position at the start of the tick: what other entities read this tick
	var oy := 0
	var seq := 0               # per-owner spawn index: mirror twins share it (used for staggering)
	var gx := 0
	var gy := 0
	var ogx := 0          # move / attack_move order goal (gx/gy get overwritten while chasing)
	var ogy := 0
	var rx0 := 0
	var ry0 := 0
	var rx1 := 0
	var ry1 := 0
	var path := PackedInt32Array()
	var path_i := 0
	var need_path := false
	var repath_tick := 0
	var chase_tile := -1
	var gphase := 0
	var gnode := -1
	var mine_t := 0
	var site := -1
	var drop := -1
	var ability := ""
	var ab_range := 0
	var ab_cd := 0
	var ab_ready := 0
	var ab_pcd := 0       # player-wide (shared) cooldown applied when this unit's ability fires
	var fx := 0
	var fy := 1000
	var state := 0
	var last_x := 0
	var last_y := 0
	var stuck := 0
	# --- building
	var tx := 0
	var ty := 0
	var w := 1
	var h := 1
	var done := true
	var bprog := 0
	var btotal := 0
	var queue: Array[String] = []
	var qprog := 0
	var trains: Array = []
	var rally_set := false
	var rally_x := 0
	var rally_y := 0
	var rally_node := -1
	# --- resource
	var amount := 0
	# --- ruleset v2 (unused in v1)
	var acls := 0              # armour class code (ARMOR_CODES)
	var wpn := ""              # weapon id (rules.damage_table row)
	var min_rng := 0           # siege: cannot fire at targets closer than this (edge distance)
	var flying := false        # drone, airship: straight-line flight, no A*, no blocking, no separation
	var alight_at := -1        # airship: the tick it caught fire, and by whom
	var lit_by := -1
	var of := ""               # wreck: the type it was; until: the tick it is gone
	var until := 0
	var wreck_ticks := 0       # Breakers' worker: time to fill at a wreck
	var lit := false           # Lamplighters' lamp: the chain behind it stands
	var walk_speed := 0        # Caravan's building: how fast it walks; walking: it is on its way to a top-left tile
	var walking := false
	var to_tx := 0
	var to_ty := 0
	var way: Array = []        # Vector2i top-left tiles still to pass, the last one is where it settles
	var drive_by := false      # Caravan's Outrider: fires while it drives
	var notice := 0            # standing idle it goes for an enemy this near, when that is further than its range and 1.5 tiles (Breakers)
	var waiting := false       # worker queued at an occupied node (node saturation)
	var wait_t := 0            # ticks spent waiting for a mining slot
	var dpath := -1            # drop-off the worker's current return path leads to
	var yld := 100             # resource: yield_pct
	var miners: Array = []     # resource: ids of workers holding a mining slot
	var dropoff := false       # building accepts brass
	var pop_prov := 0          # building: pop provided when finished
	var researches: Array = [] # building: tech ids this faction can research here
	var rtech := ""            # building: tech in research ("" = none)
	var rprog := 0
	var rtotal := 0
	var doctrine := ""         # lab: doctrine researched or in research here (visible to the enemy)
	var jammed_until := 0      # building cannot fire while tick < jammed_until
	var jam_ticks := 0
	var ab_cost := 0           # ability brass cost (sweep)
	var ab_req := ""           # tech that unlocks the ability ("" = always)
	var sweep_r := 0
	var sweep_t := 0
	var stealth := 0           # sensor: enemies see it only from within this centre distance
	var det := 0               # sensor: bit p set = currently detected by player p (fog cadence)
	var nopath_until := 0      # unit: no new A* search before this tick (the last one found no step)
	# --- mechs (docs/mechs.md; only in a v2 match with config "mechs": true)
	var parts: Array = []      # mech: its loadout (canonical part ids)
	var base := {}             # mech: its stats from chassis + parts, the base research effects apply to
	var qparts: Array = []     # building: the loadout of each queue entry ([] for other units), parallel to queue
	var qvar := 0              # building, friction: train-time variance (percent) of the queue head
	# --- overpressure (docs/pressure.md; only in a v2 match with config "pressure": true)
	var valved := false        # it has a valve
	var valve := false         # ... and it is open
	var press := 0             # 0 .. Pressure "full"
	var hot_until := 0         # a gun: at work until this tick
	var still_until := 0       # it burst and stands still until this tick
	var burst_by := -1         # the enemy whose hit drove it over


class Mast:
	var id := 0
	var tx := 0
	var ty := 0
	var x := 0
	var y := 0
	var owner := -1
	var capturer := -1
	var progress := 0          # capture progress in ticks, 0..rules.mast.capture_ticks
	var contested := false


class Player:
	var idx := 0
	var faction := ""
	var brass := 0
	var visible := PackedByteArray()
	var explored := PackedByteArray()
	var known := {}            # enemy building id -> [type, tx, ty, w, h, last_seen_tick, x, y]
	var sightings := {}        # enemy unit id -> [type, owner, x, y, last_seen_tick], including visible units
	var groups := {}           # slot -> Array[int]
	var last_decision := {"cost_ticks": 0, "cost_ms": 0, "thinking_tokens": 0}
	var notes: Array = []      # [tick, String] human-readable recent happenings for observe()
	var last_alert := -100000
	var alert_x := 0
	var alert_y := 0
	var spawned := 0         # entities created for this player (Ent.seq source)
	var ability_ready := 0   # player-wide ability cooldown (e.g. hijack is shared by all Cutouts)
	var start_x := 0
	var start_y := 0
	var hq_alive := 0
	var out_tick := -1       # tick this seat left the match (headquarters gone, eliminated, surrendered); -1 = in it
	# stats
	var resources_gathered := 0
	var units_built := 0
	var units_lost := 0
	var kills := 0
	var buildings_built := 0
	var buildings_lost := 0
	var value_destroyed := 0
	var value_lost := 0
	var brass_spent := 0
	# ruleset v2
	var tech_done: Array = []  # tech ids in completion order
	var tech_mask := 0         # bit i = tech_ids[i] done
	var fx := {}               # type -> {effect key -> summed value} over done techs
	var reveals: Array = []    # active sweeps: [x, y, radius_mt, until_tick]
	var mast_income := 0
	var mast_hold := 0         # ticks holding a mast majority
	var fr := {}               # friction counters (empty while friction is off), see _fr_count
	var bursts := 0            # overpressure: own machines that burst
	var opened := 0            # ... and how often a valve was opened


class Proj:
	var impact := 0
	var owner := 0
	var src := 0
	var target := -1
	var x := 0
	var y := 0
	var dmg := 0
	var splash := 0
	var splash_pct := 0
	var bld_pct := 100
	var slow_pct := 0
	var slow_ticks := 0
	var utype := ""
	var wpn := ""
	var crash := false         # an airship coming down: hurts whatever is there, whoever owns it


# ---------------------------------------------------------------- state
var tick: int = 0
var rng := RandomNumberGenerator.new()
var config: Dictionary = {}
var seed_value := 0
var max_ticks := 72000
var map_name := ""
var W := 64
var H := 64
var block := PackedByteArray()   # 0 open, 1 terrain, 2 building, 3 resource
var deco := PackedByteArray()
var ents := {}                    # id -> Ent (alive + pending removal)
var _order: Array = []            # Ent, ascending id
var next_id := 1
var players: Array = []           # Player
var _queue: Array = []            # pending [apply_tick, seq, player, cmd]
var _seq := 0
var _log: Array = []
var _events: Array = []
var _projs: Array = []
var _dead: Array = []
var _winner := -1
var pf: Pathfinder
var _path_steps := PATH_STEPS
var _budget := PackedInt32Array([0, 0])
var _tiles := PackedInt32Array([0, 0])   # made maps: what is left of PATH_TILES in this tick, per seat
var _search := {}                        # made maps: seat -> the search it has under way: {pf, unit, st, goal, asked, t: tick it last went on}
# seats (docs/seats.md): _team[p] is the lowest seat of p's team, so a seat alone is its own team
var _team := PackedInt32Array([0, 1])
var multi := false                # more than two seats, or allies: observe/stats/hash then name every seat
var setup_error := ""             # why this config cannot be played as asked ("" = fine); the runner refuses such a match
var _frame := PackedInt32Array([FRAME_SAME, FRAME_HALF_TURN])   # per seat
var factions: Array = ["hackers", "suits"]   # who may be played; v2: data/v2/factions.json
var _to_rel := {}                 # frame -> PackedInt32Array: map tile index -> index in that frame (quarter turns and mirrors)
var _to_abs := {}                 # frame -> the way back
var rules := {}
var udata := {}
var bdata := {}
var _cells: Array = []
var _cw := 1
var _ch := 1
var _circles := {}
var _all_visible := PackedByteArray()
var _map_data := {}
var _where: Array = []            # seat -> which of the map's starts it has
var _ground := {}                 # a made map as everybody knows it (_new_ground), worked out once
# ruleset v2 (docs/spec-v2.md). Every v2 behaviour is gated on `v2` or on v2-only data fields.
var ruleset := "v1"
var v2 := false
var reports_on := false
var tdata := {}                   # tech.json
var tech_ids: Array = []          # tech ids in file order (bit index of Player.tech_mask)
var unit_types: Array = UNIT_TYPES
var build_types: Array = BUILD_TYPES
var tools: Array = TOOLS
var dmg_table := {}               # weapon -> [light%, armoured%, structure%]
var army_types: Array = []        # every unit type except worker ("army" effect target)
var node_miners := 0              # 0 = unlimited sharing (v1)
var masts: Array = []             # Mast, ascending id; NOT in ents/_order
var _mast_ids := {}               # mast id -> Mast
var sites: Array = []             # map sites [{x, y, kind}]
var _win_reason := ""
var _omni_p := -1                 # observe_full: the player whose observation ignores fog
var obs_group_over := 30          # observe(): above this many own units, own.units become per-type groups (v2: pop_max)
# mechs prototype (docs/mechs.md): on only in a v2 match whose config has "mechs": true; v1 and plain v2 never touch it
var mechs := false
var breakers := false             # docs/breakers.md: one of the seats plays them
var lamplighters := false         # docs/lamplighters.md: one of the seats plays them
var caravan := false              # docs/caravan.md: one of the seats plays them
var _lights: Array = []           # [x, y, radius squared, team] of every light that burns this tick, in id order, flares last
var _flares: Array = []           # [x, y, the tick it goes out, owner] of the ground a Flare Mortar has lit
var sides_version := Sides.VERSION
var light_pct := 0                # percent more damage the Lamplighters do in their light
var own_rules := {}               # v2: what this match's config changed in rules.json, as observe().rules tells it (docs/spec-v2.md §1)
var airships := false             # docs/airships.md: only in a v2 match whose config has "airships": true
var pressure := false             # docs/pressure.md: only in a v2 match whose config has "pressure": true
# Friction (issue #59, docs/friction.md): seeded unreliability, v2 only, off unless the config asks for it. With it off
# none of the code below draws from rng or changes state, so matches are bit for bit as before.
const FRICTION_LEVELS := ["off", "low", "medium", "high"]
const KILLED_BY_FRICTION := -2    # Ent.killer of a construction site that failed to complete
var friction := {}                # resolved knobs {level, order_latency, production_variance, ...}; {} = off
var _fr_on := false
var _fr_lat := 0                  # order_latency.chance_pct
var _fr_lat_min := 0
var _fr_lat_max := 0
var _fr_var := 0                  # production_variance.pct
var _fr_fail_u := 0               # production_failure.unit_pct
var _fr_fail_b := 0               # production_failure.building_pct
var _fr_refund := 0               # production_failure.refund_pct
var _fr_wear_every := 100         # building_wear.interval_ticks
var _fr_wear := 0                 # building_wear.chance_pct
var _fr_wear_dmg := 0             # building_wear.damage_pct
var _fr_wear_floor := 50          # building_wear.floor_pct
var _late: Array = []             # orders in transit: [arrive_tick, lseq, player, cmd]
var _lseq := 0
var _no_pend := false             # _pending() reserves nothing (apply-time validation without executing)
# microscenarios (sim/scenario.gd, docs/scenarios.md): set only when the config has "scenario"
var _scn = null                   # ScenarioScript.Run, or null for a normal match
var scenario_error := ""          # why a config's "scenario" could not be loaded ("" = none asked or loaded)

static var _json_cache := {}


# ================================================================ API

func _init(cfg: Dictionary = {}) -> void:
	var sv = cfg.get("scenario", null)
	if sv != null and not (sv is String and sv == ""):
		# A scenario brings its own ruleset, rules, map, tick limit and factions (sim/scenario.gd).
		var ld: Dictionary = ScenarioScript.load_spec(sv)
		if ld["error"] == "":
			_scn = ScenarioScript.Run.new(ld["spec"])
			cfg = ScenarioScript.sim_config(ld["spec"], cfg)
		else:
			scenario_error = ld["error"]
			push_error("Sim: " + scenario_error)
	config = cfg
	var rs = cfg.get("ruleset", "v1")
	if rs is String and rs == "v2":
		ruleset = "v2"
		v2 = true
	elif rs != null and not (rs is String and (rs == "v1" or rs == "")):
		push_warning("Sim: unknown ruleset '%s', using v1" % str(rs))
	if v2:
		_init_v2_data(cfg)
		reports_on = bool(cfg.get("false_reports", false)) and not cfg.has("online")
		if reports_on:
			bdata = bdata.duplicate()
			build_types = build_types + Decoys.TYPES
			for bt in Decoys.TYPES:
				bdata[bt] = Decoys.building(bt, factions)
		if bool(cfg.get("mechs", false)):
			_init_mechs()
		if bool(cfg.get("airships", false)):
			_init_airships()
		pressure = bool(cfg.get("pressure", false))
	elif bool(cfg.get("mechs", false)):
		push_warning("Sim: \"mechs\" needs ruleset v2; ignored")
	if not v2:
		rules = _load_json(DATA_DIR + "rules.json")
		if cfg.get("rules") is Dictionary:
			# per-match overrides (tests / experiments), e.g. {"damage_jitter_pct": 0}
			rules = rules.duplicate()
			rules.merge(cfg["rules"], true)
		udata = _load_json(DATA_DIR + "units.json")
		bdata = _load_json(DATA_DIR + "buildings.json")
	seed_value = int(cfg.get("seed", 0))
	rng.seed = seed_value
	_init_friction(cfg.get("friction", null))
	max_ticks = int(cfg.get("max_ticks", rules.get("max_ticks", 72000)))
	var m = cfg.get("map", "res://data/maps/district_one.json")
	if v2:
		m = _v2_map_choice(cfg)
	elif m is String and MapGen.asks(m):
		setup_error = "a map made from a seed needs ruleset v2 (docs/generated-maps.md)"
		m = "district_one"
	if m is Dictionary:
		_map_data = m
		if m.has("gen"):
			MapGen.known[String(m.get("name", ""))] = m   # a made map has no file: bots look its ground up here
	else:
		var path := String(m)
		if not path.begins_with("res://") and not path.begins_with("user://") and not path.begins_with("/"):
			path = DATA_DIR + "maps/" + path + ("" if path.ends_with(".json") else ".json")
		_map_data = _load_json(path)
	_load_map(_map_data)
	var pcfg: Array = cfg.get("players", [])
	var default_f := ["hackers", "suits", "hackers", "suits"]
	var n_seats := clampi(pcfg.size(), 2, MAX_SEATS) if v2 and _scn == null else 2
	_init_teams(pcfg, n_seats)
	for i in n_seats:
		var p := Player.new()
		p.idx = i
		p.faction = default_f[i]
		if i < pcfg.size() and pcfg[i] is Dictionary and pcfg[i].has("faction"):
			p.faction = String(pcfg[i]["faction"])
		if not factions.has(p.faction):
			push_warning("Sim: unknown faction '%s', using %s" % [p.faction, default_f[i]])
			p.faction = default_f[i]
		p.brass = int(rules.get("start_brass", 500))
		p.visible.resize(W * H)
		p.visible.fill(0)
		p.explored.resize(W * H)
		p.explored.fill(0)
		players.append(p)
	if players.any(func(p): return p.faction == Breakers.FACTION):
		_init_breakers()
	if players.any(func(p): return p.faction == Lamplighters.FACTION):
		_init_lamplighters()
	if players.any(func(p): return p.faction == Caravan.FACTION):
		_init_caravan()
	if _scn != null:
		_scn.setup(self)
	else:
		_setup_start()
	if lamplighters:
		_lamplighters_tick()   # the light burns from the first moment
	_update_fog()
	if reports_on:
		_remember_units()


## Advance exactly one tick: apply commands due now, then simulate.
func step() -> void:
	if _winner != -1:
		return
	var t := tick
	# Start-of-tick snapshot. Every read of ANOTHER entity's position during the update loop uses
	# (ox, oy), so an entity processed earlier in id order (mostly player 0's) cannot be seen at its
	# already-moved position by one processed later (sequential-update bias).
	for e: Ent in _order:
		e.ox = e.x
		e.oy = e.y
	_apply_due(t)
	_build_cells()
	_budget.fill(PATH_BUDGET_PER_TICK)
	_tiles.fill(PATH_TILES / _tiles.size())
	var n := _order.size()
	for i in n:
		var e: Ent = _order[i]
		if not e.alive:
			continue
		if e.kind == K_UNIT:
			_update_unit(e)
		elif e.kind == K_BUILDING:
			_update_building(e)
	if not _projs.is_empty():
		_update_projectiles()
	if airships:
		_burn()
	if caravan:
		_stride()
	if breakers:
		_breakers_tick()
	if lamplighters:
		_lamplighters_tick()
	if pressure:
		_pressure_tick(t)
	if not _dead.is_empty():
		_cleanup()
	if _fr_wear > 0 and t > 0 and t % _fr_wear_every == 0:
		_fr_wear_tick()
	if (t & 1) == 0:
		_separate()
	for e: Ent in _order:
		e.ox = e.x
		e.oy = e.y
	if t % int(rules.get("fog_interval", 5)) == 0:
		_update_fog()
	if reports_on:
		_inspect_decoys()   # events belong to the step that produced them
	if _winner == -1 and t % 100 == 99 and _scn == null:
		_check_elimination()
	if v2 and _winner == -1 and not masts.is_empty():
		_update_masts(t)
	if _scn != null:
		# a scenario ends only by its own goal, fail conditions or tick limit
		if _winner == -1:
			_scn.update(self, t)
	elif _winner == -1 and t + 1 >= max_ticks:
		_decide_by_hp()
		_win_reason = "tick_cap"
	if t % 100 == 0:
		_prune_events()
	tick = t + 1
	if reports_on:
		# Units can cross a sight boundary between fog updates. Remember the end of each
		# step even when no controller asks for an observation.
		_remember_units()
		for p: Player in players:
			_remember_buildings(p)


## Validate + queue a command. apply_tick -1 = next step. Returns {"ok":bool, "error":String?}.
func submit(player: int, cmd: Dictionary, apply_tick: int = -1) -> Dictionary:
	if player < 0 or player >= players.size():
		return _err("bad_args", "player must be 0 or 1" if players.size() == 2 else "player must be 0..%d" % (players.size() - 1))
	var tool = cmd.get("tool", cmd.get("name", ""))
	if not (tool is String) or not tools.has(tool):
		return _err("bad_tool", "unknown tool '%s'" % str(tool))
	if tool == "wait" or tool == "note":
		return {"ok": true}
	if players[player].out_tick >= 0:
		return _err("dead", "your side is out of the match")
	var norm = _normalize(String(tool), cmd)
	if norm is String:
		return _err("bad_args", norm)
	var r := _check(player, norm, false)
	if not r["ok"]:
		return r
	if tool == "group":
		return _do_group(player, norm)
	var at := tick if apply_tick < 0 else maxi(apply_tick, tick)
	_seq += 1
	_queue.append([at, _seq, player, norm])
	if r.has("skipped"):
		return {"ok": true, "apply_tick": at, "skipped": r["skipped"]}
	return {"ok": true, "apply_tick": at}


func observe(player: int) -> Dictionary:
	return _observe(player)


## The same observation as observe(p) with fog ignored: every enemy visible, every node and site
## listed, known_enemy_buildings = all enemy buildings now (spec-v2 §10 "omniscient" controllers;
## never for training data). Placement suggestions still use the player's real explored map.
func observe_full(player: int) -> Dictionary:
	_omni_p = player
	var o := _observe(player)
	_omni_p = -1
	return o


## Why the match ended: "hq" | "elimination" | "mast" | "tick_cap" | "scenario", or "" while running.
func win_reason() -> String:
	return _win_reason


## A scenario match's result for seat 0 (sim/scenario.gd): {name, title, skill, goal, result: "" | "win" | "lose" |
## "timeout", reason, score 0-100, ticks, tick_limit, progress, preserved, ...}. {} for a normal match.
func scenario_result() -> Dictionary:
	return _scn.summary(self) if _scn != null else {}


func view(player: int) -> Dictionary:
	return _view(player)


## Events with e.tick >= since (event tick = index of the step that produced it; after that
## step sim.tick == e.tick + 1, so a renderer can do: evs = events_since(seen); seen = sim.tick).
func events_since(since: int) -> Array:
	var i := _events.size()
	while i > 0 and int(_events[i - 1]["tick"]) >= since:
		i -= 1
	return _events.slice(i)


## -1 while running, the winning seat (of a winning team: its lowest seat), or the number of seats for a draw: 2 in a
## match of two, 4 in a match of four. winners() and places() say it for every seat.
func winner() -> int:
	return _winner


## The seats that won: one, a whole team, or none (running or drawn).
func winners() -> Array:
	return _members(_winner) if _winner >= 0 and _winner < players.size() else []


## The team of seat p, named by its lowest seat. Seats with the same number are allies.
func team_of(p: int) -> int:
	return _team[p]


## True when seats a and b are different sides (docs/seats.md). Nobody is an enemy of neutral things (-1).
func is_foe(a: int, b: int) -> bool:
	return a >= 0 and b >= 0 and _team[a] != _team[b]


## Tick at which seat p left the match, or -1 while it is in it.
func out_since(p: int) -> int:
	return players[p].out_tick


## Every seat's place, 1 = best. Allies share a place and so do equals; the places they take up are skipped: a 2 on 2
## ends 1, 1, 3, 3. The winner stands first; then whoever is still in, by headquarters health; then the others, the one
## who held out longest first. [] while running.
func places() -> Array:
	if _winner == -1:
		return []
	var key := []           # per seat: [class, value], higher is better
	for p in players.size():
		var t: int = _team[p]
		if _winner < players.size() and t == _team[_winner]:
			key.append([2, 0])
		elif _team_out_tick(t) < 0:
			key.append([1, _team_hp(t)])
		else:
			key.append([0, _team_out_tick(t)])
	var out := []
	for p in players.size():
		var better := 0
		for q in players.size():
			if key[q][0] > key[p][0] or (key[q][0] == key[p][0] and key[q][1] > key[p][1]):
				better += 1
		out.append(1 + better)
	return out


func state_hash() -> int:
	var hsh := 2166136261
	hsh = _mix(hsh, tick)
	hsh = _mix(hsh, next_id)
	hsh = _mix(hsh, rng.state)
	hsh = _mix(hsh, rng.state >> 32)
	for e: Ent in _order:
		if not e.alive:
			continue
		hsh = _mix(hsh, e.id)
		hsh = _mix(hsh, e.owner)
		hsh = _mix(hsh, e.tcode)
		if e.guise != "":
			hsh = _mix(hsh, TYPE_CODES[e.guise])
			hsh = _mix(hsh, e.found_by)
			if e.apparent_finish:
				hsh = _mix(hsh, e.apparent_finish)
				hsh = _mix(hsh, e.apparent_builder)
		hsh = _mix(hsh, e.x)
		hsh = _mix(hsh, e.y)
		hsh = _mix(hsh, e.hp)
		if e.kind == K_UNIT:
			hsh = _mix(hsh, e.order)
			hsh = _mix(hsh, e.target)
			hsh = _mix(hsh, e.carrying)
			hsh = _mix(hsh, e.cd)
			hsh = _mix(hsh, e.gphase)
			hsh = _mix(hsh, e.path_i)
			hsh = _mix(hsh, e.ab_ready)
		elif e.kind == K_BUILDING:
			hsh = _mix(hsh, e.bprog)
			hsh = _mix(hsh, e.qprog)
			hsh = _mix(hsh, e.queue.size())
		else:
			hsh = _mix(hsh, e.amount)
		if v2:
			hsh = _hash_ent_v2(hsh, e)
		if mechs:
			hsh = _hash_ent_mech(hsh, e)
		if airships and e.type == Airships.TYPE:
			hsh = _mix(hsh, e.alight_at)
			hsh = _mix(hsh, e.lit_by)
		if e.valved:
			hsh = _mix(hsh, e.press * 2 + (1 if e.valve else 0))
			hsh = _mix(hsh, e.hot_until)
			hsh = _mix(hsh, e.still_until)
			hsh = _mix(hsh, e.burst_by)
		if e.walking:
			hsh = _mix(hsh, e.to_ty * W + e.to_tx)
			hsh = _mix(hsh, e.way.size())
	for p: Player in players:
		hsh = _mix(hsh, p.brass)
		hsh = _mix(hsh, p.resources_gathered)
		hsh = _mix(hsh, p.kills)
		hsh = _mix(hsh, p.known.size())
		if reports_on:
			for book: Dictionary in [p.sightings, p.known]:
				hsh = _mix(hsh, book.size())
				var ids := book.keys()
				ids.sort()
				for id in ids:
					hsh = _mix(hsh, id)
					for value in book[id]:
						hsh = _mix(hsh, String(value).hash() if value is String else int(value))
		hsh = _mix(hsh, p.ability_ready)
		if v2:
			hsh = _mix(hsh, p.tech_mask)
			hsh = _mix(hsh, p.mast_income)
			hsh = _mix(hsh, p.mast_hold)
			hsh = _mix(hsh, p.reveals.size())
			for rv in p.reveals:
				for k in 4:
					hsh = _mix(hsh, int(rv[k]))
	hsh = _mix(hsh, _projs.size())
	for pr: Proj in _projs:
		hsh = _mix(hsh, pr.impact)
		hsh = _mix(hsh, pr.target)
		hsh = _mix(hsh, pr.dmg)
		if pr.crash:
			hsh = _mix(hsh, pr.x)
			hsh = _mix(hsh, pr.y)
	hsh = _mix(hsh, _queue.size())
	if _scn != null:
		for v in _scn.hash_values():
			hsh = _mix(hsh, int(v))
	if v2:
		hsh = _mix(hsh, masts.size())
		for m: Mast in masts:
			hsh = _mix(hsh, m.id)
			hsh = _mix(hsh, m.owner)
			hsh = _mix(hsh, m.capturer)
			hsh = _mix(hsh, m.progress)
			hsh = _mix(hsh, 1 if m.contested else 0)
	if _fr_on:
		hsh = _hash_friction(hsh)
	if multi:
		for p: Player in players:
			hsh = _mix(hsh, _team[p.idx])
			hsh = _mix(hsh, p.out_tick)
	for fl in _flares:
		for k in 4:
			hsh = _mix(hsh, int(fl[k]))
	return hsh


## v2 per-entity state: saturation (waiting, slots), research slot, doctrine, jam, stealth
## detection, building ability cooldown, current tech-derived stats and the slow timer.
func _hash_ent_v2(hsh: int, e: Ent) -> int:
	if e.kind == K_UNIT:
		hsh = _mix(hsh, e.wait_t)
		hsh = _mix(hsh, 1 if e.waiting else 0)
		hsh = _mix(hsh, e.dpath)
		hsh = _mix(hsh, e.gnode)
		hsh = _mix(hsh, e.slowed_until)
		hsh = _mix(hsh, e.max_hp)
		hsh = _mix(hsh, e.dmg)
		hsh = _mix(hsh, e.speed)
		hsh = _mix(hsh, e.nopath_until)
	elif e.kind == K_BUILDING:
		hsh = _mix(hsh, tech_ids.find(e.rtech) + 1)
		hsh = _mix(hsh, e.rprog)
		hsh = _mix(hsh, tech_ids.find(e.doctrine) + 1)
		hsh = _mix(hsh, e.jammed_until)
		hsh = _mix(hsh, e.ab_ready)
		hsh = _mix(hsh, e.det)
		hsh = _mix(hsh, e.max_hp)
	else:
		hsh = _mix(hsh, e.miners.size())
		for id in e.miners:
			hsh = _mix(hsh, int(id))
	return hsh


## Mechs: a mech's loadout and every queued loadout (part catalogue indices; stats are hashed by _hash_ent_v2).
func _hash_ent_mech(hsh: int, e: Ent) -> int:
	var ids := Mechs.part_ids()
	if e.kind == K_UNIT:
		hsh = _mix(hsh, e.parts.size())
		for v in e.parts:
			hsh = _mix(hsh, ids.find(v) + 1)
	elif e.kind == K_BUILDING:
		hsh = _mix(hsh, e.qparts.size())
		for lo in e.qparts:
			hsh = _mix(hsh, lo.size())
			for v in lo:
				hsh = _mix(hsh, ids.find(v) + 1)
	return hsh


## Commands actually applied, in order: [{tick, player, cmd}]. Treat as read-only.
func action_log() -> Array:
	return _log


## Per-player stats, keyed by player index (0, 1, ...).
func stats() -> Dictionary:
	var out := {}
	for p: Player in players:
		out[p.idx] = {
			"faction": p.faction,
			"brass": p.brass,
			"resources_gathered": p.resources_gathered,
			"units_built": p.units_built,
			"units_lost": p.units_lost,
			"kills": p.kills,
			"buildings_built": p.buildings_built,
			"buildings_lost": p.buildings_lost,
			"value_destroyed": p.value_destroyed,
			"value_lost": p.value_lost,
			"brass_spent": p.brass_spent,
			"hq_hp": _hq_hp(p.idx),
			"hq_max_hp": _hq_max_hp(p.idx),
			"pop": _pop_used(p.idx),
		}
		if v2:
			out[p.idx]["mast_income"] = p.mast_income
			out[p.idx]["techs"] = p.tech_done.duplicate()
		if _fr_on:
			out[p.idx]["friction"] = _fr_stats(p)
		if pressure:
			out[p.idx]["pressure"] = {"opened": p.opened, "bursts": p.bursts}
		if multi:
			out[p.idx]["team"] = _team[p.idx]
			out[p.idx]["out_tick"] = p.out_tick
	return out


# ---------------------------------------------------------------- extras (not in spec §2)

## Runner hook: the decision-cost summary shown in observe()["last_decision"].
func set_last_decision(player: int, d: Dictionary) -> void:
	players[player].last_decision = d


## Rebuild a match from a config + action log and return the final hash (replays / tests).
static func replay_hash(cfg: Dictionary, actions: Array, ticks: int) -> int:
	var s := Sim.new(Sides.recorded_config(Decoys.recorded_config(cfg)))
	s.run_actions(actions, ticks)
	return s.state_hash()


## Step until `ticks` (or a winner), submitting each logged action right before its tick.
func run_actions(actions: Array, ticks: int) -> void:
	var ai := 0
	while tick < ticks and _winner == -1:
		while ai < actions.size() and int(actions[ai]["tick"]) <= tick:
			var a: Dictionary = actions[ai]
			if _fr_lat > 0:
				_replay_enqueue(int(a["player"]), a["cmd"])
			else:
				submit(int(a["player"]), a["cmd"], tick)
			ai += 1
		step()


func faction_of(player: int) -> String:
	return players[player].faction


func map_size() -> Vector2i:
	return Vector2i(W, H)


func is_blocked(tx: int, ty: int) -> bool:
	if tx < 0 or ty < 0 or tx >= W or ty >= H:
		return true
	return block[ty * W + tx] != 0


func terrain_tiles() -> Array:
	return _map_data.get("tiles", [])


func display_name(faction: String, type: String) -> String:
	if udata.has(type):
		return String(udata[type].get(faction, {}).get("name", type))
	if bdata.has(type):
		return String(bdata[type].get(faction, {}).get("name", type))
	if v2 and tdata.has(type):
		return String(tdata[type].get("name", type))
	if type == "mast":
		return "Neon Mast"
	return type


## TEST ONLY: spawn an entity outside the command path (breaks replay equivalence). `parts`: a mech's loadout.
func debug_spawn(owner: int, type: String, tile_x: float, tile_y: float, parts: Array = []) -> int:
	if bdata.has(type):
		var b := _spawn_building(owner, type, int(tile_x), int(tile_y), true)
		_update_fog()
		return b.id
	var px := int(tile_x * MT)
	var py := int(tile_y * MT)
	if is_blocked(px / MT, py / MT):
		var np := _nearest_open(px / MT, py / MT)
		px = np.x * MT + MT / 2
		py = np.y * MT + MT / 2
	var u := _spawn_unit(owner, type, px, py, "", Mechs.canon(parts) if mechs else [])
	_update_fog()
	return u.id


## TEST ONLY.
func debug_set_brass(player: int, v: int) -> void:
	players[player].brass = v


## TEST ONLY: direct entity access.
func debug_ent(id: int) -> Ent:
	return ents.get(id)


# ================================================================ setup

static func _load_json(path: String) -> Dictionary:
	if _json_cache.has(path):
		return _json_cache[path]
	var txt := FileAccess.get_file_as_string(path)
	if txt == "":
		push_error("Sim: cannot read %s" % path)
		return {}
	var d = JSON.parse_string(txt)
	if not (d is Dictionary):
		push_error("Sim: bad json %s" % path)
		return {}
	_json_cache[path] = d
	return d


## Ruleset v2 data: res://data/v2/{rules,units,buildings,tech}.json plus derived lookup tables.
## Per-match `rules` overrides merge one level deep, so {"mast": {"victory_ticks": 0}} keeps the
## other mast keys.
func _init_v2_data(cfg: Dictionary) -> void:
	var dd := DATA_DIR + "v2/"
	rules = _load_json(dd + "rules.json")
	if cfg.get("rules") is Dictionary:
		own_rules = OwnRules.changed(rules, cfg["rules"])
		rules = OwnRules.merged(rules, cfg["rules"])
	sides_version = Sides.of(cfg)
	udata = Sides.numbers(_load_json(dd + "units.json"), "units", sides_version)
	bdata = _load_json(dd + "buildings.json")
	tdata = _load_json(dd + "tech.json")
	factions = _load_json(dd + "factions.json").keys().filter(func(k): return not String(k).begins_with("_"))
	unit_types = UNIT_TYPES_V2
	build_types = BUILD_TYPES_V2
	tools = TOOLS_V2
	tech_ids = []
	for k in tdata:
		if not String(k).begins_with("_"):
			tech_ids.append(String(k))
	army_types = []
	for k in udata:
		if not String(k).begins_with("_") and k != "worker":
			army_types.append(String(k))
	dmg_table = {}
	var dt = rules.get("damage_table", {})
	if dt is Dictionary:
		for wk in dt:
			if String(wk).begins_with("_") or not (dt[wk] is Dictionary):
				continue
			var row: Dictionary = dt[wk]
			dmg_table[String(wk)] = [int(row.get("light", 100)), int(row.get("armoured", 100)), int(row.get("structure", 100))]
	node_miners = int(rules.get("node_miners", 0))
	# per-unit own.units up to the population ceiling: every unit a player can have fits (#50)
	obs_group_over = maxi(30, int(rules.get("pop_max", 60)))


## Mechs prototype (docs/mechs.md): every chassis of data/v2/mechs.json becomes a unit type (its udata entry is the
## chassis alone: name, pop and the base cost and train time), trainable at its `built_at` building with a loadout.
## udata is copied first (the v2 table is a shared cache); a chassis counts as an army type for "army" effects.
func _init_mechs() -> void:
	var ids := Mechs.chassis_ids()
	if ids.is_empty():
		push_warning("Sim: \"mechs\" is on but %s has no chassis; ignored" % Mechs.PATH)
		return
	mechs = true
	udata = udata.duplicate()
	unit_types = unit_types.duplicate()
	for id in ids:
		var ch := Mechs.chassis(id)
		udata[id] = ch
		unit_types.append(id)
		army_types.append(id)


## A match with Breakers (docs/breakers.md): wrecks, the Crawler and the torch.
func _init_breakers() -> void:
	breakers = true
	udata = udata.duplicate()
	udata[Breakers.CRAWLER] = Breakers.crawler().duplicate(true)
	udata = Sides.numbers(udata, "units", sides_version)
	udata[Breakers.CRAWLER][Breakers.FACTION]["max_count"] = Breakers.most(int(rules.get("pop_max", 60)), sides_version)
	unit_types = unit_types + [Breakers.CRAWLER]
	army_types.append(Breakers.CRAWLER)
	for wk in Breakers.data().weapons:
		var row: Dictionary = Breakers.data().weapons[wk]
		dmg_table[wk] = [int(row.light), int(row.armoured), int(row.structure)] + ([100] if airships else [])


## Whatever dies leaves part of its brass where it stood.
func _leave_wreck(type: String, cost: int, pct: int, x: int, y: int, fx: int = 1, fy: int = 0) -> void:
	var amount := cost * pct / 100
	if amount <= 0:
		return
	var at := _nearest_open_pt(x, y)
	if at.x < 0:
		return
	var w := Ent.new()
	w.id = next_id
	next_id += 1
	w.kind = K_WRECK
	w.type = "wreck"
	w.tcode = TYPE_CODES["wreck"]
	w.owner = -1
	w.tx = at.x
	w.ty = at.y
	w.w = 1
	w.h = 1
	w.x = at.x * MT + MT / 2
	w.y = at.y * MT + MT / 2
	w.fx = fx
	w.fy = fy
	w.amount = amount
	w.hp = amount
	w.max_hp = amount
	w.of = type
	w.until = tick + Breakers.wreck("ticks")
	_add_ent(w)


## Wrecks rust away; Patchwork mends what stands near a Crawler.
func _breakers_tick() -> void:
	for e: Ent in _order:
		if e.kind == K_WRECK and e.alive and e.until <= tick:
			e.alive = false
			_dead.append(e)
	var td: Dictionary = tdata["patchwork"]
	if tick % int(td.mend_ticks) != 0:
		return
	for p: Player in players:
		if not _tech_done(p.idx, "patchwork"):
			continue
		var at := _order.filter(func(e): return e.alive and e.owner == p.idx and e.type == Breakers.CRAWLER)
		var r := int(td.mend_radius)
		for e: Ent in _order:
			if e.alive and e.owner == p.idx and e.kind == K_UNIT and e.hp < e.max_hp and not e.flying \
					and at.any(func(c): return (c.x - e.x) * (c.x - e.x) + (c.y - e.y) * (c.y - e.y) <= r * r):
				e.hp = mini(e.max_hp, e.hp + int(td.mend_hp))


## observe().wrecks, for a seat that plays the Breakers: what they can cut up now, and for how much longer (ticks).
func _wrecks_obs(p: int) -> Array:
	var out := []
	for e: Ent in _order:
		if e.kind == K_WRECK and e.alive and _vis(p, e):
			out.append({"id": e.id, "of": e.of, "x": _f1(e.x), "y": _f1(e.y), "amount": e.amount, "gone_in": e.until - tick})
	return out


func _is_wrecker(p: int) -> bool:
	return players[p].faction == Breakers.FACTION


## A match with Lamplighters (docs/lamplighters.md): the lamp, and the light their units live in.
func _init_lamplighters() -> void:
	lamplighters = true
	light_pct = Sides.number("lamplighters", "inside", "dmg_pct", int(Lamplighters.data().inside.dmg_pct), sides_version)
	bdata = bdata.duplicate()
	bdata[Lamplighters.LAMP] = Lamplighters.lamp()
	bdata = Sides.numbers(bdata, "buildings", sides_version)
	build_types = build_types + [Lamplighters.LAMP]


func _is_lamplighter(p: int) -> bool:
	return players[p].faction == Lamplighters.FACTION


## A match with the Caravan (docs/caravan.md): their buildings can get up and walk.
func _init_caravan() -> void:
	caravan = true


## For every top-left tile: whether a building of b's size could stand there, its own ground counting as free.
func _room_for(b: Ent) -> PackedByteArray:
	var free := PackedByteArray()
	free.resize(W * H)
	for k in W * H:
		free[k] = 1 if block[k] == 0 else 0
	if not b.walking:
		for yy in range(b.ty, b.ty + b.h):
			for xx in range(b.tx, b.tx + b.w):
				free[yy * W + xx] = 1
	# one direction after the other: runs of w free tiles in a row, then h such rows below each other
	var row := PackedByteArray()
	row.resize(W * H)
	for y in H:
		var n := 0
		for x in range(W - 1, -1, -1):
			n = n + 1 if free[y * W + x] == 1 else 0
			row[y * W + x] = 1 if n >= b.w else 0
	var out := PackedByteArray()
	out.resize(W * H)
	for x in W:
		var n := 0
		for y in range(H - 1, -1, -1):
			n = n + 1 if row[y * W + x] == 1 else 0
			out[y * W + x] = 1 if n >= b.h else 0
	return out


## The way for b through streets that are wide enough, as top-left tiles; empty when there is none. Straight where it can be.
func _street(b: Ent, tx: int, ty: int) -> Array:
	var room := _room_for(b)
	var goal := ty * W + tx
	var start := b.ty * W + b.tx
	if room[goal] == 0:
		return []
	if start == goal:
		return [Vector2i(tx, ty)]
	var from := PackedInt32Array()   # breadth first from the goal, so that each tile knows the next one toward it
	from.resize(W * H)
	from.fill(-1)
	from[goal] = goal
	var queue := PackedInt32Array([goal])
	var qi := 0
	while qi < queue.size() and from[start] == -1:
		var k := queue[qi]
		qi += 1
		var x := k % W
		var y := k / W
		for d in [[1, 0], [0, 1], [-1, 0], [0, -1], [1, 1], [-1, -1], [1, -1], [-1, 1]]:
			var nx: int = x + d[0]
			var ny: int = y + d[1]
			if nx < 0 or ny < 0 or nx >= W or ny >= H:
				continue
			var n := ny * W + nx
			if from[n] != -1 or (room[n] == 0 and n != start):
				continue
			if d[0] != 0 and d[1] != 0 and (room[y * W + nx] == 0 or room[ny * W + x] == 0):
				continue   # it does not squeeze round a corner
			from[n] = k
			queue.append(n)
	if from[start] == -1:
		return []
	var tiles: Array = []
	var k := start
	while k != goal:
		k = from[k]
		tiles.append(Vector2i(k % W, k / W))
	var out: Array = []
	var at := Vector2i(b.tx, b.ty)
	var i := 0
	while i < tiles.size():
		var far := i
		while far + 1 < tiles.size() and _clear_line(room, at, tiles[far + 1]):
			far += 1
		out.append(tiles[far])
		at = tiles[far]
		i = far + 1
	return out


## Whether every top-left tile on the straight line between two has room.
func _clear_line(room: PackedByteArray, a: Vector2i, b: Vector2i) -> bool:
	var n := 2 * maxi(absi(b.x - a.x), absi(b.y - a.y))
	for i in range(1, n + 1):
		var x := (2 * n * a.x + 2 * i * (b.x - a.x) + n)
		var y := (2 * n * a.y + 2 * i * (b.y - a.y) + n)
		if room[(y / (2 * n)) * W + x / (2 * n)] == 0:
			return false
	return true


## Why building b may not be sent to settle with its top-left at (tx, ty), "" when it may.
func _walk_error(p: int, b: Ent, tx: int, ty: int) -> String:
	if tx < 0 or ty < 0 or tx + b.w > W or ty + b.h > H:
		return "off the map"
	for yy in range(ty, ty + b.h):
		for xx in range(tx, tx + b.w):
			if players[p].explored[yy * W + xx] == 0:
				return "you have not seen that ground"
	if _room_for(b)[ty * W + tx] == 0:
		return "that ground is taken"
	if _street(b, tx, ty).is_empty():
		return "no street that leads there is wide enough"
	return ""


func _set_block(b: Ent, v: int) -> void:
	if b.type == Decoys.TANK:
		return   # a tank does not close a tile to traffic
	for yy in range(b.ty, b.ty + b.h):
		for xx in range(b.tx, b.tx + b.w):
			block[yy * W + xx] = v


## Building b gets up and walks to (tx, ty), or turns there when it is on its way already.
func _rise(b: Ent, tx: int, ty: int) -> void:
	b.way = _street(b, tx, ty)
	b.to_tx = tx
	b.to_ty = ty
	if b.walking:
		return
	_set_block(b, 0)
	b.walking = true
	b.acls = ARMOR_CODES.armoured   # on its legs it is a machine: what hurts tanks hurts it
	b.target = -1
	if b.dropoff:
		_invalidate_drops(b.owner)
	_event("rise", b.x, b.y, {"to": b.id, "owner": b.owner, "unit_type": b.type, "tx": float(tx) + b.w * 0.5, "ty": float(ty) + b.h * 0.5})


## Everything of the Caravan's that is on its legs walks on; what has arrived settles, on the nearest free ground when its place
## was taken meanwhile. When something new stands in the street it looks for another way.
func _stride() -> void:
	for b: Ent in _order:
		if not b.walking or not b.alive or b.still_until > tick:     # one that burst on the way stands there (docs/pressure.md)
			continue
		if b.way.is_empty():
			if tick % 20 == 0:
				var at := _free_ground(b, b.to_tx, b.to_ty)
				if at.x >= 0:
					b.to_tx = at.x
					b.to_ty = at.y
					b.way = _street(b, at.x, at.y)
			continue
		var next: Vector2i = b.way[0]
		if not _room_at(b, next.x, next.y):
			b.way = _street(b, b.to_tx, b.to_ty)   # empty: it waits, and settles nearby if the place stays taken
			continue
		var gx := next.x * MT + b.w * MT / 2
		var gy := next.y * MT + b.h * MT / 2
		var dx := gx - b.x
		var dy := gy - b.y
		var d := isqrt(dx * dx + dy * dy)
		var spd := b.walk_speed * (100 + (int(tdata["long_strides"].walk_pct) if _tech_done(b.owner, "long_strides") else 0)) / 100
		if d > 0:
			b.fx = dx
			b.fy = dy
		if d > spd:
			b.x += dx * spd / d
			b.y += dy * spd / d
		else:
			b.x = gx
			b.y = gy
			b.way.pop_front()
		b.tx = clampi((b.x - b.w * MT / 2 + MT / 2) / MT, 0, W - b.w)
		b.ty = clampi((b.y - b.h * MT / 2 + MT / 2) / MT, 0, H - b.h)
		if b.way.is_empty() and b.tx == b.to_tx and b.ty == b.to_ty:
			_settle(b)


func _room_at(b: Ent, tx: int, ty: int) -> bool:
	for yy in range(ty, ty + b.h):
		for xx in range(tx, tx + b.w):
			if block[yy * W + xx] != 0:
				return false
	return true


func _settle(b: Ent) -> void:
	b.walking = false
	b.acls = ARMOR_CODES.structure
	b.ab_ready = tick + (0 if _tech_done(b.owner, "long_strides") else b.ab_cd)
	_set_block(b, 2)
	_evict_units(b)
	_event("settle", b.x, b.y, {"to": b.id, "owner": b.owner, "unit_type": b.type})
	if b.dropoff:
		_invalidate_drops(b.owner)
		for u: Ent in _order:   # those who had nowhere to bring their brass go back to work
			if u.alive and u.owner == b.owner and u.carry_cap > 0 and u.order == O_IDLE:
				var n := _free_node(u, -1)
				if n != null:
					_start_gather(u, n.id)


## The free ground for b nearest to a top-left tile, (-1,-1) when there is none within the settling distance.
func _free_ground(b: Ent, tx: int, ty: int) -> Vector2i:
	var best := Vector2i(-1, -1)
	var bd := 1 << 62
	var r := int(Caravan.data().walk.settle)
	for y in range(maxi(0, ty - r), mini(H - b.h, ty + r) + 1):
		for x in range(maxi(0, tx - r), mini(W - b.w, tx + r) + 1):
			var d := (x - tx) * (x - tx) + (y - ty) * (y - ty)
			if d < bd and _room_at(b, x, y):
				bd = d
				best = Vector2i(x, y)
	return best


## How far a link of player p's chain may be from the one before, and how far one of their things lights the ground.
func _lamp_reach(p: int) -> int:
	return int(bdata[Lamplighters.LAMP].anchor_radius) + (int(tdata["long_chain"].reach_add) if _tech_done(p, "long_chain") else 0)


func _light_radius(e: Ent) -> int:
	var r := int(Lamplighters.data().light.get(e.type, 0))
	return r + (int(tdata["long_chain"].light_add) if e.type == Lamplighters.LAMP and _tech_done(e.owner, "long_chain") else 0)


## The chain, four times a second: from every finished headquarters and Gasholder outward, from lamp to lamp. A lamp nothing
## reaches goes dark and hardly sees.
func _light_chain() -> void:
	for p: Player in players:
		if p.faction != Lamplighters.FACTION:
			continue
		var from: Array = []
		var dark: Array = []
		for e: Ent in _order:
			if e.alive and e.owner == p.idx and e.kind == K_BUILDING and e.done:
				if e.type == "hq" or e.type == "depot":
					from.append(e)
				elif e.type == Lamplighters.LAMP:
					dark.append(e)
		var r := _lamp_reach(p.idx)
		while not from.is_empty() and not dark.is_empty():
			var a: Ent = from.pop_back()
			var rest: Array = []
			for l: Ent in dark:
				if (l.x - a.x) * (l.x - a.x) + (l.y - a.y) * (l.y - a.y) <= r * r:
					_set_lamp(l, true)
					from.append(l)
				else:
					rest.append(l)
			dark = rest
		for l: Ent in dark:
			_set_lamp(l, false)


func _set_lamp(l: Ent, on: bool) -> void:
	l.vision = _light_radius(l) if on else int(Lamplighters.data().dark_sight)
	if l.lit != on:
		l.lit = on
		_event("lamp", l.x, l.y, {"to": l.id, "owner": l.owner, "unit_type": l.type, "on": on})


## What burns this tick, and what the light does: their units mend in it, enemies burn where a flare lies.
func _lamplighters_tick() -> void:
	if tick % 5 == 0:
		_light_chain()
	var d := Lamplighters.data()
	_flares = _flares.filter(func(f): return f[2] > tick)
	_lights.clear()
	for e: Ent in _order:
		if e.alive and e.owner >= 0 and e.done and _is_lamplighter(e.owner) and (e.type != Lamplighters.LAMP or e.lit):
			var r := _light_radius(e)
			if r > 0:
				_lights.append([e.x, e.y, r * r, _team[e.owner]])
	var fr := int(d.flare.radius)
	for f in _flares:
		_lights.append([f[0], f[1], fr * fr, _team[f[3]]])
	if tick % int(d.inside.mend_ticks) == 0:
		for e: Ent in _order:
			if e.alive and e.kind == K_UNIT and e.owner >= 0 and e.hp < e.max_hp and _is_lamplighter(e.owner) and _in_light(e):
				e.hp = mini(e.max_hp, e.hp + int(d.inside.mend_hp) + (int(tdata["limelight"].mend_add) if _tech_done(e.owner, "limelight") else 0))
	if tick % int(d.flare.burn_ticks) == 0:
		for f in _flares:
			for e: Ent in _order:
				if e.alive and e.kind == K_UNIT and not e.flying and is_foe(f[3], e.owner) and (e.x - f[0]) * (e.x - f[0]) + (e.y - f[1]) * (e.y - f[1]) <= fr * fr:
					_damage(e, int(d.flare.burn_hp) + e.armor, f[3], -1)


## Whether e stands in light of its own side.
func _in_light(e: Ent) -> bool:
	var t := _team[e.owner]
	return _lights.any(func(l): return l[3] == t and (e.x - l[0]) * (e.x - l[0]) + (e.y - l[1]) * (e.y - l[1]) <= l[2])


## observe().light, for a seat that plays the Lamplighters: how far the next lamp may stand (tiles), and which are out.
func _light_obs(p: int) -> Dictionary:
	var lamps := _order.filter(func(e): return e.alive and e.done and e.owner == p and e.type == Lamplighters.LAMP)
	return {"reach": _f1(_lamp_reach(p)), "lamps": lamps.size(), "dark": lamps.filter(func(e): return not e.lit).map(func(e): return e.id)}


## Percent of its damage a Lamplighters' unit does from where it stands.
func _light_pct(u: Ent) -> int:
	var d := Lamplighters.data()
	if not _in_light(u):
		return 100 + int(d.outside.dmg_pct)
	return 100 + light_pct + (int(tdata["limelight"].inside_dmg_pct) if _tech_done(u.owner, "limelight") else 0)


## A finished Searchlight of p's side finds airships far beyond what it can shoot at.
func _searched(p: int, e: Ent) -> bool:
	if _beams_at != Vector2i(tick, next_id):     # asked for every airship and seat: the few Searchlights are picked out once a tick
		_beams_at = Vector2i(tick, next_id)
		_beams = _order.filter(func(b): return b.type == "turret" and b.owner >= 0 and _is_lamplighter(b.owner))
	var r := int(Lamplighters.data().air_sight)
	for b: Ent in _beams:
		if b.alive and b.done and _team[b.owner] == _team[p] and (b.x - e.x) * (b.x - e.x) + (b.y - e.y) * (b.y - e.y) <= r * r:
			return true
	return false


var _beams: Array = []                  # the Lamplighters' Searchlights, standing or going up
var _beams_at := Vector2i(-1, -1)       # when they were picked out: tick, and the next id, which moves with everything new


## Airships (docs/airships.md): one more unit type and one more armour class.
func _init_airships() -> void:
	airships = true
	udata = udata.duplicate()
	udata[Airships.TYPE] = Airships.unit()
	udata = Sides.numbers(udata, "units", sides_version)
	unit_types = unit_types + [Airships.TYPE]
	army_types.append(Airships.TYPE)
	var d := Airships.data()
	for wk in dmg_table:
		dmg_table[wk].append(int(d.damage.get(wk, 100)))
	for wk in ["bomb", "crash"]:
		dmg_table[wk] = [int(d[wk].light), int(d[wk].armoured), int(d[wk].structure), int(d[wk].gasbag)]


## v2 map: no `map` -> rules.default_map; "pool" -> rules.map_pool[seed % len(pool)]; "new" -> made from the seed
## (docs/generated-maps.md).
## With three or four seats both come from rules.seat_maps, which knows the maps with that many starts.
func _v2_map_choice(cfg: Dictionary) -> Variant:
	var m = cfg.get("map", null)
	var roomy := _seat_maps(rules, cfg.get("players", []))
	if m == null or (m is String and m == ""):
		m = String(rules.get("default_map", "district_two")) if roomy.is_empty() else String(roomy[0])
	if m is String and m == "pool":
		var pool = rules.get("map_pool", []) if roomy.is_empty() else roomy
		if pool is Array and not pool.is_empty():
			m = String(pool[posmod(seed_value, pool.size())])
		else:
			m = String(rules.get("default_map", "district_two"))
	if m is String and MapGen.asks(m):
		var pl: Variant = cfg.get("players", [])
		var n := clampi(pl.size() if pl is Array else 2, 2, MAX_SEATS)
		var made := MapGen.grant(m, seed_value, n, n == 4 and _by_team(pl).values() == [2, 2])
		if made.has("error"):
			setup_error = made["error"]
			push_error("Sim: " + setup_error)
			return String(rules.get("default_map", "district_two"))
		m = made["map"]
		cfg["map"] = m    # whoever records this match (trace, replay) records the map itself, not how it was made
	return m


## How many seats each named team has.
static func _by_team(pcfg: Variant) -> Dictionary:
	var by_team := {}
	for p in pcfg if pcfg is Array else []:
		var t := str(p.get("team", "")) if p is Dictionary else ""
		if t != "":
			by_team[t] = int(by_team.get(t, 0)) + 1
	return by_team


## rules.seat_maps for these players: [] for two seats. A two against two has its own order of preference.
static func _seat_maps(r: Dictionary, pcfg: Variant) -> Array:
	if not (pcfg is Array) or pcfg.size() < 3:
		return []
	var by_team := _by_team(pcfg)
	var sm: Dictionary = r.get("seat_maps", {})
	if pcfg.size() == 4 and by_team.values() == [2, 2] and sm.has("2v2"):
		return sm["2v2"]
	return sm.get(str(mini(pcfg.size(), MAX_SEATS)), [])


func _load_map(m: Dictionary) -> void:
	map_name = String(m.get("name", "map"))
	W = int(m.get("width", 64))
	H = int(m.get("height", 64))
	block.resize(W * H)
	block.fill(0)
	deco.resize(W * H)
	deco.fill(0)
	var rows: Array = m.get("tiles", [])
	for y in mini(H, rows.size()):
		var row := String(rows[y])
		for x in mini(W, row.length()):
			var c := row[x]
			if c == "#" or c == "=":   # built over, or water: nothing on the ground goes there
				block[y * W + x] = 1
			elif c == "~":
				deco[y * W + x] = 1
	pf = Pathfinder.new()
	pf.setup(W, H)
	_path_steps = maxi(PATH_STEPS, W * H * 3 / 5) if m.has("gen") else PATH_STEPS
	_cw = (W + 7) / 8
	_ch = (H + 7) / 8
	_cells.clear()
	for i in _cw * _ch:
		_cells.append([])
	_all_visible.resize(W * H)
	_all_visible.fill(1)


## Teams from players[].team (any text or number; the same one means allies, none means alone).
func _init_teams(pcfg: Array, n: int) -> void:
	_team = PackedInt32Array()
	var lead := {}
	for i in n:
		var t = pcfg[i].get("team", null) if v2 and i < pcfg.size() and pcfg[i] is Dictionary else null
		if t == null or str(t) == "":
			_team.append(i)
			continue
		if not lead.has(str(t)):
			lead[str(t)] = i
		_team.append(lead[str(t)])
	var sides := {}
	for t in _team:
		sides[t] = true
	if sides.size() < 2:
		setup_error = "every seat is on the same team, so there is nobody to play against"
		push_warning("Sim: " + setup_error)
		for i in n:
			_team[i] = i
	# a newer faction is told to models in the "seats" block, so its matches of two have one as well
	multi = n > 2 or _team[n - 1] != n - 1 or pcfg.any(func(p): return v2 and p is Dictionary and factions.has(str(p.get("faction", ""))) and not CLASSIC.has(str(p.faction)))
	_budget.resize(n)
	_tiles.resize(n)


## Which of the map's starts each seat takes: players[].start when every seat names its own, else the map's "layouts"
## for this many seats ("2v2": the first team's starts, then the second's), else in order.
func _seat_starts(n_starts: int) -> Array:
	var n := players.size()
	var pcfg: Array = config.get("players", [])
	var own := []
	for i in n:
		var st = pcfg[i].get("start", null) if v2 and i < pcfg.size() and pcfg[i] is Dictionary else null
		if st != null and int(st) >= 0 and int(st) < n_starts and not own.has(int(st)):
			own.append(int(st))
	if own.size() == n:
		return own
	var lay: Dictionary = _map_data.get("layouts", {})
	var seats := range(n)
	var a := _members(_team[0])
	if n == 4 and a.size() == 2 and _members(_team[(range(4).filter(func(p): return not a.has(p)))[0]]).size() == 2 and lay.has("2v2"):
		seats = a + seats.filter(func(p): return not a.has(p))
		lay = {str(n): lay["2v2"]}
	var where: Array = lay.get(str(n), range(n))
	var out := []
	out.resize(n)
	for k in n:
		out[seats[k]] = int(where[k]) if k < where.size() else k
	return out


func _setup_start() -> void:
	var starts: Array = _map_data.get("starts", [{"x": 8, "y": 8}, {"x": W - 8, "y": H - 8}])
	if starts.size() < players.size():
		setup_error = "map %s has %d starts, the match has %d seats" % [map_name, starts.size(), players.size()]
		push_error("Sim: " + setup_error)
		return
	var hw := int(bdata["hq"]["w"])
	var hh := int(bdata["hq"]["h"])
	var hqs := []
	var where := _seat_starts(starts.size())
	_where = where
	_init_frames(where)
	for i in players.size():
		var s: Dictionary = starts[where[i]]
		var p: Player = players[i]
		p.start_x = int(s["x"])
		p.start_y = int(s["y"])
		var b := _spawn_building(i, "hq", p.start_x - hw / 2, p.start_y - hh / 2, true)
		hqs.append(b)
	var nw := int(rules.get("start_workers", 4))
	for i in players.size():
		var b: Ent = hqs[i]
		var cx := W * MT / 2
		var cy := H * MT / 2
		for k in nw:
			var pt := _spawn_point(b, cx, cy, k)
			_spawn_unit(i, "worker", pt.x, pt.y)
	_setup_resources()


## The map's brass nodes, then (v2) its masts and sites. Part of the normal start; a scenario calls it after
## spawning its own entities.
func _setup_resources() -> void:
	for r in _map_data.get("resources", []):
		var e := Ent.new()
		e.id = next_id
		next_id += 1
		e.kind = K_RESOURCE
		e.type = String(r.get("type", "brass_node"))
		e.tcode = TYPE_CODES.get(e.type, 20)
		e.owner = -1
		e.tx = int(r["x"])
		e.ty = int(r["y"])
		e.w = 1
		e.h = 1
		e.x = e.tx * MT + MT / 2
		e.y = e.ty * MT + MT / 2
		e.amount = int(r.get("amount", 3000))
		e.hp = e.amount
		e.max_hp = e.amount
		e.yld = int(r.get("yield_pct", 100))
		block[e.ty * W + e.tx] = 3
		_add_ent(e)
	if v2:
		_setup_masts_and_sites()


## v2: masts are neutral map objects kept outside ents/_order (unit code never sees them). Their
## ids come from next_id after the resources; each blocks its 1x1 tile with block code 4.
func _setup_masts_and_sites() -> void:
	for mv in _map_data.get("masts", []):
		if not (mv is Dictionary):
			continue
		var m := Mast.new()
		m.id = next_id
		next_id += 1
		m.tx = clampi(int(mv.get("x", 0)), 0, W - 1)
		m.ty = clampi(int(mv.get("y", 0)), 0, H - 1)
		m.x = m.tx * MT + MT / 2
		m.y = m.ty * MT + MT / 2
		block[m.ty * W + m.tx] = 4
		masts.append(m)
		_mast_ids[m.id] = m
	sites = []
	for sv in _map_data.get("sites", []):
		if sv is Dictionary:
			sites.append({"x": int(sv.get("x", 0)), "y": int(sv.get("y", 0)), "kind": String(sv.get("kind", ""))})


func _add_ent(e: Ent) -> void:
	e.ox = e.x
	e.oy = e.y
	if e.owner >= 0:
		e.seq = players[e.owner].spawned
		players[e.owner].spawned += 1
	ents[e.id] = e
	_order.append(e)


func _stats_for(owner: int, type: String) -> Dictionary:
	var f: String = players[owner].faction if owner >= 0 else "hackers"
	if udata.has(type):
		return udata[type][f]
	return bdata[type][f]


## New units and sheet-metal tanks face the centre from their original ground.
## A push changes their position, not their heading.
func _face_centre(e: Ent) -> void:
	e.fx = W * MT / 2 - e.x
	e.fy = H * MT / 2 - e.y


func _spawn_unit(owner: int, type: String, x: int, y: int, faction: String = "", parts: Array = []) -> Ent:
	var f := faction if faction != "" else String(players[owner].faction)
	var st: Dictionary = udata[type][f]
	var mech := mechs and Mechs.is_chassis(type)
	if mech:
		st = Mechs.stats(type, f, parts)   # docs/mechs.md: chassis + parts
	var u := Ent.new()
	u.id = next_id
	next_id += 1
	u.owner = owner
	u.kind = K_UNIT
	u.type = type
	u.tcode = TYPE_CODES[type]
	u.faction = f
	u.x = x
	u.y = y
	u.hp = int(st["hp"])
	u.max_hp = u.hp
	u.armor = int(st.get("armor", 0))
	u.vision = int(st.get("vision", 6000))
	u.cost = int(st.get("cost", 0))
	u.pop = int(st.get("pop", 1))
	u.speed = int(st.get("speed", 100))
	u.radius = int(st.get("radius", 300))
	u.dmg = int(st.get("dmg", 0))
	u.rng = int(st.get("range", 0))
	u.cd_max = int(st.get("cooldown", 0))
	u.proj_ticks = int(st.get("projectile_ticks", 0))
	u.splash = int(st.get("splash", 0))
	u.splash_pct = int(st.get("splash_pct", 0))
	u.bld_pct = int(st.get("building_pct", 100))
	u.slow_pct = int(st.get("slow_pct", 0))
	u.slow_ticks = int(st.get("slow_ticks", 0))
	u.carry_cap = int(st.get("carry", 0))
	u.gather_ticks = int(st.get("gather_ticks", 40))
	u.ability = String(st.get("ability", ""))
	u.ab_range = int(st.get("ability_range", 0))
	u.ab_cd = int(st.get("ability_cooldown", 0))
	u.ab_pcd = int(st.get("ability_player_cooldown", 0))
	u.last_x = x
	u.last_y = y
	_face_centre(u)
	if mech:
		u.parts = parts.duplicate()
		u.base = st
	if v2:
		u.acls = int(ARMOR_CODES.get(String(st.get("armor_class", udata[type].get("armor_class", "light"))), 0))
		u.wpn = String(st.get("weapon", ""))
		u.min_rng = int(st.get("min_range", 0))
		u.flying = bool(st.get("flying", false))
		u.drive_by = bool(st.get("drive_by", false))
		u.notice = int(st.get("notice", 0))
		u.wreck_ticks = int(st.get("wreck_ticks", 0))
		u.dropoff = bool(st.get("dropoff", false))
		u.pop_prov = int(st.get("pop_provided", 0))
		u.jam_ticks = int(st.get("jam_ticks", 0))
		u.ab_cost = int(st.get("ability_cost", 0))
		u.ab_req = String(st.get("ability_requires_tech", ""))
		u.valved = pressure and Pressure.has_valve(type)
		if owner >= 0 and not players[owner].fx.is_empty():
			_recompute(u, false)
			u.hp = u.max_hp
	_add_ent(u)
	if u.dropoff:
		_invalidate_drops(owner)
	return u


func _spawn_building(owner: int, type: String, tx: int, ty: int, complete: bool) -> Ent:
	var f: String = players[owner].faction
	var st: Dictionary = bdata[type][f]
	var b := Ent.new()
	b.id = next_id
	next_id += 1
	b.owner = owner
	b.kind = K_BUILDING
	b.type = type
	b.tcode = TYPE_CODES[type]
	b.guise = Decoys.COVER.get(type, "")
	if type == Decoys.TANK:
		b.radius = int(udata.tank[f].radius)
	b.faction = f
	b.tx = tx
	b.ty = ty
	b.w = int(bdata[type]["w"])
	b.h = int(bdata[type]["h"])
	b.x = tx * MT + b.w * MT / 2
	b.y = ty * MT + b.h * MT / 2
	if type == Decoys.TANK:
		_face_centre(b)
	b.max_hp = int(st["hp"])
	b.armor = int(st.get("armor", 0))
	b.vision = int(st.get("vision", 6000))
	b.cost = int(st.get("cost", 0))
	b.btotal = maxi(1, int(st.get("build_ticks", 1)))
	b.trains = bdata[type].get("trains", [])
	b.dmg = int(st.get("dmg", 0))
	b.rng = int(st.get("range", 0))
	b.cd_max = int(st.get("cooldown", 0))
	b.proj_ticks = int(st.get("projectile_ticks", 0))
	b.done = complete
	if complete:
		b.hp = b.max_hp
		b.bprog = b.btotal
	else:
		b.hp = maxi(1, b.max_hp / 10)
		b.bprog = 0
	if v2:
		_init_building_v2(b, st)
	_set_block(b, 2)
	if type == "hq":
		players[owner].hq_alive += 1
	_add_ent(b)
	if type != Decoys.TANK:
		_evict_units(b)
	if v2 and complete and b.dropoff:
		_invalidate_drops(owner)
	return b


## v2 building fields: per-faction `trains` override, research list, drop-off / pop, ability,
## stealth, weapon and armour class; then done-tech effects (Fortress turret hp/range).
func _init_building_v2(b: Ent, st: Dictionary) -> void:
	var bt: Dictionary = bdata[b.type]
	b.acls = int(ARMOR_CODES.get(String(bt.get("armor_class", "structure")), 2))
	b.wpn = String(st.get("weapon", ""))
	b.trains = st.get("trains", bt.get("trains", []))
	if mechs:
		b.trains = b.trains.duplicate()
		for id in Mechs.chassis_ids():
			if Mechs.built_at(id) == b.type and not b.trains.has(id):
				b.trains.append(id)
	if airships and String(Airships.unit().trained_at) == b.type and Airships.flown_by(b.faction):
		b.trains = b.trains + [Airships.TYPE]
	b.researches = st.get("researches", [])
	b.dropoff = bool(bt.get("dropoff", false))
	b.pop_prov = int(bt.get("pop_provided", 0))
	b.stealth = int(bt.get("stealth_radius", 0))
	b.ability = String(st.get("ability", ""))
	b.ab_cd = int(st.get("ability_cooldown", 0))
	b.ab_cost = int(st.get("ability_cost", 0))
	b.ab_req = String(st.get("ability_requires_tech", ""))
	b.ab_range = int(st.get("ability_range", 0))
	b.sweep_r = int(st.get("sweep_radius", 0))
	b.sweep_t = int(st.get("sweep_ticks", 0))
	b.walk_speed = int(st.get("walk_speed", 0))
	b.valved = pressure and Pressure.has_valve(b.type)
	if b.owner >= 0 and not players[b.owner].fx.is_empty():
		_recompute(b, false)
		b.hp = b.max_hp if b.done else maxi(1, b.max_hp / 10)


## Pick an open tile on the ring around building b, closest to (px,py); k spreads multiple spawns.
func _spawn_point(b: Ent, px: int, py: int, k: int = 0) -> Vector2i:
	var cands: Array = []
	for yy in range(b.ty - 1, b.ty + b.h + 1):
		for xx in range(b.tx - 1, b.tx + b.w + 1):
			if xx >= b.tx and xx < b.tx + b.w and yy >= b.ty and yy < b.ty + b.h:
				continue
			if is_blocked(xx, yy):
				continue
			var cx := xx * MT + MT / 2
			var cy := yy * MT + MT / 2
			var d := (cx - px) * (cx - px) + (cy - py) * (cy - py)
			cands.append([d, _midx(b.owner, yy * W + xx)])
	if cands.is_empty():
		return Vector2i(b.x, b.y + b.h * MT / 2 + MT / 2)
	cands.sort()
	var pick: Array = cands[k % cands.size()]
	var idx: int = _abs_idx(b.owner, pick[1])
	return Vector2i((idx % W) * MT + MT / 2, (idx / W) * MT + MT / 2)


## Move units out of a freshly blocked footprint to the nearest open tile.
func _evict_units(b: Ent) -> void:
	for e: Ent in _order:
		if not e.alive or not _can_be_pushed(e) or e.flying:
			continue
		var t := _tile_of_p(e.x, e.y, e.owner)
		if block[t] == 0:
			continue
		var np := _nearest_open(t % W, t / W, -1, -1, e.owner)
		if np.x >= 0:
			e.x = np.x * MT + MT / 2
			e.y = np.y * MT + MT / 2
			e.ox = e.x
			e.oy = e.y
			if e.type == Decoys.TANK:
				e.tx = np.x
				e.ty = np.y
			if e.order != O_IDLE:
				e.need_path = true


## Nearest open tile to (tx,ty) (tile coords; measured from that tile's centre).
func _nearest_open(tx: int, ty: int, rx: int = -1, ry: int = -1, owner: int = 0) -> Vector2i:
	return _nearest_open_pt(tx * MT + MT / 2, ty * MT + MT / 2, rx, ry, owner)


## Each seat's frame, from the map's "frames" (one per start; maps without it have two starts, the second a half turn
## from the first).
func _init_frames(where: Array) -> void:
	var fr = _map_data.get("frames", null)
	_frame = PackedInt32Array()
	for i in players.size():
		var f := FRAME_SAME if where[i] == 0 else FRAME_HALF_TURN
		if fr is Array and where[i] < fr.size():
			f = int(fr[where[i]][0]) | (int(fr[where[i]][1]) << 1) | (int(fr[where[i]][2]) << 2)
		_frame.append(f)
		if f == FRAME_SAME or f == FRAME_HALF_TURN or _to_rel.has(f):
			continue
		var rel := PackedInt32Array()
		var abs_ := PackedInt32Array()
		rel.resize(W * H)
		abs_.resize(W * H)
		for y in H:
			for x in W:
				var r := _rel_corner(f, x, y, 1, 1)
				var ri := r.y * (H if (f & 1) == 1 else W) + r.x
				rel[y * W + x] = ri
				abs_[ri] = y * W + x
		_to_rel[f] = rel
		_to_abs[f] = abs_


## Top-left tile, in frame f, of the w x h rectangle whose top-left map tile is (x, y).
func _rel_corner(f: int, x: int, y: int, w: int, h: int) -> Vector2i:
	if (f & 2) != 0:
		x = W - w - x
	if (f & 4) != 0:
		y = H - h - y
	return Vector2i(y, x) if (f & 1) == 1 else Vector2i(x, y)


## The way back: the map tile of a rectangle that is w x h on the map and has its top-left at (x, y) in frame f.
func _abs_corner(f: int, x: int, y: int, w: int, h: int) -> Vector2i:
	if (f & 1) == 1:
		var k := x
		x = y
		y = k
	return Vector2i(W - w - x if (f & 2) != 0 else x, H - h - y if (f & 4) != 0 else y)


## Player-relative tile index for tie-breaking: every seat sees the map from its own start (player 1 of a two-player
## map sees it rotated 180 degrees), so on a symmetric map all resolve every tie the same way (no built-in side advantage).
func _midx(owner: int, idx: int) -> int:
	if owner < 0:
		return idx
	var f := _frame[owner]
	return W * H - 1 - idx if f == FRAME_HALF_TURN else (idx if f == FRAME_SAME else _to_rel[f][idx])


## The map tile of a player-relative index (the way back from _midx).
func _abs_idx(owner: int, rel: int) -> int:
	if owner < 0:
		return rel
	var f := _frame[owner]
	return W * H - 1 - rel if f == FRAME_HALF_TURN else (rel if f == FRAME_SAME else _to_abs[f][rel])


## Nearest open tile to the exact point (px,py) in milli-tiles, by continuous distance from the
## point; ties go to the tile closest to the reference point (rx,ry) (e.g. the approaching group).
## Using the exact point (not its floored tile) keeps the choice mirror-symmetric for both players.
func _nearest_open_pt(px: int, py: int, rx: int = -1, ry: int = -1, owner: int = 0) -> Vector2i:
	if rx < 0:
		rx = px
		ry = py
	var tx := clampi(px / MT, 0, W - 1)
	var ty := clampi(py / MT, 0, H - 1)
	var best := Vector2i(-1, -1)
	var bd := 1 << 62
	var bi := 1 << 30
	var found_r := -1
	for r in range(0, 14):
		if found_r >= 0 and r > found_r + 1:
			break
		for yy in range(ty - r, ty + r + 1):
			for xx in range(tx - r, tx + r + 1):
				if absi(xx - tx) != r and absi(yy - ty) != r:
					continue
				if is_blocked(xx, yy):
					continue
				var cx := xx * MT + MT / 2
				var cy := yy * MT + MT / 2
				var d := ((cx - px) * (cx - px) + (cy - py) * (cy - py)) / 1000 * 100000000 + ((cx - rx) * (cx - rx) + (cy - ry) * (cy - ry)) / 1000
				var mi := _midx(owner, yy * W + xx)
				if d < bd or (d == bd and mi < bi):
					bd = d
					bi = mi
					best = Vector2i(xx, yy)
					if found_r < 0:
						found_r = r
	return best


# ================================================================ math helpers

static func isqrt(n: int) -> int:
	if n <= 0:
		return 0
	# float sqrt is only a seed; the integer correction below makes the result exactly floor(sqrt(n)).
	var r := int(sqrt(float(n)))
	while r * r > n:
		r -= 1
	while (r + 1) * (r + 1) <= n:
		r += 1
	return r


static func _mix(hsh: int, v: int) -> int:
	return ((hsh ^ (v & 0xFFFFFFFF)) * 16777619) & 0xFFFFFFFF


## Player-relative tile of a point: identical to _tile_of except exactly on a tile edge, where a
## seat that counts an axis from the far side takes the lower tile (the mirror image of player 0's floor).
## Used wherever a point is mapped to a tile on a player's behalf, so all sides resolve edge cases identically.
func _tile_of_p(x: int, y: int, owner: int) -> int:
	var tx := clampi(x / MT, 0, W - 1)
	var ty := clampi(y / MT, 0, H - 1)
	if owner >= 0:
		var f := _frame[owner]
		if (f & 2) != 0 and x % MT == 0 and tx > 0:
			tx -= 1
		if (f & 4) != 0 and y % MT == 0 and ty > 0:
			ty -= 1
	return ty * W + tx


func _tile_of(x: int, y: int) -> int:
	var tx := clampi(x / MT, 0, W - 1)
	var ty := clampi(y / MT, 0, H - 1)
	return ty * W + tx


## A sheet-metal tank is built as a site, but occupies the same target as a tank.
## Otherwise the attacker's route or choice of target can give the disguise away.
static func _unit_target(e: Ent) -> bool:
	return e.kind == K_UNIT or e.type == Decoys.TANK


## Distance from unit u's centre to entity e (edge distance for buildings/resources, minus radius for units).
func _dist_to(u: Ent, e: Ent) -> int:
	if _unit_target(e):
		var dx := e.ox - u.x
		var dy := e.oy - u.y
		return maxi(0, isqrt(dx * dx + dy * dy) - e.radius)
	return _footprint_distance(u, e)


## A builder works against a rectangular site even when enemies shoot at a tank silhouette.
func _footprint_distance(u: Ent, e: Ent) -> int:
	var x0 := e.tx * MT
	var y0 := e.ty * MT
	var cx := clampi(u.x, x0, x0 + e.w * MT)
	var cy := clampi(u.y, y0, y0 + e.h * MT)
	var ddx := cx - u.x
	var ddy := cy - u.y
	return isqrt(ddx * ddx + ddy * ddy)


static func _f1(v: int) -> float:
	# milli-tiles -> tiles rounded to 0.1, ties to even. Round-half-up would turn x.x5 into x.x+0.1 for
	# both players, i.e. opposite directions on a 180-degree mirrored map; half-to-even is symmetric
	# (v -> W*1000 - v) because every map width in tenths of a tile is even.
	var s := 1 if v >= 0 else -1
	var a := absi(v)
	var q := a / 100
	var r := a % 100
	if r > 50 or (r == 50 and (q & 1) == 1):
		q += 1
	return float(s * q) / 10.0


func _err(code: String, detail: String = "") -> Dictionary:
	if detail == "":
		return {"ok": false, "error": code}
	return {"ok": false, "error": code, "detail": detail}


func _event(type: String, x: int, y: int, extra: Dictionary = {}) -> void:
	var ev := {"tick": tick, "type": type, "x": float(x) / MT, "y": float(y) / MT}
	ev.merge(extra)
	if reports_on and Decoys.COVER.has(ev.get("unit_type", "")) and ents.has(ev.get("to", -1)):
		ev["_found_by"] = ents[ev.to].found_by   # event-time knowledge, removed in event_for
	_events.append(ev)


func _note(p: int, text: String) -> void:
	if p < 0:
		return
	var pl: Player = players[p]
	pl.notes.append([tick, text])
	if pl.notes.size() > 40:
		pl.notes = pl.notes.slice(pl.notes.size() - 30)


func _prune_events() -> void:
	var keep := int(rules.get("event_keep_ticks", 600))
	var cut := tick - keep
	var i := 0
	while i < _events.size() and int(_events[i]["tick"]) < cut:
		i += 1
	if i > 0:
		_events = _events.slice(i)


# ================================================================ commands

func _num(v) -> Variant:
	if v is int or v is float:
		return float(v)
	if v is String and (v.is_valid_float() or v.is_valid_int()):
		return float(v)
	return null


func _idv(v) -> int:
	if v is int:
		return v
	if v is float and v == floor(v):
		return int(v)
	if v is String and v.is_valid_int():
		return int(v)
	return -1


func _ids(v) -> Variant:
	if not (v is Array):
		var one := _idv(v)
		return [one] if one >= 0 else null
	var out: Array = []
	for item in v:
		var i := _idv(item)
		if i < 0:
			return null
		if not out.has(i):
			out.append(i)
	if out.is_empty():
		return null
	out.sort()
	return out


## Normalise a raw command into the canonical (logged) form. Returns Dictionary or an error String.
func _normalize(tool: String, c: Dictionary) -> Variant:
	var n := {"tool": tool}
	match tool:
		"move", "attack_move", "attack", "stop", "gather":
			var u = _ids(c.get("units", c.get("unit", null)))
			if u == null:
				return "units must be a non-empty list of ids"
			n["units"] = u
			if tool == "move" or tool == "attack_move":
				var x = _num(c.get("x"))
				var y = _num(c.get("y"))
				if x == null or y == null:
					return "x and y (tile coords) required"
				if x < 0 or y < 0 or x >= W or y >= H:
					return "x,y outside map 0..%d" % (W - 1)
				n["x"] = float(roundi(x * MT)) / MT
				n["y"] = float(roundi(y * MT)) / MT
			elif tool == "attack":
				var t := _idv(c.get("target"))
				if t < 0:
					return "target id required"
				n["target"] = t
			elif tool == "gather":
				var nd := _idv(c.get("node", c.get("target")))
				if nd < 0:
					return "node id required"
				n["node"] = nd
		"build":
			var uu = c.get("unit", null)
			if uu == null and c.get("units") is Array and not c["units"].is_empty():
				uu = c["units"][0]
			var ui := _idv(uu)
			if ui < 0:
				return "unit (worker id) required"
			n["unit"] = ui
			var b = c.get("building", "")
			if not (b is String) or not build_types.has(b):
				return "building must be one of %s" % [build_types]
			n["building"] = b
			var x = _num(c.get("x"))
			var y = _num(c.get("y"))
			if x == null or y == null:
				return "x and y (top-left tile ints) required"
			n["x"] = int(floor(x))
			n["y"] = int(floor(y))
		"train":
			var bi := _idv(c.get("building"))
			if bi < 0:
				return "building id required"
			n["building"] = bi
			var ut = c.get("unit", "")
			if not (ut is String) or not unit_types.has(ut):
				return "unit must be one of %s" % [unit_types]
			n["unit"] = ut
			var cnt = _num(c.get("count", 1))
			if cnt == null or cnt < 1 or cnt > 5:
				return "count must be 1..5"
			n["count"] = int(cnt)
			if mechs and Mechs.is_chassis(ut):
				# docs/mechs.md: the loadout, canonical (catalogue order); checked against the slots in _check_train_v2
				var lo = c.get("loadout", c.get("parts", null))
				if lo is String:
					lo = Array(String(lo).split(",", false)).map(func(v): return String(v).strip_edges())
				if not (lo is Array) or lo.is_empty():
					return "%s needs loadout: a list of part ids (%s)" % [ut, ", ".join(PackedStringArray(Mechs.part_ids()))]
				for v in lo:
					if not (v is String):
						return "loadout must list part ids (%s)" % ", ".join(PackedStringArray(Mechs.part_ids()))
				n["loadout"] = Mechs.canon(lo)
		"cancel":
			var bi := _idv(c.get("building"))
			if bi < 0:
				return "building id required"
			n["building"] = bi
			var ix = _num(c.get("index", 0))
			if ix == null or ix < 0:
				return "index must be >= 0"
			n["index"] = int(ix)
		"set_rally":
			var bi := _idv(c.get("building"))
			if bi < 0:
				return "building id required"
			n["building"] = bi
			if c.get("node") != null:
				var nd := _idv(c.get("node"))
				if nd < 0:
					return "bad node id"
				n["node"] = nd
			else:
				var x = _num(c.get("x"))
				var y = _num(c.get("y"))
				if x == null or y == null:
					return "x,y or node required"
				if x < 0 or y < 0 or x >= W or y >= H:
					return "x,y outside map"
				n["x"] = float(roundi(x * MT)) / MT
				n["y"] = float(roundi(y * MT)) / MT
		"use_ability":
			var ui := _idv(c.get("unit", c.get("units", [null])[0] if c.get("units") is Array and not c["units"].is_empty() else null))
			if ui < 0:
				return "unit id required"
			n["unit"] = ui
			var ab = c.get("ability", "")
			if not (ab is String) or ab == "":
				return "ability name required"
			n["ability"] = ab
			if c.get("target") != null:
				var t := _idv(c.get("target"))
				if t < 0:
					return "bad target id"
				n["target"] = t
			var x = _num(c.get("x"))
			var y = _num(c.get("y"))
			if x != null and y != null:
				n["x"] = float(roundi(x * MT)) / MT
				n["y"] = float(roundi(y * MT)) / MT
		"group":
			var op = c.get("op", "")
			if op != "set" and op != "recall":
				return "op must be set|recall"
			n["op"] = op
			var sl = _num(c.get("slot"))
			if sl == null or sl < 0 or sl > 9:
				return "slot must be 0..9"
			n["slot"] = int(sl)
			if op == "set":
				var u = _ids(c.get("units", null))
				if u == null:
					return "units required for set"
				n["units"] = u
		"research":
			var bi := _idv(c.get("building"))
			if bi < 0:
				return "building id required (your lab)"
			n["building"] = bi
			var tc = c.get("tech", "")
			if not (tc is String) or not tech_ids.has(tc):
				return "tech must be one of %s" % [tech_ids]
			n["tech"] = tc
	return n


func _ent_err(id: int, p: int = -1) -> String:
	# Orders on a remembered id give the same answer if it moved or died behind the fog.
	if reports_on and p >= 0:
		var seat: Player = players[p]
		if (seat.sightings.has(id) and seat.sightings[id][4] < tick) or (seat.known.has(id) and seat.known[id][5] < tick):
			return "not_visible"
	if ents.has(id) and ents[id].alive:
		return ""
	if _mast_ids.has(id):
		return "bad_args"    # a mast id is live but not an entity any command can act on
	if id > 0 and id < next_id:
		return "dead"
	return "no_such_entity"


## Validates a unit list. Dead or unknown ids are skipped (a controller's ids go stale between
## observing and the command being applied); the command fails with that error only when no
## listed unit is left. Live ids that are not own units still reject the whole command.
## ok result: {"ok": true, "units": live ids in order, "skipped": skipped ids}.
func _check_units(p: int, ids: Array) -> Dictionary:
	var live: Array = []
	var skipped: Array = []
	var first_err := ""
	var first_id := -1
	for id in ids:
		var e := _ent_err(id, p)
		if e == "not_visible":
			return _err(e, "unit %d" % id)
		if e == "bad_args":
			return _err("bad_args", "%d is a mast, not a unit" % id)
		if e != "":
			if first_err == "":
				first_err = e
				first_id = id
			skipped.append(id)
			continue
		var u := _appearance(p, ents[id])
		if u.kind != K_UNIT:
			return _err("bad_args", "%d is not a unit" % id)
		if u.owner != p:
			return _err("not_owner", "unit %d" % id)
		live.append(id)
	if live.is_empty():
		if first_err == "":
			return _err("bad_args", "no units listed")
		return _err(first_err, "unit %d" % first_id)
	return {"ok": true, "units": live, "skipped": skipped}


## Public result for a command checked with _check_units: drops the internal unit list and
## reports skipped ids only when there were some.
func _units_ok(r: Dictionary) -> Dictionary:
	var sk: Array = r.get("skipped", [])
	if sk.is_empty():
		return {"ok": true}
	return {"ok": true, "skipped": sk}


func _check_own_building(p: int, id: int) -> Dictionary:
	var e := _ent_err(id, p)
	if e != "":
		return _err(e, "building %d" % id)
	var b := _appearance(p, ents[id])
	if b.kind != K_BUILDING:
		return _err("bad_args", "%d is not a building" % id)
	if b.owner != p:
		return _err("not_owner", "building %d" % id)
	return {"ok": true}


func _has_done(p: int, type: String) -> bool:
	for e: Ent in _order:
		if e.alive and e.owner == p and e.kind == K_BUILDING and e.type == type and e.done:
			return true
	return false


func _pop_used(p: int) -> int:
	var n := 0
	for e: Ent in _order:
		if not e.alive or e.owner != p:
			continue
		if e.kind == K_UNIT:
			n += e.pop
		elif e.kind == K_BUILDING:
			for q in e.queue:
				n += int(udata[q][e.faction]["pop"])
	return n


func pop_cap(_p: int) -> int:
	if v2:
		return _pop_cap_v2(_p)
	return int(rules.get("pop_cap", 40))


## v2: pop cap = min(rules.pop_max, sum of pop_provided over finished own buildings).
func _pop_cap_v2(p: int) -> int:
	var n := 0
	for e: Ent in _order:
		if e.alive and e.owner == p and e.pop_prov > 0 and e.done:
			n += e.pop_prov
	return mini(int(rules.get("pop_max", 60)), n)


## Placement error code ("" = ok) for building `type` with top-left (tx,ty) for player p.
func placement_error(p: int, type: String, tx: int, ty: int) -> String:
	if not bdata.has(type):
		return "bad_args"
	if v2 and not bdata[type].has(players[p].faction):
		return "bad_args"
	var bw := int(bdata[type]["w"])
	var bh := int(bdata[type]["h"])
	if tx < 0 or ty < 0 or tx + bw > W or ty + bh > H:
		return "bad_placement"
	var ex: PackedByteArray = players[p].explored
	if reports_on:
		for own: Ent in _order:
			if own.owner == p and own.alive and own.type == Decoys.TANK and own.tx >= tx and own.tx < tx + bw and own.ty >= ty and own.ty < ty + bh:
				return "bad_placement"
	for yy in range(ty, ty + bh):
		for xx in range(tx, tx + bw):
			var k := yy * W + xx
			if block[k] != 0 or ex[k] == 0:
				return "bad_placement"
	if v2 and not _anchored(p, type, tx, ty):
		return "bad_placement"
	return ""


## v2 refinery: percent bonus on brass delivered to depot d, 0 unless a finished refinery of d's owner stands within
## its refine_radius (centre to centre). Bonuses do not stack: the best refinery counts.
func _refine_pct(d: Ent) -> int:
	var best := 0
	for e: Ent in _order:
		if e.alive and e.owner == d.owner and e.kind == K_BUILDING and e.done and e.type == "refinery":
			var bd: Dictionary = bdata["refinery"]
			var r := int(bd.get("refine_radius", 0))
			var dx := e.x - d.x
			var dy := e.y - d.y
			if dx * dx + dy * dy <= r * r:
				best = maxi(best, int(bd.get("refine_pct", 0)))
	return best


func _anchors(p: int, type: String) -> Array:
	return bdata[type].get(players[p].faction, {}).get("anchor_types", bdata[type].get("anchor_types", ["hq"]))


## v2 anchor rule (turret): the footprint centre must be within bdata[type].anchor_radius (centre
## to centre) of a finished own building whose type is in anchor_types. True when type has no rule.
func _anchored(p: int, type: String, tx: int, ty: int) -> bool:
	var bd: Dictionary = bdata[type]
	var ar := int(bd.get("anchor_radius", 0))
	if ar <= 0:
		return true
	if type == Lamplighters.LAMP:
		ar = _lamp_reach(p)
	var at := _anchors(p, type)
	var cx := tx * MT + int(bd["w"]) * MT / 2
	var cy := ty * MT + int(bd["h"]) * MT / 2
	for e: Ent in _order:
		if e.alive and e.owner == p and e.done and at.has(e.type) and not e.walking:
			var dx := e.x - cx
			var dy := e.y - cy
			if dx * dx + dy * dy <= ar * ar:
				return true
	return false


## Shared validation (+ execution when ex == true). Never mutates state when ex == false.
func _check(p: int, c: Dictionary, ex: bool) -> Dictionary:
	var tool: String = c["tool"]
	var pl: Player = players[p]
	match tool:
		"move", "attack_move", "stop":
			var r := _check_units(p, c["units"])
			if not r["ok"]:
				return r
			var us: Array = r["units"]
			if ex:
				if tool == "stop":
					for id in us:
						_set_idle(ents[id])
				else:
					_group_move(us, roundi(float(c["x"]) * MT), roundi(float(c["y"]) * MT), O_MOVE if tool == "move" else O_AMOVE)
			return _units_ok(r)
		"attack":
			var r := _check_units(p, c["units"])
			if not r["ok"]:
				return r
			var tid: int = c["target"]
			if _mast_ids.has(tid):
				return _err("bad_args", "mast %d cannot be attacked: keep army units within %d tiles of it to capture it" % [tid, _mast_rule("capture_radius", 3000) / MT])
			var e := _ent_err(tid, p)
			if e != "":
				return _err(e, "target %d" % tid)
			var t: Ent = ents[tid]
			if t.kind == K_RESOURCE or not is_foe(p, t.owner):
				return _err("bad_args", "target must be an enemy unit or building")
			if not _vis(p, t):
				return _err("not_visible", "target %d" % tid)
			var us: Array = r["units"]
			var armed := false
			for id in us:
				if ents[id].dmg > 0:
					armed = true
			if not armed:
				return _err("bad_args", "no unit in the list can attack")
			if ex:
				for id in us:
					var u: Ent = ents[id]
					if u.dmg > 0:
						_clear_orders(u)
						u.order = O_ATTACK
						u.target = tid
						u.chase_tile = -1
			return _units_ok(r)
		"gather":
			var r := _check_units(p, c["units"])
			if not r["ok"]:
				return r
			var us: Array = r["units"]
			for id in us:
				if ents[id].carry_cap <= 0:
					return _err("bad_args", "unit %d cannot gather" % id)
			var nid: int = c["node"]
			var e := _ent_err(nid, p)
			if e != "":
				return _err(e, "node %d" % nid)
			var nd: Ent = ents[nid]
			if nd.kind == K_WRECK:
				if not _is_wrecker(p):
					return _err("bad_args", "%d is a wreck: only Breakers can use it" % nid)
				if not _vis(p, nd):
					return _err("not_visible", "wreck %d" % nid)
			elif nd.kind != K_RESOURCE:
				return _err("bad_args", "%d is not a resource node" % nid)
			elif pl.explored[nd.ty * W + nd.tx] == 0:
				return _err("not_visible", "node %d" % nid)
			if ex:
				for id in us:
					_start_gather(ents[id], nid)
			return _units_ok(r)
		"build":
			if v2:
				return _check_build_v2(p, c, ex)
			var uid: int = c["unit"]
			var r := _check_units(p, [uid])
			if not r["ok"]:
				return r
			r = {"ok": true}
			var u: Ent = ents[uid]
			if u.type != "worker":
				return _err("bad_args", "only workers build")
			var bt: String = c["building"]
			var req := String(bdata[bt].get("requires", ""))
			if req != "" and not _has_done(p, req):
				return _err("requires_building", "%s requires a finished %s" % [bt, req])
			var cost := int(bdata[bt][pl.faction]["cost"])
			var pend := {} if ex else _pending(p)
			var avail: int = pl.brass - int(pend.get("cost", 0))
			if avail < cost:
				return _err("cant_afford", "%s costs %d, have %d" % [bt, cost, avail])
			var pe := placement_error(p, bt, c["x"], c["y"])
			if pe == "":
				var bw := int(bdata[bt]["w"])
				var bh := int(bdata[bt]["h"])
				for rc in pend.get("rects", []):
					if c["x"] < rc[0] + rc[2] and rc[0] < c["x"] + bw and c["y"] < rc[1] + rc[3] and rc[1] < c["y"] + bh:
						pe = "bad_placement"
			if pe != "":
				return _err(pe, "footprint %dx%d at (%d,%d) is blocked, unexplored or off-map" % [bdata[bt]["w"], bdata[bt]["h"], c["x"], c["y"]])
			if ex:
				pl.brass -= cost
				pl.brass_spent += cost
				var b := _spawn_building(p, bt, c["x"], c["y"], false)
				_clear_orders(u)
				u.order = O_BUILD
				u.site = b.id
				_set_dest(u, b.x, b.y, b.tx - 1, b.ty - 1, b.tx + b.w, b.ty + b.h)
				_event("build_start", b.x, b.y, {"to": b.id, "from": u.id, "unit_type": bt, "owner": p})
			return r
		"train":
			if v2:
				return _check_train_v2(p, c, ex)
			var r := _check_own_building(p, c["building"])
			if not r["ok"]:
				return r
			var b: Ent = ents[c["building"]]
			var ut: String = c["unit"]
			if not b.done:
				return _err("requires_building", "building %d is still under construction" % b.id)
			if not b.trains.has(ut):
				return _err("bad_args", "%s cannot train %s (trains %s)" % [b.type, ut, b.trains])
			var cnt: int = c["count"]
			# at submit time, commands already queued for later ticks count as reservations
			var pend := {} if ex else _pending(p)
			var qn: int = b.queue.size() + int(pend.get("q", {}).get(b.id, 0))
			if qn + cnt > int(rules.get("max_queue", 5)):
				return _err("queue_full", "queue %d/%d" % [qn, int(rules.get("max_queue", 5))])
			var st: Dictionary = udata[ut][b.faction]
			var cost := int(st["cost"]) * cnt
			var avail: int = pl.brass - int(pend.get("cost", 0))
			if avail < cost:
				return _err("cant_afford", "%d x %s costs %d, have %d" % [cnt, ut, cost, avail])
			var popn: int = _pop_used(p) + int(pend.get("pop", 0))
			if popn + int(st["pop"]) * cnt > pop_cap(p):
				return _err("pop_cap", "pop %d/%d" % [popn, pop_cap(p)])
			if ex:
				pl.brass -= cost
				pl.brass_spent += cost
				for i in cnt:
					b.queue.append(ut)
			return r
		"cancel":
			var r := _check_own_building(p, c["building"])
			if not r["ok"]:
				return r
			var b: Ent = ents[c["building"]]
			var ix: int = c["index"]
			if v2 and b.rtech != "" and ix == 0:
				if ex:
					_cancel_research(b)
				return r
			if ix >= b.queue.size():
				return _err("bad_args", "queue has %d entries" % b.queue.size())
			if ex:
				var ut: String = b.queue[ix]
				var refund := int(udata[ut][b.faction]["cost"])
				if mechs:
					refund = _queued_cost(b, ix)
					b.qparts.remove_at(ix)
				pl.brass += refund
				pl.brass_spent -= refund
				b.queue.remove_at(ix)
				if ix == 0:
					b.qprog = 0
					b.qvar = 0
			return r
		"set_rally":
			var r := _check_own_building(p, c["building"])
			if not r["ok"]:
				return r
			var b: Ent = ents[c["building"]]
			if c.has("node"):
				var nid: int = c["node"]
				var e := _ent_err(nid, p)
				if e != "":
					return _err(e, "node %d" % nid)
				var nd: Ent = ents[nid]
				if nd.kind != K_RESOURCE:
					return _err("bad_args", "%d is not a resource node" % nid)
				if ex:
					b.rally_set = true
					b.rally_node = nid
					b.rally_x = nd.x
					b.rally_y = nd.y
			elif ex:
				b.rally_set = true
				b.rally_node = -1
				b.rally_x = roundi(float(c["x"]) * MT)
				b.rally_y = roundi(float(c["y"]) * MT)
			return r
		"use_ability":
			if v2:
				return _check_ability_v2(p, c, ex)
			var uid: int = c["unit"]
			var r := _check_units(p, [uid])
			if not r["ok"]:
				return r
			r = {"ok": true}
			var u: Ent = ents[uid]
			if u.ability == "" or u.ability != String(c["ability"]):
				return _err("no_ability", "%s %s has no ability '%s'" % [u.faction, u.type, c["ability"]])
			var ready_at := maxi(u.ab_ready, pl.ability_ready)
			if tick < ready_at:
				return _err("on_cooldown", "ready in %d ticks" % (ready_at - tick))
			if not c.has("target"):
				return _err("bad_args", "hijack needs target (enemy worker id)")
			var tid: int = c["target"]
			var e := _ent_err(tid)
			if e != "":
				return _err(e, "target %d" % tid)
			var t: Ent = ents[tid]
			if t.kind != K_UNIT or t.type != "worker" or t.owner == p:
				return _err("bad_args", "hijack target must be an enemy worker")
			if not _vis(p, t):
				return _err("not_visible", "target %d" % tid)
			if ex:
				_clear_orders(u)
				u.order = O_ABILITY
				u.target = tid
				u.chase_tile = -1
			return r
		"group":
			if c["op"] == "set":
				var r := _check_units(p, c["units"])
				return r if not r["ok"] else _units_ok(r)
			return {"ok": true}
		"research":
			if v2:
				return _check_research(p, c, ex)
		"surrender":
			if v2 and _scn == null:
				if ex:
					_seats_fall([p], "surrender")
				return {"ok": true}
	return _err("bad_tool")


## Reservations of this player's queued-but-not-yet-applied commands (submit-time validation only).
func _pending(p: int) -> Dictionary:
	var cost := 0
	var pop := 0
	var q := {}
	var rects: Array = []
	var fac: String = players[p].faction
	var bcount := {}      # v2: pending builds per building type (max_count)
	var techs := {}       # v2: techs with a pending research command
	var rbusy := {}       # v2: buildings with a pending research command
	var doctrine := ""    # v2: doctrine with a pending research command
	var sweeps := {}      # v2: buildings with a pending sweep
	var resumes := {}     # v2: site id -> worker of a pending resume (free, no footprint)
	var src: Array = _queue
	if _no_pend:
		src = []
	elif not _late.is_empty():
		src = _queue + _late   # friction: orders in transit still reserve
	for it in src:
		if it[2] != p:
			continue
		var c: Dictionary = it[3]
		if c["tool"] == "train":
			var st: Dictionary = udata[c["unit"]][fac]
			if mechs and c.has("loadout"):
				st = Mechs.stats(c["unit"], fac, c["loadout"])
			cost += int(st["cost"]) * int(c["count"])
			pop += int(st["pop"]) * int(c["count"])
			q[c["building"]] = int(q.get(c["building"], 0)) + int(c["count"])
		elif v2 and c["tool"] == "build" and _resumable(p, c) != null:
			var rb := _resumable(p, c)
			if not resumes.has(rb.id):
				resumes[rb.id] = int(c["unit"])
		elif c["tool"] == "build":
			cost += int(bdata[c["building"]][fac]["cost"])
			rects.append([c["x"], c["y"], int(bdata[c["building"]]["w"]), int(bdata[c["building"]]["h"])])
			bcount[c["building"]] = int(bcount.get(c["building"], 0)) + 1
		elif c["tool"] == "research":
			var td: Dictionary = tdata[c["tech"]]
			cost += int(td.get("cost", 0))
			techs[c["tech"]] = true
			rbusy[c["building"]] = true
			if bool(td.get("doctrine", false)):
				doctrine = c["tech"]
		elif v2 and c["tool"] == "use_ability" and String(c["ability"]) == "sweep":
			var cb: Ent = ents.get(c["unit"])
			if cb != null and cb.alive:
				cost += cb.ab_cost
			sweeps[c["unit"]] = true
	return {"cost": cost, "pop": pop, "q": q, "rects": rects, "bcount": bcount, "techs": techs, "rbusy": rbusy,
		"doctrine": doctrine, "sweeps": sweeps, "resumes": resumes}


# ---------------------------------------------------------------- v2 commands

func _tech_done(p: int, tech: String) -> bool:
	return players[p].tech_done.has(tech)


## An entity's ability exists only once its ability_requires_tech is done (v1: always).
func _has_ability(e: Ent) -> bool:
	return e.ability != "" and (e.ab_req == "" or _tech_done(e.owner, e.ab_req))


func _count_own(p: int, type: String) -> int:
	var n := 0
	for e: Ent in _order:
		if e.alive and e.owner == p and e.kind == K_BUILDING and e.type == type:
			n += 1
	return n


func _factions_of(d: Dictionary) -> String:
	return "/".join(factions.filter(func(f): return d.has(f)))


func _decoy_count(p: int, pending: Dictionary) -> int:
	var n := 0
	for kind in Decoys.TYPES:
		n += _count_own(p, kind) + int(pending.get("bcount", {}).get(kind, 0))
	return n



func _check_build_v2(p: int, c: Dictionary, ex: bool) -> Dictionary:
	var pl: Player = players[p]
	var uid: int = c["unit"]
	var r := _check_units(p, [uid])
	if not r["ok"]:
		return r
	r = {"ok": true}
	var u: Ent = ents[uid]
	if u.type != "worker":
		return _err("bad_args", "only workers build (unit %d is a %s)" % [uid, u.type])
	var bt: String = c["building"]
	var bd: Dictionary = bdata[bt]
	if not bd.has(pl.faction):
		return _err("bad_args", "%s cannot build a %s (%s only)" % [pl.faction, bt, _factions_of(bd)])
	var site := _resumable(p, c)
	if site != null:
		return _resume_site(p, u, site, ex)
	var req := String(bd.get("requires", ""))
	if req != "" and not _has_done(p, req):
		return _err("requires_building", "%s requires a finished %s: build a %s first" % [bt, req, req])
	var pend := {} if ex else _pending(p)
	if bt in Decoys.TYPES and _decoy_count(p, pend) >= Decoys.LIMIT:
		return _err("limit_reached", "at most six decoys, including construction and queued orders")
	var mc := int(bd.get("max_count", 0))
	if mc > 0:
		var n := _count_own(p, bt) + int(pend.get("bcount", {}).get(bt, 0))
		if n >= mc:
			return _err("limit_reached", "%s limit reached: %d/%d alive, under construction or queued" % [bt, n, mc])
	var cost := int(bd[pl.faction]["cost"])
	var avail: int = pl.brass - int(pend.get("cost", 0))
	if avail < cost:
		return _err("cant_afford", "%s costs %d, have %d" % [bt, cost, avail])
	var pe := placement_error(p, bt, c["x"], c["y"])
	var overlap := false
	if pe == "":
		var bw := int(bd["w"])
		var bh := int(bd["h"])
		for rc in pend.get("rects", []):
			if c["x"] < rc[0] + rc[2] and rc[0] < c["x"] + bw and c["y"] < rc[1] + rc[3] and rc[1] < c["y"] + bh:
				pe = "bad_placement"
				overlap = true
	if pe != "":
		return _err(pe, _placement_detail(p, bt, c["x"], c["y"], overlap))
	if ex:
		pl.brass -= cost
		pl.brass_spent += cost
		var b := _spawn_building(p, bt, c["x"], c["y"], false)
		if _fr_var > 0 and b.guise == "":   # friction: build time drawn when the site is placed
			b.btotal = maxi(1, _pct_of(b.btotal, 100 + rng.randi_range(-_fr_var, _fr_var)))
		_clear_orders(u)
		u.order = O_BUILD
		u.site = b.id
		_set_dest(u, b.x, b.y, b.tx - 1, b.ty - 1, b.tx + b.w, b.ty + b.h)
		_event("build_start", b.x, b.y, {"to": b.id, "from": u.id, "unit_type": bt, "owner": p})
	return r


## v2 site resume: the own unfinished building of command c's type whose top-left is c's x,y, or null.
func _resumable(p: int, c: Dictionary) -> Ent:
	var b := _building_at(int(c["x"]), int(c["y"]))
	if b != null and b.owner == p and not b.done and b.type == String(c["building"]):
		return b
	return null


## The alive building whose top-left tile is (tx, ty), or null.
func _building_at(tx: int, ty: int) -> Ent:
	for e: Ent in _order:
		if e.alive and e.kind == K_BUILDING and e.tx == tx and e.ty == ty:
			return e
	return null


## Id of the own worker building site b (order build on b), or -1. One builder per site.
func _site_builder(b: Ent) -> int:
	for e: Ent in _order:
		if e.alive and e.kind == K_UNIT and e.owner == b.owner and e.order == O_BUILD and e.site == b.id:
			return e.id
	return -1


## v2: `build` of the same type at the same top-left as an own unfinished site sends the worker to
## finish it. No cost, no placement, requirement or limit check (the site already passed them when
## placed). One builder per site: rejected while another worker builds it or is ordered to.
func _resume_site(p: int, u: Ent, b: Ent, ex: bool) -> Dictionary:
	var bu := _site_builder(b)
	if bu == -1 and not ex:
		bu = int(_pending(p)["resumes"].get(b.id, -1))
	if bu != -1 and bu != u.id:
		return _err("bad_placement", "your %s site %d at (%d,%d) already has a builder (worker %d); one builder per site" % [b.type, b.id, b.tx, b.ty, bu])
	if ex:
		_clear_orders(u)
		u.order = O_BUILD
		u.site = b.id
		_set_dest(u, b.x, b.y, b.tx - 1, b.ty - 1, b.tx + b.w, b.ty + b.h)
		_event("build_start", b.x, b.y, {"to": b.id, "from": u.id, "unit_type": b.type, "owner": p, "resume": true})
		_note(p, "worker %d resumes %s %d (%d%% built)" % [u.id, b.type, b.id, b.bprog * 100 / b.btotal])
	return {"ok": true}


func _placement_detail(p: int, bt: String, tx: int, ty: int, overlap: bool) -> String:
	var bd: Dictionary = bdata[bt]
	var bw := int(bd["w"])
	var bh := int(bd["h"])
	if overlap:
		return "footprint %dx%d at (%d,%d) overlaps another build you already queued" % [bw, bh, tx, ty]
	var occ := _building_at(tx, ty)
	if occ != null and occ.owner == p:
		if occ.done:
			return "your %s %d already stands at (%d,%d) (finished)" % [occ.type, occ.id, tx, ty]
		return "your unfinished %s %d is at (%d,%d): build %s there to resume it" % [occ.type, occ.id, tx, ty, occ.type]
	if occ != null and _vis(p, occ):
		var shown := _appearance(p, occ)
		if shown.kind == K_BUILDING:
			return "%s %s stands at (%d,%d)" % ["an enemy" if is_foe(p, occ.owner) else "your ally's", shown.type, tx, ty]
	var foot_ok := tx >= 0 and ty >= 0 and tx + bw <= W and ty + bh <= H
	if foot_ok:
		var ex: PackedByteArray = players[p].explored
		for yy in range(ty, ty + bh):
			for xx in range(tx, tx + bw):
				if block[yy * W + xx] != 0 or ex[yy * W + xx] == 0:
					foot_ok = false
	var spots := "available.build_spots[\"%dx%d\"]" % [bw, bh]
	if not foot_ok:
		return "footprint %dx%d at (%d,%d) is blocked, unexplored or off-map: try a spot from %s" % [bw, bh, tx, ty, spots]
	var at := _anchors(p, bt)
	if not at.has("hq"):
		# no suggested spots for a depot-only anchor (refinery): build_spots follow the turret's anchors
		return "%s must be within %d tiles of your %s (centre to centre)" % [bt, int(bd.get("anchor_radius", 0)) / MT, " or a ".join(at)]
	return "%s must be within %d tiles of your %s (centre to centre): try a spot from %s" % [bt, int(bd.get("anchor_radius", 0)) / MT, " or a ".join(at), spots]


func _check_train_v2(p: int, c: Dictionary, ex: bool) -> Dictionary:
	var pl: Player = players[p]
	var r := _check_own_building(p, c["building"])
	if not r["ok"]:
		return r
	var b: Ent = ents[c["building"]]
	var ut: String = c["unit"]
	if not b.done:
		return _err("requires_building", "%s %d is still under construction" % [b.type, b.id])
	if b.walking:
		return _err("requires_building", "%s %d is on its legs: it works again when it has settled" % [b.type, b.id])
	if not b.trains.has(ut):
		return _err("bad_args", "%s cannot train %s (trains %s)" % [b.type, ut, b.trains])
	var st: Dictionary = udata[ut][b.faction]
	var lo: Array = c.get("loadout", [])
	if mechs and Mechs.is_chassis(ut):
		var le := Mechs.loadout_error(ut, lo)
		if le != "":
			return _err("bad_args", le)
		st = Mechs.stats(ut, b.faction, lo)
	var rt := String(st.get("requires_tech", ""))
	if rt != "" and not _tech_done(p, rt):
		return _err("requires_tech", "%s needs %s: research %s at your lab first" % [ut, rt, rt])
	var rb := String(st.get("requires_building", ""))
	if rb != "" and not _has_done(p, rb):
		return _err("requires_building", "%s requires a finished %s" % [ut, rb])
	var most := int(st.get("max_count", 0))
	if most > 0 and _count_units(p, ut) + int(c["count"]) > most:
		return _err("limit_reached", "at most %d of %s at a time" % [most, ut])
	var cnt: int = c["count"]
	var pend := {} if ex else _pending(p)
	var qn: int = b.queue.size() + int(pend.get("q", {}).get(b.id, 0))
	var mq := int(rules.get("max_queue", 5))
	if qn + cnt > mq:
		return _err("queue_full", "queue %d/%d: wait for it to drain or use another building" % [qn, mq])
	var cost := int(st["cost"]) * cnt
	var avail: int = pl.brass - int(pend.get("cost", 0))
	if avail < cost:
		return _err("cant_afford", "%d x %s costs %d, have %d" % [cnt, ut, cost, avail])
	var popn: int = _pop_used(p) + int(pend.get("pop", 0))
	var need := int(st["pop"]) * cnt
	var cap := pop_cap(p)
	if popn + need > cap and (need > 0 or sides_version < 2):   # a Crawler takes no place, it makes some
		return _err("pop_cap", _pop_detail(popn, cap, ut, need))
	if ex:
		pl.brass -= cost
		pl.brass_spent += cost
		for i in cnt:
			b.queue.append(ut)
			if mechs:
				b.qparts.append(lo.duplicate())
	return r


## Own units of a type, those in production included.
func _count_units(p: int, type: String) -> int:
	var n := 0
	for e: Ent in _order:
		if e.alive and e.owner == p:
			n += (1 if e.type == type else 0) + e.queue.count(type)
	return n


## "pop 15/15: finish a depot (+10, max 60)" (spec-v2 §8).
func _pop_detail(popn: int, cap: int, ut: String, need: int) -> String:
	var pmax := int(rules.get("pop_max", 60))
	var s := "pop %d/%d" % [popn, cap]
	if popn < cap:
		s += " (%s needs %d)" % [ut, need]
	if cap < pmax:
		var dp := int(bdata.get("depot", {}).get("pop_provided", 10))
		return s + ": finish a depot (+%d, max %d)" % [dp, pmax]
	return s + ": at the population max %d; spend units before training more" % pmax


func _check_research(p: int, c: Dictionary, ex: bool) -> Dictionary:
	var pl: Player = players[p]
	var r := _check_own_building(p, c["building"])
	if not r["ok"]:
		return r
	var b: Ent = ents[c["building"]]
	var tech: String = c["tech"]
	var pend := {} if ex else _pending(p)
	var e := _research_error(p, b, tech, pend, true)
	if not e.is_empty():
		return e
	if ex:
		var td: Dictionary = tdata[tech]
		var cost := int(td.get("cost", 0))
		pl.brass -= cost
		pl.brass_spent += cost
		b.rtech = tech
		b.rprog = 0
		b.rtotal = maxi(1, int(td.get("ticks", 1)))
		if bool(td.get("doctrine", false)):
			b.doctrine = tech
		_note(p, "research %s started at %s %d (%d ticks)" % [tech, b.type, b.id, b.rtotal])
	return r


## {} when building b can start `tech` for player p now; else the rejection. check_cost = false is
## used by observe().available.research (techs startable now, ignoring brass).
func _research_error(p: int, b: Ent, tech: String, pend: Dictionary, check_cost: bool) -> Dictionary:
	var pl: Player = players[p]
	var td: Dictionary = tdata[tech]
	if not b.done:
		return _err("requires_building", "%s %d is still under construction" % [b.type, b.id])
	var tf := String(td.get("faction", ""))
	if tf != "" and tf != pl.faction:
		return _err("bad_args", "%s is a %s-only tech; your lab researches %s" % [tech, tf, b.researches if not b.researches.is_empty() else _faction_techs(pl.faction)])
	if not b.researches.has(tech):
		if b.researches.is_empty():
			return _err("bad_args", "%s %d cannot research: use your lab" % [b.type, b.id])
		return _err("bad_args", "%s %d cannot research %s (researches %s)" % [b.type, b.id, tech, b.researches])
	if pl.tech_done.has(tech):
		return _err("bad_args", "%s is already researched" % tech)
	var at := _researching_at(p, tech)
	if at != -1:
		return _err("bad_args", "%s is already being researched at building %d" % [tech, at])
	if pend.get("techs", {}).has(tech):
		return _err("bad_args", "%s is already queued for research" % tech)
	if b.rtech != "":
		return _err("queue_full", "%s %d is busy researching %s (%d ticks left): wait, or cancel it (cancel index 0)" % [b.type, b.id, b.rtech, b.rtotal - b.rprog])
	if pend.get("rbusy", {}).has(b.id):
		return _err("queue_full", "%s %d already has a research queued" % [b.type, b.id])
	if bool(td.get("doctrine", false)):
		var d := _doctrine_of(p)
		if d == "":
			d = String(pend.get("doctrine", ""))
		if d != "":
			var how := ""
			var dat := _researching_at(p, d)
			if dat != -1:
				how = " (in research at building %d; cancel it to choose another)" % dat
			return _err("limit_reached", "doctrine already chosen: %s%s" % [d, how])
	var req := String(td.get("requires", ""))
	if req != "" and not _has_done(p, req):
		return _err("requires_building", "%s requires a finished %s" % [tech, req])
	if check_cost:
		var cost := int(td.get("cost", 0))
		var avail: int = pl.brass - int(pend.get("cost", 0))
		if avail < cost:
			return _err("cant_afford", "%s costs %d, have %d" % [tech, cost, avail])
	return {}


func _faction_techs(f: String) -> Array:
	var out: Array = []
	for t in tech_ids:
		var tf := String(tdata[t].get("faction", ""))
		if tf == "" or tf == f:
			out.append(t)
	return out


## Building id researching `tech` for player p, or -1.
func _researching_at(p: int, tech: String) -> int:
	for e: Ent in _order:
		if e.alive and e.owner == p and e.kind == K_BUILDING and e.rtech == tech:
			return e.id
	return -1


## The player's doctrine: the one done, else the one in research on a living building, else "".
func _doctrine_of(p: int) -> String:
	for t in players[p].tech_done:
		if bool(tdata[t].get("doctrine", false)):
			return t
	for e: Ent in _order:
		if e.alive and e.owner == p and e.kind == K_BUILDING and e.rtech != "" and bool(tdata[e.rtech].get("doctrine", false)):
			return e.rtech
	return ""


func _cancel_research(b: Ent) -> void:
	var tech := b.rtech
	var cost := int(tdata[tech].get("cost", 0))
	var pl: Player = players[b.owner]
	pl.brass += cost
	pl.brass_spent -= cost
	if b.doctrine == tech:
		b.doctrine = ""
	b.rtech = ""
	b.rprog = 0
	b.rtotal = 0
	_note(b.owner, "research %s cancelled at %s %d (refunded %d)" % [tech, b.type, b.id, cost])


func _check_ability_v2(p: int, c: Dictionary, ex: bool) -> Dictionary:
	var pl: Player = players[p]
	var uid: int = c["unit"]
	var ee := _ent_err(uid, p)
	if ee == "bad_args":
		return _err("bad_args", "%d is a mast, not a unit or building" % uid)
	if ee != "":
		return _err(ee, "unit %d" % uid)
	var u: Ent = ents[uid]
	if u.kind == K_RESOURCE or u.kind == K_WRECK:
		return _err("bad_args", "%d is not a unit or building" % uid)
	if u.owner != p:
		return _err("not_owner", "unit %d" % uid)
	var ab := String(c["ability"])
	if pressure and ab in Pressure.ABILITIES:
		return _check_valve(p, u, ab, c, ex)
	if u.ability != ab or not _has_ability(u):
		if u.ability == ab:
			return _err("no_ability", "%s %s gets '%s' only after %s is researched at your lab" % [u.faction, u.type, ab, u.ab_req])
		var has := (" (it has '%s')" % u.ability) if _has_ability(u) else ""
		return _err("no_ability", "%s %s has no ability '%s'%s" % [u.faction, u.type, ab, has])
	if u.kind == K_BUILDING and not u.done:
		return _err("requires_building", "%s %d is still under construction" % [u.type, u.id])
	var ready_at := u.ab_ready
	if u.ab_pcd > 0:
		ready_at = maxi(ready_at, pl.ability_ready)
	if tick < ready_at:
		return _err("on_cooldown", "ready in %d ticks" % (ready_at - tick))
	var pend := {} if ex else _pending(p)
	if ab == "sweep":
		if pend.get("sweeps", {}).has(uid):
			return _err("on_cooldown", "a sweep from building %d is already queued" % uid)
		if not c.has("x") or not c.has("y"):
			return _err("bad_args", "sweep needs x,y (tile coords of the circle centre)")
		var sx := roundi(float(c["x"]) * MT)
		var sy := roundi(float(c["y"]) * MT)
		if sx < 0 or sy < 0 or sx >= W * MT or sy >= H * MT:
			return _err("bad_args", "x,y outside map 0..%d" % (W - 1))
		var avail: int = pl.brass - int(pend.get("cost", 0))
		if avail < u.ab_cost:
			return _err("cant_afford", "sweep costs %d, have %d" % [u.ab_cost, avail])
		if ex:
			_do_sweep(u, sx, sy)
		return {"ok": true}
	if ab == "walk":
		if not c.has("x") or not c.has("y"):
			return _err("bad_args", "walk needs x,y (the tile where its top-left corner settles)")
		var le := _walk_error(p, u, int(c["x"]), int(c["y"]))
		if le != "":
			return _err("bad_placement", "%s %d cannot settle at (%d,%d): %s" % [u.type, uid, int(c["x"]), int(c["y"]), le])
		if ex:
			_rise(u, int(c["x"]), int(c["y"]))
		return {"ok": true}
	if ab == "crash":
		if ex:   # the crew lets it fall on what is right below
			u.state = S_IDLE
			u.hp = 0
			u.alive = false
			u.killer = -1
			_dead.append(u)
		return {"ok": true}
	if u.kind != K_UNIT:
		return _err("no_ability", "%s %s has no targeted ability" % [u.faction, u.type])
	if not c.has("target"):
		return _err("bad_args", "hijack needs target (enemy worker id)" if ab == "hijack" else "%s needs target (enemy building id)" % ab)
	var tid: int = c["target"]
	if _mast_ids.has(tid):
		return _err("bad_args", "mast %d cannot be targeted" % tid)
	var e := _ent_err(tid, p)
	if e != "":
		return _err(e, "target %d" % tid)
	var t: Ent = ents[tid]
	if ab == "jam":
		if t.kind != K_BUILDING or not is_foe(p, t.owner) or t.dmg <= 0:
			return _err("bad_args", "jam target must be an enemy building that fires (hq or turret)")
	elif t.kind != K_UNIT or t.type != "worker" or not is_foe(p, t.owner):
		return _err("bad_args", "hijack target must be an enemy worker")
	if not _vis(p, t):
		return _err("not_visible", "target %d" % tid)
	if ex:
		_clear_orders(u)
		u.order = O_ABILITY
		u.target = tid
		u.chase_tile = -1
	return {"ok": true}


## Suits HQ sweep: pay, start the cooldown, and reveal the circle now and at every fog update
## until it expires.
func _do_sweep(b: Ent, sx: int, sy: int) -> void:
	var pl: Player = players[b.owner]
	pl.brass -= b.ab_cost
	pl.brass_spent += b.ab_cost
	b.ab_ready = tick + b.ab_cd
	var until := tick + b.sweep_t
	pl.reveals.append([sx, sy, b.sweep_r, until])
	var vis := pl.visible.duplicate()
	_stamp(vis, pl.explored, _tile_of_p(sx, sy, b.owner), b.sweep_r / MT)
	for q in _members(_team[b.owner]):
		players[q].visible = vis
	_event("sweep", sx, sy, {"from": b.id, "owner": b.owner, "radius": float(b.sweep_r) / MT, "until": until, "unit_type": "sweep"})
	_note(b.owner, "sweep at (%d,%d): %d-tile circle revealed until tick %d" % [sx / MT, sy / MT, b.sweep_r / MT, until])


func _do_group(p: int, c: Dictionary) -> Dictionary:
	var pl: Player = players[p]
	var slot: int = c["slot"]
	if c["op"] == "set":
		pl.groups[slot] = c["units"].duplicate()
		_log.append({"tick": tick, "player": p, "cmd": c})
		return {"ok": true}
	var alive: Array = []
	for id in pl.groups.get(slot, []):
		if ents.has(id) and ents[id].alive and ents[id].owner == p:
			alive.append(id)
	return {"ok": true, "units": alive}


func _apply_due(t: int) -> void:
	if not _late.is_empty():
		_land_late(t)
	if _queue.is_empty():
		return
	var due: Array = []
	var rest: Array = []
	for q in _queue:
		if q[0] <= t:
			due.append(q)
		else:
			rest.append(q)
	if due.is_empty():
		return
	_queue = rest
	due.sort_custom(func(a, b): return a[0] < b[0] or (a[0] == b[0] and a[1] < b[1]))
	var late: Array = []
	for q in due:
		var p: int = q[2]
		var c: Dictionary = q[3]
		if _winner != -1 or players[p].out_tick >= 0:
			continue    # an order before it this tick ended the match, or this seat's part in it
		if _fr_lat > 0 and c["tool"] != "surrender" and not (c["tool"] == "build" and c.building in Decoys.TYPES):
			# friction: the order may arrive late. Logged now (with "late"), applied when it arrives.
			var d := _fr_delay(p, c)
			if d < 0:
				continue
			if d > 0:
				_lseq += 1
				_late.append([t + d, _lseq, p, c])
				_log.append({"tick": t, "player": p, "cmd": c, "late": d})
				late.append([p, c, d])
				continue
		var r := _check(p, c, true)
		if r["ok"]:
			_log.append({"tick": t, "player": p, "cmd": c})
			if r.has("skipped"):
				_note(p, "%s applied without %d dead/unknown unit id(s) %s" % [c["tool"], r["skipped"].size(), r["skipped"]])
		else:
			_note(p, "%s rejected at apply: %s" % [c["tool"], r["error"]])
	if not late.is_empty():
		_fr_note_late(late, t)


# ================================================================ orders / movement

func _clear_orders(u: Ent) -> void:
	u.order = O_IDLE
	u.target = -1
	u.path = PackedInt32Array()
	u.path_i = 0
	u.need_path = false
	u.site = -1
	u.chase_tile = -1
	u.waiting = false    # v2 saturation state (never set in v1)
	u.wait_t = 0
	u.nopath_until = 0   # v2: a new order may search at once (never set in v1)


func _set_idle(u: Ent) -> void:
	_clear_orders(u)
	u.gnode = -1


func _set_dest(u: Ent, gx: int, gy: int, x0: int, y0: int, x1: int, y1: int) -> void:
	u.gx = gx
	u.gy = gy
	u.rx0 = x0
	u.ry0 = y0
	u.rx1 = x1
	u.ry1 = y1
	u.path = PackedInt32Array()
	u.path_i = 0
	u.need_path = true


func _set_dest_point(u: Ent, gx: int, gy: int) -> void:
	var gt := _tile_of_p(gx, gy, u.owner)
	var tx := gt % W
	var ty := gt / W
	if u.flying:
		# flyers go to the exact point, blocked or not
		_set_dest(u, gx, gy, tx, ty, tx, ty)
		return
	if block[ty * W + tx] != 0:
		var np := _nearest_open_pt(gx, gy, u.x, u.y, u.owner)
		if np.x >= 0:
			tx = np.x
			ty = np.y
			gx = tx * MT + MT / 2
			gy = ty * MT + MT / 2
	_set_dest(u, gx, gy, tx, ty, tx, ty)


## Group move: a single unit goes to the exact point. A group takes the open tiles nearest to the
## exact point, ordered by (distance to the point, distance to the group's centroid, player-relative
## tile index) and handed out in id order. Everything is measured from the exact point and the
## centroid is computed as an offset from the map centre (integer truncation is odd-symmetric there),
## so both players get mirror-identical formations on point-symmetric maps.
func _group_move(ids: Array, gx: int, gy: int, ord: int) -> void:
	var n := ids.size()
	var sx := 0
	var sy := 0
	for id in ids:
		sx += ents[id].x
		sy += ents[id].y
	var mx := W * MT / 2
	var my := H * MT / 2
	var cx: int = mx + (sx - n * mx) / n
	var cy: int = my + (sy - n * my) / n
	var owner: int = ents[ids[0]].owner
	# v2: a group of only flyers ignores blocked tiles (goal and slots); any ground unit in the
	# group keeps the ground rules for everyone. v1 has no flyers, so this is always false there.
	var all_fly := v2
	if all_fly:
		for id in ids:
			if not ents[id].flying:
				all_fly = false
				break
	var gt0 := _tile_of_p(gx, gy, owner)
	var gtx := gt0 % W
	var gty := gt0 / W
	if not all_fly and block[gty * W + gtx] != 0:
		var np := _nearest_open_pt(gx, gy, cx, cy, owner)
		if np.x >= 0:
			gtx = np.x
			gty = np.y
			gx = gtx * MT + MT / 2
			gy = gty * MT + MT / 2
	var slots := PackedInt64Array()
	if n > 1:
		var rad := 1
		while (2 * rad + 1) * (2 * rad + 1) < n * 2 and rad < 6:
			rad += 1
		rad += 1
		for yy in range(gty - rad, gty + rad + 1):
			for xx in range(gtx - rad, gtx + rad + 1):
				if is_blocked(xx, yy) and (not all_fly or xx < 0 or yy < 0 or xx >= W or yy >= H):
					continue
				var ddx := xx * MT + MT / 2 - cx
				var ddy := yy * MT + MT / 2 - cy
				var gdx := xx * MT + MT / 2 - gx
				var gdy := yy * MT + MT / 2 - gy
				var dg := mini((gdx * gdx + gdy * gdy) / 1000, (1 << 20) - 1)
				var dr := mini((ddx * ddx + ddy * ddy) / 1000, (1 << 23) - 1)
				slots.append((dg << 39) | (dr << 16) | _midx(owner, yy * W + xx))
		slots.sort()
	var k := 0
	for id in ids:
		var u: Ent = ents[id]
		_clear_orders(u)
		u.gnode = -1
		u.order = ord
		if n == 1 or k >= slots.size():
			_set_dest_point(u, gx, gy)
		else:
			var t := _abs_idx(owner, int(slots[k] & 0xFFFF))
			_set_dest_point(u, (t % W) * MT + MT / 2, (t / W) * MT + MT / 2)
		u.ogx = u.gx
		u.ogy = u.gy
		k += 1


## True if every tile the segment touches is open (exact integer supercover walk; a segment running
## along a tile edge or through a corner must have the tiles on both sides open).
func _los(x0: int, y0: int, x1: int, y1: int) -> bool:
	var dx := x1 - x0
	var dy := y1 - y0
	var sx := 1 if dx > 0 else (-1 if dx < 0 else 0)
	var sy := 1 if dy > 0 else (-1 if dy < 0 else 0)
	var adx := absi(dx)
	var ady := absi(dy)
	var tx := clampi(x0 / MT, 0, W - 1)
	var ty := clampi(y0 / MT, 0, H - 1)
	var ex := clampi(x1 / MT, 0, W - 1)
	var ey := clampi(y1 / MT, 0, H - 1)
	# start exactly on a vertical/horizontal tile edge -> also check the neighbour on the other side
	if x0 % MT == 0 and tx > 0 and block[ty * W + tx - 1] != 0:
		return false
	if y0 % MT == 0 and ty > 0 and block[(ty - 1) * W + tx] != 0:
		return false
	if block[ty * W + tx] != 0:
		return false
	# distance (scaled by the other axis' delta) to the next x / y boundary
	var nbx := ((tx + 1) * MT - x0) if sx > 0 else (x0 - tx * MT)
	var nby := ((ty + 1) * MT - y0) if sy > 0 else (y0 - ty * MT)
	var guard := 0
	while (tx != ex or ty != ey) and guard < 4 * (W + H):
		guard += 1
		# compare nbx/adx vs nby/ady without division
		var cx := nbx * ady if sx != 0 else 1 << 60
		var cy := nby * adx if sy != 0 else 1 << 60
		if cx < cy:
			tx += sx
			nbx += MT
		elif cy < cx:
			ty += sy
			nby += MT
		else:
			# passes exactly through a corner: both side tiles must be open
			if tx + sx < 0 or tx + sx >= W or ty + sy < 0 or ty + sy >= H:
				return false
			if block[ty * W + tx + sx] != 0 or block[(ty + sy) * W + tx] != 0:
				return false
			tx += sx
			ty += sy
			nbx += MT
			nby += MT
		if tx < 0 or ty < 0 or tx >= W or ty >= H or block[ty * W + tx] != 0:
			return false
	return true


func _compute_path(u: Ent) -> void:
	u.need_path = false
	var st := _tile_of_p(u.x, u.y, u.owner)
	if u.rx0 == u.rx1 and u.ry0 == u.ry1 and absi(u.gx - u.x) + absi(u.gy - u.y) <= 12 * MT and _los(u.x, u.y, u.gx, u.gy):
		u.path = PackedInt32Array([u.gx, u.gy])
		u.path_i = 0
		return
	var tiles: PackedInt32Array
	if _map_data.has("gen"):
		if not _search_on(u, st):
			u.need_path = true
			return
		tiles = _search[u.owner].pf.way()
	else:
		var fr := _frame[u.owner]
		tiles = pf.find(block, st % W, st / W, u.rx0, u.ry0, u.rx1, u.ry1, _path_steps, fr == FRAME_HALF_TURN,
			_to_rel.get(fr, PackedInt32Array()), _to_abs.get(fr, PackedInt32Array()))
	var wp := PackedInt32Array()
	var n := tiles.size()
	var no_step := false
	if v2 and n == 0 and not _start_in_goal(u):
		# v2: the search found no step (the goal is unreachable and this tile is the closest to it).
		# The unit has arrived as far as it can; searching again next tick would find the same
		# nothing, so the next search waits NOPATH_WAIT ticks (_advance). v1 walks straight at a
		# point goal instead, clips the wall and searches again every tick.
		u.nopath_until = tick + NOPATH_WAIT
		no_step = true
	var pdx := 0
	var pdy := 0
	var prev := st
	for i in n:
		var t := tiles[i]
		var dx := (t % W) - (prev % W)
		var dy := (t / W) - (prev / W)
		if i > 0 and (dx != pdx or dy != pdy):
			wp.append((prev % W) * MT + MT / 2)
			wp.append((prev / W) * MT + MT / 2)
		pdx = dx
		pdy = dy
		prev = t
	var point_goal := u.rx0 == u.rx1 and u.ry0 == u.ry1
	if n > 0:
		var last := tiles[n - 1]
		if point_goal and last == u.ry0 * W + u.rx0:
			wp.append(u.gx)
			wp.append(u.gy)
		else:
			wp.append((last % W) * MT + MT / 2)
			wp.append((last / W) * MT + MT / 2)
	elif point_goal and not no_step:
		wp.append(u.gx)
		wp.append(u.gy)
	u.path = wp
	u.path_i = 0


## Made maps are large, so a search there may take several ticks: every seat has one under way at a time, and what it may
## open in a tick is limited. The hand-made maps keep the search they had, tick for tick.
## Must this unit wait: for the search of another unit of its side, or for the next tick?
func _search_waits(u: Ent) -> bool:
	if not _map_data.has("gen"):
		return false
	var s: Dictionary = _search.get(u.owner, {})
	# one that did not go on in the last tick is given up: its unit is dead or has something else to do
	return _tiles[u.owner] <= 0 or (not s.is_empty() and s.unit >= 0 and s.unit != u.id and s.t >= tick - 1)


## Goes on with the unit's search, or starts it. True when it is over; the way is then in _search[owner].pf.
##
## A goal that cannot be reached (a tile built over since the order, a yard shut by buildings) would have the search open
## three fifths of the map to walk a few steps. So that is seen first, and the way leads to the nearest tile there is a way to.
func _search_on(u: Ent, st: int) -> bool:
	var p := u.owner
	if not _search.has(p):
		var own := Pathfinder.new()
		own.setup(W, H)
		_search[p] = {"pf": own, "unit": -1, "st": 0, "goal": [], "asked": false, "t": 0}
	var s: Dictionary = _search[p]
	var goal := [u.rx0, u.ry0, u.rx1, u.ry1]
	if s.unit != u.id or s.st != st or s.goal != goal:
		s.unit = u.id
		s.st = st
		s.goal = goal
		s.asked = not _any_open(goal)
		_search_begin(s, _way_in(st, goal, p) if s.asked else goal, p)
	s.t = tick
	while true:
		var had: int = s.pf.opened
		var stop: int = had + _tiles[p]
		var over: bool = s.pf.go(block, stop if s.asked else mini(stop, PATH_LOOK), _path_steps)
		_tiles[p] -= s.pf.opened - had
		pf.expansions_total += s.pf.opened - had
		if over:
			s.unit = -1
			return true
		if not s.asked and s.pf.opened >= PATH_LOOK:
			s.asked = true
			var to := _way_in(st, goal, p)
			if to != goal:
				_search_begin(s, to, p)
		if _tiles[p] <= 0:
			return false
	return false


func _search_begin(s: Dictionary, to: Array, owner: int) -> void:
	var fr := _frame[owner]
	s.pf.begin(s.st % W, s.st / W, to[0], to[1], to[2], to[3], fr == FRAME_HALF_TURN,
		_to_rel.get(fr, PackedInt32Array()), _to_abs.get(fr, PackedInt32Array()))


func _any_open(r: Array) -> bool:
	for y in range(maxi(0, r[1]), mini(H - 1, r[3]) + 1):
		for x in range(maxi(0, r[0]), mini(W - 1, r[2]) + 1):
			if block[y * W + x] == 0:
				return true
	return false


## The goal itself if there is a way from st to one of its tiles, else the nearest tile there is a way to, as a goal of one
## tile. Of equally near ones the one nearest to st, then the first as this side counts them.
func _way_in(st: int, goal: Array, owner: int) -> Array:
	var shut := {}               # tiles of pockets already seen
	var near := []               # [estimate to the goal, distance to st squared, tile as this side counts, tile]
	for k in maxi(W, H):
		for y in range(maxi(0, goal[1] - k), mini(H - 1, goal[3] + k) + 1):
			var edge: bool = k == 0 or y == goal[1] - k or y == goal[3] + k
			var x: int = goal[0] - k
			while x <= goal[2] + k:
				if x >= 0 and x < W and block[y * W + x] == 0:
					var t := y * W + x
					var dx := x - st % W
					var dy := y - st / W
					near.append([Pathfinder._heur(x, y, goal[0], goal[1], goal[2], goal[3]), dx * dx + dy * dy, _midx(owner, t), t])
				x += 1 if edge else maxi(1, goal[2] - goal[0] + 2 * k)
		near.sort()
		while not near.is_empty() and near[0][0] < 10 * (k + 1):      # nothing further out is nearer than this
			var t: int = near.pop_front()[3]
			if not shut.has(t) and _leads_to(t, st, shut):
				return goal if k == 0 else [t % W, t / W, t % W, t / W]
	return goal


## Is there a way from tile t to st? No, if the open ground round t ends before POCKET tiles; these then go into shut.
## (A step over a corner needs both sides open, so what four neighbours do not join, eight do not either.)
func _leads_to(t: int, st: int, shut: Dictionary) -> bool:
	var seen := {t: true}
	var todo := PackedInt32Array([t])
	var i := 0
	while i < todo.size():
		var c := todo[i]
		i += 1
		if c == st or i >= POCKET:
			return true
		var x := c % W
		for n in [c - W if c >= W else -1, c + 1 if x < W - 1 else -1, c + W if c < W * (H - 1) else -1, c - 1 if x > 0 else -1]:
			if n >= 0 and block[n] == 0 and not seen.has(n):
				seen[n] = true
				todo.append(n)
	shut.merge(seen)
	return false


## True when the unit's tile lies inside its goal rect (pf.find would return an empty path).
func _start_in_goal(u: Ent) -> bool:
	var st := _tile_of_p(u.x, u.y, u.owner)
	var sx := st % W
	var sy := st / W
	return sx >= u.rx0 and sx <= u.rx1 and sy >= u.ry0 and sy <= u.ry1


## v2 chase rings: tiles of slack k around a footprint (goal rect = footprint grown by 1 + k) such
## that the centre of every rect tile is within edge distance r: the largest k with
## (k + 0.5) * sqrt(2) * MT <= r. (v1 uses r / MT - 1, whose corner tiles can be out of range.)
func _ring_slack(r: int) -> int:
	var k := 0
	while (2 * k + 3) * (2 * k + 3) * MT * MT <= 2 * r * r:
		k += 1
	return k


## Follow the current path. Returns true when the destination has been reached (or no path).
func _advance(u: Ent) -> bool:
	if u.flying:
		return _advance_fly(u)
	if u.need_path:
		if v2 and (u.rx0 != u.rx1 or u.ry0 != u.ry1) and _start_in_goal(u):
			# v2 ring trap: already on a tile of the goal ring but out of range (callers only advance
			# while out of range). A* would return an empty path and the caller would ask again every
			# tick, forever. Walk to the centre of this tile instead: every rect goal is sized so that
			# each of its tile centres is in range (one-tile rings: <= 0.71 tiles; chase rings:
			# _ring_slack). No search, no path budget. (Point goals keep _compute_path: it walks to
			# the exact point.)
			var st := _tile_of_p(u.x, u.y, u.owner)
			u.need_path = false
			u.path = PackedInt32Array([(st % W) * MT + MT / 2, (st / W) * MT + MT / 2])
			u.path_i = 0
		if u.need_path:
			if v2 and u.nopath_until > tick:
				u.state = S_MOVING
				return false
			if _budget[u.owner] <= 0 or _search_waits(u):
				u.state = S_MOVING
				return false
			_budget[u.owner] -= 1
			_compute_path(u)
			if u.need_path:           # a long search, not over yet
				u.state = S_MOVING
				return false
	if u.path_i >= u.path.size():
		return true
	u.state = S_MOVING
	var spd := u.speed
	if u.slowed_until > tick:
		spd = spd * (100 - u.slowed_pct) / 100
	var rem := spd
	var guard := 0
	while rem > 0 and u.path_i < u.path.size() and guard < 4:
		guard += 1
		var wx := u.path[u.path_i]
		var wy := u.path[u.path_i + 1]
		var dx := wx - u.x
		var dy := wy - u.y
		var d := isqrt(dx * dx + dy * dy)
		if d == 0:
			u.path_i += 2
			continue
		u.fx = dx
		u.fy = dy
		var nx: int
		var ny: int
		if d <= rem:
			nx = wx
			ny = wy
		else:
			nx = u.x + dx * rem / d
			ny = u.y + dy * rem / d
		var nt := _tile_of_p(nx, ny, u.owner)
		if block[nt] != 0:
			# clipped a blocked corner: slide back to the centre of the current tile, then retry
			var ct := _tile_of_p(u.x, u.y, u.owner)
			var cx := (ct % W) * MT + MT / 2
			var cy := (ct / W) * MT + MT / 2
			var ddx := cx - u.x
			var ddy := cy - u.y
			var dd := isqrt(ddx * ddx + ddy * ddy)
			if dd <= rem:
				u.x = cx
				u.y = cy
			else:
				u.x += ddx * rem / dd
				u.y += ddy * rem / dd
			# re-path from here (A* paths from the current position never clip corners)
			u.stuck += 1
			u.need_path = true
			return false
		if d <= rem:
			u.x = wx
			u.y = wy
			rem -= d
			u.path_i += 2
		else:
			u.x = nx
			u.y = ny
			rem = 0
	return u.path_i >= u.path.size()


## v2 flying units: a straight line to the goal point (no A*, no path budget, no blocked-tile
## checks), position clamped to the map.
func _advance_fly(u: Ent) -> bool:
	if u.need_path:
		u.need_path = false
		u.path = PackedInt32Array([clampi(u.gx, 0, W * MT - 1), clampi(u.gy, 0, H * MT - 1)])
		u.path_i = 0
	if u.path_i >= u.path.size():
		return true
	u.state = S_MOVING
	var spd := u.speed
	if u.slowed_until > tick:
		spd = spd * (100 - u.slowed_pct) / 100
	var wx := u.path[u.path_i]
	var wy := u.path[u.path_i + 1]
	var dx := wx - u.x
	var dy := wy - u.y
	var d := isqrt(dx * dx + dy * dy)
	if d > 0:
		u.fx = dx
		u.fy = dy
	if d <= spd:
		u.x = wx
		u.y = wy
		u.path_i += 2
	else:
		u.x = clampi(u.x + dx * spd / d, 0, W * MT - 1)
		u.y = clampi(u.y + dy * spd / d, 0, H * MT - 1)
	return u.path_i >= u.path.size()


# ================================================================ unit logic

func _update_unit(u: Ent) -> void:
	if u.cd > 0:
		u.cd -= 1
	if u.valved:
		if u.still_until > tick:   # it burst: it stands still and keeps its orders
			u.state = S_IDLE
			return
		if u.cd > 0:
			u.cd -= _boost(u)
	u.state = S_IDLE
	# --- current combat target
	if u.target != -1 and u.order != O_ABILITY:
		var t: Ent = ents.get(u.target)
		var lost: bool = t == null or not t.alive or not is_foe(u.owner, t.owner) or not _vis(u.owner, t) \
				or (u.order == O_IDLE and _dist_to(u, t) > (maxi(u.vision, u.rng + 1500) if v2 else u.vision))
		if not lost and u.min_rng > 0 and u.order != O_ATTACK and _dist_to(u, t) < u.min_rng:
			lost = true    # v2 siege: an auto-acquired target inside min_range is dropped
		if lost:
			u.target = -1
			u.chase_tile = -1
			if u.order == O_ATTACK:
				_clear_orders(u)
			elif u.order == O_AMOVE:
				_set_dest_point(u, u.ogx, u.ogy)
			else:
				u.path = PackedInt32Array()
				u.path_i = 0
		else:
			_engage(u, t)
			return
	# --- auto-acquire
	if u.dmg > 0 and (u.order == O_IDLE or u.order == O_AMOVE) and (tick + u.seq) % int(rules.get("scan_interval", 5)) == 0:
		var radius := u.vision if u.order == O_AMOVE else maxi(u.rng + 1500, u.notice)
		var t := _acquire(u, radius)
		if t != null:
			u.target = t.id
			u.chase_tile = -1
			_engage(u, t)
			return
	match u.order:
		O_MOVE, O_AMOVE:
			if u.drive_by and u.cd <= 0 and u.order == O_MOVE:
				var prey := _acquire(u, u.rng)
				if prey != null:
					_fire(u, prey)
			if _advance(u):
				_clear_orders(u)
		O_GATHER:
			_gather(u)
		O_BUILD:
			_construct(u)
		O_ABILITY:
			_ability(u)


## Defensive fire for buildings with dmg > 0 (HQ security turret). Range is from the building centre.
func _turret(b: Ent) -> void:
	if b.cd > 0:
		b.cd -= 1
	if b.cd > 0 and b.valve:
		b.cd -= _boost(b)
	var t: Ent = null
	if b.target != -1:
		t = ents.get(b.target)
		if t == null or not t.alive or not is_foe(b.owner, t.owner) or not _vis(b.owner, t) or _center_dist(b, t) > b.rng:
			t = null
			b.target = -1
	if t == null and (tick + b.seq) % int(rules.get("scan_interval", 5)) == 0:
		t = _acquire(b, b.rng, true)
		if t != null:
			b.target = t.id
	if t != null and b.cd <= 0:
		_fire(b, t)


func _center_dist(a: Ent, b: Ent) -> int:
	var dx := b.ox - a.x
	var dy := b.oy - a.y
	return maxi(0, isqrt(dx * dx + dy * dy) - b.radius)


func _engage(u: Ent, t: Ent) -> void:
	var d := _dist_to(u, t)
	u.fx = t.ox - u.x
	u.fy = t.oy - u.y
	if d <= u.rng:
		u.path = PackedInt32Array()
		u.path_i = 0
		u.need_path = false
		if d < u.min_rng:
			# v2 siege: too close to fire; hold position (an explicit attack order keeps waiting)
			u.state = S_IDLE
			return
		u.state = S_ATTACKING
		if u.cd <= 0:
			_fire(u, t)
		return
	# chase
	var tt := _tile_of_p(t.ox, t.oy, u.owner)
	if (u.chase_tile < 0 or _tile_far(u.chase_tile, tt, 1)) and tick >= u.repath_tick or (u.path_i >= u.path.size() and not u.need_path):
		u.chase_tile = tt
		u.repath_tick = tick + 20
		if _unit_target(t):
			_set_dest(u, t.ox, t.oy, tt % W, tt / W, tt % W, tt / W)
		else:
			var rt := _ring_slack(u.rng) if v2 else maxi(0, u.rng / MT - 1)
			_set_dest(u, t.x, t.y, t.tx - 1 - rt, t.ty - 1 - rt, t.tx + t.w + rt, t.ty + t.h + rt)
	_advance(u)
	u.state = S_MOVING


func _tile_far(a: int, b: int, lim: int) -> bool:
	return absi(a % W - b % W) > lim or absi(a / W - b / W) > lim


func _acquire(u: Ent, radius: int, units_only: bool = false) -> Ent:
	var best: Ent = null
	var best_score := 1 << 62
	var pad := radius + 3000
	var cx0 := clampi((u.x - pad) / 8000, 0, _cw - 1)
	var cx1 := clampi((u.x + pad) / 8000, 0, _cw - 1)
	var cy0 := clampi((u.y - pad) / 8000, 0, _ch - 1)
	var cy1 := clampi((u.y + pad) / 8000, 0, _ch - 1)
	var vis: PackedByteArray = players[u.owner].visible
	var team := _team[u.owner]
	for cy in range(cy0, cy1 + 1):
		for cx in range(cx0, cx1 + 1):
			for e: Ent in _cells[cy * _cw + cx]:
				if _team[e.owner] == team or not e.alive:
					continue
				var unit_target := _unit_target(e)
				if units_only and not unit_target and not e.walking:
					continue
				if vis[_tile_of_p(e.ox, e.oy, u.owner)] == 0:
					continue
				if e.stealth > 0 and ((e.det >> u.owner) & 1) == 0:
					continue    # v2 sensor not detected by this player
				var d := _center_dist(u, e) if units_only else _dist_to(u, e)
				if d > radius or d < u.min_rng:
					continue
				var prio := 2
				if unit_target:
					prio = 0 if e.dmg > 0 or e.type == Decoys.TANK else 1
				if airships:
					if u.type == Airships.TYPE:   # bombs are for guns, then for buildings
						prio = 2 if unit_target else (0 if e.dmg > 0 else 1)
					elif e.type == Airships.TYPE and _dmg_pct(u.wpn, e.acls) < 50:
						prio = 3   # whoever hardly reaches it shoots at everything else first
				var score := prio * 1000000000 + d * 4096 + (e.id & 4095)
				if score < best_score:
					best_score = score
					best = e
	return best


func _fire(u: Ent, t: Ent) -> void:
	u.cd = u.cd_max
	if u.valved:
		u.hot_until = tick + Pressure.rule("hot_ticks")
	var jit := int(rules.get("damage_jitter_pct", 10))
	var dmg := u.dmg
	if jit > 0:
		dmg = u.dmg * (100 - jit + rng.randi_range(0, 2 * jit)) / 100
	if lamplighters and u.kind == K_UNIT and _is_lamplighter(u.owner):
		dmg = dmg * _light_pct(u) / 100
	if dmg < 1:
		dmg = 1
	var shot := {"from": u.id, "to": t.id, "tx": float(t.ox) / MT, "ty": float(t.oy) / MT,
		"unit_type": u.type, "owner": u.owner, "travel_ticks": u.proj_ticks}
	if airships and u.type == Airships.TYPE:
		shot["weapon"] = u.wpn
	_event("shot", u.x, u.y, shot)
	var pr := Proj.new()
	pr.impact = tick + u.proj_ticks
	pr.owner = u.owner
	pr.src = u.id
	pr.target = t.id
	pr.x = t.ox
	pr.y = t.oy
	pr.dmg = dmg
	pr.splash = u.splash
	pr.splash_pct = u.splash_pct
	pr.bld_pct = u.bld_pct
	pr.slow_pct = u.slow_pct
	pr.slow_ticks = u.slow_ticks
	pr.utype = u.type
	pr.wpn = u.wpn
	# even instant hits are resolved after every entity has acted this tick (simultaneous fire:
	# a unit killed this tick still gets its shot off, so id order gives no first-shot advantage)
	_projs.append(pr)


func _update_projectiles() -> void:
	var keep: Array = []
	for pr: Proj in _projs:
		if pr.impact <= tick:
			_impact(pr)
		else:
			keep.append(pr)
	_projs = keep


## A burning airship loses strength every tick until it falls.
func _burn() -> void:
	for e: Ent in _order:
		if e.alight_at < 0 or not e.alive:
			continue
		var total := e.max_hp * Airships.rule("alight_pct") / 100
		var n := Airships.rule("burn_ticks")
		var k := tick - e.alight_at + 1
		e.hp -= total * k / n - total * (k - 1) / n
		if e.hp <= 0:
			e.hp = 0
			e.alive = false
			e.killer = e.lit_by
			_dead.append(e)


func _ignite(e: Ent, by: int) -> void:
	e.alight_at = tick
	e.lit_by = by
	_event("ignite", e.x, e.y, {"to": e.id, "owner": e.owner, "unit_type": e.type})
	_note(e.owner, "airship %d is on fire at (%d,%d): it will fall, choose where" % [e.id, e.x / MT, e.y / MT])


## A dead airship sinks for a while, gliding on if it was flying, and then crashes. Adds what the screen needs to `d`.
func _fall(e: Ent, d: Dictionary) -> void:
	var pr := Proj.new()
	pr.crash = true
	pr.impact = tick + Airships.rule("fall_ticks")
	pr.owner = e.owner
	pr.src = e.id
	pr.x = e.x
	pr.y = e.y
	var far := isqrt(e.fx * e.fx + e.fy * e.fy)
	if e.state == S_MOVING and far > 0:
		pr.x = clampi(e.x + e.fx * Airships.rule("glide") / far, 0, W * MT - 1)
		pr.y = clampi(e.y + e.fy * Airships.rule("glide") / far, 0, H * MT - 1)
	pr.dmg = int(udata[e.type][e.faction]["crash_dmg"])
	pr.splash = Airships.rule("crash_radius")
	pr.wpn = "crash"
	pr.utype = e.type
	_projs.append(pr)
	d["fall_ticks"] = Airships.rule("fall_ticks")
	d["crash_x"] = float(pr.x) / MT
	d["crash_y"] = float(pr.y) / MT
	d["facing"] = atan2(float(e.fy), float(e.fx))


## Whatever lies under the crash is hurt, its own side too: all of it inside half the radius, half of it further out.
## Another airship there catches fire; what flies otherwise is above it.
func _crash(pr: Proj) -> void:
	var total := 0
	var pad := pr.splash + 3000
	for cy in range(clampi((pr.y - pad) / 8000, 0, _ch - 1), clampi((pr.y + pad) / 8000, 0, _ch - 1) + 1):
		for cx in range(clampi((pr.x - pad) / 8000, 0, _cw - 1), clampi((pr.x + pad) / 8000, 0, _cw - 1) + 1):
			for e: Ent in _cells[cy * _cw + cx]:
				if not e.alive or e.owner < 0:
					continue
				var dx := maxi(0, absi(e.x - pr.x) - e.w * MT / 2)
				var dy := maxi(0, absi(e.y - pr.y) - e.h * MT / 2)
				var d := maxi(0, isqrt(dx * dx + dy * dy) - (e.radius if _unit_target(e) else 0))
				if d > pr.splash:
					continue
				var by := pr.owner if is_foe(pr.owner, e.owner) else -1
				if e.flying:
					if e.type == Airships.TYPE and e.alight_at < 0:
						_ignite(e, by)
					continue
				total += _damage(e, pr.dmg * _dmg_pct(pr.wpn, e.acls) / (100 if d * 2 <= pr.splash else 200), by, pr.src)
	if breakers:
		_leave_wreck(pr.utype, int(udata[pr.utype][players[pr.owner].faction]["cost"]), Breakers.wreck("unit_pct"), pr.x, pr.y)
	_event("crash", pr.x, pr.y, {"from": pr.src, "owner": pr.owner, "unit_type": pr.utype, "radius": float(pr.splash) / MT, "damage": total})


func _impact(pr: Proj) -> void:
	if pr.crash:
		_crash(pr)
		return
	var t: Ent = ents.get(pr.target)
	var ix := pr.x
	var iy := pr.y
	var total := 0
	if t != null and t.alive and multi and not is_foe(pr.owner, t.owner):
		ix = t.x   # a worker an ally took over while the shot was on its way: it does no harm to it
		iy = t.y
	elif t != null and t.alive:
		ix = t.x
		iy = t.y
		var dm := pr.dmg
		if v2:
			dm = dm * _dmg_pct(pr.wpn, t.acls) / 100
		elif t.kind == K_BUILDING:
			dm = dm * pr.bld_pct / 100
		total += _damage(t, dm, pr.owner, pr.src)
		if breakers:
			if pr.wpn == "torch" and t.alive and t.type == Airships.TYPE and t.alight_at < 0:
				_ignite(t, pr.owner)
			if t.carrying > 0 and t.type == "worker" and pr.utype == "raider" and _is_wrecker(pr.owner):
				players[pr.owner].brass += t.carrying   # a Magpie grabs what the worker carries
				_event("grab", t.x, t.y, {"from": pr.src, "to": t.id, "owner": pr.owner, "damage": t.carrying})
				t.carrying = 0
		if pr.slow_pct > 0 and t.kind == K_UNIT:
			t.slowed_until = tick + pr.slow_ticks
			t.slowed_pct = pr.slow_pct
	if lamplighters and pr.utype == "siege" and _is_lamplighter(pr.owner):   # a flare: light, sight and fire on that ground
		var fd: Dictionary = Lamplighters.data().flare
		_flares.append([ix, iy, tick + int(fd.ticks), pr.owner])
		players[pr.owner].reveals.append([ix, iy, int(fd.radius), tick + int(fd.ticks)])
		_event("flare", ix, iy, {"from": pr.src, "owner": pr.owner, "radius": float(fd.radius) / MT, "ticks": int(fd.ticks)})
	if pr.splash > 0:
		var sd := pr.dmg * pr.splash_pct / 100
		var r := pr.splash
		var cx0 := clampi((ix - r - 3000) / 8000, 0, _cw - 1)
		var cx1 := clampi((ix + r + 3000) / 8000, 0, _cw - 1)
		var cy0 := clampi((iy - r - 3000) / 8000, 0, _ch - 1)
		var cy1 := clampi((iy + r + 3000) / 8000, 0, _ch - 1)
		for cy in range(cy0, cy1 + 1):
			for cx in range(cx0, cx1 + 1):
				for e: Ent in _cells[cy * _cw + cx]:
					if not _unit_target(e) or not e.alive or _team[e.owner] == _team[pr.owner] or e.id == pr.target:
						continue
					var dx := e.x - ix
					var dy := e.y - iy
					var rr := r + e.radius
					if dx * dx + dy * dy <= rr * rr:
						total += _damage(e, sd * _dmg_pct(pr.wpn, e.acls) / 100 if v2 else sd, pr.owner, pr.src)
	_event("hit", ix, iy, {"from": pr.src, "to": pr.target, "unit_type": pr.utype, "owner": pr.owner, "damage": total, "splash": float(pr.splash) / MT})


## v2: rules.damage_table[weapon][armour class] percent (100 when the weapon is unknown).
func _dmg_pct(wpn: String, acls: int) -> int:
	var row = dmg_table.get(wpn)
	if row == null:
		return 100
	return int(row[acls])


func _damage(e: Ent, raw: int, by_owner: int, by_id: int) -> int:
	if not e.alive:
		return 0
	if e.guise != "" and by_owner >= 0:
		_find_out(e, by_owner)
	if e.walking and _tech_done(e.owner, "iron_knees"):
		raw = raw * (100 - int(tdata["iron_knees"].less_pct)) / 100
	var d := raw - e.armor
	if d < 1:
		d = 1
	e.hp -= d
	if e.owner >= 0 and tick - players[e.owner].last_alert > 200:
		players[e.owner].last_alert = tick
		players[e.owner].alert_x = e.x
		players[e.owner].alert_y = e.y
		_event("alert", e.x, e.y, {"owner": e.owner, "to": e.id})
		_note(e.owner, "%s %d under attack at (%d,%d)" % [e.type, e.id, e.x / MT, e.y / MT])
	if e.hp <= 0:
		e.hp = 0
		e.alive = false
		e.killer = by_owner
		_dead.append(e)
	elif e.valved and e.press >= Pressure.rule("red") and d > 0:
		_jolt(e, d, by_owner)
	if e.alive and e.kind == K_UNIT and e.dmg > 0 and e.order == O_IDLE and e.target == -1:
		var a: Ent = ents.get(by_id)
		if a != null and a.alive:
			e.target = by_id
			e.chase_tile = -1
	if airships and e.alive and e.type == Airships.TYPE and e.alight_at < 0 and e.hp * 100 <= e.max_hp * Airships.rule("alight_pct"):
		_ignite(e, by_owner)
	return d


func _cleanup() -> void:
	for e: Ent in _dead:
		if e.killer == KILLED_BY_FRICTION:
			# friction: a site that failed to complete leaves without a death event or a loss in stats
			for yy in range(e.ty, e.ty + e.h):
				for xx in range(e.tx, e.tx + e.w):
					block[yy * W + xx] = 0
			ents.erase(e.id)
			continue
		if e.kind == K_WRECK:
			ents.erase(e.id)
			continue
		if e.guise != "":
			_set_block(e, 0)
			_event("death", e.x, e.y, {"to": e.id, "owner": e.owner, "unit_type": e.type, "kind": "building"})
			ents.erase(e.id)
			continue
		if breakers and e.cost > 0 and e.type != Airships.TYPE:   # an airship's lies where it crashes
			_leave_wreck(e.type, e.cost, Breakers.wreck("unit_pct" if e.kind == K_UNIT else "building_pct"), e.x, e.y, e.fx, e.fy)
		var death := {"to": e.id, "unit_type": e.type, "owner": e.owner, "kind": KIND_NAMES[e.kind]}
		if airships and e.type == Airships.TYPE:
			_fall(e, death)
		_event("death", e.x, e.y, death)
		if e.kind == K_RESOURCE:
			block[e.ty * W + e.tx] = 0
		elif e.kind == K_BUILDING:
			if not e.walking:   # on its legs it stands on nobody's ground
				_set_block(e, 0)
			var pl: Player = players[e.owner]
			pl.buildings_lost += 1
			pl.value_lost += e.cost
			if e.killer >= 0 and e.killer != e.owner:
				players[e.killer].value_destroyed += e.cost
			_note(e.owner, "%s %d destroyed at (%d,%d)" % [e.type, e.id, e.x / MT, e.y / MT])
			if e.killer >= 0 and e.killer != e.owner:
				_note(e.killer, "destroyed enemy %s %d" % [e.type, e.id])
			if e.type == "hq":
				pl.hq_alive -= 1
				_event("hq_destroyed", e.x, e.y, {"to": e.id, "owner": e.owner})
		else:
			var pl: Player = players[e.owner]
			pl.units_lost += 1
			pl.value_lost += e.cost
			if e.killer >= 0 and e.killer != e.owner:
				players[e.killer].kills += 1
				players[e.killer].value_destroyed += e.cost
				_note(e.killer, "killed enemy %s %d" % [e.type, e.id])
			_note(e.owner, "lost %s %d at (%d,%d)" % [e.type, e.id, e.x / MT, e.y / MT])
		ents.erase(e.id)
	_dead.clear()
	_order = _order.filter(func(x): return x.alive)
	_check_hq_win()


func _check_hq_win() -> void:
	if _scn != null or _winner != -1:
		return    # a scenario decides its own end (a side may have no HQ at all)
	var fallen := []
	for p: Player in players:
		if p.out_tick < 0 and p.hq_alive <= 0:
			fallen.append(p.idx)
	if not fallen.is_empty():
		_seats_fall(fallen, "hq")


## These seats leave the match now. When one team or none is left, the match is over and the board stays as it is;
## otherwise everything the fallen seats own leaves the map and the others play on.
func _seats_fall(fallen: Array, reason: String) -> void:
	for p in fallen:
		players[p].out_tick = tick
	var live := _live_teams()
	if live.size() <= 1:
		_winner = live[0] if live.size() == 1 else players.size()
		_win_reason = reason
	for p in fallen:
		if multi:
			var pl: Player = players[p]
			_event("seat_out", pl.start_x * MT, pl.start_y * MT, {"owner": p, "reason": reason, "teams_left": live.size()})
			for q in players.size():
				_note(q, "you are out of the match (%s)" % reason if q == p else "%s seat %d is out of the match (%s)" % ["enemy" if is_foe(p, q) else "allied", p, reason])
		if live.size() > 1:
			_scuttle(p)


## Everything seat p owns leaves the map: no kills, no losses, no wrecks. Its masts become neutral.
func _scuttle(p: int) -> void:
	for e: Ent in _order:
		if not e.alive or e.owner != p:
			continue
		e.alive = false
		if e.kind == K_BUILDING and not e.walking:
			_set_block(e, 0)
		_event("scuttled", e.x, e.y, {"to": e.id, "unit_type": e.type, "owner": p, "kind": KIND_NAMES[e.kind]})
		ents.erase(e.id)
	_order = _order.filter(func(x): return x.alive)
	for m: Mast in masts:
		if m.owner == p:
			m.owner = -1
		if m.capturer == p:
			m.capturer = -1
			m.progress = 0
	_queue = _queue.filter(func(q): return q[2] != p)
	_late = _late.filter(func(q): return q[2] != p)
	for q: Player in players:
		for id in q.known.keys():
			if not ents.has(id) and int(q.known[id][9]) == p:
				q.known.erase(id)


## The seats of team t (its lowest seat), ascending.
func _members(t: int) -> Array:
	return range(_team.size()).filter(func(p): return _team[p] == t)


## Teams with a seat still in the match, by their lowest seat.
func _live_teams() -> Array:
	var out := []
	for p: Player in players:
		if p.out_tick < 0 and not out.has(_team[p.idx]):
			out.append(_team[p.idx])
	return out


## The tick team t left: when its last seat did; -1 while one is in.
func _team_out_tick(t: int) -> int:
	var last := -1
	for p in _members(t):
		if players[p].out_tick < 0:
			return -1
		last = maxi(last, players[p].out_tick)
	return last


## Headquarters health of team t, to compare: the mean of its seats in thousandths (a fallen one counts as 0), times 12,
## so that the mean of up to four stays whole.
func _team_hp(t: int) -> int:
	var n := 0
	var seats := _members(t)
	for p in seats:
		n += _hq_hp(p) * 1000 / maxi(1, _hq_max_hp(p))
	return n * 12 / seats.size()


func _hq_hp(p: int) -> int:
	var s := 0
	for e: Ent in _order:
		if e.alive and e.owner == p and e.type == "hq":
			s += e.hp
	return s


func _hq_max_hp(p: int) -> int:
	if sides_version >= 2 and Sides.plays(config):   # Fortress makes the whole stronger, not the share of it that is left
		for e: Ent in _order:
			if e.alive and e.owner == p and e.type == "hq":
				return e.max_hp
	return int(bdata["hq"][players[p].faction]["hp"])


## A player who has no units, nothing in production and cannot afford the cheapest unit can never
## act again: they are eliminated (all at once -> decided by HQ hp %, like the tick cap). In a team it takes every
## seat still in: an ally's standing guns and sight are worth keeping.
func _check_elimination() -> void:
	var stuck := []
	for p: Player in players:
		stuck.append(p.out_tick < 0)
	for e: Ent in _order:
		if e.alive and e.owner >= 0 and stuck[e.owner]:
			if e.kind == K_UNIT or (e.kind == K_BUILDING and not e.queue.is_empty()):
				stuck[e.owner] = false
	for p in players.size():
		if stuck[p]:
			var cheapest := 1 << 30
			for e: Ent in _order:
				if e.alive and e.owner == p and e.kind == K_BUILDING and e.done:
					for ut in e.trains:
						if v2 and not (_tech_ok(p, String(udata[ut][e.faction].get("requires_tech", ""))) and _building_ok(p, udata[ut][e.faction])):
							continue
						cheapest = mini(cheapest, Mechs.min_cost(ut, e.faction) if mechs and Mechs.is_chassis(ut) else int(udata[ut][e.faction]["cost"]))
			if players[p].brass >= cheapest:
				stuck[p] = false
	var fallen := []
	var live := _live_teams()
	var teams_stuck := 0
	for t in live:
		var in_play := _members(t).filter(func(p): return players[p].out_tick < 0)
		if in_play.all(func(p): return stuck[p]):
			fallen.append_array(in_play)
			teams_stuck += 1
	if teams_stuck == 0:
		return
	if teams_stuck == live.size():
		_decide_by_hp()
		_win_reason = "elimination"
	else:
		_seats_fall(fallen, "elimination")
	if _winner != -1:
		_event("alert", 0, 0, {"owner": -1, "reason": "elimination"})


func _tech_ok(p: int, tech: String) -> bool:
	return tech == "" or _tech_done(p, tech)


## An airship needs a finished lab: "requires_building" of a unit's faction entry.
func _building_ok(p: int, st: Dictionary) -> bool:
	return not airships or not st.has("requires_building") or _has_done(p, String(st.requires_building))


## rules.mast[key] (v2 mast rules).
func _mast_rule(key: String, def: int) -> int:
	var mr = rules.get("mast", {})
	if mr is Dictionary:
		return int(mr.get(key, def))
	return def


## v2 masts (spec-v2 §6). Every MAST_INTERVAL ticks: capture / decay / contest, then mast victory
## (after the HQ and elimination checks of this tick). Income every mast.income_ticks.
func _update_masts(t: int) -> void:
	var it := maxi(1, _mast_rule("income_ticks", 100))
	if t % it == 0:
		var inc := _mast_rule("income", 5)
		for m: Mast in masts:
			if m.owner >= 0:
				var pl: Player = players[m.owner]
				pl.brass += inc
				pl.resources_gathered += inc
				pl.mast_income += inc
	if t % MAST_INTERVAL != 0:
		return
	var cr := _mast_rule("capture_radius", 3000)
	var cap_t := maxi(1, _mast_rule("capture_ticks", 300))
	var r2 := cr * cr
	for m: Mast in masts:
		var here := []
		here.resize(players.size())
		here.fill(0)
		for e: Ent in _order:
			if e.alive and e.kind == K_UNIT and e.owner >= 0 and e.type != "worker" and e.type != Airships.TYPE:
				var dx := e.x - m.x
				var dy := e.y - m.y
				if dx * dx + dy * dy <= r2:
					here[e.owner] += 1
		# the seat with the most units there takes it (ties: whoever is taking it already, then the lower seat);
		# units of two teams contest it
		var who := -1
		m.contested = false
		for p in here.size():
			if here[p] == 0:
				continue
			if who != -1 and _team[p] != _team[who]:
				m.contested = true
			elif who == -1 or here[p] > here[who] or (here[p] == here[who] and p == m.capturer):
				who = p
		if m.contested:
			continue
		if who == -1 or (m.owner >= 0 and _team[who] == _team[m.owner]):
			# nobody (or only the owner) present: progress decays
			m.progress = maxi(0, m.progress - MAST_INTERVAL)
			if m.progress == 0:
				m.capturer = -1
			continue
		if m.capturer < 0 or _team[m.capturer] != _team[who]:
			m.progress = 0
		m.capturer = who
		m.progress += MAST_INTERVAL
		if m.progress >= cap_t:
			var prev := m.owner
			m.owner = who
			m.capturer = -1
			m.progress = 0
			_event("mast_capture", m.x, m.y, {"to": m.id, "owner": who, "prev_owner": prev, "unit_type": "mast"})
			_note(who, "captured mast %d at (%d,%d)" % [m.id, m.tx, m.ty])
			for q in players.size():
				if q != who:
					_note(q, "%s captured mast %d at (%d,%d)" % ["enemy" if is_foe(q, who) else "ally", m.id, m.tx, m.ty])
	# mast victory: hold a majority for victory_ticks
	var vt := _mast_rule("victory_ticks", 0)
	if vt <= 0 or _scn != null:
		return
	var need := masts.size() / 2 + 1
	var owned := _masts_owned()
	for p: Player in players:
		if owned[p.idx] >= need:
			p.mast_hold += MAST_INTERVAL
		else:
			p.mast_hold = 0
	for p in players.size():
		if players[p].mast_hold >= vt and _winner == -1:
			_winner = _team[p]
			_win_reason = "mast"
			_event("mast_victory", W * MT / 2, H * MT / 2, {"owner": p, "masts": owned[p], "hold_ticks": players[p].mast_hold})
			for q in _members(_team[p]):
				_note(q, "mast victory: held %d of %d masts for %d ticks" % [owned[p], masts.size(), players[p].mast_hold])
			for q in players.size():
				if is_foe(p, q):
					_note(q, "defeat: the enemy held %d of %d masts for %d ticks" % [owned[p], masts.size(), players[p].mast_hold])


## Masts held by each seat's team.
func _masts_owned() -> Array:
	var out := []
	for p in players.size():
		out.append(0)
		for m: Mast in masts:
			if m.owner >= 0 and _team[m.owner] == _team[p]:
				out[p] += 1
	return out


## The team with the healthiest headquarters wins; equals at the top draw.
func _decide_by_hp() -> void:
	var best := -1
	_winner = players.size()
	for t in _live_teams():
		var hp := _team_hp(t)
		if hp > best:
			best = hp
			_winner = t
		elif hp == best:
			_winner = players.size()


# ---------------------------------------------------------------- economy

func _start_gather(u: Ent, nid: int) -> void:
	_clear_orders(u)
	u.order = O_GATHER
	u.gnode = nid
	if u.carrying >= u.carry_cap:
		u.gphase = G_TO_DROP
		var hq := _nearest_drop(u)
		if hq != null:
			_go_drop(u, hq)
			u.dpath = hq.id
	else:
		u.gphase = G_TO_NODE
		var nd: Ent = ents[nid]
		_set_dest(u, nd.x, nd.y, nd.tx - 1, nd.ty - 1, nd.tx + 1, nd.ty + 1)


## To the ring round a drop-off. A Crawler has moved since it was last asked, so its tile is taken from where it is.
func _go_drop(u: Ent, d: Ent) -> void:
	if d.kind == K_UNIT:
		_set_dest(u, d.x, d.y, d.x / MT - 1, d.y / MT - 1, d.x / MT + 1, d.y / MT + 1)
	else:
		_set_dest(u, d.x, d.y, d.tx - 1, d.ty - 1, d.tx + d.w, d.ty + d.h)


func _nearest_drop(u: Ent) -> Ent:
	if v2:
		return _nearest_drop_v2(u)
	if u.drop != -1:
		var d: Ent = ents.get(u.drop)
		if d != null and d.alive and d.owner == u.owner:
			return d
	var best: Ent = null
	var bd := 1 << 62
	for e: Ent in _order:
		if e.alive and e.owner == u.owner and e.type == "hq" and e.done:
			var d := _dist_to(u, e)
			if d < bd:
				bd = d
				best = e
	u.drop = best.id if best != null else -1
	return best


func _nearest_node(u: Ent, from_x: int, from_y: int) -> Ent:
	var best: Ent = null
	var bd := 1 << 62
	var lim := int(rules.get("node_search_tiles", 16)) * MT
	var ex: PackedByteArray = players[u.owner].explored
	for e: Ent in _order:
		if e.alive and e.kind == K_RESOURCE and e.amount > 0 and ex[e.ty * W + e.tx] != 0:
			var dx := e.x - from_x
			var dy := e.y - from_y
			var d := dx * dx + dy * dy
			if d < bd and d <= lim * lim:
				bd = d
				best = e
	return best


## v2: nearest finished own drop-off (hq or depot), cached per worker. The cache is dropped when its
## drop-off dies (checked here) or when a new drop-off finishes (_invalidate_drops).
func _nearest_drop_v2(u: Ent) -> Ent:
	if u.drop != -1:
		var d: Ent = ents.get(u.drop)
		if d != null and d.alive and d.owner == u.owner and d.done and d.dropoff and not d.walking:
			return d
	var best: Ent = null
	var bd := 1 << 62
	for e: Ent in _order:
		if e.alive and e.owner == u.owner and e.dropoff and e.done and not e.walking:
			var d := _dist_to(u, e)
			if d < bd:
				bd = d
				best = e
	u.drop = best.id if best != null else -1
	return best


func _invalidate_drops(p: int) -> void:
	for e: Ent in _order:
		if e.owner == p and e.kind == K_UNIT:
			e.drop = -1


## v2 saturation: valid holders of a node's mining slots are workers in the mining phase on it.
func _slot_holder(nd: Ent, id: int) -> bool:
	var m: Ent = ents.get(id)
	return m != null and m.alive and m.kind == K_UNIT and m.order == O_GATHER and m.gphase == G_MINING and m.gnode == nd.id


func _miner_count(nd: Ent) -> int:
	var n := 0
	for id in nd.miners:
		if _slot_holder(nd, id):
			n += 1
	return n


## Take a mining slot at nd for u (prunes stale holders first). Called in entity id order, so the
## lowest id gets a freed slot first.
func _take_slot(nd: Ent, u: Ent) -> bool:
	var keep: Array = []
	for id in nd.miners:
		if id != u.id and _slot_holder(nd, id):
			keep.append(id)
	if keep.size() >= (Breakers.wreck("miners") if nd.kind == K_WRECK else node_miners):
		nd.miners = keep
		return false
	keep.append(u.id)
	nd.miners = keep
	return true


## Nearest explored node with a free mining slot within node_search_tiles of u (ties: lower id).
func _free_node(u: Ent, exclude: int) -> Ent:
	var best: Ent = null
	var bd := 1 << 62
	if u.wreck_ticks > 0:   # a Picker goes for the next wreck in reach before it goes back to digging
		var far := Breakers.wreck("search")
		for e: Ent in _order:
			if e.kind == K_WRECK and e.alive and e.id != exclude and e.amount > 0 and _vis(u.owner, e) and _miner_count(e) < Breakers.wreck("miners"):
				var d := (e.x - u.x) * (e.x - u.x) + (e.y - u.y) * (e.y - u.y)
				if d < bd and d <= far * far:
					bd = d
					best = e
		if best != null:
			return best
	var lim := int(rules.get("node_search_tiles", 16)) * MT
	var ex: PackedByteArray = players[u.owner].explored
	for e: Ent in _order:
		if e.alive and e.kind == K_RESOURCE and e.id != exclude and e.amount > 0 and ex[e.ty * W + e.tx] != 0:
			var dx := e.x - u.x
			var dy := e.y - u.y
			var d := dx * dx + dy * dy
			if d < bd and d <= lim * lim and _miner_count(e) < node_miners:
				bd = d
				best = e
	return best


## A worker at an occupied node waits next to it; after miner_wait_switch_ticks it moves to the
## nearest free node if there is one (and otherwise keeps waiting and checks again later).
func _wait_for_slot(u: Ent, nd: Ent) -> void:
	u.waiting = true
	u.path = PackedInt32Array()
	u.path_i = 0
	u.need_path = false
	u.state = S_GATHERING
	u.fx = nd.x - u.x
	u.fy = nd.y - u.y
	u.wait_t += 1
	if u.wait_t < int(rules.get("miner_wait_switch_ticks", 20)):
		return
	u.wait_t = 0
	var alt := _free_node(u, nd.id)
	if alt != null:
		u.waiting = false
		u.gnode = alt.id
		_set_dest(u, alt.x, alt.y, alt.tx - 1, alt.ty - 1, alt.tx + 1, alt.ty + 1)


func _gather(u: Ent) -> void:
	match u.gphase:
		G_TO_NODE:
			var nd: Ent = ents.get(u.gnode)
			if nd == null or not nd.alive:
				nd = _free_node(u, -1) if v2 and node_miners > 0 else null
				if nd == null:
					nd = _nearest_node(u, u.x, u.y)
				if nd == null:
					_set_idle(u)
					return
				u.gnode = nd.id
				if v2:
					u.waiting = false    # its node ran dry while it waited: walking to a new one
					u.wait_t = 0
				_set_dest(u, nd.x, nd.y, nd.tx - 1, nd.ty - 1, nd.tx + 1, nd.ty + 1)
			if _dist_to(u, nd) <= int(rules.get("gather_range", 1300)):
				if v2 and node_miners > 0:
					if not _take_slot(nd, u):
						_wait_for_slot(u, nd)
						return
					u.waiting = false
					u.wait_t = 0
				u.gphase = G_MINING
				u.mine_t = u.wreck_ticks if nd.kind == K_WRECK else u.gather_ticks
				u.path = PackedInt32Array()
				u.path_i = 0
				u.need_path = false
				u.state = S_GATHERING
				return
			if u.path_i >= u.path.size() and not u.need_path:
				_set_dest(u, nd.x, nd.y, nd.tx - 1, nd.ty - 1, nd.tx + 1, nd.ty + 1)
			_advance(u)
			u.state = S_GATHERING if u.carrying > 0 else S_MOVING
		G_MINING:
			u.state = S_GATHERING
			var nd: Ent = ents.get(u.gnode)
			if nd == null or not nd.alive:
				u.gphase = G_TO_NODE
				return
			u.fx = nd.x - u.x
			u.fy = nd.y - u.y
			u.mine_t -= 1
			if u.mine_t > 0:
				return
			var take := mini(u.carry_cap - u.carrying, nd.amount)
			if v2:
				# yield_pct: a trip carries carry * yield_pct / 100; the mining slot frees now
				take = clampi(u.carry_cap * nd.yld / 100 - u.carrying, 0, nd.amount)
				nd.miners.erase(u.id)
			nd.amount -= take
			nd.hp = nd.amount
			u.carrying += take if nd.kind != K_WRECK or not _tech_done(u.owner, "strip_crews") else take * (100 + int(tdata["strip_crews"].wreck_pct)) / 100
			if u.wreck_ticks > 0:
				u.drop = -1   # a Crawler may be nearer by now
			_event("gather", nd.x, nd.y, {"from": u.id, "to": nd.id, "owner": u.owner})
			if nd.amount <= 0 and nd.alive:
				nd.alive = false
				_dead.append(nd)
			u.gphase = G_TO_DROP
			var hq := _nearest_drop(u)
			if hq == null:
				_set_idle(u)
				return
			_go_drop(u, hq)
			u.dpath = hq.id
		G_TO_DROP:
			var hq := _nearest_drop(u)
			if hq == null:
				_set_idle(u)
				return
			if v2 and hq.id != u.dpath:
				# the nearest drop-off changed (one died or a closer one finished): re-route
				_go_drop(u, hq)
				u.dpath = hq.id
			if _dist_to(u, hq) <= int(rules.get("deposit_range", 900)):
				var pl: Player = players[u.owner]
				var got := u.carrying
				if v2 and hq.type == "depot":
					got += got * _refine_pct(hq) / 100
				pl.brass += got
				pl.resources_gathered += got
				_event("deposit", u.x, u.y, {"from": u.id, "to": hq.id, "owner": u.owner, "damage": got})
				u.carrying = 0
				u.gphase = G_TO_NODE
				var nd: Ent = ents.get(u.gnode)
				if nd == null or not nd.alive:
					nd = _free_node(u, -1) if v2 and node_miners > 0 else null
					if nd == null:
						nd = _nearest_node(u, u.x, u.y)
					if nd == null:
						_set_idle(u)
						return
					u.gnode = nd.id
				_set_dest(u, nd.x, nd.y, nd.tx - 1, nd.ty - 1, nd.tx + 1, nd.ty + 1)
				u.state = S_GATHERING
				return
			if u.path_i >= u.path.size() and not u.need_path:
				_go_drop(u, hq)
			_advance(u)
			u.state = S_GATHERING


func _construct(u: Ent) -> void:
	var b: Ent = ents.get(u.site)
	if b == null or not b.alive or b.done:
		_set_idle(u)
		return
	if _footprint_distance(u, b) <= int(rules.get("build_range", 900)):
		u.state = S_BUILDING
		u.path = PackedInt32Array()
		u.path_i = 0
		u.need_path = false
		u.fx = b.x - u.x
		u.fy = b.y - u.y
		var before := b.max_hp * 9 / 10 * b.bprog / b.btotal
		b.bprog += 1
		var after := b.max_hp * 9 / 10 * b.bprog / b.btotal
		b.hp = mini(b.max_hp, b.hp + after - before)
		if b.bprog >= b.btotal:
			if _fr_on and b.guise == "" and _fr_site_failed(b, u):
				_set_idle(u)
				return
			b.done = true
			if b.type == Decoys.FACTORY:
				# The owner gets the worker back after eight seconds. The enemy's bar,
				# HP and completion sound must not jump at that private boundary.
				b.apparent_finish = tick + 1 + int(bdata.factory[b.faction].build_ticks) - b.btotal
				b.apparent_builder = u.id
			var pl: Player = players[b.owner]
			pl.buildings_built += 1
			_event("build_done", b.x, b.y, {"to": b.id, "from": u.id, "unit_type": b.type, "owner": b.owner})
			_note(b.owner, "%s %d finished" % [b.type, b.id])
			if v2 and b.dropoff:
				_invalidate_drops(b.owner)
			_set_idle(u)
		return
	if u.path_i >= u.path.size() and not u.need_path:
		_set_dest(u, b.x, b.y, b.tx - 1, b.ty - 1, b.tx + b.w, b.ty + b.h)
	_advance(u)


func _ability(u: Ent) -> void:
	if pressure and u.type == "worker":
		_vent(u)
		return
	if v2 and u.ability == "jam":
		_ability_jam(u)
		return
	var t: Ent = ents.get(u.target)
	if t == null or not t.alive or not is_foe(u.owner, t.owner) or not _vis(u.owner, t):
		_clear_orders(u)
		return
	var d := _dist_to(u, t)
	if d <= u.ab_range:
		u.fx = t.ox - u.x
		u.fy = t.oy - u.y
		var old := t.owner
		_note(old, "worker %d was hijacked!" % t.id)
		t.owner = u.owner
		t.drop = -1
		_set_idle(t)
		t.carrying = 0
		if v2:
			_recompute(t, false)    # the new owner's techs apply (e.g. logistics carry)
			t.hp = mini(t.hp, t.max_hp)
		u.ab_ready = tick + u.ab_cd
		players[u.owner].ability_ready = tick + u.ab_pcd
		_event("ability", u.x, u.y, {"from": u.id, "to": t.id, "unit_type": u.ability, "owner": u.owner, "tx": float(t.x) / MT, "ty": float(t.y) / MT})
		_note(u.owner, "hijacked enemy worker %d" % t.id)
		_clear_orders(u)
		return
	var tt := _tile_of_p(t.ox, t.oy, u.owner)
	if u.chase_tile != tt and tick >= u.repath_tick or (u.path_i >= u.path.size() and not u.need_path):
		u.chase_tile = tt
		u.repath_tick = tick + 20
		_set_dest(u, t.ox, t.oy, tt % W, tt / W, tt % W, tt / W)
	_advance(u)


## v2 Hackers tank jam: walk into ability range of the target building (like hijack), then the
## building cannot fire until tick + jam_ticks.
func _ability_jam(u: Ent) -> void:
	var t: Ent = ents.get(u.target)
	if t == null or not t.alive or not is_foe(u.owner, t.owner) or t.kind != K_BUILDING or not _vis(u.owner, t):
		_clear_orders(u)
		return
	if _dist_to(u, t) <= u.ab_range:
		u.fx = t.x - u.x
		u.fy = t.y - u.y
		t.jammed_until = tick + u.jam_ticks
		u.ab_ready = tick + u.ab_cd
		_event("jam", u.x, u.y, {"from": u.id, "to": t.id, "owner": u.owner, "unit_type": "jam",
			"tx": float(t.x) / MT, "ty": float(t.y) / MT, "until": t.jammed_until})
		_note(u.owner, "jammed enemy %s %d until tick %d" % [t.type, t.id, t.jammed_until])
		_note(t.owner, "%s %d jammed (cannot fire) until tick %d" % [t.type, t.id, t.jammed_until])
		_clear_orders(u)
		return
	if (u.path_i >= u.path.size() and not u.need_path) or u.chase_tile == -1:
		u.chase_tile = t.ty * W + t.tx
		var rt := _ring_slack(u.ab_range)
		_set_dest(u, t.x, t.y, t.tx - 1 - rt, t.ty - 1 - rt, t.tx + t.w + rt, t.ty + t.h + rt)
	_advance(u)


# ---------------------------------------------------------------- buildings

func _update_building(b: Ent) -> void:
	if not b.done:
		b.state = S_CONSTRUCTING
		return
	if b.walking:   # on its legs it does nothing else
		b.state = S_MOVING
		return
	if b.still_until > tick:   # it burst (docs/pressure.md)
		b.state = S_IDLE
		return
	var work := 1 + _boost(b)
	if b.dmg > 0 and b.jammed_until <= tick:
		_turret(b)
	if b.rtech != "":
		b.rprog += work
		if b.rprog >= b.rtotal:
			_finish_research(b)
	if b.queue.is_empty():
		b.state = S_IDLE
		return
	b.state = S_TRAINING
	if _fr_var > 0 and b.qprog == 0:   # friction: train time drawn when the unit starts
		b.qvar = rng.randi_range(-_fr_var, _fr_var)
	b.qprog += work
	var ut: String = b.queue[0]
	var lo: Array = b.qparts[0] if mechs else []
	if b.qprog < _head_ticks(b):
		return
	b.queue.remove_at(0)
	if mechs:
		b.qparts.remove_at(0)
	b.qprog = 0
	if _fr_on:
		b.qvar = 0
		if _fr_train_failed(b, ut, lo):
			return
	var tx := b.rally_x if b.rally_set else W * MT / 2
	var ty := b.rally_y if b.rally_set else H * MT / 2
	var pt := _spawn_point(b, tx, ty, 0)
	var u := _spawn_unit(b.owner, ut, pt.x, pt.y, b.faction, lo)
	var pl: Player = players[b.owner]
	pl.units_built += 1
	_event("train_done", u.x, u.y, {"from": b.id, "to": u.id, "unit_type": ut, "owner": b.owner} if lo.is_empty() else
		{"from": b.id, "to": u.id, "unit_type": ut, "owner": b.owner, "loadout": lo.duplicate()})
	_note(b.owner, ("%s %d ready at %s %d" % [ut, u.id, b.type, b.id]) if lo.is_empty() else ("%s %d (%s) ready at %s %d" % [ut, u.id, Mechs.label(lo), b.type, b.id]))
	if b.rally_set:
		if b.rally_node != -1 and u.carry_cap > 0 and ents.has(b.rally_node) and ents[b.rally_node].alive:
			_start_gather(u, b.rally_node)
		else:
			u.order = O_MOVE
			_set_dest_point(u, b.rally_x, b.rally_y)


## Train time of unit type ut for this owner (v2: minus the owner's train_pct effects).
func _train_ticks(owner: int, faction: String, ut: String, parts: Array = []) -> int:
	var tt := int(udata[ut][faction]["train_ticks"]) if parts.is_empty() else Mechs.train_ticks(ut, faction, parts)
	if v2 and owner >= 0:
		var pct := int(players[owner].fx.get(ut, {}).get("train_pct", 0))
		if pct != 0:
			tt = maxi(1, _pct_of(tt, 100 - pct))
	return tt


## Mechs: brass paid for queue entry i of building b (a mech's loadout included; the cancel refund).
func _queued_cost(b: Ent, i: int) -> int:
	var ut: String = b.queue[i]
	if mechs and i < b.qparts.size() and not (b.qparts[i] as Array).is_empty():
		return Mechs.cost(ut, b.faction, b.qparts[i])
	return int(udata[ut][b.faction]["cost"])


## v * pct / 100 rounded to nearest (half up), integer-only. Percent effects round so small values
## still move (Cutout dmg 6 * 115% = 6.9 -> 7, where truncation would leave 6).
static func _pct_of(v: int, pct: int) -> int:
	return (v * pct + 50) / 100


## v2: a research finished. Its effects apply to every existing own entity now (stats are rebuilt
## from data base + all done effects) and to future spawns.
func _finish_research(b: Ent) -> void:
	var tech := b.rtech
	var pl: Player = players[b.owner]
	b.rtech = ""
	b.rprog = 0
	b.rtotal = 0
	if not pl.tech_done.has(tech):
		pl.tech_done.append(tech)
		pl.tech_mask |= 1 << tech_ids.find(tech)
	_rebuild_fx(pl)
	for e: Ent in _order:
		if e.alive and e.owner == b.owner and e.kind != K_RESOURCE and e.kind != K_WRECK:
			_recompute(e, true)
	_event("research_done", b.x, b.y, {"from": b.id, "owner": b.owner, "tech": tech, "unit_type": b.type})
	_note(b.owner, "research %s done (%s)" % [tech, String(tdata[tech].get("name", tech))])


## Sum every done tech's effects per affected type ("army" = every unit type except worker).
func _rebuild_fx(pl: Player) -> void:
	var fx := {}
	for tech in pl.tech_done:
		for ef in tdata[tech].get("effects", []):
			var ts = ef.get("types", [])
			var lst: Array = army_types if (ts is String and ts == "army") else (ts if ts is Array else [])
			var key := String(ef.get("key", ""))
			for t in lst:
				if not fx.has(t):
					fx[t] = {}
				fx[t][key] = int(fx[t].get(key, 0)) + int(ef.get("value", 0))
	pl.fx = fx


## v2: recompute an entity's tech-affected stats from its data base values plus the owner's done
## effects (never compounded). raise_hp: current hp rises by the max-hp increase (hp_pct).
func _recompute(e: Ent, raise_hp: bool) -> void:
	var st: Dictionary = (e.base if not e.base.is_empty() else udata[e.type][e.faction]) if e.kind == K_UNIT else bdata[e.type][e.faction]
	var fx: Dictionary = players[e.owner].fx.get(e.type, {})
	e.dmg = _pct_of(int(st.get("dmg", 0)), 100 + int(fx.get("dmg_pct", 0)))
	e.armor = int(st.get("armor", 0)) + int(fx.get("armor_add", 0))
	e.rng = int(st.get("range", 0)) + int(fx.get("range_add", 0))
	e.ab_range = int(st.get("ability_range", 0)) + int(fx.get("ability_range_add", 0))
	if e.kind == K_UNIT:
		e.speed = _pct_of(int(st.get("speed", 100)), 100 + int(fx.get("speed_pct", 0)))
		e.carry_cap = int(st.get("carry", 0)) + int(fx.get("carry_add", 0))
		e.slow_ticks = _pct_of(int(st.get("slow_ticks", 0)), 100 + int(fx.get("slow_ticks_pct", 0)))
	var mh := _pct_of(int(st["hp"]), 100 + int(fx.get("hp_pct", 0)))
	if raise_hp and mh > e.max_hp:
		e.hp += mh - e.max_hp
	e.max_hp = mh
	if e.hp > e.max_hp:
		e.hp = e.max_hp


# ---------------------------------------------------------------- spatial

func _build_cells() -> void:
	for c in _cells:
		c.clear()
	for e: Ent in _order:
		if e.alive and e.kind != K_RESOURCE and e.kind != K_WRECK:
			_cells[clampi(e.y / 8000, 0, _ch - 1) * _cw + clampi(e.x / 8000, 0, _cw - 1)].append(e)


## The worker needs a fixed site during construction. Once finished the shell
## has no engine, but passing traffic can push it just like a parked tank.
func _can_be_pushed(e: Ent) -> bool:
	return e.kind == K_UNIT or (e.type == Decoys.TANK and e.done and int(config.get("false_reports_version", Decoys.VERSION)) >= 2)


## Light local avoidance: push overlapping units apart (gathering workers ghost through).
func _separate() -> void:
	var keys := PackedInt64Array()
	var list: Array = []
	for e: Ent in _order:
		if e.alive and _can_be_pushed(e) and e.order != O_GATHER and e.state != S_BUILDING and not e.flying:
			keys.append((e.x << 20) | list.size())
			list.append(e)
	var n := keys.size()
	if n < 2:
		return
	keys.sort()
	var maxr := 1100
	# accumulate all pushes first, then apply: order-independent (mirror-symmetric)
	var acc_x := PackedInt32Array()
	var acc_y := PackedInt32Array()
	acc_x.resize(list.size())
	acc_y.resize(list.size())
	acc_x.fill(0)
	acc_y.fill(0)
	for i in n:
		var ai := keys[i] & 0xFFFFF
		var a: Ent = list[ai]
		for j in range(i + 1, n):
			var bi := keys[j] & 0xFFFFF
			var b: Ent = list[bi]
			var dx := b.x - a.x
			if dx > maxr:
				break
			var dy := b.y - a.y
			if dy > maxr or dy < -maxr:
				continue
			var rr := a.radius + b.radius
			var d2 := dx * dx + dy * dy
			if d2 >= rr * rr:
				continue
			var d := isqrt(d2)
			var push := (rr - d) / 2 + 1
			if push > 60:
				push = 60
			var ux: int
			var uy: int
			if d == 0:
				# exact overlap: the lower id goes -x, the higher +x; when both belong to one player,
				# that is x as this player sees the map, so every side's split is the image of player 0's
				ux = 1000 if a.id < b.id else -1000
				uy = 0
				var f := _frame[a.owner] if a.owner == b.owner else FRAME_SAME
				if (f & 1) == 1:
					uy = ux
					ux = 0
				if (f & 2) != 0:
					ux = -ux
				if (f & 4) != 0:
					uy = -uy
				d = 1000
			else:
				ux = dx * 1000 / d
				uy = dy * 1000 / d
			# moving units yield to stationary ones (and attackers hold ground)
			var wa := 1 if a.state != S_ATTACKING else 0
			var wb := 1 if b.state != S_ATTACKING else 0
			if wa + wb == 0:
				wa = 1
				wb = 1
			acc_x[ai] -= ux * push * wa / 1000
			acc_y[ai] -= uy * push * wa / 1000
			acc_x[bi] += ux * push * wb / 1000
			acc_y[bi] += uy * push * wb / 1000
	for i in list.size():
		if acc_x[i] != 0 or acc_y[i] != 0:
			_nudge(list[i], clampi(acc_x[i], -120, 120), clampi(acc_y[i], -120, 120))


func _nudge(e: Ent, dx: int, dy: int) -> void:
	if dx == 0 and dy == 0:
		return
	var nx := clampi(e.x + dx, 1, W * MT - 1)
	var ny := clampi(e.y + dy, 1, H * MT - 1)
	var tile := _tile_of_p(nx, ny, e.owner)
	if block[tile] == 0:
		e.x = nx
		e.y = ny
		if e.type == Decoys.TANK:
			e.tx = tile % W
			e.ty = tile / W


# ---------------------------------------------------------------- fog

## Half-widths per row of a radius-r tile disc (row j <-> dy = j - r).
func _circle(r: int) -> PackedInt32Array:
	if _circles.has(r):
		return _circles[r]
	var o := PackedInt32Array()
	for dy in range(-r, r + 1):
		var hw := 0
		while (hw + 1) * (hw + 1) + dy * dy <= r * r + r:
			hw += 1
		o.append(hw)
	_circles[r] = o
	return o


func _update_fog() -> void:
	if v2:
		_detect_sensors()
	for p: Player in players:
		var team := _team[p.idx]
		if team != p.idx:
			# allies share what they see and have seen: the team's lowest seat has it already
			p.visible = players[team].visible
			p.explored = players[team].explored
			_remember_buildings(p)
			continue
		var vis := PackedByteArray()
		vis.resize(W * H)
		vis.fill(0)
		var ex := p.explored
		var done := {}
		for e: Ent in _order:
			if not e.alive or e.owner < 0 or _team[e.owner] != team or e.guise != "":
				continue
			var r := e.vision / MT
			var ct := _tile_of_p(e.x, e.y, e.owner)
			var key := ct * 64 + r
			if done.has(key):
				continue
			done[key] = true
			var cx := ct % W
			var cy := ct / W
			var hws := _circle(r)
			for j in hws.size():
				var yy := cy - r + j
				if yy < 0 or yy >= H:
					continue
				var hw := hws[j]
				var row := yy * W
				var k := row + maxi(cx - hw, 0)
				var kend := row + mini(cx + hw, W - 1)
				while k <= kend:
					vis[k] = 1
					ex[k] = 1
					k += 1
		if v2:
			_fog_extra_v2(p, vis, ex)
		p.visible = vis
		p.explored = ex
		_remember_buildings(p)


## Enemy buildings player p sees now are remembered; a remembered one is forgotten once its place is seen empty.
func _remember_buildings(p: Player) -> void:
	for e: Ent in _order:
		if e.alive and e.kind == K_BUILDING and is_foe(p.idx, e.owner) and _vis(p.idx, e):
			var shown := _appearance(p.idx, e)
			if shown.kind != K_BUILDING:
				continue
			var kb := [shown.type, e.tx, e.ty, e.w, e.h, tick, e.x, e.y]
			if v2:
				kb.append(e.doctrine)    # v2: a lab's doctrine is remembered once seen
				kb.append(e.owner)
			p.known[e.id] = kb
	var gone: Array = []
	for id in p.known:
		if not ents.has(id) or not ents[id].alive or ents[id].owner == p.idx:
			var kb: Array = p.known[id]
			if p.visible[_tile_of_p(kb[6], kb[7], p.idx)] != 0:
				gone.append(id)
	for id in gone:
		p.known.erase(id)


## Only a team's own units or light can inspect a disguise. A sweep supplies vision alone.
func _inspect_decoys() -> void:
	for b: Ent in _order:
		if not b.alive or b.guise == "":
			continue
		for lamp in _lights:
			var lx: int = b.x - lamp[0]
			var ly: int = b.y - lamp[1]
			if lamp[3] != _team[b.owner] and lx * lx + ly * ly <= lamp[2]:
				_find_out(b, lamp[3])
		for u: Ent in _order:
			if u.kind != K_UNIT or not u.alive or not is_foe(b.owner, u.owner) or b.found_by & (1 << _team[u.owner]):
				continue
			var dx := b.x - u.x
			var dy := b.y - u.y
			var reach := mini(Decoys.REVEAL, u.vision)
			if dx * dx + dy * dy <= reach * reach and _vis(u.owner, b):
				_find_out(b, u.owner)
		if b.apparent_finish == tick + 1:
			_event("facade_ready", b.x, b.y, {"to": b.id, "from": b.apparent_builder, "unit_type": b.type, "owner": b.owner})
		elif b.apparent_finish == tick and tick > 0:
			# The worker's last hammer stroke lasts through the completion frame.
			b.apparent_finish = 0
			b.apparent_builder = -1


func _find_out(b: Ent, seat: int) -> void:
	if not is_foe(b.owner, seat):
		return
	var team := _team[seat]
	if b.found_by & (1 << team):
		return
	b.found_by |= 1 << team
	_event("found_out", b.x, b.y, {"to": b.id, "seat": seat, "owner": seat})
	for q in _members(team):
		players[q].sightings.erase(b.id)
		players[q].known.erase(b.id)
		_note(q, "found out %s %d at (%d,%d)" % [b.type, b.id, b.x / MT, b.y / MT])


## The watcher gets the ordinary unit or factory fields through the very same observation
## and view writers. This short-lived description is never put in the simulation.
func _appearance(p: int, b: Ent) -> Ent:
	if b.guise == "" or (p >= 0 and (p == _omni_p or not is_foe(p, b.owner) or b.found_by & (1 << _team[p]))):
		return b
	if p < 0 and _winner >= 0:
		return b
	var e := Ent.new()
	e.id = b.id
	e.owner = b.owner
	e.faction = b.faction
	e.type = b.guise
	e.kind = K_UNIT if e.type == "tank" else K_BUILDING
	e.x = b.x
	e.y = b.y
	e.ox = b.ox
	e.oy = b.oy
	e.tx = b.tx
	e.ty = b.ty
	e.w = b.w
	e.h = b.h
	var stats := _stats_for(e.owner, e.type)
	e.radius = int(stats.get("radius", 0))
	e.fx = b.fx
	e.fy = b.fy
	e.done = b.done or e.kind == K_UNIT
	e.btotal = int(stats.get("build_ticks", 1))
	e.bprog = e.btotal if e.done else mini(b.bprog, e.btotal)
	if b.apparent_finish > tick:
		e.done = false
		e.bprog = e.btotal - (b.apparent_finish - tick)
	_recompute(e, false)
	e.hp = e.max_hp if e.done else maxi(1, e.max_hp / 10) + e.max_hp * 9 / 10 * e.bprog / e.btotal
	if "valved" in e:    # Overpressure: an idle machine has a cold gauge
		e.set("valved", bool(get("pressure")))
	return e


## Seat-facing live events. The original stays available to the post-match world recorder.
## A worker setting up a tank would identify the trick, so that work is private to its side.
func event_for(p: int, ev: Dictionary) -> Dictionary:
	if not reports_on:
		return ev
	if ev.type == "found_out":
		return ev if p >= 0 and not is_foe(p, ev.seat) else {}
	var type := str(ev.get("unit_type", ""))
	if not Decoys.COVER.has(type):
		return ev
	var shown := ev.duplicate()
	shown.erase("_found_by")
	if p >= 0 and (not is_foe(p, ev.owner) or int(ev.get("_found_by", 0)) & (1 << _team[p])):
		return {} if ev.type == "facade_ready" else shown
	if type == Decoys.FACTORY and ev.type == "build_done":
		return {}
	if ev.type == "facade_ready":
		shown.type = "build_done"
	if type == Decoys.TANK and ev.type in ["build_start", "build_done"]:
		return {}
	shown.unit_type = Decoys.COVER[type]
	if shown.has("kind") and type == Decoys.TANK:
		shown.kind = "unit"
	return shown



## Capture only what was seen. Retire hidden ids by time or sight of the last tile,
## independently of the current position or survival of the enemy.
func _remember_units() -> void:
	for p: Player in players:
		for e: Ent in _order:
			if not e.alive or (e.kind != K_UNIT and e.type != Decoys.TANK):
				continue
			if not is_foe(p.idx, e.owner):
				p.sightings.erase(e.id)   # a hijacked worker now belongs to our side
			elif _vis(p.idx, e):
				var shown := _appearance(p.idx, e)
				if shown.kind == K_UNIT:
					p.sightings[e.id] = [shown.type, e.owner, e.x, e.y, tick]
				else:
					p.sightings.erase(e.id)
		for id in p.sightings.keys():
			var r: Array = p.sightings[id]
			if r[4] < tick and (tick - r[4] >= REPORT_TICKS or p.visible[_tile_of_p(r[2], r[3], p.idx)] != 0):
				p.sightings.erase(id)


func _reports(p: Player) -> Array:
	var out := []
	var ids := p.sightings.keys()
	ids.sort()
	for id in ids:
		var r: Array = p.sightings[id]
		if r[4] < tick:
			out.append({"id": id, "type": r[0], "x": _f1(r[2]), "y": _f1(r[3]), "last_seen_tick": r[4], "owner": r[1]})
	return out


## v2 vision extras for player p's team: masts it holds and active sweeps (expired sweeps are dropped here).
func _fog_extra_v2(p: Player, vis: PackedByteArray, ex: PackedByteArray) -> void:
	for m: Mast in masts:
		if m.owner >= 0 and _team[m.owner] == _team[p.idx]:
			_stamp(vis, ex, m.ty * W + m.tx, _mast_rule("vision", 6000) / MT)
	for q in _members(_team[p.idx]):
		var pl: Player = players[q]
		if pl.reveals.is_empty():
			continue
		var keep: Array = []
		for rv in pl.reveals:
			if int(rv[3]) > tick:
				keep.append(rv)
				_stamp(vis, ex, _tile_of_p(int(rv[0]), int(rv[1]), q), int(rv[2]) / MT)
		pl.reveals = keep


## Mark a radius-r tile disc around tile index ct as visible and explored.
func _stamp(vis: PackedByteArray, ex: PackedByteArray, ct: int, r: int) -> void:
	var cx := ct % W
	var cy := ct / W
	var hws := _circle(r)
	for j in hws.size():
		var yy := cy - r + j
		if yy < 0 or yy >= H:
			continue
		var hw := hws[j]
		var row := yy * W
		var k := row + maxi(cx - hw, 0)
		var kend := row + mini(cx + hw, W - 1)
		while k <= kend:
			vis[k] = 1
			ex[k] = 1
			k += 1


## v2 sensors: an enemy detects a sensor while one of its units or buildings is within the
## sensor's stealth_radius (centre to centre). Recomputed at the fog cadence; read by _vis/_acquire.
func _detect_sensors() -> void:
	for s: Ent in _order:
		if not s.alive or s.stealth <= 0:
			continue
		var det := 0
		var r2 := s.stealth * s.stealth
		for e: Ent in _order:
			if not e.alive or e.owner < 0 or e.owner == s.owner or ((det >> e.owner) & 1) == 1:
				continue
			if e.kind == K_RESOURCE or e.kind == K_WRECK:
				continue
			var dx := e.x - s.x
			var dy := e.y - s.y
			if dx * dx + dy * dy <= r2:
				det |= 1 << e.owner
				if multi:
					for q in _members(_team[e.owner]):
						det |= 1 << q
		for l in _lights:   # nothing hides in the light
			if l[3] != _team[s.owner] and (l[0] - s.x) * (l[0] - s.x) + (l[1] - s.y) * (l[1] - s.y) <= l[2]:
				for q in _members(l[3]):
					det |= 1 << q
		s.det = det


func _vis(p: int, e: Ent) -> bool:
	if _omni_p >= 0 and _omni_p == p:
		return true
	if multi and e.owner >= 0 and _team[e.owner] == _team[p]:
		return true
	if e.stealth > 0 and e.owner != p and ((e.det >> p) & 1) == 0:
		return false
	if lamplighters and airships and e.type == Airships.TYPE and _searched(p, e):
		return true
	var v: PackedByteArray = players[p].visible
	if _unit_target(e):
		return v[_tile_of_p(e.ox, e.oy, p)] != 0
	if v[_tile_of_p(e.x, e.y, p)] != 0:
		return true
	var x1 := e.tx + e.w - 1
	var y1 := e.ty + e.h - 1
	return v[e.ty * W + e.tx] != 0 or v[e.ty * W + x1] != 0 or v[y1 * W + e.tx] != 0 or v[y1 * W + x1] != 0


func is_visible_to(p: int, id: int) -> bool:
	var e: Ent = ents.get(id)
	if e == null or not e.alive:
		return _mast_ids.has(id)    # v2 masts are public map objects (v1: always false here)
	if p < 0 or e.owner == p:
		return true
	if e.kind == K_RESOURCE:
		return players[p].explored[e.ty * W + e.tx] != 0
	return _vis(p, e)


# ================================================================ view / observe

func _ent_dict(e: Ent, viewer: int) -> Dictionary:
	var d := {
		"id": e.id, "owner": e.owner, "kind": KIND_NAMES[e.kind], "type": e.type,
		"x": float(e.x) / MT, "y": float(e.y) / MT, "hp": e.hp, "max_hp": e.max_hp,
		"facing": atan2(float(e.fy), float(e.fx)) if _unit_target(e) else 0.0,
		"state": STATE_NAMES[e.state], "target": e.target, "progress": 1.0, "carrying": e.carrying,
		"faction": e.faction,
	}
	if e.kind == K_BUILDING:
		d["progress"] = float(e.bprog) / float(e.btotal) if not e.done else 1.0
		d["tx"] = e.tx
		d["ty"] = e.ty
		d["w"] = e.w
		d["h"] = e.h
		d["queue"] = e.queue.duplicate()
		d["train_progress"] = float(e.qprog) / float(_head_ticks(e)) if not e.queue.is_empty() else 0.0
		if mechs:
			d["queue_loadouts"] = e.qparts.duplicate(true)
		d["state"] = STATE_NAMES[S_CONSTRUCTING] if not e.done else (STATE_NAMES[S_TRAINING] if not e.queue.is_empty() else "idle")
		if v2:
			if e.rtech != "":
				d["research"] = e.rtech
				d["research_progress"] = float(e.rprog) / float(maxi(1, e.rtotal))
			if e.doctrine != "":
				d["doctrine"] = e.doctrine
			if e.jammed_until > tick:
				d["jammed"] = true
			if e.stealth > 0:
				d["stealth"] = true
			if e.type == Lamplighters.LAMP:
				d["lit"] = e.lit
			if e.walking:
				d["walking"] = true
				d["facing"] = atan2(float(e.fy), float(e.fx))
	elif e.kind == K_RESOURCE or e.kind == K_WRECK:
		if e.kind == K_WRECK:
			d["of"] = e.of
			d["facing"] = atan2(float(e.fy), float(e.fx))
		d["amount"] = e.amount
		d["state"] = "idle"
		d["tx"] = e.tx
		d["ty"] = e.ty
		d["w"] = 1
		d["h"] = 1
		if v2 and e.yld != 100:
			d["yield_pct"] = e.yld
	else:
		d["radius"] = float(e.radius) / MT
		d["slowed"] = e.slowed_until > tick
		d["order"] = ORDER_NAMES[e.order]
		if v2:
			if e.flying:
				d["flying"] = true
			if e.alight_at >= 0:
				d["burning"] = true
			if e.waiting:
				d["waiting"] = true
		if not e.parts.is_empty():
			d["loadout"] = e.parts.duplicate()
	if e.valved:
		d["pressure"] = float(e.press) * 100.0 / Pressure.rule("full")
		# The dial is public in sight. Only the machine's side and spectators see the green lamp.
		d["valve"] = e.valve and not is_foe(viewer, e.owner)
		d["burst"] = e.still_until > tick
	return d


## v2 view() entity for a mast (public state, shown to every player).
func _mast_dict(m: Mast) -> Dictionary:
	return {
		"id": m.id, "owner": m.owner, "kind": "mast", "type": "mast",
		"x": float(m.x) / MT, "y": float(m.y) / MT, "hp": 0, "max_hp": 0, "facing": 0.0,
		"state": "contested" if m.contested else "idle", "target": -1,
		"progress": float(m.progress) / float(maxi(1, _mast_rule("capture_ticks", 300))),
		"capturer": m.capturer, "contested": m.contested, "carrying": 0, "faction": "",
		"tx": m.tx, "ty": m.ty, "w": 1, "h": 1,
	}


func _view(p: int) -> Dictionary:
	var out: Array = []
	var ex: PackedByteArray = _all_visible if p < 0 else players[p].explored
	for actual: Ent in _order:
		var e := _appearance(p, actual)
		if not e.alive:
			continue
		if p < 0 or e.owner == p:
			out.append(_ent_dict(e, p))
		elif e.kind == K_RESOURCE:
			if ex[e.ty * W + e.tx] != 0:
				out.append(_ent_dict(e, p))
		elif _vis(p, e):
			out.append(_ent_dict(e, p))
	if p >= 0:
		var pl: Player = players[p]
		for id in pl.known:
			var e: Ent = ents.get(id)
			if e != null and e.alive and _vis(p, e):
				continue
			var kb: Array = pl.known[id]
			out.append({"id": id, "owner": kb[9] if kb.size() > 9 else 1 - p, "kind": "building", "type": kb[0], "x": float(kb[6]) / MT, "y": float(kb[7]) / MT,
				"tx": kb[1], "ty": kb[2], "w": kb[3], "h": kb[4], "hp": -1, "max_hp": -1, "facing": 0.0, "state": "idle",
				"target": -1, "progress": 1.0, "carrying": 0, "ghost": true, "last_seen_tick": kb[5]})
			if kb.size() > 8 and String(kb[8]) != "":
				out[out.size() - 1]["doctrine"] = kb[8]
	if v2:
		for m: Mast in masts:
			out.append(_mast_dict(m))
	var frame := {
		"tick": tick,
		"entities": out,
		"visible": _all_visible if p < 0 else players[p].visible,
		"explored": _all_visible if p < 0 else players[p].explored,
		"width": W, "height": H,
	}
	if reports_on:
		if p >= 0:
			frame["reports"] = _reports(players[p])
		var workers := {}
		for row in out:
			if row.type != "worker":
				continue
			if row.order == "idle":
				workers[row.id] = row
			if row.order != "build":
				continue
			var site: Ent = ents.get(ents[row.id].site)
			if site != null and site.type == Decoys.TANK and _appearance(p, site).type == "tank":
				# A tank has no construction bar or visible builder.
				row.order = "idle"
				row.state = "idle"
				row.target = -1
		for row in out:
			if row.type != "factory":
				continue
			var site: Ent = ents.get(row.id)
			if site != null and site.apparent_finish >= tick and workers.has(site.apparent_builder):
				var builder: Ent = ents[site.apparent_builder]
				if _footprint_distance(builder, site) <= int(rules.get("build_range", 900)):
					workers[builder.id].order = "build" if site.apparent_finish > tick else "idle"
					workers[builder.id].state = "building"
	return frame


func _clock(t: int) -> String:
	var s := t / TICKS_PER_SEC
	return "%02d:%02d" % [s / 60, s % 60]


func _bld_obs(b: Ent) -> Dictionary:
	var q: Array = []
	for i in b.queue.size():
		var ut: String = b.queue[i]
		var lo: Array = b.qparts[i] if mechs else []
		var tt := _train_ticks(b.owner, b.faction, ut, lo)
		if i == 0 and b.qvar != 0:
			tt = _head_ticks(b)   # friction: the drawn train time of the unit in production
		q.append({"unit": ut, "left_ticks": tt - b.qprog if i == 0 else tt} if lo.is_empty() else
			{"unit": ut, "loadout": lo.duplicate(), "left_ticks": tt - b.qprog if i == 0 else tt})
	var d := {"id": b.id, "type": b.type, "x": _f1(b.x), "y": _f1(b.y), "tile": [b.tx, b.ty], "hp": b.hp, "max_hp": b.max_hp, "done": b.done, "queue": q}
	if not b.done:
		d["progress"] = b.bprog * 100 / b.btotal
	if b.type == Lamplighters.LAMP:
		d["lit"] = b.lit
	if b.walking:
		d["walking"] = true
		d["settles_at"] = [b.to_tx, b.to_ty]
	if b.rally_set:
		d["rally"] = {"x": _f1(b.rally_x), "y": _f1(b.rally_y)}
	if v2:
		if not b.done:
			# the worker building it, or null: an unattended site can be resumed with build
			var bu := _site_builder(b)
			d["builder"] = bu if bu != -1 else null
		if b.rtech != "":
			d["researching"] = {"tech": b.rtech, "left_ticks": b.rtotal - b.rprog}
		if b.doctrine != "":
			d["doctrine"] = b.doctrine
		if b.jammed_until > tick:
			d["jammed"] = true
		if _has_ability(b):
			d["ability"] = b.ability
			d["ability_ready_in"] = maxi(0, b.ab_ready - tick)
		if b.valved and b.done:
			_valve_obs(b, d)
	return d


func _unit_obs(u: Ent) -> Dictionary:
	var d := {"id": u.id, "type": u.type, "x": _f1(u.x), "y": _f1(u.y), "hp": u.hp, "max_hp": u.max_hp,
		"state": STATE_NAMES[u.state], "orders": ORDER_NAMES[u.order]}
	if u.target != -1:
		d["target"] = u.target
	if u.carry_cap > 0:
		d["carrying"] = u.carrying
		if u.order == O_GATHER:
			d["target"] = u.gnode
	if v2:
		if _has_ability(u):
			d["ability"] = u.ability
			d["ability_ready_in"] = maxi(0, maxi(u.ab_ready, players[u.owner].ability_ready if u.ab_pcd > 0 else 0) - tick)
	elif u.ability != "":
		d["ability"] = u.ability
		d["ability_ready_in"] = maxi(0, maxi(u.ab_ready, players[u.owner].ability_ready) - tick)
	if u.slowed_until > tick:
		d["slowed"] = true
	if v2:
		if u.waiting and u.order == O_GATHER:
			d["waiting"] = true
		if u.flying:
			d["flying"] = true
		if u.alight_at >= 0:
			d["burning"] = true
		if u.valved:
			_valve_obs(u, d)
	if lamplighters and _is_lamplighter(u.owner):
		d["in_light"] = _in_light(u)
	if not u.parts.is_empty():
		d["loadout"] = u.parts.duplicate()
	return d


func _observe(p: int) -> Dictionary:
	var pl: Player = players[p]
	var en := _nearest_foe(p)
	var hq = null
	var blds: Array = []
	var units: Array = []
	var unit_ents: Array = []
	var enemies: Array = []
	var resources: Array = []
	var idle_workers: Array = []
	var idle_blds: Array = []
	var army := 0
	var threats := 0
	var hq_ent: Ent = null
	var has_worker := false
	var train: Dictionary = {}
	var omni := _omni_p == p
	var waiting_ws: Array = []
	for e: Ent in _order:
		if not e.alive:
			continue
		if e.owner == p:
			if e.kind == K_BUILDING:
				if e.type == "hq" and hq == null:
					hq = _bld_obs(e)
					hq_ent = e
				else:
					blds.append(_bld_obs(e))
				if v2:
					if e.done and not e.walking and not e.trains.is_empty():
						var tl := _trainable(p, e)
						if not tl.is_empty():
							train[str(e.id)] = tl
							if e.queue.is_empty():
								idle_blds.append(e.id)
				elif e.done and not e.trains.is_empty():
					train[str(e.id)] = e.trains.duplicate()
					if e.queue.is_empty():
						idle_blds.append(e.id)
			else:
				unit_ents.append(e)
				if e.type == "worker":
					has_worker = true
					if e.order == O_IDLE:
						idle_workers.append(e.id)
					elif v2 and e.waiting and e.order == O_GATHER:
						waiting_ws.append(e.id)
				else:
					army += e.pop
	for e: Ent in _order:
		if not e.alive:
			continue
		if e.kind == K_RESOURCE:
			if omni or pl.explored[e.ty * W + e.tx] != 0:
				var rd := {"id": e.id, "type": e.type, "x": _f1(e.x), "y": _f1(e.y), "amount": e.amount}
				if v2 and e.yld != 100:
					rd["yield_pct"] = e.yld
				resources.append(rd)
		elif e.kind == K_WRECK:
			continue   # _wrecks_obs
		elif is_foe(p, e.owner) and _vis(p, e):
			e = _appearance(p, e)
			var d := {"id": e.id, "type": e.type, "x": _f1(e.x), "y": _f1(e.y), "hp": e.hp, "max_hp": e.max_hp, "owner": e.owner}
			if e.kind == K_BUILDING:
				if e.type == Lamplighters.LAMP:
					d["lit"] = e.lit
				d["kind"] = "building"
			if v2:
				if e.doctrine != "":
					d["doctrine"] = e.doctrine
				if e.jammed_until > tick:
					d["jammed"] = true
				if e.flying:
					d["flying"] = true
				if e.alight_at >= 0:
					d["burning"] = true
				if e.press > 0:
					d["pressure"] = _press_pct(e)
				if e.still_until > tick:
					d["burst"] = true
			if not e.parts.is_empty():
				d["loadout"] = e.parts.duplicate()   # a seen mech shows its loadout (docs/mechs.md)
			enemies.append(d)
			if hq_ent != null and e.kind == K_UNIT and e.dmg > 0 and _dist_to(e, hq_ent) <= 12 * MT:
				threats += 1
	if unit_ents.size() > obs_group_over:
		var groups := {}
		for e: Ent in unit_ents:
			if not groups.has(e.type):
				groups[e.type] = {"type": e.type, "count": 0, "ids": [], "sx": 0, "sy": 0, "hp": 0, "max_hp": 0, "states": {}}
			var g: Dictionary = groups[e.type]
			g["count"] += 1
			g["ids"].append(e.id)
			g["sx"] += e.x
			g["sy"] += e.y
			g["hp"] += e.hp
			g["max_hp"] += e.max_hp
			var sn: String = STATE_NAMES[e.state]
			g["states"][sn] = g["states"].get(sn, 0) + 1
			if e.valved and e.press >= Pressure.rule("red"):
				if not g.has("hot"):
					g["hot"] = []
				g["hot"].append(e.id)
			if not e.parts.is_empty():
				# docs/mechs.md: a grouped mech row tallies its loadouts ("lance+plating": 3)
				if not g.has("loadouts"):
					g["loadouts"] = {}
				var lb := Mechs.label(e.parts)
				g["loadouts"][lb] = g["loadouts"].get(lb, 0) + 1
		for k in groups:
			var g: Dictionary = groups[k]
			var row := {"type": g["type"], "count": g["count"], "ids": g["ids"],
				"center": [_f1(g["sx"] / g["count"]), _f1(g["sy"] / g["count"])],
				"hp_pct": g["hp"] * 100 / maxi(1, g["max_hp"]), "states": g["states"]}
			if g.has("loadouts"):
				row["loadouts"] = g["loadouts"]
			if g.has("hot"):
				row["hot"] = g["hot"]   # docs/pressure.md: those in the red
			units.append(row)
	else:
		for e: Ent in unit_ents:
			units.append(_unit_obs(e))
	var known: Array = []
	if omni:
		for e: Ent in _order:
			if e.alive and is_foe(p, e.owner) and e.kind == K_BUILDING:
				var kd := {"id": e.id, "type": e.type, "x": _f1(e.x), "y": _f1(e.y), "last_seen_tick": tick}
				if v2 and e.doctrine != "":
					kd["doctrine"] = e.doctrine
				if multi:
					kd["owner"] = e.owner
				known.append(kd)
	else:
		for id in pl.known:
			var kb: Array = pl.known[id]
			known.append({"id": id, "type": kb[0], "x": _f1(kb[6]), "y": _f1(kb[7]), "last_seen_tick": kb[5]})
			if kb.size() > 8 and String(kb[8]) != "":
				known[known.size() - 1]["doctrine"] = kb[8]
			if multi:
				known[known.size() - 1]["owner"] = kb[9]
	var can_build: Array = []
	if has_worker:
		if v2:
			can_build = _can_build_v2(p)
		else:
			for bt in BUILD_TYPES:
				var req := String(bdata[bt].get("requires", ""))
				if req == "" or _has_done(p, req):
					can_build.append(bt)
	var spots := {}
	if hq_ent != null and not can_build.is_empty():
		if v2:
			spots = _build_spots_v2(p, hq_ent, can_build)
		else:
			spots = {"3x3": _build_spots(p, hq_ent, 3, 3, 3)}
	var evs: Array = []
	var since := tick - 200
	for nt in pl.notes:
		if int(nt[0]) >= since:
			evs.append(nt[1])
	if evs.size() > 12:
		evs = evs.slice(evs.size() - 12)
	var o := {
		"tick": tick, "clock": _clock(tick), "you": p, "faction": pl.faction,
		"map": {"name": map_name, "w": W, "h": H, "your_start": [pl.start_x, pl.start_y],
			"enemy_start": [players[en].start_x, players[en].start_y]},
		"resources": {"brass": pl.brass, "pop": _pop_used(p), "pop_cap": pop_cap(p)},
		"last_decision": pl.last_decision,
		"own": {"hq": hq, "buildings": blds, "units": units},
		"visible_enemies": enemies,
		"visible_resources": resources,
		"known_enemy_buildings": known,
		"summary": {"own_army_supply": army, "idle_workers": idle_workers, "idle_buildings": idle_blds, "threats_near_hq": threats},
		"available": {"train": train, "build": can_build, "build_spots": spots},
		"events": evs,
	}
	if v2:
		o = _observe_v2(p, o, waiting_ws, omni)
	if _scn != null:
		o["scenario"] = _scn.obs_block(self, p)
	return o


## v2 observation (spec-v2 §7): the v1 shape plus ruleset, pop_max, bases, tech, masts,
## mast_hold, summary.waiting_workers, available.research and available.expansions. With more than two seats or
## allies it also has `seats` and, for a seat with allies, `allies` (docs/seats.md).
func _observe_v2(p: int, o: Dictionary, waiting_ws: Array, omni: bool) -> Dictionary:
	var pl: Player = players[p]
	var foe_hold := 0
	for q: Player in players:
		if is_foe(p, q.idx):
			foe_hold = maxi(foe_hold, q.mast_hold)
	o["resources"]["pop_max"] = int(rules.get("pop_max", 60))
	o["summary"]["waiting_workers"] = waiting_ws
	o["available"]["research"] = _available_research(p)
	o["available"]["expansions"] = _expansions(p, omni)
	var res: Array = []
	for e: Ent in _order:
		if e.alive and e.owner == p and e.kind == K_BUILDING and e.rtech != "":
			res.append({"tech": e.rtech, "building": e.id, "left_ticks": e.rtotal - e.rprog})
	var doc := _doctrine_of(p)
	var ms: Array = []
	var ct := maxi(1, _mast_rule("capture_ticks", 300))
	for m: Mast in masts:
		ms.append({"id": m.id, "x": _f1(m.x), "y": _f1(m.y), "owner": _rel(m.owner, p), "progress": m.progress * 100 / ct,
			"capturing": null if m.capturer < 0 else _rel(m.capturer, p), "contested": m.contested})
	var o2 := {
		"tick": o["tick"], "clock": o["clock"], "ruleset": "v2", "you": o["you"], "faction": o["faction"], "map": o["map"],
		"resources": o["resources"],
		"last_decision": o["last_decision"],
		"own": o["own"],
		"bases": _bases(p, omni),
		"tech": {"done": pl.tech_done.duplicate(), "researching": res, "doctrine": doc if doc != "" else null},
		"visible_enemies": o["visible_enemies"],
		"visible_resources": o["visible_resources"],
		"known_enemy_buildings": o["known_enemy_buildings"],
		"masts": ms,
		"mast_hold": {"you": pl.mast_hold, "enemy": foe_hold, "need": _mast_rule("victory_ticks", 0),
			"majority": masts.size() / 2 + 1 if not masts.is_empty() else 0},
		"summary": o["summary"],
		"available": o["available"],
		"events": o["events"],
	}
	if reports_on:
		o2["reports"] = [] if omni else _reports(pl)
	if _map_data.has("gen"):
		o2["map"]["new"] = _new_ground(p)
	if _fr_on:
		o2["friction"] = friction_info()
	if not own_rules.is_empty():
		o2["rules"] = own_rules.duplicate(true)
	if not mechs and not multi and not airships and not pressure:
		return o2
	# keys only some matches have, each behind the key it belongs to; plain two-seat v2 has none of them:
	# docs/mechs.md: "mechs" (the parts a loadout can use now); docs/seats.md: "seats" and "allies"; docs/airships.md: "airships";
	# docs/breakers.md: "wrecks"
	var om := {}
	for k in o2:
		om[k] = o2[k]
		if k == "ruleset" and mechs:
			om["mechs"] = {"parts": Mechs.part_ids()}
		if k == "ruleset" and airships:
			om["airships"] = true
		if k == "ruleset" and pressure:
			om["pressure"] = true
		if k == "map" and multi:
			om["seats"] = _seats_obs(p)
		if k == "visible_resources" and _is_wrecker(p):
			om["wrecks"] = _wrecks_obs(p)
		if k == "own" and _is_lamplighter(p):
			om["light"] = _light_obs(p)
		if k == "own" and _members(_team[p]).size() > 1:
			om["allies"] = _allies_obs(p)
	return om


## What everybody knows of a map made for this match (docs/generated-maps.md): its streets, as on a city plan. Brass is
## not on it: that has to be found. {cell, plan: rows of letters (sim/mapgen.gd plan), base: what stands round the homes ("walled", "court", "moat", "open"), gates: [[x, y, width, side]] of
## the seat's own base, ways: [{seat, tiles: the walk to that seat's hq, by: [[x, y], ..]}], unseen: [[x, y], ..] open
## ground near its base that nobody on its side has looked at, nearest first}
func _new_ground(p: int) -> Dictionary:
	if _ground.is_empty():
		_ground = MapGen.plan(_map_data)
		_ground["ways"] = {}
	if not _ground["ways"].has(p):
		_ground["ways"][p] = _ways_from(p)
	var pl: Player = players[p]
	var g: Array = _map_data.get("exits", [])
	var unseen: Array = []
	var best: Array = []
	for y in range(6, H - 6, 12):
		for x in range(6, W - 6, 12):
			if pl.explored[y * W + x] != 0 or block[y * W + x] != 0:
				continue
			var dx := x - pl.start_x
			var dy := y - pl.start_y
			best.append([dx * dx + dy * dy, y * W + x])
	best.sort()
	for b in best.slice(0, 6):
		unseen.append([b[1] % W, b[1] / W])
	return {"cell": _ground["cell"], "plan": _ground["rows"], "base": String(_map_data.get("base", "")), "gates": g[_where[p]] if _where[p] < g.size() else [], "ways": _ground["ways"][p], "unseen": unseen}


## The walk from seat p's hq to every other seat's at the start of the match: its length in tiles and points on the way.
func _ways_from(p: int) -> Array:
	var out: Array = []
	var a: Player = players[p]
	var from := _nearest_open(a.start_x + 2, a.start_y, -1, -1, p)
	for q: Player in players:
		if q.idx == p:
			continue
		var path := pf.find(block, from.x, from.y, q.start_x - 3, q.start_y - 3, q.start_x + 2, q.start_y + 2, W * H)
		var cost := 0
		var last := from
		var by: Array = []
		for i in path.size():
			var t := Vector2i(path[i] % W, path[i] / W)
			cost += 14 if t.x != last.x and t.y != last.y else 10
			last = t
			if i % maxi(8, path.size() / 6) == maxi(8, path.size() / 6) - 1 and by.size() < 5:
				by.append([t.x, t.y])
		out.append({"seat": q.idx, "tiles": cost / 10, "by": by})
	return out


## The enemy still in the match whose start is nearest to seat p's (ties: lower seat). In a match of two: the other one.
func _nearest_foe(p: int) -> int:
	var best := -1
	var bd := 1 << 62
	for q: Player in players:
		if not is_foe(p, q.idx) or (q.out_tick >= 0 and players.size() > 2):
			continue
		var dx: int = q.start_x - players[p].start_x
		var dy: int = q.start_y - players[p].start_y
		if dx * dx + dy * dy < bd:
			bd = dx * dx + dy * dy
			best = q.idx
	return best if best >= 0 else (1 if p == 0 else 0)


## Who sits where, public: [{seat, faction, side: "you"|"ally"|"enemy", team, in: bool, start: [x, y], masts, mast_hold}].
func _seats_obs(p: int) -> Array:
	var out := []
	for q: Player in players:
		var held := 0
		for m: Mast in masts:
			if m.owner == q.idx:
				held += 1
		out.append({"seat": q.idx, "faction": q.faction, "side": _rel(q.idx, p), "team": _team[q.idx], "in": q.out_tick < 0,
			"start": [q.start_x, q.start_y], "masts": held, "mast_hold": q.mast_hold})
	return out


## Seat p's allies in short: {seat, faction, brass, pop, hq, army: {type: count}, army_at, attacking, under_attack,
## bases: [[x, y]]}. attacking: where most of its army is ordered to fight, or null. under_attack: the last alarm at
## one of its things in the past 10 seconds, as [x, y], or null.
func _allies_obs(p: int) -> Array:
	var out := []
	for q in _members(_team[p]):
		var pl: Player = players[q]
		if q == p or pl.out_tick >= 0:
			continue
		var hq = null
		var army := {}
		var n := 0
		var sx := 0
		var sy := 0
		var goals := {}
		var bases := []
		for e: Ent in _order:
			if not e.alive or e.owner != q:
				continue
			if e.kind == K_BUILDING:
				if e.type == "hq" and hq == null:
					hq = {"id": e.id, "x": _f1(e.x), "y": _f1(e.y), "hp": e.hp, "max_hp": e.max_hp}
				elif e.dropoff and e.done:
					bases.append([_f1(e.x), _f1(e.y)])
			elif e.dropoff:
				bases.append([_f1(e.x), _f1(e.y)])
			elif e.type != "worker":
				army[e.type] = int(army.get(e.type, 0)) + 1
				n += 1
				sx += e.x
				sy += e.y
				if e.order == O_AMOVE or e.order == O_ATTACK:
					var gx := e.ogx
					var gy := e.ogy
					if e.order == O_ATTACK and ents.has(e.target):
						gx = ents[e.target].x
						gy = ents[e.target].y
					var gk := (gy / 8000) * 1024 + gx / 8000     # goals within the same 8 x 8 tiles count as one
					var g: Array = goals.get(gk, [0, gx, gy])
					g[0] += 1
					goals[gk] = g
		var most = null
		for gk in goals:
			if most == null or goals[gk][0] > most[0]:
				most = goals[gk]
		out.append({"seat": q, "faction": pl.faction, "brass": pl.brass, "pop": _pop_used(q), "hq": hq, "army": army,
			"army_at": [_f1(sx / n), _f1(sy / n)] if n > 0 else null,
			"attacking": [_f1(most[1]), _f1(most[2])] if most != null and most[0] * 2 >= n else null,
			"under_attack": [_f1(pl.alert_x), _f1(pl.alert_y)] if tick - pl.last_alert <= 200 else null, "bases": bases})
	return out


func _rel(owner: int, p: int) -> String:
	if owner < 0:
		return "none"
	return "you" if owner == p else ("enemy" if is_foe(p, owner) else "ally")


## v2: unit types building b can train now (tech-gated units only once their tech is done).
func _trainable(p: int, b: Ent) -> Array:
	var out: Array = []
	for ut in b.trains:
		if _tech_ok(p, String(udata[ut][b.faction].get("requires_tech", ""))) and _building_ok(p, udata[ut][b.faction]):
			out.append(ut)
	return out


## v2: building types this player can place now (faction has the type, requirement finished,
## below max_count).
func _can_build_v2(p: int) -> Array:
	var out: Array = []
	var f: String = players[p].faction
	for bt in build_types:
		var bd: Dictionary = bdata[bt]
		if not bd.has(f):
			continue
		var req := String(bd.get("requires", ""))
		if req != "" and not _has_done(p, req):
			continue
		var mc := int(bd.get("max_count", 0))
		if bt in Decoys.TYPES and _decoy_count(p, {}) >= Decoys.LIMIT:
			continue
		if mc > 0 and _count_own(p, bt) >= mc:
			continue
		out.append(bt)
	return out


## v2: {"<building id>": [techs startable now]} (all rules except brass).
func _available_research(p: int) -> Dictionary:
	var out := {}
	for e: Ent in _order:
		if e.alive and e.owner == p and e.kind == K_BUILDING and e.done and e.rtech == "" and not e.researches.is_empty():
			var lst: Array = []
			for t in e.researches:
				if _research_error(p, e, String(t), {}, false).is_empty():
					lst.append(t)
			if not lst.is_empty():
				out[str(e.id)] = lst
	return out


## v2: own finished drop-offs with the nodes within rules.base_radius_tiles of their centre.
## miners = own workers gathering from those nodes; waiting = the ones queued for a slot.
func _bases(p: int, omni: bool) -> Array:
	var br := int(rules.get("base_radius_tiles", 10)) * MT
	var ex: PackedByteArray = players[p].explored
	var per_node := {}
	for e: Ent in _order:
		if e.alive and e.owner == p and e.kind == K_UNIT and e.order == O_GATHER:
			var a: Array = per_node.get(e.gnode, [0, 0])
			a[0] += 1
			if e.waiting:
				a[1] += 1
			per_node[e.gnode] = a
	var out: Array = []
	for b: Ent in _order:
		if not (b.alive and b.owner == p and b.dropoff and b.done and not b.walking):
			continue
		var nodes := 0
		var left := 0
		var miners := 0
		var waiting := 0
		for n: Ent in _order:
			if n.alive and n.kind == K_RESOURCE and n.amount > 0 and (omni or ex[n.ty * W + n.tx] != 0):
				var dx := n.x - b.x
				var dy := n.y - b.y
				if dx * dx + dy * dy <= br * br:
					nodes += 1
					left += n.amount
					var a: Array = per_node.get(n.id, [0, 0])
					miners += a[0]
					waiting += a[1]
		out.append({"id": b.id, "type": b.type, "x": _f1(b.x), "y": _f1(b.y), "nodes": nodes, "brass_left": left, "miners": miners, "waiting": waiting})
	return out


## v2: explored map sites: {x, y (depot top-left), kind, nodes, brass_left, taken: "you"|"ally"|"enemy"|null}.
## taken = a drop-off of that side within 6 tiles (own and allied: any, incl. under construction; enemy:
## remembered in known_enemy_buildings).
func _expansions(p: int, omni: bool) -> Array:
	var out: Array = []
	if sites.is_empty():
		return out
	var br := int(rules.get("base_radius_tiles", 10)) * MT
	var dw := int(bdata.get("depot", {}).get("w", 3))
	var dh := int(bdata.get("depot", {}).get("h", 3))
	var pl: Player = players[p]
	var ex: PackedByteArray = pl.explored
	var tk := EXPANSION_TAKEN_MT * EXPANSION_TAKEN_MT
	for s in sites:
		var sx: int = s["x"] * MT + dw * MT / 2
		var sy: int = s["y"] * MT + dh * MT / 2
		var ct := clampi(int(s["y"]) + dh / 2, 0, H - 1) * W + clampi(int(s["x"]) + dw / 2, 0, W - 1)
		if not omni and ex[ct] == 0:
			continue
		# nodes are counted around the depot centre; a home site counts its side's whole home
		# mineral line, i.e. around the nearer start's HQ centre (docs/maps.md)
		var nx := sx
		var ny := sy
		if String(s["kind"]) == "home":
			var bd := 1 << 62
			for st in _map_data.get("starts", []):
				var ax := int(st["x"]) * MT - sx
				var ay := int(st["y"]) * MT - sy
				if ax * ax + ay * ay < bd:
					bd = ax * ax + ay * ay
					nx = int(st["x"]) * MT
					ny = int(st["y"]) * MT
		var nodes := 0
		var left := 0
		for n: Ent in _order:
			if n.alive and n.kind == K_RESOURCE and n.amount > 0 and (omni or ex[n.ty * W + n.tx] != 0):
				var dx := n.x - nx
				var dy := n.y - ny
				if dx * dx + dy * dy <= br * br:
					nodes += 1
					left += n.amount
		var taken = null
		for e: Ent in _order:
			if e.alive and e.dropoff and (e.owner == p or omni or not is_foe(p, e.owner)):
				var dx := e.x - sx
				var dy := e.y - sy
				if dx * dx + dy * dy <= tk:
					taken = _rel(e.owner, p)
					if e.owner == p:
						break
		if taken == null and not omni:
			for id in pl.known:
				var kb: Array = pl.known[id]
				if bool(bdata.get(kb[0], {}).get("dropoff", false)):
					var dx: int = kb[6] - sx
					var dy: int = kb[7] - sy
					if dx * dx + dy * dy <= tk:
						taken = "enemy"
						break
		out.append({"x": s["x"], "y": s["y"], "kind": s["kind"], "nodes": nodes, "brass_left": left, "taken": taken})
	return out


## v2 build spots: "3x3" near the HQ as in v1, and "2x2" valid turret spots near your anchors.
## Tiles under enemy sensors you have not detected count as open, so the list never reveals them.
func _build_spots_v2(p: int, hq_ent: Ent, can_build: Array) -> Dictionary:
	var hidden := {}
	for e: Ent in _order:
		if e.alive and e.stealth > 0 and e.owner != p and not _vis(p, e):
			for yy in range(e.ty, e.ty + e.h):
				for xx in range(e.tx, e.tx + e.w):
					hidden[yy * W + xx] = true
	var out := {"3x3": _spots_near(p, hq_ent, 3, 3, 3, 4, 12, hidden, "", [])}
	if can_build.has("turret"):
		var at := _anchors(p, "turret")
		var lst: Array = []
		for e: Ent in _order:
			if lst.size() >= 3:
				break
			if e.alive and e.owner == p and e.done and at.has(e.type):
				_spots_near(p, e, 2, 2, 3, 3, 8, hidden, "turret", lst)
		out["2x2"] = lst
	if can_build.has(Lamplighters.LAMP):   # from the newest link that burns, further out
		var links: Array = _order.filter(func(e): return e.alive and e.owner == p and e.done and (e.lit or e.type == "hq" or e.type == "depot"))
		links.reverse()
		var at1: Array = []
		for e: Ent in links:
			_spots_near(p, e, 1, 1, 6, 4, 5, hidden, Lamplighters.LAMP, at1)
		out["1x1"] = at1
	return out


## v1 _build_spots generalised, mirror-fair: rings r0..r1 around anchor b, biased toward the map
## centre, with a 1-tile walkway; `hidden` tiles count as open; anchor_type != "" also applies its
## anchor rule. Every player searches in its own frame of the map, so on a symmetric state its
## spots are exactly the image of player 0's (the v1 _build_spots, kept unchanged for v1, puts
## player 1's spots one tile further out). Appends to `out` (dedup) until it holds n spots.
func _spots_near(p: int, b: Ent, bw: int, bh: int, n: int, r0: int, r1: int, hidden: Dictionary, anchor_type: String, out: Array) -> Array:
	if out.size() >= n:
		return out
	var f := _frame[p]
	var rel := _rel_corner(f, b.tx, b.ty, b.w, b.h)     # buildings are square, so a turned one keeps its size
	var cx := rel.x + b.w / 2
	var cy := rel.y + b.h / 2
	var ex: PackedByteArray = players[p].explored
	var dirx := 1 if cx < (H if (f & 1) == 1 else W) / 2 else -1
	var diry := 1 if cy < (W if (f & 1) == 1 else H) / 2 else -1
	for r in range(r0, r1 + 1):
		for k in range(-r, r + 1):
			for side in 2:
				var tx: int
				var ty: int
				if side == 0:
					tx = cx + dirx * r - (bw / 2)
					ty = cy + k * diry - (bh / 2)
				else:
					tx = cx + k * dirx - (bw / 2)
					ty = cy + diry * r - (bh / 2)
				if f != FRAME_SAME:
					var at := _abs_corner(f, tx, ty, bw, bh)
					tx = at.x
					ty = at.y
				if tx < 1 or ty < 1 or tx + bw + 1 > W or ty + bh + 1 > H:
					continue
				var ok := true
				for yy in range(ty - 1, ty + bh + 1):
					for xx in range(tx - 1, tx + bw + 1):
						var kk := yy * W + xx
						if (block[kk] != 0 and not hidden.has(kk)) or ex[kk] == 0:
							ok = false
							break
					if not ok:
						break
				if ok and anchor_type != "" and not _anchored(p, anchor_type, tx, ty):
					ok = false
				if ok:
					var dup := false
					for sp in out:
						if absi(sp[0] - tx) < bw + 1 and absi(sp[1] - ty) < bh + 1:
							dup = true
					if not dup:
						out.append([tx, ty])
						if out.size() >= n:
							return out
	return out


## Suggest up to n valid top-left placements for a bw x bh building near the HQ (keeps a 1-tile
## walkway around the footprint and avoids hugging brass nodes).
func _build_spots(p: int, hq: Ent, bw: int, bh: int, n: int) -> Array:
	var out: Array = []
	var cx := hq.tx + hq.w / 2
	var cy := hq.ty + hq.h / 2
	var ex: PackedByteArray = players[p].explored
	# bias toward the map centre (away from the corner the HQ sits in)
	var dirx := 1 if cx < W / 2 else -1
	var diry := 1 if cy < H / 2 else -1
	for r in range(4, 13):
		for k in range(-r, r + 1):
			for side in 2:
				var tx: int
				var ty: int
				if side == 0:
					tx = cx + dirx * r - (bw / 2)
					ty = cy + k * diry - (bh / 2)
				else:
					tx = cx + k * dirx - (bw / 2)
					ty = cy + diry * r - (bh / 2)
				if tx < 1 or ty < 1 or tx + bw + 1 > W or ty + bh + 1 > H:
					continue
				var ok := true
				for yy in range(ty - 1, ty + bh + 1):
					for xx in range(tx - 1, tx + bw + 1):
						var kk := yy * W + xx
						if block[kk] != 0 or ex[kk] == 0:
							ok = false
							break
					if not ok:
						break
				if ok:
					var dup := false
					for s in out:
						if absi(s[0] - tx) < bw + 1 and absi(s[1] - ty) < bh + 1:
							dup = true
					if not dup:
						out.append([tx, ty])
						if out.size() >= n:
							return out
	return out


# ================================================================ overpressure (docs/pressure.md)
# Every workshop, tank and gun tower has a valve. Open, it works a third faster and its pressure climbs while it works.
# In the red it may burst, and a hit drives it further. All of it is integers, in id order, and the only draws are for
# machines whose valve is open in the red. Without config "pressure" no entity has a valve and nothing here runs.

func _check_valve(p: int, e: Ent, ab: String, c: Dictionary, ex: bool) -> Dictionary:
	if ab == Pressure.VENT:
		if e.type != "worker":
			return _err("no_ability", "only a worker can vent, %d is a %s" % [e.id, e.type])
		if not c.has("target"):
			return _err("bad_args", "vent needs target (the id of your hot machine)")
		var tid: int = c["target"]
		if _mast_ids.has(tid):
			return _err("bad_args", "mast %d has no valve" % tid)
		var te := _ent_err(tid)
		if te != "":
			return _err(te, "target %d" % tid)
		var m: Ent = ents[tid]
		if m.owner != p or not m.valved:
			return _err("bad_args", "%d is not one of your machines with a valve" % tid)
		if m.press <= 0:
			return _err("bad_args", "%s %d has no pressure to let off" % [m.type, tid])
		if ex:
			var back := e.gnode if e.order == O_GATHER else -1
			_clear_orders(e)
			e.gnode = back      # it goes back to its brass afterwards
			e.order = O_ABILITY
			e.target = tid
		return {"ok": true}
	if not e.valved:
		return _err("no_ability", "%s %d has no valve" % [e.type, e.id])
	if e.kind == K_BUILDING and not e.done:
		return _err("requires_building", "%s %d is still under construction" % [e.type, e.id])
	if ab == Pressure.OPEN and e.still_until > tick:
		return _err("on_cooldown", "%s %d burst: ready in %d ticks" % [e.type, e.id, e.still_until - tick])
	if ex and e.valve != (ab == Pressure.OPEN):
		e.valve = ab == Pressure.OPEN
		if e.valve:
			players[p].opened += 1
	return {"ok": true}


## One tick more of work in every few while the valve is open. seq, not id: mirror twins get it at the same moment.
func _boost(e: Ent) -> int:
	return 1 if e.valve and (tick + e.seq) % Pressure.rule("boost_every") == 0 else 0


## What makes pressure: a shop that trains or researches, a gun that has fired a moment ago.
func _at_work(e: Ent) -> bool:
	if e.kind == K_BUILDING:
		if not e.done or e.walking:
			return false
		if not e.queue.is_empty() or e.rtech != "":
			return true
	return e.hot_until > tick


func _pressure_tick(t: int) -> void:
	var red := Pressure.rule("red")
	var full := Pressure.rule("full")
	var due: Array = []
	for e: Ent in _order:
		if not e.valved or not e.alive or e.still_until > t:
			continue
		if e.press < full:   # one that a hit has driven over the top does not cool any more
			var was := e.press
			if e.valve and _at_work(e):
				e.press = mini(full, e.press + Pressure.rule("rise"))
			else:
				e.press = maxi(0, e.press - Pressure.rule("cool"))
			if was < red and e.press >= red:
				_event("red", e.x, e.y, {"to": e.id, "owner": e.owner, "unit_type": e.type})
				_note(e.owner, "%s %d is in the red: close its valve or it may burst" % [e.type, e.id])
			if e.press < full and e.valve and e.press > red and (t + e.seq) % Pressure.rule("red_every") == 0:
				if rng.randi_range(0, 99) < Pressure.rule("red_pct") * (e.press - red) / (full - red):
					e.press = full
		if e.press >= full:
			due.append(e)
	for e: Ent in due:       # all of a tick together: a burst may drive a hot neighbour over, and that one goes next tick
		if e.alive:
			_burst(e, t)


## A hit on a machine in the red: the pressure jumps by the share of its strength the hit took.
func _jolt(e: Ent, dmg: int, by_owner: int) -> void:
	var full := Pressure.rule("full")
	if e.press >= full:
		return
	e.press = mini(full, e.press + maxi(1, dmg * full / maxi(1, e.max_hp)))
	if e.press >= full and by_owner >= 0 and is_foe(by_owner, e.owner):
		e.burst_by = by_owner


func _burst(e: Ent, t: int) -> void:
	var by := e.burst_by
	var r := Pressure.rule("radius")
	var lost := mini(e.hp - 1, e.max_hp * Pressure.rule("own_pct") / 100)
	e.press = 0
	e.valve = false
	e.burst_by = -1
	e.still_until = t + Pressure.rule("still_ticks")
	e.hp -= lost
	players[e.owner].bursts += 1
	_event("burst", e.x, e.y, {"to": e.id, "owner": e.owner, "unit_type": e.type, "radius": float(r) / MT, "damage": lost})
	_note(e.owner, "%s %d burst: it lost %d hp and stands still for %d ticks" % [e.type, e.id, lost, Pressure.rule("still_ticks")])
	if by >= 0:
		_note(by, "your fire burst the enemy %s %d" % [e.type, e.id])
	var quiet: int = players[e.owner].last_alert
	if by < 0:
		players[e.owner].last_alert = t      # an accident at home is no attack
	for o: Ent in _order:
		if o == e or not o.alive or o.owner < 0 or o.flying or (o.kind != K_UNIT and o.kind != K_BUILDING):
			continue
		var dx := maxi(0, absi(o.x - e.x) - _half(o) - _half(e))
		var dy := maxi(0, absi(o.y - e.y) - _half_h(o) - _half_h(e))
		var d := isqrt(dx * dx + dy * dy)
		if d <= r:
			# to whom it counts: the enemy whose fire did it, else the owner where it hurts the owner's enemies
			var who := by if by >= 0 and is_foe(by, o.owner) else (e.owner if is_foe(e.owner, o.owner) else -1)
			_damage(o, Pressure.rule("blast") / (1 if d * 2 <= r else 2), who, e.id if is_foe(e.owner, o.owner) else -1)
	if by < 0:
		players[e.owner].last_alert = quiet


func _half(e: Ent) -> int:
	return e.w * MT / 2 if e.kind == K_BUILDING else e.radius


func _half_h(e: Ent) -> int:
	return e.h * MT / 2 if e.kind == K_BUILDING else e.radius


## A worker on its way to a hot machine, or beside it: it shuts the valve and lets the steam off, then goes back to work.
func _vent(u: Ent) -> void:
	var m: Ent = ents.get(u.target)
	if m == null or not m.alive or not m.valved or m.press <= 0 or m.owner != u.owner:
		var nid := u.gnode
		_clear_orders(u)
		if nid >= 0 and ents.has(nid) and ents[nid].alive:
			_start_gather(u, nid)
		else:
			u.gnode = -1
		return
	if _dist_to(u, m) <= int(rules.get("build_range", 900)):
		u.state = S_BUILDING
		u.path = PackedInt32Array()
		u.path_i = 0
		u.need_path = false
		u.fx = m.ox - u.x
		u.fy = m.oy - u.y
		m.valve = false
		if m.press < Pressure.rule("full"):
			m.press = maxi(0, m.press - Pressure.rule("vent"))
		return
	var tt := _tile_of_p(m.ox, m.oy, u.owner)
	if u.chase_tile != tt and tick >= u.repath_tick or (u.path_i >= u.path.size() and not u.need_path):
		u.chase_tile = tt
		u.repath_tick = tick + 20
		if m.kind == K_UNIT:
			_set_dest(u, m.ox, m.oy, tt % W, tt / W, tt % W, tt / W)
		else:
			_set_dest(u, m.x, m.y, m.tx - 1, m.ty - 1, m.tx + m.w, m.ty + m.h)
	_advance(u)


func _press_pct(e: Ent) -> int:
	return e.press * 100 / Pressure.rule("full")


## Of one's own machine: nothing while it is cold and shut.
func _valve_obs(e: Ent, d: Dictionary) -> void:
	if e.valve or e.press > 0:
		d["pressure"] = _press_pct(e)
		d["valve"] = e.valve
	if e.still_until > tick:
		d["burst"] = e.still_until - tick


# ================================================================ friction (issue #59, docs/friction.md)
# Seeded unreliability, ruleset v2 only: late orders, production time variance, production failures and building
# wear. Every draw uses `rng` inside step(), in a fixed order, so a friction match is deterministic and replays from
# its seed. With friction off (the default) nothing here runs and no draw is made.

const FR_COUNTERS := ["orders", "late_orders", "late_ticks", "late_rejected", "units_finished", "units_failed",
	"sites_finished", "buildings_failed", "refunded", "wear_checks", "wear_hits", "wear_damage"]


## Config "friction": a level name ("off" | "low" | "medium" | "high") or {"level": name, <effect>: {<knob>: value}},
## resolved against data/v2/friction.json (overrides go one level deep). Missing, "off", v1 or unknown = off.
func _init_friction(spec: Variant) -> void:
	if spec == null or (spec is String and (spec == "" or spec == "off")):
		return
	if not v2:
		push_warning("Sim: friction needs ruleset v2; ignored")
		return
	var ov: Dictionary = {}
	var lv := ""
	if spec is String:
		lv = spec
	elif spec is Dictionary:
		ov = spec
		lv = String(ov.get("level", "off"))
	else:
		push_warning("Sim: friction must be a level name or a dictionary; friction off")
		return
	var levels: Dictionary = _load_json(DATA_DIR + "v2/friction.json").get("levels", {})
	if not FRICTION_LEVELS.has(lv) or not levels.has(lv):
		push_warning("Sim: unknown friction level '%s' (%s); friction off" % [lv, ", ".join(FRICTION_LEVELS)])
		return
	var preset: Dictionary = levels[lv]
	var k := {}
	var custom := false
	for eff in preset:
		var sub := {}
		for kn in preset[eff]:
			sub[kn] = int(preset[eff][kn])
		if ov.get(eff) is Dictionary:
			for kn in ov[eff]:
				if not sub.has(kn):
					push_warning("Sim: unknown friction knob %s.%s ignored" % [eff, kn])
				elif int(ov[eff][kn]) != sub[kn]:
					sub[kn] = int(ov[eff][kn])
					custom = true
		k[eff] = sub
	for eff in ov:
		if eff != "level" and not preset.has(eff):
			push_warning("Sim: unknown friction effect '%s' ignored" % eff)
	var la: Dictionary = k["order_latency"]
	var pv: Dictionary = k["production_variance"]
	var pf: Dictionary = k["production_failure"]
	var bw: Dictionary = k["building_wear"]
	la["chance_pct"] = clampi(la["chance_pct"], 0, 100)
	la["min_ticks"] = clampi(la["min_ticks"], 0, 1200)
	la["max_ticks"] = clampi(la["max_ticks"], la["min_ticks"], 1200)
	pv["pct"] = clampi(pv["pct"], 0, 90)
	for kn in ["unit_pct", "building_pct", "refund_pct"]:
		pf[kn] = clampi(pf[kn], 0, 100)
	bw["interval_ticks"] = maxi(1, bw["interval_ticks"])
	for kn in ["chance_pct", "damage_pct", "floor_pct"]:
		bw[kn] = clampi(bw[kn], 0, 100)
	_fr_lat = la["chance_pct"] if la["max_ticks"] > 0 else 0
	_fr_lat_min = la["min_ticks"]
	_fr_lat_max = la["max_ticks"]
	_fr_var = pv["pct"]
	_fr_fail_u = pf["unit_pct"]
	_fr_fail_b = pf["building_pct"]
	_fr_refund = pf["refund_pct"]
	_fr_wear_every = bw["interval_ticks"]
	_fr_wear = bw["chance_pct"] if bw["damage_pct"] > 0 and bw["floor_pct"] < 100 else 0
	_fr_wear_dmg = bw["damage_pct"]
	_fr_wear_floor = bw["floor_pct"]
	if _fr_lat == 0 and _fr_var == 0 and _fr_fail_u == 0 and _fr_fail_b == 0 and _fr_wear == 0:
		return   # every effect is zero: the same as off
	_fr_on = true
	friction = {"level": "custom" if custom else lv}
	friction.merge(k)


## "off" | "low" | "medium" | "high", or "custom" when per-effect knobs were overridden.
func friction_level() -> String:
	return String(friction.get("level", "off"))


## The resolved friction knobs ({level, order_latency, production_variance, production_failure, building_wear}),
## {} when off. Match records and observe().friction carry this.
func friction_info() -> Dictionary:
	return friction.duplicate(true)


func _fr_count(p: int, key: String, n: int = 1) -> void:
	var c: Dictionary = players[p].fr
	c[key] = int(c.get(key, 0)) + n


func _fr_stats(pl: Player) -> Dictionary:
	var out := {}
	for k in FR_COUNTERS:
		out[k] = int(pl.fr.get(k, 0))
	return out


func _hq_of(p: int) -> Ent:
	for e: Ent in _order:
		if e.alive and e.owner == p and e.kind == K_BUILDING and e.type == "hq":
			return e
	return null


## Order latency for a command that came due: -1 = rejected now (noted, no draw), 0 = applies now, else the delay in
## ticks. The command is checked first exactly as it would be applied (no reservations, nothing executed), so only a
## command that would apply draws, the same in a replay of the action log.
func _fr_delay(p: int, c: Dictionary) -> int:
	_no_pend = true
	var r := _check(p, c, false)
	_no_pend = false
	if not r["ok"]:
		_note(p, "%s rejected at apply: %s" % [c["tool"], r["error"]])
		return -1
	_fr_count(p, "orders")
	if rng.randi_range(0, 99) >= _fr_lat:
		return 0
	var d := rng.randi_range(_fr_lat_min, _fr_lat_max)
	if d > 0:
		_fr_count(p, "late_orders")
		_fr_count(p, "late_ticks", d)
	return d


## Late orders whose arrival tick has come apply first in a step, in arrival order, and are checked again then.
func _land_late(t: int) -> void:
	var due: Array = []
	var rest: Array = []
	for q in _late:
		if q[0] <= t:
			due.append(q)
		else:
			rest.append(q)
	if due.is_empty():
		return
	_late = rest
	due.sort_custom(func(a, b): return a[0] < b[0] or (a[0] == b[0] and a[1] < b[1]))
	for q in due:
		var p: int = q[2]
		var c: Dictionary = q[3]
		var r := _check(p, c, true)
		if r["ok"]:
			if r.has("skipped"):
				_note(p, "late %s applied without %d dead/unknown unit id(s) %s" % [c["tool"], r["skipped"].size(), r["skipped"]])
		else:
			_fr_count(p, "late_rejected")
			_note(p, "late %s rejected at apply: %s" % [c["tool"], r["error"]])


## One note per player for the orders delayed this tick, and an order_late event per order (at the player's hq).
func _fr_note_late(late: Array, t: int) -> void:
	for p in players.size():
		var parts := PackedStringArray()
		for it in late:
			if it[0] == p:
				parts.append("%s +%.1f s" % [it[1]["tool"], float(it[2]) / TICKS_PER_SEC])
				var hq := _hq_of(p)
				var x := hq.x if hq != null else W * MT / 2
				var y := hq.y if hq != null else H * MT / 2
				_event("order_late", x, y, {"owner": p, "tool": String(it[1]["tool"]), "delay": it[2], "arrive": t + it[2]})
		if not parts.is_empty():
			_note(p, "friction: %d order%s delayed: %s" % [parts.size(), "" if parts.size() == 1 else "s", ", ".join(parts)])


## Train ticks of building b's queue head, with its production variance.
func _head_ticks(b: Ent) -> int:
	var tt := _train_ticks(b.owner, b.faction, b.queue[0], b.qparts[0] if mechs else [])
	if b.qvar != 0:
		tt = maxi(1, _pct_of(tt, 100 + b.qvar))
	return tt


## Production failure of a unit that just finished training (already off the queue): no unit, refund_pct back.
func _fr_train_failed(b: Ent, ut: String, lo: Array = []) -> bool:
	_fr_count(b.owner, "units_finished")
	if _fr_fail_u <= 0 or rng.randi_range(0, 99) >= _fr_fail_u:
		return false
	var cost := int(udata[ut][b.faction]["cost"]) if lo.is_empty() else Mechs.cost(ut, b.faction, lo)   # a mech: frame + parts
	var refund := cost * _fr_refund / 100
	var pl: Player = players[b.owner]
	pl.brass += refund
	pl.brass_spent -= refund
	_fr_count(b.owner, "units_failed")
	_fr_count(b.owner, "refunded", refund)
	_event("train_failed", b.x, b.y, {"from": b.id, "unit_type": ut, "owner": b.owner, "refund": refund})
	_note(b.owner, "friction: %s failed in production at %s %d and is lost (%d brass refunded)" % [ut, b.type, b.id, refund])
	return true


## Production failure of a construction site at completion: the site is lost (no death event, not a building loss in
## stats; _cleanup frees its tiles), refund_pct of its cost back, the builder goes idle.
func _fr_site_failed(b: Ent, u: Ent) -> bool:
	_fr_count(b.owner, "sites_finished")
	if _fr_fail_b <= 0 or rng.randi_range(0, 99) >= _fr_fail_b:
		return false
	var refund := b.cost * _fr_refund / 100
	var pl: Player = players[b.owner]
	pl.brass += refund
	pl.brass_spent -= refund
	_fr_count(b.owner, "buildings_failed")
	_fr_count(b.owner, "refunded", refund)
	b.alive = false
	b.killer = KILLED_BY_FRICTION
	_dead.append(b)
	_event("build_failed", b.x, b.y, {"to": b.id, "from": u.id, "unit_type": b.type, "owner": b.owner, "refund": refund})
	_note(b.owner, "friction: %s %d failed to complete and the site is lost (%d brass refunded)" % [b.type, b.id, refund])
	return true


## Building wear, every interval_ticks: each finished building (id order) rolls chance_pct; a hit takes damage_pct of
## max hp, never below floor_pct. Armour does not apply and no attack alert is raised.
func _fr_wear_tick() -> void:
	var hits := []
	for p in players.size():
		hits.append(PackedStringArray())
	for e: Ent in _order:
		if not e.alive or e.kind != K_BUILDING or not e.done or e.owner < 0 or e.guise != "":
			continue
		_fr_count(e.owner, "wear_checks")
		if rng.randi_range(0, 99) >= _fr_wear:
			continue
		_fr_count(e.owner, "wear_hits")
		var d := mini(maxi(1, e.max_hp * _fr_wear_dmg / 100), e.hp - e.max_hp * _fr_wear_floor / 100)
		if d <= 0:
			continue
		e.hp -= d
		_fr_count(e.owner, "wear_damage", d)
		_event("wear", e.x, e.y, {"to": e.id, "owner": e.owner, "unit_type": e.type, "damage": d})
		hits[e.owner].append("%s %d -%d hp" % [e.type, e.id, d])
	for p in players.size():
		if not hits[p].is_empty():
			_note(p, "friction: wear on %s" % ", ".join(hits[p]))


## Friction state in state_hash (only when friction is on, so other hashes are unchanged).
func _hash_friction(hsh: int) -> int:
	hsh = _mix(hsh, _late.size())
	for q in _late:
		hsh = _mix(hsh, int(q[0]))
		hsh = _mix(hsh, int(q[1]))
		hsh = _mix(hsh, int(q[2]))
	hsh = _mix(hsh, _lseq)
	for e: Ent in _order:
		if e.alive and e.kind == K_BUILDING:
			hsh = _mix(hsh, e.qvar)
			hsh = _mix(hsh, e.btotal)
	return hsh


## run_actions with order latency: a logged command goes straight into the queue at its logged tick, so it is checked
## and draws exactly as in the original step (submit-time reservations would count orders still in transit there).
func _replay_enqueue(p: int, cmd: Dictionary) -> void:
	var tool = cmd.get("tool", cmd.get("name", ""))
	if not (tool is String) or not tools.has(tool) or tool == "group" or tool == "wait" or tool == "note":
		submit(p, cmd, tick)
		return
	var norm = _normalize(String(tool), cmd)
	if norm is String:
		return
	_seq += 1
	_queue.append([tick, _seq, p, norm])
