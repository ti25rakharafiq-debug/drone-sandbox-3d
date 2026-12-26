class_name TrustPromptUI
extends CanvasLayer
## Mandiri: mencari/membuat PCNetServer, menampilkan bar IP + popup persetujuan.

signal decision_made(dev_id: String, accepted: bool, remember: bool)

static var _active: TrustPromptUI = null

var server_ref: PCNetServer
var _current := ""
var _overlay: ColorRect
var _info: Label
var _remember: CheckBox
var _bar: PanelContainer
var _bar_label: Label
var _ip := ""
var _refresh := 0.0
var _prev_mouse := Input.MOUSE_MODE_VISIBLE


func _ready() -> void:
    layer = 100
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
    _build_bar()
    _build_dialog()
    _ensure_server.call_deferred()


func _exit_tree() -> void:
    if _active == self:
        _active = null


# Nama-nama yang dipanggil scene lama. Server primary dicari otomatis.
func set_server(_srv: Node) -> void:
    pass


func setup(_srv: Node) -> void:
    pass


func _ensure_server() -> void:
    if not is_instance_valid(PCNetServer.primary):
        var srv := PCNetServer.new()
        srv.name = "PCNetServerGlobal"
        get_tree().root.add_child(srv)
        if not srv.start_server():
            _bar_label.text = str(srv.get_status().server)
            srv.queue_free()
            return
    server_ref = PCNetServer.primary


func _process(delta: float) -> void:
    if _active != self:
        if not is_instance_valid(_active):
            _claim()
        return
    _refresh -= delta
    if _refresh > 0.0:
        return
    _refresh = 0.5
    if not is_instance_valid(server_ref) or not server_ref.is_running():
        _ensure_server()
    if not is_instance_valid(server_ref):
        return
    var st := server_ref.get_status()
    var ips: Array = st.local_ips
    _ip = str(ips[0]) if not ips.is_empty() else ""
    _bar_label.text = "IP: %s   ID: %s\n%s" % [
        ", ".join(PackedStringArray(ips)) if not ips.is_empty() else "tidak ada LAN",
        st.pair_id, st.server]
    _sync_dialog()


func _sync_dialog() -> void:
    var pending := server_ref.get_pending()
    if not _current.is_empty() and not pending.has(_current):
        _close()
    if _current.is_empty() and not pending.is_empty():
        _current = pending.keys()[0]
        var req: Dictionary = pending[_current]
        _info.text = "Perangkat: %s\nIP: %s\n%s" % [req.name, req.ip,
            "Pairing ID cocok" if req.match else "PERINGATAN: Pairing ID TIDAK cocok.\nPercayai hanya jika ini HP Anda."]
        _remember.button_pressed = req.match
        _prev_mouse = Input.mouse_mode
        Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
        _overlay.visible = true


func _close() -> void:
    _current = ""
    _overlay.visible = false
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


func _button(text: String, color: Color, action: Callable) -> Button:
    var button := Button.new()
    button.text = text
    # Tanpa fokus: Space (emergency disarm) tidak boleh menekan tombol.
    button.focus_mode = Control.FOCUS_NONE
    var box := StyleBoxFlat.new()
    box.bg_color = color
    box.set_corner_radius_all(8)
    box.set_content_margin_all(10)
    button.add_theme_stylebox_override("normal", box)
    button.pressed.connect(action)
    return button


func _build_bar() -> void:
    _bar = PanelContainer.new()
    add_child(_bar)
    _bar.set_anchors_preset(Control.PRESET_CENTER_TOP)
    _bar.grow_horizontal = Control.GROW_DIRECTION_BOTH
    var row := HBoxContainer.new()
    _bar.add_child(row)
    _bar_label = Label.new()
    _bar_label.text = "Menyalakan server..."
    row.add_child(_bar_label)
    row.add_child(_button("Salin IP", Color(0.2, 0.35, 0.55),
        func() -> void: DisplayServer.clipboard_set(_ip)))
    var auto := CheckBox.new()
    auto.text = "Auto-Accept"
    auto.focus_mode = Control.FOCUS_NONE
    auto.button_pressed = PCNetServer.auto_accept
    auto.toggled.connect(func(on: bool) -> void: PCNetServer.auto_accept = on)
    row.add_child(auto)


func _build_dialog() -> void:
    _overlay = ColorRect.new()
    _overlay.color = Color(0, 0, 0, 0.7)
    _overlay.visible = false
    add_child(_overlay)
    _overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    var center := CenterContainer.new()
    _overlay.add_child(center)
    center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    var card := PanelContainer.new()
    card.custom_minimum_size = Vector2(560, 0)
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
    for item in [["TOLAK", Color(0.7, 0.18, 0.18), false], ["PERCAYAI", Color(0.13, 0.55, 0.27), true]]:
        var b := _button(item[0], item[1], _decide.bind(item[2]))
        b.custom_minimum_size.y = 64
        b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        b.add_theme_font_size_override("font_size", 24)
        row.add_child(b)
