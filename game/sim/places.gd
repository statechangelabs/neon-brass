extends RefCounted
## Names for the places of a map made from a seed, so that a player can say where something happened: "Under attack at the
## clock tower", "in Tallow Row" (docs/generated-maps.md, "Places"). They come from the seed and from what the map already
## carries (districts, landmarks), so a map and its record hold nothing new, and older maps have them too. The simulation
## does not read them. Hand-made maps have no names: every answer is empty.

const NEAR := 8.0         # so many tiles round a landmark's edge one still speaks of the landmark
const FIRST := ["Tallow", "Rivet", "Cinder", "Lantern", "Copper", "Soot", "Bellows", "Candle", "Piston", "Tinker", "Ember", "Whistle", "Anvil", "Mercer", "Gutter",
	"Kettle", "Ratchet", "Pewter", "Furnace", "Bobbin", "Hammer", "Magpie", "Foundling", "Treacle", "Sparrow", "Cobble", "Ironmonger", "Thimble", "Marrow", "Verger",
	"Halfpenny", "Tarpaulin", "Quill", "Saddler", "Larder", "Clapper", "Spindle", "Barrow", "Tollman", "Pepper", "Crucible"]
const SECOND := {"homes": ["Row", "Court", "Steps", "Rents", "Terrace"], "works": ["Works", "Mills", "End", "Forge", "Stacks"],
	"market": ["Market", "Arcade", "Cross", "Exchange"], "yard": ["Yards", "Sidings", "Field", "Green"], "harbor": ["Wharf", "Quay", "Docks", "Stairs"]}
const LANDMARK := {"clock": "clock tower", "gasholder": "gasholder", "station": "station", "crane": "crane"}

static var _last_map := {}
static var _places := {}


## {districts: [{name, kind, rect}], landmarks: [{name, kind, x, y, w, h}]}, the same for the same map every time.
static func of(map: Dictionary) -> Dictionary:
	if not map.has("gen"):
		return {"districts": [], "landmarks": []}
	if is_same(map, _last_map):
		return _places
	var sd := int(map.gen.seed)
	var out := {"districts": [], "landmarks": []}
	var n := FIRST.size()
	var i := 0
	for d in map.get("districts", []):
		var second: Array = SECOND.get(str(d.kind), SECOND.homes)
		# a prime number of words: every step goes once round all of them before one comes again, then with another second word
		var a := (sd % n + i * (1 + sd * 11 % (n - 1))) % n
		out.districts.append({"name": "%s %s" % [FIRST[a], second[(sd + i / n + a) % second.size()]], "kind": str(d.kind), "rect": d.rect})
		i += 1
	var marks: Array = map.get("landmarks", [])
	var used := {}
	for m in marks:
		var r: Array = m.rect
		var what: String = LANDMARK.get(str(m.kind), str(m.kind))
		var twice: bool = marks.filter(func(q): return q.kind == m.kind).size() > 1
		var home := _district(out.districts, r[0] + r[2] / 2.0, r[1] + r[3] / 2.0)
		var label := "%s %s" % [str(home.name).get_slice(" ", 0), what] if twice and not home.is_empty() else what
		# Two piers can have cranes in the same district. Number them in the map's stable order.
		used[label] = int(used.get(label, 0)) + 1
		var suffix := " %d" % used[label] if used[label] > 1 else ""
		out.landmarks.append({"name": "the " + label + suffix,
			"kind": str(m.kind), "x": r[0], "y": r[1], "w": r[2], "h": r[3]})
	_last_map = map
	_places = out
	return out


## Where a tile is, for a sentence: "at the clock tower", "in Tallow Row", or "" on a map without names.
static func at(map: Dictionary, x: float, y: float) -> String:
	var p := of(map)
	var best := {}
	var least := NEAR
	for m in p.landmarks:
		var d := _off([m.x, m.y, m.w, m.h], x, y)
		if d <= least:
			least = d
			best = m
	if not best.is_empty():
		return "at " + str(best.name)
	var d := _district(p.districts, x, y)
	return "" if d.is_empty() else "in " + str(d.name)


## The same as a name alone: "Clock tower", "Tallow Row".
static func name_at(map: Dictionary, x: float, y: float) -> String:
	var s := at(map, x, y)
	if s.is_empty() or s.begins_with("in "):
		return s.trim_prefix("in ")
	var label := s.trim_prefix("at the ")
	return label.left(1).to_upper() + label.substr(1)


## The district a place belongs to, {} on a map without any.
static func district_at(map: Dictionary, x: float, y: float) -> Dictionary:
	return _district(of(map).districts, x, y)


static func _off(r: Array, x: float, y: float) -> float:
	return Vector2(maxf(0.0, maxf(r[0] - x, x - r[0] - r[2])), maxf(0.0, maxf(r[1] - y, y - r[1] - r[3]))).length()


static func _district(all: Array, x: float, y: float) -> Dictionary:
	var best := {}
	var least := INF
	for d in all:
		var o := _off(d.rect, x, y)
		if o < least:
			least = o
			best = d
	return best
