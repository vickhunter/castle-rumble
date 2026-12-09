extends StaticBody3D

@export var radius := 1.25
@export var strength := 13.5

func _ready() -> void:
	var base_shape := CylinderShape3D.new()
	base_shape.radius = radius
	base_shape.height = 0.28
	var collision := CollisionShape3D.new()
	collision.shape = base_shape
	add_child(collision)

	var mesh_instance := MeshInstance3D.new()
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = 0.28
	mesh.radial_segments = 24
	mesh_instance.mesh = mesh
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.36, 0.85, 0.54)
	material.roughness = 0.45
	mesh_instance.material_override = material
	add_child(mesh_instance)

	var area := Area3D.new()
	area.position.y = 0.28
	var area_collision := CollisionShape3D.new()
	var area_shape := CylinderShape3D.new()
	area_shape.radius = radius + 0.12
	area_shape.height = 0.6
	area_collision.shape = area_shape
	area.add_child(area_collision)
	area.body_entered.connect(_on_body_entered)
	add_child(area)

func _on_body_entered(body: Node3D) -> void:
	if body.has_method("bounce"):
		body.bounce(strength)
