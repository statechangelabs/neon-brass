extends SceneTree
## Focused cross-language test: Python/OpenSSL signs one offer; this script verifies it with Godot Crypto.

const Up := preload("res://runner/updater.gd")


func _initialize() -> void:
	var path := OS.get_environment("NB_TEST_UPDATE_SIGNATURE_FIXTURE")
	if path == "":
		push_error("missing OpenSSL update-offer fixture")
		quit(2)
		return
	var fixture: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (fixture is Dictionary) or not (fixture.get("manifest", null) is Dictionary) or not (fixture.get("trusted_keys", null) is Dictionary):
		push_error("invalid OpenSSL update-offer fixture")
		quit(2)
		return
	var offer: Dictionary = fixture.manifest
	var keys: Dictionary = fixture.trusted_keys
	var signature: Dictionary = offer.get("signature", {})
	var expires := int(signature.get("expires_at", 0))
	var payload := Up.offer_payload(offer, str(signature.get("key", "")), expires)
	var verified := Up.verify_offer(offer, keys, int(fixture.now_unix))
	var evaluated := Up.evaluate(offer, "https://x.test/download/latest.json", "0.1.0", "linux", "enforce", keys, int(fixture.now_unix))
	if payload.is_empty() or not verified.ok or not evaluated.ok or not evaluated.update:
		var details := {}
		var name_re := RegEx.create_from_string(Up.FILE_NAME_RE)
		var sha_re := RegEx.create_from_string("^[0-9a-fA-F]{64}$")
		var path_re := RegEx.create_from_string("^/[A-Za-z0-9/._-]+$")
		for platform in Up.SIGNED_PLATFORMS:
			var file: Dictionary = offer.files.get(platform, {})
			var file_name := str(file.get("name", ""))
			var file_sha := str(file.get("sha256", ""))
			var file_path := str(file.get("url", ""))
			details[platform] = {"name_ok": name_re.search(file_name) != null, "size_type": typeof(file.get("size", null)),
				"sha_ok": sha_re.search(file_sha) != null, "path_ok": path_re.search(file_path) != null,
				"path": file_path}
		var public_pem := str(keys.get("release", ""))
		var key := CryptoKey.new()
		var key_load := key.load_from_string(public_pem, true)
		var raw_signature := Marshalls.base64_to_raw(str(signature.get("value", "")))
		var digest := Up.offer_digest(payload)
		var direct_verify := Crypto.new().verify(HashingContext.HASH_SHA256, digest, raw_signature, key) if key_load == OK else false
		var diagnostics := {"version_ok": not Up.parse_version(str(offer.get("version", ""))).is_empty(),
			"payload_bytes": payload.size(), "signature_ok": verified.ok, "evaluation": evaluated, "files": details}
		diagnostics.merge({"payload_matches_python": payload.get_string_from_utf8() == str(fixture.get("payload", "")),
			"key_load": key_load, "signature_bytes": raw_signature.size(), "digest_bytes": digest.size(), "direct_verify": direct_verify}, true)
		push_error("OpenSSL offer did not verify: " + JSON.stringify(diagnostics))
		quit(1)
		return
	print("OpenSSL RSA-SHA256 offer verified by Godot Crypto")
	quit(0)
