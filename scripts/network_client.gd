extends Node
class_name RumbleNetwork

signal welcome_received(data: Dictionary)
signal player_joined(player_data: Dictionary)
signal player_state_received(player_data: Dictionary)
signal player_left(player_id: String)
signal finish_received(data: Dictionary)
signal race_countdown_received(data: Dictionary)
signal race_started_received(data: Dictionary)
signal race_results_received(data: Dictionary)
signal race_reset_received(data: Dictionary)
signal connection_changed(connected: bool, message: String)

var peer := WebSocketPeer.new()
var player_id := ""
var room := "castle"
var player_name := "Rumbler"
var connected := false
var last_error := ""
var welcome_data := {}
var connection_attempted := false
var server_time_offset := 0.0
var heartbeat_clock := 0.0

func open(url: String, next_name: String, next_room: String) -> void:
	close()
	player_name = next_name.strip_edges()
	room = next_room.strip_edges().to_lower()
	if player_name.is_empty():
		player_name = "Rumbler"
	if room.is_empty():
		room = "castle"
	var separator := "&" if url.contains("?") else "?"
	var error := peer.connect_to_url(url + separator + "room=" + room.uri_encode())
	if error != OK:
		last_error = "Could not start websocket connection"
		connection_changed.emit(false, last_error)
	else:
		connection_attempted = true

func close() -> void:
	connected = false
	player_id = ""
	heartbeat_clock = 0.0
	if peer.get_ready_state() != WebSocketPeer.STATE_CLOSED:
		peer.close()

func send_json(data: Dictionary) -> void:
	if connected and peer.get_ready_state() == WebSocketPeer.STATE_OPEN:
		peer.send_text(JSON.stringify(data))

func send_state(position: Vector3, rotation_y: float, velocity: Vector3, anim: String, checkpoint: int, finished: bool) -> void:
	send_json({
		"type": "state",
		"pos": [position.x, position.y, position.z],
		"rot": rotation_y,
		"vel": [velocity.x, velocity.y, velocity.z],
		"anim": anim,
		"checkpoint": checkpoint,
		"finished": finished
	})

func send_checkpoint(index: int) -> void:
	send_json({"type": "checkpoint", "checkpoint": index})

func send_finish(time_text: String) -> void:
	send_json({"type": "finish", "time": time_text})

func send_start_race() -> void:
	send_json({"type": "start_race"})

func server_now() -> float:
	return float(Time.get_ticks_msec()) + server_time_offset

func update_server_time(message: Dictionary) -> void:
	if message.has("serverNow"):
		server_time_offset = float(message.get("serverNow", 0.0)) - float(Time.get_ticks_msec())

func _process(delta: float) -> void:
	peer.poll()
	var state := peer.get_ready_state()
	if state == WebSocketPeer.STATE_CONNECTING:
		return
	if state == WebSocketPeer.STATE_CLOSED:
		if connected:
			connected = false
			player_id = ""
			connection_attempted = false
			connection_changed.emit(false, "Disconnected")
		elif connection_attempted:
			connection_attempted = false
			connection_changed.emit(false, "Could not connect")
		return
	if state != WebSocketPeer.STATE_OPEN:
		return

	if not connected:
		connected = true
		connection_changed.emit(true, "Connected")
		send_json({"type": "join", "name": player_name, "room": room})

	heartbeat_clock -= delta
	if heartbeat_clock <= 0.0:
		heartbeat_clock = 5.0
		send_json({"type": "ping"})

	while peer.get_available_packet_count() > 0:
		var packet := peer.get_packet().get_string_from_utf8()
		var parsed = JSON.parse_string(packet)
		if typeof(parsed) != TYPE_DICTIONARY:
			continue
		handle_message(parsed)

func handle_message(message: Dictionary) -> void:
	update_server_time(message)
	match str(message.get("type", "")):
		"welcome":
			player_id = str(message.get("id", ""))
			welcome_data = message
			welcome_received.emit(message)
		"player_joined":
			var joined = message.get("player", {})
			if typeof(joined) == TYPE_DICTIONARY:
				player_joined.emit(joined)
		"player_state":
			player_state_received.emit(message)
		"player_left":
			player_left.emit(str(message.get("id", "")))
		"player_finished":
			finish_received.emit(message)
		"race_countdown":
			race_countdown_received.emit(message)
		"race_started":
			race_started_received.emit(message)
		"race_results":
			race_results_received.emit(message)
		"race_reset":
			race_reset_received.emit(message)
		"error":
			last_error = str(message.get("message", "Server error"))
			connection_changed.emit(false, last_error)
