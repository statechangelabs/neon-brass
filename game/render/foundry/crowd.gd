class_name Crowd
extends RefCounted
## A crowd that can be read (docs/new-look.md). The sim lets soldiers stand 0.6 tiles apart, and a drawn one is a tile wide:
## twenty of them waiting were one heap. So each is drawn at a place of its own near its real one: neighbors push each other
## apart, a soft pull brings everybody back, nobody is pushed into a wall, a house or ore. Only a picture: sim, replays and
## what a model is told know nothing of it. Rings, clicks, muzzles and hits follow what is drawn (EntityVisual.drift).

const ROOM := {"worker": 0.42, "infantry": 0.52, "antiarmor": 0.58, "raider": 0.75, "tank": 1.0, "siege": 1.0, "crawler": 1.35, "mech": 0.8}
const DEEP := 0.72               # the camera looks down at a slant: whoever stands in front hides more of the one behind than of the one beside
const FAR := 2.4                 # no figure is drawn further than this from its place, in tiles
const GLIDE := 1.3               # how fast it moves there, in tiles a second
const CELL := 2.8

var w: WorldView
var want := {}                   # id -> Vector2, where its drawn place wants to be, from its real one
var gone := {}                   # id -> drift of those who have just died, for what is drawn at their death
var _walls := PackedByteArray()
var _solid := {}
var _count := -1

func _init(world: WorldView) -> void:
	w = world
	_walls.resize(w.W * w.H)
	for y in w.H:
		for x in w.W:
			_walls[y * w.W + x] = 1 if w._tile(x, y) == "#" else 0

func _free(p: Vector2) -> bool:
	var x := int(p.x)
	var y := int(p.y)
	return p.x >= 0.3 and p.y >= 0.3 and x < w.W and y < w.H and _walls[y * w.W + x] == 0 and not _solid.has(y * w.W + x)

## After each tick: who stands too close to whom? A few rounds only, starting from the places of the last tick, so that a
## formation settles within a second and then stands still.
func solve(rounds := 3) -> void:
	var ids: Array = []
	var home: Array = []
	var at: Array = []
	var room: Array = []
	var n := 0
	for id in w.visuals:
		if w.visuals[id].kind != "unit":
			n += 1
	if n != _count:                               # a building came or went
		_count = n
		_solid.clear()
		for id in w.visuals:
			var b: EntityVisual = w.visuals[id]
			if b.kind == "building" or (b.kind == "resource" and b.type != "wreck"):
				var half := b.footprint * 0.5 if b.kind == "building" else 0.5
				for y in range(int(b.position.z - half + 0.01), int(ceil(b.position.z + half - 0.01))):
					for x in range(int(b.position.x - half + 0.01), int(ceil(b.position.x + half - 0.01))):
						_solid[y * w.W + x] = true
	var grid := {}
	for id in w.visuals:
		var v: EntityVisual = w.visuals[id]
		if v.kind != "unit" or v.flying or v.last_known or not ROOM.has(v.type):
			continue
		var h := Vector2(v._cur.x, v._cur.z)
		ids.append(id)
		home.append(h)
		at.append(h + want.get(id, Vector2.ZERO))
		room.append(float(ROOM[v.type]))
	for r in rounds:
		grid.clear()
		for i in ids.size():
			var c := Vector2i((at[i] as Vector2) / CELL)
			if not grid.has(c):
				grid[c] = []
			grid[c].append(i)
		for i in ids.size():
			var c := Vector2i((at[i] as Vector2) / CELL)
			for dy in [-1, 0, 1]:
				for dx in [-1, 0, 1]:
					for j: int in grid.get(c + Vector2i(dx, dy), []):
						if j <= i:
							continue
						var d := (at[j] - at[i]) as Vector2
						d.y *= DEEP
						var need: float = room[i] + room[j]
						var far := d.length()
						if far >= need:
							continue
						# one on the other: each pair has a direction of its own
						var way := d / far if far > 0.02 else Vector2.from_angle(fposmod(int(ids[i]) * 2.39996 + int(ids[j]) * 0.7, TAU))
						var push := way * (need - far) * 0.8
						var mine: float = room[j] * room[j] / (room[i] * room[i] + room[j] * room[j])      # the smaller one gives way
						push.y /= DEEP
						at[i] -= push * mine
						at[j] += push * (1.0 - mine)
		for i in ids.size():
			var off: Vector2 = (at[i] - home[i]) * 0.97
			at[i] = home[i] + off.limit_length(FAR)
	want.clear()
	for i in ids.size():
		var off: Vector2 = at[i] - home[i]
		for k in 3:                                  # not into a wall: closer to its real place, where it can stand
			if _free(home[i] + off):
				break
			off = off * 0.5 if k < 2 else Vector2.ZERO
		if off.length_squared() > 0.0004:
			want[ids[i]] = off

func glide(v: EntityVisual, id: int, delta: float) -> void:
	var to: Vector2 = want.get(id, Vector2.ZERO)
	if v.drift != to:
		v.drift = v.drift.move_toward(to, GLIDE * delta * clampf(v.drift.distance_to(to) * 2.5, 0.35, 2.0))

## Where somebody is drawn who may have died in this tick.
func drift_of(id: int) -> Vector3:
	var d: Vector2 = w.visuals[id].drift if w.visuals.has(id) else gone.get(id, Vector2.ZERO)
	return Vector3(d.x, 0, d.y)

func leave(id: int, drift: Vector2) -> void:
	if gone.size() > 80:
		gone.clear()
	gone[id] = drift
