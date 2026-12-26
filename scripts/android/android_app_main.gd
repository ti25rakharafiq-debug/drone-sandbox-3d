class_name AndroidAppMain
extends Control

const WORKBENCH := "res://scenes/workbench.tscn"
var net := AndroidNetClient.new()
var gyro := GyroHelper.new()
var hud := ControllerHUD.new()
var _pairing := VBoxContainer.new()
var _list := VBoxContainer.new()
var _status := Label.new()
var _cancel := Button.new()
var _id: LineEdit
var _ip: LineEdit
var _name: LineEdit
var _shown := ""

func _ready() -> void:
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	Input.emulate_touch_from_mouse = true
	add_child(net)
	add_child(gyro)
	add_child(_pairing)
	add_child(hud)
	hud.hide()
	_pairing.set_anchors_and_offsets_preset(PRESET_FULL_RECT, PRESET_MODE_MINSIZE, 24)
	var ips: Array = Array(IP.get_local_addresses()).filter(
		func(a): return "." in a and not a.begins_with("127.") and not a.begins_with("169.254."))
	_label("DroneController - IP HP: " + ", ".join(ips))
	_id = _edit("ID PC (6 digit)", str(net.prefs.last_pair_id))
	_id.max_length = 6
	_id.virtual_keyboard_type = LineEdit.KEYBOARD_TYPE_NUMBER
	_ip = _edit("IP Laptop (opsional)", str(net.prefs.last_ip))
	_name = _edit("Nama HP", OS.get_model_name())
	_button(_pairing, "HUBUNGKAN", func(): _connect(_ip.text, _id.text, AndroidNetClient.CONTROL_PORT))
	_button(_pairing, "Refresh Scan", func():
		net.discovered_hosts.clear()
		_shown = ""
		_on_hosts([])
		net.scan())
	_pairing.add_child(_status)
	_cancel.text = "Batal"
	_cancel.pressed.connect(func(): net.drop("Dibatalkan"))
	_cancel.hide()
	_pairing.add_child(_cancel)
	_label("Laptop terdeteksi:")
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = SIZE_EXPAND_FILL
	_pairing.add_child(scroll)
	_list.size_flags_horizontal = SIZE_EXPAND_FILL
	scroll.add_child(_list)
	if OS.get_name() != "Android":
		_button(_pairing, "Kembali ke Workbench", func():
			if ResourceLoader.exists(WORKBENCH):
				get_tree().change_scene_to_file(WORKBENCH)
			else:
				_status.text = "Scene workbench tidak ditemukan")
	net.control_provider = _control_frame
	net.hosts_updated.connect(_on_hosts)
	net.state_changed.connect(_on_state)
	net.telemetry_received.connect(func(t):
		hud.update_telemetry(t)
		_bus("telemetry_received", t))
	net.ping_updated.connect(hud.update_ping)
	hud.action_pressed.connect(func(a):
		if a == "gyro":
			gyro.set_enabled(hud.gyro_on)
		else:
			net.send_action(a))
	hud.disconnect_pressed.connect(func():
		hud.set_armed(false)
		if net.state == "CONNECTED":
			net._send("CTRL", _control_frame())
		net.drop())

func _label(t: String) -> void:
	var l := Label.new()
	l.text = t
	_pairing.add_child(l)

func _edit(hint: String, val: String) -> LineEdit:
	var e := LineEdit.new()
	e.placeholder_text = hint
	e.text = val
	e.custom_minimum_size.y = 48
	_pairing.add_child(e)
	return e

func _button(parent: Node, t: String, cb: Callable) -> void:
	var b := Button.new()
	b.text = t
	b.custom_minimum_size.y = 48
	b.pressed.connect(cb)
	parent.add_child(b)

func _connect(ip: String, id: String, port: int) -> void:
	net.device_name = _name.text.strip_edges()
	net.connect_to(ip.strip_edges(), id.strip_edges(), port)

func _on_hosts(hosts: Array) -> void:
	# Bangun ulang hanya bila daftar berubah, agar tap tidak batal
	var key := ""
	for h in hosts:
		key += "%s@%s;" % [h.pair_id, h.ip]
	if key == _shown:
		return
	_shown = key
	for c in _list.get_children():
		c.queue_free()
	for h in hosts:
		_button(_list, "%s  [%s]  %s" % [h.host, h.pair_id, h.ip], func():
			_id.text = h.pair_id
			_ip.text = h.ip
			_connect(h.ip, h.pair_id, h.port_ctrl))

func _on_state(s: String, detail: String) -> void:
	_status.text = s + ": " + detail
	_cancel.visible = s == "PAIRING_WAITING"
	var on := s == "CONNECTED"
	if hud.visible != on:
		hud.reset_controls()
		gyro.set_enabled(on and hud.gyro_on)
	hud.visible = on
	_pairing.visible = not on
	_bus("controller_state_changed", s)

func _control_frame() -> Dictionary:
	var l := hud.left.get_value()
	var stick := (hud.right.get_value() + gyro.get_tilt_pitch_roll()).clamp(-Vector2.ONE, Vector2.ONE)
	return {"throttle": hud.left.get_throttle(), "yaw": l.x, "roll": stick.x, "pitch": stick.y,
		"armed": hud.armed, "mode": hud.flight_mode}

# Hanya emit bila sinyalnya memang ada di EventBus
func _bus(sig: String, arg: Variant) -> void:
	var bus := get_node_or_null("/root/EventBus")
	if bus and bus.has_signal(sig):
		bus.emit_signal(sig, arg)

func _notification(what: int) -> void:
	# Aplikasi ke background: putus agar drone tidak terus menerima input lama
	if what == NOTIFICATION_APPLICATION_PAUSED and net.is_inside_tree():
		hud.set_armed(false)
		net.drop("Aplikasi di background")
