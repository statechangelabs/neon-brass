class_name Updater
extends RefCounted
## Desktop auto-update (#104, docs/downloads.md): ask the site whether a newer version exists,
## and, only when the player says so, download this platform's package, check its size and
## SHA-256 against the manifest, and swap it in for the running install.
##
## Rules this file keeps:
##   * One check per launch, one HTTPS GET of /download/latest.json, no identifiers: no version,
##     no machine id, no cookie, a fixed User-Agent.
##   * Only desktop exports check (OS.has_feature("template")), never headless, never the browser
##     build, never a source checkout, never when the game was started with command-line flags.
##   * A package is asked for only at the host the manifest came from, as a path under /download/files/.
##     That host may send the game on to the storage where the file lies: over https, to a host of
##     PACKAGE_HOSTS, a few times in a row. What arrives counts only when its size and SHA-256 are the
##     manifest's. The manifest itself is never taken from elsewhere: a redirect there is refused.
##   * The running game uses system tools to unpack verified packages
##     into an isolated staging folder beside the install. Only the installed game is launched.
##     Any failure before the swap leaves the install exactly as it was.
##   * NB_UPDATE_URL (tests only; normal players never set it) points the check at a local server.

const InstallFiles = preload("res://runner/install_files.gd")
const _Http = preload("res://ai/net/ai_http.gd")

## Every copy keeps the address it was built with, so an address given up strands the copies that ask it.
## Versions 0.1.2 to 0.1.19 ask https://neonbrass.rakheja.xyz and follow no redirect.
const MANIFEST_URL := "https://neonbrass.statechange.ai/download/latest.json"
const DOWNLOAD_PAGE := "https://neonbrass.statechange.ai/#download"
const PACKAGE_REDIRECTS := 3
## Where a package may lie. Like the address above, a copy keeps this list for good, so it also holds the older site, to which
## the new one can lead back, and a name of our own that is not in use, for a storage we may move to one day.
const PACKAGE_HOSTS := [
	"neonbrass.statechange.ai",
	"neon-brass-releases.nyc3.digitaloceanspaces.com",
	"neonbrass.rakheja.xyz",
	"files.neonbrass.statechange.ai",
]
const BUILD_INFO := "res://build_info.json"
const UPDATE_DIR := "user://update"
const MAX_PACKAGE_BYTES := 600 * 1024 * 1024
const FILE_NAME_RE := "^neon-brass-[0-9A-Za-z._-]+\\.(zip|tar\\.gz)$"
const STAGE_NAME := ".neon-brass-update-"

static var _checked := false


# ---------------------------------------------------------------------------
# Whether to check
# ---------------------------------------------------------------------------

## The test override of the manifest URL; empty in normal play.
static func override_url() -> String:
	return OS.get_environment("NB_UPDATE_URL").strip_edges()


static func manifest_url() -> String:
	var o := override_url()
	if o == "":
		return MANIFEST_URL
	# An override is for tests: https anywhere, or plain http to this machine.
	var u := _Http.parse_url(o)
	if u.scheme == "https" or (u.scheme == "http" and u.host in ["127.0.0.1", "localhost"]):
		return o
	return MANIFEST_URL


## The Settings page shows its switch only where the check can run.
static func available() -> bool:
	return not OS.has_feature("web") and OS.has_feature("template")


static func enabled_in_settings() -> bool:
	return bool(Settings.get_value("updates", "check", true))


## True when this launch should check (and then marks the launch as checked, so a second
## call, e.g. after a match returns to the menu, says no).
static func should_check() -> bool:
	return check_launch(OS.has_feature("web") or DisplayServer.get_name() == "headless",
			OS.has_feature("template"), not OS.get_cmdline_user_args().is_empty())


static func check_launch(background: bool, packaged: bool, has_args: bool) -> bool:
	if _checked or background or not enabled_in_settings():
		return false
	if override_url() == "" and (not packaged or has_args):
		return false
	_checked = true
	return true


static func current_version() -> String:
	var info: Variant = JSON.parse_string(FileAccess.get_file_as_string(BUILD_INFO)) if FileAccess.file_exists(BUILD_INFO) else null
	return str(info.get("version", "")) if info is Dictionary else ""


## What the menu shows: "v0.1.12", or "development build" outside a packaged game.
static func version_label() -> String:
	var v := current_version()
	return "v" + v if v != "" else "development build"


