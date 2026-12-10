extends Node3D

const RumblerScript := preload("res://scripts/player.gd")
const RotatorScript := preload("res://scripts/hazard_rotator.gd")
const MovingPlatformScript := preload("res://scripts/moving_platform.gd")
const CollapsingTileScript := preload("res://scripts/collapsing_tile.gd")
const BouncePadScript := preload("res://scripts/bounce_pad.gd")
const CheckpointScript := preload("res://scripts/checkpoint.gd")
const JoystickScript := preload("res://scripts/virtual_joystick.gd")
const NetworkScript := preload("res://scripts/network_client.gd")

var player
var camera: Camera3D
var joystick
var hud_label: Label
var result_panel: PanelContainer
var result_label: Label
var start_msec := 0
var finished := false
var best_checkpoint := 0
var network
var network_overlay: ColorRect
var network_status: Label
var name_input: LineEdit
var room_input: LineEdit
var play_button: Button
var race_button: Button
var copy_invite_button: Button
var dive_touch: TouchScreenButton
var jump_touch: TouchScreenButton
var events_label: Label
var remote_players := {}
var bots: Array = []
var network_send_clock := 0.0
var finish_lines: Array[String] = []
var course_time_nodes: Array = []
var room_phase := "offline"
var countdown_end_at := 0.0
var round_start_at := 0.0
var player_spawn := Vector3(0, 0.8, 8)

func _ready() -> void:
	start_msec = Time.get_ticks_msec()
	create_environment()
	create_course()
	create_racers()
	create_ui()
	create_network_ui()

func material_for(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.64
	return material

func create_environment() -> void:
	var world_environment := WorldEnvironment.new()
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.36, 0.78, 0.96)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.78, 0.9, 1.0)
	environment.ambient_light_energy = 0.75
	world_environment.environment = environment
	add_child(world_environment)

	var sun := DirectionalLight3D.new()
	sun.light_energy = 2.2
	sun.rotation_degrees = Vector3(-48, 28, 0)
	sun.shadow_enabled = true
	add_child(sun)

	create_visual_box("water", Vector3(0, -3.8, -42), Vector3(46, 0.25, 122), Color(0.12, 0.66, 0.9))

func create_visual_box(name: String, center: Vector3, size: Vector3, color: Color) -> MeshInstance3D:
	var instance := MeshInstance3D.new()
	instance.name = name
	var mesh := BoxMesh.new()
	mesh.size = size
	instance.mesh = mesh
	instance.position = center
	instance.material_override = material_for(color)
	add_child(instance)
	return instance

func create_box(name: String, center: Vector3, size: Vector3, color: Color) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = name
	body.position = center
	var collision := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	collision.shape = shape
	body.add_child(collision)
	var instance := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	instance.mesh = mesh
	instance.material_override = material_for(color)
	body.add_child(instance)
	add_child(body)
	return body

