extends SceneTree
## A watcher must have identical inputs with a real thing or its imitation. Exercise
## both entire seat views, including the exact order and contents of the model text.
const S = preload("res://sim/sim.gd")
const D = preload("res://sim/decoys.gd")
const Prompt = preload("res://ai/prompt.gd")
const Clone = preload("res://runner/state_clone.gd")
const Circuit = preload("res://runner/circuit_events.gd")
var checks := 0
var failed := 0


func check(ok: bool, why: String) -> void:
	checks += 1
	if not ok:
		failed += 1
		print("FAIL ", why)


func fixture(faction := "suits", teams := false, enabled := true, airships := false) -> S:
	var rows := []
	rows.resize(64)
	rows.fill(".".repeat(64))
	var map := {"name": "ruse", "width":64, "height":64, "tiles":rows, "resources":[],
		"sites":[{"kind":"third","x":30,"y":30}], "masts":[{"x":32,"y":32}],
		"starts":[{"x":7,"y":7},{"x":57,"y":57},{"x":57,"y":7},{"x":7,"y":57}]}
	var players := [{"faction":"hackers"}, {"faction":faction}]
	if teams:
		players = [{"team":"a"},{"team":"b","faction":faction},{"team":"a"},{"team":"b"}]
	return S.new({"ruleset":"v2","map":map,"seed":42,"players":players,"false_reports":enabled,
		"pressure":true,"airships":airships,"rules":{"fog_interval":1,"start_brass":4000}})


func _init() -> void:
	_idle_tanks()
	_recorded_traffic()
	if OS.get_cmdline_user_args().has("--idle"):
		print("DECOY CHECKS ", checks, " failed ", failed)
		quit(int(failed > 0))
		return
	for kind in [D.TANK, D.FACTORY]:
		for faction in ["suits", "hackers", "lamplighters", "breakers", "caravan"]:
			_twins(kind, faction)
		_discovery(kind)
		_build(kind)
	_cap()
	_inert()
	_near_home()
	_sites()
	_factory_clock()
	_attack_routes()
	print("DECOY CHECKS ", checks, " failed ", failed)
	quit(int(failed > 0))


func _same(a: S, b: S, label: String) -> void:
	var obs := a.observe(0)
	var other := b.observe(0)
	check(JSON.stringify(obs, "", false) == JSON.stringify(other, "", false), label + " observation")
	check(Prompt.state_text_v2(obs) == Prompt.state_text_v2(other), label + " model text")
	check(JSON.stringify(a.view(0), "", false) == JSON.stringify(b.view(0), "", false), label + " human view")
	if obs != other:
		for key in obs:
			if obs[key] != other[key]:
				print("  ", key, " ", str(obs[key]).left(300), " vs ", str(other[key]).left(300))


func _twins(kind: String, faction: String) -> void:
	var a := fixture(faction)
	var b := fixture(faction)
	var gun := a.debug_spawn(0,"infantry",9,11)
	b.debug_spawn(0,"infantry",9,11)
	var id := a.debug_spawn(1,D.COVER[kind],30.5,30.5)
	var fake := b.debug_spawn(1,kind,30,30)
	check(id == fake, "same stable id")
	for s: S in [a,b]:
		# A guarded mast does not change hands. A neutral one's actual progress is tested separately.
		s.masts[0].owner = 1
		s.players[0].reveals.append([30500,30500,9000,5])
		s.step()
	var title := faction + " " + kind
	_same(a,b,title)
	check(b.observe(0).visible_enemies.any(func(e): return e.id == id and e.type == D.COVER[kind]), title + " sweep sees the disguise")
	check(b.observe_full(0).visible_enemies.any(func(e): return e.id == id and e.type == kind), title + " full observation knows")
	check(b.view(1).entities.any(func(e): return e.id == id and e.type == kind), title + " owner knows")
	check(b.ents[id].found_by == 0 and b._pop_used(1) == 4, title + " no inspection or population")
	if "pressure" in b:
		var shown: Dictionary = b.view(0).entities.filter(func(e): return e.id == id)[0]
		check(shown.has("pressure") and shown.pressure == 0 and not shown.valve, "cold public gauge")
	var worker: int = a.observe(0).own.units[0].id
	for cmd in [{"tool":"stop","units":[id]}, {"tool":"move","units":[gun,id],"x":28,"y":28},
			{"tool":"train","building":id,"unit":"tank","count":1}, {"tool":"cancel","building":id},
			{"tool":"use_ability","unit":id,"ability":"jam","target":gun},
			{"tool":"build","unit":worker,"building":"barracks","x":30,"y":30}]:
		check(Clone.copy(a,{}).submit(0,cmd) == Clone.copy(b,{}).submit(0,cmd), title + " answer to " + str(cmd.tool))
	var attack := {"tool":"attack","units":[gun],"target":id}
	var result := a.submit(0,attack)
	check(result.ok and b.submit(0,attack) == result, title + " attack accepted")
	for i in 7:
		a.step()
		b.step()
		_same(a,b,title + " at tick %d" % a.tick)
	var reports: Array = b.observe(0).reports if kind == D.TANK else b.observe(0).known_enemy_buildings
	check(reports.any(func(r): return r.id == id and r.type == D.COVER[kind]), title + " remembered without a tell")
	check(b.masts[0].progress == 0 and b.masts[0].owner == 1, title + " guarded mast")