static func platform_key() -> String:
	match OS.get_name():
		"macOS":
			return "mac"
		"Windows":
			return "windows" if Engine.get_architecture_name() == "x86_64" else ""
		"Linux":
			return "linux" if Engine.get_architecture_name() == "x86_64" else ""
	return ""


# ---------------------------------------------------------------------------
# Versions
# ---------------------------------------------------------------------------

## "0.1.12" (a leading v and a "-suffix" / "+suffix" are ignored) -> [0, 1, 12]; [] when it is not x.y.z.
static func parse_version(v: String) -> Array:
	var s := v.strip_edges().trim_prefix("v")
	for sep in ["-", "+"]:
		var i := s.find(sep)
		if i >= 0:
			s = s.substr(0, i)
	var parts := s.split(".")
	if parts.size() != 3:
		return []
	var out: Array = []
	for p in parts:
		if p == "" or p.length() > 9 or not p.is_valid_int():
			return []
		out.append(int(p))
	return out


static func is_prerelease(v: String) -> bool:
	return v.contains("-") or v.contains("+")


## Is `latest` a newer version than `current`? A game with no version (a checkout in a test) is older than any release,
## and a pre-release label (1.2.3-preview.abc) is older than the release it leads up to.
static func is_newer(latest: String, current: String) -> bool:
	var a := parse_version(latest)
	if a.is_empty() or is_prerelease(latest):
		return false
	var b := parse_version(current)
	if b.is_empty():
		return true
	for i in 3:
		if a[i] != b[i]:
			return a[i] > b[i]
	return is_prerelease(current)


# ---------------------------------------------------------------------------
# The manifest
# ---------------------------------------------------------------------------

## Validate a parsed manifest. Returns {"ok", "update", "version", "file": {name, size, sha256, url}, "error"}.
## `url` is absolute, on the manifest's own host. `file` is empty when there is nothing newer or this
## platform has no package.
static func evaluate(manifest: Variant, from_url: String, current: String, platform: String) -> Dictionary:
	var out := {"ok": false, "update": false, "version": "", "file": {}, "error": ""}
	if not (manifest is Dictionary):
		out.error = "The update information could not be read."
		return out
	var version := str(manifest.get("version", ""))
	if parse_version(version).is_empty():
		out.error = "The update information has no usable version."
		return out
	out.version = version
	out.ok = true
	if not is_newer(version, current) or platform == "":
		return out
	var files: Variant = manifest.get("files", {})
	var f: Variant = files.get(platform) if files is Dictionary else null
	if not (f is Dictionary):
		return out  # no package for this platform: nothing to offer
	var name := str(f.get("name", ""))
	var rel := str(f.get("url", ""))
	var sha := str(f.get("sha256", "")).to_lower()
	var size := int(f.get("size", 0))
	var re := RegEx.create_from_string(FILE_NAME_RE)
	var sha_re := RegEx.create_from_string("^[0-9a-f]{64}$")
	if re.search(name) == null or sha_re.search(sha) == null or size <= 0 or size > MAX_PACKAGE_BYTES:
		out.ok = false
		out.error = "The update information for this system is not valid."
		return out
	# Only a path on the host the manifest came from.
	var want := "/download/files/%s/%s" % [version, name]
	if rel != want or rel.contains("..") or rel.contains("//") or rel.contains("?") or rel.contains("#"):
		out.ok = false
		out.error = "The update points somewhere other than the Neon Brass site."
		return out
	out.update = true
	out.file = {"name": name, "size": size, "sha256": sha, "url": _Http.parse_url(from_url).origin + rel}
	return out


## One GET of the manifest. Returns evaluate()'s dictionary; {"ok": false, "offline": true} when the site cannot be reached.
static func check(url: String = "") -> Dictionary:
	var u := url if url != "" else manifest_url()
	var r: Dictionary = await _Http.request(HTTPClient.METHOD_GET, u,
		PackedStringArray(["Accept: application/json", "User-Agent: NeonBrass"]), "", {"timeout_ms": 8000, "max_redirects": 0})
	if not r.ok:
		return {"ok": false, "update": false, "offline": true, "error": str(r.get("error", "")), "version": "", "file": {}}
	return evaluate(_Http.parse_json(r.body), u, current_version(), platform_key())


# ---------------------------------------------------------------------------
# Download and verify
# ---------------------------------------------------------------------------

static func staging_root() -> String:
	return ProjectSettings.globalize_path(UPDATE_DIR)


