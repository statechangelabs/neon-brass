extends RefCounted
## What was said to a seat, as a line in time of its own (docs/training-record.md): <trace>.talk.ndjson, one JSON line
## each, written while the match runs, because nothing can bring back afterwards what was said and never read.
##
##   {"type": "talk_start", "talk_v": 1, "match_id"}
##   {"type": "say",  "id": "t1", "tick", "from": "coach:0", "to": [0], "heard_by": [0], "kind": "strategy" | "order", "text"}
##   {"type": "seen", "say": "t1", "seat": 0, "decision": "s0.d13", "tick", "apply_tick"}
##   {"type": "talk_end", "tick"}
##
## "heard_by" is everybody who could take note of it. "seen" is written once, for the first decision whose prompt held the
## words; a "say" without one was replaced before the seat looked, or the match ended first. An order with an empty text
## takes the standing one back. "from" is "coach:<seat>" today; an ally or a rival would be "seat:<n>".
##
## The file ends in .ndjson, not .jsonl, so that nothing that collects traces takes it for one. A match in which nobody can
## speak to a seat has no such file.

const U := preload("res://runner/rutil.gd")
const VERSION := 1

var _f: FileAccess
var _n := 0
var _open: Array = []   # [{id, seat, kind, text, tick}]: said and not seen yet


static func path_for(trace_path: String) -> String:
	return trace_path.trim_suffix(".jsonl") + ".talk.ndjson"


func open(trace_path: String, match_id: String) -> bool:
	U.ensure_dir_for(trace_path)
	_f = FileAccess.open(path_for(trace_path), FileAccess.WRITE)
	_line({"type": "talk_start", "talk_v": VERSION, "match_id": match_id})
	return _f != null


func say(from: String, seat: int, kind: String, text: String, tick: int) -> void:
	var id := "t%d" % _n
	_n += 1
	_open.append({"id": id, "seat": seat, "kind": kind, "text": text, "tick": tick})
	_line({"type": "say", "id": id, "tick": tick, "from": from, "to": [seat], "heard_by": [seat], "kind": kind, "text": text})


## A decision was made on a prompt that held `told` ({"strategy", "order", "order_tick"}: LlmController.told).
func seen(seat: int, decision: String, tick: int, apply_tick: int, told: Dictionary) -> void:
	var rest: Array = []
	for i in _open.size():
		var s: Dictionary = _open[i]
		var there: bool = int(s.seat) == seat
		if there and s.kind == "strategy":
			there = String(told.get("strategy", "")) == s.text
		elif there and s.text == "":   # taken back: the prompt held no order, and nothing newer has been said since
			there = int(told.get("order_tick", -1)) < 0 and int(s.tick) <= tick
		elif there:
			there = String(told.get("order", "")) == s.text and int(told.get("order_tick", -1)) == int(s.tick)
		if there:
			_line({"type": "seen", "say": s.id, "seat": seat, "decision": decision, "tick": tick, "apply_tick": apply_tick})
		else:
			rest.append(s)
	_open = rest


func close(tick: int) -> void:
	if _f != null:
		_line({"type": "talk_end", "tick": tick})
		_f.close()
		_f = null


func _line(d: Dictionary) -> void:
	if _f != null:
		_f.store_line(JSON.stringify(d, "", false))
		_f.flush()
