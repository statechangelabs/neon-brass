extends RefCounted
## Only shipped names may be replaced. Keep these lists in step with desktop_bundle.sh.

const OTHER_FILES := "There are other files in the game's folder. Move the game into a folder of its own, then update."
## Keep custom icons, AppleDouble resource forks and arbitrary sidecars. Their contents can belong to the player.
const METADATA := ["desktop.ini", "Thumbs.db", ".DS_Store", ".directory"]
const FILES := {
	"Windows": ["Neon Brass.exe", "Neon Brass.console.exe", "Neon Brass.pck", "README.txt"],
	"Linux": ["neon-brass.x86_64", "neon-brass.pck", "neon-brass.png", "README.txt"],
	"macOS": ["Contents/MacOS/Neon Brass", "Contents/Resources/Neon Brass.pck", "Contents/Resources/icon.icns",
		"Contents/Resources/PrivacyInfo.xcprivacy", "Contents/Info.plist", "Contents/PkgInfo", "Contents/_CodeSignature/CodeResources", "Contents/CodeResources"],
}
const BUNDLE_DIRS := ["Contents", "Contents/MacOS", "Contents/Resources", "Contents/_CodeSignature"]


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


## A previous version may have left a one-time notice for our first launch.
static func take_notice(dir: String) -> String:
	var path := OS.get_user_data_dir().path_join("kept-" + dir.to_lower().sha256_text().left(20) + ".txt")
	if not FileAccess.file_exists(path):
		return ""
	var message := FileAccess.get_file_as_string(path)
	DirAccess.remove_absolute(path)
	return message