## Where a redirect from `from` leads, when a package may come from there; "" when not. Only a server on this machine,
## which only a test asks (override_url), may lead to this machine, and then without https.
static func redirect_target(from: String, location: String) -> String:
	var old := _Http.parse_url(from)
	var to: String = old.origin + location if location.begins_with("/") else location
	var u := _Http.parse_url(to)
	if u.scheme == "https" and u.port == 443 and u.host in PACKAGE_HOSTS:
		return to
	if old.scheme == "http" and u.scheme == "http" and old.host == "127.0.0.1" and u.host == "127.0.0.1":
		return to
	return ""


## Download `file` (from evaluate()) into the update folder and verify its size and SHA-256.
## progress(done, total) is called as bytes arrive; abort() -> bool cancels. Returns {"ok", "path", "error"}; on any
## failure the partial file is deleted.
static func download(file: Dictionary, progress := Callable(), abort := Callable(), folder := "") -> Dictionary:
	var dir := folder if not folder.is_empty() else staging_root().path_join(_token())
	if DirAccess.make_dir_recursive_absolute(dir) != OK:
		return _fail("The download folder could not be created.")
	var result: Dictionary = await _receive(file, progress, abort, dir)
	if not result.ok:
		DirAccess.remove_absolute(dir)
	return result


static func _receive(file: Dictionary, progress: Callable, abort: Callable, dir: String) -> Dictionary:
	var size := int(file.size)
	var final_path := dir.path_join(str(file.name))
	var part := final_path + ".part"
	var f := FileAccess.open(part, FileAccess.WRITE)
	if f == null:
		return {"ok": false, "path": "", "error": "The update could not be saved to disk."}
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	var st := {"n": 0, "over": false, "write_failed": false}
	var on_chunk := func(c: PackedByteArray) -> void:
		st.n += c.size()
		if st.n > size:
			st.over = true
			return
		if st.write_failed or not f.store_buffer(c) or f.get_error() != OK:
			st.write_failed = true
			return
		ctx.update(c)
		if progress.is_valid():
			progress.call(st.n, size)
	var should_abort := func() -> bool:
		return st.over or st.write_failed or (abort.is_valid() and abort.call())
	var url := str(file.url)
	var r: Dictionary = {}
	for hop in PACKAGE_REDIRECTS + 1:
		r = await _Http.request(HTTPClient.METHOD_GET, url, PackedStringArray(["User-Agent: NeonBrass"]), "",
			{"timeout_ms": 30 * 60 * 1000, "max_redirects": 0, "on_chunk": on_chunk, "should_abort": should_abort})
		if not int(r.get("status", 0)) in [301, 302, 303, 307, 308]:
			break
		if hop == PACKAGE_REDIRECTS:
			r.error = "sent on too often"
			break
		url = redirect_target(url, str(r.headers.get("location", "")))
		if url == "":
			r.error = "sent on to somewhere other than the Neon Brass downloads"
			break
	f.flush()
	var failed := bool(st.write_failed) or f.get_error() != OK or f.get_length() != int(st.n)
	f.close()
	var err := ""
	if failed and not st.over:
		err = "The update could not be saved to disk."
	elif r.get("aborted", false) and not st.over:
		err = "The update was cancelled."
	elif st.over or (r.ok and st.n != size):
		err = "The downloaded file is not the size the site promised."
	elif not r.ok:
		err = "The download failed (%s)." % str(r.get("error", ""))
	elif ctx.finish().hex_encode() != str(file.sha256):
		err = "The downloaded file does not match its checksum."
	if err != "":
		DirAccess.remove_absolute(part)
		return {"ok": false, "path": "", "error": err}
	if DirAccess.rename_absolute(part, final_path) != OK:
		DirAccess.remove_absolute(part)
		return {"ok": false, "path": "", "error": "The update could not be saved to disk."}
	return {"ok": true, "path": final_path, "error": ""}


static func _free_bytes(path: String) -> int:
	var p := path
	while p != "" and not DirAccess.dir_exists_absolute(p):
		var up := p.get_base_dir()
		if up == p:
			break
		p = up
	var d := DirAccess.open(p if p != "" else "/")
	return int(d.get_space_left()) if d != null else -1


static func _token() -> String:
	return "%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()]


static func install_dir() -> String:
	var dir := OS.get_executable_path().get_base_dir()
	return dir.get_base_dir().get_base_dir() if OS.get_name() == "macOS" else dir


