extends Area3D

signal checkpoint_reached(index)

@export var checkpoint_index := 0
@export var size := Vector3(7.0, 3.0, 1.0)

func _ready() -> void:
	var collision := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	collision.shape = shape
	collision.position.y = 1.4
	add_child(collision)
	body_entered.connect(_on_body_entered)
	build_flag()

func build_flag() -> void:
	var pole_mesh := CylinderMesh.new()
	pole_mesh.top_radius = 0.08
	pole_mesh.bottom_radius = 0.08
	pole_mesh.height = 2.6
	var pole := MeshInstance3D.new()
	pole.mesh = pole_mesh
	pole.position = Vector3(-size.x * 0.42, 1.3, 0)
	var pole_material := StandardMaterial3D.new()
	pole_material.albedo_color = Color(0.1, 0.12, 0.2)
	pole.material_override = pole_material
	add_child(pole)

	var flag_mesh := BoxMesh.new()
	flag_mesh.size = Vector3(1.15, 0.62, 0.08)
	var flag := MeshInstance3D.new()
	flag.mesh = flag_mesh
	flag.position = Vector3(-size.x * 0.42 + 0.56, 2.18, 0)
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.36, 0.85, 0.54)
	flag.material_override = material
	add_child(flag)

func _on_body_entered(body: Node3D) -> void:
	if body.has_method("set_respawn") and not body.is_bot:
		body.set_respawn(global_position + Vector3(0, 0.6, 1.2))
		checkpoint_reached.emit(checkpoint_index)
