extends Node
## Titik masuk aplikasi. Memilih modul sesuai platform dan mode aktif.
## Modul dimuat dinamis sehingga repo tetap bisa di-build walau modul belum ada.

const MODULE_PATHS: Dictionary = {
	"android_controller": "res://scripts/android/android_app_main.gd",
	"workbench": "res://scripts/workbench/workbench_scene.gd",
	"flight": "res://scripts/flight/flight_world_main.gd",
}

const PC_NET_SERVER_PATH: String = "res://scripts/net/pc_net_server.gd"
const TRUST_UI_PATH: String = "res://scripts/net/trust_prompt_ui.gd"
const PROMPT_TIMEOUT_SEC: float = 60.0

var _trust_ui: Node = null
var _prompt_serial: int = 0
var _is_android_mode: bool = false
var _current_module: Node = null
var _loaded_mode: String = ""
var _fallback_layer: CanvasLayer = null


func _ready() -> void:
	_is_android_mode = _detect_android_mode()
	EventBus.mode_changed.connect(_on_mode_changed)
	var start_mode: String = GameState.MODE_ANDROID if _is_android_mode else GameState.active_mode
	if not _is_android_mode and start_mode == GameState.MODE_ANDROID:
		start_mode = GameState.MODE_WORKBENCH
	GameState.active_mode = start_mode
	if not _is_android_mode:
		_start_pc_server()
		_start_trust_ui()
	_load_mode.call_deferred(start_mode)


## force_android_ui sengaja tidak dicek: itu hanya uji UI di PC dan harus bisa kembali.
func _detect_android_mode() -> bool:
	if OS.has_feature("mobile"):
		return true
	var args: PackedStringArray = OS.get_cmdline_args() + OS.get_cmdline_user_args()
	return args.has("--android-mode")


## Server dibuat di Boot (bukan di modul) agar tetap satu dan hidup saat ganti mode.
func _start_pc_server() -> void:
	if not ResourceLoader.exists(PC_NET_SERVER_PATH):
		return
	var script: GDScript = load(PC_NET_SERVER_PATH) as GDScript
	if script == null or not script.can_instantiate():
		push_warning("Boot: PCNetServer gagal dimuat.")
		return
	if not is_instance_valid(script.get("primary")):
		var server: Node = script.new()
		server.name = "PCNetServerGlobal"
		add_child(server)
	var auto: Variant = script.get("auto_accept")
	if auto is bool:
		GameState.auto_accept_pairing = auto


## TrustPromptUI hanya terlihat saat ada permintaan pairing, agar tidak menindih HUD.
func _start_trust_ui() -> void:
	if not ResourceLoader.exists(TRUST_UI_PATH):
		return
	var script: GDScript = load(TRUST_UI_PATH) as GDScript
	if script == null or not script.can_instantiate():
		push_warning("Boot: TrustPromptUI gagal dimuat.")
		return
	_trust_ui = script.new()
	_trust_ui.name = "TrustPromptUI"
	add_child(_trust_ui)
	_set_prompt_visible(false)
	EventBus.pairing_requested.connect(func(_info: Dictionary) -> void: _show_prompt())
	EventBus.pairing_request_received.connect(
		func(_id: String, _name: String, _ip: String, _port: int) -> void: _show_prompt())
	EventBus.pairing_status_changed.connect(
		func(_on: bool, _name: String, _ip: String) -> void: _set_prompt_visible(false))


func _show_prompt() -> void:
	_set_prompt_visible(true)
	_hook_prompt_buttons.call_deferred(_trust_ui)
	var serial: int = _prompt_serial
	get_tree().create_timer(PROMPT_TIMEOUT_SEC).timeout.connect(func() -> void:
		if serial == _prompt_serial:
			_set_prompt_visible(false))


## Tombol Terima/Tolak menutup prompt, walau server tidak mengirim status apa pun.
func _hook_prompt_buttons(node: Node) -> void:
	if not is_instance_valid(node):
		return
	if node is Button and not node is CheckBox and not node is CheckButton:
		if not node.pressed.is_connected(_on_prompt_button):
			node.pressed.connect(_on_prompt_button, CONNECT_DEFERRED)
	for child: Node in node.get_children():
		_hook_prompt_buttons(child)