func create_course() -> void:
	var paper := Color(1.0, 0.9, 0.62)
	var coral := Color(1.0, 0.36, 0.45)
	var leaf := Color(0.36, 0.85, 0.54)
	var violet := Color(0.55, 0.42, 1.0)
	var foam := Color(0.75, 0.95, 1.0)

	create_box("start-platform", Vector3(0, 0, 5), Vector3(8, 0.5, 12), paper)
	create_box("runway-one", Vector3(0, 0, -7), Vector3(5.4, 0.5, 12), paper)
	create_box("sweeper-platform", Vector3(0, 0, -21), Vector3(7, 0.5, 14), foam)
	create_box("bounce-runway", Vector3(0, 0, -35), Vector3(5.2, 0.5, 12), paper)
	create_box("tile-approach", Vector3(0, 0, -61), Vector3(4.6, 0.5, 7), foam)
	create_box("moving-exit", Vector3(0, 0, -81), Vector3(4.8, 0.5, 7), paper)
	create_box("finish-platform", Vector3(0, 0, -94), Vector3(10, 0.5, 15), leaf)

	var sweeper := RotatorScript.new()
	sweeper.position = Vector3(0, 0.2, -22)
	sweeper.length = 7.4
	sweeper.hazard_color = coral
	add_child(sweeper)
	course_time_nodes.append(sweeper)

	var second_sweeper := RotatorScript.new()
	second_sweeper.position = Vector3(0, 0.2, -34)
	second_sweeper.length = 5.8
	second_sweeper.rotation_speed = -2.15
	second_sweeper.hazard_color = violet
	add_child(second_sweeper)
	course_time_nodes.append(second_sweeper)

	var bounce := BouncePadScript.new()
	bounce.position = Vector3(0, 0.25, -39)
	add_child(bounce)

	for i in range(5):
		var tile := CollapsingTileScript.new()
		tile.position = Vector3((i % 2) * 1.7 - 0.85, 0, -45.0 - i * 3.2)
		if i == 4:
			tile.position.x = 0
		tile.tile_color = Color(1.0, 0.84, 0.18) if i % 2 == 0 else coral
		add_child(tile)

	var moving_one := MovingPlatformScript.new()
	moving_one.position = Vector3(-1.2, 0, -68)
	moving_one.axis = Vector3(1, 0, 0)
	moving_one.amplitude = 1.25
	moving_one.speed = 1.35
	moving_one.platform_color = leaf
	add_child(moving_one)
	moving_one.origin = moving_one.position
	course_time_nodes.append(moving_one)

	var moving_two := MovingPlatformScript.new()
	moving_two.position = Vector3(1.2, 0, -75)
	moving_two.axis = Vector3(1, 0, 0)
	moving_two.amplitude = 1.45
	moving_two.speed = 1.1
	moving_two.platform_color = foam
	add_child(moving_two)
	moving_two.origin = moving_two.position
	course_time_nodes.append(moving_two)

	add_checkpoint(Vector3(0, 0.3, -12), 1)
	add_checkpoint(Vector3(0, 0.3, -60), 2)
	add_checkpoint(Vector3(0, 0.3, -82), 3)
	create_finish_gate(Vector3(0, 0.3, -96))
	create_castle_backdrop()
	create_finish_trigger()

func add_checkpoint(position: Vector3, index: int) -> void:
	var checkpoint := CheckpointScript.new()
	checkpoint.position = position
	checkpoint.checkpoint_index = index
	checkpoint.checkpoint_reached.connect(_on_checkpoint_reached)
	add_child(checkpoint)

func create_finish_gate(position: Vector3) -> void:
	var ink := Color(0.06, 0.08, 0.12)
	for x in [-2.8, 2.8]:
		create_visual_box("finish-post", position + Vector3(x, 1.5, 0), Vector3(0.34, 3.0, 0.34), Color(0.55, 0.42, 1.0))
	for i in range(8):
		var color := ink if i % 2 == 0 else Color.WHITE
		create_visual_box("finish-strip", position + Vector3(-1.75 + i * 0.5, 2.7, 0), Vector3(0.5, 0.5, 0.12), color)

func create_castle_backdrop() -> void:
	var wall := Color(1.0, 0.72, 0.32)
	var roof := Color(1.0, 0.36, 0.45)
	create_visual_box("castle-base", Vector3(0, 2.0, -106), Vector3(9, 4, 2.2), wall)
	for x in [-4.8, 4.8]:
		create_visual_box("castle-tower", Vector3(x, 2.7, -106), Vector3(1.6, 5.4, 1.6), wall)
		var cone_instance := MeshInstance3D.new()
		var cone := CylinderMesh.new()
		cone.top_radius = 0.0
		cone.bottom_radius = 1.15
		cone.height = 1.7
		cone.radial_segments = 12
		cone_instance.mesh = cone
		cone_instance.position = Vector3(x, 6.25, -106)
		cone_instance.material_override = material_for(roof)
		add_child(cone_instance)

