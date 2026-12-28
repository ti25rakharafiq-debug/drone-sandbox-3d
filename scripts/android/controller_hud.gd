class_name ControllerHUD
extends Control

signal arm_toggled(armed: bool)
signal mode_selected(mode: String)
signal action_pressed(action: String)
signal disconnect_pressed()

const PULSE_MS := 250
const ARM_THR_MAX := 0.12
const MSG_MS := 3000
const ARM_GRACE_MS := 6000
const FLASH_MS := 700
const VIBRATE_MS := 180
const INFO_FONT_MAX := 22
const INFO_FONT_MIN := 13
const RED := Color(0.82, 0.12, 0.12)
const GREEN := Color(0.08, 0.62, 0.22)
const ORANGE := Color(0.85, 0.48, 0.05)
const YELLOW := Color(1.0, 0.85, 0.15)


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
		visibility_changed.connect(func() -> void:
			index = -1
			self_modulate = Color.WHITE)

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
	var pitch := 0.0 # derajat
	var roll := 0.0 # derajat

	func _draw() -> void:
		var c := size * 0.5
		var far := size.x + size.y
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.1, 0.35, 0.6))
		draw_set_transform(c, deg_to_rad(-roll))
		var y := clampf(pitch * 1.8, -size.y * 0.5, size.y * 0.5)
		draw_rect(Rect2(-far, y, far * 2.0, far * 2.0), Color(0.4, 0.25, 0.1))
		draw_line(Vector2(-far, y), Vector2(far, y), Color.WHITE, 2.0)
		draw_set_transform(Vector2.ZERO)
		draw_line(c - Vector2(46, 0), c - Vector2(14, 0), Color.YELLOW, 4.0)
		draw_line(c + Vector2(14, 0), c + Vector2(46, 0), Color.YELLOW, 4.0)
		draw_circle(c, 3.0, Color.YELLOW)


var left := VirtualJoystick.new()
var right := VirtualJoystick.new()
var armed := false # permintaan ARM yang dikirim ke PC
var rth_on := false
var flight_mode := "ANGLE"
var gyro_on := false

var _info := RichTextLabel.new()
var _banner := Label.new()
var _spring_warn := Label.new()
var _thr := Label.new()
var _horizon := Horizon.new()
var _arm := TouchBtn.new()
var _arm_style := StyleBoxFlat.new()
var _rth: TouchBtn
var _gyro: TouchBtn
var _pay: TouchBtn
var _respawn: TouchBtn
var _destroyed := false
var _flash_until := 0
var _info_font := INFO_FONT_MAX
var _spring: TouchBtn
var _mode_btns: Dictionary = {}
var _pulse_until: Dictionary = {}
var _telem: Dictionary = {}
var _ping := -1
var _last_rx := -100000
var _pc_was_armed := false
var _armed_ms := -100000
var _msg := ""
var _msg_until := 0
var _next_refresh := 0


func _ready() -> void:
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	mouse_filter = MOUSE_FILTER_IGNORE
	var bg := ColorRect.new()
	bg.color = Color(0.04, 0.06, 0.09)
	bg.mouse_filter = MOUSE_FILTER_IGNORE
	_place(bg, 0.0, 0.0, 1.0, 1.0, Rect2(0, 0, 0, 0))

	_info.bbcode_enabled = true
	_info.scroll_active = false
	_info.mouse_filter = MOUSE_FILTER_IGNORE
	_info.add_theme_font_size_override("normal_font_size", 22)
	_place(_info, 0.0, 0.0, 1.0, 0.0, Rect2(8, 8, -16, 46))
	_label(_banner, 24, Color(1.0, 0.45, 0.35))
	_place(_banner, 0.0, 0.0, 1.0, 0.0, Rect2(12, 58, -24, 40))
	_horizon.clip_contents = true
	_horizon.mouse_filter = MOUSE_FILTER_IGNORE
	_place(_horizon, 0.5, 0.0, 0.5, 0.0, Rect2(-140, 104, 280, 140))
	_label(_spring_warn, 19, YELLOW)
	_spring_warn.text = "SPRING ON aktif: THR terkunci tengah (tidak aman untuk ARM)"
	_place(_spring_warn, 0.0, 0.0, 1.0, 0.0, Rect2(12, 250, -24, 30))

	left.auto_center_y = false
	left.title = "THR / YAW"
	right.title = "PITCH / ROLL"
	_place(left, 0.0, 1.0, 0.0, 1.0, Rect2(12, -312, 300, 300))
	_place(right, 1.0, 1.0, 1.0, 1.0, Rect2(-312, -312, 300, 300))
	_label(_thr, 38, Color.WHITE)
	_place(_thr, 0.0, 1.0, 0.0, 1.0, Rect2(12, -368, 300, 52))

	_place(_arm, 0.5, 1.0, 0.5, 1.0, Rect2(-216, -364, 432, 84))
	_arm.add_theme_font_size_override("font_size", 30)
	_arm.add_theme_color_override("font_color", Color.WHITE)
	_arm_style.set_corner_radius_all(14)
	_arm_style.set_border_width_all(3)
	_arm_style.border_color = Color.WHITE
	_arm.add_theme_stylebox_override("normal", _arm_style)
	_arm.tapped.connect(_on_arm_tap)

	var grid := GridContainer.new()
	grid.columns = 3
	_place(grid, 0.5, 1.0, 0.5, 1.0, Rect2(-216, -268, 432, 260))
	_pay = _btn(grid, "PAYLOAD")
	_pay.modulate = Color(1.0, 0.5, 0.4)
	_pay.tapped.connect(_on_payload_tap)
	_btn(grid, "CAM").tapped.connect(_pulse.bind("cam_next"))
	for m: String in ["ANGLE", "HORIZON", "ACRO"]:
		var b := _btn(grid, m)
		b.tapped.connect(_pick_mode.bind(m))
		_mode_btns[m] = b
	_rth = _btn(grid, "RTH OFF")
	_rth.tapped.connect(func() -> void: _set_rth(not rth_on))
	_respawn = _btn(grid, "RESPAWN")
	_respawn.tapped.connect(_pulse.bind("respawn"))
	_gyro = _btn(grid, "GYRO OFF")
	_gyro.tapped.connect(_toggle_gyro)
	_spring = _btn(grid, "SPRING OFF")
	_spring.tapped.connect(func() -> void:
		set_armed(false)
		_set_spring(not left.auto_center_y))
	_btn(grid, "PUTUS").tapped.connect(func() -> void: disconnect_pressed.emit())
	_set_spring(false)
	_pick_mode("ANGLE")


