class_name SidecarClient extends RefCounted

## Server-side HTTP client for the cops-sidecar process running on localhost.
## Each call spawns its own HTTPRequest child so concurrent calls can't collide
## (Godot's HTTPRequest holds a single in-flight request at a time).
##
## Returns a Dictionary:
##   { ok: bool, status: int, body: Variant, error: String }
## body is the decoded JSON value when the response carries JSON, otherwise
## the raw text. The lobby uses /provision-game and /fetch-replay; the game
## task uses /teardown and /upload-replay.

const DEFAULT_TIMEOUT_SECONDS := 120.0


static func base_url() -> String:
	return Const.sidecar_url()


static func post_json(host: Node, path: String, payload: Dictionary, timeout_s: float = DEFAULT_TIMEOUT_SECONDS) -> Dictionary:
	# `host` is the node the HTTPRequest will be parented to; usually the
	# caller (lobby or game-main) so the request is freed when the scene tears
	# down. Static so callers don't need an autoload entry just for this.
	var req := HTTPRequest.new()
	req.timeout = timeout_s
	host.add_child(req)
	var url := base_url() + path
	var headers := PackedStringArray(["Content-Type: application/json", "Accept: application/json"])
	var body := JSON.stringify(payload)
	var err := req.request(url, headers, HTTPClient.METHOD_POST, body)
	if err != OK:
		req.queue_free()
		return {"ok": false, "status": 0, "body": null, "error": "request_init_error=%d" % err}

	var result: Array = await req.request_completed
	req.queue_free()
	return _decode_result(result)


static func get_json(host: Node, path: String, timeout_s: float = DEFAULT_TIMEOUT_SECONDS) -> Dictionary:
	# Mirror of post_json for GET. Used by the game task's assignment poll.
	var req := HTTPRequest.new()
	req.timeout = timeout_s
	host.add_child(req)
	var url := base_url() + path
	var headers := PackedStringArray(["Accept: application/json"])
	var err := req.request(url, headers, HTTPClient.METHOD_GET)
	if err != OK:
		req.queue_free()
		return {"ok": false, "status": 0, "body": null, "error": "request_init_error=%d" % err}

	var result: Array = await req.request_completed
	req.queue_free()
	return _decode_result(result)


static func _decode_result(result: Array) -> Dictionary:
	var res_code: int = int(result[1])
	var body_bytes: PackedByteArray = result[3]
	var body_text := body_bytes.get_string_from_utf8()
	var decoded: Variant = null
	if body_text != "":
		var parsed: Variant = JSON.parse_string(body_text)
		decoded = parsed if parsed != null else body_text

	var ok := res_code >= 200 and res_code < 300
	return {
		"ok": ok,
		"status": res_code,
		"body": decoded,
		"error": "" if ok else "http_%d" % res_code,
	}
