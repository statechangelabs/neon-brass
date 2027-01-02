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
##   * Nothing downloaded is ever executed. Packages are unpacked with the system's own zip/tar
##     tools into a staging folder beside the install, checked, and swapped in by renaming.
##     Any failure before the swap leaves the install exactly as it was.
##   * NB_UPDATE_URL (tests only; normal players never set it) points the check at a local server.

const InstallFiles = preload("res://runner/install_files.gd")
const _Http = preload("res://ai/net/ai_http.gd")

## Every copy keeps the address it was built with, so an address given up strands the copies that ask it.
## Versions through 0.1.20 ask https://neonbrass.rakheja.xyz and follow no redirect.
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
const STAGE_NAME := ".neon-brass-update"
const MAC_BUNDLE_ID := "com.statechangelabs.neonbrass"
## Transition keeps existing unsigned feeds usable. Flip to "enforce" only after the live
## offer and the rollback offer have signatures made with keys represented below.
const SIGNATURE_POLICY := "transition"
## Production public keys go here after the generated fingerprints have been checked.
## Empty values deliberately make enforcement fail closed until that setup is complete.
const TRUSTED_UPDATE_KEYS := {"release": "", "recovery": ""}
const SIGNATURE_ERROR := "We couldn't verify this update. You can keep playing."
const SIGNED_PLATFORMS := ["mac", "windows", "linux"]
const SIGNATURE_DOMAIN := "Neon Brass signed update offer v1\n"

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
## platform has no package. `policy`, `trusted_keys` and `now_unix` are injectable for offline tests.
static func evaluate(manifest: Variant, from_url: String, current: String, platform: String,
		policy: String = SIGNATURE_POLICY, trusted_keys: Dictionary = TRUSTED_UPDATE_KEYS, now_unix: int = -1) -> Dictionary:
	var out := {"ok": false, "update": false, "version": "", "file": {}, "error": ""}
	if not (manifest is Dictionary):
		out.error = "The update information could not be read."
		return out
	var version := str(manifest.get("version", ""))
	if parse_version(version).is_empty():
		out.error = "The update information has no usable version."
		return out
	out.version = version
	if policy not in ["transition", "enforce"]:
		out.error = SIGNATURE_ERROR
		return out
	var has_signature: bool = manifest.has("signature")
	var has_trusted_pin := false
	for pem in trusted_keys.values():
		if str(pem).strip_edges() != "":
			has_trusted_pin = true
			break
	# A no-pin transition build keeps the legacy path usable while a signed offer is introduced.
	# Once pins are present, every signed offer is checked; enforce requires a valid signed offer.
	if policy == "enforce" or (has_signature and has_trusted_pin):
		var checked := verify_offer(manifest, trusted_keys, now_unix)
		if not checked.ok:
			out.error = SIGNATURE_ERROR
			return out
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
	var local_manifest := _Http.parse_url(from_url)
	var rehearsal_path := false
	if local_manifest.scheme == "http" and local_manifest.host in ["127.0.0.1", "localhost"] and str(manifest.get("channel", "")) == "rehearsal":
		var parts := rel.trim_prefix("/").split("/")
		var run_re := RegEx.create_from_string("^[0-9A-Za-z._-]+$")
		rehearsal_path = parts.size() == 4 and parts[0] == "rehearsal" and run_re.search(parts[1]) != null and parts[2] == version and parts[3] == name
	if (rel != want and not rehearsal_path) or rel.contains("..") or rel.contains("//") or rel.contains("?") or rel.contains("#"):
		out.ok = false
		out.error = "The update points somewhere other than the Neon Brass site."
		return out
	out.update = true
	out.file = {"name": name, "size": size, "sha256": sha, "url": _Http.parse_url(from_url).origin + rel}
	return out


