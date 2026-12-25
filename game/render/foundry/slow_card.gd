class_name SlowCard
extends Node
## A weak graphics card must not leave its player with twenty frames a second and no word (docs/new-look.md). It watches the first
## half minute of a match in the new look. If that stays under SLOW frames a second, it finds out whose fault it is: three times it
## draws at half the resolution for a moment. A graphics card at its limit is then much faster, a busy processor is not. If it was
## the card, the first look comes back from the next match on, and one line says so and where to turn the new graphics on again.
## Whoever has chosen in the settings is never overruled: then nobody watches.

const SLOW := 30.0          # frames a second
const FROM := 3.0           # seconds of a match that do not count: it is still loading
const UNTIL := 30.0
const ENOUGH := 18.0        # so many seconds must have been seen, in front and at normal speed
const TURN := 0.8           # seconds at one resolution, then the other
const PAIRS := 3
const SETTLE := 0.2         # at the start of a turn, which are still the other's
const HELPS := 0.72         # a quarter of the pixels in less than this share of the time: the card was the brake
const SAYS := "Your graphics card is slow with the new graphics.\nFrom the next match on you get the first look.\nTo turn them on again: Settings › New graphics"

var half := func(_on: bool) -> void: pass          # draws at half the resolution, or as before
var decided := func(_slow_card: bool) -> void: pass
var fps := 0.0

var _t := 0.0
var _seen := 0.0
var _frames := 0
var _turn := -1             # -1 = watching, 0, 2, 4 = as it is, 1, 3, 5 = at half resolution
var _in_turn := 0.0
var _times: Array = []      # of each turn, the time its pictures took
var _over := false

## One picture that took `seconds`. `counts`: the match is in front, not paused, at normal speed.
func step(seconds: float, counts: bool) -> void:
	if _over:
		return
	_t += seconds
	if _turn < 0:
		if counts and _t > FROM:
			_seen += seconds
			_frames += 1
		if _t < UNTIL:
			return
		fps = _frames / maxf(_seen, 0.001)
		if _seen < ENOUGH or fps >= SLOW:
			_end(false)
			return
		_turn = 0
		_in_turn = 0.0
		_times = [[]]
		return
	if not counts:                                  # looked away in the middle of it: no verdict
		_end(false)
		return
	_in_turn += seconds
	if _in_turn > SETTLE:
		(_times[_turn] as Array).append(seconds)
	if _in_turn < TURN:
		return
	_turn += 1
	_in_turn = 0.0
	if _turn == PAIRS * 2:
		_end(card_is_the_brake(_times))
		return
	_times.append([])
	half.call(_turn % 2 == 1)

func _end(slow_card: bool) -> void:
	_over = true
	if _turn >= 0:
		half.call(false)
	decided.call(slow_card)

static func _middle(l: Array) -> float:
	var s := l.duplicate()
	s.sort()
	return s[s.size() / 2] if not s.is_empty() else 0.0

## `times`: of each turn the seconds its pictures took, at full and at half resolution by turns. Every pair has to say the same,
## so that something else that kept the computer busy for a second does not decide it.
static func card_is_the_brake(times: Array) -> bool:
	for i in range(0, times.size() - 1, 2):
		var full := _middle(times[i])
		var low := _middle(times[i + 1])
		if full <= 0.0 or low <= 0.0 or low > full * HELPS:
			return false
	return times.size() >= PAIRS * 2

# ------------------------------------------------------------------ in a match
## Watches the match of this screen, if there is anything to watch for.
static func watch(g: Node, driver: Node, say: Callable) -> void:
	if not Look.on("foundry") or Settings.has_value("render", "foundry") or DisplayServer.get_name() == "headless":
		return
	for a in OS.get_cmdline_user_args():                # pictures, films and tests are no player's match
		if a.begins_with("--look") or a.begins_with("--screenshot") or a.begins_with("--ui-") or a.begins_with("--movie"):
			return
	if OS.has_feature("movie"):
		return
	var c := SlowCard.new()
	g.add_child(c)
	var root := g.get_tree().root
	var usual := [1.0]
	c.half = func(on: bool) -> void:
		if on:
			usual[0] = root.scaling_3d_scale
		root.scaling_3d_scale = usual[0] * 0.5 if on else usual[0]
	usual[0] = root.scaling_3d_scale
	c.decided = func(slow_card: bool) -> void:
		if slow_card:
			Settings.save_value("render", "slow_card", true)
			Look.from_next_world()
			say.call(SAYS)
		c.queue_free()
	c._ask = func() -> bool: return root.has_focus() and not bool(driver.get("paused")) and float(driver.get("speed")) <= 1.5

var _ask := Callable()
var _last := 0
func _process(_delta: float) -> void:
	var now := Time.get_ticks_usec()                   # by the clock: the engine's own delta is smoothed
	if _last > 0 and _ask.is_valid():
		step((now - _last) / 1e6, bool(_ask.call()))
	_last = now
