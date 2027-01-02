extends RefCounted
## The desktop updater's decisions (#104, docs/downloads.md): version order, manifest validation (only the
## site's own host, a fixed path, a real checksum), archive listings that stay inside their folder, and the
## launches that must never check (a checkout, headless, an off switch). Local test servers only.

const MockServer = preload("res://ai/tests/mock_llm_server.gd")
const Up = preload("res://runner/updater.gd")

const SHA := "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"


func _manifest(version: String = "0.2.0", over: Dictionary = {}) -> Dictionary:
	var f := {"name": "neon-brass-%s-linux-x86_64.tar.gz" % version, "size": 1000, "sha256": SHA,
		"url": "/download/files/%s/neon-brass-%s-linux-x86_64.tar.gz" % [version, version]}
	f.merge(over, true)
	return {"version": version, "files": {"linux": f, "mac": f.duplicate(), "windows": f.duplicate()}}


func _sign(manifest: Dictionary, key: CryptoKey, key_id: String, expires_at: int) -> void:
	var payload := Up.offer_payload(manifest, key_id, expires_at)
	var signature := Crypto.new().sign(HashingContext.HASH_SHA256, Up.offer_digest(payload), key)
	manifest.signature = {"key": key_id, "expires_at": expires_at, "value": Marshalls.raw_to_base64(signature)}


