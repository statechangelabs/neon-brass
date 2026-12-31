extends RefCounted
## Makes a map from a seed (docs/generated-maps.md): the same recipe gives the same map, bit for bit, on every machine.
## Integers only, its own random numbers, no clock and no files. A recipe is {seed, seats, teams, size, character}.
##
##     var r := MapGen.make({"seed": 7, "seats": 2, "teams": false, "size": "medium", "character": "canals"})
##     r.map       # the map JSON of docs/maps.md, plus "gen" (the recipe), "base" (what stands round the homes), "exits"
##                 # (per start: the gates to the outside, [x, y, width, side]) and what the renderer makes a city of
##     r.report    # attempts, what was thrown away and why, the fairness numbers
##
## How: homes and naturals first, then the one large thing the map is about (CHARACTERS), then streets and houses by cutting
## the ground in two again and again, then the fields further out and the masts, picked so that every seat gets ones equally
## far from itself and from its enemies. What misses LIMITS is thrown away, and the next attempt goes on from the same seed.
##
## Any change to what comes out needs a new VERSION: records name it.

const VERSION := 6
const SIZES := ["small", "medium", "large", "huge"]
## What the map is about: the one large thing that decides how it is played.
const CHARACTERS := ["square", "railway", "harbour", "avenue", "basin", "river", "canals", "oldtown", "common"]
## Edge of the square whose area the map has, by seats: two / three and four.
const EDGE := {"small": [80, 100], "medium": [104, 128], "large": [144, 172], "huge": [208, 248]}
const MAX_ATTEMPTS := 160
const MAX_ATTEMPTS_2 := 480          # two seats: more has to be even; one try in 40 passes for the hardest kind (small canals)
## Kinds without even places, by seats and size: see kinds().
const UNEVEN := {"3-small": ["basin", "harbour"], "4-small": ["basin", "harbour", "canals"], "4-huge": ["basin", "oldtown"],
	"2v2-small": ["basin", "harbour", "river", "canals"]}
## How far two sides may be apart in each number (walks in tenths of a tile, gates in tiles, land in tenths of a percent).
## Every number has to be close by itself. Version 1 added them up with weights; those did not name the winner of 40 test
## matches, and nobody knows better ones yet (docs/generated-maps.md).
const LIMITS := {"natural": 15, "nearest_third": 10, "thirds": 20, "centre": 40, "risk_natural": 120, "risk_thirds": 40, "gates": 2, "land": 140, "masts": 30}
## Between two starts (tenths of a tile, thousandths of the land): how far the enemy's way in stays from the workers at home, and how much
## nearer the middle mast is to one of them in a straight line. A start with less of these lost to the same bot with the same plan
## (docs/generated-maps.md, "Series B"). The others are LIMITS, held closer because two starts can be made that even ("Series C").
const LIMITS_2 := {"raid": 10, "mast": 15, "risk_natural": 40, "risk_thirds": 15, "centre": 20, "land": 70, "masts": 10}
const OWN_MAST := 30                # and by at least so much a start's own masts are nearer to it
const HOME_REACH := 220             # and brass this near is dug from home: a depot beside its other buildings, twelve tiles out, serves ten more
const OPEN_YARD := 5                # tiles kept free round a home without walls
const SEEDS := 1000000000           # map seeds are 0 to 999,999,999: short enough to read out and exact in any JSON
const FAR := 1 << 28

const TITLE_A := ["Copper", "Lantern", "Gasworks", "Rivet", "Soot", "Valve", "Amber", "Cog", "Tallow", "Cinder", "Bellows", "Piston", "Mercury", "Smelter", "Whistle",
	"Boiler", "Gantry", "Tinker", "Ember", "Ratchet", "Velvet", "Foundry", "Halfpenny", "Quicksilver", "Barometer", "Flywheel", "Coalgate", "Ironmonger", "Candle", "Telegraph", "Governor"]
const TITLE_B := ["Quarter", "Wharf", "Row", "Cross", "Yards", "Reach", "Heights", "Market", "Bend", "Gate", "Fields", "Basin", "Steps", "Arches", "Common", "Parade", "Works", "End", "Hollow", "Ward",
	"Junction", "Embankment", "Circus"]

static var known := {}              # made maps by name, for whoever looks a map's ground up by its name (sim.gd puts them here)

# What a brass field holds: [nodes, amount, yield_pct], as in maps/gen_maps.py V2_NODES.
const FIELDS := {"home": [5, 1000, 100], "natural": [4, 1500, 100], "third": [4, 1500, 100], "centre": [1, 2000, 150], "remote": [3, 3000, 200]}
# Home seen from its own back corner: HQ centre, and the five nodes behind it.
const HOME_HQ := 12
const HOME_NODES := [[5, 12], [5, 9], [7, 7], [9, 5], [12, 5]]
const HOME_SITE := [16, 10]
# Two ways to lay four nodes round a depot whose top-left is (0, 0). Both are the same walk for the miners.
const ARCS := [[[-4, 3], [-4, 0], [-3, -3], [0, -4]], [[-4, 0], [-3, -3], [0, -4], [3, -4]]]

var W := 0
var H := 0
var S := 0                          # stride of the padded grid: W + 2
var seats := 2
var teams := false
var size := ""
var character := ""
var seed_value := 0
var foes: Array = []                # per seat the seats against it
var loose := false                  # tests only: take fields as they come, fair or not
var _st := 1                        # the random numbers' two states
var _st2 := 0
var g := PackedByteArray()          # padded grid: 0 open, 1 built, 2 water, 3 the edge of the world, 4 a node, mast or HQ
var land: Array = []                # [x, y, w, h]: the map without the harbour's water
var core: Array = []                # [x, y, w, h]: the homes stand along its edges; on large maps there is land behind them
var free := PackedByteArray()       # padded grid: 1 where nothing may be built (squares, quays, avenues)
var base := ""                      # what stands round every home of this map: "walled", "moat", "court" (walled, home and natural in one), "open"
var rim := 2                        # how thick that is
var avenues: Array = []             # [x, y, dx, dy, half its width]: through (x, y) from edge to edge
var places: Array = []              # round places [x, y, radius]
var piers: Array = []               # rects of a harbour's piers: the rich fields go there
var wall := PackedByteArray()       # padded grid: 1 where a wall round a home or natural was put up
var keep: Array = []                # rects [x, y, w, h] that stay free of blocks
var homes: Array = []               # per seat {rect, nat, nx, ny, hq, gates: [[x, y, w, h, out]], ...}
var blocks: Array = []
var wards: Array = []
var alleys: Array = []              # streets of an old town that are built shut
var marks: Array = []               # landmarks {kind, rect}
var rails := {"x": [], "y": []}     # middle lines of the long main streets
var sites: Array = []               # [kind, seat, x, y, nodes]
var masts: Array = []               # [seat or -1, x, y]
var fields: Array = []              # per seat: walk from its HQ, in tenths of a tile


static func make(recipe: Dictionary, opts: Dictionary = {}) -> Dictionary:
	var m = new()
	return m._make(recipe, opts)


## Is this config "map" a wish for a made map? "new" (the match's seed makes it), "new-large", "new-canals-5531", or a made
## map's own name, "gen6-2-medium-canals-5531".
static func asks(map: String) -> bool:
	return map == "new" or map.begins_with("new-") or (map.begins_with("gen") and map.substr(3, 1).is_valid_int() and map.contains("-"))


## The map a wish stands for, for this many seats: {map, report} or {error}. What the wish leaves open comes from the seed.
static func grant(wish: String, match_seed: int, n_seats: int, in_teams: bool) -> Dictionary:
	if known.has(wish):
		return {"map": known[wish], "report": {}}
	var r := recipe(wish, match_seed, n_seats, in_teams)
	if r.has("error"):
		return r
	var out := make(r)
	if out.has("error") and not wish.begins_with("gen") and not wish.split("-")[-1].is_valid_int():
		for k in 5:             # nobody asked for this very seed: one of the next will do
			r.seed = (int(r.seed) + 1) % SEEDS
			out = make(r)
			if out.has("map"):
				break
	return out


## The recipe a wish stands for, or {error}.
static func recipe(wish: String, match_seed: int, n_seats: int, in_teams: bool) -> Dictionary:
	var r := {"seed": posmod(match_seed, SEEDS), "seats": n_seats, "teams": in_teams, "size": "medium", "character": ""}
	var parts := wish.split("-")
	var named := wish.begins_with("gen")
	if named:
		if parts.size() != 5:
			return {"error": "'%s' is no map name: gen<version>-<2, 3, 4 or 2v2>-<size>-<character>-<seed>" % wish}
		if int(parts[0].substr(3)) != VERSION:
			return {"error": "map %s comes from version %s of the map maker, and this game has version %d. A replay or a trace of a match on it holds the map itself." % [wish, parts[0].substr(3), VERSION]}
		if parts[1] != ("2v2" if in_teams else str(n_seats)):
			return {"error": "map %s is for %s, the match has %s" % [wish, parts[1], "2v2" if in_teams else str(n_seats)]}
	for k in range(2 if named else 1, parts.size()):
		if parts[k] in SIZES:
			r.size = parts[k]
		elif parts[k] in CHARACTERS:
			r.character = parts[k]
		elif parts[k].is_valid_int():
			r.seed = posmod(int(parts[k]), SEEDS)
		else:
			return {"error": "'%s' in map '%s' is no size (%s), character (%s) or seed" % [parts[k], wish, ", ".join(PackedStringArray(SIZES)), ", ".join(PackedStringArray(CHARACTERS))]}
	if r.character == "":
		r.character = ground_of(r.seed, n_seats, in_teams, r.size)
	return r


## The kind of ground a seed gets when nobody asks for one.
static func ground_of(sd: int, n_seats: int, in_teams: bool, sz: String = "medium") -> String:
	var fit := kinds(n_seats, in_teams, sz)
	return fit[(sd * 7 + sd / 3) % fit.size()]


## The kinds of ground that hold even places for this many seats. The others are left out because nearly every try is
## thrown away as unfair, and the match would wait a minute and then have no map (counted in docs/generated-maps.md).
static func kinds(n_seats: int, in_teams: bool, sz: String) -> Array:
	var out: Array = UNEVEN.get("%s-%s" % ["2v2" if in_teams else str(n_seats), sz], [])
	return CHARACTERS.filter(func(c): return not c in out)


## A name for people. It comes from the seed and says nothing about the ground.
static func title(map: Dictionary) -> String:
	var sd := int(map.gen.seed)
	return "%s %s" % [TITLE_A[sd % TITLE_A.size()], TITLE_B[(sd / TITLE_A.size()) % TITLE_B.size()]]


# ---------------------------------------------------------------- random numbers (integers below 2^63)
# Two states of 32 bits, an xorshift and a linear one, added up. One alone would not do: among some 100,000 maps two
# seeds would meet in the same state, and a map kept for testing could turn up in training under another seed.

func _seed(v: int) -> void:
	_st = (v >> 32) & 0xFFFFFFFF
	_st2 = v & 0xFFFFFFFF
	for i in 3:
		_st = ((_st ^ 0x5BD1E995) * 1664525 + 1013904223) & 0xFFFFFFFF
	if _st == 0:
		_st = 0x9E3779B9
	for i in 8:          # neighbouring seeds part
		var x := _next()
		_st = (_st ^ x) if _st != x else 0x9E3779B9


