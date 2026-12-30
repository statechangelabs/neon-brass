extends SceneTree
## Link an already recorded world. Only the minimal command/event rows cross this boundary.
const U := preload("res://runner/rutil.gd")
const OrderLinks := preload("res://runner/order_links.gd")

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var input: Dictionary = U.read_json(args[0])
	var err := OrderLinks.new().link(input.commands, input.world)
	if not err.is_empty():
		printerr(err)
		quit(1)
		return
	# Preserve the original commands' numeric representation in Python.
	var result: Array = input.commands.map(func(o): return [o.get("n"), o.facts])
	quit(0 if U.write_json(args[1], result) else 1)