## A fixed, line-oriented encoding. Values are restricted so no signed field can add a row or line.
## The release tool uses the same domain and field order in scripts/update_offer.py.
static func offer_payload(manifest: Dictionary, key_id: String, expires_at: int) -> PackedByteArray:
	if key_id not in ["release", "recovery"]:
		return PackedByteArray()
	var version := str(manifest.get("version", ""))
	if parse_version(version).is_empty() or version.contains("\n") or version.contains("|"):
		return PackedByteArray()
	var files: Variant = manifest.get("files", {})
	if not (files is Dictionary):
		return PackedByteArray()
	var lines := [SIGNATURE_DOMAIN.trim_suffix("\n"), "key=" + key_id, "version=" + version, "expires=" + str(expires_at)]
	var name_re := RegEx.create_from_string(FILE_NAME_RE)
	var sha_re := RegEx.create_from_string("^[0-9a-fA-F]{64}$")
	var path_re := RegEx.create_from_string("^/[A-Za-z0-9/._-]+$")
	for p in SIGNED_PLATFORMS:
		var f: Variant = files.get(p)
		if not (f is Dictionary):
			return PackedByteArray()
		var name := str(f.get("name", ""))
		var size_int := positive_integer(f.get("size", null), MAX_PACKAGE_BYTES)
		var sha := str(f.get("sha256", "")).to_lower()
		var path := str(f.get("url", ""))
		if name_re.search(name) == null or size_int <= 0 or size_int > MAX_PACKAGE_BYTES:
			return PackedByteArray()
		if sha_re.search(sha) == null or path_re.search(path) == null:
			return PackedByteArray()
		if path.contains("..") or path.contains("//"):
			return PackedByteArray()
		lines.append("%s|%s|%d|%s|%s" % [p, name, size_int, sha, path])
	return ("\n".join(lines) + "\n").to_utf8_buffer()


## JSON parsers may represent integer tokens as float variants; accept only exact positive integers.
static func positive_integer(value: Variant, maximum: float) -> int:
	if typeof(value) == TYPE_INT:
		var integer := int(value)
		return integer if integer > 0 and integer <= maximum else -1
	if typeof(value) == TYPE_FLOAT:
		var number: float = value
		if number <= 0.0 or number > maximum or floor(number) != number:
			return -1
		return int(number)
	return -1


static func offer_digest(payload: PackedByteArray) -> PackedByteArray:
	var hashing := HashingContext.new()
	if hashing.start(HashingContext.HASH_SHA256) != OK:
		return PackedByteArray()
	if hashing.update(payload) != OK:
		return PackedByteArray()
	return hashing.finish()


## Verify a signed offer before looking for a newer version. That way an expired or incomplete
## enforced feed cannot look like a healthy no-op. Returns only a boolean, never key material.
static func verify_offer(manifest: Dictionary, trusted_keys: Dictionary = TRUSTED_UPDATE_KEYS, now_unix: int = -1) -> Dictionary:
	var result := {"ok": false, "error": SIGNATURE_ERROR}
	var sig: Variant = manifest.get("signature")
	if not (sig is Dictionary):
		return result
	var key_id := str(sig.get("key", ""))
	var expires: Variant = sig.get("expires_at", null)
	var expires_at := positive_integer(expires, 9007199254740991.0)
	var value := str(sig.get("value", ""))
	if key_id not in ["release", "recovery"] or expires_at <= 0 or value == "":
		return result
	var now_value := now_unix if now_unix >= 0 else int(Time.get_unix_time_from_system())
	if expires_at <= now_value:
		return result
	var public_pem := str(trusted_keys.get(key_id, ""))
	if public_pem == "":
		return result
	var payload := offer_payload(manifest, key_id, expires_at)
	if payload.is_empty():
		return result
	var key := CryptoKey.new()
	if key.load_from_string(public_pem, true) != OK or not key.is_public_only():
		return result
	var signature := Marshalls.base64_to_raw(value)
	if signature.is_empty():
		return result
	var digest := offer_digest(payload)
	if digest.is_empty() or not Crypto.new().verify(HashingContext.HASH_SHA256, digest, signature, key):
		return result
	result.ok = true
	result.error = ""
	return result


## Only signature failures need a startup notice. Offline and ordinary no-update results stay quiet.
static func player_check_error(result: Dictionary) -> String:
	return SIGNATURE_ERROR if str(result.get("error", "")) == SIGNATURE_ERROR else ""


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
static func download(file: Dictionary, progress: Callable = Callable(), abort: Callable = Callable()) -> Dictionary:
	var dir := staging_root()
	DirAccess.make_dir_recursive_absolute(dir)
	var size := int(file.size)
	var free := _free_bytes(dir)
	if free >= 0 and free < size * 3:
		return {"ok": false, "path": "", "error": "There is not enough free disk space for the update."}
	var final_path := dir.path_join(str(file.name))
	var part := final_path + ".part"
	for p in [part, final_path]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(p)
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


static func cleanup_downloads() -> void:
	var d := DirAccess.open(staging_root())
	if d == null:
		return
	for n in d.get_files():
		d.remove(n)


# ---------------------------------------------------------------------------
# Install
# ---------------------------------------------------------------------------