func _next() -> int:
	_st ^= (_st << 13) & 0xFFFFFFFF
	_st ^= _st >> 17
	_st ^= (_st << 5) & 0xFFFFFFFF
	_st2 = (_st2 * 1664525 + 1013904223) & 0xFFFFFFFF
	return ((((_st + _st2) & 0xFFFFFFFF) * 0x2545F491) >> 16) & 0x7FFFFFFF


## A whole number from a to b, both included.
func _rr(a: int, b: int) -> int:
	return a + _next() % (b - a + 1) if b > a else a


func _chance(pct: int) -> bool:
	return _next() % 100 < pct


func _one_of(a: Array) -> Variant:
	return a[_next() % a.size()]


func _shuffle(a: Array) -> Array:
	for i in range(a.size() - 1, 0, -1):
		var j := _next() % (i + 1)
		var t = a[i]
		a[i] = a[j]
		a[j] = t
	return a


# ---------------------------------------------------------------- the whole

func _make(recipe: Dictionary, opts: Dictionary) -> Dictionary:
	seed_value = int(recipe.get("seed", 0))
	seats = clampi(int(recipe.get("seats", 2)), 2, 4)
	teams = bool(recipe.get("teams", false)) and seats == 4
	size = str(recipe.get("size", "medium"))
	character = str(recipe.get("character", CHARACTERS[0]))
	loose = bool(opts.get("loose", false))
	foes = range(seats).map(func(p): return range(seats).filter(func(q): return _side(q) != _side(p)))
	if not size in SIZES or not character in CHARACTERS:
		return {"error": "unknown size or character: %s, %s" % [size, character]}
	var fit := kinds(seats, teams, size)
	if not character in fit and not loose:
		return {"error": "%s ground of size %s has no even places for %s; these have: %s" % [character, size, "2 against 2" if teams else "%d players" % seats, ", ".join(PackedStringArray(fit))]}
	var why := {}
	var most := MAX_ATTEMPTS_2 if seats == 2 else MAX_ATTEMPTS
	for attempt in most:
		_seed(seed_value * 1000003 + attempt * 7919 + seats * 101 + (17 if teams else 0) + SIZES.find(size) * 1009 + CHARACTERS.find(character) * 10007)
		var bad := _attempt()
		if bad == "":
			var num := numbers()
			var over := "" if loose else _over(num)
			if over == "":
				if opts.has("strip"):
					_strip(str(opts.strip))
				return {"map": _out(str(opts.get("strip", ""))), "report": {"attempts": attempt + 1, "thrown_away": why, "numbers": num}}
			bad = "unfair: " + over
		why[bad] = int(why.get(bad, 0)) + 1
	return {"error": "no map in %d attempts" % most, "report": {"attempts": most, "thrown_away": why}}


func _attempt() -> String:
	var e: int = EDGE[size][0 if seats == 2 else 1]
	var longer := _rr(0, 5) * 2 * (1 if _chance(50) else -1)
	W = e + longer * e / 104 / 2 * 2
	H = (e * e / W) / 2 * 2
	S = W + 2
	g.resize(S * (H + 2))
	g.fill(0)
	for x in S:
		g[x] = 3
		g[(H + 1) * S + x] = 3
	for y in H + 2:
		g[y * S] = 3
		g[y * S + W + 1] = 3
	wall.resize(g.size())
	wall.fill(0)
	free.resize(g.size())
	free.fill(0)
	piers = []
	avenues = []
	places = []
	land = [0, 0, W, H]
	# behind walls or water each home has its gates on other sides: with more than two that is seldom even
	base = _one_of(BASES[character] if seats == 2 else BASES[character] + ["open"])
	rim = 3 if base == "moat" else 2
	keep = []
	homes = []
	blocks = []
	wards = []
	alleys = []
	marks = []
	rails = {"x": [], "y": []}
	sites = []
	masts = []
	if character == "harbour":
		_shore()
	# homes at the edges of a huge map would not meet for minutes: they stay about as far apart as on a large one
	core = land.duplicate()
	var behind: int = {"large": _rr(0, 6) * 2, "huge": _rr(12, 16) * 2}.get(size, 0)
	for a in 2:
		var sea: bool = land[a + 2] < [W, H][a]
		if not (sea and land[a] > 0):
			core[a] += behind
			core[a + 2] -= behind
		if not (sea and land[a] == 0):
			core[a + 2] -= behind
	if not _place_homes():
		return "homes do not fit"
	if not _feature():
		return "no room for the great thing in the middle"
	_cut(land.duplicate(), 0, "")
	_build()
	if not _tidy():
		return "the ground is in two parts"
	_fields()
	for p in seats:
		for q in seats:
			if fields[p][_at(homes[q].hq[0], homes[q].hq[1] - 3)] >= FAR:
				return "no way between two homes"
	if not loose and _uneven_walks():
		return "walks between homes differ"
	if not loose and _apart(_reach()) > _limit("land"):
		return "one side has much more land"
	var bad := _place_fields()
	if bad != "":
		return bad
	bad = _place_masts()
	if bad != "":
		return bad
	if not _tidy():
		return "the ground is in two parts"
	for h in homes:
		if g[_at(h.hq[0], h.hq[1] - 3)] != 0:
			return "a home is cut off"
	for st in sites:
		if g[_at(st[2] + 1, st[3] + 1)] != 0:
			return "a field is cut off"
	_fields()
	if seats == 2 and not loose and _apart([_raid(0), _raid(1)]) > LIMITS_2.raid:
		return "one home's workers stand nearer to the way in"
	return ""


func _at(x: int, y: int) -> int:
	return (y + 1) * S + x + 1


func _paint(r: Array, v: int) -> void:
	for y in range(maxi(0, r[1]), mini(H, r[1] + r[3])):
		var k := _at(maxi(0, r[0]), y)
		for x in range(maxi(0, r[0]), mini(W, r[0] + r[2])):
			g[k] = v
			k += 1


static func _grow(r: Array, n: int) -> Array:
	return [r[0] - n, r[1] - n, r[2] + 2 * n, r[3] + 2 * n]


static func _meet(a: Array, b: Array) -> bool:
	return a[0] < b[0] + b[2] and b[0] < a[0] + a[2] and a[1] < b[1] + b[3] and b[1] < a[1] + a[3]


func _inside(r: Array, margin: int = 0) -> bool:
	return r[0] >= margin and r[1] >= margin and r[0] + r[2] <= W - margin and r[1] + r[3] <= H - margin


# ---------------------------------------------------------------- homes and naturals

## Starts lie on a ring twelve tiles inside the edge of the core, evenly round it and then pushed a little, so that no two maps have
## them in the same places and one map's sides are no images of each other. With three and four seats a set of places is
## drawn again until everybody has about as far to the others.
func _place_homes() -> bool:
	var rw: int = core[2] - 2 * HOME_HQ
	var rh: int = core[3] - 2 * HOME_HQ
	var ring := 2 * (rw + rh)
	var push: int = ring * [0, 0, 13, 6, 6][seats] / 100
	var yards := []
	for trial in 90:
		yards = []
		if trial == 45:
			push = push / 3
		var s0 := _rr(0, ring - 1)
		for p in seats:
			var s := posmod(s0 + p * ring / seats + _rr(-push, push), ring)
			var side := 0
			var hx := s
			var hy := 0
			if s >= 2 * rw + rh:
				side = 3
				hx = 0
				hy = ring - s
			elif s >= rw + rh:
				side = 2
				hx = 2 * rw + rh - s
				hy = rh
			elif s >= rw:
				side = 1
				hx = rw
				hy = s - rw
			yards.append(_yard(core[0] + hx + HOME_HQ, core[1] + hy + HOME_HQ, side % 2 == 0, yards[0] if seats == 2 and p == 1 and not loose else {}))
		if yards.back().is_empty():      # the second of two does not have the first one's shape there
			yards = []
			continue
		# four corners are the easy way to be even: they come up often enough without being taken every time
		var corners := yards.filter(func(y): return y.sides.size() == 2).size()
		if (loose or seats == 2 or _even(yards)) and (corners < 4 or _chance(4)):
			break
		yards = []
	var together := seats > 2 and not loose and not yards.is_empty()
	if together:
		_even_sides(yards)
	for y in yards:
		var h := {}
		if not together:
			_shuffle(y.sides)
		if seats == 2 and not homes.is_empty() and not loose:
			h = _half_turned(homes[0], y)
		else:
			for k in y.sides.size():
				h = _with_natural(y.home, y.hq, y.nx, y.ny, y.sides, k)
				if not h.is_empty():
					break
		if h.is_empty():
			return false
		homes.append(h)
	return not yards.is_empty()


## With three or four homes a natural that looks to the middle lies open, and one behind the home is safe: drawn one by one
## they are seldom alike. So the sides are drawn together, among the sets in which every natural is about as far from the
## nearest enemy (six tiles), or else the most even set. The side drawn comes first in each yard's list.
func _even_sides(yards: Array) -> void:
	for y in yards:
		_shuffle(y.sides)
	var far := []            # per yard and side: the natural's straight way to the nearest enemy
	for p in seats:
		var a := []
		for side in yards[p].sides:
			var b: Array = yards[p].home
			var c := [b[0] + b[2] / 2 + [0, 1, 0, -1][side] * (b[2] / 2 + rim + 8), b[1] + b[3] / 2 + [-1, 0, 1, 0][side] * (b[3] / 2 + rim + 8)]
			var least := FAR
			for q in foes[p]:
				var dx := absi(c[0] - yards[q].hq[0])
				var dy := absi(c[1] - yards[q].hq[1])
				least = mini(least, maxi(dx, dy) * 10 + mini(dx, dy) * 4)
			a.append(least)
		far.append(a)
	var sets := [[]]
	for p in seats:
		var more := []
		for t in sets:
			for k in far[p].size():
				more.append(t + [k])
		sets = more
	var good := []
	var best := FAR
	for t in sets:
		var lo := FAR
		var hi := 0
		for p in seats:
			lo = mini(lo, far[p][t[p]])
			hi = maxi(hi, far[p][t[p]])
		var apart := maxi(hi - lo, 60)
		if apart < best:
			best = apart
			good = []
		if apart == best:
			good.append(t)
	if good.is_empty():
		return
	var pick: Array = _one_of(good)
	for p in seats:
		var side: int = yards[p].sides[pick[p]]
		yards[p].sides.erase(side)
		yards[p].sides.push_front(side)


## Straight across and round corners, before anything is built: is everybody about as far from the others?
func _even(yards: Array) -> bool:
	var all := []
	for p in seats:
		var a := []
		for q in seats:
			if q != p:
				var dx := absi(yards[p].hq[0] - yards[q].hq[0])
				var dy := absi(yards[p].hq[1] - yards[q].hq[1])
				a.append([maxi(dx, dy) * 10 + mini(dx, dy) * 4, 1 if _side(q) == _side(p) else 0])
		a.sort_custom(func(x, y): return x[0] < y[0] if x[1] == y[1] else x[1] < y[1])
		all.append(a)
	for k in seats - 1:
		var lo := FAR
		var hi := 0
		for p in seats:
			lo = mini(lo, all[p][k][0])
			hi = maxi(hi, all[p][k][0])
		if (hi - lo) * 100 > lo * 7:
			return false
	return true


