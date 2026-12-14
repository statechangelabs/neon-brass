extends SceneTree
## Bot profiles from the command line (docs/profiles.md, #57). Prints one JSON line.
##
##   godot --headless --path game -s res://ai/dev/profiles_tool.gd -- --list [--dir=<folder>]...
##       every profile the game loads (res://ai/profiles and user://profiles, or the --dir folders), each with the
##       controller config it plays with, and the files that were skipped and why:
##       {"profiles": [{name, file, model, mode, prompt, controller, kind, paid, gguf?, ...}], "errors": [{file, error}]}
##   godot --headless --path game -s res://ai/dev/profiles_tool.gd -- --check=<file.md>
##       validates one file: {"ok": true, "profile": {...}} or {"ok": false, "file", "error"}; exit code 1 when invalid.
## Paths may be absolute or res:// / user://. harness/profiles.py calls this; so does the define-bot skill.

const Profiles = preload("res://ai/bot_profiles.gd")


func _initialize() -> void:
	var dirs: Array = []
	var check := ""
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--dir="):
			dirs.append(_path(a.substr(6)))
		elif a.begins_with("--check="):
			check = _path(a.substr(8))
	if check != "":
		var r: Dictionary = Profiles.load_file(check)
		if not r.ok:
			r["file"] = check
		print(JSON.stringify(r))
		quit(0 if r.ok else 1)
		return
	var all: Dictionary = Profiles.load_all(dirs if not dirs.is_empty() else [Profiles.DIR, Profiles.USER_DIR])
	all["dirs"] = (dirs if not dirs.is_empty() else [Profiles.DIR, Profiles.USER_DIR]).map(func(d): return ProjectSettings.globalize_path(d))
	for p in all.profiles:
		p["file"] = ProjectSettings.globalize_path(String(p.file))
	for e in all.errors:
		e["file"] = ProjectSettings.globalize_path(String(e.file))
	print(JSON.stringify(all))
	quit(0)


## A relative path is taken from the directory Godot was started in (the repo root for harness calls).
func _path(p: String) -> String:
	if p.begins_with("res://") or p.begins_with("user://") or p.is_absolute_path():
		return p
	return OS.get_environment("PWD").path_join(p).simplify_path()
