extends "res://ai/llm/llm_client.gd"
## The "model" behind a WebMCP agent seat (#86, docs/webmcp.md). The seat is an ordinary LlmController, so it builds
## the same prompts from the same fog-of-war observation, runs under the same think-time rules and validates replies
## the same way; only chat() differs: it opens a turn and waits for the player's own agent to answer it through the
## page's tools (ui/webmcp/webmcp_session.gd) with submit().

## A turn opened: `pending` holds it.
signal turn_opened(turn: int)

var turn := 0
## {turn, system, user, max_ms, opened_ms} while the seat waits for orders, else {}.
var pending: Dictionary = {}
var _reply: Dictionary = {}


func _init(cfg: Dictionary = {}) -> void:
	backend = "webmcp"
	super(cfg)
	if model == "":
		model = "your-agent"


func default_base_url() -> String:
	return ""


func chat(messages: Array, _tools: Array, opts: Dictionary = {}) -> Dictionary:
	turn += 1
	var mine := turn
	var max_ms := int(opts.get("max_ms", 30000))
	var t0 := Time.get_ticks_msec()
	_reply = {}
	pending = {"turn": mine, "system": String(messages[0].content), "user": String(messages[1].content),
		"max_ms": max_ms, "opened_ms": t0}
	turn_opened.emit(mine)
	var abort: Callable = opts.get("should_abort", Callable())
	var tree := Engine.get_main_loop() as SceneTree
	while _reply.is_empty() and turn == mine:
		if abort.is_valid() and abort.call():
			pending = {}
			var a := empty_result("aborted")
			a.aborted = true
			return a
		if Time.get_ticks_msec() - t0 >= max_ms:
			pending = {}
			var late := empty_result("timeout")
			late.timed_out = true
			return late
		await tree.process_frame
	var r := empty_result("")
	r.content = String(_reply.get("content", ""))
	r.tool_calls = _reply.get("tool_calls", [])
	_reply = {}
	return r


## The agent's answer to turn `turn_no`. Returns "" or why it was not taken (then the turn stays open).
func submit(turn_no: int, content: String, tool_calls: Array) -> String:
	if pending.is_empty():
		return "no turn is open: call get_state to wait for your next turn"
	if turn_no != int(pending.turn):
		return "turn %d is over (its time ran out, or it was already answered): the open turn is %d, call get_state" % [turn_no, int(pending.turn)]
	if Time.get_ticks_msec() - int(pending.opened_ms) >= int(pending.max_ms):
		return "turn %d ran out of time: call get_state for the next one" % turn_no
	_reply = {"content": content, "tool_calls": tool_calls}
	pending = {}
	return ""


## Milliseconds left to answer the open turn (0 when none is).
func ms_left() -> int:
	if pending.is_empty():
		return 0
	return maxi(0, int(pending.max_ms) - (Time.get_ticks_msec() - int(pending.opened_ms)))
