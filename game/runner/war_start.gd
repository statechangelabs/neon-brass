extends RefCounted
## A match that begins in the middle of a war (docs/warlord.md): the same rules, a full chest, more workers, room for a
## larger army, two workers at a node, and masts that pay four times, so that there is something to fight for at several places. It is only a set of
## the per-match overrides every config may carry in "rules"; a config without them stays exactly what it was.

const RULES := {"start_brass": 4000, "start_workers": 14, "pop_max": 100, "node_miners": 2, "mast": {"income": 20, "capture_ticks": 200}}


static func apply(cfg: Dictionary) -> Dictionary:
	var r: Dictionary = RULES.duplicate(true)
	if cfg.get("rules") is Dictionary:
		r.merge(cfg.rules, true)
	cfg["rules"] = r
	return cfg
