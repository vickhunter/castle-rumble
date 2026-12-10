extends Node3D

@export var length := 6.5
@export var thickness := 0.42
@export var rotation_speed := 1.75
@export var hazard_color: Color = Color(1.0, 0.36, 0.45)

func _ready() -> void:
	var material := StandardMaterial3D.new()
	material.albedo_color = hazard_color
	material.roughness = 0.58

	var mesh_instance := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3(length, thickness, thickness)
	mesh_instance.mesh = mesh
	mesh_instance.position.y = 0.52
	mesh_instance.material_override = material
	add_child(mesh_instance)

	var hub_mesh_instance := MeshInstance3D.new()
	var hub_mesh := CylinderMesh.new()
	hub_mesh.top_radius = 0.48
	hub_mesh.bottom_radius = 0.48
	hub_mesh.height = 0.68
	hub_mesh_instance.mesh = hub_mesh
	hub_mesh_instance.position.y = 0.42
	var hub_material := StandardMaterial3D.new()
	hub_material.albedo_color = Color(1.0, 0.85, 0.2)
	hub_mesh_instance.material_override = hub_material
	add_child(hub_mesh_instance)

	var area := Area3D.new()
	area.position.y = 0.52
	var collision := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(length, thickness + 0.28, thickness + 0.28)
	collision.shape = shape
	area.add_child(collision)
	area.body_entered.connect(_on_body_entered)
	add_child(area)

func set_course_time(course_time: float) -> void:
	rotation.y = rotation_speed * (course_time + abs(position.z) * 0.07)

func _on_body_entered(body: Node3D) -> void:
	if body.has_method("hit_by_hazard"):
		var away := body.global_position - global_position
		away.y = 0.0
		body.hit_by_hazard(away.normalized() + Vector3(0, 0, 0.35), 10.0)
