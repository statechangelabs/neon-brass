class_name AiHttp
extends RefCounted
## Non-blocking HTTP(S) helper built on HTTPClient. Every call is a coroutine
## that yields one frame (SceneTree.process_frame) per poll, so the game never
## stalls while a model thinks or a model file downloads.
##
## Works from game code and from `-s` SceneTree scripts (headless CLI).
## Supports streaming (line callback or raw chunk callback), abort by deadline
## or by a Callable, redirects, and Range requests (download resume).

const DEFAULT_TIMEOUT_MS := 30000


## User-entered model endpoints allow HTTPS everywhere and plain HTTP only for a loopback server.
## Query strings and fragments are refused because they commonly carry credentials and are copied to traces.
static func validate_base_url(raw: String) -> Dictionary:
	var url := raw.strip_edges()
	if url.length() < 8 or url.length() > 2048 or url.contains(" ") or url.contains("\\"):
		return {"ok": false, "url": "", "error": "Enter a valid endpoint URL."}
	for ch in url:
		var code := ch.unicode_at(0)
		if code < 0x21 or code == 0x7f:
			return {"ok": false, "url": "", "error": "Enter a valid endpoint URL."}
	var scheme := ""
	var rest := ""
	var lower := url.to_lower()
	if lower.begins_with("https://"):
		scheme = "https"
		rest = url.substr(8)
	elif lower.begins_with("http://"):
		scheme = "http"
		rest = url.substr(7)
	else:
		return {"ok": false, "url": "", "error": "Use https://, or http:// for localhost only."}
	if rest.contains("?") or rest.contains("#"):
		return {"ok": false, "url": "", "error": "Do not put credentials or query strings in the endpoint URL."}
	var slash := rest.find("/")
	var authority := rest if slash < 0 else rest.substr(0, slash)
	var path := "" if slash < 0 else rest.substr(slash)
	if authority == "" or authority.contains("@") or authority.contains("%"):
		return {"ok": false, "url": "", "error": "Endpoint URLs cannot contain credentials."}
	var host := ""
	var port_text := ""
	if authority.begins_with("["):
		var close := authority.find("]")
		if close <= 1:
			return {"ok": false, "url": "", "error": "Enter a valid endpoint host."}
		host = authority.substr(1, close - 1).to_lower()
		var tail := authority.substr(close + 1)
		if tail != "":
			if not tail.begins_with(":"):
				return {"ok": false, "url": "", "error": "Enter a valid endpoint port."}
			port_text = tail.substr(1)
		if not RegEx.create_from_string("^[0-9a-f:]+$").search(host):
			return {"ok": false, "url": "", "error": "Enter a valid endpoint host."}
	else:
		if authority.count(":") > 1:
			return {"ok": false, "url": "", "error": "Wrap IPv6 hosts in brackets."}
		var colon := authority.rfind(":")
		host = authority if colon < 0 else authority.substr(0, colon)
		port_text = "" if colon < 0 else authority.substr(colon + 1)
		if host == "" or host.length() > 253 or host.begins_with(".") or host.ends_with("."):
			return {"ok": false, "url": "", "error": "Enter a valid endpoint host."}
		for label in host.to_lower().split("."):
			if label == "" or label.length() > 63 or label.begins_with("-") or label.ends_with("-"):
				return {"ok": false, "url": "", "error": "Enter a valid endpoint host."}
			for ch in label.to_lower():
				if not (ch in "abcdefghijklmnopqrstuvwxyz0123456789-"):
					return {"ok": false, "url": "", "error": "Enter a valid endpoint host."}
		host = host.to_lower()
	if port_text != "":
		if not port_text.is_valid_int() or int(port_text) < 1 or int(port_text) > 65535:
			return {"ok": false, "url": "", "error": "Enter a valid endpoint port."}
	elif authority.ends_with(":"):
		return {"ok": false, "url": "", "error": "Enter a valid endpoint port."}
	var local := host in ["localhost", "127.0.0.1", "::1"]
	if scheme == "http" and not local:
		return {"ok": false, "url": "", "error": "Use HTTPS for remote model servers."}
	return {"ok": true, "url": "%s://%s%s" % [scheme, authority.to_lower(), path], "error": ""}


static func valid_model_id(raw: String) -> bool:
	var model := raw.strip_edges()
	if model.length() < 1 or model.length() > 256 or model.begins_with("/") or model.ends_with("/"):
		return false
	if not model.substr(0, 1) in "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789":
		return false
	for ch in model:
		if not (ch in "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._:/-"):
			return false
	return true