## The yard of a home whose HQ should stand at (cx, cy) by one edge of the map: {home, hq, nx, ny, sides}. nx, ny: does
## its back corner lie to the right, at the bottom.
func _yard(cx: int, cy: int, horizontal: bool, like := {}) -> Dictionary:
	var w: int = _rr(21, 24) if like.is_empty() else like.home[2]
	var h: int = _rr(20, 23) if like.is_empty() else like.home[3]
	var lx: int = core[0]
	var ly: int = core[1]
	var rx: int = core[0] + core[2]      # the core's right and lower edge
	var by: int = core[1] + core[3]
	var nx := int(cx * 2 > lx + rx)
	var ny := int(cy * 2 > ly + by)
	var x0 := cx - HOME_HQ if nx == 0 else cx + HOME_HQ - w
	var y0 := cy - HOME_HQ if ny == 0 else cy + HOME_HQ - h
	# no useless strip between a home and the edge of the map: near a corner it goes into the corner
	if horizontal:
		if x0 < lx + 20:
			x0 = lx
			nx = 0
		elif x0 + w > rx - 20:
			x0 = rx - w
			nx = 1
		elif not like.is_empty():
			nx = 1 - like.nx
		elif _chance(50):
			nx = 1 - nx
		y0 = ly if ny == 0 else by - h
	else:
		if y0 < ly + 20:
			y0 = ly
			ny = 0
		elif y0 + h > by - 20:
			y0 = by - h
			ny = 1
		elif not like.is_empty():
			ny = 1 - like.ny
		elif _chance(50):
			ny = 1 - ny
		x0 = lx if nx == 0 else rx - w
	var sides := []          # 0 north, 1 east, 2 south, 3 west: the sides that are not the edge of the core
	if y0 > ly:
		sides.append(0)
	if x0 + w < rx:
		sides.append(1)
	if y0 + h < by:
		sides.append(2)
	if x0 > lx:
		sides.append(3)
	# the second of two is the first one turned by half: its back corner is the opposite one, the same sides of it look inward
	if not like.is_empty() and (nx == like.nx or ny == like.ny or sides.size() != like.sides.size() or like.sides.any(func(q): return not sides.has((q + 2) % 4))):
		return {}
	return {"home": [x0, y0, w, h], "nx": nx, "ny": ny, "sides": sides,
		"hq": [x0 + HOME_HQ if nx == 0 else x0 + w - HOME_HQ, y0 + HOME_HQ if ny == 0 else y0 + h - HOME_HQ]}


## A home in its yard, and beside it the natural in a yard of its own. Each has a gate to the outside, and there is a way
## between the two. {} when it does not fit.
func _with_natural(home: Array, hq: Array, nx: int, ny: int, sides: Array, si: int) -> Dictionary:
	var side: int = sides[si]
	var along := _rr(16, 18)
	var deep := _rr(15, 17)
	var nat := []
	# along the wall: from flush with one end of the home to flush with the other
	match side:
		0: nat = [home[0] + _rr(0, home[2] - along), home[1] - rim - deep, along, deep]
		1: nat = [home[0] + home[2] + rim, home[1] + _rr(0, home[3] - along), deep, along]
		2: nat = [home[0] + _rr(0, home[2] - along), home[1] + home[3] + rim, along, deep]
		3: nat = [home[0] - rim - deep, home[1] + _rr(0, home[3] - along), deep, along]
	# a strip too thin to be of use between the natural and the edge of the map belongs to the natural
	for a in 2:
		var end: int = core[a] + core[a + 2]
		if nat[a] - core[a] < 8 and nat[a] > core[a]:
			nat[a + 2] += nat[a] - core[a]
			nat[a] = core[a]
		if end - nat[a] - nat[a + 2] < 8 and end >= nat[a] + nat[a + 2]:
			nat[a + 2] = end - nat[a]
		if nat[a] < core[a] or nat[a] + nat[a + 2] > end or nat[a + 2] > 24:
			return {}
	for o in homes:
		if _meet(_grow(nat, 10), o.rect) or _meet(_grow(nat, 10), o.nat) or _meet(_grow(home, 10), o.rect) or _meet(_grow(home, 10), o.nat):
			return {}
	# the way between the two yards
	var iw := _rr(9, 11) if base == "court" else _rr(4, 6)
	var wide := 6 if loose else 0      # for the study of what a wide gate costs
	var door := _door(home, side, iw, nat)
	if door.is_empty():
		return {}
	# the home's own gate, on another side
	var others := sides.filter(func(q): return q != side)
	var gates: Array = []
	if not others.is_empty():
		var d := _door(home, others[0], _rr(4, 5 + wide), [])
		if d.is_empty():
			return {}
		gates.append(d)
	# the natural's gate, on a side that is neither the home's nor the edge of the map
	var nsides: Array = []
	for q in 4:
		if q == (side + 2) % 4:
			continue
		if (q == 0 and nat[1] > core[1]) or (q == 1 and nat[0] + nat[2] < core[0] + core[2]) or (q == 2 and nat[1] + nat[3] < core[1] + core[3]) or (q == 3 and nat[0] > core[0]):
			nsides.append(q)
	if nsides.is_empty():
		return {}
	_shuffle(nsides)
	var nd := []
	for q in nsides:
		nd = _door(nat, q, _rr(4, 6 + wide), [])
		if not nd.is_empty() and not _meet(_front(nd, 6), _grow(home, rim)) and _inside(_front(nd, 5)):
			break
		nd = []
	if nd.is_empty() or (not gates.is_empty() and _meet(_front(gates[0], 6), _grow(nat, rim))):
		return {}
	gates.append(nd)
	if base == "open":
		gates = []
		door = []
	_lay(home, nat, door, gates)
	return {"rect": home, "nat": nat, "nx": nx, "ny": ny, "swap": _rr(0, 1), "hq": hq, "door": door, "gates": gates}


## The second of two homes: the plan of the first, turned by half round the headquarters, with its natural, its walls and its gates.
## Brass counts for a depot within ten tiles, wall or not. So one start's workers dug at the natural from home, because a supply
## depot had come to stand on that side, minutes before the other's could, and it won (docs/generated-maps.md, "Series B").
## With the same plan the same places are free and the same brass is near. {} when it does not fit.
func _half_turned(one: Dictionary, y: Dictionary) -> Dictionary:
	var t := func(r: Array) -> Array:
		var out := [y.hq[0] + one.hq[0] - r[0] - r[2], y.hq[1] + one.hq[1] - r[1] - r[3], r[2], r[3]]
		return out + ([(int(r[4]) + 2) % 4] if r.size() > 4 else [])
	var nat: Array = t.call(one.nat)
	for a in 2:                # inside the map, and no useless strip beside it
		var before: int = nat[a] - core[a]
		var after: int = core[a] + core[a + 2] - nat[a] - nat[a + 2]
		if before < 0 or after < 0 or (before > 0 and before < 8) or (after > 0 and after < 8):
			return {}
	for r in [y.home, nat]:
		if _meet(_grow(r, 10), one.rect) or _meet(_grow(r, 10), one.nat):
			return {}
	var gates: Array = one.gates.map(t)
	for d in gates:
		if not _inside(_front(d, 5)):
			return {}
	var door: Array = [] if one.door.is_empty() else t.call(one.door)
	_lay(y.home, nat, door, gates)
	return {"rect": y.home, "nat": nat, "nx": y.nx, "ny": y.ny, "swap": one.swap, "hq": y.hq, "door": door, "gates": gates}


## Walls round a home and its natural, then the ways through.
func _lay(home: Array, nat: Array, door: Array, gates: Array) -> void:
	# without walls the first depots and factories stand among the houses next door: as much room there for one as for the other
	keep.append(_grow(home, OPEN_YARD if base == "open" and seats == 2 and not loose else rim))
	keep.append(_grow(nat, rim))
	if base == "open":
		return
	_ring(home)
	_ring(nat)
	_paint(home, 0)
	_paint(nat, 0)
	for d in gates + [door]:
		_paint(d, 0)
	for d in gates:
		keep.append(_front(d, 6))


func _ring(r: Array) -> void:
	var o := _grow(r, rim)
	for y in range(maxi(0, o[1]), mini(H, o[1] + o[3])):
		for x in range(maxi(0, o[0]), mini(W, o[0] + o[2])):
			if (x < r[0] or y < r[1] or x >= r[0] + r[2] or y >= r[1] + r[3]) and g[_at(x, y)] == 0:
				g[_at(x, y)] = 2 if base == "moat" else 1
				wall[_at(x, y)] = 0 if base == "moat" else 1


## An opening n wide in the rim on one side of a yard: [x, y, w, h, side]. `onto`: a yard it has to lead into.
func _door(r: Array, side: int, n: int, onto: Array) -> Array:
	var lo: int = r[0] if side % 2 == 0 else r[1]
	var hi: int = lo + (r[2] if side % 2 == 0 else r[3])
	if not onto.is_empty():
		lo = maxi(lo, onto[0] if side % 2 == 0 else onto[1])
		hi = mini(hi, onto[0] + onto[2] if side % 2 == 0 else onto[1] + onto[3])
	lo += 2
	hi -= 2 + n
	if hi < lo:
		return []
	var a := _rr(lo, hi)
	match side:
		0: return [a, r[1] - rim, n, rim, 0]
		1: return [r[0] + r[2], a, rim, n, 1]
		2: return [a, r[1] + r[3], n, rim, 2]
	return [r[0] - rim, a, rim, n, 3]


## The ground before a gate, `n` deep.
static func _front(d: Array, n: int) -> Array:
	match int(d[4]):
		0: return [d[0] - 1, d[1] - n, d[2] + 2, n]
		1: return [d[0] + d[2], d[1] - 1, n, d[3] + 2]
		2: return [d[0] - 1, d[1] + d[3], d[2] + 2, n]
	return [d[0] - n, d[1] - 1, n, d[3] + 2]


# ---------------------------------------------------------------- streets, blocks and water

const WARDS := {          # kind: [largest block, share built up in percent]
	"homes": [6, 88], "works": [9, 74], "market": [5, 62], "yard": [9, 26], "harbor": [8, 66]}
const WARD_MIX := {"square": ["homes", "homes", "market"], "railway": ["works", "works", "homes"], "harbour": ["harbor", "works", "homes"],
	"avenue": ["homes"], "basin": ["works", "harbor", "homes"], "river": ["homes", "works", "yard"],
	"canals": ["harbor", "homes", "works", "yard"], "oldtown": ["homes"], "common": ["yard"]}
const STREET := {"square": [5, 4, 4, 3], "railway": [6, 5, 4, 4], "harbour": [5, 5, 4, 3], "avenue": [5, 5, 4, 3], "basin": [5, 5, 4, 3], "river": [5, 5, 4, 4],
	"canals": [5, 5, 4, 3], "oldtown": [4, 3, 3, 3], "common": [7, 6, 6, 5]}
## What stands round the homes, by what the map is about; the same for every seat.
const BASES := {"square": ["walled", "open", "court"], "railway": ["walled", "court"], "harbour": ["walled", "court", "moat"], "avenue": ["open", "walled", "court"],
	"basin": ["walled", "moat", "open"], "river": ["walled", "open", "court"], "canals": ["moat", "moat", "walled"], "oldtown": ["open", "open", "walled"], "common": ["walled", "moat", "court"]}