func _label(l: Label, font_size: int, color: Color) -> void:
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.mouse_filter = MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)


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


func _on_arm_tap() -> void:
	if armed:
		set_armed(false)
		return
	if left.get_throttle() > ARM_THR_MAX:
		_show_msg("Turunkan stik THR ke 0% dulu!")
		return
	set_armed(true)


func _on_payload_tap() -> void:
	if _destroyed:
		_show_msg("Drone hancur. TAP RESPAWN")
		return
	_flash_until = Time.get_ticks_msec() + FLASH_MS
	if OS.has_feature("mobile"):
		Input.vibrate_handheld(VIBRATE_MS)
	_pulse("trigger_payload")
	_refresh()


func _update_destroyed(t: Dictionary) -> void:
	var dead := false
	if t.has("destroyed"):
		dead = NetProtocol.read_bool(t["destroyed"])
	elif t.has("integrity"):
		dead = float(t["integrity"]) <= 0.0
	if dead and not _destroyed:
		_destroyed = true
		_flash_until = 0
		if armed:
			set_armed(false)
	else:
		_destroyed = dead


func _refresh_payload(now: int) -> void:
	if _pay == null or _respawn == null:
		return
	if _destroyed:
		_pay.text = "DESTROYED"
		_pay.modulate = Color(0.45, 0.45, 0.45)
		_respawn.text = "TAP RESPAWN"
		_respawn.modulate = YELLOW if (now / 350) % 2 == 0 else Color.WHITE
		return
	_respawn.text = "RESPAWN"
	_respawn.modulate = Color.WHITE
	var ammo := int(_num(["ammo", "payload_ammo"], -1.0))
	if now < _flash_until:
		_pay.text = "FLASH!"
		_pay.modulate = YELLOW
	elif ammo == 0:
		_pay.text = "KOSONG"
		_pay.modulate = Color(0.6, 0.6, 0.6)
	else:
		_pay.text = "PAYLOAD x%d" % ammo if ammo > 0 else "PAYLOAD"
		_pay.modulate = Color(1.0, 0.5, 0.4)


## Kecilkan huruf bar telemetri agar muat di layar sempit.
func _fit_info(plain: String) -> void:
	var avail := _info.size.x - 8.0
	if avail <= 0.0:
		return
	var font := _info.get_theme_font("normal_font")
	var width := font.get_string_size(plain, HORIZONTAL_ALIGNMENT_LEFT, -1, INFO_FONT_MAX).x
	var fit := clampi(floori(INFO_FONT_MAX * avail / maxf(width, 1.0)), INFO_FONT_MIN, INFO_FONT_MAX)
	if fit != _info_font:
		_info_font = fit
		_info.add_theme_font_size_override("normal_font_size", fit)


func _show_msg(text: String) -> void:
	_msg = text
	_msg_until = Time.get_ticks_msec() + MSG_MS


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


func _set_spring(on: bool) -> void:
	left.set_spring_y(on)
	_spring.text = "SPRING ON" if on else "SPRING OFF"
	_spring.modulate = YELLOW if on else Color.WHITE
	_spring_warn.visible = on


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
	if on:
		_armed_ms = Time.get_ticks_msec()
	_pc_was_armed = false
	_msg_until = 0
	arm_toggled.emit(on)
	_refresh()


