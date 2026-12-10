extends Control
class_name VirtualJoystick

var output := Vector2.ZERO
var active := false
var knob_offset := Vector2.ZERO
var radius := 52.0
var active_touch_index := -1

func _ready() -> void:
	custom_minimum_size = Vector2(112, 112)
	mouse_filter = Control.MOUSE_FILTER_STOP

func center() -> Vector2:
	return size * 0.5

func update_from_point(point: Vector2) -> void:
	var offset := point - center()
	if offset.length() > radius:
		offset = offset.normalized() * radius
	knob_offset = offset
	output = offset / radius
	queue_redraw()

func release_stick() -> void:
	active = false
	active_touch_index = -1
	output = Vector2.ZERO
	knob_offset = Vector2.ZERO
	queue_redraw()

func _gui_input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		if event.pressed and active_touch_index == -1:
			active = true
			active_touch_index = event.index
			update_from_point(event.position)
		elif not event.pressed and event.index == active_touch_index:
			release_stick()
	elif event is InputEventScreenDrag and active and event.index == active_touch_index:
		update_from_point(event.position)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			active = true
			update_from_point(event.position)
		elif active_touch_index == -1:
			release_stick()
	elif event is InputEventMouseMotion and active and active_touch_index == -1:
		update_from_point(event.position)

func _draw() -> void:
	var c := center()
	draw_circle(c, radius, Color(1, 1, 1, 0.28))
	draw_arc(c, radius, 0, TAU, 48, Color(0.09, 0.12, 0.2, 0.65), 3.0)
	draw_circle(c + knob_offset, 24, Color(1, 1, 1, 0.92))
	draw_arc(c + knob_offset, 24, 0, TAU, 32, Color(0.09, 0.12, 0.2, 0.9), 3.0)