func create_finish_trigger() -> void:
	var area := Area3D.new()
	area.position = Vector3(0, 1.2, -96)
	var collision := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(7, 3, 1.2)
	collision.shape = shape
	area.add_child(collision)
	area.body_entered.connect(_on_finish_entered)
	add_child(area)

func create_racers() -> void:
	player = RumblerScript.new()
	player.position = Vector3(0, 0.8, 8)
	player.body_color = Color(1.0, 0.36, 0.45)
	add_child(player)

	var bot_specs := [
		[Color(0.36, 0.85, 0.54), -1.7, -0.08],
		[Color(1.0, 0.84, 0.18), 1.7, 0.08],
		[Color(0.24, 0.72, 0.95), 0.8, 0.0]
	]
	for spec in bot_specs:
		var bot = RumblerScript.new()
		bot.position = Vector3(spec[2] * 8.0, 0.8, 9.2 + abs(spec[2]) * 2.0)
		bot.body_color = spec[0]
		bot.is_bot = true
		bot.bot_lane = spec[2]
		bot.speed = 7.2 + abs(spec[2]) * 3.0
		add_child(bot)
		bots.append(bot)

	camera = Camera3D.new()
	camera.fov = 58
	add_child(camera)
	camera.global_position = player.global_position + Vector3(0, 6.8, 10.5)
	camera.make_current()

func create_ui() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)

	hud_label = Label.new()
	hud_label.position = Vector2(14, 14)
	hud_label.size = Vector2(360, 44)
	hud_label.add_theme_font_size_override("font_size", 18)
	hud_label.add_theme_color_override("font_color", Color(0.06, 0.08, 0.12))
	layer.add_child(hud_label)

	events_label = Label.new()
	events_label.position = Vector2(14, 38)
	events_label.size = Vector2(360, 70)
	events_label.add_theme_font_size_override("font_size", 13)
	events_label.add_theme_color_override("font_color", Color(0.06, 0.08, 0.12))
	layer.add_child(events_label)

	joystick = JoystickScript.new()
	joystick.anchor_top = 1.0
	joystick.anchor_bottom = 1.0
	joystick.offset_left = 22
	joystick.offset_top = -154
	joystick.offset_right = 134
	joystick.offset_bottom = -42
	layer.add_child(joystick)

	var dive_button := Button.new()
	dive_button.text = "DIVE"
	dive_button.anchor_left = 1.0
	dive_button.anchor_right = 1.0
	dive_button.anchor_top = 1.0
	dive_button.anchor_bottom = 1.0
	dive_button.offset_left = -170
	dive_button.offset_right = -102
	dive_button.offset_top = -109
	dive_button.offset_bottom = -41
	dive_button.add_theme_font_size_override("font_size", 14)
	dive_button.button_down.connect(func() -> void: player.queue_dive())
	layer.add_child(dive_button)

	var jump_button := Button.new()
	jump_button.text = "JUMP"
	jump_button.anchor_left = 1.0
	jump_button.anchor_right = 1.0
	jump_button.anchor_top = 1.0
	jump_button.anchor_bottom = 1.0
	jump_button.offset_left = -92
	jump_button.offset_right = -14
	jump_button.offset_top = -138
	jump_button.offset_bottom = -60
	jump_button.add_theme_font_size_override("font_size", 15)
	jump_button.button_down.connect(func() -> void: player.queue_jump())
	layer.add_child(jump_button)

	dive_touch = TouchScreenButton.new()
	var dive_shape := RectangleShape2D.new()
	dive_shape.size = Vector2(68, 68)
	dive_touch.shape = dive_shape
	dive_touch.pressed.connect(func() -> void: player.queue_dive())
	layer.add_child(dive_touch)

	jump_touch = TouchScreenButton.new()
	var jump_shape := RectangleShape2D.new()
	jump_shape.size = Vector2(78, 78)
	jump_touch.shape = jump_shape
	jump_touch.pressed.connect(func() -> void: player.queue_jump())
	layer.add_child(jump_touch)

	race_button = Button.new()
	race_button.text = "START RACE"
	race_button.visible = false
	race_button.anchor_left = 0.5
	race_button.anchor_right = 0.5
	race_button.anchor_top = 1.0
	race_button.anchor_bottom = 1.0
	race_button.offset_left = -95
	race_button.offset_right = 95
	race_button.offset_top = -218
	race_button.offset_bottom = -170
	race_button.button_down.connect(_on_race_button_pressed)
	layer.add_child(race_button)

	result_panel = PanelContainer.new()
	result_panel.visible = false
	result_panel.anchor_left = 0.5
	result_panel.anchor_right = 0.5
	result_panel.anchor_top = 0.5
	result_panel.anchor_bottom = 0.5
	result_panel.offset_left = -159
	result_panel.offset_right = 159
	result_panel.offset_top = -95
	result_panel.offset_bottom = 95
	layer.add_child(result_panel)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 22)
	margin.add_theme_constant_override("margin_right", 22)
	margin.add_theme_constant_override("margin_top", 20)
	margin.add_theme_constant_override("margin_bottom", 20)
	result_panel.add_child(margin)
	var box := VBoxContainer.new()
	margin.add_child(box)
	var title := Label.new()
	title.text = "WOBBLE RUN COMPLETE"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 20)
	box.add_child(title)
	result_label = Label.new()
	result_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	result_label.add_theme_font_size_override("font_size", 16)
	box.add_child(result_label)
	var restart := Button.new()
	restart.text = "REMATCH"
	restart.button_down.connect(_on_rematch_pressed)
	box.add_child(restart)


