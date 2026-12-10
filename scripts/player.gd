extends CharacterBody3D
class_name Rumbler

@export var body_color: Color = Color(1.0, 0.36, 0.45)
@export var speed := 8.5
@export var acceleration := 32.0
@export var jump_velocity := 10.5
@export var dive_velocity := -12.0
@export var is_bot := false
@export var bot_lane := 0.0
@export var is_remote := false

var external_vector := Vector2.ZERO
var respawn_point := Vector3(0, 1, 8)
var control_enabled := true
var finished := false
var jump_buffer := 0.0
var dive_buffer := 0.0
var bot_clock := 0.0
var network_target_position := Vector3.ZERO
var network_target_rotation := 0.0
var network_target_velocity := Vector3.ZERO
var network_anim := "run"
var display_name := ""
var body_material: StandardMaterial3D
var name_label: Label3D

func _ready() -> void:
	floor_snap_length = 0.35
	build_collision()
	build_body()

func build_collision() -> void:
	var collision := CollisionShape3D.new()
	var shape := CapsuleShape3D.new()
	shape.radius = 0.42
	shape.height = 1.55
	collision.shape = shape
	collision.position.y = 0.78
	add_child(collision)

func material_for(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.roughness = 0.72
	return material

func set_body_color(color: Color) -> void:
	body_color = color
	if body_material:
		body_material.albedo_color = color

func set_display_name(next_name: String) -> void:
	display_name = next_name
	if display_name.is_empty():
		return
	if name_label and is_instance_valid(name_label):
		name_label.text = display_name
		return
	name_label = Label3D.new()
	name_label.text = display_name
	name_label.position = Vector3(0, 1.85, 0)
	name_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	name_label.font_size = 42
	name_label.modulate = Color.WHITE
	name_label.outline_modulate = Color(0.06, 0.08, 0.12)
	name_label.outline_size = 8
	add_child(name_label)

func add_mesh(mesh: Mesh, position: Vector3, color: Color, scale := Vector3.ONE) -> MeshInstance3D:
	var instance := MeshInstance3D.new()
	instance.mesh = mesh
	instance.position = position
	instance.scale = scale
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	var material := material_for(color)
	if color == body_color:
		if body_material == null:
			body_material = material
		material = body_material
	instance.material_override = material
	add_child(instance)
	return instance

func build_body() -> void:
	var capsule := CapsuleMesh.new()
	capsule.radius = 0.43
	capsule.height = 1.5
	capsule.radial_segments = 16
	add_mesh(capsule, Vector3(0, 0.78, 0), body_color)

	var eye_mesh := SphereMesh.new()
	eye_mesh.radius = 0.055
	eye_mesh.height = 0.11
	var ink := Color(0.06, 0.08, 0.12)
	add_mesh(eye_mesh, Vector3(-0.14, 1.12, -0.38), ink)
	add_mesh(eye_mesh, Vector3(0.14, 1.12, -0.38), ink)

	var mouth_mesh := BoxMesh.new()
	mouth_mesh.size = Vector3(0.18, 0.035, 0.025)
	add_mesh(mouth_mesh, Vector3(0, 0.91, -0.405), ink)

	var limb_mesh := CapsuleMesh.new()
	limb_mesh.radius = 0.10
	limb_mesh.height = 0.48
	limb_mesh.radial_segments = 10
	add_mesh(limb_mesh, Vector3(-0.48, 0.62, -0.02), body_color, Vector3.ONE).rotation.z = -0.35
	add_mesh(limb_mesh, Vector3(0.48, 0.62, -0.02), body_color, Vector3.ONE).rotation.z = 0.35
	add_mesh(limb_mesh, Vector3(-0.19, 0.08, 0), body_color, Vector3(0.8, 0.65, 0.8))
	add_mesh(limb_mesh, Vector3(0.19, 0.08, 0), body_color, Vector3(0.8, 0.65, 0.8))

func _unhandled_input(event: InputEvent) -> void:
	if is_bot or not control_enabled:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_SPACE or event.keycode == KEY_W and event.shift_pressed:
			queue_jump()
		if event.keycode == KEY_SHIFT or event.keycode == KEY_CTRL:
			queue_dive()

func queue_jump() -> void:
	jump_buffer = 0.16

func queue_dive() -> void:
	dive_buffer = 0.16

func keyboard_vector() -> Vector2:
	var x := 0.0
	var y := 0.0
	if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
		x -= 1.0
	if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
		x += 1.0
	if Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP):
		y -= 1.0
	if Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN):
		y += 1.0
	return Vector2(x, y)

func current_anim() -> String:
	if finished:
		return "finish"
	if not is_on_floor():
		if velocity.y < -8.0:
			return "dive"
		return "jump" if velocity.y > 0.5 else "fall"
	if abs(velocity.x) + abs(velocity.z) > 0.4:
		return "run"
	return "idle"

func _physics_process(delta: float) -> void:
	if is_remote:
		var target := network_target_position + network_target_velocity * 0.08
		if global_position.distance_to(target) > 6.0:
			global_position = target
		else:
			global_position = global_position.lerp(target, minf(1.0, delta * 15.0))
		rotation.y = lerp_angle(rotation.y, network_target_rotation, minf(1.0, delta * 10.0))
		var target_pitch := -0.35 if network_anim == "dive" else 0.12 if network_anim == "jump" else 0.0
		rotation.x = lerpf(rotation.x, target_pitch, minf(1.0, delta * 8.0))
		return
	jump_buffer = maxf(0.0, jump_buffer - delta)
	dive_buffer = maxf(0.0, dive_buffer - delta)
	bot_clock += delta

	var wish := Vector2.ZERO
	if control_enabled and not finished:
		if is_bot:
			wish = Vector2(bot_lane + sin(bot_clock * 1.2) * 0.2, -1.0)
		else:
			wish = keyboard_vector()
			if external_vector.length() > 0.08:
				wish = external_vector
		if wish.length() > 1.0:
			wish = wish.normalized()

	var target_x := wish.x * speed
	var target_z := wish.y * speed
	velocity.x = move_toward(velocity.x, target_x, acceleration * delta)
	velocity.z = move_toward(velocity.z, target_z, acceleration * delta)

	if is_on_floor():
		if jump_buffer > 0.0:
			velocity.y = jump_velocity
			jump_buffer = 0.0
	else:
		velocity.y -= 22.0 * delta
		if dive_buffer > 0.0:
			velocity.y = dive_velocity
			velocity.z -= 4.0
			dive_buffer = 0.0

	move_and_slide()

	if global_position.y < -8.0:
		respawn()

	if abs(velocity.x) + abs(velocity.z) > 0.4:
		rotation.y = lerp_angle(rotation.y, atan2(velocity.x, velocity.z), 10.0 * delta)

func bounce(strength := 13.0) -> void:
	velocity.y = strength

func hit_by_hazard(direction: Vector3, force := 9.0) -> void:
	var flat := direction
	flat.y = 0.0
	if flat.length() < 0.1:
		flat = Vector3(0, 0, 1)
	velocity += flat.normalized() * force + Vector3.UP * force * 0.45

func set_respawn(point: Vector3) -> void:
	respawn_point = point

func respawn() -> void:
	global_position = respawn_point + Vector3(0, 0.6, 0)
	velocity = Vector3.ZERO

func finish() -> void:
	finished = true
	velocity.x = 0.0
	velocity.z = 0.0
