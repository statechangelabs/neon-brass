class_name Credits
extends RefCounted
## Credits text. Prefers the live block in <repo>/ASSETS.md (between the
## CREDITS-BEGIN/END markers) when running from the source tree, else the copy in
## res://ui/credits.txt (kept in sync by the UI lane; required for CC-BY items).

static func text() -> String:
	var out := ""
	var md := ProjectSettings.globalize_path("res://").path_join("../ASSETS.md").simplify_path()
	if FileAccess.file_exists(md):
		var s := FileAccess.get_file_as_string(md)
		var a := s.find("<!-- CREDITS-BEGIN -->")
		var b := s.find("<!-- CREDITS-END -->")
		if a >= 0 and b > a:
			out = s.substr(a + 23, b - a - 23).replace("```", "").strip_edges()
	if out == "" and FileAccess.file_exists("res://ui/credits.txt"):
		out = FileAccess.get_file_as_string("res://ui/credits.txt").strip_edges()
	var head := "NEON BRASS — an original steampunk + neon RTS.\nGame code: the Neon Brass contributors.\n\n"
	return head + (out if out != "" else "(credits file missing)") + "\n\n" + engine()

## The engine and what it is made of, as its license asks: its own notice in full, its parts with their licenses by name.
static func engine() -> String:
	var parts: PackedStringArray = []
	for c: Dictionary in Engine.get_copyright_info():
		var kinds: PackedStringArray = []
		for p: Dictionary in c.parts:
			if not kinds.has(str(p.license)):
				kinds.append(str(p.license))
		parts.append("  %s — %s" % [c.name, ", ".join(kinds)])
	return "BUILT WITH GRATITUDE WITH GODOT\ngodotengine.org\n\n%s\n\nGodot Engine is made of these parts; their notices are at godotengine.org/license:\n%s" % [Engine.get_license_text().strip_edges(), "\n".join(parts)]