func run(t) -> bool:
	t.eq(Up.parse_version("0.1.12"), [0, 1, 12], "parse x.y.z")
	t.eq(Up.parse_version("v1.2.3-preview.abc"), [1, 2, 3], "a suffix is ignored")
	t.eq(Up.parse_version("2026.12.13-0752df8"), [2026, 12, 13], "a date label reads as numbers")
	t.eq(Up.parse_version("0.1.21-preview.0752df8"), [0, 1, 21], "a release dry-run preview reads as its release version")
	t.check(not Up.is_newer("999.0.0", "2027.01.02-0752df8"), "a short numeric test version sorts below a dated preview")
	t.check(Up.is_newer("999999999.999999999.999999999", "2027.01.02-0752df8"), "the maximum test version sorts above dated previews")
	t.check(Up.is_newer("999999999.999999999.999999999", "preview"), "a valid numeric test version sorts above an unreadable current label")
	t.eq(Up.parse_version("dev"), [], "no version")
	t.eq(Up.parse_version("1.2"), [], "two parts")
	t.eq(Up.parse_version("1.2.x"), [], "non-numeric part")
	t.check(Up.is_newer("0.1.13", "0.1.12"), "patch up is newer")
	t.check(Up.is_newer("0.2.0", "0.1.99"), "minor beats patch")
	t.check(Up.is_newer("0.1.10", "0.1.9"), "numeric, not lexical")
	t.check(not Up.is_newer("0.1.12", "0.1.12"), "same is not newer")
	t.check(not Up.is_newer("0.1.11", "0.1.12"), "older is not newer")
	t.check(not Up.is_newer("0.1.13-preview.abc", "0.1.12"), "a preview label is never offered")
	t.check(Up.is_newer("0.1.12", "0.1.12-preview.abc"), "the release after its preview")
	t.check(Up.is_newer("0.1.1", ""), "a build with no version is older than a release")
	t.check(not Up.is_newer("garbage", "0.1.0"), "an unreadable latest is not newer")

	var ok := Up.evaluate(_manifest(), "https://neonbrass.statechange.ai/download/latest.json", "0.1.0", "linux")
	t.check(ok.ok and ok.update, "a newer manifest offers an update")
	t.eq(ok.file.url, "https://neonbrass.statechange.ai:443/download/files/0.2.0/neon-brass-0.2.0-linux-x86_64.tar.gz", "the file is on the manifest's own host")
	var same := Up.evaluate(_manifest("0.1.0"), "https://x.test/download/latest.json", "0.1.0", "linux")
	t.check(same.ok and not same.update, "same version: nothing to offer")
	var nop := Up.evaluate(_manifest(), "https://x.test/download/latest.json", "0.1.0", "")
	t.check(nop.ok and not nop.update, "no package for this platform: nothing to offer")
	var only := {"version": "0.2.0", "files": {"mac": _manifest().files.mac}}
	t.check(not Up.evaluate(only, "https://x.test/m.json", "0.1.0", "linux").update, "platform missing from the manifest")
	t.check(not Up.evaluate("nope", "https://x.test/m.json", "0.1.0", "linux").ok, "not a dictionary")
	t.check(not Up.evaluate({"version": "x"}, "https://x.test/m.json", "0.1.0", "linux").ok, "bad version")
	for bad in [
		{"url": "https://evil.example/download/files/0.2.0/neon-brass-0.2.0-linux-x86_64.tar.gz"},
		{"url": "//evil.example/download/files/0.2.0/neon-brass-0.2.0-linux-x86_64.tar.gz"},
		{"url": "/download/files/0.2.0/../../x/neon-brass-0.2.0-linux-x86_64.tar.gz"},
		{"url": "/download/files/0.2.0/neon-brass-0.2.0-linux-x86_64.tar.gz?x=1"},
		{"url": "/other/neon-brass-0.2.0-linux-x86_64.tar.gz"},
		{"name": "evil.sh", "url": "/download/files/0.2.0/evil.sh"},
		{"sha256": "abc"},
		{"size": 0},
		{"size": 700 * 1024 * 1024},
	]:
		var r := Up.evaluate(_manifest("0.2.0", bad), "https://x.test/m.json", "0.1.0", "linux")
		t.check(not r.update, "rejected: %s" % JSON.stringify(bad))
		t.check(not r.ok and r.error != "", "rejected with a message: %s" % JSON.stringify(bad))

	# Signed offers use the same fixed offer encoding as scripts/update_offer.py. Keys stay in memory here.
	var crypto := Crypto.new()
	var release_key := crypto.generate_rsa(2048)
	var recovery_key := crypto.generate_rsa(2048)
	var trusted := {"release": release_key.save_to_string(true), "recovery": recovery_key.save_to_string(true)}
	t.eq(Up.test_trust_for_url("http://127.0.0.1:18000/download/latest.json", "loopback test pin", trusted),
		{"release": "loopback test pin"}, "test pin overrides production trust only on loopback")
	t.eq(Up.test_trust_for_url("https://neonbrass.statechange.ai/download/latest.json", "loopback test pin", trusted),
		trusted, "loopback test pin is ignored for a production URL")
	var signed := _manifest("0.2.0")
	_sign(signed, release_key, "release", 2_000_000_000)
	var hashed_preview := _manifest("0.1.21-preview.0752df8")
	_sign(hashed_preview, release_key, "release", 2_000_000_000)
	t.check(Up.verify_offer(hashed_preview, trusted, 1_900_000_000).ok, "a signed release dry-run preview verifies")
	var enforced := Up.evaluate(signed, "https://x.test/download/latest.json", "0.1.0", "linux", "enforce", trusted, 1_900_000_000)
	t.check(enforced.ok and enforced.update, "a current RSA-SHA256 offer is accepted in enforce mode")
	var signed_without_pins := Up.evaluate(signed, "https://x.test/download/latest.json", "0.1.0", "linux", "transition", {}, 1_900_000_000)
	t.check(signed_without_pins.ok and signed_without_pins.update, "a signed feed remains usable during no-pin transition")
	var rehearsal: Dictionary = _manifest("0.2.0")
	rehearsal.channel = "rehearsal"
	for platform in ["mac", "windows", "linux"]:
		var file: Dictionary = rehearsal.files[platform]
		file.url = "/download/files/0.2.0/" + file.name
	_sign(rehearsal, release_key, "release", 2_000_000_000)
	var local_rehearsal := Up.evaluate(rehearsal, "http://127.0.0.1:18181/download/latest.json", "0.1.0", "linux", "enforce", trusted, 1_900_000_000)
	t.check(local_rehearsal.ok and local_rehearsal.update, "a canonical signed rehearsal offer is accepted by the local test server")
	t.eq(rehearsal.files.linux.url, "/download/files/0.2.0/neon-brass-0.2.0-linux-x86_64.tar.gz", "rehearsal path matches pre-232 updater rules")
	var legacy_rehearsal: Dictionary = rehearsal.duplicate(true)
	legacy_rehearsal.files.linux.url = "/rehearsal/rehearsal-run/0.2.0/" + legacy_rehearsal.files.linux.name
	var bad_rehearsal := Up.evaluate(legacy_rehearsal, "http://127.0.0.1:18181/download/latest.json", "0.1.0", "linux", "transition", {}, 1_900_000_000)
	t.check(not bad_rehearsal.ok and bad_rehearsal.error.contains("somewhere other than"), "the pre-232 rehearsal path remains rejected")
	var fractional_size: Dictionary = _manifest("0.2.0")
	fractional_size.files.linux.size = 1000.5
	t.check(Up.offer_payload(fractional_size, "release", 2_000_000_000).is_empty(), "a signed package size must be an exact integer")
	var tampered: Dictionary = signed.duplicate(true)
	tampered.files.linux.sha256 = "f".repeat(64)
	var bad_signature := Up.evaluate(tampered, "https://x.test/download/latest.json", "0.1.0", "linux", "enforce", trusted, 1_900_000_000)
	t.check(not bad_signature.ok and not bad_signature.update and bad_signature.error == Up.SIGNATURE_ERROR, "a changed signed field is withheld")
	var wrong_key := Up.evaluate(signed, "https://x.test/download/latest.json", "0.1.0", "linux", "enforce",
		{"release": recovery_key.save_to_string(true)}, 1_900_000_000)
	t.check(not wrong_key.ok and not wrong_key.update, "a signature from the other public key is withheld")
	var expired: Dictionary = _manifest("0.2.0")
	_sign(expired, release_key, "release", 1_899_999_999)
	var expired_check := Up.evaluate(expired, "https://x.test/download/latest.json", "0.1.0", "linux", "enforce", trusted, 1_900_000_000)
	t.check(not expired_check.ok and not expired_check.update, "an expired offer is withheld")
	var downgraded: Dictionary = _manifest("0.1.0")
	_sign(downgraded, release_key, "release", 2_000_000_000)
	var downgrade_check := Up.evaluate(downgraded, "https://x.test/download/latest.json", "0.1.1", "linux", "enforce", trusted, 1_900_000_000)
	t.check(downgrade_check.ok and not downgrade_check.update, "an enforced signed downgrade is not offered")
	var no_signature: Dictionary = _manifest("0.2.0")
	var missing_check := Up.evaluate(no_signature, "https://x.test/download/latest.json", "0.1.0", "linux", "enforce", trusted, 1_900_000_000)
	t.check(not missing_check.ok and not missing_check.update and missing_check.error == Up.SIGNATURE_ERROR, "enforce mode refuses a missing signature with the plain message")
	var pinned_transition_missing := Up.evaluate(no_signature, "https://x.test/download/latest.json", "0.1.0", "linux", "transition", trusted, 1_900_000_000)
	t.check(not pinned_transition_missing.ok and not pinned_transition_missing.update, "transition refuses unsigned offers once pins exist")
	t.eq(Up.player_check_error(missing_check), Up.SIGNATURE_ERROR, "the player can see a signature failure")
	t.eq(Up.player_check_error({"offline": true, "error": "offline"}), "", "offline checks stay quiet")
	var old_unsigned := Up.evaluate(no_signature, "https://x.test/download/latest.json", "0.1.0", "linux", "transition", {})
	t.check(old_unsigned.ok and old_unsigned.update, "transition mode keeps the unsigned legacy offer working")
	var bad_transition := Up.evaluate(tampered, "https://x.test/download/latest.json", "0.1.0", "linux", "transition", trusted, 1_900_000_000)
	t.check(not bad_transition.ok and not bad_transition.update, "transition mode does not ignore a present invalid signature")
	var current_identity := "Identifier=com.statechangelabs.neonbrass\nTeamIdentifier=ABCDE12345\n"
	var good_identity := "Identifier=com.statechangelabs.neonbrass\nTeamIdentifier=ABCDE12345\n"
	var wrong_team := "Identifier=com.statechangelabs.neonbrass\nTeamIdentifier=ZZZZZ99999\n"
	var wrong_bundle := "Identifier=com.other.game\nTeamIdentifier=ABCDE12345\n"
	t.eq(Up.mac_identity_problem(current_identity, good_identity), "", "staged Mac identity matches bundle and team")
	t.check(Up.mac_identity_problem(current_identity, wrong_team).contains("different Apple team"), "codesign stub rejects a staged app from another Team ID")
	t.check(Up.mac_identity_problem(current_identity, wrong_bundle).contains("different Mac app"), "codesign stub rejects a staged app with another bundle id")


	t.check(Up.listing_ok("neon-brass/\nneon-brass/neon-brass.x86_64\nneon-brass/x.pck\n", "neon-brass"), "a clean listing")
	t.check(Up.listing_ok("Neon Brass.app/Contents/MacOS/Neon Brass\n", "Neon Brass.app"), "a clean mac listing")
	t.check(not Up.listing_ok("neon-brass/a\n../evil\n", "neon-brass"), "parent traversal")
	t.check(not Up.listing_ok("neon-brass/../../evil\n", "neon-brass"), "traversal inside")
	t.check(not Up.listing_ok("/etc/passwd\n", "neon-brass"), "absolute path")
	t.check(not Up.listing_ok("neon-brass/a\nother/b\n", "neon-brass"), "a second top-level folder")
	t.check(not Up.listing_ok("C:/Windows/x\n", "neon-brass"), "a drive path")
	t.check(not Up.listing_ok("", "neon-brass"), "an empty listing")
	if OS.get_name() != "Windows":   # a warning of the unpacker is no name in the archive (#147); GNU tar prints this one and succeeds
		for code in [0, 2]:
			var ran: Dictionary = await Up._run("/bin/sh", ["-c", "echo neon-brass/a; echo 'tar: Ignoring unknown extended header keyword' >&2; exit %d" % code])
			t.eq(ran.code, code, "whether it failed is what the exit code says")
			t.eq(ran.out, "neon-brass/a\n", "a listing without the unpacker's warnings")

	# What swaps the folders on Windows. harness/tests/test_windows_swap.py runs it; the fault behind the first check shows
	# only on Windows, where Move-Item moves the files one by one when a folder in use cannot be renamed (#156).
	var folder := "C:/A player's ‘ ’ ‚ ‛ games"
	var paths := {"old": folder + "/Neon Brass", "new": folder + "/stage/Neon Brass", "stage": folder + "/stage",
		"log": folder + "/helper.log", "notice": "C:/Users/O’Neil/kept.txt", "launch": folder + "/Neon Brass/Neon Brass.exe"}
	var swap := Up.windows_swap(paths.old, paths.new, paths.stage, paths.launch, paths.log, 7, paths.notice)
	t.check(not swap.contains("Move-Item"), "the swap on Windows moves a folder whole or not at all")
	for key in paths:
		var data := Marshalls.raw_to_base64(str(paths[key]).to_utf8_buffer())
		t.check(not swap.contains(paths[key]) and swap.contains("$%s=" % key + Up._ps(paths[key])) and swap.contains(data),
			"Windows receives the %s path as data" % key)
	t.check(swap.contains("Start-Process -FilePath $launch -WorkingDirectory $old"), "restart uses the decoded executable")
	t.check(swap.find("Start-Process") > swap.find("$swapped=$true") and swap.find("Start-Process") < swap.rfind("Clear-Folder $prev"), "the new game starts before the old folder is deleted")
	t.check(not Up.windows_swap("C:/g", "C:/n", "C:/s", "", "C:/l", 7).contains("Start-Process"), "no start when none is asked for")
	var wait := swap.find("GetProcessById(7).WaitForExit()")
	t.check(wait >= 0 and wait < swap.find("Rename-Folder $old") and not swap.contains("-Timeout"), "the old process must exit before the swap")

	# What the swap could not delete goes with a later start of the game, and nothing else with it.
	var spot := OS.get_user_data_dir().path_join("test_updater")
	var prev := spot.path_join("Neon Brass.previous")
	for kept in ["", "mine.txt"]:
		DirAccess.make_dir_recursive_absolute(prev)
		for n in ["Neon Brass.console.exe", kept]:
			if n != "":
				FileAccess.open(prev.path_join(n), FileAccess.WRITE).store_string("x")
		Up.clear_leftover(spot.path_join("Neon Brass"))
		t.eq(FileAccess.file_exists(prev.path_join("Neon Brass.console.exe")), kept != "", "mixed previous folders stay intact")
		t.eq(DirAccess.dir_exists_absolute(prev), kept != "", "its folder goes only when it is empty (%s)" % kept)
	DirAccess.remove_absolute(prev.path_join("mine.txt"))
	DirAccess.remove_absolute(prev.path_join("Neon Brass.console.exe"))
	DirAccess.remove_absolute(prev)
	Up.clear_leftover(spot.path_join("Neon Brass"))
	DirAccess.remove_absolute(spot)

	await _check_folder(t)

	# Where a redirect may lead: to the hosts the game names, over https, and to nothing that only looks like one.
	var at := Up.MANIFEST_URL
	var lies := "https://neon-brass-releases.nyc3.digitaloceanspaces.com/desktop/0.2.0/x.zip"
	t.eq(Up.redirect_target(at, lies), lies, "to our storage")
	t.eq(Up.redirect_target(at, "https://neonbrass.rakheja.xyz/download/files/x.zip"), "https://neonbrass.rakheja.xyz/download/files/x.zip", "to the older site")
	t.eq(Up.redirect_target(at, "/elsewhere/x.zip"), "https://neonbrass.statechange.ai:443/elsewhere/x.zip", "to another path of the site")
	for bad in ["http://neon-brass-releases.nyc3.digitaloceanspaces.com/x.zip", "https://evil.example/x.zip", "//evil.example/x.zip", "",
			"https://neonbrass.statechange.ai.evil.example/x.zip", "https://evil-neonbrass.statechange.ai/x.zip", "https://other.nyc3.digitaloceanspaces.com/x.zip",
			"https://neonbrass.statechange.ai@evil.example/x.zip", "https://evil.example/https://neonbrass.statechange.ai/x.zip", "https://evil.example?neonbrass.statechange.ai",
			"https://neonbrass.statechange.ai:8443/x.zip", "http://127.0.0.1:18700/x.zip", "https://127.0.0.1/x.zip", "file:///etc/passwd", "x.zip"]:
		var to := Up.redirect_target(at, bad)
		t.check(to == "" or to.begins_with("https://neonbrass.statechange.ai:443/"), "a redirect to '%s' leads nowhere else (%s)" % [bad, to])
	t.eq(Up.redirect_target("http://127.0.0.1:1/a", "http://127.0.0.1:2/b"), "http://127.0.0.1:2/b", "a test's server may lead to another one on this machine")
	t.eq(Up.redirect_target("http://127.0.0.1:1/a", "http://192.168.1.2/b"), "", "and to no other machine without https")
	await _elsewhere(t)

	# Launches that never check: this suite runs headless from a checkout.
	t.check(not Up.should_check(), "a headless checkout never checks")
	t.check(Up.manifest_url() == Up.MANIFEST_URL or Up.override_url() != "", "the manifest URL is the site's unless a test overrides it")
	t.eq(Up.MANIFEST_URL, "https://neonbrass.statechange.ai/download/latest.json", "the complete manifest address")
	var saved := Settings._cfg
	Settings._cfg = ConfigFile.new()
	Settings._cfg.set_value("updates", "check", false)
	t.check(not Up.check_launch(false, true, false), "the setting disables a regular desktop check")
	Settings._cfg.set_value("updates", "check", true)
	t.check(Up.check_launch(false, true, false), "a regular desktop launch checks with the setting enabled")
	t.check(not Up.check_launch(false, true, false), "only once per launch")
	Settings._cfg = saved
	Up._checked = false
	return true