func _discovery(kind: String) -> void:
	var s := fixture("suits",true)
	var id := s.debug_spawn(1,kind,30,30)
	var x := 30.5 if kind == D.TANK else 31.5
	var scout := s.debug_spawn(2,"worker",x-3.0,x)
	var before := s.state_hash()
	s._inspect_decoys()
	check(s.state_hash() != before, "finding one changes the hash")
	check(s.ents[id].found_by == 1, "only the inspecting team")
	s.step()
	for p in [0,2]:
		check(s.observe(p).visible_enemies.any(func(e): return e.id == id and e.type == kind), "ally knows the truth")
	check(s.events_since(0).filter(func(e): return e.type == "found_out").size() == 1, "one discovery per team")
	var fresh := fixture()
	fresh.debug_spawn(1,kind,30,30)
	fresh.debug_spawn(0,"worker",x-3.0,x)
	fresh.step()
	var first := fresh.events_since(0).filter(func(e): return e.type == "found_out")
	check(first.size() == 1 and first[0].tick == 0, "discovery belongs to the step it occurred in")
	fresh.step()
	check(fresh.events_since(1).all(func(e): return e.type != "found_out"), "no repeat in a frame-by-frame record")
	s.ents[scout].x = 50000
	s.step()
	check(s.observe(0).known_enemy_buildings.any(func(e): return e.id == id and e.type == kind), "still known in fog")
	var hit := fixture("breakers")
	var target := hit.debug_spawn(1,kind,30,30)
	hit._damage(hit.ents[target],1,0,1)
	hit._cleanup()
	check(not hit.ents.has(target) and hit.events_since(0).any(func(e): return e.type == "found_out" and e.to == target), "first hit discovers and breaks it")
	check(hit.players[0].kills == 0 and hit.players[0].value_destroyed == 0 and hit.players[1].value_lost == 0, "no credit or value")
	check(not hit._order.any(func(e): return e.kind == S.K_WRECK), "no wreck")
	var lamp := fixture()
	var lit := lamp.debug_spawn(1,kind,30,30)
	lamp._lights = [[30500,30500,9000000,0]]
	lamp._inspect_decoys()
	check(lamp.ents[lit].found_by == 1, "light reveals without a nearby scout")


func _build(kind: String) -> void:
	var s := fixture()
	var worker := s.debug_spawn(0,"worker",11.5,11.5)   # a diagonal approach to the corner of a 1x1 site
	s.players[1].reveals.append([12500,12500,9000,300])
	var cmd := {"tool":"build","unit":worker,"building":kind,"x":12,"y":12}
	check(not fixture("suits",false,false).submit(0,cmd).ok, "disabled build rejected")
	var brass: int = s.players[0].brass
	check(s.submit(0,cmd).ok, "worker can build " + kind)
	s.step()
	var b := s._building_at(12,12)
	check(b != null and b.btotal == D.TICKS[kind] and brass - s.players[0].brass == D.COST[kind], "cost and build time")
	if b == null:
		return
	for i in 250:
		s.step()
	check(b.done and b.trains.is_empty() and b.vision == 0 and b.pop_prov == 0 and b.dmg == 0, "inert completed site")
	for ev in s.events_since(0):
		var shown := s.event_for(1,ev)
		check(not JSON.stringify(shown).contains("decoy_"), "event does not name the disguise")
	var feed := Circuit.new()
	feed.open({},s.config)
	var public_builds := 0
	for fact in feed.world(s):
		if fact.sees is String or 1 in fact.sees:
			check(not JSON.stringify(fact).contains("decoy_") and not fact.data.has("_found_by"), "public commentary and structured payload")
			if fact.do in ["build_start", "build_done"]:
				public_builds += 1
	check(public_builds == (1 if kind == D.FACTORY else 0), "only a workshop advertises construction, with no early finish")
	check(not fixture().observe(0).has("world"), "no truth annotations in the seat record")