static func sanitize_record_value(value: Variant, key: String = "") -> Variant:
	if key in ["api_key", "password", "token", "access_token", "authorization"]:
		return "[redacted]" if str(value) != "" else ""
	if key == "base_url":
		return safe_url_for_record(str(value))
	if key == "error" or key.ends_with("_error"):
		return redact_error(str(value)).substr(0, 300)
	if value is Dictionary:
		var out: Dictionary = {}
		for k in value.keys():
			out[k] = sanitize_record_value(value[k], str(k))
		return out
	if value is Array:
		var out: Array = []
		for v in value:
			out.append(sanitize_record_value(v))
		return out
	return value


## Remove URL credentials and query material before a config reaches a trace or replay.
static func safe_url_for_record(raw: String) -> String:
	var url := raw.strip_edges()
	var sep := url.find("://")
	if sep < 0:
		return "[invalid endpoint]" if url != "" else ""
	var scheme := url.substr(0, sep).to_lower()
	if scheme not in ["http", "https"]:
		return "[invalid endpoint]"
	var rest := url.substr(sep + 3)
	var cut := rest.length()
	for marker in ["?", "#"]:
		var i := rest.find(marker)
		if i >= 0:
			cut = mini(cut, i)
	rest = rest.substr(0, cut)
	var slash := rest.find("/")
	var path := "" if slash < 0 else rest.substr(slash)
	var authority := rest if slash < 0 else rest.substr(0, slash)
	var at := authority.rfind("@")
	if at >= 0:
		authority = authority.substr(at + 1)
	if authority == "":
		return "[invalid endpoint]"
	return "%s://%s%s" % [scheme, authority, path]


static func resolve_redirect_url(current_url: String, location: String) -> String:
	var loc := location.strip_edges()
	var lower := loc.to_lower()
	if lower.begins_with("http://") or lower.begins_with("https://"):
		return loc
	var base := parse_url(current_url)
	var origin := str(base.get("origin", ""))
	if loc.begins_with("//"):
		return str(base.get("scheme", "https")) + ":" + loc
	if loc.begins_with("/"):
		return origin + loc
	var path := str(base.get("path", "/"))
	for marker in ["?", "#"]:
		var i := path.find(marker)
		if i >= 0:
			path = path.substr(0, i)
	if loc.begins_with("?") or loc.begins_with("#"):
		return origin + path + loc
	var slash := path.rfind("/")
	var dir := path.substr(0, slash + 1) if slash >= 0 else "/"
	return origin + dir + loc


## Redirects keep the endpoint's HTTPS/loopback policy; Authorization is never sent over remote plaintext HTTP.
static func redirect_policy(from_url: String, to_url: String, headers: PackedStringArray = PackedStringArray()) -> Dictionary:
	var from := parse_url(from_url)
	var query := to_url.find("?")
	var fragment := to_url.find("#")
	var end := to_url.length()
	if query >= 0:
		end = mini(end, query)
	if fragment >= 0:
		end = mini(end, fragment)
	var target_clean := to_url.substr(0, end)
	var target := validate_base_url(target_clean)
	if not bool(target.get("ok", false)):
		return {"ok": false, "error": "Redirect refused: " + str(target.get("error", "invalid endpoint"))}
	var next := parse_url(target_clean)
	if str(from.get("scheme", "")) == "https" and str(next.get("scheme", "")) != "https":
		return {"ok": false, "error": "Redirect refused: HTTPS downgrade."}
	var has_auth := false
	for h in headers:
		if str(h).to_lower().begins_with("authorization:"):
			has_auth = true
			break
	var local := str(next.get("host", "")).trim_prefix("[").trim_suffix("]").to_lower() in ["localhost", "127.0.0.1", "::1"]
	if has_auth and str(next.get("scheme", "")) != "https" and not local:
		return {"ok": false, "error": "Redirect refused: Authorization cannot be sent to remote plaintext HTTP."}
	return {"ok": true, "url": target_clean}


## Redact provider keys and bearer values before errors are shown or persisted.
static func redact_error(text: String, active_key: String = "") -> String:
	var safe := text
	if active_key != "":
		safe = safe.replace(active_key, "[redacted]")
	safe = RegEx.create_from_string("(?i)Bearer\\s+[^\\s\\\"'`,;)}]+").sub(safe, "Bearer [redacted]", true)
	safe = RegEx.create_from_string("(sk-[A-Za-z0-9_\\-\\*\\.]{4,}|AIza[0-9A-Za-z_\\-]{8,}|cbk_[0-9a-fA-F]{16,})").sub(safe, "[redacted]", true)
	return safe