static func _key(dir: String) -> String:
	return dir.simplify_path().to_lower().sha256_text().left(24)


## Other game instances and their helpers need not be children of this process.
## Leave the reservation alone if the host cannot confirm the owner is gone.
static func _owner_alive(pid: int) -> bool:
	if pid == OS.get_process_id():
		return true
	match OS.get_name():
		"Windows":
			var r: Dictionary = await _powershell("if (-not (Get-Process -Id %d -ErrorAction SilentlyContinue)) {exit 44}" % pid)
			return r.code != 44
		"macOS":
			var r: Dictionary = await _run("/bin/ps", ["-p", str(pid), "-o", "pid="])
			return r.code != 1
		"Linux":
			return not DirAccess.dir_exists_absolute("/proc/self") or DirAccess.dir_exists_absolute("/proc/%d" % pid)
	return true


## Publish an already populated directory. Two nonempty directories cannot replace one
## another by simple rename. Only remove a dead owner's exact marker, then an empty lock.
static func _expired(written: int, now: int) -> bool:
	return written > 0 and now - written >= 3600


static func _claim(dir: String) -> Dictionary:
	var prefix := dir.get_base_dir().path_join(STAGE_NAME + _key(dir))
	var lock := prefix + ".lock"
	var id := _token()
	var candidate := prefix + "." + id
	var marker := "owner-" + id
	if DirAccess.make_dir_absolute(candidate) != OK:
		return _fail("The folder holding Neon Brass is not writable.")
	var file := FileAccess.open(candidate.path_join(marker), FileAccess.WRITE)
	if file == null:
		DirAccess.remove_absolute(candidate)
		return _fail("The update could not reserve the game folder.")
	file.close()
	var existing := DirAccess.open(lock)
	if existing != null:
		for entry in existing.get_files():
			if entry.begins_with("owner-") or entry.begins_with("approved-"):
				var pid := entry.get_slice("-", 1).to_int()
				var stale := _expired(FileAccess.get_modified_time(lock.path_join(entry)), int(Time.get_unix_time_from_system()))
				if pid > 0 and (stale or not await _owner_alive(pid)):
					DirAccess.remove_absolute(lock.path_join(entry))
		existing = null
		DirAccess.remove_absolute(lock)
	if DirAccess.rename_absolute(candidate, lock) != OK:
		DirAccess.remove_absolute(candidate.path_join(marker))
		DirAccess.remove_absolute(candidate)
		return _fail("Another update is already using this installation.")
	return {"ok": true, "lock": lock, "owner": lock.path_join(marker), "stage": dir.get_base_dir().path_join(".neon-brass-update." + str(OS.get_process_id())),
		"downloads": staging_root().path_join(_key(dir)), "id": id, "dir": dir}


static func _release(attempt: Dictionary) -> void:
	DirAccess.remove_absolute(attempt.owner)
	DirAccess.remove_absolute(attempt.lock)


## Only this installation's staging and download directories, while holding its lock.
## Links in a discarded attempt are removed as links.
static func _discard(path: String) -> void:
	var parent := DirAccess.open(path.get_base_dir())
	if parent == null:
		return
	if parent.is_link(path.get_file()):
		parent.remove(path.get_file())
		return
	var d := DirAccess.open(path)
	if d == null:
		return
	d.include_hidden = true
	for child in d.get_directories():
		if d.is_link(child):
			d.remove(child)
		else:
			_discard(path.path_join(child))
	for child in d.get_files():
		d.remove(child)
	d = null
	DirAccess.remove_absolute(path)


static func _space_ok(bytes: int, download_free: int, install_free: int) -> bool:
	return (download_free < 0 or download_free >= bytes * 3) and (install_free < 0 or install_free >= bytes * 3)


static func _prepare(attempt: Dictionary, size: int) -> Dictionary:
	if DirAccess.dir_exists_absolute(attempt.stage):
		attempt.stage += str(Time.get_ticks_usec())
	_discard(attempt.downloads)
	if not _space_ok(size, _free_bytes(attempt.downloads), _free_bytes(attempt.dir.get_base_dir())):
		return _fail("There is not enough space to download and install the update.")
	if DirAccess.make_dir_absolute(attempt.stage) != OK:
		return _fail("The update folder could not be created.")
	return {"ok": true}