## Run a program on a worker thread so the menu keeps drawing. Returns {"code": int, "out": String}. "out" is only what
## it prints, not its warnings: those are no names in an archive (#147), and whether it failed is what "code" says.
static func _run(exe: String, args: Array, read_stderr: bool = false) -> Dictionary:
	var box := {"code": -1, "out": ""}
	var th := Thread.new()
	th.start(func() -> void:
		var out: Array = []
		box.code = OS.execute(exe, PackedStringArray(args), out, read_stderr)
		box.out = "".join(out))
	var tree := Engine.get_main_loop() as SceneTree
	while th.is_alive():
		await tree.process_frame
	th.wait_to_finish()
	return box


static func mac_code_identity(output: String) -> Dictionary:
	var identity := {"bundle_id": "", "team_id": ""}
	for raw in output.split("\n"):
		var line := raw.strip_edges()
		if line.begins_with("Identifier="):
			identity.bundle_id = line.trim_prefix("Identifier=")
		elif line.begins_with("TeamIdentifier="):
			identity.team_id = line.trim_prefix("TeamIdentifier=")
	return identity


static func mac_identity_problem(current_output: String, staged_output: String, expected_bundle_id: String = MAC_BUNDLE_ID) -> String:
	var current := mac_code_identity(current_output)
	var staged := mac_code_identity(staged_output)
	if str(current.bundle_id) != expected_bundle_id or str(staged.bundle_id) != expected_bundle_id:
		return "The update is for a different Mac app."
	var current_team := str(current.team_id)
	var staged_team := str(staged.team_id)
	if current_team != "" and current_team != "not set" and staged_team != current_team:
		return "The update was signed by a different Apple team."
	return ""


static func _fail(msg: String) -> Dictionary:
	return {"ok": false, "error": msg, "restart": Callable()}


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


static func install_dir() -> String:
	var dir := OS.get_executable_path().get_base_dir()
	return dir.get_base_dir().get_base_dir() if OS.get_name() == "macOS" else dir


static func _retire_previous(dir: String, previous: String) -> void:
	for saved in InstallFiles.abandoned(dir, previous):
		await _remove_previous(dir, saved.game)
		if saved.stage != "":
			DirAccess.remove_absolute(saved.stage)  # only if empty
	await _remove_previous(dir, previous)


static func _remove_previous(dir: String, previous: String) -> void:
	var files := []
	var dirs := []
	if InstallFiles.game_only(previous, OS.get_name(), files, dirs):
		# Remove only the listed files. A later arrival will keep the folder nonempty.
		for path in files:
			DirAccess.remove_absolute(path)
		var removed: Dictionary = await _run("/bin/rmdir", dirs + [previous])
		if removed.code == 0:
			return
	InstallFiles.remember(dir, previous)


## The manifest describes the bytes the archive tool must actually see on disk.
static func _extract_saved(pkg: String, file: Dictionary, tool: String, args: Array) -> Dictionary:
	var saved := FileAccess.open(pkg, FileAccess.READ)
	if saved == null or saved.get_length() != int(file.size):
		return {"code": -1, "error": "The saved update is not the size the site promised."}
	saved.close()
	if FileAccess.get_sha256(pkg) != str(file.sha256):
		return {"code": -1, "error": "The saved update does not match its checksum."}
	return await _run(tool, args)


## Install the verified package at `pkg` over the running game. Returns {"ok", "error", "restart"}: on success
## `restart` is a Callable(launch: bool) that starts the new game (or, on Windows, the helper that finishes
## the swap once this process has exited); the caller then quits. On failure nothing was changed.
static func install(pkg: String, file: Dictionary) -> Dictionary:
	if not InstallFiles.game_only(install_dir()):
		return _fail(InstallFiles.OTHER_FILES)
	match OS.get_name():
		"macOS":
			return await _install_mac(pkg, file)
		"Linux":
			return await _install_linux(pkg, file)
		"Windows":
			return await _install_windows(pkg, file)
	return _fail("Updating in place is not available on this system.")


static func _rm_tree(path: String) -> void:
	if OS.get_name() == "Windows":
		await _run("cmd.exe", ["/d", "/c", "rmdir", "/s", "/q", path])
	else:
		await _run("/bin/rm", ["-rf", path])


static func _prepare_stage(parent: String) -> Dictionary:
	var stage := parent.path_join(STAGE_NAME)
	if DirAccess.dir_exists_absolute(stage):
		stage += "." + str(OS.get_process_id())
	if DirAccess.make_dir_absolute(stage) != OK:
		return {"ok": false, "stage": ""}
	return {"ok": true, "stage": stage}