## Parse "http(s)://host[:port]/path?q" into parts.
static func parse_url(url: String) -> Dictionary:
	var scheme := "http"
	var rest := url
	var i := url.find("://")
	if i >= 0:
		scheme = url.substr(0, i).to_lower()
		rest = url.substr(i + 3)
	var slash := rest.find("/")
	var hostport := rest if slash < 0 else rest.substr(0, slash)
	var path := "/" if slash < 0 else rest.substr(slash)
	var host := hostport
	var port := 443 if scheme == "https" else 80
	var colon := hostport.rfind(":")
	if colon > 0 and not hostport.ends_with("]"):
		host = hostport.substr(0, colon)
		port = int(hostport.substr(colon + 1))
	return {"scheme": scheme, "host": host, "port": port, "path": path,
		"origin": "%s://%s:%d" % [scheme, host, port]}


static func join_url(base_url: String, path: String) -> String:
	var b := base_url.strip_edges()
	while b.ends_with("/"):
		b = b.substr(0, b.length() - 1)
	if not path.begins_with("/"):
		path = "/" + path
	return b + path


## Quiet JSON parse: returns null on error instead of printing engine errors.
static func parse_json(text: String) -> Variant:
	if text.strip_edges() == "":
		return null
	var j := JSON.new()
	if j.parse(text) != OK:
		return null
	return j.data


static func _tree() -> SceneTree:
	return Engine.get_main_loop() as SceneTree


static func _wait_frame() -> void:
	var t := _tree()
	if t != null:
		await t.process_frame
	else:
		OS.delay_msec(2)


## Perform a request.
## opts:
##   timeout_ms: int        hard deadline for the whole request (default 30 s)
##   on_line: Callable(String)          called per '\n'-terminated line (streaming APIs)
##   on_chunk: Callable(PackedByteArray) called per body chunk (downloads); body not buffered
##   on_headers: Callable(status:int, headers:Dictionary) once, before the body (final hop only)
##   should_abort: Callable() -> bool  polled every frame
##   max_redirects: int (default 5)
##   read_chunk_size: int (default 65536)
##   body_raw: PackedByteArray        binary request body (sent instead of `body`; e.g. a multipart WAV upload)
## Returns {"ok":bool, "status":int, "headers":Dictionary(lowercase keys), "body":String,
##          "error":String, "aborted":bool, "timed_out":bool, "elapsed_ms":int, "url":String(final)}
static func request(method: int, url: String, headers: PackedStringArray = PackedStringArray(),
		body: String = "", opts: Dictionary = {}) -> Dictionary:
	var t0 := Time.get_ticks_msec()
	var timeout_ms: int = int(opts.get("timeout_ms", DEFAULT_TIMEOUT_MS))
	var max_redirects: int = int(opts.get("max_redirects", 5))
	var cur_url := url
	var res: Dictionary = {}
	for _hop in range(max_redirects + 1):
		res = await _request_once(method, cur_url, headers, body, opts, t0, timeout_ms)
		var st: int = res.get("status", 0)
		if st in [301, 302, 303, 307, 308] and res.headers.has("location"):
			var loc := resolve_redirect_url(cur_url, str(res.headers.location))
			var policy := redirect_policy(cur_url, loc, headers)
			if not bool(policy.get("ok", false)):
				return {"ok": false, "status": st, "headers": res.get("headers", {}), "body": "",
					"error": str(policy.error), "aborted": false, "timed_out": false,
					"elapsed_ms": Time.get_ticks_msec() - t0, "url": safe_url_for_record(loc)}
			if parse_url(loc).origin != parse_url(cur_url).origin:
				# Never forward credentials to another host (e.g. HF -> CDN).
				var kept := PackedStringArray()
				for h in headers:
					if not h.to_lower().begins_with("authorization:"):
						kept.append(h)
				headers = kept
			cur_url = loc
			if st == 303:
				method = HTTPClient.METHOD_GET
				body = ""
			continue
		break
	res["elapsed_ms"] = Time.get_ticks_msec() - t0
	res["url"] = safe_url_for_record(cur_url)
	return res


