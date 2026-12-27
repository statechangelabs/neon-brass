extends RefCounted
## The rules a match changes for itself: "rules" in its config (docs/spec-v2.md §1). The sim plays by them, and everybody
## who names a rule reads them from here: a model's prompt (AiGameRules), and the texts on the screen (GameData).

## `base` with `own` put over it, one level deep: {"mast": {"income": 20}} keeps the other mast rules. Neither is changed.
static func merged(base: Dictionary, own: Dictionary) -> Dictionary:
	var out := base.duplicate()
	for k in own:
		if out.get(k) is Dictionary and own[k] is Dictionary:
			out[k] = out[k].duplicate()
			out[k].merge(own[k], true)
		else:
			out[k] = own[k]
	return out


## What of `own` is not already so in `base`, in the same form; numbers from a JSON file come back whole.
static func changed(base: Dictionary, own: Dictionary) -> Dictionary:
	var out := {}
	for k in own:
		var v: Variant = own[k]
		if base.get(k) is Dictionary and v is Dictionary:
			v = changed(base[k], v)
			if not v.is_empty():
				out[k] = v
		elif not _same(base.get(k), v):
			out[k] = int(v) if v is float and v == floorf(v) else v
	return out


static func _same(a: Variant, b: Variant) -> bool:
	if (a is int or a is float) and (b is int or b is float):
		return float(a) == float(b)
	return typeof(a) == typeof(b) and a == b