static func _install_mac(pkg: String, file: Dictionary) -> Dictionary:
	var exe := OS.get_executable_path()
	var macos_dir := exe.get_base_dir()
	var app := macos_dir.get_base_dir().get_base_dir()
	if macos_dir.get_file() != "MacOS" or not app.ends_with(".app"):
		return _fail("This copy of Neon Brass is not an installed app.")
	if app.contains("/AppTranslocation/") or app.begins_with("/Volumes/"):
		return _fail("Move Neon Brass to your Applications folder first; macOS runs it from a read-only place now.")
	var parent := app.get_base_dir()
	var s: Dictionary = await _prepare_stage(parent)
	if not s.ok:
		return _fail("The folder holding Neon Brass is not writable.")
	var stage: String = s.stage
	var list := await _run("/usr/bin/unzip", ["-Z1", pkg])
	if list.code != 0 or not listing_ok(list.out, "Neon Brass.app"):
		await _rm_tree(stage)
		return _fail("The update package is not laid out as expected.")
	var ex := await _extract_saved(pkg, file, "/usr/bin/ditto", ["-x", "-k", pkg, stage])
	var new_app := stage.path_join("Neon Brass.app")
	if ex.code != 0 or not FileAccess.file_exists(new_app.path_join("Contents/MacOS/Neon Brass")):
		await _rm_tree(stage)
		return _fail(ex.get("error", "The update package could not be unpacked."))
	# The bundle must still be signed (ad-hoc is enough): a bundle that fails this is one macOS refuses to open.
	var cs := await _run("/usr/bin/codesign", ["--verify", "--deep", "--strict", new_app])
	if cs.code != 0:
		await _rm_tree(stage)
		return _fail("The update did not pass the signature check.")
	var old_identity := await _run("/usr/bin/codesign", ["--display", "--verbose=4", app], true)
	var new_identity := await _run("/usr/bin/codesign", ["--display", "--verbose=4", new_app], true)
	var identity_error := mac_identity_problem(old_identity.out, new_identity.out)
	if old_identity.code != 0 or new_identity.code != 0 or identity_error != "":
		await _rm_tree(stage)
		return _fail(identity_error if identity_error != "" else "The update identity could not be checked.")
	var old := parent.path_join(".Neon Brass.previous.app")
	if not InstallFiles.game_only(app):
		await _rm_tree(stage)
		return _fail(InstallFiles.OTHER_FILES)
	if DirAccess.dir_exists_absolute(old):
		old += "." + str(OS.get_process_id())
	if DirAccess.dir_exists_absolute(old) or DirAccess.rename_absolute(app, old) != OK:
		await _rm_tree(stage)
		return _fail("The installed app could not be replaced.")
	if DirAccess.rename_absolute(new_app, app) != OK:
		DirAccess.rename_absolute(old, app)
		await _rm_tree(stage)
		return _fail("The installed app could not be replaced.")
	await _rm_tree(stage)
	await _retire_previous(app, old)
	var restart := func(launch: bool) -> void:
		if launch:
			# -n: a new instance, even though this one has not quit yet.
			OS.create_process("/usr/bin/open", ["-n", app])
	return {"ok": true, "error": "", "restart": restart, "install_dir": app}


static func _install_linux(pkg: String, file: Dictionary) -> Dictionary:
	var exe := OS.get_executable_path()
	var dir := exe.get_base_dir()
	var exe_name := exe.get_file()
	if not FileAccess.file_exists(dir.path_join(exe_name.get_basename() + ".pck")) or exe_name != "neon-brass.x86_64":
		return _fail("This copy of Neon Brass is not an installed download.")
	var parent := dir.get_base_dir()
	var s: Dictionary = await _prepare_stage(parent)
	if not s.ok:
		return _fail("The folder holding Neon Brass is not writable.")
	var stage: String = s.stage
	var list := await _run("/usr/bin/env", ["tar", "-tzf", pkg])
	if list.code != 0 or not listing_ok(list.out, "neon-brass"):
		await _rm_tree(stage)
		return _fail("The update package is not laid out as expected.")
	var ex := await _extract_saved(pkg, file, "/usr/bin/env", ["tar", "-xzf", pkg, "-C", stage, "--no-same-owner"])
	var new_dir := stage.path_join("neon-brass")
	var new_exe := new_dir.path_join(exe_name)
	if ex.code != 0 or not FileAccess.file_exists(new_exe) or not FileAccess.file_exists(new_dir.path_join("neon-brass.pck")):
		await _rm_tree(stage)
		return _fail(ex.get("error", "The update package could not be unpacked."))
	FileAccess.set_unix_permissions(new_exe, 493)   # the executable bit survives, whatever the archive said
	var old := parent.path_join(".neon-brass.previous")
	if not InstallFiles.game_only(dir):
		await _rm_tree(stage)
		return _fail(InstallFiles.OTHER_FILES)
	if DirAccess.dir_exists_absolute(old):
		old += "." + str(OS.get_process_id())
	if DirAccess.dir_exists_absolute(old) or DirAccess.rename_absolute(dir, old) != OK:
		await _rm_tree(stage)
		return _fail("The installed game could not be replaced.")
	if DirAccess.rename_absolute(new_dir, dir) != OK:
		DirAccess.rename_absolute(old, dir)
		await _rm_tree(stage)
		return _fail("The installed game could not be replaced.")
	await _rm_tree(stage)
	await _retire_previous(dir, old)
	var target := dir.path_join(exe_name)
	var restart := func(launch: bool) -> void:
		if launch:
			OS.create_process(target, [])
	return {"ok": true, "error": "", "restart": restart, "install_dir": dir}