static func _matches_disk(path: String, file: Dictionary) -> bool:
	var saved := FileAccess.open(path, FileAccess.READ)
	if saved == null or saved.get_length() != int(file.size):
		return false
	saved.close()
	return FileAccess.get_sha256(path) == str(file.sha256)


## Run a program on a worker thread so the menu keeps drawing. Returns {"code": int, "out": String}. "out" is only what
## it prints, not its warnings: those are no names in an archive (#147), and whether it failed is what "code" says.
static func _run(exe: String, args: Array) -> Dictionary:
	var box := {"code": -1, "out": ""}
	var th := Thread.new()
	th.start(func() -> void:
		var out: Array = []
		box.code = OS.execute(exe, PackedStringArray(args), out, false)
		box.out = "".join(out))
	var tree := Engine.get_main_loop() as SceneTree
	while th.is_alive():
		await tree.process_frame
	th.wait_to_finish()
	return box


static func _fail(msg: String) -> Dictionary:
	return {"ok": false, "error": msg, "path": ""}


## Entry names in an archive listing must stay inside the one top-level folder.
static func listing_ok(listing: String, top: String) -> bool:
	var n := 0
	for line in listing.split("\n", false):
		var e := line.strip_edges().replace("\\", "/")
		if e == "":
			continue
		n += 1
		if e.begins_with("/") or e.contains("../") or e.ends_with("/..") or e.contains(":") or not (e == top or e.begins_with(top + "/")):
			return false
	return n > 0


## Keep path arguments out of program text. The Mac system bridge calls renamex_np with
## RENAME_SWAP. GNU mv uses the same exchange operation on Linux where supported.
const MAC_EXCHANGE := """ObjC.bindFunction("renamex_np", ["int", ["char *","char *","int"]]);
function run(a) { if ($.renamex_np(a[0], a[1], 2) !== 0) throw Error("exchange unavailable"); }"""


## A separate process finishes both moves even if the game closes. Where an exchange
## is unavailable, keep a visible, runnable copy alongside the installation until verified.
const UNIX_SWAP := """
trap '' HUP
old=$1 new=$2 backup=$3 program=$4 lock=$5
owner="$lock/owner-$$-swap"
: > "$owner" || exit 1
trap '/bin/rm -f "$owner"' EXIT
[ -f "$new/$program" ] && [ -f "$old/$program" ] && [ ! -e "$backup" ] || exit 1
/bin/mv "$old" "$backup" || exit 1
if /bin/mv "$new" "$old" && [ -f "$old/$program" ]; then exit 0; fi
if [ ! -e "$old" ] && /bin/mv "$backup" "$old" && [ -f "$old/$program" ]; then exit 1; fi
exit 2
"""


## Pass the program and paths as separate process arguments. No shell quoting is
## applied to either the source text or the player's choice of installation folder.
static func _process(exe: String, args: Array) -> int:
	var pid := OS.create_process(exe, PackedStringArray(args))
	if pid <= 0:
		return -1
	while OS.is_process_running(pid):
		await (Engine.get_main_loop() as SceneTree).process_frame
	return OS.get_process_exit_code(pid)


static func _move_pair(old: String, new_dir: String, backup: String, program: String, lock: String) -> int:
	return await _process("/bin/sh", ["-c", UNIX_SWAP, "update", old, new_dir, backup, program, lock])


static func _replace_unix(old: String, new_dir: String, program: String, lock: String) -> Dictionary:
	var mac := OS.get_name() == "macOS"
	var swapped := false
	if mac:
		swapped = await _process("/usr/bin/osascript", ["-l", "JavaScript", "-e", MAC_EXCHANGE, old, new_dir]) == 0
	else:
		swapped = await _process("/bin/mv", ["--exchange", "--no-copy", "-T", old, new_dir]) == 0
	var backup := old.get_base_dir().path_join("Neon Brass (previous %s)" % _token()) + (".app" if mac else "")
	if not swapped:
		var code := await _move_pair(old, new_dir, backup, program, lock)
		if code != 0:
			if code == 1 and FileAccess.file_exists(old.path_join(program)):
				return _fail("The update failed. The original game is in place.")
			return _fail("The update could not be completed. Look for the previous game at " + backup)
	return {"ok": true, "error": "", "install_dir": old, "exchange": swapped, "backup": "" if swapped else backup}