static func _request_once(method: int, url: String, headers: PackedStringArray, body: String,
		opts: Dictionary, t0: int, timeout_ms: int) -> Dictionary:
	var out := {"ok": false, "status": 0, "headers": {}, "body": "", "error": "",
		"aborted": false, "timed_out": false}
	var u := parse_url(url)
	var on_line: Callable = opts.get("on_line", Callable())
	var on_chunk: Callable = opts.get("on_chunk", Callable())
	var should_abort: Callable = opts.get("should_abort", Callable())
	var c := HTTPClient.new()
	c.read_chunk_size = int(opts.get("read_chunk_size", 65536))
	var tls: TLSOptions = TLSOptions.client() if u.scheme == "https" else null
	var err := c.connect_to_host(u.host, u.port, tls)
	if err != OK:
		out.error = "connect_failed:%d" % err
		return out

	var check := func() -> String:
		if Time.get_ticks_msec() - t0 > timeout_ms:
			return "timeout"
		if should_abort.is_valid() and should_abort.call():
			return "aborted"
		return ""

	# Connect.
	while c.get_status() in [HTTPClient.STATUS_RESOLVING, HTTPClient.STATUS_CONNECTING]:
		c.poll()
		var why: String = check.call()
		if why != "":
			c.close()
			return _fail(out, why)
		await _wait_frame()
	if c.get_status() != HTTPClient.STATUS_CONNECTED:
		out.error = "connect_failed:status_%d" % c.get_status()
		c.close()
		return out

	var hdrs := PackedStringArray(headers)
	if opts.has("body_raw"):
		err = c.request_raw(method, u.path, hdrs, opts.body_raw)
	else:
		err = c.request(method, u.path, hdrs, body)
	if err != OK:
		out.error = "request_failed:%d" % err
		c.close()
		return out
	while c.get_status() == HTTPClient.STATUS_REQUESTING:
		c.poll()
		var why2: String = check.call()
		if why2 != "":
			c.close()
			return _fail(out, why2)
		await _wait_frame()
	if not c.has_response():
		out.error = "no_response:status_%d" % c.get_status()
		c.close()
		return out

	out.status = c.get_response_code()
	var hd := {}
	for line in c.get_response_headers():
		var k := line.find(":")
		if k > 0:
			hd[line.substr(0, k).strip_edges().to_lower()] = line.substr(k + 1).strip_edges()
	out.headers = hd
	var is_redirect: bool = out.status in [301, 302, 303, 307, 308] and hd.has("location")
	var on_headers: Callable = opts.get("on_headers", Callable())
	if on_headers.is_valid() and not is_redirect:
		on_headers.call(out.status, hd)

	var buf := PackedByteArray()      # whole body (when not streaming to on_chunk)
	var linebuf := PackedByteArray()  # pending partial line
	while c.get_status() == HTTPClient.STATUS_BODY:
		c.poll()
		var got_any := false
		while c.get_status() == HTTPClient.STATUS_BODY:
			var chunk := c.read_response_body_chunk()
			if chunk.is_empty():
				break
			got_any = true
			if is_redirect:
				continue
			if on_chunk.is_valid() and out.status < 400:
				on_chunk.call(chunk)
			else:
				buf.append_array(chunk)
			if on_line.is_valid() and out.status < 400:
				linebuf.append_array(chunk)
				var nl := linebuf.find(10)
				while nl >= 0:
					var line_bytes := linebuf.slice(0, nl)
					linebuf = linebuf.slice(nl + 1)
					on_line.call(line_bytes.get_string_from_utf8())
					nl = linebuf.find(10)
			if c.get_status() != HTTPClient.STATUS_BODY:
				break
		var why3: String = check.call()
		if why3 != "":
			out.body = buf.get_string_from_utf8()
			c.close()
			return _fail(out, why3)
		if not got_any:
			await _wait_frame()
	if on_line.is_valid() and not linebuf.is_empty() and out.status < 400:
		on_line.call(linebuf.get_string_from_utf8())
	out.body = buf.get_string_from_utf8()
	out.ok = out.status >= 200 and out.status < 300
	if not out.ok and out.error == "":
		out.error = "http_%d" % out.status
	c.close()
	return out


static func _fail(out: Dictionary, why: String) -> Dictionary:
	out.ok = false
	out.error = why
	out.aborted = why == "aborted"
	out.timed_out = why == "timeout"
	return out


## Convenience: GET returning parsed JSON (or null) in "json".
static func get_json(url: String, timeout_ms: int = 5000, headers: PackedStringArray = PackedStringArray()) -> Dictionary:
	var r := await request(HTTPClient.METHOD_GET, url, headers, "", {"timeout_ms": timeout_ms})
	r["json"] = parse_json(r.body) if r.ok and r.body != "" else null
	return r


static func post_json(url: String, payload: Variant, timeout_ms: int = 30000,
		headers: PackedStringArray = PackedStringArray(), opts: Dictionary = {}) -> Dictionary:
	var h := PackedStringArray(["Content-Type: application/json"])
	h.append_array(headers)
	var o := opts.duplicate()
	o["timeout_ms"] = timeout_ms
	var r := await request(HTTPClient.METHOD_POST, url, h, JSON.stringify(payload), o)
	r["json"] = parse_json(r.body) if r.body != "" and not o.has("on_line") else null
	return r