const LANDMARKS := {"clock": [4, 4], "gasholder": [6, 6], "station": [8, 5], "crane": [4, 4]}

## Cuts the ground in two by a street (or, high up in a city of canals, by water with a quay on both sides), and the
## halves again. What is left is a plot: built up, or a square.
func _cut(r: Array, level: int, ward: String) -> void:
	if ward == "" and (r[2] <= 40 and r[3] <= 40):
		var mix: Array = WARD_MIX[character]
		ward = mix[_next() % mix.size()]
		var rest := r
		for f in wards:
			if f.has("first"):           # the great thing of the map has its own ground
				rest = _less(rest, f.rect)
				if rest.is_empty():
					break
		if not rest.is_empty():
			wards.append({"kind": ward, "rect": rest})
	var most: int = 12 if ward == "" else WARDS[ward][0]
	if r[2] <= most and r[3] <= most:
		if r[2] >= 2 and r[3] >= 2:
			blocks.append([r, ward])
		return
	var tall: bool = r[3] > r[2] if absi(r[2] - r[3]) * 4 > r[2] + r[3] or r[2] <= most or r[3] <= most else _chance(50)
	var whole: int = r[3] if tall else r[2]
	var w: int = STREET[character][mini(level / 2, 3)]
	var wet := character == "canals" and level < (3 if seats == 2 else 2) and whole >= 44
	if character == "oldtown" and level > 3 and _chance(24):       # an alley that leads nowhere
		var part := _rr(3, maxi(3, (r[2] if tall else r[3]) - 4))
		alleys.append([r, tall, part, _chance(50)])
	if wet:
		w = 3 + 4 + 3
	var room := whole - w
	if room < 6:          # two halves of less than three tiles would be sheds, not houses
		blocks.append([r, ward])
		return
	var a := clampi(room * _rr(36, 64) / 100, 3, room - 3)
	if not alleys.is_empty() and alleys[-1].size() == 4 and alleys[-1][0] == r:
		var l: Array = alleys.pop_back()
		var n: int = l[2]
		alleys.append([[r[0] + (r[2] - n if l[3] else 0), r[1] + a, n, w] if tall else [r[0] + a, r[1] + (r[3] - n if l[3] else 0), w, n]])
	if not wet and level < 3 and (r[2] * 10 >= W * 6 if tall else r[3] * 10 >= H * 6):
		rails["y" if tall else "x"].append((r[1] if tall else r[0]) + a + w / 2)
	if wet:
		var c := [r[0], r[1] + a + 3, r[2], 4] if tall else [r[0] + a + 3, r[1], 4, r[3]]
		_canal(c, tall)
	if tall:
		_cut([r[0], r[1], r[2], a], level + 1, ward)
		_cut([r[0], r[1] + a + w, r[2], whole - a - w], level + 1, ward)
	else:
		_cut([r[0], r[1], a, r[3]], level + 1, ward)
		_cut([r[0] + a + w, r[1], whole - a - w, r[3]], level + 1, ward)


## Water four wide with bridges, every 16 to 26 tiles one; for more than two players every 10 to 17.
func _canal(c: Array, flat: bool) -> void:
	var whole: int = c[2] if flat else c[3]
	var at := _rr(3, 12)
	var a := 0
	while a < whole:
		var b := mini(at, whole)
		var piece := [c[0] + a, c[1], b - a, c[3]] if flat else [c[0], c[1] + a, c[2], b - a]
		_water(piece)
		a = at + _rr(4, 6)
		at = a + (_rr(12, 20) if seats == 2 else _rr(6, 11))      # with more homes than two a detour is seldom the same for all


## Water where nothing else is: it ends at the walls of a home and leaves the ground before the gates dry.
func _water(r: Array) -> void:
	for y in range(maxi(0, r[1]), mini(H, r[1] + r[3])):
		for x in range(maxi(0, r[0]), mini(W, r[0] + r[2])):
			var one := [x, y, 1, 1]
			var dry := false
			for k in keep:
				if _meet(k, one):
					dry = true
					break
			if not dry:
				g[_at(x, y)] = 2


func _build() -> void:
	var houses := []
	for l in alleys:
		if l.size() == 1:
			blocks.append([l[0], "alley"])
	for b in blocks:
		var r: Array = b[0]
		if b[1] != "alley" and not _chance(WARDS[b[1]][1]):
			continue
		# a block next to something that must stay free gives way on that side, or goes
		for k in keep:
			r = _less(r, _grow(k, 3))
			if r.is_empty():
				break
		if r.is_empty():
			continue
		var whole := true
		for y in range(r[1], r[1] + r[3]):
			for x in range(r[0], r[0] + r[2]):
				if free[_at(x, y)] == 0:
					g[_at(x, y)] = 1
				else:
					whole = false
		if whole and b[1] != "alley":
			houses.append(r)
	_drop_thin([0, 0, W, H])
	_shuffle(houses)
	var kinds := _shuffle(LANDMARKS.keys())
	for n in _rr(1, 3):
		for h in houses:
			var sz: Array = LANDMARKS[kinds[n]]
			if h[2] < sz[0] or h[3] < sz[1] or marks.any(func(m): return _meet(_grow(m.rect, 24), h)):
				continue
			# it stands in a square of its own: what the block had besides is opened
			var at := [h[0] + (h[2] - sz[0]) / 2, h[1] + (h[3] - sz[1]) / 2, sz[0], sz[1]]
			for ax in 2:                 # by the edge of the map it leans on it: no strip nobody can use
				if at[ax] < 3:
					at[ax] = 0
				elif [W, H][ax] - at[ax] - at[ax + 2] < 3:
					at[ax] = [W, H][ax] - at[ax + 2]
			_paint(h, 0)
			_paint(at, 1)
			keep.append(at)
			marks.append({"kind": kinds[n], "rect": at})
			break


## Rect r without the part that meets k: the largest straight cut of what is left, or [] when less than 2 x 3 remains.
static func _less(r: Array, k: Array) -> Array:
	if not _meet(r, k):
		return r
	var best := []
	for c in [[r[0], r[1], k[0] - r[0], r[3]], [k[0] + k[2], r[1], r[0] + r[2] - k[0] - k[2], r[3]],
			[r[0], r[1], r[2], k[1] - r[1]], [r[0], k[1] + k[3], r[2], r[1] + r[3] - k[1] - k[3]]]:
		if c[2] >= 2 and c[3] >= 2 and c[2] * c[3] >= 6 and (best.is_empty() or c[2] * c[3] > best[2] * best[3]):
			best = c
	return best


## What was built and is left thinner than two tiles goes.
func _drop_thin(r: Array) -> void:
	for y in range(maxi(0, r[1]), mini(H, r[1] + r[3])):
		for x in range(maxi(0, r[0]), mini(W, r[0] + r[2])):
			var t := _at(x, y)
			if g[t] != 1 and g[t] != 2:
				continue
			var thick := false
			for u in [t, t - 1, t - S, t - S - 1]:
				if g[u] in [1, 2] and g[u + 1] in [1, 2] and g[u + S] in [1, 2] and g[u + S + 1] in [1, 2]:
					thick = true
					break
			if not thick:
				g[t] = 0


# ---------------------------------------------------------------- the one large thing

## Water at (x, y), unless a home or the ground before its gate is there.
func _wet(x: int, y: int) -> void:
	if x < 0 or y < 0 or x >= W or y >= H or g[_at(x, y)] != 0:
		return
	for k in keep:
		if x >= k[0] and y >= k[1] and x < k[0] + k[2] and y < k[1] + k[3]:
			return
	g[_at(x, y)] = 2


func _keep_open(r: Array) -> void:
	for y in range(maxi(0, r[1]), mini(H, r[1] + r[3])):
		for x in range(maxi(0, r[0]), mini(W, r[0] + r[2])):
			free[_at(x, y)] = 1


## Houses or walls where no home is.
func _put(r: Array) -> void:
	for k in keep:
		if _meet(_grow(k, 3), r):
			r = _less(r, _grow(k, 3))
			if r.is_empty():
				return
	_paint(r, 1)


func _mark(kind: String, x: int, y: int) -> void:
	var r := [x, y, LANDMARKS[kind][0], LANDMARKS[kind][1]]
	if _inside(r, 3) and not keep.any(func(k): return _meet(_grow(k, 3), r)):
		_paint(r, 1)
		keep.append(r)
		marks.append({"kind": kind, "rect": r})


## The harbour takes one side of the map, before anything else: water with piers, twelve wide and as long as it is deep.
func _shore() -> void:
	var side := _rr(0, 3)
	var deep := _rr(15, 18)
	var flat := side % 2 == 0          # along the top or the bottom
	var along := W if flat else H
	match side:
		0: land = [0, deep, W, H - deep]
		1: land = [0, 0, W - deep, H]
		2: land = [0, 0, W, H - deep]
		3: land = [deep, 0, W - deep, H]
	var sea := [[0, 0, W, deep], [W - deep, 0, deep, H], [0, H - deep, W, deep], [0, 0, deep, H]][side] as Array
	_paint(sea, 2)
	var n := maxi(2, along / 34)
	for k in n:
		var a := along * (2 * k + 1) / (2 * n) - 6 + _rr(-4, 4)
		var long := deep - _rr(2, 3)
		var p := [[a, deep - long, 13, long], [W - deep, a, long, 13], [a, H - deep, 13, long], [deep - long, a, long, 13]][side] as Array
		_paint(p, 0)
		_keep_open(p)
		piers.append(p)
	var quay := [[0, deep, W, 5], [W - deep - 5, 0, 5, H], [0, H - deep - 5, W, 5], [deep, 0, 5, H]][side] as Array
	_keep_open(quay)
	wards.append({"kind": "harbor", "rect": sea, "first": true})


func _feature() -> bool:
	var cx := W / 2 + _rr(-W / 14, W / 14)
	var cy := H / 2 + _rr(-H / 14, H / 14)
	match character:
		"square": _square(cx, cy)
		"railway": _railway()
		"avenue": _avenue(cx, cy)
		"basin": return _basin(cx, cy)
		"river": _river()
		"common": _ponds()
		"harbour":
			for p in piers:
				if _chance(60):          # a crane at the foot of the pier
					var foot: Array = [clampi(p[0] + 4, land[0] + 8, land[0] + land[2] - 12), clampi(p[1] + 4, land[1] + 8, land[1] + land[3] - 12)]
					_mark("crane", foot[0], foot[1])
	return true


## A great open square with a landmark in the middle and a few market halls round it.
func _square(cx: int, cy: int) -> void:
	var w := W * _rr(34, 44) / 100
	var h := H * _rr(34, 44) / 100
	var r := [cx - w / 2, cy - h / 2, w, h]
	_keep_open(r)
	wards.append({"kind": "market", "rect": r, "first": true})
	_mark(_one_of(["clock", "gasholder"]), cx - 2, cy - 2)
	for k in [[-1, -1], [1, -1], [-1, 1], [1, 1]]:
		if _chance(70):
			_put([cx + k[0] * w / 4 - 3, cy + k[1] * h / 4 - 1, 6, 3] if w >= h else [cx + k[0] * w / 4 - 1, cy + k[1] * h / 4 - 3, 3, 6])


