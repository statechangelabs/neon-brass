class_name Crowd
extends RefCounted
## A crowd that can be read (docs/new-look.md). The sim lets soldiers stand 0.6 tiles apart, and a drawn one is a tile wide:
## twenty of them waiting were one heap. So each is drawn at a place of its own near its real one: neighbors push each other
## apart, a soft pull brings everybody back, nobody is pushed into a wall, a house or ore. Only a picture: sim, replays and
## what a model is told know nothing of it. Rings, clicks, muzzles and hits follow what is drawn (EntityVisual.drift).

static var ROOM := {"worker": 0.48, "infantry": 0.62, "antiarmor": 0.69, "raider": 0.88, "tank": 1.18, "siege": 1.18, "crawler": 1.55, "mech": 0.95}
const DEEP := 0.72               # the camera looks down at a slant: whoever stands in front hides more of the one behind than of the one beside
static var FAR := 2.8                 # no figure is drawn further than this from its place, in tiles
static var GLIDE := 2.0               # how fast it moves there, in tiles a second
const CELL := 2.8

var w: WorldView
var gone := {}                   # id -> drift of those who have just died, for what is drawn at their death
var _walls := PackedByteArray()
var _solid := {}
var _count := -1

func _init(world: WorldView) -> void:
	w = world
	_walls.resize(w.W * w.H)
	for y in w.H:
		for x in w.W:
			_walls[y * w.W + x] = 1 if w._tile(x, y) in ["#", "="] else 0      # nobody is pushed into a house or a canal

func _free(p: Vector2) -> bool:
	var x := int(p.x)
	var y := int(p.y)
	return p.x >= 0.3 and p.y >= 0.3 and x < w.W and y < w.H and _walls[y * w.W + x] == 0 and not _solid.has(y * w.W + x)

## After each tick: who stands too close to whom? A few rounds only, starting from the places of the last tick, so that a
## formation settles within a second and then stands still. Only for whoever is in the picture or close to it.
static var ROUNDS := 5
const LOOSE := 0.7               # how much closer two may come within the rounds of one tick
func solve(rounds := ROUNDS) -> void:
	var n := 0
	var who: Array[EntityVisual] = []
	var hx := PackedFloat32Array()
	var hy := PackedFloat32Array()
	var px := PackedFloat32Array()
	var py := PackedFloat32Array()
	var room := PackedFloat32Array()
	var near: Rect2 = w.near
	for id in w.visuals:
		var v: EntityVisual = w.visuals[id]
		if v.kind != "unit":
			n += 1
			continue
		if v.flying or v.last_known or not near.has_point(Vector2(v._cur.x, v._cur.z)):
			continue
		var r: float = ROOM.get(v.type, 0.0)
		if r == 0.0:
			continue
		who.append(v)
		hx.append(v._cur.x)
		hy.append(v._cur.z)
		px.append(v._cur.x + v.drift_to.x)
		py.append(v._cur.z + v.drift_to.y)
		room.append(r)
	if n != _count:                               # a building came or went
		_count = n
		_find_solid()
	# who can touch whom at all is settled once, by cells; the rounds then only go through these pairs
	var grid := {}
	for i in who.size():
		var c := int(py[i] / CELL) * 1000 + int(px[i] / CELL)
		if grid.has(c):
			grid[c].append(i)
		else:
			grid[c] = [i]
	var pa := PackedInt32Array()
	var pb := PackedInt32Array()
	for c: int in grid:
		var here: Array = grid[c]
		for k in here.size():
			var i: int = here[k]
			for m in range(k + 1, here.size()):
				_pair(i, here[m], px, py, room, pa, pb)
			for to: int in [c + 1, c + 999, c + 1000, c + 1001]:
				if grid.has(to):
					for j: int in grid[to]:
						_pair(i, j, px, py, room, pa, pb)
	for r in rounds:
		for k in pa.size():
			var i := pa[k]
			var j := pb[k]
			var dx := px[j] - px[i]
			var dy := (py[j] - py[i]) * DEEP
			var need := room[i] + room[j]
			var far := dx * dx + dy * dy
			if far >= need * need:
				continue
			far = sqrt(far)
			if far > 0.02:
				dx /= far
				dy /= far
			else:                                # one on the other: each pair has a direction of its own
				var turn := fposmod(who[i].id * 2.39996 + who[j].id * 0.7, TAU)
				dx = cos(turn)
				dy = sin(turn)
			var push := (need - far) * 0.8
			var big := room[i] * room[i]
			var mine := room[j] * room[j]
			mine /= big + mine                    # the smaller one gives way
			dx *= push
			dy *= push / DEEP
			px[i] -= dx * mine
			py[i] -= dy * mine
			px[j] += dx * (1.0 - mine)
			py[j] += dy * (1.0 - mine)
		for i in who.size():
			var off := Vector2(px[i] - hx[i], py[i] - hy[i]) * 0.97
			if off.length_squared() > FAR * FAR:
				off = off.limit_length(FAR)
			px[i] = hx[i] + off.x
			py[i] = hy[i] + off.y
	for i in who.size():
		var off := Vector2(px[i] - hx[i], py[i] - hy[i])
		if off.length_squared() < 0.0004:
			who[i].drift_to = Vector2.ZERO
			continue
		var home := Vector2(hx[i], hy[i])
		for k in 3:                                  # not into a wall: closer to its real place, where it can stand
			if _free(home + off):
				break
			off = off * 0.5 if k < 2 else Vector2.ZERO
		who[i].drift_to = off

func _pair(i: int, j: int, px: PackedFloat32Array, py: PackedFloat32Array, room: PackedFloat32Array, pa: PackedInt32Array, pb: PackedInt32Array) -> void:
	var need := room[i] + room[j] + LOOSE
	if absf(px[j] - px[i]) < need and absf(py[j] - py[i]) * DEEP < need:
		pa.append(i)
		pb.append(j)

func _find_solid() -> void:
	_solid.clear()
	for id in w.visuals:
		var b: EntityVisual = w.visuals[id]
		if b.kind == "building" or (b.kind == "resource" and b.type != "wreck"):
			var half := b.footprint * 0.5 if b.kind == "building" else 0.5
			for y in range(int(b.position.z - half + 0.01), int(ceil(b.position.z + half - 0.01))):
				for x in range(int(b.position.x - half + 0.01), int(ceil(b.position.x + half - 0.01))):
					_solid[y * w.W + x] = true

func glide(v: EntityVisual, _id: int, delta: float) -> void:
	if v.drift != v.drift_to:
		v.drift = v.drift.move_toward(v.drift_to, GLIDE * delta * clampf(v.drift.distance_to(v.drift_to) * 2.5, 0.35, 2.0))

## Where somebody is drawn who may have died in this tick.
func drift_of(id: int) -> Vector3:
	var d: Vector2 = w.visuals[id].drift if w.visuals.has(id) else gone.get(id, Vector2.ZERO)
	return Vector3(d.x, 0, d.y)

func leave(id: int, drift: Vector2) -> void:
	if gone.size() > 80:
		gone.clear()
	gone[id] = drift
