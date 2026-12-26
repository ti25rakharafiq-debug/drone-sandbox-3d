class_name ControllerHUD
extends Control

signal arm_toggled(armed: bool)
signal mode_selected(mode: String)
signal action_pressed(action: String)
signal disconnect_pressed()

class TouchBtn extends Button:
	signal tapped
	signal held
	var index := -1
	var t := 0.0
	var fired := false
	func _ready() -> void:
		mouse_filter = MOUSE_FILTER_IGNORE
		focus_mode = FOCUS_NONE
		custom_minimum_size = Vector2(140, 58)
	func _input(e: InputEvent) -> void:
		if not e is InputEventScreenTouch:
			return
		var inside := Rect2(Vector2.ZERO, size).has_point(make_input_local(e).position)
		if e.pressed and index == -1 and inside and is_visible_in_tree():
			index = e.index
			t = 0.0
			fired = false
		elif not e.pressed and e.index == index:
			index = -1
			if inside and not fired and not e.canceled:
				tapped.emit()
	func _process(delta: float) -> void:
		if index != -1 and not fired:
			t += delta
			if t >= 0.8:
				fired = true
				held.emit()

class Horizon extends Control:
	var pitch := 0.0
	var roll := 0.0
	func _draw() -> void:
		var c := size * 0.5
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.1, 0.35, 0.6))
		draw_set_transform(c, deg_to_rad(-roll))
		var y := clampf(pitch * 1.5, -size.y, size.y)
		draw_rect(Rect2(-size.x, y, size.x * 2, size.y * 2), Color(0.4, 0.25, 0.1))
		draw_line(Vector2(-size.x, y), Vector2(size.x, y), Color.WHITE, 2.0)
		draw_set_transform(Vector2.ZERO)
		draw_line(c - Vector2(40, 0), c - Vector2(12, 0), Color.YELLOW, 4.0)
		draw_line(c + Vector2(12, 0), c + Vector2(40, 0), Color.YELLOW, 4.0)

var left := VirtualJoystick.new()
var right := VirtualJoystick.new()
var armed := false
var flight_mode := "ANGLE"
var gyro_on := false
var _info := Label.new()
var _horizon := Horizon.new()
var _arm: TouchBtn
var _mode_btns: Dictionary = {}
var _telem: Dictionary = {}
var _ping := 0

func _ready() -> void:
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	mouse_filter = MOUSE_FILTER_IGNORE
	_place(_info, 0.0, 0.0, 1.0, 0.0, Rect2(12, 8, -24, 30))
	_info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_horizon.clip_contents = true
	_place(_horizon, 0.5, 0.0, 0.5, 0.0, Rect2(-120, 44, 240, 130))
	left.auto_center_y = false
	left.title = "THR / YAW"
	right.title = "PITCH / ROLL"
	_place(left, 0.0, 1.0, 0.0, 1.0, Rect2(12, -312, 300, 300))
	_place(right, 1.0, 1.0, 1.0, 1.0, Rect2(-312, -312, 300, 300))
	left.reset()
	var grid := GridContainer.new()
	grid.columns = 3
	_place(grid, 0.5, 1.0, 0.5, 1.0, Rect2(-216, -270, 432, 260))
	_arm = _btn(grid, "TAHAN: ARM")
	_arm.held.connect(func(): if not armed: set_armed(true))
	_arm.tapped.connect(func(): if armed: set_armed(false))
	var pay := _btn(grid, "SERANG")
	pay.modulate = Color(1.0, 0.3, 0.3)
	pay.tapped.connect(func(): action_pressed.emit("payload"))
	_btn(grid, "CAM").tapped.connect(func(): action_pressed.emit("camera"))
	for m in ["ANGLE", "HORIZON", "ACRO"]:
		var b := _btn(grid, m)
		b.tapped.connect(_pick_mode.bind(m))
		_mode_btns[m] = b
	_btn(grid, "RTH").tapped.connect(func(): action_pressed.emit("rth"))
	_btn(grid, "RESPAWN").tapped.connect(func(): action_pressed.emit("respawn"))
	var gyro := _btn(grid, "GYRO OFF")
	gyro.tapped.connect(func():
		gyro_on = not gyro_on
		gyro.text = "GYRO ON" if gyro_on else "GYRO OFF"
		action_pressed.emit("gyro"))
	var spring := _btn(grid, "SPRING OFF")
	spring.tapped.connect(func():
		left.set_spring_y(not left.auto_center_y)
		spring.text = "SPRING ON" if left.auto_center_y else "SPRING OFF")
	_btn(grid, "PUTUS").tapped.connect(func(): disconnect_pressed.emit())
	_pick_mode("ANGLE")
	_refresh()

func _place(c: Control, al: float, at: float, ar: float, ab: float, r: Rect2) -> void:
	add_child(c)
	c.anchor_left = al
	c.anchor_top = at
	c.anchor_right = ar
	c.anchor_bottom = ab
	c.offset_left = r.position.x
	c.offset_top = r.position.y
	c.offset_right = r.end.x
	c.offset_bottom = r.end.y

func _btn(parent: Node, label: String) -> TouchBtn:
	var b := TouchBtn.new()
	b.text = label
	parent.add_child(b)
	return b

func _pick_mode(m: String) -> void:
	flight_mode = m
	for k in _mode_btns:
		_mode_btns[k].modulate = Color(0.3, 1.0, 0.5) if k == m else Color.WHITE
	mode_selected.emit(m)

func set_armed(on: bool) -> void:
	armed = on
	_arm.text = "ARMED - TAP OFF" if on else "TAHAN: ARM"
	_arm.modulate = Color(1.0, 0.2, 0.2) if on else Color.WHITE
	arm_toggled.emit(on)
	_refresh()

func reset_controls() -> void:
	set_armed(false)
	left.reset()
	right.reset()
	_telem = {}
	_ping = 0
	_refresh()

func update_telemetry(t: Dictionary) -> void:
	_telem = t
	_horizon.pitch = float(t.get("pitch_deg", 0))
	_horizon.roll = float(t.get("roll_deg", 0))
	_horizon.queue_redraw()
	_refresh()

func update_ping(ms: int) -> void:
	_ping = ms
	_refresh()

func _refresh() -> void:
	_info.text = "%s | %s | %.1fV %d%% | ALT %.1fm | %.0fkm/h | HDG %03d | DMG %d%% | %dms" % [
		"ARMED" if armed else "DISARMED", flight_mode,
		float(_telem.get("battery_v", 0)), int(_telem.get("battery_pct", 0)),
		float(_telem.get("alt", 0)), float(_telem.get("speed_kmh", 0)),
		int(_telem.get("heading", 0)), int(_telem.get("damage", 0)), _ping]
	_info.modulate = Color(1.0, 0.35, 0.3) if armed else Color(0.5, 1.0, 0.7)