func _cap() -> void:
	var s := fixture()
	var worker: int = s.observe(0).own.units[0].id
	for i in 5:
		s.debug_spawn(0,D.TANK,14+i,12)
	var cmd := {"tool":"build","unit":worker,"building":D.FACTORY,"x":10,"y":10}
	check(s.submit(0,cmd).ok, "sixth including queued")
	cmd.building = D.TANK
	cmd.x = 13
	check(s.submit(0,cmd).get("error") == "limit_reached", "one shared cap including queued orders")
	s.step()
	check(not s.observe(0).available.build.has(D.TANK) and not s.observe(0).available.build.has(D.FACTORY), "cap hides both build choices")


func _inert() -> void:
	var s := fixture("lamplighters")
	s.debug_spawn(1,D.TANK,30,30)
	s.debug_spawn(1,D.FACTORY,31,28)
	s.step()
	check(s.masts[0].progress == 0 and s.masts[0].owner < 0, "no capture at a neutral mast")
	check(s.players[1].visible[30*s.W+30] == 0, "zero vision includes the occupied tile")
	check(not s._lights.any(func(l): return l[0] == 30500), "no light")
	for e in s._order:
		if e.owner == 1 and e.kind == S.K_UNIT:
			e.alive = false
	s.players[1].brass = 0
	s._check_elimination()
	check(s.winner() == 0, "a side with only decoys is eliminated")


func _near_home() -> void:
	var real := fixture()
	var fake := fixture()
	real.debug_spawn(1,"tank",15.5,7.5)
	fake.debug_spawn(1,D.TANK,15,7)
	real._remember_units()
	fake._remember_units()
	_same(real,fake,"threat at the front of the headquarters")
	check(fake.observe(0).summary.threats_near_hq == 1, "threat count includes a supposed tank")
	var id: int = fake.next_id - 1
	var pending := fake.state_hash()
	fake.ents[id].guise = "factory"
	check(fake.state_hash() != pending, "the disguise counts in a replay")
	fake.ents[id].guise = "tank"
	var scout := fake.debug_spawn(0,"worker",12.49,7.5)
	fake._inspect_decoys()
	check(fake.ents[id].found_by == 0, "three tiles plus a hundredth stays unknown")
	fake.ents[scout].x = 12500
	fake._inspect_decoys()
	check(fake.ents[id].found_by == 1, "three tiles reveals")


func _sites() -> void:
	var a := fixture()
	var b := fixture()
	var real := a._spawn_building(1,"factory",30,30,false)
	var fake := b._spawn_building(1,D.FACTORY,30,30,false)
	for s: S in [a,b]:
		s.players[0].reveals.append([31500,31500,9000,50])
		s.step()
	_same(a,b,"factory construction and bar")
	check(a._placement_detail(0,"barracks",30,30,false) == b._placement_detail(0,"barracks",30,30,false), "occupied tile detail")
	var blind := b.event_for(0,{"type":"build_start","unit_type":D.FACTORY,"to":fake.id,"owner":1})
	check(blind.unit_type == real.type, "event names what the watcher sees")
	check(b.event_for(0,{"type":"build_start","unit_type":D.TANK,"owner":1}).is_empty(), "a tank site cannot advertise building work")
	check(b.event_for(0,{"type":"found_out","seat":1,"owner":1}).is_empty(), "other side's discovery is private")
	for i in 2:
		var target := b.debug_spawn(1,D.TANK,36+i,30)
		var event := {"type":"death","unit_type":D.TANK,"kind":"building","owner":1,"to":target,"_found_by":i}
		var visible := b.event_for(0,event)
		check(visible.unit_type == ("tank" if i == 0 else D.TANK) and not visible.has("_found_by"), "death at event-time knowledge")


