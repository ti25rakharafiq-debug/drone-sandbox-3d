class_name ControllerHUD
extends Control

signal arm_toggled(armed: bool)
signal mode_selected(mode: String)
signal action_pressed(action: String)
signal disconnect_pressed()

const PULSE_MS := 250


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
		visibility_changed.connect(func() -> void: index = -1)

	func _input(e: InputEvent) -> void:
		if not e is InputEventScreenTouch:
			return
		if not is_visible_in_tree():
			index = -1
			return
		var inside := Rect2(Vector2.ZERO, size).has_point(make_input_local(e).position)
		if e.pressed and index == -1 and inside:
			index = e.index
			t = 0.0
			fired = false
			self_modulate = Color(0.6, 0.6, 0.6)
		elif not e.pressed and e.index == index:
			index = -1
			self_modulate = Color.WHITE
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
var rth_on := false
var flight_mode := "ANGLE"
var gyro_on := false

var _info := Label.new()
var _warn := Label.new()
var _horizon := Horizon.new()
var _arm: TouchBtn
var _rth: TouchBtn
var _gyro: TouchBtn
var _mode_btns: Dictionary = {}
var _pulse_until: Dictionary = {}
var _telem: Dictionary = {}
var _ping := 0


func _ready() -> void:
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	mouse_filter = MOUSE_FILTER_IGNORE
	var bg := ColorRect.new()
	bg.color = Color(0.04, 0.06, 0.09)
	bg.mouse_filter = MOUSE_FILTER_IGNORE
	_place(bg, 0.0, 0.0, 1.0, 1.0, Rect2(0, 0, 0, 0))
	_place(_info, 0.0, 0.0, 1.0, 0.0, Rect2(12, 8, -24, 30))
	_info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_horizon.clip_contents = true
	_place(_horizon, 0.5, 0.0, 0.5, 0.0, Rect2(-120, 44, 240, 130))
	_place(_warn, 0.0, 0.0, 1.0, 0.0, Rect2(12, 180, -24, 30))
	_warn.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

	left.auto_center_y = false
	left.title = "THR / YAW"
	right.title = "PITCH / ROLL"
	_place(left, 0.0, 1.0, 0.0, 1.0, Rect2(12, -312, 300, 300))
	_place(right, 1.0, 1.0, 1.0, 1.0, Rect2(-312, -312, 300, 300))

	var grid := GridContainer.new()
	grid.columns = 3
	_place(grid, 0.5, 1.0, 0.5, 1.0, Rect2(-216, -270, 432, 260))
	_arm = _btn(grid, "TAHAN: ARM")
	_arm.held.connect(_try_arm)
	_arm.tapped.connect(func() -> void: set_armed(false))
	var pay := _btn(grid, "PAYLOAD")
	pay.modulate = Color(1.0, 0.5, 0.4)
	pay.tapped.connect(_pulse.bind("trigger_payload"))
	_btn(grid, "CAM").tapped.connect(_pulse.bind("cam_next"))
	for m: String in ["ANGLE", "HORIZON", "ACRO"]:
		var b := _btn(grid, m)
		b.tapped.connect(_pick_mode.bind(m))
		_mode_btns[m] = b
	_rth = _btn(grid, "RTH OFF")
	_rth.tapped.connect(func() -> void: _set_rth(not rth_on))
	_btn(grid, "RESPAWN").tapped.connect(_pulse.bind("respawn"))
	_gyro = _btn(grid, "GYRO OFF")
	_gyro.tapped.connect(_toggle_gyro)
	var spring := _btn(grid, "SPRING OFF")
	spring.tapped.connect(func() -> void:
		set_armed(false)
		left.set_spring_y(not left.auto_center_y)
		spring.text = "SPRING ON" if left.auto_center_y else "SPRING OFF")
	_btn(grid, "PUTUS").tapped.connect(func() -> void: disconnect_pressed.emit())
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
	c.offset_right = r.position.x + r.size.x
	c.offset_bottom = r.position.y + r.size.y


func _btn(parent: Node, label: String) -> TouchBtn:
	var b := TouchBtn.new()
	b.text = label
	parent.add_child(b)
	return b


func _try_arm() -> void:
	if armed:
		return
	if not left.auto_center_y and left.get_throttle() > 0.1:
		_warn.text = "Turunkan throttle dulu sebelum ARM"
		return
	set_armed(true)


func _pulse(key: String) -> void:
	_pulse_until[key] = Time.get_ticks_msec() + PULSE_MS
	action_pressed.emit(key)


func get_pulses() -> Dictionary:
	var now := Time.get_ticks_msec()
	var out := {}
	for key: String in ["trigger_payload", "cam_next", "respawn"]:
		out[key] = now < int(_pulse_until.get(key, 0))
	return out


func _toggle_gyro() -> void:
	set_gyro(not gyro_on)
	action_pressed.emit("gyro")


func set_gyro(on: bool) -> void:
	gyro_on = on
	_gyro.text = "GYRO ON" if on else "GYRO OFF"


func _set_rth(on: bool) -> void:
	rth_on = on
	_rth.text = "RTH ON" if on else "RTH OFF"
	_rth.modulate = Color(1.0, 0.8, 0.2) if on else Color.WHITE


func _pick_mode(m: String) -> void:
	flight_mode = m
	for k: String in _mode_btns:
		_mode_btns[k].modulate = Color(0.3, 1.0, 0.5) if k == m else Color.WHITE
	mode_selected.emit(m)
	_refresh()


func set_armed(on: bool) -> void:
	armed = on
	_warn.text = ""
	_arm.text = "ARMED - TAP OFF" if on else "TAHAN: ARM"
	_arm.modulate = Color(1.0, 0.2, 0.2) if on else Color.WHITE
	arm_toggled.emit(on)
	_refresh()


func reset_controls() -> void:
	set_armed(false)
	_set_rth(false)
	_pulse_until.clear()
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
