class_name Art
extends RefCounted
## Single point of contact between UI/render code and ASSETS lane files.
## Reads res://ui/art_manifest.json (ASSETS lane schema: {"assets": {id: {path,
## variants?, frames?, playlist?, ...}}, "palette": {...}}). Every lookup returns
## ""/[]/null when an asset is absent so callers fall back to procedural visuals
## or silence.

const MANIFEST := "res://ui/art_manifest.json"

# Neon palette (shared by render + UI)
const CYAN := Color(0.15, 0.95, 1.0)
const MAGENTA := Color(1.0, 0.22, 0.62)
const AMBER := Color(1.0, 0.68, 0.2)
const LIME := Color(0.55, 1.0, 0.25)
const VIOLET := Color(0.62, 0.35, 1.0)
const SEAT_LIME := Color(0.96, 1.0, 0.10)       # third seat (docs/seats.md), a sulfur yellow
const SEAT_VIOLET := Color(0.52, 0.30, 1.0)     # fourth seat
const BRASS := Color(0.78, 0.58, 0.28)
const BRASS_DARK := Color(0.42, 0.3, 0.14)
const IRON := Color(0.16, 0.17, 0.2)
const NIGHT := Color(0.025, 0.03, 0.06)
const PANEL_BG := Color(0.04, 0.045, 0.07, 0.92)
const TEXT := Color(0.9, 0.93, 1.0)
const TEXT_DIM := Color(0.55, 0.6, 0.72)

## Render option: draw units with ASSETS sprites (true) or procedural 3D models.
static var use_unit_sprites := false

static var _manifest: Dictionary = {}
static var _loaded := false
static var _cache: Dictionary = {}

static func manifest() -> Dictionary:
	if not _loaded:
		_loaded = true
		if FileAccess.file_exists(MANIFEST):
			var d = JSON.parse_string(FileAccess.get_file_as_string(MANIFEST))
			if d is Dictionary:
				_manifest = d
	return _manifest

## Team colour per seat (readable in mirror matchups); faction drives shape. The one source of a seat's colour.
static func team_color(player: int) -> Color:
	match player:
		0: return CYAN
		1: return MAGENTA
		2: return SEAT_LIME
		3: return SEAT_VIOLET
	return AMBER

static func faction_accent(faction: String) -> Color:
	if faction == "hackers":
		return LIME
	var c := str(GameData.faction_info(faction).get("accent", ""))
	return Color(c) if faction != "suits" and c != "" else AMBER

static func entry(id: String) -> Dictionary:
	var a: Dictionary = manifest().get("assets", {})
	var e = a.get(id, null)
	return e if e is Dictionary else {}

## First id in `ids` that has an entry ("" if none).
static func first(ids: Array) -> String:
	for id in ids:
		if not entry(id).is_empty():
			return id
	return ""

static func path(id: String) -> String:
	var p := str(entry(id).get("path", ""))
	return p if p != "" and ResourceLoader.exists(p) else ""

## All alternatives for an id: playlist > variants > [path]
static func paths(id: String) -> Array:
	var e := entry(id)
	var src: Array = []
	if e.get("playlist") is Array:
		src = e.playlist
	elif e.get("variants") is Array:
		src = e.variants
	elif e.has("path"):
		src = [e.path]
	return src.filter(func(p): return p is String and ResourceLoader.exists(p))

## Your own music, kept out of git: .ogg files in res://assets/audio/music/local/<name>/ ("menu" or "battle"),
## in file-name order. Empty when the folder is absent, which is the normal case. An exported build lists
## imported files as "<name>.ogg.import" (or ".remap"), so those suffixes are stripped before the check.
static func local_music(name: String) -> Array:
	var dir_path := "res://assets/audio/music/local/" + name
	var d := DirAccess.open(dir_path)
	if d == null:
		return []
	var out: Array = []
	for f in d.get_files():
		var base := f.trim_suffix(".import").trim_suffix(".remap")
		if base.get_extension().to_lower() == "ogg" and not out.has(dir_path + "/" + base):
			var p := dir_path + "/" + base
			if ResourceLoader.exists(p):
				out.append(p)
	out.sort()
	return out

static func frames(id: String) -> Array:
	var f = entry(id).get("frames", null)
	if f is Array:
		return f.filter(func(p): return p is String and ResourceLoader.exists(p))
	return []

static func res(p: String) -> Resource:
	if p == "":
		return null
	if not _cache.has(p):
		_cache[p] = load(p)
	return _cache[p]

static func texture(id: String) -> Texture2D:
	return res(path(id)) as Texture2D

static func textures(id: String) -> Array:
	return paths(id).map(func(p): return res(p))

static func frame_textures(id: String) -> Array:
	return frames(id).map(func(p): return res(p))

## Fonts. Manifest entries marked "variable": true (font.display, font.mono) get a cached
## FontVariation at `weight` (0 = the entry's "default_weight"); static fonts ignore it.
static func font(id: String, weight: int = 0) -> Font:
	var f := res(path(id)) as Font
	var e := entry(id)
	if f and bool(e.get("variable", false)):
		var w := weight if weight > 0 else int(e.get("default_weight", 400))
		var key := "fv_%s_%d" % [id, w]
		if not _cache.has(key):
			var fv := FontVariation.new()
			fv.base_font = f
			# Godot keys variation axes by the integer OpenType tag; a "wght" string key is ignored.
			fv.variation_opentype = {TextServerManager.get_primary_interface().name_to_tag("wght"): w}
			_cache[key] = fv
		return _cache[key]
	return f

static func palette_color(key: String, fallback: Color) -> Color:
	var p: Dictionary = manifest().get("palette", {})
	return Color(str(p[key])) if p.has(key) else fallback
