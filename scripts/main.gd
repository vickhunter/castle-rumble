extends Node3D

const RumblerScript := preload("res://scripts/player.gd")
const RotatorScript := preload("res://scripts/hazard_rotator.gd")
const MovingPlatformScript := preload("res://scripts/moving_platform.gd")
const CollapsingTileScript := preload("res://scripts/collapsing_tile.gd")
const BouncePadScript := preload("res://scripts/bounce_pad.gd")
const CheckpointScript := preload("res://scripts/checkpoint.gd")
const JoystickScript := preload("res://scripts/virtual_joystick.gd")

var player
var camera: Camera3D
var joystick
var hud_label: Label
var result_panel: PanelContainer
var result_label: Label
var start_msec := 0
var finished := false
var best_checkpoint := 0

func _ready() -> void:
	start_msec = Time.get_ticks_msec()
	create_environment()
	create_course()
	create_racers()
	create_ui()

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

	var second_sweeper := RotatorScript.new()
	second_sweeper.position = Vector3(0, 0.2, -34)
	second_sweeper.length = 5.8
	second_sweeper.rotation_speed = -2.15
	second_sweeper.hazard_color = violet
	add_child(second_sweeper)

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

	var moving_two := MovingPlatformScript.new()
	moving_two.position = Vector3(1.2, 0, -75)
	moving_two.axis = Vector3(1, 0, 0)
	moving_two.amplitude = 1.45
	moving_two.speed = 1.1
	moving_two.platform_color = foam
	add_child(moving_two)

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

	camera = Camera3D.new()
	camera.fov = 58
	add_child(camera)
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

	joystick = JoystickScript.new()
	joystick.position = Vector2(22, 690)
	joystick.size = Vector2(112, 112)
	layer.add_child(joystick)

	var dive_button := Button.new()
	dive_button.text = "DIVE"
	dive_button.position = Vector2(220, 735)
	dive_button.size = Vector2(68, 68)
	dive_button.add_theme_font_size_override("font_size", 14)
	dive_button.button_down.connect(func() -> void: player.queue_dive())
	layer.add_child(dive_button)

	var jump_button := Button.new()
	jump_button.text = "JUMP"
	jump_button.position = Vector2(298, 706)
	jump_button.size = Vector2(78, 78)
	jump_button.add_theme_font_size_override("font_size", 15)
	jump_button.button_down.connect(func() -> void: player.queue_jump())
	layer.add_child(jump_button)

	result_panel = PanelContainer.new()
	result_panel.visible = false
	result_panel.position = Vector2(36, 250)
	result_panel.size = Vector2(318, 190)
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
	restart.button_down.connect(func() -> void: get_tree().reload_current_scene())
	box.add_child(restart)

func _process(_delta: float) -> void:
	if player and joystick:
		player.external_vector = joystick.output
	if player and camera:
		var target: Vector3 = player.global_position
		camera.global_position = camera.global_position.lerp(target + Vector3(0, 6.8, 10.5), 0.12)
		camera.look_at(target + Vector3(0, 1.0, -4.2), Vector3.UP)
	if not finished:
		hud_label.text = "%s   Checkpoint %d/3   WASD/arrows + Space" % [format_elapsed(), best_checkpoint]

func format_elapsed() -> String:
	var elapsed := float(Time.get_ticks_msec() - start_msec) / 1000.0
	var minutes := int(elapsed) / 60
	var seconds := int(elapsed) % 60
	return "%02d:%02d" % [minutes, seconds]

func _on_checkpoint_reached(index: int) -> void:
	best_checkpoint = max(best_checkpoint, index)

func _on_finish_entered(body: Node3D) -> void:
	if body == player and not finished:
		finished = true
		player.finish()
		result_label.text = "Time %s\nFalls are part of the show." % format_elapsed()
		result_panel.visible = true
