class_name TrustPromptUI
extends CanvasLayer
## Mandiri: mencari/membuat PCNetServer. Hanya tampil saat ada permintaan pairing.

signal decision_made(dev_id: String, accepted: bool, remember: bool)

const RETRY_MS := 5000

static var _active: TrustPromptUI = null

var server_ref: PCNetServer
var _current := ""
var _overlay: ColorRect
var _info: Label
var _remember: CheckBox
var _refresh := 0.0
var _retry_at := 0
var _prev_mouse := Input.MOUSE_MODE_VISIBLE


func _ready() -> void:
    layer = 100
    visible = false
    process_mode = Node.PROCESS_MODE_ALWAYS
    set_process(false)
    if OS.get_name() == "Android":
        return
    _claim()


## Instance kedua diam sampai instance aktif hilang.
func _claim() -> void:
    set_process(true)
    if is_instance_valid(_active) and _active != self:
        return
    _active = self
    if _overlay == null:
        _build_dialog()
    _ensure_server.call_deferred()


func _exit_tree() -> void:
    if not _current.is_empty():
        _close()
    if _active == self:
        _active = null


# Nama-nama yang dipanggil scene lama. Server primary dicari otomatis.
func set_server(_srv: Node) -> void:
    pass


func setup(_srv: Node) -> void:
    pass


func _ensure_server() -> void:
    if not is_inside_tree():
        return
    if not is_instance_valid(PCNetServer.primary):
        if Time.get_ticks_msec() < _retry_at:
            return
        var srv := PCNetServer.new()
        srv.name = "PCNetServerGlobal"
        get_tree().root.add_child(srv)
        if not srv.start_server():
            _retry_at = Time.get_ticks_msec() + RETRY_MS
            push_warning("TrustPromptUI: " + str(srv.get_status().server))
            srv.queue_free()
            return
        print("[TrustPromptUI] IP LAN PC: ", ", ".join(NetProtocol.get_best_lan_ips()))
    server_ref = PCNetServer.primary


func _process(delta: float) -> void:
    if _active != self:
        if not is_instance_valid(_active):
            _claim()
        return
    _refresh -= delta
    if _refresh > 0.0:
        return
    _refresh = 0.25
    if not is_instance_valid(server_ref) or not server_ref.is_running():
        _ensure_server()
    if not is_instance_valid(server_ref):
        if not _current.is_empty():
            _close()
        return
    _sync_dialog()


func _sync_dialog() -> void:
    var pending: Dictionary = server_ref.get_pending()
    if not _current.is_empty() and not pending.has(_current):
        _close()
    if _current.is_empty() and not pending.is_empty():
        _open(str(pending.keys()[0]), pending[pending.keys()[0]])


func _open(dev_id: String, req: Dictionary) -> void:
    _current = dev_id
    var note := "Pairing ID cocok"
    if not req.match:
        note = "PERINGATAN: Pairing ID TIDAK cocok.\nPercayai hanya jika ini HP Anda."
    _info.text = "Perangkat: %s\nIP: %s\n%s" % [req.name, req.ip, note]
    _remember.button_pressed = req.match
    _prev_mouse = Input.mouse_mode
    Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
    _overlay.mouse_filter = Control.MOUSE_FILTER_STOP
    _overlay.visible = true
    visible = true


func _close() -> void:
    _current = ""
    visible = false
    _overlay.visible = false
    _overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
    Input.mouse_mode = _prev_mouse


func _decide(accepted: bool) -> void:
    if _current.is_empty() or not is_instance_valid(server_ref):
        return
    var dev_id := _current
    var remember := _remember.button_pressed
    _close()
    if accepted:
        server_ref.approve_pending_device(dev_id, remember)
    else:
        server_ref.deny_pending_device(dev_id)
    decision_made.emit(dev_id, accepted, remember)


func _button(text: String, color: Color, accepted: bool) -> Button:
    var button := Button.new()
    button.text = text
    # Tanpa fokus: Space (emergency disarm) tidak boleh menekan tombol.
    button.focus_mode = Control.FOCUS_NONE
    button.custom_minimum_size = Vector2(0, 72)
    button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    button.add_theme_font_size_override("font_size", 26)
    var box := StyleBoxFlat.new()
    box.bg_color = color
    box.set_corner_radius_all(8)
    box.set_content_margin_all(10)
    button.add_theme_stylebox_override("normal", box)
    button.add_theme_stylebox_override("hover", box)
    button.add_theme_stylebox_override("pressed", box)
    button.pressed.connect(_decide.bind(accepted))
    return button


func _build_dialog() -> void:
    _overlay = ColorRect.new()
    _overlay.color = Color(0, 0, 0, 0.7)
    _overlay.visible = false
    _overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
    add_child(_overlay)
    _overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    var center := CenterContainer.new()
    center.mouse_filter = Control.MOUSE_FILTER_IGNORE
    _overlay.add_child(center)
    center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    var card := PanelContainer.new()
    card.custom_minimum_size = Vector2(560, 0)
    var panel := StyleBoxFlat.new()
    panel.bg_color = Color(0.11, 0.13, 0.17)
    panel.set_corner_radius_all(14)
    panel.set_content_margin_all(24)
    card.add_theme_stylebox_override("panel", panel)
    center.add_child(card)
    var column := VBoxContainer.new()
    column.add_theme_constant_override("separation", 16)
    card.add_child(column)
    var title := Label.new()
    title.text = "Permintaan Koneksi Remote Android"
    title.add_theme_font_size_override("font_size", 24)
    column.add_child(title)
    _info = Label.new()
    _info.add_theme_font_size_override("font_size", 18)
    column.add_child(_info)
    _remember = CheckBox.new()
    _remember.text = "Selalu percayai perangkat ini"
    _remember.focus_mode = Control.FOCUS_NONE
    column.add_child(_remember)
    var row := HBoxContainer.new()
    row.add_theme_constant_override("separation", 16)
    column.add_child(row)
    row.add_child(_button("TOLAK", Color(0.7, 0.18, 0.18), false))
    row.add_child(_button("PERCAYAI", Color(0.13, 0.55, 0.27), true))
