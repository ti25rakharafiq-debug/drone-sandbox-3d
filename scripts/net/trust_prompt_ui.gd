class_name TrustPromptUI
extends CanvasLayer

signal decision_made(dev_id: String, accepted: bool, remember: bool)

var server_ref: Node
var _queue: Array[Dictionary] = []
var _current: Dictionary = {}
var _overlay: ColorRect
var _info: Label
var _remember: CheckBox
var _toast: PanelContainer
var _toast_label: Label
var _toast_tween: Tween
var _prev_mouse := Input.MOUSE_MODE_VISIBLE


func _ready() -> void:
    layer = 50
    process_mode = Node.PROCESS_MODE_ALWAYS
    _build_dialog()
    _build_toast()
    EventBus.pairing_request_received.connect(_on_request)


func set_server(srv: Node) -> void:
    server_ref = srv
    if srv.has_signal("client_connected") and not srv.is_connected("client_connected", _on_connected):
        srv.connect("client_connected", _on_connected)
        srv.connect("client_disconnected", _on_disconnected)
        srv.connect("pending_cancelled", _on_cancelled)


func show_toast(text: String) -> void:
    _toast_label.text = text
    _toast.visible = true
    _toast.modulate.a = 1.0
    if _toast_tween != null:
        _toast_tween.kill()
    _toast_tween = create_tween()
    _toast_tween.tween_interval(2.5)
    _toast_tween.tween_property(_toast, "modulate:a", 0.0, 0.5)
    _toast_tween.tween_callback(_toast.hide)


func _on_request(dev_id: String, dev_name: String, ip: String, _tel_port: int) -> void:
    if _current.get("id", "") == dev_id:
        return
    for item in _queue:
        if item.id == dev_id:
            return
    _queue.append({"id": dev_id, "name": dev_name, "ip": ip})
    _show_next()


func _show_next() -> void:
    if not _current.is_empty() or _queue.is_empty():
        return
    _current = _queue.pop_front()
    _info.text = "Nama Perangkat: %s\nAlamat IP: %s\nID Cocok!" % [_current.name, _current.ip]
    _remember.button_pressed = true
    if not _overlay.visible:
        _prev_mouse = Input.mouse_mode
    Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
    _overlay.visible = true


func _close_current() -> void:
    _current = {}
    if _queue.is_empty():
        _overlay.visible = false
        Input.mouse_mode = _prev_mouse
    else:
        _show_next()


func _decide(accepted: bool) -> void:
    if _current.is_empty():
        return
    var dev_id: String = _current.id
    var remember := _remember.button_pressed
    _close_current()
    if server_ref != null and is_instance_valid(server_ref):
        if accepted:
            server_ref.approve_pending_device(dev_id, remember)
        else:
            server_ref.deny_pending_device(dev_id)
    decision_made.emit(dev_id, accepted, remember)


func _on_cancelled(dev_id: String) -> void:
    _queue = _queue.filter(func(item: Dictionary) -> bool: return item.id != dev_id)
    if _current.get("id", "") == dev_id:
        _close_current()


func _on_connected(dev_name: String, ip: String) -> void:
    show_toast("Terhubung: %s (%s)" % [dev_name, ip])


func _on_disconnected(reason: String) -> void:
    show_toast("Remote terputus (%s)" % reason)


func _style(color: Color) -> StyleBoxFlat:
    var box := StyleBoxFlat.new()
    box.bg_color = color
    box.set_corner_radius_all(10)
    box.set_content_margin_all(14)
    return box


func _button(text: String, color: Color, accepted: bool) -> Button:
    var button := Button.new()
    button.text = text
    # Tanpa fokus: Space (emergency disarm) tidak boleh menekan tombol.
    button.focus_mode = Control.FOCUS_NONE
    button.add_theme_stylebox_override("normal", _style(color))
    button.add_theme_stylebox_override("hover", _style(color.lightened(0.15)))
    button.add_theme_stylebox_override("pressed", _style(color.darkened(0.2)))
    button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    button.pressed.connect(_decide.bind(accepted))
    return button


func _build_dialog() -> void:
    _overlay = ColorRect.new()
    _overlay.color = Color(0, 0, 0, 0.6)
    _overlay.visible = false
    add_child(_overlay)
    _overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

    var center := CenterContainer.new()
    _overlay.add_child(center)
    center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

    var card := PanelContainer.new()
    card.custom_minimum_size = Vector2(460, 0)
    card.add_theme_stylebox_override("panel", _style(Color(0.11, 0.13, 0.17)))
    center.add_child(card)

    var column := VBoxContainer.new()
    column.add_theme_constant_override("separation", 14)
    card.add_child(column)

    var title := Label.new()
    title.text = "Permintaan Koneksi Remote Android"
    title.add_theme_font_size_override("font_size", 22)
    column.add_child(title)

    _info = Label.new()
    column.add_child(_info)

    _remember = CheckBox.new()
    _remember.text = "Selalu percayai perangkat ini"
    _remember.focus_mode = Control.FOCUS_NONE
    column.add_child(_remember)

    var row := HBoxContainer.new()
    row.add_theme_constant_override("separation", 12)
    column.add_child(row)
    row.add_child(_button("TOLAK", Color(0.7, 0.18, 0.18), false))
    row.add_child(_button("PERCAYAI PERANGKAT INI", Color(0.13, 0.55, 0.27), true))


func _build_toast() -> void:
    _toast = PanelContainer.new()
    _toast.add_theme_stylebox_override("panel", _style(Color(0.11, 0.13, 0.17, 0.95)))
    _toast.mouse_filter = Control.MOUSE_FILTER_IGNORE
    _toast.visible = false
    add_child(_toast)
    _toast.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
    _toast.position = Vector2(16, 16)
    _toast_label = Label.new()
    _toast.add_child(_toast_label)
