extends AnimatableBody3D

@export var size := Vector3(3.2, 0.45, 3.2)
@export var axis := Vector3(1, 0, 0)
@export var amplitude := 2.2
@export var speed := 1.2
@export var platform_color: Color = Color(0.36, 0.85, 0.54)

var origin := Vector3.ZERO
var clock := 0.0

func _ready() -> void:
	origin = position
	var shape := BoxShape3D.new()
	shape.size = size
	var collision := CollisionShape3D.new()
	collision.shape = shape
	add_child(collision)

	var mesh_instance := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	mesh_instance.mesh = mesh
	var material := StandardMaterial3D.new()
	material.albedo_color = platform_color
	material.roughness = 0.62
	mesh_instance.material_override = material
	add_child(mesh_instance)

func set_course_time(course_time: float) -> void:
	clock = course_time + abs(origin.z) * 0.11
	position = origin + axis.normalized() * sin(clock * speed) * amplitude