## Ways between the homes: does the line from side to side run left to right?
func _apart_in_x() -> bool:
	var a: Dictionary = homes[0]
	var b: Dictionary = homes[seats / 2]
	if teams:
		return absi(homes[0].hq[0] + homes[1].hq[0] - homes[2].hq[0] - homes[3].hq[0]) >= absi(homes[0].hq[1] + homes[1].hq[1] - homes[2].hq[1] - homes[3].hq[1])
	return absi(a.hq[0] - b.hq[0]) >= absi(a.hq[1] - b.hq[1])


## A rail yard right across the map: two embankments, and between them long lanes along rows of trains. One gets through
## at a few crossings, and those of one embankment do not lie opposite those of the other.
func _railway() -> void:
	var up := _apart_in_x()            # the tracks run top to bottom, between the homes
	var across := W if up else H
	var along := H if up else W
	var at := across / 2 - 10 + _rr(-across / 12, across / 12)
	var box := func(a: int, b: int, w: int, l: int) -> Array: return [at + a, b, w, l] if up else [b, at + a, l, w]
	_keep_open(box.call(-4, 0, 28, along))
	wards.append({"kind": "yard", "rect": box.call(0, 0, 20, along), "first": true})
	for side in 2:
		var b := _rr(8, 16) + side * 13
		var a := 0
		while a < along:
			var to := mini(b, along)
			if to - a >= 3:
				_put(box.call(side * 18, a, 2, to - a))
			a = b + 7
			b = a + (_rr(20, 30) if seats == 2 else _rr(9, 15))
	for row in 2:
		var b := _rr(2, 9)
		while b < along - 8:
			var l := _rr(11, 19)
			_put(box.call(6 + row * 6, b, 2, mini(l, along - b)))
			b += l + _rr(5, 7)
	for a in [3, 10, 16]:
		rails["x" if up else "y"].append(at + a)
	_mark("station", (at - 13 if up else along / 2), (along / 2 if up else at - 10))


## Wide avenues across the grid at a slant. They meet in a round place with a landmark.
func _avenue(cx: int, cy: int) -> void:
	var slants := _shuffle([[1, 1], [1, -1], [2, 1], [1, 2], [2, -1], [1, -2]])
	var half := _rr(4, 5)
	var many := 2 if _chance(75) else 1
	var place := _rr(10, 12)
	places.append([cx, cy, place])
	for k in many:
		avenues.append([cx, cy, slants[k][0], slants[k][1], half])
	for y in H:
		for x in W:
			var t := _at(x, y)
			if (x - cx) * (x - cx) + (y - cy) * (y - cy) <= place * place:
				free[t] = 1
			for k in many:
				var d: int = slants[k][1] * (x - cx) - slants[k][0] * (y - cy)
				if d * d <= half * half * (slants[k][0] * slants[k][0] + slants[k][1] * slants[k][1]):
					free[t] = 1
	_mark("clock", cx - 2, cy - 2)


## A round basin in the middle. Either everybody goes round it, or bridges lead to an island.
func _basin(cx: int, cy: int) -> bool:
	var round_it := seats > 2 and not teams      # round a basin that lies aside, or by two or three bridges, their walks are never even
	if round_it:
		cx = W / 2 + _rr(-2, 2)
		cy = H / 2 + _rr(-2, 2)
	var a := W * _rr(17, 22) / 100
	var b := H * _rr(17, 22) / 100
	for k in keep:           # it keeps clear of the homes, round as it is
		var dx: int = maxi(0, maxi(k[0] - cx, cx - k[0] - k[2]))
		var dy: int = maxi(0, maxi(k[1] - cy, cy - k[1] - k[3]))
		while mini(a, b) > 0 and dx * dx * (b + 4) * (b + 4) + dy * dy * (a + 4) * (a + 4) <= (a + 4) * (a + 4) * (b + 4) * (b + 4):
			a -= 1
			b -= 1
	if mini(a, b) < 9:
		return false
	var isle := mini(a, b) >= 17 and _chance(55)
	var ways := _shuffle([[1, 0], [-1, 0], [0, 1], [0, -1]])
	var n := 4 if round_it else _rr(2, 3)
	for y in range(cy - b - 6, cy + b + 7):
		for x in range(cx - a - 6, cx + a + 7):
			if x < 0 or y < 0 or x >= W or y >= H:
				continue
			var dx := x - cx
			var dy := y - cy
			if dx * dx * (b + 5) * (b + 5) + dy * dy * (a + 5) * (a + 5) <= (a + 5) * (a + 5) * (b + 5) * (b + 5):
				free[_at(x, y)] = 1
			if dx * dx * b * b + dy * dy * a * a > a * a * b * b:
				continue
			if isle:
				if dx * dx * (b - 7) * (b - 7) + dy * dy * (a - 7) * (a - 7) <= (a - 7) * (a - 7) * (b - 7) * (b - 7):
					continue
				var bridge := false
				for k in n:
					var w: Array = ways[k]
					if (absi(dy) <= 2 and dx * w[0] > 0) if w[1] == 0 else (absi(dx) <= 2 and dy * w[1] > 0):
						bridge = true
				if bridge:
					continue
			_wet(x, y)
	wards.append({"kind": "harbor", "rect": [cx - a, cy - b, 2 * a, 2 * b], "first": true})
	return true


## A river between the sides, winding, with three bridges; with more than two players five.
func _river() -> void:
	var up := _apart_in_x()
	var across := W if up else H
	var along := H if up else W
	var mid := across / 2 + _rr(-across / 14, across / 14)
	var bends := []
	var a := -2
	while a < along + 30:
		bends.append([a, clampi(mid + _rr(-across / 9, across / 9), across * 3 / 10, across * 7 / 10)])
		a += _rr(16, 26)
	var bridges := []
	var n := (3 if seats == 2 else 5) if along >= 90 else 2
	for k in n:
		bridges.append([along * (2 * k + 1) / (2 * n) + _rr(-along / 16, along / 16), _rr(5, 7)])
	var i := 0
	for b in along:
		while bends[i + 1][0] <= b:
			i += 1
		var c: int = bends[i][1] + (bends[i + 1][1] - bends[i][1]) * (b - bends[i][0]) / (bends[i + 1][0] - bends[i][0])
		var dry: bool = bridges.any(func(q): return b >= q[0] and b < q[0] + q[1])
		for d in range(-7, 8):
			var x := c + d if up else b
			var y := b if up else c + d
			if x < 0 or y < 0 or x >= W or y >= H:
				continue
			free[_at(x, y)] = 1
			if absi(d) <= 3 and not dry:
				_wet(x, y)


## Open ground with ponds.
func _ponds() -> void:
	for k in _rr(4, 6) * W * H / 10000:
		var cx := _rr(10, W - 11)
		var cy := _rr(10, H - 11)
		var a := _rr(4, 9)
		var b := _rr(4, 8)
		if keep.any(func(q): return _meet(_grow(q, 5), [cx - a, cy - b, 2 * a + 1, 2 * b + 1])):
			continue
		for y in range(cy - b - 4, cy + b + 5):
			for x in range(cx - a - 4, cx + a + 5):
				if x < 0 or y < 0 or x >= W or y >= H:
					continue
				free[_at(x, y)] = 1
				if (x - cx) * (x - cx) * b * b + (y - cy) * (y - cy) * a * a <= a * a * b * b:
					_wet(x, y)


# ---------------------------------------------------------------- walking

## How far every tile is from the tiles of rect r, on foot, in tenths of a tile (10 straight, 14 across, no cutting of
## corners: as game/sim/pathfinder.gd walks). The rect itself may be blocked.
func _walk(r: Array) -> PackedInt32Array:
	var dist := PackedInt32Array()
	dist.resize(g.size())
	dist.fill(FAR)
	var bk: Array = []
	for i in 16:
		bk.append(PackedInt32Array())
	for y in range(r[1], r[1] + r[3]):
		for x in range(r[0], r[0] + r[2]):
			dist[_at(x, y)] = 0
			bk[0].append(_at(x, y))
	var d := 0
	var idle := 0
	var st := S
	while idle < 16:
		var cur: PackedInt32Array = bk[d & 15]
		if cur.is_empty():
			idle += 1
			d += 1
			continue
		idle = 0
		bk[d & 15] = PackedInt32Array()
		var b10: PackedInt32Array = bk[(d + 10) & 15]
		var b14: PackedInt32Array = bk[(d + 14) & 15]
		var d1 := d + 10
		var d2 := d + 14
		for t in cur:
			if dist[t] != d:
				continue
			var n := g[t - st] == 0
			var s := g[t + st] == 0
			var e := g[t + 1] == 0
			var w := g[t - 1] == 0
			if n and dist[t - st] > d1:
				dist[t - st] = d1
				b10.append(t - st)
			if s and dist[t + st] > d1:
				dist[t + st] = d1
				b10.append(t + st)
			if e:
				if dist[t + 1] > d1:
					dist[t + 1] = d1
					b10.append(t + 1)
				if n and g[t - st + 1] == 0 and dist[t - st + 1] > d2:
					dist[t - st + 1] = d2
					b14.append(t - st + 1)
				if s and g[t + st + 1] == 0 and dist[t + st + 1] > d2:
					dist[t + st + 1] = d2
					b14.append(t + st + 1)
			if w:
				if dist[t - 1] > d1:
					dist[t - 1] = d1
					b10.append(t - 1)
				if n and g[t - st - 1] == 0 and dist[t - st - 1] > d2:
					dist[t - st - 1] = d2
					b14.append(t - st - 1)
				if s and g[t + st - 1] == 0 and dist[t + st - 1] > d2:
					dist[t + st - 1] = d2
					b14.append(t + st - 1)
		bk[(d + 10) & 15] = b10
		bk[(d + 14) & 15] = b14
		d += 1
	return dist


func _fields() -> void:
	fields = []
	for h in homes:
		fields.append(_walk([h.hq[0] - 2, h.hq[1] - 2, 4, 4]))


## Walk from seat p's HQ to the nearest open tile round a rect.
func _to(p: int, r: Array) -> int:
	var f: PackedInt32Array = fields[p]
	var best := FAR
	for y in range(r[1] - 1, r[1] + r[3] + 1):
		for x in range(r[0] - 1, r[0] + r[2] + 1):
			if x >= 0 and y >= 0 and x < W and y < H and g[_at(x, y)] == 0:
				best = mini(best, f[_at(x, y)])
	return best


func _side(p: int) -> int:
	return p / 2 if teams else p


func _foes(p: int) -> Array:
	return foes[p]


## Walks between homes: for every seat the way to each of the others, nearest enemy first, then the ally.
func _walks() -> Array:
	var out := []
	for p in seats:
		var a := []
		for q in _foes(p):
			a.append(_to(p, [homes[q].hq[0] - 2, homes[q].hq[1] - 2, 4, 4]))
		a.sort()
		if teams:
			var ally := p ^ 1
			a.append(_to(p, [homes[ally].hq[0] - 2, homes[ally].hq[1] - 2, 4, 4]))
		out.append(a)
	return out


func _uneven_walks() -> bool:
	if seats == 2:
		return false
	var w := _walks()
	for k in w[0].size():
		var lo := FAR
		var hi := 0
		for p in seats:
			lo = mini(lo, w[p][k])
			hi = maxi(hi, w[p][k])
		if (hi - lo) * 100 > lo * 12:
			return true
	return false


# ---------------------------------------------------------------- brass fields and masts

