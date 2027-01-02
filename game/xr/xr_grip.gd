class_name XrGripGate
extends RefCounted
## Grip/squeeze gate for one hand, from Degrees of Freedom _grips() (headset.gd).
## On a Valve Index, resting fingers already read as a closed hand (grip ~ 1),
## so holding the battle needs a real squeeze, read from grip_force. Other
## controllers use their grip value. Thresholds have hysteresis so a hand on
## the edge does not chatter; a resting hand never grabs.

const INDEX_SQUEEZE := 1.8
const DOWN := 0.7
const UP := 0.45
const INDEX_PROFILE_PART := "index"

var held := false


func _init() -> void:
	held = false


## `profile` is the controller's interaction profile string; it contains
## "index" on a Valve Index. `grip` and `force` are the raw input values.
func update(grip: float, force: float, profile: String) -> bool:
	var is_index := profile.to_lower().contains(INDEX_PROFILE_PART)
	var value := force * INDEX_SQUEEZE if is_index else grip
	held = value > (UP if held else DOWN)
	return held


func reset() -> void:
	held = false


static func profile_is_index(profile: String) -> bool:
	return profile.to_lower().contains(INDEX_PROFILE_PART)