func _check_folder(t) -> void:
	var root := OS.get_user_data_dir().path_join("install-check-" + str(Time.get_ticks_usec()))
	var game := root.path_join("game")
	var outside := root.path_join("target.txt")
	var folder := game.path_join("notes")
	DirAccess.make_dir_recursive_absolute(game)
	FileAccess.open(outside, FileAccess.WRITE).store_string("keep")
	for platform in ["Linux", "Windows", "macOS"]:
		var names: Array = Up.InstallFiles.FILES[platform]
		for name in names:
			var file := game.path_join(name)
			DirAccess.make_dir_recursive_absolute(file.get_base_dir())
			FileAccess.open(file, FileAccess.WRITE).store_string("game")
		t.check(Up.InstallFiles.game_only(game, platform), "a packaged %s game" % platform)
		for n in Up.InstallFiles.METADATA:
			FileAccess.open(game.path_join(n), FileAccess.WRITE).store_string("system")
		t.check(Up.InstallFiles.game_only(game, platform), "system metadata in %s" % platform)
		for n in Up.InstallFiles.METADATA:
			DirAccess.remove_absolute(game.path_join(n))
		var extra := game.path_join("Contents/Resources/.extra" if platform == "macOS" else ".extra")
		FileAccess.open(extra, FileAccess.WRITE).store_string("keep")
		t.check(not Up.InstallFiles.game_only(game, platform), "an extra file in %s" % platform)
		DirAccess.remove_absolute(extra)
		DirAccess.make_dir_absolute(folder)
		t.check(not Up.InstallFiles.game_only(game, platform), "an extra folder in %s" % platform)
		DirAccess.remove_absolute(folder)
		if OS.get_name() != "Windows":
			var d := DirAccess.open(game)
			t.eq(d.create_link(outside, game.path_join(".directory")), OK, "make a test link")
			t.check(not Up.InstallFiles.game_only(game, platform), "a link is not metadata")
			d.remove(".directory")
		for name in names:
			DirAccess.remove_absolute(game.path_join(name))
		if platform == "macOS":
			var dirs := Up.InstallFiles.BUNDLE_DIRS.duplicate()
			dirs.reverse()
			for child in dirs:
				DirAccess.remove_absolute(game.path_join(child))
	var stale := root.path_join(".neon-brass-update.42/neon-brass")
	DirAccess.make_dir_recursive_absolute(stale)
	for file in Up.InstallFiles.FILES.Linux:
		FileAccess.open(stale.path_join(file), FileAccess.WRITE).store_string("fixture")
	t.eq(Up.InstallFiles.abandoned(game, "", "Linux").size(), 1, "a complete stage is recognized")
	t.eq(Up.InstallFiles.abandoned(game, stale.get_base_dir(), "Linux").size(), 0, "leave the active stage alone")
	FileAccess.open(stale.path_join("notes"), FileAccess.WRITE).store_string("keep")
	t.eq(Up.InstallFiles.abandoned(game, "", "Linux").size(), 0, "a mixed stage is left alone")
	for file in Up.InstallFiles.FILES.Linux + ["notes"]:
		DirAccess.remove_absolute(stale.path_join(file))
	DirAccess.remove_absolute(stale)
	DirAccess.remove_absolute(stale.get_base_dir())
	t.check(not Up.InstallFiles.game_only(root.path_join("missing")), "an unreadable folder is refused")
	t.eq(FileAccess.get_file_as_string(outside), "keep", "the link target was left alone")
	if OS.get_name() in ["macOS", "Linux"]:
		var late := game.path_join("arrived.txt")
		FileAccess.open(late, FileAccess.WRITE).store_string("keep")
		await Up._retire_previous(root, game)
		t.eq(FileAccess.get_file_as_string(late), "keep", "the retirement check keeps a late file")
		t.check(Up.InstallFiles.take_notice(root).contains(game), "the notice names the kept folder")
		DirAccess.remove_absolute(late)
	DirAccess.remove_absolute(outside)
	DirAccess.remove_absolute(game)
	DirAccess.remove_absolute(root)


