extends SceneTree

func _init() -> void:
	call_deferred("run")

func run() -> void:
	var packed = load("res://scenes/main.tscn")
	if packed == null:
		printerr("SMOKE_FAIL: main scene did not load")
		quit(1)
		return
	var scene = packed.instantiate()
	root.add_child(scene)
	await physics_frame
	var joy = scene.get("joystick")
	if joy != null:
		joy.output = Vector2(0, -1)
	var player = scene.get("player")
	for i in range(720):
		if i % 46 == 20 and player != null:
			player.queue_jump()
		await physics_frame
	if player == null:
		printerr("SMOKE_FAIL: player missing")
		quit(1)
		return
	var progress_z: float = player.global_position.z
	player.global_position = Vector3(0, 1.0, -95.5)
	player.velocity = Vector3.ZERO
	for i in range(20):
		await physics_frame
	if not scene.get("finished"):
		printerr("SMOKE_FAIL: finish trigger did not complete the run")
		quit(1)
		return
	print("SMOKE_OK progress_z=%.2f checkpoint=%s finish=true" % [progress_z, str(scene.get("best_checkpoint"))])
	quit(0)
