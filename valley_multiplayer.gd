class_name ValleyMultiplayer
extends Node
## HTTPS client for the Valley of Terror room API. Add this node to a scene.
## Override server_url in the Inspector to use a different deployment.

@export var server_url: String = "https://valley-of-terror.onrender.com"

var room: Dictionary = {}
var _token := ""
var _request_in_progress := false


func health() -> Dictionary:
	return await _request("/api/health", HTTPClient.METHOD_GET, {}, 90.0)


func create_room(player_name: String, capacity: int = 2) -> Dictionary:
	if not _token.is_empty():
		return {"ok": false, "error": "Leave the current room first."}
	return await _open_room("/api/create", {"name": player_name, "capacity": capacity})


func join_room(player_name: String, code: String) -> Dictionary:
	if not _token.is_empty():
		return {"ok": false, "error": "Leave the current room first."}
	return await _open_room("/api/join", {"name": player_name, "code": code})


## Call serially for poll, configure, start, enter, lobby, or leave.
## Gameplay fields (position, sequence, voice, door, interact) are optional.
func sync_room(action: String = "poll", fields: Dictionary = {}) -> Dictionary:
	if _token.is_empty():
		return {"ok": false, "error": "Join or create a room first."}
	var payload := fields.duplicate()
	payload["action"] = action
	payload["code"] = room.get("code", "")
	payload["token"] = _token
	payload["round"] = room.get("round", 0)
	var result := await _request("/api/sync", HTTPClient.METHOD_POST, payload)
	if result.ok and action == "leave":
		_clear_room()
	elif result.ok:
		room = result.data.room
	elif result.get("status") in [403, 404] and action in ["poll", "leave"]:
		_clear_room()
	return result


func _clear_room() -> void:
	room = {}
	_token = ""


func _open_room(path: String, payload: Dictionary) -> Dictionary:
	# A GET can wake the free service without retrying a room-creation POST.
	var ready := await health()
	if not ready.ok:
		return ready
	if not _token.is_empty():
		return {"ok": false, "error": "Leave the current room first."}
	var result := await _request(path, HTTPClient.METHOD_POST, payload)
	if not result.ok:
		return result
	room = result.data.room
	_token = result.data.token
	return {"ok": true, "status": result.status, "data": {"room": room}}


func _request(path: String, method: int, payload: Dictionary, timeout: float = 12.0) -> Dictionary:
	var origin := server_url.strip_edges().trim_suffix("/")
	if not origin.begins_with("https://") or origin.length() <= 8:
		return {"ok": false, "error": "Set server_url to the Render HTTPS origin."}
	if _request_in_progress:
		return {"ok": false, "error": "Wait for the previous room request."}
	_request_in_progress = true
	var http := HTTPRequest.new()
	http.timeout = timeout
	http.max_redirects = 0
	add_child(http)
	var headers := PackedStringArray(["Accept: application/json"])
	var body := ""
	if method == HTTPClient.METHOD_POST:
		headers.append("Content-Type: application/json")
		body = JSON.stringify(payload)
	var started := http.request(origin + path, headers, method, body)
	if started != OK:
		http.queue_free()
		_request_in_progress = false
		return {"ok": false, "error": "Could not start the HTTPS request."}
	var response: Array = await http.request_completed
	http.queue_free()
	_request_in_progress = false
	var status: int = response[1]
	if response[0] != HTTPRequest.RESULT_SUCCESS:
		return {"ok": false, "status": status, "error": "Could not reach the multiplayer server."}
	var bytes: PackedByteArray = response[3]
	var data: Variant = JSON.parse_string(bytes.get_string_from_utf8())
	if status < 200 or status >= 300 or not data is Dictionary:
		var message: String = data.get("error", "Multiplayer server returned an error.") if data is Dictionary else "Unexpected multiplayer server response."
		return {"ok": false, "status": status, "error": message}
	if path == "/api/health" and (data.get("game") != "valley-of-terror" or data.get("online") != true):
		return {"ok": false, "status": status, "error": "This address is not an online Valley of Terror server."}
	if path in ["/api/create", "/api/join"] and not data.get("token") is String:
		return {"ok": false, "status": status, "error": "Server did not return a room token."}
	if path != "/api/health" and payload.get("action") != "leave" and not data.get("room") is Dictionary:
		return {"ok": false, "status": status, "error": "Server did not return room data."}
	return {"ok": true, "status": status, "data": data}
