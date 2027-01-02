class_name XrCoachNotes
extends RefCounted
## Notes the observer sends from the waist console and the recent match notes it
## reads back (docs/vr-observer.md). Sending goes through `send_cb` (the host
## wires it to MatchDriver.submit_order for a coached seat when there is one);
## reading goes through `read_cb`. With no coached seat the note is still kept
## in the local log with the reason, so the console is useful in a plain
## spectate match too. Pure and headless-testable.

const MAX_NOTES := 12
const SHOW_NOTES := 3
const MAX_READ := 4
const MAX_CHARS := 200

var notes: Array = []             ## [{tick, text, status}]
var send_cb: Callable
var read_cb: Callable


func send(text: String, tick: int = 0) -> Dictionary:
	var clean := text.strip_edges().substr(0, MAX_CHARS)
	if clean == "":
		return {"ok": false, "error": "empty"}
	var result: Dictionary = {"ok": false, "error": "no_sink"}
	if send_cb.is_valid():
		var r: Variant = send_cb.call(clean)
		if r is Dictionary:
			result = r
		elif bool(r):
			result = {"ok": true}
	var status := "sent"
	if not bool(result.get("ok", false)):
		status = "kept (" + str(result.get("error", "no_sink")) + ")"
	notes.append({"tick": tick, "text": clean, "status": status})
	if notes.size() > MAX_NOTES:
		notes = notes.slice(notes.size() - MAX_NOTES)
	return result


## The newest local notes, newest last, as lines for the console.
func recent(limit: int = SHOW_NOTES) -> Array[String]:
	var out: Array[String] = []
	var start := maxi(0, notes.size() - limit)
	for i in range(start, notes.size()):
		var n: Dictionary = notes[i]
		out.append("t=%d  %s  [%s]" % [int(n.tick), str(n.text), str(n.status)])
	return out


## The newest match notes from read_cb (sim events for the observed seat).
func read_lines(limit: int = MAX_READ) -> Array[String]:
	var out: Array[String] = []
	if read_cb.is_valid():
		var r: Variant = read_cb.call()
		if r is Array:
			for line in r:
				out.append(str(line))
				if out.size() >= limit:
					break
	return out


func clear() -> void:
	notes.clear()
