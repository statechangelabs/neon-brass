extends SceneTree
## Focused cross-language test: Python/OpenSSL signs both update keys; Godot Crypto verifies them.

const Up := preload("res://runner/updater.gd")


func _initialize() -> void:
	var path := OS.get_environment("NB_TEST_UPDATE_SIGNATURE_FIXTURE")
	if path == "":
		push_error("missing OpenSSL update-offer fixture")
		quit(2)
		return
	var fixture: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not (fixture is Dictionary) or not (fixture.get("cases", null) is Array) or not (fixture.get("trusted_keys", null) is Dictionary):
		push_error("invalid OpenSSL update-offer fixture")
		quit(2)
		return
	var keys: Dictionary = fixture.trusted_keys
	for item in fixture.cases:
		if not (item is Dictionary) or not (item.get("manifest", null) is Dictionary):
			push_error("invalid signed offer case")
			quit(2)
			return
		var offer: Dictionary = item.manifest
		var key_id := str(item.get("key_id", ""))
		var now_unix := int(item.get("now_unix", 0))
		var signature: Dictionary = offer.get("signature", {})
		var expires := int(signature.get("expires_at", 0))
		var payload := Up.offer_payload(offer, key_id, expires)
		var verified := Up.verify_offer(offer, keys, now_unix)
		var evaluated := Up.evaluate(offer, "https://x.test/download/latest.json", "0.1.0", "linux", "enforce", keys, now_unix)
		var expect_update := bool(item.get("expect_update", true))
		if payload.is_empty() or not verified.ok or not evaluated.ok or evaluated.update != expect_update or payload.get_string_from_utf8() != str(item.get("payload", "")):
			push_error("OpenSSL %s offer did not verify in Godot Crypto" % key_id)
			quit(1)
			return
	print("OpenSSL release, recovery, and hashed-preview RSA-SHA256 offers verified by Godot Crypto")
	quit(0)