## The site sends the game on to where the package lies: that is followed, and only the promised bytes count. The
## manifest, which says what is promised, comes from the site itself.
func _elsewhere(t) -> void:
	var site := MockServer.new()
	var store := MockServer.new()
	if not site.start() or not store.start():
		t.check(false, "no port for the test's servers")
		return
	var name := "neon-brass-update-test-%d-%d.tar.gz" % [OS.get_process_id(), Time.get_ticks_usec()]
	var rel := "/download/files/0.2.0/" + name
	var body := "the package"
	var f := {"name": name, "size": body.length(), "sha256": body.sha256_text(), "url": rel}
	site.routes["/download/latest.json"] = {"chunks": [JSON.stringify({"version": "0.2.0", "files": {Up.platform_key(): f}})]}
	site.routes["/moved.json"] = {"status": 302, "chunks": ["Moved"], "headers": ["Location: /download/latest.json"]}
	site.routes[rel] = {"status": 302, "chunks": ["Moved"], "headers": ["Location: " + store.url() + "/desktop/0.2.0/" + name]}
	store.routes["/desktop/0.2.0/" + name] = {"chunks": [body]}

	var found: Dictionary = await Up.check(site.url() + "/download/latest.json")
	t.check(found.get("update", false), "the site offers the version")
	var got: Dictionary = await Up.download(found.file)
	t.check(got.ok and FileAccess.get_file_as_string(got.path) == body, "a package that lies elsewhere is downloaded (%s)" % got.error)
	if got.ok:
		var reader := "/bin/echo" if OS.get_name() != "Windows" else OS.get_environment("SystemRoot").path_join("System32/cmd.exe")
		var args := ["ok"] if OS.get_name() != "Windows" else ["/d", "/c", "echo ok"]
		var read: Dictionary = await Up._extract_saved(got.path, found.file, reader, args)
		t.check(read.code == 0 and read.out.strip_edges() == "ok", "an intact file reaches the extractor")
		FileAccess.open(got.path, FileAccess.WRITE).store_string("the pakcage")
		read = await Up._extract_saved(got.path, found.file, reader, args)
		t.check(read.code != 0 and read.error.contains("checksum"), "a changed file on disk stops extraction")
		FileAccess.open(got.path, FileAccess.WRITE).store_string("short")
		read = await Up._extract_saved(got.path, found.file, reader, args)
		t.check(read.code != 0 and read.error.contains("size"), "a short file on disk stops extraction")
		DirAccess.remove_absolute(got.path)
	# Three redirects are allowed. Each hop must satisfy the same rules as the first.
	site.routes[rel] = {"status": 301, "chunks": ["Moved"], "headers": ["Location: /two"]}
	site.routes["/two"] = {"status": 307, "chunks": ["Moved"], "headers": ["Location: /three"]}
	site.routes["/three"] = {"status": 308, "chunks": ["Moved"], "headers": ["Location: " + store.url() + "/desktop/0.2.0/" + name]}
	got = await Up.download(found.file)
	t.check(got.ok and FileAccess.get_file_as_string(got.path) == body, "three redirects deliver only the final body")
	if got.ok:
		DirAccess.remove_absolute(got.path)
	for bad in [["the pakcage", "checksum"], ["the package and more", "size"], ["the pack", "size"]]:
		store.routes["/desktop/0.2.0/" + name] = {"chunks": [bad[0]]}
		got = await Up.download(found.file)
		t.check(not got.ok and got.error.contains(bad[1]), "elsewhere lies '%s': refused for its %s (%s)" % [bad[0], bad[1], got.error])
	store.routes["/desktop/0.2.0/" + name] = {"status": 302, "chunks": ["Moved"], "headers": ["Location: /four"]}
	store.routes["/four"] = {"chunks": [body]}
	store.requests.clear()
	got = await Up.download(found.file)
	t.check(not got.ok and got.error.contains("too often"), "a fourth redirect to a valid file is refused")
	t.eq(store.requests.size(), 1, "the fourth destination was never asked")
	site.routes["/three"] = {"status": 302, "chunks": ["Moved"], "headers": ["Location: https://example.com/" + name]}
	got = await Up.download(found.file)
	t.check(not got.ok and got.error.contains("somewhere other"), "the third hop cannot switch to another host")
	site.routes[rel] = {"status": 302, "chunks": ["Moved"], "headers": ["Location: " + store.url() + "/desktop/0.2.0/" + name]}
	store.routes.clear()
	got = await Up.download(found.file)
	t.check(not got.ok and got.error.contains("404"), "nothing lies there: refused (%s)" % got.error)
	site.routes[rel] = {"status": 302, "chunks": ["Moved"], "headers": ["Location: " + rel]}
	site.requests.clear()
	got = await Up.download(found.file)
	t.check(not got.ok and got.error.contains("too often"), "sent round in a circle: refused (%s)" % got.error)
	t.eq(site.requests.size(), Up.PACKAGE_REDIRECTS + 1, "and asked no more often than that")
	for where in ["https://example.com/" + name, "http://neonbrass.statechange.ai/" + name, ""]:
		site.routes[rel] = {"status": 302, "chunks": ["Moved"], "headers": ["Location: " + where]}
		got = await Up.download(found.file)
		t.check(not got.ok and got.error.contains("somewhere other"), "sent on to '%s': refused (%s)" % [where, got.error])
	var path := Up.staging_root().path_join(name)
	t.check(not FileAccess.file_exists(path) and not FileAccess.file_exists(path + ".part"), "nothing of a refused package stays")
	found = await Up.check(site.url() + "/moved.json")
	t.check(not found.ok and not found.update, "a manifest that lies elsewhere is not taken")
	site.stop()
	store.stop()