## Offset (x, y) of a one-tile thing beside a 3 x 3 footprint, turned one of eight ways.
static func _turned(o: Array, way: int) -> Array:
	var x: int = o[0]
	var y: int = o[1]
	if way & 1:
		var t := x
		x = y
		y = t
	return [2 - x if way & 2 else x, 2 - y if way & 4 else y]


## The ground a field needs: depot, nodes and a free ring round them.
static func _plot(x: int, y: int, way: int) -> Array:
	return [x - (3 if way & 2 else 5), y - (3 if way & 4 else 5), 11, 11]


func _add_site(kind: String, p: int, x: int, y: int, way: int, arc: int) -> void:
	var nodes := []
	for k in FIELDS[kind][0]:
		var o := _turned(ARCS[arc][(k + 1) % 4 if FIELDS[kind][0] < 4 else k], way)
		nodes.append([x + o[0], y + o[1]])
	sites.append([kind, p, x, y, nodes])


func _place_fields() -> String:
	for p in seats:
		var h: Dictionary = homes[p]
		var r: Array = h.rect
		var hx := func(u: int, n: int) -> int: return r[0] + u if h.nx == 0 else r[0] + r[2] - n - u
		var hy := func(v: int, n: int) -> int: return r[1] + v if h.ny == 0 else r[1] + r[3] - n - v
		var nodes := []
		for o in HOME_NODES:
			nodes.append([hx.call(o[0], 1), hy.call(o[1], 1)])
		sites.append(["home", p, hx.call(HOME_SITE[0], 3), hy.call(HOME_SITE[1], 3), nodes])
	if not _naturals():
		return "a natural does not fit"
	if not loose:                 # what will not change any more is looked at before the dear part
		var out_there := []
		for p in seats:
			var st: Array = sites[seats + p]
			var e := FAR
			for q in _foes(p):
				e = mini(e, _to(q, [st[2], st[3], 3, 3]))
			out_there.append(e)
		if _apart(out_there) > _limit("risk_natural"):
			return "unfair: risk_natural"
		if seats == 2 and _apart([_raid(0), _raid(1)]) > 2 * LIMITS_2.raid:      # streets may still move the way in a little
			return "one home's workers stand nearer to the way in"
	var big: int = SIZES.find(size)
	var apart := FAR             # the shortest way between two enemies
	for w in _walks():
		apart = mini(apart, w[0])
	# [kind, shortest and longest walk from home, least and most the enemy's walk is of ours in percent, how unlike two
	# seats' may be, and how much longer or shorter one's walk may be than the one they are chosen after]
	var want := [["third", 200, 300, 140, 900, 12, 4], ["third", 260, 400, 125, 600, 25, 12], ["centre", 280, maxi(560, apart * 7 / 10), 100, 150, 40, 16]]
	if big >= 2:
		want.insert(2, ["third", 330, 600, 115, 600, 45, 20])
		want.append(["remote", 420, maxi(900, apart * 8 / 10), 100, 900, 80, 90])
	if big >= 3:
		want.append(["remote", 420, maxi(1100, apart), 100, 900, 100, 110])
	for w in want:
		if not _pick(w):
			return "no even set of %s fields" % w[0]
	for s in sites:
		if not s[0] in ["home", "natural"]:
			_clear(s)
	for s in sites:
		for n in s[4]:
			g[_at(n[0], n[1])] = 4
	return ""


## The natural's depot and nodes: anywhere in its yard with the ways through it left free, about the same walk for every seat.
func _naturals() -> bool:
	var lists := []
	var least := 0                # a walk every seat can have lies between these two
	var most := FAR
	for p in seats:
		var h: Dictionary = homes[p]
		var r: Array = h.nat
		var home_nodes: Array = sites[p][4]
		var l := []
		var near := FAR
		var far := 0
		for y in range(r[1] + 3, r[1] + r[3] - 5):
			for x in range(r[0] + 3, r[0] + r[2] - 5):
				var clear := true
				for n in home_nodes:
					var ax: int = 2 * (n[0] - x) - 2
					var ay: int = 2 * (n[1] - y) - 2
					if ax * ax + ay * ay < 21 * 21:     # a depot counts brass within ten tiles as its own, wall or not
						clear = false
						break
				if not clear:
					continue
				var walk := -1
				for way in 8:
					var arc := (x + y + way) & 1
					var ok := true
					for o in ARCS[arc]:
						var t := _turned(o, way)
						var one := [x + t[0] - 1, y + t[1] - 1, 3, 3]
						if one[0] < r[0] or one[1] < r[1] or one[0] + 3 > r[0] + r[2] or one[1] + 3 > r[1] + r[3]:
							ok = false
							break
						for d in h.gates + ([h.door] if not h.door.is_empty() else []):
							if _meet(_grow(d, 2), one):
								ok = false
					if not ok:
						continue
					if walk < 0:
						walk = _to(p, [x, y, 3, 3])
					l.append([walk, x, y, way, arc])
					near = mini(near, walk)
					far = maxi(far, walk)
		if l.is_empty():
			return false
		lists.append(l)
		least = maxi(least, near)
		most = mini(most, far)
	var goal := clampi(_rr(118, 150), mini(least, most), most)
	for p in seats:
		if seats == 2 and p == 1 and not loose:      # as in the first one's yard, turned with it
			var one: Array = sites.back()
			var mx: int = homes[0].hq[0] + homes[1].hq[0]
			var my: int = homes[0].hq[1] + homes[1].hq[1]
			sites.append(["natural", p, mx - one[2] - 3, my - one[3] - 3, one[4].map(func(n): return [mx - n[0] - 1, my - n[1] - 1])])
			break
		if loose:
			goal = _rr(100, 210)
		var best := []
		var bs := FAR
		for o in lists[p]:
			var sc := absi(o[0] - goal) * 8 + _next() % 60
			if sc < bs:
				bs = sc
				best = o
		_add_site("natural", p, best[1], best[2], best[3], best[4])
	return true


## One field for every seat, chosen together: each about as far from its own home and from its enemies as the others'.
func _pick(w: Array) -> bool:
	# how much water lies above and to the left of each tile, so that a plot is looked at in four steps
	var wet := PackedInt32Array()
	wet.resize(g.size())
	for y in H + 1:
		var run := 0
		for x in range(1, S):
			var t := y * S + x
			run += 1 if g[t] == 2 else 0
			wet[t] = run + (wet[t - S] if y > 0 else 0)
	var lists: Array = []
	var step := 2 if size in ["small", "medium"] else 3
	for p in seats:
		var l := []
		for y in range(5, H - 7, step):
			for x in range(5, W - 7, step):
				var o := _field_at(p, x, y, w, wet, -1)
				if not o.is_empty():
					l.append(o)
		if l.is_empty():
			return false
		lists.append(l)
	var on_piers := false
	if w[0] in ["centre", "remote"] and not piers.is_empty():       # out on the water, if everybody can have one there
		var out := lists.map(func(l): return l.filter(func(o): return piers.any(func(q): return _meet(q, [o[2], o[3], 3, 3]))))
		if out.all(func(l): return not l.is_empty()):
			lists = out
			on_piers = true
	if seats == 2 and not loose and not on_piers:
		return _pick_turned(w, wet, lists[0])
	var best := []
	var bs := FAR
	for trial in 60:
		var first := trial % seats
		var goal: Array = lists[first][_next() % lists[first].size()]
		var set_ := []
		var worst := 0
		for k in seats:
			var p := (first + k) % seats
			var c := []
			var cs := FAR
			if loose:
				for go in 20:
					var o: Array = lists[p][_next() % lists[p].size()] if k > 0 else goal
					if not set_.any(func(q): return (q[2] - o[2]) * (q[2] - o[2]) + (q[3] - o[3]) * (q[3] - o[3]) < 256):
						c = o
						cs = 0
						break
			else:
				for o in lists[p]:
					if absi(o[0] - goal[0]) > w[6]:
						continue
					var s: int = absi(o[0] - goal[0]) * 2 + absi(o[1] - goal[1])
					if s < cs and not set_.any(func(q): return (q[2] - o[2]) * (q[2] - o[2]) + (q[3] - o[3]) * (q[3] - o[3]) < 256):
						cs = s
						c = o
			if c.is_empty():
				worst = FAR
				break
			worst = maxi(worst, cs)
			c = c.duplicate()
			c.append(p)
			set_.append(c)
		if worst < bs:
			bs = worst
			best = set_
		if worst <= 10 and trial > 8 or loose and worst == 0:
			break
	if best.is_empty() or (not loose and bs > (3 if seats < 4 else 4) * w[5]):
		return false
	best.sort_custom(func(a, b): return a[5] < b[5])
	var arc := _rr(0, 1)
	for c in best:
		_add_site(w[0], c[5], c[2], c[3], c[4], arc)
	return true


## [walk from home, the nearest enemy's walk, x, y, way] of seat p's field of this kind with its depot at (x, y), turned the first way that
## fits or the one asked for; [] when it cannot lie there.
func _field_at(p: int, x: int, y: int, w: Array, wet: PackedInt32Array, turned: int) -> Array:
	var t := _at(x + 1, y + 1)
	var d: int = fields[p][t]
	if d < w[1] or d > w[2] or g[t] != 0:
		return []
	var e := FAR
	for q in _foes(p):
		e = mini(e, fields[q][t])
	if e * 100 < d * w[3] or e * 100 > d * w[4] or not _nearest_straight(p, x, y, 0 if w[0] == "centre" else 2) or _crowded(x, y):
		return []
	for k in 8:
		var v: int = (x * 7 + y * 13 + p + k * 3) & 7
		if turned >= 0 and v != turned:
			continue
		var plot := _plot(x, y, v)
		if not _inside(plot) or (seats == 2 and not loose and _from_home(p, x, y, v) < HOME_REACH):
			continue
		var a := _at(plot[0] - 1, plot[1] - 1)
		var b := _at(plot[0] + 10, plot[1] + 10)
		var c := _at(plot[0] - 1, plot[1] + 10)
		var d2 := _at(plot[0] + 10, plot[1] - 1)
		if wet[b] - wet[c] - wet[d2] + wet[a] == 0 and not _taken(plot):
			return [d, e, x, y, v]
	return []


## Two starts: the second one's field lies from its home as the first one's does, turned by half. Brass has to be found first, and with
## walks alike but in other directions one start found its third field sooner (docs/generated-maps.md, "Series C"). The streets there
## are still each one's own, so the walks are compared as before.
func _pick_turned(w: Array, wet: PackedInt32Array, l: Array) -> bool:
	var mx: int = homes[0].hq[0] + homes[1].hq[0]
	var my: int = homes[0].hq[1] + homes[1].hq[1]
	var best := []
	var bs := FAR
	for o in _shuffle(l):
		var x: int = mx - o[2] - 3
		var y: int = my - o[3] - 3
		if x < 5 or y < 5 or x >= W - 7 or y >= H - 7 or (x - o[2]) * (x - o[2]) + (y - o[3]) * (y - o[3]) < 256:
			continue
		var c := _field_at(1, x, y, w, wet, int(o[4]) ^ 6)
		if c.is_empty() or absi(o[0] - c[0]) > w[6]:
			continue
		var unlike: int = absi(o[0] - c[0]) * 2 + absi(o[1] - c[1])
		if unlike < bs:
			bs = unlike
			best = [o, c]
		if bs <= 10:
			break
	if best.is_empty() or bs > 3 * w[5]:
		return false
	var arc := _rr(0, 1)
	for p in 2:
		_add_site(w[0], p, best[p][2], best[p][3], best[p][4], arc)
	return true