func create_network_ui() -> void:
	network = NetworkScript.new()
	network.welcome_received.connect(_on_network_welcome)
	network.player_joined.connect(_on_network_player_joined)
	network.player_state_received.connect(_on_network_player_state)
	network.player_left.connect(_on_network_player_left)
	network.finish_received.connect(_on_network_player_finished)
	network.race_countdown_received.connect(_on_network_race_countdown)
	network.race_started_received.connect(_on_network_race_started)
	network.race_results_received.connect(_on_network_race_results)
	network.race_reset_received.connect(_on_network_race_reset)
	network.connection_changed.connect(_on_network_connection_changed)
	add_child(network)

	var layer := CanvasLayer.new()
	layer.layer = 4
	add_child(layer)
	network_overlay = ColorRect.new()
	network_overlay.color = Color(0.04, 0.07, 0.12, 0.72)
	network_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(network_overlay)

	var panel := PanelContainer.new()
	panel.anchor_left = 0.5
	panel.anchor_right = 0.5
	panel.anchor_top = 0.5
	panel.anchor_bottom = 0.5
	panel.offset_left = -167
	panel.offset_right = 167
	panel.offset_top = -190
	panel.offset_bottom = 190
	network_overlay.add_child(panel)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 22)
	margin.add_theme_constant_override("margin_right", 22)
	margin.add_theme_constant_override("margin_top", 20)
	margin.add_theme_constant_override("margin_bottom", 20)
	panel.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	margin.add_child(box)

	var title := Label.new()
	title.text = "CASTLE RUMBLE ALPHA"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 22)
	box.add_child(title)
	var help := Label.new()
	help.text = "Same room code = same race.\nDefault room is fine for friends."
	help.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(help)
	name_input = LineEdit.new()
	name_input.placeholder_text = "Your name"
	name_input.text = "Rumbler"
	box.add_child(name_input)
	room_input = LineEdit.new()
	room_input.placeholder_text = "Room code"
	room_input.text = "castle"
	if OS.has_feature("web"):
		var room_from_url = JavaScriptBridge.eval("(new URLSearchParams(location.search)).get('room') || ''", true)
		if typeof(room_from_url) == TYPE_STRING and not str(room_from_url).is_empty():
			room_input.text = str(room_from_url)
	box.add_child(room_input)
	copy_invite_button = Button.new()
	copy_invite_button.text = "COPY INVITE LINK"
	copy_invite_button.custom_minimum_size = Vector2(0, 36)
	copy_invite_button.button_down.connect(_on_copy_invite_pressed)
	box.add_child(copy_invite_button)
	play_button = Button.new()
	play_button.text = "PLAY WITH FRIENDS"
	play_button.custom_minimum_size = Vector2(0, 48)
	play_button.button_down.connect(_on_play_pressed)
	box.add_child(play_button)
	var practice_button := Button.new()
	practice_button.text = "PRACTICE OFFLINE"
	practice_button.custom_minimum_size = Vector2(0, 42)
	practice_button.button_down.connect(_on_practice_pressed)
	box.add_child(practice_button)
	network_status = Label.new()
	network_status.text = "Web alpha: player collision and moderation are not in yet."
	network_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	network_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	network_status.add_theme_font_size_override("font_size", 12)
	box.add_child(network_status)

