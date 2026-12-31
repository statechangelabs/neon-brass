extends RefCounted
## Turn verified facts into a short account for this viewer. GameData belongs
## to the screen, so this runs on the main thread after the worker has finished.
const Times := preload("res://runner/moments.gd")
const PLACES := "res://sim/places.gd"
const NUMBERS := ["no", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve"]
var _sides: Array
var _me: int
var _map: Dictionary
var _places: Script
var _teams: Array
var _taken := {}
var _paid := {}
var _last_place := ""
var _last_kind := ""

func _init(sides: Array, me: int, map: Dictionary, teams: Array) -> void:
	_sides = sides
	_me = me
	_map = map
	_teams = teams
	if map.has("gen") and ResourceLoader.exists(PLACES):
		_places = load(PLACES)

static func _cap(s: String) -> String:
	return s.left(1).to_upper() + s.substr(1)

func _who(seat: int) -> String:
	if seat == _me:
		return "you"
	var faction: String = _sides[seat]
	if _sides.count(faction) > 1 and seat < _map.get("starts", []).size():
		var start: Dictionary = _map.starts[seat]
		return "the " + faction.capitalize() + " " + _direction(start.x, start.y)
	return "the " + faction.capitalize()

func score_name(seat: int) -> String:
	return _cap(_who(seat).trim_prefix("the "))

func win_title(seat: int) -> String:
	if _teams.count(_teams[seat]) > 1:
		return "ALLIANCE WINS"
	return score_name(seat).to_upper() + (" WINS" if _sides[seat] == "caravan" else " WIN")

func _whose(seat: int) -> String:
	if seat == _me:
		return "your"
	var name := _who(seat)
	if _sides.count(_sides[seat]) > 1:
		return name + "’s"
	return name + ("’" if name.ends_with("s") else "’s")

func _name(kind: String, seat: int) -> String:
	return GameData.display_name(kind, _sides[seat])

static func _plural(name: String) -> String:
	if name == "Lampman":
		return "Lampmen"
	if name.ends_with("s"):
		return name
	return name + "s"

static func _number(n: int) -> String:
	return NUMBERS[n] if n < NUMBERS.size() else str(n)

func _direction(x: float, y: float) -> String:
	var dx := x / float(_map.width) - 0.5
	var dy := y / float(_map.height) - 0.5
	var ns := ("north" if dy < 0 else "south") if absf(dy) > 0.09 else ""
	var ew := ("west" if dx < 0 else "east") if absf(dx) > 0.09 else ""
	return "in the " + ns + ew if ns + ew != "" else "in the centre"

func _where(m: Dictionary) -> String:
	if _places:
		var place: String = _places.at(_map, m.x, m.y)
		if not place.is_empty():
			return place
	for i in mini(_map.get("starts", []).size(), _sides.size()):
		var s: Dictionary = _map.starts[i]
		if Vector2(m.x - s.x, m.y - s.y).length() <= 9:
			if i == _me:
				return "beside your base"
			return "beside the " + _name("hq", i)
	return _direction(m.x, m.y)

func _command(m: Dictionary) -> String:
	var c: Dictionary = m.cmd
	match c.tool:
		"build": return "Build " + _article(_name(c.building, m.seat))
		"train": return "Train " + _article(_name(c.unit, m.seat))
		"attack_move": return "Attack-move"
		"use_ability": return str(c.get("ability", "Use ability")).capitalize()
	return str(c.tool).capitalize()

func _army(seat: int) -> String:
	if _teams.count(_teams[seat]) == 1:
		return _who(seat)
	if _me >= 0 and _teams[_me] == _teams[seat]:
		return "your team"
	return "the alliance of " + " and ".join(_team_names(_teams[seat]))

func _team_names(team: int) -> PackedStringArray:
	var names := PackedStringArray()
	for i in _sides.size():
		if _teams[i] == team:
			names.append(_who(i))
	return names

func summary(leader: int) -> String:
	if leader < 0:
		return ""
	var other := _teams.find_custom(func(team): return team != leader)
	if other < 0:
		return ""
	var opponent := _whose(other) if _teams.count(_teams[other]) == 1 else "the opposing"
	return "After the first losses, %s army was always worth at least twice as much as %s." % [
		_whose(leader) if _teams.count(leader) == 1 else "the leading side’s", "yours" if other == _me else opponent + " army"]

func describe(rows: Array) -> void:
	for m in rows:
		m["side"] = _cap(_who(m.seat))
		m["command"] = _command(m)
		m["text"] = _cap(_sentence(m))
		_last_place = _where(m)
		_last_kind = m.kind
		m["reference"] = "%s   /   %s   ·   ordered at %s" % [m.side, m.command, Times.clock(m.issued)]
		if m.kind == "finish":
			m.reference = "Last move or build   ·   " + m.reference

func _sentence(m: Dictionary) -> String:
	var p: int = m.seat
	var place := _where(m)
	var subject := _who(p)
	match m.kind:
		"income":
			var site := _name("depot", p)
			if _paid.has(p):
				return "A second %s had earned back its cost %s." % [site, place]
			_paid[p] = true
			return "%s %s %s paid for itself." % [_whose(p), site, place]
		"lost":
			var name := _name(m.unit_type, p)
			if m.built:
				if _paid.has(p):
					return "Another %s %s fell before it could pay for itself." % [name, "there" if _last_place == place else place]
				return "%s %s %s fell before it could pay for itself." % [_whose(p), name, place]
			return "%s %s %s fell before it was finished." % [_whose(p), name, place]
		"mast":
			var group := "fighters" if m.takers == "" else _plural(_name(m.takers, p))
			var last: Array = _taken.get(p, [])
			_taken[p] = m.held_by
			var mast := "the mast " + place
			if place.begins_with("in the ") and place != "in the centre":
				mast = "the " + place.trim_prefix("in the ") + " mast"
			if m.prior >= 0:
				return "%s took %s from %s." % [subject, mast, _who(m.prior)]
			if not last.is_empty():
				var shared: int = m.held_by.filter(func(u): return u in last).size()
				if shared > 1 and _last_kind == "mast":
					return "%s of the same %s took %s too." % [_number(shared), group, mast]
				return "%s took %s and held both." % [subject, mast]
			return "%s %s took %s and held it to the end." % [_whose(p), group, mast]
		"fight":
			var group := _plural(_name(m.unit_type, m.owner)) if m.same_type else "fighters"
			if _last_place == place and _last_kind == "swing":
				return "%s %s fell there in twelve seconds." % [_number(m.value), group]
			return "In twelve seconds, %s lost %s %s %s." % [_who(m.owner), _number(m.value), group, place]
		"swing":
			m["detail"] = "%s lost %d fighters from %s to %s. The gap moved %d brass and at least %d of that change held through %s." % [
				_cap(_army(m.owner)), m.lost, Times.clock(m.from), Times.clock(m.to), m.change, m.value, Times.clock(m.until)]
			if m.left == 0:
				return "The heaviest losses came %s. By %s %s had no army left." % [place, Times.clock(m.to), _army(m.owner)]
			if m.behind and m.margin >= 0:
				return "%s pulled ahead as %s lost %s fighters %s." % [_army(m.other), _army(m.owner), _number(m.lost), place]
			if m.behind:
				if _last_kind == "fight" and _last_place == place:
					return "Then %s lost %s fighters there and %s pulled further ahead." % [_army(m.owner), _number(m.lost), _army(m.other)]
				return "%s stretched their lead %s as %s lost %s fighters." % [_army(m.other), "there" if _last_place == place else place, _army(m.owner), _number(m.lost)]
			return "%s lost ground %s but kept the lead." % [_army(m.owner), place]
		"hq":
			var base := _name("hq", m.target)
			var survivors: Array = m.survivors
			var distant := minf(_map.width, _map.height) * 0.45
			if not survivors.is_empty() and survivors.all(func(e): return Vector2(e.x - m.x, e.y - m.y).length() >= distant):
				var kind: String = survivors.front().type
				var name := _name(kind, m.target) if survivors.all(func(e): return e.type == kind) else "fighter"
				if survivors.size() > 1:
					return "The %s fell. %s %s %s were still across the map." % [base, _cap(_whose(m.target)), _number(survivors.size()), _plural(name)]
			if survivors.is_empty():
				if not m.shooter.is_empty() and _last_kind == "swing":
					return "The %s fell under fire from %s." % [base, _article(_name(m.shooter, p))]
				return "With no fighters left, %s lost %s." % [_who(m.target), "your " + base if m.target == _me else "the " + base]
			return "%s %s fell under fire %s." % [_whose(m.target), base, place]
		"finish":
			if m.reason == "":
				if m.cmd.tool == "attack_move":
					return "The recording ended just after %s ordered an advance %s." % [subject, place] if m.tick - m.issued < 120 else "The recording stopped. %s last advance order aimed %s." % [_cap(_whose(p)), place]
				return "The recording stopped after %s order %s." % [_whose(p), place]
			if m.winners.is_empty():
				return "Neither side won before time ran out." if m.reason == "tick_cap" and _sides.size() == 2 else "The match ended in a draw."
			var how := str({"tick_cap": "when time ran out", "mast": "by holding the masts", "elimination": "by elimination",
				"surrender": "by surrender", "hq": "when the last headquarters fell"}.get(m.reason, "the match"))
			return "%s won %s." % [_army(m.winners[0]), how]
		"production":
			return "The first %s left %s %s %s." % [_name(m.unit_type, p), _whose(p), _name(m.cmd.building, p), place]
		"site":
			return "%s finished %s %s." % [subject, _article(_name(m.cmd.building, p)), place]
		"hit":
			return "%s %s came under fire as it fell %s." % [_whose(m.owner), _name(m.unit_type, m.owner), place]
	return ""

static func _article(name: String) -> String:
	return ("an " if name.left(1).to_lower() in "aeiou" else "a ") + name
