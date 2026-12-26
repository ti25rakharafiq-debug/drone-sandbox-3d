class_name WorkbenchHUD
extends Control

signal part_changed(slot: String, part_id: String)
signal slot_focused(slot: String)
signal preset_chosen(cfg: Dictionary)
signal tuning_updated(tuning: Dictionary)
signal wiring_updated(wiring: Dictionary)
signal battery_offset_changed(offset: Vector3)
signal launch_flight_requested(spawn_zone: String)
signal explode_toggled(enabled: bool)
signal test_spin_toggled(enabled: bool)
signal save_blueprint_requested(bp_name: String)
signal load_blueprint_requested(file_name: String)
signal delete_blueprint_requested(file_name: String)
signal android_preview_requested()

const UI := preload("res://scripts/ui/preset_browser_ui.gd")
const Tuning := preload("res://scripts/ui/tuning_panel_ui.gd")
const PARTS_PATH := "res://scripts/data/parts_catalog.gd"
const WIRING_PATH := "res://scripts/workbench/wiring_editor_ui.gd"
const SLOTS := ["frame", "motor", "propeller", "esc", "fc", "battery", "camera", "vtx", "receiver", "payload"]
const ZONES := {"Kota Ramai": "kota_ramai", "Hutan & Gunung": "hutan_gunung", "Base Militer & Tank": "base_militer", "Danau": "danau"}

var _cfg := {}
var _default_cfg := {}
var _pair: Label
var _status: Label
var _zone: OptionButton
var _slot: OptionButton
var _parts: VBoxContainer
var _tuning: Tuning
var _wiring: Control
var _spec: Label
var _issues: VBoxContainer
var _files: ItemList
var _offsets: Array[SpinBox] = []

func _ready() -> void:
    theme = UI.make_theme()
    set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    mouse_filter = Control.MOUSE_FILTER_IGNORE
    _build_top()
    _build_left()
    _build_right()
    var gs := get_node_or_null("/root/GameState")
    var code: Variant = gs.get("session_pair_code") if gs else null
    set_android_status(false, "", str(code) if code != null else "")

func _panel(l: float, t: float, r: float, b: float, al: float, at: float, ar: float, ab: float) -> PanelContainer:
    var p := PanelContainer.new()
    add_child(p)
    p.anchor_left = al
    p.anchor_top = at
    p.anchor_right = ar
    p.anchor_bottom = ab
    p.offset_left = l
    p.offset_top = t
    p.offset_right = r
    p.offset_bottom = b
    return p

func _build_top() -> void:
    var row := HBoxContainer.new()
    row.add_theme_constant_override("separation", 14)
    _panel(0, 0, 0, 52, 0, 0, 1, 0).add_child(row)
    var title := Label.new()
    title.text = "DRONE SANDBOX 3D • FREE"
    row.add_child(title)
    _pair = Label.new()
    row.add_child(_pair)
    _status = Label.new()
    _status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    _status.clip_text = true
    row.add_child(_status)
    _zone = OptionButton.new()
    for z in ZONES:
        _zone.add_item(z)
    row.add_child(_zone)
    var go := UI.button("TERBANG SEKARANG", func(): launch_flight_requested.emit(ZONES[_zone.get_item_text(_zone.selected)]))
    go.add_theme_stylebox_override("normal", UI.box(Color("17863b")))
    go.add_theme_stylebox_override("hover", UI.box(Color("1fa34a")))
    row.add_child(go)