## The old game may still have a working directory inside its bundle. Check the
## contents at retirement, remove only recognized files, and leave empty-directory
## removal to a helper once the old process exits.
static func _retire_previous(dir: String, previous: String, stage := "") -> void:
	var files := []
	var dirs := []
	if not InstallFiles.game_only(previous, OS.get_name(), files, dirs):
		InstallFiles.remember(dir, previous)
		return
	for name in files:
		if DirAccess.remove_absolute(name) != OK:
			InstallFiles.remember(dir, previous)
			return
	dirs.append(previous)
	if stage != "":
		dirs.append(stage)
	var cleanup := "cd / || exit 1; while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; shift; exec /bin/rmdir -- \"$@\""
	OS.create_process("/bin/sh", ["-c", cleanup, "retire", str(OS.get_process_id())] + dirs)


static func _retire(attempt: Dictionary, result: Dictionary) -> void:
	for saved in InstallFiles.abandoned(attempt.dir, attempt.stage):
		_retire_previous(attempt.dir, saved.game, saved.stage)
	if result.exchange:
		var top := "Neon Brass.app" if OS.get_name() == "macOS" else "neon-brass"
		_retire_previous(attempt.dir, attempt.stage.path_join(top), attempt.stage)
	else:
		DirAccess.remove_absolute(attempt.stage)
		_retire_previous(attempt.dir, result.backup)


static func _system_tool(name: String) -> String:
	var root := OS.get_environment("SystemRoot")
	return root.path_join("System32").path_join(name) if root.is_absolute_path() else ""


static func _powershell(command: String) -> Dictionary:
	return await _run(_system_tool("WindowsPowerShell/v1.0/powershell.exe"),
		["-NoProfile", "-NonInteractive", "-Command", "$ErrorActionPreference='Stop'; " + command])


## Encode the path as data, independent of the language's quoting rules.
static func _ps(text: String) -> String:
	if text.is_empty():
		return "''"
	return "[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('%s'))" % Marshalls.raw_to_base64(text.to_utf8_buffer())


static func _result_file(dir: String) -> String:
	return staging_root().path_join(_key(dir) + ".result")


static func take_result() -> String:
	if OS.get_name() != "Windows" or not OS.has_feature("template"):
		return ""
	var path := _result_file(install_dir())
	if not FileAccess.file_exists(path):
		return ""
	var status := FileAccess.get_file_as_string(path).strip_edges()
	DirAccess.remove_absolute(path)
	return "interrupted" if status == "pending" else status


