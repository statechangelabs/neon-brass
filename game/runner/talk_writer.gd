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
var _open := {}   # seat -> {revision -> say id}. Strategy has revision -1.


static func path_for(trace_path: String) -> String:
	return trace_path.trim_suffix(".jsonl") + ".talk.ndjson"


func open(trace_path: String, match_id: String) -> bool:
	U.ensure_dir_for(trace_path)
	_f = FileAccess.open(path_for(trace_path), FileAccess.WRITE)
	_line({"type": "talk_start", "talk_v": VERSION, "match_id": match_id})
	return _f != null


func say(from: String, seat: int, kind: String, text: String, tick: int, revision: int = -1) -> void:
	var id := "t%d" % _n
	_n += 1
	_open.get_or_add(seat, {})[revision] = id
	_line({"type": "say", "id": id, "tick": tick, "from": from, "to": [seat], "heard_by": [seat], "kind": kind, "text": text})


## A new order may arrive while the prompt is in flight. Only retire revisions through the
## one actually present in this prompt, including a withdrawal with no text.
func seen(seat: int, decision: String, tick: int, apply_tick: int, told: Dictionary) -> void:
	if told.get("tick", -1) != tick or not _open.has(seat):
		return
	var pending: Dictionary = _open[seat]
	var current: int = told.revision
	for rev in pending.keys():
		if rev > current:
			continue
		if rev == current or (rev == -1 and told.strategy != ""):
			_line({"type": "seen", "say": pending[rev], "seat": seat, "decision": decision, "tick": tick, "apply_tick": apply_tick})
		pending.erase(rev)


func close(tick: int, final_hash_hex: String) -> void:
	if _f != null:
		_line({"type": "talk_end", "tick": tick, "final_hash_hex": final_hash_hex})
		_f.close()
		_f = null


func _line(d: Dictionary) -> void:
	if _f != null:
		_f.store_line(JSON.stringify(d, "", false))
