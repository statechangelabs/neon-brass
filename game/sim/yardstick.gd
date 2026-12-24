extends RefCounted
## How fast is the sim, whatever else the machine is doing? (sim/selftest.gd, sim/selftest_v2.gd)
## Steps per second say as much about the other programs as about the sim: on a full Mac the same code gave 90 where it gives 4000 alone.
## So a fixed piece of work, the yard, is timed after every few steps. Others slow both alike, and the median of all the pairs
## passes over those in which one of the two was interrupted. What is left is what a step costs: a slower sim still fails, a
## busy machine does not.

const SLICE := 8             # steps between two yards
const GROUND := 1 << 19      # numbers, 2 MB
const YARD_IDLE_US := 1010.0 # one yard on an Apple M3 Max that does nothing else (the least of 1500 measured)


class Cell:
	var x := 0
	var hp := 100
	var tags := {"a": 1}


## The same work every time, of the kinds a step is made of: numbers, arrays, dictionaries, objects, memory.
static func yard(cells: Array, ground: PackedInt32Array) -> int:
	var h := 17
	for i in 3000:   # over the ground as the sim's fog and paths go: this needs memory, which others take away too
		var k := (i * 4099 + h) & (GROUND - 1)
		h = (h * 33 + ground[k]) & 0x7fffffff
		ground[k] = h & 0xff
	for r in 8:
		for i in cells.size():
			var c: Cell = cells[i]
			c.x = (c.x * 31 + i + r) & 0xffff
			if c.x % 7 == 0:
				c.hp = maxi(1, c.hp - 1)
				c.tags["a"] = c.hp
			var d: Cell = cells[(i * 7 + r) % cells.size()]
			h = (h * 33 + absi(c.x - d.x) + int(d.tags["a"])) & 0x7fffffff
	return h


## Runs `step` up to `n` times or until it returns false. {"steps", "ms", "tps": as measured, "alone": as if nothing else ran}
static func measure(n: int, step: Callable) -> Dictionary:
	var cells := []
	for i in 200:
		cells.append(Cell.new())
	var ground := PackedInt32Array()
	ground.resize(GROUND)
	yard(cells, ground)
	var sim_us := 0
	var least := 1 << 60
	var cost := PackedFloat64Array()   # yards per step, one entry per pair
	var done := 0
	while done < n:
		var t0 := Time.get_ticks_usec()
		var k := 0
		while k < SLICE and done + k < n and step.call():
			k += 1
		var t1 := Time.get_ticks_usec()
		yard(cells, ground)
		var y := maxi(1, Time.get_ticks_usec() - t1)
		sim_us += t1 - t0
		done += k
		if k > 0:
			cost.append(float(t1 - t0) / k / y)
			least = mini(least, y)
		if k < SLICE:
			break
	cost.sort()
	var tps := done * 1000000.0 / maxf(1.0, sim_us)
	return {"steps": done, "ms": sim_us / 1000.0, "tps": tps, "yard_us": least, "alone": 1000000.0 / maxf(1e-9, cost[cost.size() / 2] * YARD_IDLE_US) if not cost.is_empty() else 0.0}