## Stand beside the same site from the first hammer blow to the normal completion cue.
## In particular a change from 192 to 600 hp on the eighth second used to reveal the trick.
func _factory_clock() -> void:
	var real := fixture("hackers")
	var fake := fixture("hackers")
	for s: S in [real, fake]:
		s.debug_spawn(1, "barracks", 48, 50)
		var worker := s.debug_spawn(1, "worker", 23.5, 24.5)
		s.players[0].reveals.append([25500,25500,9000,800])
		s.players[1].explored.fill(1)
		var type := "factory" if s == real else D.FACTORY
		var result := s.submit(1, {"tool":"build","unit":worker,"building":type,"x":24,"y":24})
		check(result.ok, "place %s: %s" % [type, result])
		if not result.ok:
			return
	var finish := int(real.bdata.factory.hackers.build_ticks)
	var heard := []
	for i in finish + 1:
		real.step()
		fake.step()
		var a := real.events_since(i)
		var b := []
		for event in fake.events_since(i):
			var shown := fake.event_for(0,event)
			if not shown.is_empty():
				b.append(shown)
				if shown.type == "build_done":
					heard.append(shown.tick)
		if a != b:
			check(false,"different public events at %d: %s vs %s" % [i,a,b])
			break
		_same(real,fake,"factory clock at %d" % real.tick)
		if real.tick == 160:
			check(fake._building_at(24,24).done and not real._building_at(24,24).done, "owner has the shell after eight seconds")
	check(heard == [finish-1], "only the ordinary completion reaches the watcher")


## A player's own orders must not betray what the enemy built. An oblique approach
## distinguishes pathfinding to a point from pathfinding to a building's perimeter.
func _attack_routes() -> void:
	var real := fixture()
	var fake := fixture()
	for s: S in [real, fake]:
		var rifle := s.debug_spawn(0, "infantry", 13.5, 21.5)
		var tank := s.debug_spawn(1, "tank" if s == real else D.TANK, 23.5, 23.5)
		s.players[0].reveals.append([23500,23500,9000,50])
		s._update_fog()
		check(s.submit(0, {"tool":"attack","units":[rifle],"target":tank}).ok, "attack the tank on a diagonal")
		s.step()
		check(s.ents[rifle].x > 13500 and s.ents[tank].found_by == 0, "moving before inspection")
	_same(real,fake,"first step towards a tank")

	# Airships prefer factories to tanks even when the tank is closer.
	var targets := []
	for kind in ["tank", D.TANK]:
		var s := fixture("suits", false, true, true)
		var ship := s.debug_spawn(0, "airship", 15.5, 20.5)
		var tank := s.debug_spawn(1, kind, 21.5, 20.5)
		var factory := s.debug_spawn(1, "factory", 15, 28)
		s.players[0].reveals.append([17500,24500,9000,50])
		s._update_fog()
		s.rules.scan_interval = 1
		check(s.submit(0, {"tool":"attack_move","units":[ship],"x":15,"y":33}).ok, "bombing run")
		s.step()
		check(s.ents[ship].target == factory and s.ents[tank].found_by == 0, "airship bypasses apparent tank for factory")
		targets.append(s.ents[ship].target)
		# The edge of a crash catches the tank's radius just beyond its site tile.
		var fall := S.Proj.new()
		fall.owner = 0
		fall.src = ship
		fall.x = 18250
		fall.y = 20500
		fall.dmg = 110
		fall.splash = 2500
		fall.wpn = "crash"
		s._crash(fall)
		check(s.ents[tank].hp < s.ents[tank].max_hp, "crash reaches the tank silhouette")
	check(targets[0] == targets[1], "same airship target before discovery")


