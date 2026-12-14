class_name VoiceAudio
extends RefCounted
## Audio helpers for voice orders (docs/voice.md): microphone frames to 16 kHz mono floats, WAV encoding, levels.
## Whisper wants 16 kHz mono; the microphone runs at the mix rate (44.1 or 48 kHz), usually stereo.

const RATE := 16000


## Stereo frames (AudioServer.get_input_frames) to mono floats.
static func to_mono(frames: PackedVector2Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(frames.size())
	for i in frames.size():
		out[i] = (frames[i].x + frames[i].y) * 0.5
	return out


## RMS level of `s` (0..1).
static func rms(s: PackedFloat32Array, from: int = 0, to: int = -1) -> float:
	if to < 0:
		to = s.size()
	if to <= from:
		return 0.0
	var acc := 0.0
	for i in range(from, to):
		acc += s[i] * s[i]
	return sqrt(acc / float(to - from))


## 16-bit PCM mono WAV of `s` (floats in -1..1) at `rate`.
static func wav_bytes(s: PackedFloat32Array, rate: int = RATE) -> PackedByteArray:
	var n := s.size()
	var b := PackedByteArray()
	b.resize(44 + n * 2)
	b.encode_u32(0, 0x46464952)        # "RIFF"
	b.encode_u32(4, 36 + n * 2)
	b.encode_u32(8, 0x45564157)        # "WAVE"
	b.encode_u32(12, 0x20746d66)       # "fmt "
	b.encode_u32(16, 16)
	b.encode_u16(20, 1)                # PCM
	b.encode_u16(22, 1)                # mono
	b.encode_u32(24, rate)
	b.encode_u32(28, rate * 2)
	b.encode_u16(32, 2)
	b.encode_u16(34, 16)
	b.encode_u32(36, 0x61746164)       # "data"
	b.encode_u32(40, n * 2)
	for i in n:
		b.encode_s16(44 + i * 2, clampi(int(round(s[i] * 32767.0)), -32768, 32767))
	return b


## Reads a PCM WAV (8/16/24/32-bit int or 32-bit float, any channels and rate) into mono floats.
## Returns {"ok", "samples": PackedFloat32Array, "rate": int, "error"}. Used by the fake microphone in checks.
static func read_wav(path: String) -> Dictionary:
	var b := FileAccess.get_file_as_bytes(path)
	if b.size() < 44 or b.slice(0, 4).get_string_from_ascii() != "RIFF" or b.slice(8, 12).get_string_from_ascii() != "WAVE":
		return {"ok": false, "error": "not a WAV file: " + path}
	var pos := 12
	var fmt_tag := 0
	var channels := 1
	var rate := RATE
	var bits := 16
	while pos + 8 <= b.size():
		var id := b.slice(pos, pos + 4).get_string_from_ascii()
		var size := b.decode_u32(pos + 4)
		var body := pos + 8
		if id == "fmt ":
			fmt_tag = b.decode_u16(body)
			channels = maxi(1, b.decode_u16(body + 2))
			rate = b.decode_u32(body + 4)
			bits = b.decode_u16(body + 14)
		elif id == "data":
			var bps := bits / 8
			var frames := mini(size, b.size() - body) / (bps * channels)
			var out := PackedFloat32Array()
			out.resize(frames)
			for f in frames:
				var acc := 0.0
				for c in channels:
					var at := body + (f * channels + c) * bps
					var v := 0.0
					if fmt_tag == 3 and bits == 32:
						v = b.decode_float(at)
					elif bits == 16:
						v = b.decode_s16(at) / 32768.0
					elif bits == 8:
						v = (b[at] - 128) / 128.0
					elif bits == 24:
						var x := b[at] | (b[at + 1] << 8) | (b[at + 2] << 16)
						if x & 0x800000:
							x -= 0x1000000
						v = x / 8388608.0
					elif bits == 32:
						v = b.decode_s32(at) / 2147483648.0
					acc += v
				out[f] = acc / channels
			return {"ok": true, "samples": out, "rate": rate, "error": ""}
		pos = body + size + (size & 1)
	return {"ok": false, "error": "WAV has no data chunk: " + path}


## Streaming resampler to 16 kHz (box-filter average, then linear interpolation). Keeps its phase across calls,
## so microphone chunks of any size join without clicks.
class Resampler extends RefCounted:
	var src_rate: float
	var dst_rate: float
	var _pos := 0.0                       # position of the next output sample, in source samples
	var _tail := PackedFloat32Array()     # source samples kept from the previous chunk
	var _box := 1

	func _init(p_src_rate: float, p_dst_rate: float = 16000.0) -> void:
		src_rate = maxf(1.0, p_src_rate)
		dst_rate = maxf(1.0, p_dst_rate)
		_box = maxi(1, int(floor(src_rate / dst_rate)))

	func process(chunk: PackedFloat32Array) -> PackedFloat32Array:
		var s := _tail.duplicate()
		s.append_array(chunk)
		var out := PackedFloat32Array()
		if is_equal_approx(src_rate, dst_rate):
			_tail = PackedFloat32Array()
			return s
		var step := src_rate / dst_rate
		var n := s.size()
		while _pos + 1.0 + _box < n:
			var i := int(_pos)
			var fr := _pos - i
			var a := _avg(s, i)
			var b := _avg(s, i + 1)
			out.append(a + (b - a) * fr)
			_pos += step
		var keep := int(_pos)
		_tail = s.slice(keep)
		_pos -= keep
		return out

	func _avg(s: PackedFloat32Array, i: int) -> float:
		if _box == 1:
			return s[i]
		var acc := 0.0
		for k in _box:
			acc += s[i + k]
		return acc / _box
