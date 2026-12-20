extends SceneTree
## Validates res://ui/art_manifest.json: every res:// path must load as a Resource.
## Usage: godot --headless --path game -s res://assets/tools/check_manifest.gd
## Prints a summary line and exits 0 on success, 1 on any missing/unloadable path.

const MANIFEST := "res://ui/art_manifest.json"


func _init() -> void:
	var f := FileAccess.open(MANIFEST, FileAccess.READ)
	if f == null:
		printerr("cannot open ", MANIFEST)
		quit(1)
		return
	var data: Variant = JSON.parse_string(f.get_as_text())
	if typeof(data) != TYPE_DICTIONARY or not data.has("assets"):
		printerr("manifest is not valid JSON with an 'assets' object")
		quit(1)
		return
	var assets: Dictionary = data["assets"]
	var resolved := 0
	var unresolved: Array[String] = []
	var bad: Array[String] = []
	var checked := 0
	for id: String in assets:
		var entry: Variant = assets[id]
		if entry == null:
			unresolved.append(id)
			continue
		resolved += 1
		# "loop": true on a playlist entry loops the playlist; its tracks may import with loop=false so a finished one hands over to
		# the next (Ray Deck's three tracks, #88/#109), so the per-stream loop check is for single-file entries only.
		var want_loop: bool = entry is Dictionary and entry.get("loop", false) == true and not entry.has("playlist")
		for p: String in _paths(entry):
			checked += 1
			if not ResourceLoader.exists(p):
				bad.append("%s -> %s (missing)" % [id, p])
				continue
			var res := ResourceLoader.load(p)
			if res == null:
				bad.append("%s -> %s (unloadable)" % [id, p])
			elif want_loop and res is AudioStreamOggVorbis and not (res as AudioStreamOggVorbis).loop:
				bad.append("%s -> %s (manifest says loop but import has loop=false)" % [id, p])
	for b in bad:
		printerr("BAD ", b)
	print(JSON.stringify({
		"ids": assets.size(), "resolved": resolved, "unresolved": unresolved.size(),
		"paths_checked": checked, "bad": bad.size(), "unresolved_ids": unresolved,
	}))
	quit(0 if bad.is_empty() else 1)


func _paths(v: Variant) -> Array[String]:
	var out: Array[String] = []
	match typeof(v):
		TYPE_STRING:
			if (v as String).begins_with("res://"):
				out.append(v)
		TYPE_ARRAY:
			for x: Variant in v:
				out.append_array(_paths(x))
		TYPE_DICTIONARY:
			for k: Variant in v:
				out.append_array(_paths(v[k]))
	return out
