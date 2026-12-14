class_name VoiceSegmenter
extends RefCounted
## Cuts 16 kHz mono audio into utterances (docs/voice.md). An energy detector with an adaptive noise floor:
## speech starts after `start_ms` above the threshold, and the utterance ends after `pause_ms` below it. While
## speech goes on, a "partial" event every `partial_ms` carries the audio so far (for the live transcript).
## Push-to-talk (ptt_begin / ptt_end) records everything between the two calls instead.
## push(samples) returns the events it produced:
##   {"type": "start"}
##   {"type": "partial", "audio": PackedFloat32Array}
##   {"type": "end", "audio": PackedFloat32Array, "ms": int}
##   {"type": "discard", "why": String}      too short (a click, a cough)

const RATE := 16000
const FRAME := 320                   # 20 ms

var start_ms := 80                   # above the threshold this long to start
var pause_ms := 800                  # below it this long to end ("the speaker pauses")
var min_speech_ms := 250             # shorter utterances are discarded
var max_ms := 15000                  # longer ones are cut here
var preroll_ms := 300                # audio kept from before the start
var partial_ms := 1000
var min_level := 0.012               # absolute floor of the threshold (RMS)
var floor_mult := 3.0                # threshold = max(min_level, noise floor * floor_mult)

var noise := 0.004                   # adaptive noise floor (RMS)
var level := 0.0                     # RMS of the last frame (for a meter)
var speaking := false
var ptt := false

var _pending := PackedFloat32Array() # samples not yet framed
var _pre := PackedFloat32Array()     # rolling pre-roll
var _utt := PackedFloat32Array()     # current utterance
var _above := 0                      # consecutive loud frames (before start)
var _below := 0                      # consecutive quiet frames (during speech)
var _voiced := 0                     # loud frames in the current utterance
var _since_partial := 0


func threshold() -> float:
	return maxf(min_level, noise * floor_mult)


func reset() -> void:
	_pending = PackedFloat32Array()
	_pre = PackedFloat32Array()
	_utt = PackedFloat32Array()
	speaking = false
	ptt = false
	_above = 0
	_below = 0
	_voiced = 0
	_since_partial = 0


func push(samples: PackedFloat32Array) -> Array:
	var events: Array = []
	_pending.append_array(samples)
	var off := 0
	while off + FRAME <= _pending.size():
		_frame(_pending.slice(off, off + FRAME), events)
		off += FRAME
	_pending = _pending.slice(off)
	return events


## Push-to-talk: record from now until ptt_end(), whatever the level.
func ptt_begin() -> Array:
	var events: Array = []
	if speaking and not ptt:
		return events   # already in an utterance: it simply continues under PTT
	ptt = true
	speaking = true
	_utt = _pre.duplicate()
	_voiced = 0
	_below = 0
	_since_partial = 0
	events.append({"type": "start"})
	return events


func ptt_end() -> Array:
	var events: Array = []
	if not ptt:
		return events
	ptt = false
	_finish(events, true)
	return events


func _frame(f: PackedFloat32Array, events: Array) -> void:
	level = VoiceAudio.rms(f)
	var loud := level > threshold()
	if not speaking:
		_pre.append_array(f)
		var keep := preroll_ms * RATE / 1000
		if _pre.size() > keep:
			_pre = _pre.slice(_pre.size() - keep)
		if loud:
			_above += 1
		else:
			_above = 0
			# adapt to the room only while nobody speaks (fast down, slow up)
			noise = lerpf(noise, level, 0.2 if level < noise else 0.02)
		if _above * FRAME * 1000 / RATE >= start_ms:
			speaking = true
			_utt = _pre.duplicate()
			_voiced = _above
			_below = 0
			_since_partial = 0
			_above = 0
			events.append({"type": "start"})
		return
	_utt.append_array(f)
	_since_partial += FRAME
	if loud or level > threshold() * 0.7:
		_voiced += 1 if loud else 0
		_below = 0
	else:
		_below += 1
	if _since_partial * 1000 / RATE >= partial_ms:
		_since_partial = 0
		events.append({"type": "partial", "audio": _utt.duplicate()})
	var ms := _utt.size() * 1000 / RATE
	if not ptt and _below * FRAME * 1000 / RATE >= pause_ms:
		_finish(events, false)
	elif ms >= max_ms:
		ptt = false
		_finish(events, true)


func _finish(events: Array, keep_tail: bool) -> void:
	speaking = false
	var audio := _utt
	if not keep_tail:
		# drop most of the trailing silence, keep 200 ms
		var cut := maxi(0, _below * FRAME - RATE / 5)
		audio = _utt.slice(0, _utt.size() - cut)
	var voiced_ms := _voiced * FRAME * 1000 / RATE
	_utt = PackedFloat32Array()
	_pre = PackedFloat32Array()
	_below = 0
	if voiced_ms < min_speech_ms:
		events.append({"type": "discard", "why": "too short (%d ms of speech)" % voiced_ms})
		return
	events.append({"type": "end", "audio": audio, "ms": audio.size() * 1000 / RATE})