## Watch, lose sight, wait for the report to expire, then watch again. The tank
## has no orders. The observer's distant worker is in sight but outside aggro.
func _idle_tanks() -> void:
	var real := fixture()
	var fake := fixture()
	var id := real.debug_spawn(1, "tank", 22.5, 20.5)
	var scout := real.debug_spawn(0, "worker", 30.5, 20.5)
	fake.debug_spawn(1, D.TANK, 22, 20)
	fake.debug_spawn(0, "worker", 30.5, 20.5)
	for s: S in [real, fake]:
		s.rules.fog_interval = 10
		s.players[0].reveals.append([22500,20500,9000,400])
	var tank: S.Ent = real.ents[id]
	var shell: S.Ent = fake.ents[id]
	var heading := Vector2i(tank.fx, tank.fy)
	check(real._vis(1, real.ents[scout]), "the idle tank can see the distant worker")
	for i in 2400:
		if i == 100 or i == 1800:
			for s: S in [real, fake]:
				check(s.submit(0, {"tool":"move","units":[scout],"x":36.5 if i == 100 else 30.5,"y":20.5}).ok,
					"the distant worker passes in and out of sight")
		if i == 1900:
			for s: S in [real, fake]:
				s.players[0].reveals.append([22500,20500,9000,3000])
		real.step()
		fake.step()
		if i % 100 == 0 or i == 2399:
			_same(real, fake, "idle tick %d" % real.tick)
		if i == 500:
			check(fake.observe(0).reports.any(func(r): return r.id == id), "last sight in the fog")
			check(not real.is_visible_to(1, scout), "the distant worker left the tank's sight")
		if i == 1700:
			check(fake.observe(0).reports.is_empty(), "the report expires before the second look")
	check(real.tick == 2400 and fake.tick == 2400 and real.is_visible_to(0,id) and real.is_visible_to(1,scout),
		"two minutes and back in sight")
	check(tank.x == 22500 and tank.y == 20500 and tank.target == -1 and Vector2i(tank.fx,tank.fy) == heading,
		"no idle creep or turret target outside acquisition range")
	var far := fixture()
	var other := far.debug_spawn(1,D.TANK,42,12)
	check(far._appearance(0,far.ents[other]).fx < 0 and fake._appearance(0,shell).fx > 0, "ground changes the heading")

	# A friendly worker crossing the bow nudges both things and is nudged in return.
	var friend := -1
	for s: S in [real, fake]:
		friend = s.debug_spawn(1,"worker",19.5,20.75)
		check(s.submit(1,{"tool":"move","units":[friend],"x":26,"y":20.75}).ok, "walk past a friendly tank")
	var different := -1
	for i in 80:
		real.step()
		fake.step()
		var a: S.Ent = real.ents[friend]
		var b: S.Ent = fake.ents[friend]
		if different < 0 and [tank.x,tank.y,a.x,a.y] != [shell.x,shell.y,b.x,b.y]:
			different = real.tick
	check(different == -1, "both the worker and the tank follow the same path, first difference %d" % different)
	check(tank.y != 20500 and real.ents[friend].x > tank.x, "contact actually pushed the tank and the worker passed")
	_same(real, fake, "after a friendly crossing")
	check(Vector2i(tank.fx,tank.fy) == heading, "jostling does not turn a parked tank")
	print("IDLE after crossing ", Vector2i(tank.x,tank.y), " / ", Vector2i(shell.x,shell.y))

	# The real tank now has a reason to aim and fire. The shell cannot.
	for s: S in [real, fake]:
		check(s.submit(0,{"tool":"move","units":[scout],"x":27.5,"y":20.5}).ok, "move into cannon range")
		for i in 40:
			s.step()
	check(real.events_since(2480).any(func(e): return e.type == "shot" and e.from == id)
		and Vector2i(tank.fx,tank.fy) != heading, "the live tank turns and fires")
	check(shell.found_by == 0 and shell.target == -1 and not fake.events_since(2480).any(func(e): return e.type == "shot"),
		"failure to engage is a clue, not a discovery")

	# A site is fixed while a worker builds it. Once nudged over a tile edge,
	# the shell's own placement checks must use the new tile.
	var site := fake._spawn_building(1, D.TANK, 35, 21, false)
	fake.debug_spawn(1,"worker",35.5,21.5)
	fake._separate()
	check(site.x == 35500 and site.y == 21500, "an unfinished site stays put")
	fake.players[1].explored.fill(1)
	for i in 6:
		fake._nudge(shell, 100, 0)
	check(shell.tx == 23 and shell.ty == 20 and fake._building_at(23,20) == shell
		and fake.placement_error(1,D.TANK,22,20) == "" and fake.placement_error(1,D.TANK,23,20) == "bad_placement",
		"the shell's footprint follows it across a tile edge")
	fake.debug_spawn(0,"barracks",23,20)
	check(fake._building_at(shell.tx,shell.ty) == shell and fake.block[shell.ty*fake.W+shell.tx] == 0,
		"new construction pushes the shell clear of the site")


func _recorded_traffic() -> void:
	var cfg := fixture().config
	for version in [1, D.VERSION]:
		var saved := cfg.duplicate()
		if version > 1:
			saved.false_reports_version = version
		var s: S = RunnerFactory.make_sim(saved)
		var id := s.debug_spawn(1,D.TANK,22,20)
		s.debug_spawn(1,"worker",22.5,20.5)
		s.step()
		check((s.ents[id].x == 22500) == (version == 1), "recorded tank traffic version %d" % version)
		check(saved.has("false_reports_version") == (version > 1), "replay input is unchanged")
	check(D.recorded_config({"ruleset":"v2"}) == {"ruleset":"v2"}, "no version field in an ordinary game")
