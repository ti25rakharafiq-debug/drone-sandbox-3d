class_name AndroidAppMain
extends Control

const MAIN_SCENE := "res://scenes/main.tscn"
const LOG_MAX := 60

var net := AndroidNetClient.new()
var gyro := GyroHelper.new()
var hud := ControllerHUD.new()

var _scroll := ScrollContainer.new()
var _ips := Label.new()
var _status := Label.new()
var _list := VBoxContainer.new()
var _log_view := RichTextLabel.new()
var _cancel: Button
var _id: LineEdit
var _ip: LineEdit
var _name: LineEdit
var _shown := "?"
var _logs: PackedStringArray = PackedStringArray()
var _ip_t := 0.0
var _demo := false
var _old_emulate := false


func _ready() -> void:
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	_old_emulate = Input.emulate_touch_from_mouse
	if not OS.has_feature("mobile"):
		Input.emulate_touch_from_mouse = true
	else:
		DisplayServer.screen_set_keep_on(true)
	add_child(net)
	add_child(gyro)
	_build_pairing()
	add_child(hud)
	hud.hide()

	net.control_provider = _control_frame
	net.hosts_updated.connect(_on_hosts)
	net.state_changed.connect(_on_state)
	net.telemetry_received.connect(_on_telemetry)
	net.ping_updated.connect(hud.update_ping)
	net.log_line.connect(_add_log)
	hud.action_pressed.connect(_on_action)
	hud.disconnect_pressed.connect(_on_disconnect)

	_add_log(net.bind_report)
	_add_log("Tip: matikan VPN & AP isolation; izinkan UDP 47777-47778 di firewall laptop.")
	_refresh_ips()
	_on_hosts([])
	net.scan()


func _exit_tree() -> void:
	Input.emulate_touch_from_mouse = _old_emulate


func _build_pairing() -> void:
	var bg := ColorRect.new()
	bg.color = Color(0.06, 0.08, 0.11)
	bg.mouse_filter = MOUSE_FILTER_IGNORE
	add_child(bg)
	bg.set_anchors_and_offsets_preset(PRESET_FULL_RECT)

	add_child(_scroll)
	_scroll.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED

	var margin := MarginContainer.new()
	margin.size_flags_horizontal = SIZE_EXPAND_FILL
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 20)
	_scroll.add_child(margin)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 24)
	margin.add_child(row)
	var form := _column(row)
	var side_col := _column(row)

	_text(form, "DroneController", 30)
	_ips.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	form.add_child(_ips)
	_id = _edit(form, "ID PC (6 digit)", net.last_pair_id, LineEdit.KEYBOARD_TYPE_NUMBER)
	_id.max_length = 6
	_ip = _edit(form, "IP Laptop (contoh 192.168.1.9)", net.last_ip, LineEdit.KEYBOARD_TYPE_NUMBER_DECIMAL)
	_name = _edit(form, "Nama HP", OS.get_model_name(), LineEdit.KEYBOARD_TYPE_DEFAULT)
	_button(form, "HUBUNGKAN", _on_connect)
	_cancel = _button(form, "Batal", func() -> void: net.drop("Dibatalkan"))
	_cancel.hide()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", 20)
	_status.text = "Belum terhubung"
	form.add_child(_status)
	_button(form, "Refresh Scan", _on_refresh)
	if not OS.has_feature("mobile"):
		_button(form, "Demo HUD (tanpa koneksi)", _on_demo)
		_button(form, "Kembali ke Workbench", _on_back)

	_text(side_col, "Laptop terdeteksi:", 20)
	side_col.add_child(_list)
	_text(side_col, "Log diagnostik:", 20)
	_log_view.custom_minimum_size = Vector2(0, 300)
	_log_view.scroll_following = true
	_log_view.add_theme_font_size_override("normal_font_size", 15)
	side_col.add_child(_log_view)


func _column(parent: Node) -> VBoxContainer:
	var c := VBoxContainer.new()
	c.size_flags_horizontal = SIZE_EXPAND_FILL
	c.add_theme_constant_override("separation", 10)
	parent.add_child(c)
	return c


func _text(parent: Node, t: String, font_size: int) -> void:
	var l := Label.new()
	l.text = t
	l.add_theme_font_size_override("font_size", font_size)
	parent.add_child(l)


func _edit(parent: Node, hint: String, val: String, kb: LineEdit.VirtualKeyboardType) -> LineEdit:
	var e := LineEdit.new()
	e.placeholder_text = hint
	e.text = val
	e.virtual_keyboard_type = kb
	e.custom_minimum_size.y = 56
	e.add_theme_font_size_override("font_size", 22)
	parent.add_child(e)
	return e