func default_server_url() -> String:
	if OS.has_feature("web"):
		var result = JavaScriptBridge.eval("(function(){if(location.host.indexOf('github.io')!==-1)return 'wss://castle-rumble.dailystarapp.workers.dev/ws';return (location.protocol==='https:'?'wss://':'ws://')+location.host+'/ws'})()", true)
		if typeof(result) == TYPE_STRING and not str(result).is_empty():
			return str(result)
	return "ws://127.0.0.1:8080/ws"

func _on_copy_invite_pressed() -> void:
	var room := room_input.text.strip_edges()
	if room.is_empty():
		room = "castle"
	var invite_url := "https://castle-rumble.dailystarapp.workers.dev/?room=" + room.uri_encode()
	if OS.has_feature("web"):
		var result = JavaScriptBridge.eval("location.origin+location.pathname+'?room=" + room.uri_encode() + "'", true)
		if typeof(result) == TYPE_STRING and not str(result).is_empty():
			invite_url = str(result)
	DisplayServer.clipboard_set(invite_url)
	network_status.text = "Invite link copied. Send it to your friends."

func _on_race_button_pressed() -> void:
	if network != null:
		network.send_start_race()

func _on_rematch_pressed() -> void:
	if network != null and network.player_id != "":
		network.send_start_race()
	else:
		get_tree().reload_current_scene()

func clear_remote_players() -> void:
	for remote_id in remote_players.keys():
		var remote = remote_players[remote_id]
		if is_instance_valid(remote):
			remote.queue_free()
	remote_players.clear()

func reset_local_race(enable_control: bool) -> void:
	finished = false
	best_checkpoint = 0
	finish_lines.clear()
	result_panel.visible = false
	if player:
		player.finished = false
		player.velocity = Vector3.ZERO
		player.global_position = player_spawn
		player.set_respawn(player_spawn)
		player.control_enabled = enable_control

func placements_text(placements) -> String:
	var lines: Array[String] = []
	if typeof(placements) == TYPE_ARRAY:
		for item in placements:
			if typeof(item) == TYPE_DICTIONARY:
				lines.append("#%s  %s  %s" % [str(item.get("placement", "")), str(item.get("name", "Rumbler")), str(item.get("time", ""))])
	return "\n".join(lines) if lines.size() > 0 else "No finishers yet."

func apply_room_state(data: Dictionary) -> void:
	room_phase = str(data.get("phase", room_phase))
	countdown_end_at = float(data.get("countdownEndAt", countdown_end_at))
	round_start_at = float(data.get("roundStartAt", round_start_at))
	match room_phase:
		"lobby":
			reset_local_race(false)
			race_button.text = "START RACE"
			race_button.visible = true
		"countdown":
			race_button.visible = false
			player.control_enabled = false
		"racing":
			race_button.visible = false
			var elapsed_ms := maxf(0.0, network.server_now() - round_start_at)
			start_msec = Time.get_ticks_msec() - int(elapsed_ms)
			player.control_enabled = not finished
		"results":
			player.control_enabled = false
			race_button.text = "START REMATCH"
			race_button.visible = true
			result_label.text = placements_text(data.get("placements", []))
			result_panel.visible = true
	events_label.text = "Players %d" % (remote_players.size() + 1)

