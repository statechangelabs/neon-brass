class_name MapPicture
extends RefCounted
## A small plan of a map: streets, blocks, water, homes and masts, for match setup and for looking at many maps at once
## (sim/dev/make_maps.gd --pictures). Brass fields are drawn only when asked: in a match they have to be found.

const GROUND := {"": Color(0.125, 0.125, 0.16), "homes": Color(0.15, 0.13, 0.19), "works": Color(0.18, 0.145, 0.125), "market": Color(0.2, 0.165, 0.11),
	"yard": Color(0.125, 0.16, 0.15), "harbor": Color(0.11, 0.155, 0.195)}
const STREET := Color(0.085, 0.085, 0.115)
const PAVED := Color(0.225, 0.195, 0.18)
const WALL := Color(0.42, 0.36, 0.34)
const WALL_LIT := Color(0.74, 0.58, 0.4)
const WALL_DARK := Color(0.2, 0.17, 0.2)
const WATER := Color(0.04, 0.3, 0.38)
const WATER_LIT := Color(0.12, 0.5, 0.56)
const BRASS := Color(1.0, 0.8, 0.28)
const MAST := Color(0.9, 0.97, 1.0)
const MARK := Color(0.95, 0.62, 0.3)


## z: pixels to a tile. fields: also show the brass and where a depot would stand.
static func image(map: Dictionary, z: int = 4, fields: bool = false) -> Image:
	var w := int(map.width)
	var h := int(map.height)
	var im := Image.create(w * z, h * z, false, Image.FORMAT_RGB8)
	im.fill(STREET if map.has("districts") else GROUND[""])
	for d in map.get("districts", []):
		im.fill_rect(_px(d.rect, z), GROUND.get(str(d.kind), GROUND[""]))
	# round places and avenues: paved, so that they show between the houses
	for p in map.get("places", []):
		for dy in range(-int(p[2]), int(p[2]) + 1):
			var half := int(sqrt(float(int(p[2]) * int(p[2]) - dy * dy)))
			im.fill_rect(Rect2i((int(p[0]) - half) * z, (int(p[1]) + dy) * z, (2 * half + 1) * z, z), PAVED)
	for a in map.get("avenues", []):
		for y in h:
			for x in w:
				var d: int = int(a[3]) * (x - int(a[0])) - int(a[2]) * (y - int(a[1]))
				if d * d <= int(a[4]) * int(a[4]) * (int(a[2]) * int(a[2]) + int(a[3]) * int(a[3])):
					im.fill_rect(Rect2i(x * z, y * z, z, z), PAVED)
	var rows: Array = map.tiles
	var at := func(x: int, y: int) -> String: return "." if x < 0 or y < 0 or x >= w or y >= h else String(rows[y])[x]
	var rim := maxi(1, z / 4)
	for y in h:
		for x in w:
			var c: String = at.call(x, y)
			if c != "#" and c != "=":
				continue
			var body := WALL if c == "#" else WATER
			im.fill_rect(Rect2i(x * z, y * z, z, z), body)
			# lit from the upper left, so that blocks stand up and water lies low
			var a := WALL_LIT if c == "#" else WATER.darkened(0.45)
			var b := WALL_DARK if c == "#" else WATER_LIT
			if at.call(x, y - 1) != c and y > 0:
				im.fill_rect(Rect2i(x * z, y * z, z, rim), a)
			if at.call(x - 1, y) != c and x > 0:
				im.fill_rect(Rect2i(x * z, y * z, rim, z), a)
			if at.call(x, y + 1) != c and y < h - 1:
				im.fill_rect(Rect2i(x * z, (y + 1) * z - rim, z, rim), b)
			if at.call(x + 1, y) != c and x < w - 1:
				im.fill_rect(Rect2i((x + 1) * z - rim, y * z, rim, z), b)
	for m in map.get("landmarks", []):
		var r := _px(m.rect, z)
		im.fill_rect(r.grow(-z), MARK.darkened(0.35))
		im.fill_rect(r.grow(-z - rim), MARK.darkened(0.6))
	var starts: Array = map.starts
	if fields:
		for r in map.get("resources", []):
			im.fill_rect(Rect2i(int(r.x) * z, int(r.y) * z, z, z), BRASS)
		var sites: Array = map.get("sites", [])
		for i in sites.size():
			if str(sites[i].kind) != "home":
				var r := _px([sites[i].x, sites[i].y, 3, 3], z)
				im.fill_rect(r, Art.team_color(i % starts.size()))
				im.fill_rect(r.grow(-maxi(1, z / 3)), STREET)
	for m in map.get("masts", []):
		# a diamond with a dark edge
		var c := Vector2i(int(m.x) * z + z / 2, int(m.y) * z + z / 2)
		for k in [[z + rim * 2 + 1, Color.BLACK], [z + 1, MAST]]:
			for dy in range(-k[0], k[0] + 1):
				var half: int = k[0] - absi(dy)
				im.fill_rect(Rect2i(c.x - half, c.y + dy, 2 * half + 1, 1), k[1])
	for i in starts.size():
		var r := _px([int(starts[i].x) - 2, int(starts[i].y) - 2, 4, 4], z)
		im.fill_rect(r.grow(rim + 1), Color.BLACK)
		im.fill_rect(r, Art.team_color(i))
		im.fill_rect(r.grow(-z), Art.team_color(i).lightened(0.55))
	return im


static func _px(r: Array, z: int) -> Rect2i:
	return Rect2i(int(r[0]) * z, int(r[1]) * z, int(r[2]) * z, int(r[3]) * z)


## Several pictures on one sheet, `cols` side by side.
static func sheet(pics: Array, cols: int, gap: int = 12) -> Image:
	var cw := 0
	var ch := 0
	for p: Image in pics:
		cw = maxi(cw, p.get_width())
		ch = maxi(ch, p.get_height())
	var im := Image.create(cols * (cw + gap) + gap, ceili(pics.size() / float(cols)) * (ch + gap) + gap, false, Image.FORMAT_RGB8)
	for i in pics.size():
		var p: Image = pics[i]
		im.blit_rect(p, Rect2i(Vector2i.ZERO, p.get_size()), Vector2i(gap + (i % cols) * (cw + gap) + (cw - p.get_width()) / 2, gap + i / cols * (ch + gap) + (ch - p.get_height()) / 2))
	return im
