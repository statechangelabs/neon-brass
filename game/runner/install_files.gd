extends RefCounted
## Only shipped names may be replaced. Keep these lists in step with desktop_bundle.sh.

const OTHER_FILES := "There are other files in the game's folder. Move the game into a folder of its own, then update."
## Keep custom icons, AppleDouble resource forks and arbitrary sidecars. Their contents can belong to the player.
const METADATA := ["desktop.ini", "Thumbs.db", ".DS_Store", ".directory"]
const FILES := {
	"Windows": ["Neon Brass.exe", "Neon Brass.console.exe", "Neon Brass.pck", "README.txt"],
	"Linux": ["neon-brass.x86_64", "neon-brass.pck", "neon-brass.png", "README.txt"],
	"macOS": ["Contents/MacOS/Neon Brass", "Contents/Resources/Neon Brass.pck", "Contents/Resources/icon.icns",
		"Contents/Resources/PrivacyInfo.xcprivacy", "Contents/Resources/circuit.json", "Contents/Info.plist", "Contents/PkgInfo",
		"Contents/_CodeSignature/CodeResources", "Contents/CodeResources"],
}
const BUNDLE_DIRS := ["Contents", "Contents/MacOS", "Contents/Resources", "Contents/_CodeSignature"]
const KEPT := "Previous game kept at "


static func game_only(root: String, platform: String = OS.get_name(), files: Array = [], dirs: Array = []) -> bool:
	var parent := DirAccess.open(root.get_base_dir())
	if parent == null or parent.is_link(root.get_file()) or not FILES.has(platform):
		return false
	return _scan(root, "", platform, files, dirs)


static func _scan(root: String, prefix: String, platform: String, files: Array, dirs: Array) -> bool:
	var d := DirAccess.open(root.path_join(prefix))
	if d == null:
		return false
	d.include_hidden = true
	if d.list_dir_begin() != OK:
		return false
	var name := d.get_next()
	while name != "":
		if d.is_link(name):
			return false
		var relative := prefix.path_join(name) if prefix != "" else name
		if d.current_is_dir():
			if platform != "macOS" or relative not in BUNDLE_DIRS or not _scan(root, relative, platform, files, dirs):
				return false
			dirs.append(root.path_join(relative))
		elif name not in METADATA and relative not in FILES[platform]:
			return false
		else:
			files.append(root.path_join(relative))
		name = d.get_next()
	return true


## The Windows helper runs after the game exits. Check again there, including hidden
## entries and reparse points. It removes files individually and only an empty directory.
static func windows_guard() -> String:
	var names := PackedStringArray(FILES.Windows + METADATA)
	return ("$names=@('" + "','".join(names) + "'); "
		+ "function Test-Game($p) { try { "
		+ "if ([IO.File]::GetAttributes($p) -band [IO.FileAttributes]::ReparsePoint) { return $false }; "
		+ "foreach ($f in [IO.Directory]::GetFileSystemEntries($p)) { "
		+ "if (([IO.File]::GetAttributes($f) -band ([IO.FileAttributes]::Directory -bor [IO.FileAttributes]::ReparsePoint)) "
		+ "-or $names -cnotcontains [IO.Path]::GetFileName($f)) { return $false } }; return $true "
		+ "} catch { return $false } }; ")


static func note_path(dir: String) -> String:
	return OS.get_user_data_dir().path_join("kept-" + dir.to_lower().sha256_text().left(20) + ".txt")


static func remember(dir: String, previous: String) -> void:
	var note := FileAccess.open(note_path(dir), FileAccess.WRITE)
	if note != null:
		note.store_string(KEPT + previous)


static func take_notice(dir: String) -> String:
	var path := note_path(dir)
	if not FileAccess.file_exists(path):
		return ""
	var message := FileAccess.get_file_as_string(path)
	DirAccess.remove_absolute(path)
	return message


## Previous attempts have fixed names, sometimes followed by a process number.
## Only a complete game at one of those names qualifies. Leave partial or mixed
## folders for the player. The caller checks again at the moment of removal.
static func abandoned(dir: String, skip: String, platform: String = OS.get_name()) -> Array:
	var parent := DirAccess.open(dir.get_base_dir())
	if parent == null or not FILES.has(platform):
		return []
	var top: String = {"macOS": "Neon Brass.app", "Windows": "Neon Brass", "Linux": "neon-brass"}[platform]
	var prev: String = {"macOS": ".Neon Brass.previous.app", "Windows": dir.get_file() + ".previous", "Linux": ".neon-brass.previous"}[platform]
	var out := []
	parent.include_hidden = true
	for name in parent.get_directories():
		if parent.is_link(name):
			continue
		var path := dir.get_base_dir().path_join(name)
		if path in [dir, skip]:
			continue
		var base := name
		if name.get_extension().is_valid_int():
			base = name.get_basename()
		var staged := base == ".neon-brass-update"
		if not staged and base != prev:
			continue
		if staged:
			var stage := DirAccess.open(path)
			if stage == null:
				continue
			stage.include_hidden = true
			if not stage.get_files().is_empty() or stage.get_directories() != PackedStringArray([top]):
				continue
		var game := path.path_join(top) if staged else path
		var executable: String = FILES[platform][0]
		var pack: String = FILES[platform][2 if platform == "Windows" else 1]
		if game_only(game, platform) and FileAccess.file_exists(game.path_join(executable)) and FileAccess.file_exists(game.path_join(pack)):
			out.append({"game": game, "stage": path if staged else ""})
	return out
