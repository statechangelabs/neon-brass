extends SceneTree
## Testable CLI for the "Save to Circuit" serializer (game/ai/save_to_circuit.gd):
##   godot --headless --path game -s res://ai/dev/save_to_circuit_tool.gd -- --input=<form.json>
## Reads the JSON input, prints {"ok": true, "payload": {...}, "error": ""} (or ok false) and exits 1 when invalid.

const Save = preload("res://ai/save_to_circuit.gd")


func _initialize() -> void:
	var input := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--input="):
			input = a.substr(8)
	if input == "" or not FileAccess.file_exists(input):
		print(JSON.stringify({"ok": false, "payload": {}, "error": "give --input=<file.json>"}))
		quit(1)
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(input))
	if typeof(parsed) != TYPE_DICTIONARY:
		print(JSON.stringify({"ok": false, "payload": {}, "error": "input must be a JSON object"}))
		quit(1)
		return
	var r := Save.serialize(parsed)
	print(JSON.stringify(r))
	quit(0 if r.ok else 1)