func current_course_time() -> float:
	if network != null and network.player_id != "":
		if round_start_at <= 0.0:
			return 0.0
		return maxf(0.0, (network.server_now() - round_start_at) / 1000.0)
	return maxf(0.0, float(Time.get_ticks_msec() - start_msec) / 1000.0)

func _on_play_pressed() -> void:
	play_button.disabled = true
	network_status.text = "Connecting…"
	network.open(default_server_url(), name_input.text, room_input.text)

func _on_practice_pressed() -> void:
	network.close()
	clear_remote_players()
	room_phase = "offline"
	round_start_at = 0.0
	start_msec = Time.get_ticks_msec()
	player.control_enabled = true
	race_button.visible = false
	network_overlay.visible = false

func _on_network_connection_changed(connected: bool, message: String) -> void:
	if network_overlay == null:
		return
	if connected:
		network_status.text = "Joining room…"
	else:
		clear_remote_players()
		room_phase = "offline"
		round_start_at = 0.0
		player.control_enabled = true
		race_button.visible = false
		network_overlay.visible = true
		network_status.text = message + " Tap Play with Friends to retry."
		play_button.disabled = false

func color_from_array(value, fallback: Color) -> Color:
	if typeof(value) == TYPE_ARRAY and value.size() >= 3:
		return Color(float(value[0]), float(value[1]), float(value[2]))
	return fallback

func vector_from_array(value, fallback: Vector3) -> Vector3:
	if typeof(value) == TYPE_ARRAY and value.size() >= 3:
		return Vector3(float(value[0]), float(value[1]), float(value[2]))
	return fallback

func spawn_remote_player(player_data: Dictionary) -> void:
	var remote_id := str(player_data.get("id", ""))
	if remote_id.is_empty() or remote_id == network.player_id or remote_players.has(remote_id):
		return
	var remote = RumblerScript.new()
	remote.is_remote = true
	var spawn_position := vector_from_array(player_data.get("spawn", []), Vector3(0, 0.8, 9))
	remote.position = vector_from_array(player_data.get("pos", []), spawn_position)
	remote.body_color = color_from_array(player_data.get("color", []), Color(0.36, 0.85, 0.54))
	remote.set_display_name(str(player_data.get("name", "Rumbler")))
	remote.network_target_position = remote.position
	remote.collision_layer = 0
	remote.collision_mask = 0
	add_child(remote)
	remote_players[remote_id] = remote

func _on_network_welcome(data: Dictionary) -> void:
	network_overlay.visible = false
	clear_remote_players()
	player_spawn = vector_from_array(data.get("spawn", []), player_spawn)
	player.set_respawn(player_spawn)
	player.set_body_color(color_from_array(data.get("color", []), player.body_color))
	player.global_position = player_spawn
	player.set_display_name(name_input.text)
	for bot in bots:
		bot.queue_free()
	bots.clear()
	var others = data.get("players", [])
	if typeof(others) == TYPE_ARRAY:
		for other in others:
			if typeof(other) == TYPE_DICTIONARY:
				spawn_remote_player(other)
	apply_room_state(data)

func _on_network_player_joined(player_data: Dictionary) -> void:
	spawn_remote_player(player_data)
	events_label.text = "Players %d" % (remote_players.size() + 1)

func _on_network_player_state(player_data: Dictionary) -> void:
	var remote_id := str(player_data.get("id", ""))
	if not remote_players.has(remote_id):
		return
	var remote = remote_players[remote_id]
	remote.network_target_position = vector_from_array(player_data.get("pos", []), remote.network_target_position)
	remote.network_target_velocity = vector_from_array(player_data.get("vel", []), Vector3.ZERO)
	remote.network_target_rotation = float(player_data.get("rot", 0.0))
	remote.network_anim = str(player_data.get("anim", "run"))

