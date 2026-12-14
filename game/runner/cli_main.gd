extends SceneTree
# Standalone harness entry that does not depend on main.gd / main.tscn:
#   godot --headless --path game -s res://runner/cli_main.gd -- --match=default
#   godot --headless --path game -s res://runner/cli_main.gd -- --verify-replay=recordings/x.replay.json
#   godot --headless --path game -s res://runner/cli_main.gd -- --scenario=focus_fire --p0=scripted   (docs/scenarios.md)
# The Python batch runner uses this entry so it works whatever state main.gd is in.

const RunnerScript := preload("res://runner/runner.gd")


func _initialize() -> void:
	if not RunnerScript.run_from_args(OS.get_cmdline_user_args()):
		printerr("usage: -- --match=<config.json|default> [overrides] | --scenario=<name> [overrides] | --verify-replay=<replay.json>")
		quit(1)