## The helper takes the lock before signalling readiness. The game authorizes that
## particular process, then exits. The next launch reads the final result.
static func windows_swap(dir: String, new_dir: String, stage: String, launch: String, log: String, pid: int, lock := "") -> String:
	var cmd := "$old=%s; $new=%s; $prev=%s; $stage=%s; $log=%s; $lock=%s; " % [
		_ps(dir), _ps(new_dir), _ps(dir + ".previous"), _ps(stage), _ps(log), _ps(lock)]
	cmd += InstallFiles.windows_guard()
	cmd += """
$ErrorActionPreference='Stop'
function Clear-Folder($p) {
    for ($i=0; $i -lt 40 -and (Test-Path -LiteralPath $p); $i++) {
        if (-not (Test-Game $p)) { [IO.File]::WriteAllText($log,'Previous game kept at '+$p); return }
        foreach ($n in $names) { try { [IO.File]::Delete((Join-Path $p $n)) } catch {} }
        try { [IO.Directory]::Delete($p); return } catch {}
        Start-Sleep -Milliseconds 250
    }
}
function Clear-Stage($p) {
    for ($i=0; $i -lt 40 -and (Test-Path -LiteralPath $p); $i++) {
        Remove-Item -LiteralPath $p -Recurse -Force -ErrorAction SilentlyContinue
        if (Test-Path -LiteralPath $p) { Start-Sleep -Milliseconds 250 }
    }
}
function Rename-Folder($from, $to) {
    for ($i=0; ; $i++) {
        try { [System.IO.Directory]::Move($from, $to); return }
        catch { if ($i -ge 40 -or -not (Test-Path -LiteralPath $from)) { throw }; Start-Sleep -Milliseconds 500 }
    }
}
$tmp=[System.IO.Path]::GetTempPath()
[System.IO.Directory]::SetCurrentDirectory($tmp)
Set-Location -LiteralPath $tmp
$owner=$null
$approved=$null
if ($lock) {
    $owner=Join-Path $lock ('owner-'+$PID+'-helper')
    $approved=Join-Path $lock ('approved-'+$PID)
    [IO.File]::WriteAllText($owner,'ready')
}
$swapped=$false
$moved=$false
try {
    Wait-Process -Id %d -Timeout 60 -ErrorAction SilentlyContinue
    if ($lock -and -not [IO.File]::Exists($approved)) { return }
    if (Get-Process -Id %d -ErrorAction SilentlyContinue) {
        [IO.File]::WriteAllText($log,'the running game did not close')
        return
    }
    if (-not (Test-Game $old)) {
        [IO.File]::WriteAllText($log,'other files in the game folder')
        return
    }
    if (Test-Path -LiteralPath $prev) {
        if ((Test-Game $prev) -and [IO.File]::Exists((Join-Path $prev 'Neon Brass.console.exe'))) {
            Remove-Item -LiteralPath (Join-Path $prev 'Neon Brass.console.exe') -Force -ErrorAction SilentlyContinue
        }
        if ((Test-Game $prev) -and [IO.Directory]::GetFileSystemEntries($prev).Length -eq 0) { [IO.Directory]::Delete($prev) }
        if (Test-Path -LiteralPath $prev) { $prev += '.'+$PID }
    }
    Rename-Folder $old $prev
    $moved=$true
    Rename-Folder $new $old
    if (-not [IO.File]::Exists((Join-Path $old 'Neon Brass.pck'))) { throw 'incomplete game' }
    $swapped=$true
    if (Test-Game $prev) { [IO.File]::WriteAllText($log,'installed') }
    else { [IO.File]::WriteAllText($log,'Previous game kept at '+$prev) }
} catch {
    $outcome='failed'
    if ($moved) {
        try { Rename-Folder $prev $old } catch {}
        if ([IO.File]::Exists((Join-Path $old 'Neon Brass.pck')) -and -not [IO.Directory]::Exists($prev)) {
            $outcome='restored'
        } else { $outcome='recovery: '+$prev }
    }
    [IO.File]::WriteAllText($log,$outcome)
} finally {
    Clear-Stage $stage
    if ($lock) {
        [IO.File]::Delete($approved)
        [IO.File]::Delete($owner)
        try { [IO.Directory]::Delete($lock) } catch {}
    }
}
""" % [pid, pid]
	if launch != "":
		cmd += "if ([IO.File]::Exists(%s)) { Start-Process -FilePath %s -WorkingDirectory $old }; " % [_ps(launch), _ps(launch)]
	cmd += "if ($swapped) { Clear-Folder $prev; "
	for saved in InstallFiles.abandoned(dir, stage, "Windows"):
		cmd += "Clear-Folder (%s); " % _ps(saved.game)
		if saved.stage != "":
			cmd += "try { [IO.Directory]::Delete(%s) } catch {}; " % _ps(saved.stage)
	return cmd + "}"


static func _handoff(attempt: Dictionary, new_dir: String, launch: bool) -> Dictionary:
	var shell := _system_tool("WindowsPowerShell/v1.0/powershell.exe")
	var log := _result_file(attempt.dir)
	var state := FileAccess.open(log, FileAccess.WRITE)
	if state == null or not state.store_string("pending"):
		return _fail("Could not save the update status.")
	state.close()
	var cmd := windows_swap(attempt.dir, new_dir, attempt.stage, OS.get_executable_path() if launch else "",
			log, OS.get_process_id(), attempt.lock)
	var pid := OS.create_process(shell, ["-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden", "-Command", cmd])
	var ready: String = attempt.lock.path_join("owner-%d-helper" % pid)
	var until := Time.get_ticks_msec() + 15000
	while pid > 0 and OS.is_process_running(pid) and Time.get_ticks_msec() < until:
		if FileAccess.file_exists(ready):
			var approved := FileAccess.open(attempt.lock.path_join("approved-%d" % pid), FileAccess.WRITE)
			if approved != null:
				approved.close()
				return {"ok": true, "pending": true, "error": "", "install_dir": attempt.dir}
			break
		await (Engine.get_main_loop() as SceneTree).process_frame
	DirAccess.remove_absolute(log)
	return _fail("The update helper did not start. Please try again.")


