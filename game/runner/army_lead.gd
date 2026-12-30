extends RefCounted
## Sample five-second boundaries on both the complete record and the compact
## post-match pass. Compare sides pairwise so a team counts all its fighters.
const MINUTE := 1200
const RADIUS := 10.0
var _samples := []
var _teams := []
var _costs := {}
var _sides := {}
var lead_note := ""

func add(snapshot: Dictionary, teams: Array) -> void:
	var totals := {}
	for p in teams.size():
		var team: int = teams[p]
		totals[team] = 0
		if not _sides.has(team):
			_sides[team] = []
		if not p in _sides[team]:
			_sides[team].append(p)
	for e in snapshot.entities:
		if not e.has("order") or e.type == "worker" or e.seat >= teams.size():
			continue
		_costs[e.id] = e.cost
		totals[teams[e.seat]] += e.cost
	_teams = teams
	_samples.append({"tick": snapshot.tick, "values_by_side": totals})

func side(team: int) -> String:
	return " + ".join(PackedStringArray(_sides[team].map(func(p): return "P%d" % (p + 1))))

func _margin(s: Dictionary, a: int, b: int) -> int:
	return s.values_by_side[a] - s.values_by_side[b]

## Return the largest change that survived even the closest recovery. Ignore
## increases from production alone. A short remaining horizon ends at the result.
func find(deaths: Array, orders: Dictionary) -> Dictionary:
	if deaths.size() == 0 or _samples.is_empty():
		return {}
	var best := {}
	for a in _sides:
		for b in _sides:
			if a == b:
				continue
			if _sides.size() == 2:
				var after := _samples.filter(func(s): return s.tick > deaths[0].tick)
				if after.size() >= 3 and after.all(func(s): return s.values_by_side[a] > 0 and s.values_by_side[a] >= 2 * s.values_by_side[b]):
					lead_note = "%s had at least twice the army value at every check after the first fighter fell." % side(a)
			for j in range(1, _samples.size()):
				var last: Dictionary = _samples[j]
				var recovery := _margin(last, a, b)
				var until: int = last.tick
				for k in range(j + 1, _samples.size()):
					if _samples[k].tick > last.tick + MINUTE:
						break
					recovery = maxi(recovery, _margin(_samples[k], a, b))
					until = _samples[k].tick
				for i in range(j - 1, -1, -1):
					var first: Dictionary = _samples[i]
					if last.tick - first.tick > MINUTE:
						break
					if first.values_by_side[a] <= last.values_by_side[a]:
						continue
					var held := _margin(first, a, b) - recovery
					var change := _margin(first, a, b) - _margin(last, a, b)
					if held <= 0 or held < int(best.get("held", 0)):
						continue
					if held == int(best.get("held", 0)) and change <= int(best.change):
						continue
					var lost := deaths.filter(func(e): return first.tick <= e.tick and e.tick < last.tick and _teams[e.owner] == a)
					if lost.size() < 3 or not lost.any(func(e): return orders.has(e.to)):
						continue
					best = {"held": held, "a": a, "b": b, "from": first.tick, "to": last.tick, "until": until,
						"change": change, "lost": lost}
	if best.is_empty():
		return {}
	# Which casualty had the most brass lost within ten tiles of it?
	var most := -1
	for e in best.lost:
		if not orders.has(e.to):
			continue
		var local := 0
		for f in best.lost:
			if Vector2(e.x, e.y).distance_squared_to(Vector2(f.x, f.y)) <= RADIUS * RADIUS:
				local += int(_costs.get(f.to, 0))
		if local > most:
			most = local
			best["anchor"] = e
	return best