func _on_prompt_button() -> void:
	_set_prompt_visible(false)


func _set_prompt_visible(shown: bool) -> void:
	_prompt_serial += 1
	if is_instance_valid(_trust_ui) and "visible" in _trust_ui:
		_trust_ui.set("visible", shown)


func _on_mode_changed(new_mode: String) -> void:
	if not MODULE_PATHS.has(new_mode):
		push_warning("Boot: mode tidak dikenal '%s'" % new_mode)
		return
	# Perangkat controller hanya menjalankan UI controller.
	if _is_android_mode and new_mode != GameState.MODE_ANDROID:
		return
	# Ditunda agar modul pengirim signal tidak dihapus di tengah pemanggilan.
	_load_mode.call_deferred(new_mode)


func _load_mode(mode: String) -> void:
	if mode == _loaded_mode:
		return
	_clear_current()
	_loaded_mode = mode
	get_tree().paused = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	var path: String = MODULE_PATHS[mode]
	if not ResourceLoader.exists(path):
		_show_fallback(mode, "Modul belum di-push ke repo.")
		return
	var script: GDScript = load(path) as GDScript
	if script == null or not script.can_instantiate():
		_show_fallback(mode, "Modul gagal dimuat (cek error parse di log).")
		return
	var instance: Variant = script.new()
	if not instance is Node:
		if instance is Object and not instance is RefCounted:
			instance.free()
		_show_fallback(mode, "Script modul harus extends Node atau turunannya.")
		return
	_current_module = instance
	_current_module.name = mode.to_pascal_case()
	add_child(_current_module)


func _clear_current() -> void:
	if is_instance_valid(_current_module):
		remove_child(_current_module)
		_current_module.queue_free()
	_current_module = null
	if is_instance_valid(_fallback_layer):
		remove_child(_fallback_layer)
		_fallback_layer.queue_free()
	_fallback_layer = null


func _show_fallback(mode: String, reason: String) -> void:
	push_warning("Boot: %s (%s)" % [reason, MODULE_PATHS[mode]])
	_fallback_layer = CanvasLayer.new()
	_fallback_layer.name = "Fallback"
	add_child(_fallback_layer)

	var background := ColorRect.new()
	background.color = Color(0.067, 0.094, 0.153)
	background.set_anchors_preset(Control.PRESET_FULL_RECT)
	_fallback_layer.add_child(background)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side: String in ["margin_left", "margin_top", "margin_right", "margin_bottom"]:
		margin.add_theme_constant_override(side, 32)
	_fallback_layer.add_child(margin)

	var scroll := ScrollContainer.new()
	margin.add_child(scroll)

	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 10)
	scroll.add_child(box)

	_add_label(box, "Drone Sandbox 3D: Diagnostik", 32)
	_add_label(box, "Mode diminta: %s" % mode, 20)
	_add_label(box, reason, 20)
	_add_label(box, "Status modul:", 20)
	for key: String in MODULE_PATHS.keys():
		var status: String = "ADA" if ResourceLoader.exists(MODULE_PATHS[key]) else "BELUM ADA"
		_add_label(box, "[%s]  %s" % [status, MODULE_PATHS[key]], 16)
	_add_label(box, "Godot %s | OS %s | ID pairing %s" % [
		Engine.get_version_info()["string"], OS.get_name(), GameState.session_pair_code], 16)

	if not _is_android_mode:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 12)
		box.add_child(row)
		_add_mode_button(row, "Coba Workbench", GameState.MODE_WORKBENCH)
		_add_mode_button(row, "Coba Flight", GameState.MODE_FLIGHT)


func _add_label(parent: Control, text: String, font_size: int) -> void:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size", font_size)
	parent.add_child(label)


func _add_mode_button(parent: Control, text: String, mode: String) -> void:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(200, 48)
	button.pressed.connect(func() -> void: GameState.set_mode(mode))
	parent.add_child(button)
