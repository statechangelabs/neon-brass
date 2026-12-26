extends RefCounted
## When does the new look give way to the first one by itself (render/foundry/slow_card.gd)? Only for a slow graphics card, never
## for a busy processor, and never against the player's own choice. No window: the pictures' times come from a made-up computer.

var _low := false
var _verdict := []
var _touched := []

func _watch() -> SlowCard:
	_low = false
	_verdict = []
	_touched = []
	var c := SlowCard.new()
	c.half = func(on: bool) -> void:
		_low = on
		_touched.append(on)
	c.decided = func(slow: bool) -> void: _verdict.append(slow)
	return c

## Plays 45 seconds. `card`, `cpu`: what a picture costs each of them; the slower one sets the pace. `counts`: the match is in front.
func _play(card: float, cpu: float, noise := 0.0, counts := func(_t: float) -> bool: return true) -> bool:
	var c := _watch()
	var rng := RandomNumberGenerator.new()
	rng.seed = 4
	var t := 0.0
	while t < 45.0 and _verdict.is_empty():
		var pixels := card * (0.35 if _low else 1.0)       # a quarter of the pixels, and what does not depend on them
		var dt := maxf(pixels, cpu) * (1.0 + noise * rng.randf())
		c.step(dt, counts.call(t))
		t += dt
	c.free()
	return _verdict == [true]

func run(t) -> bool:
	t.check(_play(0.050, 0.010), "20 frames, the graphics card is the brake: back to the first look")
	t.check(not _low, "afterwards it draws at the usual resolution again")
	t.eq(_touched, [true, false, true, false, true, false], "three short looks at half the resolution, and back")
	t.check(_play(0.045, 0.012, 0.5), "the same with uneven pictures")
	t.check(not _play(0.012, 0.050), "20 frames, the processor is the brake: nothing changes")
	t.check(not _play(0.020, 0.045, 0.6), "a busy, uneven processor: nothing changes")
	t.check(not _low, "and the usual resolution is back")
	t.check(not _play(0.045, 0.040), "both are slow: the first look would hardly help, nothing changes")
	t.check(not _play(0.016, 0.010), "60 frames: nothing changes")
	t.check(_touched.is_empty(), "and nobody ever saw a coarser picture")
	t.check(not _play(0.032, 0.010), "31 frames are enough")
	t.check(not _play(0.050, 0.010, 0.0, func(s: float) -> bool: return s < 12.0), "looked at for nine seconds only: no verdict")
	t.check(not _play(0.050, 0.010, 0.0, func(s: float) -> bool: return s < 31.0), "looked away during the test: no verdict")
	t.check(not _low, "and the usual resolution is back then too")
	t.check(not SlowCard.card_is_the_brake([[0.05], [0.02], [0.05], [0.05], [0.05], [0.02]]), "one pair says otherwise: no verdict")
	t.check(not SlowCard.card_is_the_brake([[0.05], [0.02]]), "one pair is not enough")

	# who has the last word
	t.eq(Look.choose(null, false, true), true, "nobody chose, no slow card: the default")
	t.eq(Look.choose(null, true, true), false, "a slow card and no choice: the first look")
	t.eq(Look.choose(true, true, true), true, "the player wants the new graphics: they stay, however slow")
	t.eq(Look.choose(false, false, true), false, "the player wants the first look")
	return true
