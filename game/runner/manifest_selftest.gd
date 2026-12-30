extends RefCounted
## Experimental offline check for exported games. The release updater is unchanged.
## scripts/make_signature_fixture.mjs generates the test file before the export.

const PLATFORMS := ["linux", "mac", "windows"]
const REFUSAL := "We couldn't verify this update. You can keep playing."


static func _verified(offer: Dictionary, trusted: Dictionary) -> bool:
	var sig: Dictionary = offer.get("signature", {})
	var id: String = sig.get("key", "")
	if not trusted.has(id):
		return false
	var fields := ["Neon Brass update 1", id, offer.version]
	for platform in PLATFORMS:
		if not offer.files.has(platform):
			return false
		var file: Dictionary = offer.files[platform]
		if not (file.size is float or file.size is int) or file.size != int(file.size):
			return false
		fields.append([platform, file.name, int(file.size), file.sha256, file.url])
	var digest := JSON.stringify(fields).sha256_buffer()
	var signature := Marshalls.base64_to_raw(sig.get("value", ""))
	return not signature.is_empty() and Crypto.new().verify(HashingContext.HASH_SHA256, digest, signature, trusted[id])


static func _evaluate(offer: Dictionary, trusted: Dictionary, platform: String) -> Dictionary:
	if not _verified(offer, trusted):
		return {"update": false, "error": REFUSAL}
	return Updater.evaluate(offer, Updater.MANIFEST_URL, "0.1.0", platform)


static func _refused(offer: Dictionary, trusted: Dictionary) -> bool:
	var result := _evaluate(offer, trusted, "mac")
	return not result.update and result.error == REFUSAL


static func run() -> Dictionary:
	var fixture: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://signature_test.json"))
	if not fixture is Dictionary:
		return {"ok": false, "error": "Build the local signature fixture before export."}
	var trusted := {}
	for id in ["release", "spare"]:
		var key := CryptoKey.new()
		if key.load_from_string(fixture.public_keys[id], true) != OK or not key.is_public_only():
			return {"ok": false, "error": "Could not load the test public key."}
		trusted[id] = key

	var tests := {}
	for id in ["release", "spare"]:
		var offer: Dictionary = fixture.offers[id]
		for platform in PLATFORMS:
			tests[id + " " + platform] = _evaluate(offer, trusted, platform).update
	var original: Dictionary = fixture.offers.release
	var changed := original.duplicate(true)
	changed.erase("signature")
	tests["unsigned"] = _refused(changed, trusted)
	changed = original.duplicate(true)
	changed.signature.key = "unknown"
	tests["unknown key"] = _refused(changed, trusted)
	tests["other trusted key"] = _refused(original, {"release": trusted.spare})
	changed = original.duplicate(true)
	changed.files.mac.size += 0.5
	tests["non-integer size"] = _refused(changed, trusted)
	changed = original.duplicate(true)
	changed.signature.value = fixture.offers.spare.signature.value
	tests["wrong signature"] = _refused(changed, trusted)
	changed = original.duplicate(true)
	changed.version = "999.0.1"
	tests["changed version"] = _refused(changed, trusted)
	changed = original.duplicate(true)
	changed.files.erase("linux")
	tests["missing platform"] = _refused(changed, trusted)
	for platform in PLATFORMS:
		for field in ["name", "size", "sha256", "url"]:
			changed = original.duplicate(true)
			var file: Dictionary = changed.files[platform]
			if field == "size":
				file.size += 1
			else:
				file[field] += "x"
			tests[platform + " " + field] = _refused(changed, trusted)
	return {"ok": not tests.values().has(false), "tests": tests, "platform": OS.get_name(),
			"packaged": OS.has_feature("template"), "engine": Engine.get_version_info().string}
