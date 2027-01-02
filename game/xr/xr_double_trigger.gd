class_name XrDoubleTrigger
extends RefCounted
## Trigger gesture for one hand or both: a single pull does nothing on the
## battlefield, two quick pulls at the same thing jump there (Degrees of Freedom
## _goes_down / _pressed / _one_press). The first pull starts a DOUBLE_S window
## on release; a second pull within it, by the same hand within SAME_AT_DEG of
## the first aim, returns "jump" with the target captured on the first release.
## A pull that starts and ends on a board is a click ("click"), never a jump.
##
## The rig feeds this from the controllers each frame; tests drive the same
## methods directly with fixed times.

signal jumped(target: Variant)

var first: Dictionary = {}        ## {x, way, h, left}
var pressed := [0.0, 0.0]         ## how long each trigger has been down
var spent := [false, false]       ## this pull has done its work already
var board_touch := [false, false]
var hand_down := [false, false]


static func _trigger_down(value: float, was_down: bool) -> bool:
	return value > (XrTabletopMath.TRIGGER_UP if was_down else XrTabletopMath.TRIGGER_DOWN)


## Feed raw trigger values for both hands. `on_down(h)` fires the frame a
## trigger crosses the pull threshold, `on_up(h)` when it is released.
func poll(triggers: Array, delta: float, on_down: Callable, on_up: Callable) -> void:
	for h in 2:
		var value := float(triggers[h]) if h < triggers.size() else 0.0
		var now_down := _trigger_down(value, hand_down[h])
		if now_down:
			if pressed[h] == 0.0:
				hand_down[h] = true
				on_down.call(h)
			pressed[h] += delta
		else:
			if pressed[h] > 0.0 and not spent[h]:
				on_up.call(h)
			hand_down[h] = false
			pressed[h] = 0.0
			spent[h] = false
	tick(delta)


## The window closes after DOUBLE_S of the trigger being released. A pull that
## waited past it is only a single press and does nothing here.
func tick(delta: float) -> void:
	if first.is_empty():
		return
	first.left = float(first.left) - delta
	if first.left <= 0.0 and pressed[int(first.h)] == 0.0:
		first = {}


## A pull went down on hand `h`. If a first pull is pending and this hand is
## aiming within SAME_AT_DEG, returns the target to jump to and consumes the
## gesture; else null.
func down(h: int, aim_way: Vector3, on_board: bool) -> Variant:
	if on_board:
		board_touch[h] = true
		return null
	board_touch[h] = false
	if first.is_empty() or int(first.h) != h:
		return null
	var was: Vector3 = first.way
	if was.length() < 0.5:
		return null
	var moved := rad_to_deg(was.angle_to(aim_way))
	if moved > XrTabletopMath.SAME_AT_DEG:
		return null
	var target: Variant = first.x
	first = {}
	spent[h] = true
	jumped.emit(target)
	return target


## A pull was released on hand `h`. A release that started on the console is a
## click on the board and never arms the jump. Otherwise, if the hand points at
## something, the jump window opens.
func up(h: int, aim_way: Vector3, target: Variant, on_board: bool) -> void:
	if board_touch[h] or on_board:
		board_touch[h] = false
		return
	if target == null:
		return
	first = {"x": target, "way": aim_way, "h": h, "left": XrTabletopMath.DOUBLE_S}


func reset() -> void:
	first = {}
	pressed = [0.0, 0.0]
	spent = [false, false]
	board_touch = [false, false]
	hand_down = [false, false]


func pending() -> bool:
	return not first.is_empty()
