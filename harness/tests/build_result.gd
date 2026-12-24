extends SceneTree
## For test_installed.py: what the game makes of finished traces, without playing them.
## godot --headless --path game -s <this file> -- <folder>...   each with match.json and trace.jsonl; writes built.json


func _initialize() -> void:
	var U: GDScript = load("res://runner/rutil.gd")
	for folder in OS.get_cmdline_user_args():
		var circuit: Node = load("res://runner/circuit.gd").new()
		circuit.game = circuit._description()
		var m: Dictionary = circuit.load_match(folder.path_join("match.json"))
		var result: Dictionary = circuit.build_result(m, circuit.read_lines(folder.path_join("trace.jsonl")))
		U.write_json(folder.path_join("built.json"), result if circuit.problem == "" else {"why": circuit.problem}, " ")
		circuit.free()
	quit(0)