## Paths are UTF-8 data. Decode into variables before passing them to PowerShell commands.
static func _ps(path: String) -> String:
	return "[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('%s'))" % Marshalls.raw_to_base64(path.to_utf8_buffer())


## A running .exe and its .pck cannot be replaced, so a short PowerShell command, built here from known paths
## (nothing from the download), waits for this process to exit, then swaps the folders and starts the new game.
## If the swap fails, the old folder is put back. `launch` is the program to start afterwards, "" for none.
static func windows_swap(dir: String, new_dir: String, stage: String, launch: String, log: String, pid: int, notice := "") -> String:
	var cmd := "$old=%s; $new=%s; $prev=$old+'.previous'; $stage=%s; $log=%s; " % [_ps(dir), _ps(new_dir), _ps(stage), _ps(log)]
	cmd += "$notice=%s; " % (_ps(notice) if notice != "" else "$log")
	if launch != "":
		cmd += "$launch=%s; " % _ps(launch)
	cmd += InstallFiles.windows_guard()
	cmd += "function Keep-Game($p) { [IO.File]::WriteAllText($notice,'Previous game kept at '+$p) }; "
	cmd += "function Clear-Folder($p) { for ($i=0; $i -lt 40; $i++) { if (-not (Test-Path -LiteralPath $p)) { return }; if (-not (Test-Game $p)) { Keep-Game $p; return }; foreach ($n in $names) { try { [IO.File]::Delete((Join-Path $p $n)) } catch {} }; try { [IO.Directory]::Delete($p); return } catch {}; Start-Sleep -Milliseconds 250 } }; "
	# Renames a folder, trying again for twenty seconds while something in it is in use. Not with Move-Item: when
	# Windows refuses to rename the folder, that moves its files one by one and leaves the game in two halves.
	cmd += "function Rename-Folder($from, $to) { for ($i=0; ; $i++) { try { [System.IO.Directory]::Move($from, $to); return } catch { if ($i -ge 40 -or -not (Test-Path -LiteralPath $from)) { throw }; Add-Content -LiteralPath $log -Value ('retry: ' + $_.Exception.Message); Start-Sleep -Milliseconds 500 } } }; "
	# This process starts in the game's own folder (Godot makes it the working directory), which would keep that
	# folder from being renamed: step out of it first.
	cmd += "$tmp=[System.IO.Path]::GetTempPath(); [System.IO.Directory]::SetCurrentDirectory($tmp); Set-Location -LiteralPath $tmp; "
	cmd += "Add-Content -LiteralPath $log -Value 'helper started'; $moved=$false; $swapped=$false; "
	# The window disappears before the old process releases the EXE and pack.
	# A missing PID means it already exited. Any other wait failure must stop the swap.
	cmd += "try { [System.Diagnostics.Process]::GetProcessById(%d).WaitForExit() } catch [System.ArgumentException] {} " % pid
	cmd += "catch { Add-Content -LiteralPath $log -Value ('wait failed: ' + $_.Exception.Message); exit 1 }; try { "
	# The folder can be there from an earlier update, and it may hold something that cannot be deleted.
	cmd += "if ((Test-Path -LiteralPath $prev) -and (Test-Game $prev)) { Clear-Folder $prev }; if (Test-Path -LiteralPath $prev) { $prev += '.%d' }; " % pid
	cmd += "if (-not (Test-Game $old)) { Keep-Game $old; throw 'Folder contents changed' }; "
	cmd += "Rename-Folder $old $prev; $moved=$true; Rename-Folder $new $old; $swapped=$true; "
	cmd += "Remove-Item -LiteralPath $log -Force -ErrorAction SilentlyContinue } "
	cmd += "catch { Add-Content -LiteralPath $log -Value ('swap failed: ' + $_.Exception.Message); if ($moved) { try { Rename-Folder $prev $old } catch { Add-Content -LiteralPath $log -Value ('the old folder could not be put back: ' + $_.Exception.Message) } } }; "
	cmd += "Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue; "
	cmd += "if ($swapped -and -not (Test-Game $prev)) { Keep-Game $prev; $swapped=$false }; "
	if launch != "":
		cmd += "Start-Process -FilePath $launch -WorkingDirectory $old; "
	# Last, so that the player does not wait for it.
	cmd += "if ($swapped) { Clear-Folder $prev; "
	for saved in InstallFiles.abandoned(dir, stage, "Windows"):
		cmd += "$savedGame=%s; Clear-Folder $savedGame; " % _ps(saved.game)
		if saved.stage != "":
			cmd += "$savedStage=%s; try { [IO.Directory]::Delete($savedStage) } catch {}; " % _ps(saved.stage)
	return cmd + "}"


