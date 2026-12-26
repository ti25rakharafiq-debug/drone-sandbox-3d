class_name VirtualJoystick
extends Control

@export var auto_center_x := true
@export var auto_center_y := true
@export var deadzone := 0.05
@export var title := ""
var value := Vector2.ZERO # y positif = atas
var _index := -1
var _start_touch := Vector2.ZERO
var _start_value := Vector2.ZERO
var _was_edge := false

func _ready() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	visibility_changed.connect(reset)
	reset()

func reset() -> void:
	_index = -1
	value = Vector2(0.0, 0.0 if auto_center_y else -1.0)
	queue_redraw()

func set_spring_y(on: bool) -> void:
	auto_center_y = on
	if _index == -1:
		# Spring = hover (tengah). Mematikan spring menahan posisi sekarang.
		if on:
			value.y = 0.0
	queue_redraw()

func get_value() -> Vector2:
	var out := value
	if absf(out.x) < deadzone:
		out.x = 0.0
	if auto_center_y and absf(out.y) < deadzone:
		out.y = 0.0
	return out

func get_throttle() -> float:
	return clampf((value.y + 1.0) * 0.5, 0.0, 1.0)

func _radius() -> float:
	return minf(size.x, size.y) * 0.38

func _input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	if event is InputEventScreenTouch:
		var p: Vector2 = make_input_local(event).position
		if event.pressed and _index == -1 and Rect2(Vector2.ZERO, size).has_point(p):
			_index = event.index
			_start_touch = p
			_start_value = value
			_move(p)
		elif not event.pressed and event.index == _index:
			_index = -1
			if auto_center_x:
				value.x = 0.0
			if auto_center_y:
				value.y = 0.0
			queue_redraw()
	elif event is InputEventScreenDrag and event.index == _index:
		_move(make_input_local(event).position)

func _move(p: Vector2) -> void:
	var old := value
	var rel := (p - size * 0.5) / _radius()
	value.x = clampf(rel.x, -1.0, 1.0)
	if auto_center_y:
		value.y = clampf(-rel.y, -1.0, 1.0)
	else:
		# Relatif: menyentuh stik throttle tidak membuat gas melompat
		value.y = clampf(_start_value.y - (p.y - _start_touch.y) / _radius(), -1.0, 1.0)
	var edge := absf(value.x) >= 1.0 or absf(value.y) >= 1.0
	var crossed := signf(old.x) * signf(value.x) < 0 or signf(old.y) * signf(value.y) < 0
	if (edge and not _was_edge) or crossed:
		if OS.get_name() == "Android":
			Input.vibrate_handheld(12)
	_was_edge = edge
	queue_redraw()

func _draw() -> void:
	var c := size * 0.5
	var r := _radius()
	var k := c + Vector2(value.x, -value.y) * r
	draw_circle(c, r * 1.18, Color(0.05, 0.08, 0.12, 0.8))
	draw_arc(c, r * 1.18, 0, TAU, 64, Color(0.2, 0.8, 1.0), 3.0, true)
	draw_line(c - Vector2(r, 0), c + Vector2(r, 0), Color(1, 1, 1, 0.2), 1.0)
	draw_line(c - Vector2(0, r), c + Vector2(0, r), Color(1, 1, 1, 0.2), 1.0)
	draw_line(c, k, Color(1.0, 0.6, 0.1), 4.0, true)
	draw_circle(k, r * 0.3, Color(0.2, 0.25, 0.32))
	for i in 3:
		draw_arc(k, r * (0.1 + 0.08 * i), 0, TAU, 32, Color(0.7, 0.8, 0.9, 0.6), 2.0, true)
	draw_string(ThemeDB.fallback_font, Vector2(8, 18), title)