## How near the brass of a field at (x, y), turned this way, lies to seat p's headquarters, in tenths of a tile, straight.
func _from_home(p: int, x: int, y: int, way: int) -> int:
	var best := FAR
	for o in ARCS[0] + [ARCS[1][3]]:
		var n := _turned(o, way)
		var dx: int = 2 * (x + n[0]) + 1 - 2 * homes[p].hq[0]
		var dy: int = 2 * (y + n[1]) + 1 - 2 * homes[p].hq[1]
		best = mini(best, _root((dx * dx + dy * dy) * 25))
	return best


## Straight-line distance: is seat p the nearest to a depot at (x, y), by at least `by` tiles over every enemy?
func _nearest_straight(p: int, x: int, y: int, by: int) -> bool:
	var own := _straight(p, x, y)
	for q in _foes(p):
		if _straight(q, x, y) < own + by * 10:
			return false
	return true


## How near the enemy's shortest way in comes to the workers of seat p at home, in tenths of a tile: his last thirty tiles.
func _raid(p: int) -> int:
	var f: PackedInt32Array = fields[1 - p]
	var cx := 0                      # five times the middle of the five nodes, in half tiles
	var cy := 0
	var n := 0
	for s in sites:
		if s[0] == "home" and s[1] == p:
			for q in s[4]:
				cx += 2 * q[0] + 1
				cy += 2 * q[1] + 1
				n += 1
	var at := -1
	for y in range(homes[p].hq[1] - 3, homes[p].hq[1] + 3):
		for x in range(homes[p].hq[0] - 3, homes[p].hq[0] + 3):
			var t := _at(x, y)
			if f[t] < FAR and (at < 0 or f[t] < f[at]):
				at = t
	var best := FAR
	for i in 30:
		if at < 0:
			break
		var dx := (2 * (at % S - 1) + 1) * n - cx
		var dy := (2 * (at / S - 1) + 1) * n - cy
		best = mini(best, _root((dx * dx + dy * dy) * 25) / maxi(1, n))
		var to := at
		for q in [at - S - 1, at - S, at - S + 1, at - 1, at + 1, at + S - 1, at + S, at + S + 1]:
			if f[q] < f[to]:
				to = q
		if to == at:
			break
		at = to
	return best


## Straight-line distance from seat p's HQ to the middle of a 3 x 3 at (x, y), in tenths of a tile.
func _straight(p: int, x: int, y: int) -> int:
	return _root(((2 * x + 3 - 2 * homes[p].hq[0]) * (2 * x + 3 - 2 * homes[p].hq[0]) + (2 * y + 3 - 2 * homes[p].hq[1]) * (2 * y + 3 - 2 * homes[p].hq[1])) * 25)


static func _root(n: int) -> int:
	var r := 0
	var b := 1 << 30
	while b > 0:
		if (r + b) * (r + b) <= n:
			r += b
		b >>= 1
	return r


func _taken(plot: Array) -> bool:
	for k in keep:
		if _meet(k, plot):
			return true
	return false


## Is a depot at (x, y) so near another field that brass of one would count for the other?
func _crowded(x: int, y: int) -> bool:
	for s in sites:
		if (s[2] - x) * (s[2] - x) + (s[3] - y) * (s[3] - y) < 256:
			return true
	return false


## Frees the ground of a field: blocks that reach into it lose that part.
func _clear(s: Array) -> void:
	var x0: int = s[2] - 2
	var y0: int = s[3] - 2
	var x1: int = s[2] + 4
	var y1: int = s[3] + 4
	for n in s[4]:
		x0 = mini(x0, n[0] - 1)
		y0 = mini(y0, n[1] - 1)
		x1 = maxi(x1, n[0] + 1)
		y1 = maxi(y1, n[1] + 1)
	var plot := [x0, y0, x1 - x0 + 1, y1 - y0 + 1]
	_wipe(plot)
	keep.append(plot)


## Opens a rect, and what it leaves of a block when that is thinner than two tiles or nearer than three to another.
func _wipe(plot: Array) -> void:
	_paint(plot, 0)
	_drop_thin(_grow(plot, 3))


## Masts: some that belong to nobody (equally far for all) and as many for each seat (equally far from its own home and
## from its enemies').
func _place_masts() -> String:
	_fields()
	var spots := []
	var step := 2 if size in ["small", "medium"] else 4
	for y in range(4, H - 4, step):
		for x in range(4, W - 4, step):
			if not _open3(x, y):
				continue
			var d := []
			for p in seats:
				d.append(fields[p][_at(x, y)])
			if d.max() < FAR:
				spots.append([x, y, d])
	var each := 1 if size == "small" or (seats > 2 and size == "medium") else 2
	# one that is nobody's: about as far for every side. An odd number of masts for two and four, so that one side can
	# always hold more than half
	var even := []
	for q in spots:
		var by := {}
		for p in seats:
			by[_side(p)] = mini(int(by.get(_side(p), FAR)), q[2][p])
		var v: Array = by.values()
		even.append([q[0], q[1], v.max() - v.min()])
	even.sort_custom(func(a, b): return a[2] < b[2] if a[2] != b[2] else a[1] * W + a[0] < b[1] * W + b[0])
	if even.is_empty() or (even[0][2] > [0, 0, 20, 60, 80][seats] and not loose):
		return "no even ground for a mast"
	var near_even := even.filter(func(q): return q[2] <= even[0][2] + 25)
	if seats == 2 and not loose:     # on foot alone is not enough: who goes by the straight line would call it his on one side only
		near_even = near_even.filter(func(q): return absi(_straight(0, q[0] - 1, q[1] - 1) - _straight(1, q[0] - 1, q[1] - 1)) <= LIMITS_2.mast)
		if near_even.is_empty():
			return "no even ground for a mast"
	var mid: Array = near_even[_next() % near_even.size()]
	masts.append([-1, mid[0], mid[1]])
	for k in each:
		var lists := []
		for p in seats:
			var l := []
			for s in spots:
				var e := FAR
				for q in _foes(p):
					e = mini(e, s[2][q])
				if s[2][p] >= 180 and e * 100 >= s[2][p] * 118 and e * 100 <= s[2][p] * 260 and _far_from_masts(s[0], s[1], 12) \
						and (loose or seats > 2 or _straight(1 - p, s[0] - 1, s[1] - 1) >= _straight(p, s[0] - 1, s[1] - 1) + OWN_MAST):
					l.append([s[2][p], e, s[0], s[1]])
			if l.is_empty():
				return "no ground for a mast"
			lists.append(l)
		var best := []
		var bs := FAR
		if seats == 2 and not loose:     # as the fields: where the first one's stands, turned by half
			for o in _shuffle(lists[0]):
				var x: int = homes[0].hq[0] + homes[1].hq[0] - o[2] - 1
				var y: int = homes[0].hq[1] + homes[1].hq[1] - o[3] - 1
				if x < 4 or y < 4 or x >= W - 4 or y >= H - 4 or absi(x - o[2]) + absi(y - o[3]) < 14 or not _open3(x, y) or not _far_from_masts(x, y, 12):
					continue
				var c := [fields[1][_at(x, y)], fields[0][_at(x, y)], x, y]
				if c[0] < 180 or c[1] * 100 < c[0] * 118 or c[1] * 100 > c[0] * 260:
					continue
				var unlike: int = absi(o[0] - c[0]) * 2 + absi(o[1] - c[1])
				if unlike < bs:
					bs = unlike
					best = [o, c]
		for trial in 0 if seats == 2 and not loose else 40:
			var goal: Array = lists[trial % seats][_next() % lists[trial % seats].size()]
			var set_ := []
			var worst := 0
			for p in seats:
				var c := []
				var cs := FAR
				for o in lists[p]:
					var sc: int = 0 if loose else absi(o[0] - goal[0]) * 2 + absi(o[1] - goal[1])
					if loose:
						sc = _next() % 1000
					if sc < cs and not set_.any(func(q): return absi(q[2] - o[2]) + absi(q[3] - o[3]) < 14):
						cs = sc
						c = o
				if c.is_empty():
					worst = FAR
					break
				worst = maxi(worst, 0 if loose else cs)
				set_.append(c)
			if worst < bs:
				bs = worst
				best = set_
			if bs <= 12:
				break
		if best.is_empty() or bs > 90:
			return "no even set of masts"
		for p in seats:
			masts.append([p, best[p][2], best[p][3]])
	for m in masts:
		g[_at(m[1], m[2])] = 4
	return ""


func _open3(x: int, y: int) -> bool:
	for dy in [-1, 0, 1]:
		for dx in [-1, 0, 1]:
			if g[_at(x + dx, y + dy)] != 0:
				return false
	for h in homes:
		if _meet(h.rect, [x, y, 1, 1]) or _meet(h.nat, [x, y, 1, 1]):
			return false
	for s in sites:
		if _meet([s[2] - 2, s[3] - 2, 7, 7], [x, y, 1, 1]):
			return false
	return true


func _far_from_masts(x: int, y: int, n: int) -> bool:
	for m in masts:
		if absi(m[1] - x) + absi(m[2] - y) < n:
			return false
	return true


## An army needs three tiles. Open tiles that lie in no open square of 3 x 3 are filled (with water beside water), which
## touches no such square. Then: can a square of 3 x 3 slide from everywhere to everywhere? What it cannot reach is built
## over when it is small; false when it is not, because then the map is in two parts.
func _tidy() -> bool:
	var n := g.size()
	var ok := PackedByteArray()      # 1: the square whose top left tile this is, is open
	ok.resize(n)
	ok.fill(0)
	var cover := PackedByteArray()
	cover.resize(n)
	cover.fill(0)
	for y in H - 2:
		var t := _at(0, y)
		var u := t + S
		var v := u + S
		for x in W - 2:
			# open is 0 (free) and 4 (a node, mast or headquarters): neither has one of the two low bits
			if (g[t] | g[t + 1] | g[t + 2] | g[u] | g[u + 1] | g[u + 2] | g[v] | g[v + 1] | g[v + 2]) & 3 == 0:
				ok[t] = 1
			t += 1
			u += 1
			v += 1
	# the squares that hang together with the one beside the first headquarters
	var h: Dictionary = homes[0]
	var todo := PackedInt32Array()
	for y in range(h.rect[1], h.rect[1] + h.rect[3] - 2):
		for x in range(h.rect[0], h.rect[0] + h.rect[2] - 2):
			if ok[_at(x, y)] == 1 and todo.is_empty():
				todo.append(_at(x, y))
				ok[_at(x, y)] = 2
	var k := 0
	while k < todo.size():
		var t := todo[k]
		k += 1
		for o in [0, 1, 2, S, S + 1, S + 2, 2 * S, 2 * S + 1, 2 * S + 2]:
			cover[t + o] = 1
		for o in [1, -1, S, -S]:
			if ok[t + o] == 1:
				ok[t + o] = 2
				todo.append(t + o)
	var cut_off := 0
	for y in H:
		var t := _at(0, y)
		for x in W:
			if g[t] == 0 and cover[t] == 0:
				cut_off += 1
				g[t] = 2 if g[t - 1] == 2 or g[t + 1] == 2 or g[t - S] == 2 or g[t + S] == 2 else 1
			t += 1
	return cut_off * 25 < W * H