func _build_left() -> void:
    var tabs := TabContainer.new()
    tabs.clip_tabs = true
    tabs.add_theme_font_size_override("font_size", 12)
    _panel(8, 60, 388, -8, 0, 0, 0, 1).add_child(tabs)

    var build := VBoxContainer.new()
    build.name = "Rakit Part"
    tabs.add_child(build)
    _slot = OptionButton.new()
    for s in SLOTS:
        _slot.add_item(s.capitalize())
    _slot.item_selected.connect(func(i: int):
        _show_parts()
        slot_focused.emit(SLOTS[i]))
    build.add_child(_slot)
    _parts = UI.scroll_box(build)
    _show_parts()

    var presets := UI.new()
    presets.name = "Siap Pakai"
    presets.preset_selected.connect(func(c): preset_chosen.emit(c))
    tabs.add_child(presets)

    _add_wiring(tabs)

    _tuning = Tuning.new()
    _tuning.name = "Tuning PID"
    _tuning.tuning_changed.connect(func(t):
        _cfg["tuning"] = t
        tuning_updated.emit(t))
    tabs.add_child(_tuning)

    var bp := VBoxContainer.new()
    bp.name = "Blueprint"
    tabs.add_child(bp)
    var title := LineEdit.new()
    title.placeholder_text = "Nama blueprint"
    bp.add_child(title)
    bp.add_child(UI.button("Simpan", func():
        if not title.text.strip_edges().is_empty():
            save_blueprint_requested.emit(title.text.strip_edges())))
    _files = ItemList.new()
    _files.size_flags_vertical = Control.SIZE_EXPAND_FILL
    bp.add_child(_files)
    bp.add_child(UI.button("Muat", func():
        if _files.is_anything_selected():
            load_blueprint_requested.emit(_selected_file())))
    var del := Button.new()
    del.text = "Hapus"
    del.pressed.connect(_delete_blueprint.bind(del))
    _files.item_selected.connect(func(_i): del.text = "Hapus")
    bp.add_child(del)
    bp.add_child(UI.button("Copy JSON", _copy_json))
    bp.add_child(UI.button("Import JSON dari clipboard", _import_json))

func _add_wiring(tabs: TabContainer) -> void:
    if ResourceLoader.exists(WIRING_PATH):
        var node: Variant = load(WIRING_PATH).new()
        if node is Control:
            _wiring = node
    if _wiring == null:
        _wiring = UI.label("Editor wiring belum tersedia.")
    for sig in _wiring.get_signal_list():
        if sig.name in ["wiring_changed", "wiring_updated"] and sig.args.size() == 1:
            _wiring.connect(sig.name, func(w):
                _cfg["wiring"] = w
                wiring_updated.emit(w))
    _wiring.name = "Wiring"
    tabs.add_child(_wiring)

func _parts_for(slot: String) -> Array:
    var data: Variant = UI.read_data(PARTS_PATH, ["get_all_parts", "get_parts", "get_all"], ["PARTS", "CATALOG"])
    if data is Dictionary:
        for key in [slot, slot + "s"]:
            if data.has(key):
                return UI.to_list(data[key])
    return UI.to_list(data).filter(func(p): return str(p.get("slot", p.get("category", p.get("type", "")))).to_lower() == slot)

func _show_parts() -> void:
    for c in _parts.get_children():
        c.queue_free()
    var slot: String = SLOTS[_slot.selected]
    var current := str(_cfg.get("parts", _cfg).get(slot, ""))
    for p in _parts_for(slot):
        var id := str(p.get("id", ""))
        var lines := PackedStringArray([("✓ " if id == current else "") + str(p.get("name", id))])
        for k in p:
            if not k in ["id", "name", "slot", "category", "type"] and not (p[k] is Dictionary or p[k] is Array):
                lines.append("%s: %s" % [str(k).replace("_", " "), p[k]])
        var b := UI.button("\n".join(lines), func():
            slot_focused.emit(slot)
            part_changed.emit(slot, id))
        b.alignment = HORIZONTAL_ALIGNMENT_LEFT
        b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
        _parts.add_child(b)
    if _parts.get_child_count() == 0:
        _parts.add_child(UI.label("Belum ada part untuk slot ini di parts_catalog.gd."))

func _build_right() -> void:
    var holder := VBoxContainer.new()
    _panel(-278, 60, -8, -8, 1, 0, 1, 1).add_child(holder)
    var v := UI.scroll_box(holder)
    v.add_child(UI.label("Live spec", Color("ffb020")))
    _spec = UI.label("Belum ada data.")
    v.add_child(_spec)
    _issues = VBoxContainer.new()
    v.add_child(_issues)
    for axis in ["X", "Y", "Z"]:
        var s := SpinBox.new()
        s.prefix = "Battery Offset " + axis
        s.min_value = -10
        s.max_value = 10
        s.step = 0.1
        s.suffix = "cm"
        s.value_changed.connect(func(_x):
            var o := Vector3(_offsets[0].value, _offsets[1].value, _offsets[2].value) / 100.0
            _cfg["battery_offset"] = o
            battery_offset_changed.emit(o))
        v.add_child(s)
        _offsets.append(s)
    for item in [["Explode View", explode_toggled], ["Test Motor Spin", test_spin_toggled]]:
        var c := CheckButton.new()
        c.text = item[0]
        var sig: Signal = item[1]
        c.toggled.connect(func(on: bool): sig.emit(on))
        v.add_child(c)
    v.add_child(UI.button("Reset Default", func():
        if not _default_cfg.is_empty():
            preset_chosen.emit(_default_cfg.duplicate(true))))
    v.add_child(UI.button("Test UI Android", func(): android_preview_requested.emit()))