static func _install(attempt: Dictionary, path: String, file: Dictionary, launch: bool) -> Dictionary:
	var mac := OS.get_name() == "macOS"
	var win := OS.get_name() == "Windows"
	var stage: String = attempt.stage
	var top := "Neon Brass.app" if mac else ("Neon Brass" if win else "neon-brass")
	var new_dir := stage.path_join(top)
	var program := "Contents/MacOS/Neon Brass" if mac else ("Neon Brass.exe" if win else "neon-brass.x86_64")
	var zip := "Add-Type -AssemblyName System.IO.Compression.FileSystem; "
	var listing: Dictionary
	if win:
		listing = await _powershell(zip + "$z=[IO.Compression.ZipFile]::OpenRead(%s); try { $z.Entries.FullName } finally { $z.Dispose() }" % _ps(path))
	else:
		listing = await _run("/usr/bin/unzip" if mac else "/bin/tar", ["-Z1" if mac else "-tzf", path])
	if listing.code != 0 or not listing_ok(listing.out, top):
		return _fail("The update package is not laid out as expected.")
	if not _matches_disk(path, file):
		return _fail("The saved update does not match its size and checksum.")
	var ex: Dictionary
	if win:
		ex = await _powershell(zip + "[IO.Compression.ZipFile]::ExtractToDirectory(%s,%s)" % [_ps(path), _ps(stage)])
	elif mac:
		ex = await _run("/usr/bin/ditto", ["-x", "-k", path, stage])
	else:
		ex = await _run("/bin/tar", ["-xzf", path, "-C", stage, "--no-same-owner"])
	if ex.code != 0 or not FileAccess.file_exists(new_dir.path_join(program)):
		return _fail("The update package could not be unpacked.")
	if mac:
		var cs: Dictionary = await _run("/usr/bin/codesign", ["--verify", "--deep", "--strict", new_dir])
		if cs.code != 0:
			return _fail("The update did not pass the signature check.")
	elif not FileAccess.file_exists(new_dir.path_join(top + ".pck")):
		return _fail("The update package is missing game data.")
	if not InstallFiles.game_only(attempt.dir):
		return _fail(InstallFiles.OTHER_FILES)
	if win:
		return await _handoff(attempt, new_dir, launch)
	if not mac and FileAccess.set_unix_permissions(new_dir.path_join(program), 493) != OK:
		return _fail("The updated game cannot be started.")
	var result: Dictionary = await _replace_unix(attempt.dir, new_dir, program, attempt.lock)
	if result.ok and launch:
		if mac:
			OS.create_process("/usr/bin/open", ["-n", attempt.dir])
		else:
			OS.create_process(attempt.dir.path_join(program), [])
	return result


static func apply(file: Dictionary, progress := Callable(), abort := Callable(), launch := false, installing := Callable()) -> Dictionary:
	if not OS.has_feature("template"):
		return _fail("This is not an installed copy of Neon Brass, so it cannot update itself.")
	var dir := install_dir()
	match OS.get_name():
		"macOS":
			if not dir.ends_with(".app") or dir.contains("/AppTranslocation/") or dir.begins_with("/Volumes/"):
				return _fail("Move Neon Brass to your Applications folder first.")
		"Linux", "Windows":
			var pack := "Neon Brass.pck" if OS.get_name() == "Windows" else "neon-brass.pck"
			if not FileAccess.file_exists(dir.path_join(pack)):
				return _fail("This copy of Neon Brass is not an installed download.")
		_:
			return _fail("Updating in place is not available on this system.")
	if not InstallFiles.game_only(dir):
		return _fail(InstallFiles.OTHER_FILES)
	var attempt := await _claim(dir)
	if not attempt.ok:
		return attempt
	var result := _prepare(attempt, file.size)
	if result.ok:
		var d: Dictionary = await download(file, progress, abort, attempt.downloads.path_join(attempt.id))
		result = d
		if d.ok:
			if installing.is_valid():
				installing.call()
			result = await _install(attempt, d.path, file, launch)
	_discard(attempt.downloads)
	if result.ok and result.has("exchange"):
		_retire(attempt, result)
	elif not result.get("pending", false):
		_discard(attempt.stage)
	_release(attempt)
	return result


## The one file that windows_swap cannot delete, and its folder. Neon Brass.console.exe waits until everything started
## from the game has ended, that helper too, so it still runs while the helper tries. The next start of the game can (#156).
## Only that file goes: the folder stays when it holds anything else.
static func clear_leftover(dir: String) -> void:
	var prev := dir + ".previous"
	if DirAccess.dir_exists_absolute(prev) and InstallFiles.game_only(prev, "Windows"):
		DirAccess.remove_absolute(prev.path_join("Neon Brass.console.exe"))
		DirAccess.remove_absolute(prev)