func _button(parent: Node, t: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = t
	b.custom_minimum_size.y = 56
	b.mouse_filter = MOUSE_FILTER_PASS # agar bisa di-scroll dari atas tombol
	b.add_theme_font_size_override("font_size", 20)
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


func _process(delta: float) -> void:
	# Ruang untuk keyboard virtual
	var kb := 0.0
	var win_h := float(DisplayServer.window_get_size().y)
	if OS.has_feature("mobile") and win_h > 0.0:
		kb = DisplayServer.virtual_keyboard_get_height() * get_viewport_rect().size.y / win_h
	if not is_equal_approx(_scroll.offset_bottom, -kb):
		_scroll.offset_bottom = -kb
		var focused := get_viewport().gui_get_focus_owner()
		if kb > 0.0 and focused and _scroll.is_ancestor_of(focused):
			_scroll.ensure_control_visible.call_deferred(focused)
	_ip_t -= delta
	if _ip_t <= 0.0:
		_ip_t = 3.0
		_refresh_ips()


func _refresh_ips() -> void:
	var parts := PackedStringArray()
	for itf in net.get_interfaces():
		parts.append("%s: %s (%s)" % [itf.kind, itf.ip, itf.name])
	_ips.text = "IP HP:\n" + "\n".join(parts) if not parts.is_empty() else "Tidak ada jaringan aktif"


func _add_log(t: String) -> void:
	_logs.append("%s  %s" % [Time.get_time_string_from_system(), t])
	if _logs.size() > LOG_MAX:
		_logs = _logs.slice(_logs.size() - LOG_MAX)
	_log_view.text = "\n".join(_logs)


func _on_connect() -> void:
	DisplayServer.virtual_keyboard_hide()
	net.device_name = _name.text.strip_edges()
	net.connect_to(_ip.text.strip_edges(), _id.text.strip_edges())


func _on_refresh() -> void:
	net.discovered_hosts.clear()
	_on_hosts([])
	_refresh_ips()
	net.scan()


func _on_hosts(hosts: Array) -> void:
	var key := ""
	for h: Dictionary in hosts:
		key += "%s@%s;" % [h.pair_id, h.ip]
	if key == _shown:
		return
	_shown = key
	for c in _list.get_children():
		c.queue_free()
	if hosts.is_empty():
		_text(_list, "(belum ada)", 16)
	for h: Dictionary in hosts:
		_button(_list, "%s  [%s]  %s" % [h.host, h.pair_id, h.ip], _pick_host.bind(h.ip, h.pair_id))


func _pick_host(ip: String, pair_id: String) -> void:
	_ip.text = ip
	_id.text = pair_id


func _on_state(s: String, detail: String) -> void:
	_status.text = detail
	_cancel.visible = s == "PAIRING_WAITING"
	var on := s == "CONNECTED"
	if on:
		_demo = false
	_show_hud(on or _demo)
	_bus("controller_state_changed", s)


func _show_hud(on: bool) -> void:
	if hud.visible != on:
		hud.reset_controls()
		gyro.set_enabled(false)
		hud.set_gyro(false)
		if on:
			DisplayServer.virtual_keyboard_hide()
			get_viewport().gui_release_focus()
	hud.visible = on
	_scroll.visible = not on


func _on_demo() -> void:
	_demo = true
	_show_hud(true)


func _on_back() -> void:
	var gs := get_node_or_null("/root/GameState")
	if gs:
		if "force_android_ui" in gs:
			gs.set("force_android_ui", false)
		if gs.has_method("set_mode"):
			gs.call("set_mode", "workbench")
			return
	get_tree().change_scene_to_file(MAIN_SCENE)


func _on_telemetry(t: Dictionary) -> void:
	hud.update_telemetry(t)
	_bus("telemetry_received", t)


func _on_action(action: String) -> void:
	if action == "gyro":
		gyro.set_enabled(hud.gyro_on)


func _on_disconnect() -> void:
	_demo = false
	hud.set_armed(false)
	net.drop()
	_show_hud(false)


func _control_frame() -> Dictionary:
	var l := hud.left.get_value()
	var stick := (hud.right.get_value() + gyro.get_tilt_pitch_roll()).clamp(-Vector2.ONE, Vector2.ONE)
	var c := {"throttle": hud.left.get_throttle(), "yaw": l.x, "roll": stick.x, "pitch": stick.y,
		"arm": hud.armed, "mode": hud.flight_mode, "rth": hud.rth_on}
	c.merge(hud.get_pulses())
	return c


func _bus(sig: String, arg: Variant) -> void:
	var bus := get_node_or_null("/root/EventBus")
	if bus and bus.has_signal(sig):
		bus.emit_signal(sig, arg)


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_PAUSED and net.is_inside_tree():
		hud.set_armed(false)
		net.drop("Aplikasi di background")
