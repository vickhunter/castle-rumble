extends StaticBody3D

@export var size := Vector3(2.2, 0.38, 2.2)
@export var tile_color: Color = Color(1.0, 0.84, 0.18)
@export var collapse_delay := 0.42
@export var respawn_delay := 2.4

var origin := Vector3.ZERO
var collision: CollisionShape3D
var mesh_instance: MeshInstance3D
var armed := true
var falling := false
var fall_clock := 0.0
var delay_clock := 0.0
var respawn_clock := 0.0

func _ready() -> void:
	origin = position
	var shape := BoxShape3D.new()
	shape.size = size
	collision = CollisionShape3D.new()
	collision.shape = shape
	add_child(collision)

	mesh_instance = MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	mesh_instance.mesh = mesh
	var material := StandardMaterial3D.new()
	material.albedo_color = tile_color
	material.roughness = 0.62
	mesh_instance.material_override = material
	add_child(mesh_instance)

	var area := Area3D.new()
	area.position.y = size.y * 0.5 + 0.18
	var area_collision := CollisionShape3D.new()
	var area_shape := BoxShape3D.new()
	area_shape.size = Vector3(size.x, 0.35, size.z)
	area_collision.shape = area_shape
	area.add_child(area_collision)
	area.body_entered.connect(_on_body_entered)
	add_child(area)

func _on_body_entered(body: Node3D) -> void:
	if body.has_method("respawn") and armed and not falling:
		armed = false
		delay_clock = collapse_delay

func _physics_process(delta: float) -> void:
	if delay_clock > 0.0:
		delay_clock -= delta
		mesh_instance.position.y = sin(Time.get_ticks_msec() * 0.04) * 0.035
		if delay_clock <= 0.0:
			falling = true
			fall_clock = 0.0
			collision.set_deferred("disabled", true)
	if falling:
		fall_clock += delta
		position.y -= 7.0 * delta
		rotation.x += 2.3 * delta
		rotation.z += 1.4 * delta
		if fall_clock > 0.8:
			falling = false
			visible = false
			respawn_clock = respawn_delay
	elif respawn_clock > 0.0:
		respawn_clock -= delta
		if respawn_clock <= 0.0:
			position = origin
			rotation = Vector3.ZERO
			mesh_instance.position = Vector3.ZERO
			visible = true
			armed = true
			collision.set_deferred("disabled", false)