func reset_controls() -> void:
	set_armed(false)
	_set_rth(false)
	_set_spring(false)
	_pulse_until.clear()
	_destroyed = false
	_flash_until = 0
	left.reset()
	right.reset()
	_telem = {}
	_ping = -1
	_last_rx = -100000
	_refresh()


func update_telemetry(t: Dictionary) -> void:
	_telem = t
	_last_rx = Time.get_ticks_msec()
	_update_destroyed(t)
	if armed and t.has("armed"):
		if NetProtocol.read_bool(t["armed"]):
			_pc_was_armed = true
		elif _pc_was_armed:
			set_armed(false)
			_show_msg("PC melakukan DISARM. " + str(t.get("arm_block_reason", "")))
			_refresh()
	_refresh_soft()


func update_ping(ms: int) -> void:
	_ping = ms
	_last_rx = Time.get_ticks_msec()
	_refresh_soft()


func _num(keys: Array, fallback: float) -> float:
	for k: String in keys:
		if _telem.has(k):
			return float(_telem[k])
	return fallback


func _unconfirmed() -> bool:
	return armed and _telem.has("armed") and not NetProtocol.read_bool(_telem["armed"])


func _arming() -> bool:
	return _unconfirmed() and Time.get_ticks_msec() - _armed_ms < ARM_GRACE_MS


func _waiting_pc() -> bool:
	return _unconfirmed() and not _arming()


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	var thr := left.get_throttle()
	_thr.text = "THR: %d%%" % roundi(thr * 100.0)
	_thr.modulate = Color(0.4, 1.0, 0.5) if thr <= ARM_THR_MAX else ORANGE

	# Horizon: telemetri PC (radian), atau preview dari stik kanan
	var stick := right.get_value()
	var roll := stick.x * 30.0
	var pitch := stick.y * -20.0
	if _telem.has("roll_rad") or _telem.has("roll_deg"):
		roll = rad_to_deg(float(_telem["roll_rad"])) if _telem.has("roll_rad") else float(_telem["roll_deg"])
	if _telem.has("pitch_rad") or _telem.has("pitch_deg"):
		pitch = rad_to_deg(float(_telem["pitch_rad"])) if _telem.has("pitch_rad") else float(_telem["pitch_deg"])
	var w := minf(delta * 15.0, 1.0)
	var before := Vector2(_horizon.roll, _horizon.pitch)
	_horizon.roll = rad_to_deg(lerp_angle(deg_to_rad(_horizon.roll), deg_to_rad(roll), w))
	_horizon.pitch = lerpf(_horizon.pitch, pitch, w)
	if before.distance_to(Vector2(_horizon.roll, _horizon.pitch)) > 0.2:
		_horizon.queue_redraw()
	_refresh_soft()


func _refresh_soft() -> void:
	if Time.get_ticks_msec() >= _next_refresh:
		_next_refresh = Time.get_ticks_msec() + 125
		_refresh()


func _refresh() -> void:
	if not is_node_ready() and _spring == null:
		return
	var status := "DISARMED"
	var color := RED
	var caption := "DISARMED (TAP ARM)"
	if _arming():
		status = "ARMING"
		color = ORANGE
		caption = "MENGIRIM ARM (TAP BATAL)"
	elif _waiting_pc():
		status = "MENUNGGU"
		color = ORANGE
		caption = "MENUNGGU PC (TAP BATAL)"
	elif armed:
		status = "ARMED"
		color = GREEN
		caption = "ARMED (TAP DISARM)"
	_arm.text = caption
	if _arm_style.bg_color != color:
		_arm_style.bg_color = color

	var now := Time.get_ticks_msec()
	var age := now - _last_rx
	var link := "NO LINK"
	var dot := "#ff4040"
	if age < 3500:
		var slow := age > 1600 or _ping > 200
		dot = "#ffd830" if slow else "#40e060"
		link = ("LINK LEMAH" if slow else "LINK OK") + (" (%d ms)" % _ping if _ping >= 0 else "")
	var body := "%s | %s | %.1fV | %d%% | ALT %.0fm | %.0fkm/h | %s" % [
		status, flight_mode,
		_num(["voltage", "battery_v"], 0.0), int(_num(["percent", "battery_pct"], 0.0)),
		_num(["altitude", "alt"], 0.0), _num(["speed_kmh"], 0.0), link]
	_fit_info("● " + body)
	var markup := "[center][color=%s]●[/color] %s[/center]" % [dot, body]
	if _info.text != markup:
		_info.text = markup
	_refresh_payload(now)

	var reason := ""
	if _destroyed:
		reason = "DRONE HANCUR: TAP RESPAWN"
	elif now < _msg_until:
		reason = _msg
	elif _waiting_pc():
		reason = str(_telem.get("arm_block_reason", ""))
	_banner.text = reason