# ---------------------------------------------------------------- the plan in letters, for models

## The map in at most `most` letters across: "." open, ":" houses with ways between them, "#" built over, "~" water.
## Returns {cell: tiles to a letter, rows: [..]}.
static func plan(map: Dictionary, most: int = 26) -> Dictionary:
	var w := int(map.width)
	var h := int(map.height)
	var c := maxi(4, (maxi(w, h) + most - 1) / most)
	var rows := []
	for y0 in range(0, h, c):
		var row := ""
		for x0 in range(0, w, c):
			var built := 0
			var wet := 0
			var all := 0
			for y in range(y0, mini(h, y0 + c)):
				var line := String(map.tiles[y])
				for x in range(x0, mini(w, x0 + c)):
					all += 1
					if line[x] == "#":
						built += 1
					elif line[x] == "=":
						wet += 1
			row += "~" if wet * 5 >= all * 2 else ("#" if (built + wet) * 4 >= all * 3 else (":" if (built + wet) * 4 >= all else "."))
		rows.append(row)
	return {"cell": c, "rows": rows}


# ---------------------------------------------------------------- how fair

## The numbers of docs/generated-maps.md, for every seat. Walks in tenths of a tile.
##   foes      to the enemies' HQs, nearest first
##   ally      to the ally's (2 against 2)
##   natural, thirds, centre, remotes      to its own fields
##   risk      the nearest enemy's walk to each of these fields, same order
##   gates     how wide home and natural together are open, in tiles: all their gates, or without walls the narrowest line
##   ways      how many gates
##   open      share of the ground eight tiles round each third that is free, in percent
##   land      share of the map it reaches before any enemy, in percent times ten
##   masts     to the masts, nearest first; mast_lead: for each, the nearest enemy's walk less its own, best first
func numbers() -> Array:
	var out := []
	var first := _reach()
	var walks := _walks()
	for p in seats:
		var o := {"foes": walks[p].slice(0, _foes(p).size()), "natural": 0, "thirds": [], "centre": [], "remotes": [], "risk": [], "open": [],
			"gates": 0, "ways": homes[p].gates.size(), "land": first[p], "masts": [], "mast_lead": []}
		if teams:
			o["ally"] = walks[p][-1]
		for s in sites:
			if s[1] != p or s[0] == "home":
				continue
			var d := _to(p, [s[2], s[3], 3, 3])
			var e := FAR
			for q in _foes(p):
				e = mini(e, _to(q, [s[2], s[3], 3, 3]))
			match s[0]:
				"natural": o.natural = d
				"third":
					o.thirds.append(d)
					o.open.append(_openness(s[2] + 1, s[3] + 1))
				"centre": o.centre.append(d)
				"remote": o.remotes.append(d)
			o.risk.append(e)
		o.gates = _girth(p)
		for m in masts:
			var d := _to(p, [m[1], m[2], 1, 1])
			var e := FAR
			for q in _foes(p):
				e = mini(e, _to(q, [m[1], m[2], 1, 1]))
			o.masts.append(d)
			o.mast_lead.append(e - d)
		o.masts.sort()
		o.mast_lead.sort()
		o.mast_lead.reverse()
		out.append(o)
	return out


## Per seat, in tenths of a percent of the open ground: what it reaches before any other seat.
func _reach() -> Array:
	var first := []
	first.resize(seats)
	first.fill(0)
	var all := 0
	for y in range(0, H, 2):
		for x in range(0, W, 2):
			var t := _at(x, y)
			if g[t] != 0:
				continue
			all += 1
			var lo := FAR
			var who := -1
			for p in seats:
				var d: int = fields[p][t]
				if d < lo:
					lo = d
					who = p
				elif d == lo:
					who = -1
			if who >= 0:
				first[who] += 1
	return first.map(func(n): return n * 1000 / maxi(1, all))


static func _mean(a: Array) -> int:
	var n := 0
	for x in a:
		n += x
	return n / maxi(1, a.size())


## The numbers of one seat that are compared. More than 24 tiles cannot be held as a line, so beyond that it is all the
## same how open a home is.
static func _terms(n: Dictionary) -> Dictionary:
	return {"natural": n.natural, "nearest_third": n.thirds.min(), "thirds": _mean(n.thirds), "centre": _mean(n.centre), "risk_natural": n.risk[0], "risk_thirds": _mean(n.risk.slice(1, 1 + n.thirds.size())),
		"gates": mini(24, n.gates), "land": n.land, "masts": _mean(n.mast_lead.map(func(x): return clampi(x, -300, 300)))}


## How far the best and the worst side are apart in a number given per seat; allies count as their mean.
func _apart(a: Array) -> int:
	var v := a
	if teams:
		v = [(a[0] + a[1]) / 2, (a[2] + a[3]) / 2]
	return v.max() - v.min()


## How wide home and natural together are open: the free tiles on the narrowest of ten lines drawn round both, one tile
## further out each time. With walls or water round them that is the width of their gates.
func _girth(p: int) -> int:
	var best := FAR
	for k in range(1, 11):
		var a := _grow(homes[p].rect, k)
		var b := _grow(homes[p].nat, k)
		var n := 0
		for r in [a, b]:
			var o: Array = b if r == a else a
			for i in 2 * (r[2] + r[3]) - 4:
				var x: int = r[0]
				var y: int = r[1]
				if i < r[2]:
					x += i
				elif i < 2 * r[2]:
					x += i - r[2]
					y += r[3] - 1
				elif i < 2 * r[2] + r[3] - 2:
					y += i - 2 * r[2] + 1
				else:
					x += r[2] - 1
					y += i - 2 * r[2] - r[3] + 3
				if x < 0 or y < 0 or x >= W or y >= H or g[_at(x, y)] in [1, 2]:
					continue
				var inner: bool = x > o[0] and y > o[1] and x < o[0] + o[2] - 1 and y < o[1] + o[3] - 1
				var both: bool = r == b and x >= o[0] and y >= o[1] and x < o[0] + o[2] and y < o[1] + o[3]
				if not inner and not both:
					n += 1
		best = mini(best, n)
	return best


func _openness(cx: int, cy: int) -> int:
	var bare := 0
	var all := 0
	for y in range(cy - 9, cy + 10):
		for x in range(cx - 9, cx + 10):
			var r2 := (x - cx) * (x - cx) + (y - cy) * (y - cy)
			if r2 < 49 or r2 > 81:
				continue
			all += 1
			if x >= 0 and y >= 0 and x < W and y < H and g[_at(x, y)] == 0:
				bare += 1
	return bare * 100 / all


## Between three or four sides the best and the worst are compared, and they lie further apart than two do.
func _limit(k: String) -> int:
	if seats == 2 and LIMITS_2.has(k):
		return LIMITS_2[k]
	return LIMITS[k] * (3 if seats > 2 and not teams else 2) / 2


## What of the numbers is further apart between two sides than LIMITS allows, or "".
func _over(num: Array) -> String:
	var t := num.map(func(n): return _terms(n))
	for k in LIMITS:
		if _apart(t.map(func(x): return x[k])) > _limit(k):
			return k
	return ""


# ---------------------------------------------------------------- out

## The walls round homes and naturals that still stand, as rects, for whoever draws them.
func _walls() -> Array:
	var out := []
	var left := wall.duplicate()
	for y in H:
		for x in W:
			if left[_at(x, y)] == 0 or g[_at(x, y)] != 1:
				continue
			var w := 1
			while x + w < W and left[_at(x + w, y)] == 1 and g[_at(x + w, y)] == 1:
				w += 1
			var h := 1
			var whole := true
			while whole and y + h < H:
				for k in w:
					if left[_at(x + k, y + h)] == 0 or g[_at(x + k, y + h)] != 1:
						whole = false
						break
				if whole:
					h += 1
			for yy in h:
				for k in w:
					left[_at(x + k, y + yy)] = 0
			out.append({"rect": [x, y, w, h]})
	return out


## For experiments only (sim/dev/make_maps.gd --strip): takes one part of a finished map away and leaves the rest where it
## is, to see which part gives a start its edge. "homes": the walls and the water round homes and naturals; "city":
## everything built, and all water, outside them; "all": both.
func _strip(what: String) -> void:
	var near := []
	for h in homes:
		near.append(_grow(h.rect, rim))
		near.append(_grow(h.nat, rim))
	for y in H:
		for x in W:
			if g[_at(x, y)] != 1 and g[_at(x, y)] != 2:
				continue
			var at_home: bool = near.any(func(r): return _meet(r, [x, y, 1, 1]))
			if what == "all" or (what == "homes") == at_home:
				g[_at(x, y)] = 0


func _out(strip: String = "") -> Dictionary:
	var rows := []
	for y in H:
		var row := ""
		for x in W:
			var v := g[_at(x, y)]
			row += "#" if v == 1 else ("=" if v == 2 else ".")
		rows.append(row)
	var starts := []
	var frames := []
	for h in homes:
		starts.append({"x": h.hq[0], "y": h.hq[1]})
		frames.append([h.swap, h.nx, h.ny])
	var kinds := []
	for s in sites:
		if s[1] == 0:
			kinds.append(s)
	var res := []
	var st := []
	var by_seat := []
	for p in seats:
		by_seat.append(sites.filter(func(s): return s[1] == p))
	for k in kinds.size():
		for p in seats:
			var s: Array = by_seat[p][k]
			st.append({"x": s[2], "y": s[3], "kind": s[0]})
		for j in kinds[k][4].size():
			for p in seats:
				var s: Array = by_seat[p][k]
				var r := {"type": "brass_node", "x": s[4][j][0], "y": s[4][j][1], "amount": FIELDS[s[0]][1]}
				if FIELDS[s[0]][2] != 100:
					r["yield_pct"] = FIELDS[s[0]][2]
				res.append(r)
	var ms := []
	for m in masts:
		ms.append({"x": m[1], "y": m[2]})
	var exits := []
	var gates := []
	for h in homes:
		var l := []
		for d in h.gates:
			l.append([d[0] + d[2] / 2, d[1] + d[3] / 2, maxi(d[2], d[3]), ["north", "east", "south", "west"][d[4]]])
			gates.append({"rect": [d[0], d[1], d[2], d[3]]})
		if not h.door.is_empty():
			gates.append({"rect": [h.door[0], h.door[1], h.door[2], h.door[3]]})
		exits.append(l)
	var lay := {str(seats): range(seats)}
	if seats == 4:
		lay["2v2"] = [0, 1, 2, 3]
	var ds := []
	for w in wards:
		ds.append({"kind": w.kind, "rect": w.rect})
	return {"name": "gen%d-%s-%s-%s-%d" % [VERSION, "2v2" if teams else str(seats), size, character, seed_value] + ("" if strip == "" else "-without-" + strip),
		"width": W, "height": H, "starts": starts, "frames": frames, "layouts": lay, "tiles": rows, "resources": res, "masts": ms, "sites": st,
		"base": base, "exits": exits, "walls": _walls(), "gates": gates, "districts": ds, "landmarks": marks, "rails": rails, "avenues": avenues, "places": places, "ruleset": "v2",
		"gen": {"version": VERSION, "seed": seed_value, "seats": seats, "teams": teams, "size": size, "character": character}}
