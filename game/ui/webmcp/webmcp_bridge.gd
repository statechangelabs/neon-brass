extends RefCounted
## The web build's link to the browser's WebMCP (#86, docs/webmcp.md): loads bridge.js, tells the match setup whether
## the agent seat can be picked, and connects a match's WebMcpSession to the page's tools. Does nothing outside a
## browser.

const BRIDGE_JS := "res://ui/webmcp/bridge.js"

static var _loaded := false

var session: RefCounted
var _token := 0
var _on_call: JavaScriptObject
var _on_cancel: JavaScriptObject


static func _page() -> JavaScriptObject:
	if not OS.has_feature("web"):
		return null
	if not _loaded:
		_loaded = true
		JavaScriptBridge.eval(FileAccess.get_file_as_string(BRIDGE_JS), true)
	return JavaScriptBridge.get_interface("nbWebMCP")


## {"api": "" | "document.modelContext" | ..., "bridge": "off" | "loading" | "on" | "failed"}; {} outside a browser.
static func status() -> Dictionary:
	var page := _page()
	if page == null:
		return {}
	var d: Variant = JSON.parse_string(str(page.status()))
	return d if d is Dictionary else {}


static func available() -> bool:
	return str(status().get("api", "")) != ""


## Load the polyfill and the local relay, for agents outside the browser (Claude Code, Claude Desktop).
static func connect_local_agent() -> void:
	var page := _page()
	if page != null:
		page.connectBridge()


## Register the session's tools with the page. False when the browser has no WebMCP (or this is not a browser).
func attach(p_session: RefCounted) -> bool:
	var page := _page()
	if page == null:
		return false
	session = p_session
	_on_call = JavaScriptBridge.create_callback(_call)
	_on_cancel = JavaScriptBridge.create_callback(func(a: Array) -> void: session.cancel_call(str(a[0])))
	session.replied.connect(func(id: String, result: Dictionary) -> void:
		page.reply(id, JSON.stringify(result)))
	_token = int(page.register(JSON.stringify(session.tool_defs()), _on_call, _on_cancel))
	return _token > 0


func detach() -> void:
	var page := _page()
	if page != null and _token > 0:
		page.unregister(_token)


func _call(a: Array) -> void:
	var args: Variant = JSON.parse_string(str(a[2]))
	session.call_tool(str(a[0]), str(a[1]), args if args is Dictionary else {})