## The one file that windows_swap cannot delete, and its folder. Neon Brass.console.exe waits until everything started
## from the game has ended, that helper too, so it still runs while the helper tries. The next start of the game can (#156).
## Only that file goes: the folder stays when it holds anything else.
static func clear_leftover(dir: String) -> void:
	var prev := dir + ".previous"
	if DirAccess.dir_exists_absolute(prev) and InstallFiles.game_only(prev, "Windows"):
		DirAccess.remove_absolute(prev.path_join("Neon Brass.console.exe"))
		DirAccess.remove_absolute(prev)


static func _install_windows(pkg: String, file: Dictionary) -> Dictionary:
	var exe := OS.get_executable_path()
	var dir := exe.get_base_dir()
	if not FileAccess.file_exists(dir.path_join("Neon Brass.pck")):
		return _fail("This copy of Neon Brass is not an installed download.")
	var parent := dir.get_base_dir()
	var s: Dictionary = await _prepare_stage(parent)
	if not s.ok:
		return _fail("The folder holding Neon Brass is not writable.")
	var stage: String = s.stage
	var tar := OS.get_environment("SystemRoot").path_join("System32/tar.exe")
	if OS.get_environment("SystemRoot") == "" or not FileAccess.file_exists(tar):
		await _rm_tree(stage)
		return _fail("Windows' own unpacker (tar.exe) was not found.")
	var list := await _run(tar, ["-tf", pkg])
	if list.code != 0 or not listing_ok(list.out, "Neon Brass"):
		await _rm_tree(stage)
		return _fail("The update package is not laid out as expected.")
	var ex := await _extract_saved(pkg, file, tar, ["-xf", pkg, "-C", stage])
	var new_dir := stage.path_join("Neon Brass")
	if ex.code != 0 or not FileAccess.file_exists(new_dir.path_join("Neon Brass.exe")) or not FileAccess.file_exists(new_dir.path_join("Neon Brass.pck")):
		await _rm_tree(stage)
		return _fail(ex.get("error", "The update package could not be unpacked."))
	var pid := OS.get_process_id()
	var restart := func(launch: bool) -> void:
		var cmd := windows_swap(dir, new_dir, stage, dir.path_join(exe.get_file()) if launch else "", parent.path_join(".neon-brass-update.log"), pid, InstallFiles.note_path(dir))
		OS.create_process("powershell.exe", ["-NoProfile", "-NonInteractive", "-WindowStyle", "Hidden", "-Command", cmd])
	return {"ok": true, "error": "", "restart": restart, "install_dir": dir}


## Download, verify and install in one go. Returns install()'s dictionary, or {"ok": false, "error"} from the
## first step that failed; the install is untouched on failure.
static func apply(file: Dictionary, progress: Callable = Callable(), abort: Callable = Callable()) -> Dictionary:
	if not OS.has_feature("template"):
		return _fail("This is not an installed copy of Neon Brass, so it cannot update itself.")
	var d: Dictionary = await download(file, progress, abort)
	if not d.ok:
		return _fail(d.error)
	var r: Dictionary = await install(d.path, file)
	DirAccess.remove_absolute(d.path)
	return r