func _first(d: Dictionary, keys: Array) -> String:
    for k in keys:
        if d.has(k):
            return str(snappedf(d[k], 0.01)) if d[k] is float else str(d[k])
    return "-"

func bind_config(cfg: Dictionary, validation_report: Dictionary) -> void:
    _cfg = cfg.duplicate(true)
    if _default_cfg.is_empty():
        _default_cfg = cfg.duplicate(true)
    if _spec == null:
        return
    _show_parts()
    _tuning.load_tuning(_cfg.get("tuning", {}))
    if _wiring.has_method("load_wiring"):
        _wiring.call("load_wiring", _cfg.get("wiring", {}))
    var o: Variant = _cfg.get("battery_offset", Vector3.ZERO)
    if o is Array and o.size() == 3:
        o = Vector3(o[0], o[1], o[2])
    if o is Vector3:
        for i in 3:
            _offsets[i].set_value_no_signal(o[i] * 100.0)
    var r: Dictionary = validation_report.get("stats", validation_report)
    var rows := [
        ["Berat total (g)", ["total_weight_g", "weight_g", "mass_g"]],
        ["Thrust maks (N)", ["max_thrust_n", "thrust_n"]],
        ["Thrust maks (kgf)", ["max_thrust_kgf", "thrust_kgf"]],
        ["TWR (x:1)", ["twr"]],
        ["Waktu terbang (menit)", ["flight_time_min"]],
        ["Tegangan nominal (V)", ["nominal_voltage", "voltage"]],
        ["Dimensi", ["dimensions", "size_mm"]],
        ["Skor stabilitas", ["stability_score", "stability"]]]
    var text := PackedStringArray()
    for row in rows:
        text.append("%s: %s" % [row[0], _first(r, row[1])])
    _spec.text = "\n".join(text)
    for c in _issues.get_children():
        c.queue_free()
    for kind in [["errors", "ff5a5a"], ["warnings", "facc15"]]:
        for e in validation_report.get(kind[0], []):
            var msg := str(e.get("message", e)) if e is Dictionary else str(e)
            _issues.add_child(UI.label("• " + msg, Color(kind[1])))

func set_android_status(connected: bool, label: String, pair_code: String) -> void:
    if _status == null:
        return
    _pair.text = "Pairing ID PC: " + (pair_code if pair_code else "------")
    _status.text = "● " + ("Terhubung " + label if connected else "Android belum terhubung")
    _status.add_theme_color_override("font_color", Color("4ade80") if connected else Color("ff5a5a"))

func set_blueprint_list(files: Array) -> void:
    if _files == null:
        return
    _files.clear()
    for f in files:
        _files.add_item(str(f))

func _selected_file() -> String:
    return _files.get_item_text(_files.get_selected_items()[0])

func _delete_blueprint(btn: Button) -> void:
    if not _files.is_anything_selected():
        return
    if btn.text == "Hapus":
        btn.text = "Tekan lagi untuk hapus"
        return
    btn.text = "Hapus"
    var file := _selected_file()
    if delete_blueprint_requested.get_connections().is_empty():
        var path := "user://blueprints/" + file.get_file()
        if not FileAccess.file_exists(path) or DirAccess.remove_absolute(path) != OK:
            push_warning("Gagal menghapus " + path)
            return
        _files.remove_item(_files.get_selected_items()[0])
    else:
        delete_blueprint_requested.emit(file)

func _copy_json() -> void:
    var out := _cfg.duplicate(true)
    if out.get("battery_offset") is Vector3:
        var o: Vector3 = out.battery_offset
        out["battery_offset"] = [o.x, o.y, o.z]
    DisplayServer.clipboard_set(JSON.stringify(out, "  "))

func _import_json() -> void:
    var data: Variant = JSON.parse_string(DisplayServer.clipboard_get())
    if data is Dictionary:
        preset_chosen.emit(data)
    else:
        push_warning("Clipboard bukan JSON blueprint yang valid")