func _on_network_player_left(player_id: String) -> void:
	if remote_players.has(player_id):
		remote_players[player_id].queue_free()
		remote_players.erase(player_id)
	events_label.text = "Players %d" % (remote_players.size() + 1)

func add_finish_line(line: String) -> void:
	finish_lines.push_front(line)
	while finish_lines.size() > 3:
		finish_lines.pop_back()
	var player_line := "Players %d" % (remote_players.size() + 1)
	events_label.text = player_line + "\n" + "\n".join(finish_lines)

func _on_network_player_finished(data: Dictionary) -> void:
	if str(data.get("id", "")) == network.player_id:
		result_label.text = "Time %s\nPlacement #%s" % [str(data.get("time", format_elapsed())), str(data.get("placement", ""))]
		result_panel.visible = true
		return
	add_finish_line("#%s %s finished %s" % [str(data.get("placement", "")), str(data.get("name", "A rumbler")), str(data.get("time", ""))])

func _on_network_race_countdown(data: Dictionary) -> void:
	apply_room_state(data)
	reset_local_race(false)

func _on_network_race_started(data: Dictionary) -> void:
	apply_room_state(data)
	reset_local_race(true)
	var elapsed_ms := maxf(0.0, network.server_now() - round_start_at)
	start_msec = Time.get_ticks_msec() - int(elapsed_ms)

func _on_network_race_results(data: Dictionary) -> void:
	apply_room_state(data)

func _on_network_race_reset(data: Dictionary) -> void:
	apply_room_state(data)

func _physics_process(_delta: float) -> void:
	var course_time := current_course_time()
	for node in course_time_nodes:
		if is_instance_valid(node) and node.has_method("set_course_time"):
			node.set_course_time(course_time)

func _process(_delta: float) -> void:
	var viewport_size := get_viewport().get_visible_rect().size
	if dive_touch:
		dive_touch.position = Vector2(viewport_size.x - 136, viewport_size.y - 75)
	if jump_touch:
		jump_touch.position = Vector2(viewport_size.x - 53, viewport_size.y - 99)
	if player and joystick:
		player.external_vector = joystick.output
	if player and camera:
		var target: Vector3 = player.global_position
		camera.global_position = camera.global_position.lerp(target + Vector3(0, 6.8, 10.5), 0.12)
		camera.look_at(target + Vector3(0, 1.0, -4.2), Vector3.UP)
	if network and network.player_id != "" and player:
		network_send_clock -= _delta
		if network_send_clock <= 0.0:
			network_send_clock = 0.07
			network.send_state(player.global_position, player.rotation.y, player.velocity, player.current_anim(), best_checkpoint, finished)
	if room_phase == "countdown" and network != null:
		var remaining := maxi(1, int(ceil((countdown_end_at - network.server_now()) / 1000.0)))
		hud_label.text = "Race starts in %d" % remaining
	elif room_phase == "lobby" and network and network.player_id != "":
		hud_label.text = "Lobby — anyone can start the race"
	elif not finished:
		hud_label.text = "%s   Checkpoint %d/3   WASD/arrows + Space" % [format_elapsed(), best_checkpoint]

func format_elapsed() -> String:
	var elapsed := maxf(0.0, float(Time.get_ticks_msec() - start_msec) / 1000.0)
	var minutes := int(elapsed) / 60
	var seconds := int(elapsed) % 60
	return "%02d:%02d" % [minutes, seconds]

func _on_checkpoint_reached(index: int) -> void:
	best_checkpoint = max(best_checkpoint, index)
	if network != null:
		network.send_checkpoint(best_checkpoint)

func _on_finish_entered(body: Node3D) -> void:
	if body == player and not finished:
		if network != null and network.player_id != "" and best_checkpoint < 3:
			hud_label.text = "Checkpoint %d/3 — go back for the missing gate" % best_checkpoint
			return
		finished = true
		player.finish()
		result_label.text = "Time %s\nFalls are part of the show." % format_elapsed()
		result_panel.visible = true
		if network != null:
			network.send_finish(format_elapsed())
