class_name WorkbenchHUD
extends Control
## Satu-satunya UI workbench. Hanya tampilan + signal; logika ada di WorkbenchScene.

signal part_changed(slot: String, part_id: String)
signal slot_focused(slot: String)
signal preset_chosen(cfg: Dictionary)
signal tuning_updated(tuning: Dictionary)
signal wiring_updated(wiring: Dictionary)
signal battery_offset_changed(offset: Vector3)
signal battery_offset_committed()
signal launch_flight_requested(spawn_zone: String)
signal explode_toggled(enabled: bool)
signal test_spin_toggled(enabled: bool)
signal save_blueprint_requested(bp_name: String)
signal load_blueprint_requested(file_name: String)
signal delete_blueprint_requested(file_name: String)
signal copy_json_requested()
signal import_json_requested()
signal auto_accept_toggled(enabled: bool)
signal android_preview_requested()

const UI := preload("res://scripts/ui/preset_browser_ui.gd")
const Tuning := preload("res://scripts/ui/tuning_panel_ui.gd")
const Wiring := preload("res://scripts/workbench/wiring_editor_ui.gd")
const SLOTS := ["frame", "motor", "propeller", "esc", "fc", "battery", "camera", "vtx", "receiver", "payload"]
const ZONES := [["city", "Kota Ramai"], ["forest", "Hutan & Gunung"], ["military", "Base Militer & Tank"], ["lake", "Danau & Sungai"], ["desert", "Gurun & Bukit Pasir"]]
const COLOR_ONLINE := Color("4ade80")
const COLOR_OFFLINE := Color("fbbf24")

var _cfg: Dictionary = {}
var _default_cfg: Dictionary = {}
var _pair: Label
var _status: Label
var _ips: OptionButton
var _auto_accept: CheckButton
var _zone: OptionButton
var _slot: OptionButton
var _parts: VBoxContainer
var _tuning: Tuning
var _wiring: Wiring
var _spec: Label
var _verdict: Label
var _issues: VBoxContainer
var _toast: Label
var _files: ItemList
var _offsets: Array[HSlider] = []
var _offset_labels: Array[Label] = []
var _status_key: String = ""
var _toast_token: int = 0

func _ready() -> void:
    theme = UI.make_theme()
    set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    mouse_filter = Control.MOUSE_FILTER_IGNORE
    var root := VBoxContainer.new()
    root.mouse_filter = Control.MOUSE_FILTER_IGNORE
    add_child(root)
    root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 8)
    _build_top(root)
    var body := HBoxContainer.new()
    body.mouse_filter = Control.MOUSE_FILTER_IGNORE
    body.size_flags_vertical = Control.SIZE_EXPAND_FILL
    root.add_child(body)
    _build_left(body)
    var middle := VBoxContainer.new()
    middle.mouse_filter = Control.MOUSE_FILTER_IGNORE
    middle.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    middle.alignment = BoxContainer.ALIGNMENT_END
    body.add_child(middle)
    _toast = UI.label("", Color("ffd166"))
    _toast.mouse_filter = Control.MOUSE_FILTER_IGNORE
    _toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    middle.add_child(_toast)
    _build_right(body)

func _build_top(root: VBoxContainer) -> void:
    var panel := PanelContainer.new()
    root.add_child(panel)
    var rows := VBoxContainer.new()
    rows.add_theme_constant_override("separation", 6)
    panel.add_child(rows)
    var first := HBoxContainer.new()
    first.add_theme_constant_override("separation", 16)
    rows.add_child(first)
    var title := Label.new()
    title.text = "DRONE SANDBOX 3D"
    title.add_theme_font_size_override("font_size", 18)
    first.add_child(title)
    _pair = Label.new()
    _pair.text = "ID PC: ------"
    _pair.add_theme_font_size_override("font_size", 28)
    _pair.add_theme_color_override("font_color", Color("ffd166"))
    first.add_child(_pair)
    var gap := Control.new()
    gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    first.add_child(gap)
    _zone = OptionButton.new()
    _zone.custom_minimum_size = Vector2(210, 44)
    for z in ZONES:
        _zone.add_item(z[1])
    first.add_child(_zone)
    var go := UI.button("TERBANG SEKARANG", _on_launch_pressed)
    go.custom_minimum_size = Vector2(230, 44)
    go.add_theme_font_size_override("font_size", 17)
    go.add_theme_stylebox_override("normal", UI.box(Color("17863b")))
    go.add_theme_stylebox_override("hover", UI.box(Color("1fa34a")))
    first.add_child(go)

    var second := HBoxContainer.new()
    second.add_theme_constant_override("separation", 12)
    rows.add_child(second)
    var ip_label := Label.new()
    ip_label.text = "IP LAN PC:"
    second.add_child(ip_label)
    _ips = OptionButton.new()
    _ips.custom_minimum_size = Vector2(170, 32)
    second.add_child(_ips)
    second.add_child(UI.button("Salin IP", func():
        if _ips.item_count > 0 and _ips.selected >= 0:
            DisplayServer.clipboard_set(_ips.get_item_text(_ips.selected))
            show_message("IP disalin")))
    _status = Label.new()
    _status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    _status.custom_minimum_size = Vector2(260, 0)
    _status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    _status.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
    _status.clip_text = true
    _status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
    _status.mouse_filter = Control.MOUSE_FILTER_STOP
    second.add_child(_status)
    _auto_accept = CheckButton.new()
    _auto_accept.text = "Auto-Accept ID Cocok"
    _auto_accept.focus_mode = Control.FOCUS_NONE
    _auto_accept.set_pressed_no_signal(true)
    _auto_accept.toggled.connect(func(on: bool): auto_accept_toggled.emit(on))
    second.add_child(_auto_accept)
    set_android_status(false, "", "")

func _on_launch_pressed() -> void:
    if _zone.selected >= 0 and _zone.selected < ZONES.size():
        var zone_id := str(ZONES[_zone.selected][0])
        show_message("Memuat zona: " + str(ZONES[_zone.selected][1]) + "...")
        launch_flight_requested.emit(zone_id)
    else:
        show_message("Pilih zona dulu")

func _build_left(body: HBoxContainer) -> void:
    var panel := PanelContainer.new()
    panel.custom_minimum_size = Vector2(360, 0)
    body.add_child(panel)
    var tabs := TabContainer.new()
    tabs.clip_tabs = true
    tabs.add_theme_font_size_override("font_size", 12)
    panel.add_child(tabs)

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

    var presets := UI.new()
    presets.name = "Siap Pakai"
    presets.preset_selected.connect(func(c: Dictionary): preset_chosen.emit(c))
    tabs.add_child(presets)

    _wiring = Wiring.new()
    _wiring.embedded = true
    _wiring.name = "Wiring"
    _wiring.wiring_changed.connect(func(w: Dictionary):
        _cfg["wiring"] = w
        wiring_updated.emit(w))
    tabs.add_child(_wiring)

    _tuning = Tuning.new()
    _tuning.name = "Tuning PID"
    _tuning.tuning_changed.connect(func(t: Dictionary):
        _cfg["tuning"] = t
        tuning_updated.emit(t))
    tabs.add_child(_tuning)

    var bp := VBoxContainer.new()
    bp.name = "Blueprint"
    tabs.add_child(bp)
    var bp_name := LineEdit.new()
    bp_name.placeholder_text = "Nama blueprint"
    bp.add_child(bp_name)
    bp.add_child(UI.button("Simpan", func():
        var text := bp_name.text.strip_edges()
        if text.is_empty():
            show_message("Isi nama blueprint dulu")
        else:
            save_blueprint_requested.emit(text)))
    _files = ItemList.new()
    _files.size_flags_vertical = Control.SIZE_EXPAND_FILL
    bp.add_child(_files)
    bp.add_child(UI.button("Muat", func():
        if _files.is_anything_selected():
            load_blueprint_requested.emit(_selected_file())))
    var del := Button.new()
    del.text = "Hapus"
    del.pressed.connect(_on_delete_pressed.bind(del))
    _files.item_selected.connect(func(_i: int): del.text = "Hapus")
    bp.add_child(del)
    bp.add_child(UI.button("Copy JSON", func(): copy_json_requested.emit()))
    bp.add_child(UI.button("Import JSON dari clipboard", func(): import_json_requested.emit()))

func _build_right(body: HBoxContainer) -> void:
    var panel := PanelContainer.new()
    panel.custom_minimum_size = Vector2(290, 0)
    body.add_child(panel)
    var v := UI.scroll_box(panel)
    v.add_child(UI.label("LIVE SPEC", Color("ffb020")))
    _verdict = UI.label("")
    v.add_child(_verdict)
    _spec = UI.label("Belum ada data.")
    v.add_child(_spec)
    _issues = VBoxContainer.new()
    v.add_child(_issues)
    v.add_child(UI.label("BATTERY OFFSET", Color("ffb020")))
    for axis in ["X", "Y", "Z"]:
        var l := UI.label("%s: 0.0 cm" % axis)
        v.add_child(l)
        var s := HSlider.new()
        s.min_value = -10.0
        s.max_value = 10.0
        s.step = 0.2
        s.scrollable = false
        s.value_changed.connect(func(_x: float):
            _update_offset_labels()
            var o := Vector3(_offsets[0].value, _offsets[1].value, _offsets[2].value) / 100.0
            _cfg["battery_offset"] = [o.x, o.y, o.z]
            battery_offset_changed.emit(o))
        s.drag_ended.connect(func(_changed: bool): battery_offset_committed.emit())
        v.add_child(s)
        _offsets.append(s)
        _offset_labels.append(l)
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

func _update_offset_labels() -> void:
    for i in 3:
        _offset_labels[i].text = "%s: %+.1f cm" % [["X", "Y", "Z"][i], _offsets[i].value]

func set_default_config(cfg: Dictionary) -> void:
    _default_cfg = cfg.duplicate(true)

## Muat ulang seluruh panel dari config (dipakai saat part/preset/blueprint berganti).
func bind_config(cfg: Dictionary, report: Dictionary) -> void:
    _cfg = cfg.duplicate(true)
    _show_parts()
    _tuning.load_tuning(_cfg.get("tuning", {}))
    _wiring.set_config(_cfg)
    var raw: Variant = _cfg.get("battery_offset", [0.0, 0.0, 0.0])
    var o: Array = [0.0, 0.0, 0.0]
    if raw is Vector3:
        o = [raw.x, raw.y, raw.z]
    elif raw is Array and raw.size() >= 3:
        o = raw
    for i in 3:
        _offsets[i].set_value_no_signal(float(o[i]) * 100.0)
    _update_offset_labels()
    set_report(report)

## Hanya perbarui live spec, tanpa mengganggu slider yang sedang digeser.
func set_report(report: Dictionary) -> void:
    var st: Dictionary = report.get("stats", report.get("metrics", {}))
    var ok := bool(report.get("can_fly", false))
    _verdict.text = "SIAP TERBANG" if ok else "BELUM LAYAK TERBANG"
    _verdict.add_theme_color_override("font_color", Color("4ade80") if ok else Color("ff5a5a"))
    var rows := [
        ["Berat total", ["total_weight_g", "mass_g"], "g"],
        ["Thrust maks", ["max_thrust_n"], "N"],
        ["Thrust maks", ["max_thrust_kgf"], "kgf"],
        ["TWR", ["twr"], ": 1"],
        ["Estimasi terbang", ["flight_time_min"], "menit"],
        ["Voltase", ["nominal_voltage"], "V"],
        ["Dimensi (mm)", ["dimensions_mm", "dimensions"], ""],
        ["Arus maks", ["max_current_a"], "A"]]
    var text := PackedStringArray()
    for row in rows:
        text.append("%s: %s %s" % [row[0], _first(st, row[1]), row[2]])
    var score: float = float(report.get("stability_score", report.get("score_stability", st.get("stability_score", 0.0))))
    text.append("Skor stabilitas: %.0f / 100" % score)
    _spec.text = "\n".join(text)
    for c in _issues.get_children():
        _issues.remove_child(c)
        c.queue_free()
    for kind in [["errors", "ff5a5a"], ["warnings", "facc15"]]:
        for e in report.get(kind[0], []):
            _issues.add_child(UI.label("• " + str(e), Color(str(kind[1]))))

func _first(d: Dictionary, keys: Array) -> String:
    for k in keys:
        if d.has(k):
            return str(snappedf(d[k], 0.01)) if d[k] is float else str(d[k])
    return "-"

func _show_parts() -> void:
    for c in _parts.get_children():
        _parts.remove_child(c)
        c.queue_free()
    if _slot.selected < 0 or _slot.selected >= SLOTS.size():
        return
    var slot: String = SLOTS[_slot.selected]
    var current := str(_cfg.get("parts", {}).get(slot, ""))
    var group := ButtonGroup.new()
    for p in UI.list_parts(slot):
        var id := str(p.get("id", ""))
        var lines := PackedStringArray([("✓ " if id == current else "") + str(p.get("name", id))])
        var specs := PackedStringArray()
        for k in p:
            if not k in ["id", "name", "slot", "category", "type"] and not (p[k] is Dictionary or p[k] is Array):
                specs.append("%s %s" % [str(k).replace("_", " "), str(p[k])])
        if not specs.is_empty():
            lines.append(" · ".join(specs))
        var b := UI.button("\n".join(lines), func():
            slot_focused.emit(slot)
            part_changed.emit(slot, id))
        b.toggle_mode = true
        b.button_group = group
        b.set_pressed_no_signal(id == current)
        b.alignment = HORIZONTAL_ALIGNMENT_LEFT
        b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
        _parts.add_child(b)
    if _parts.get_child_count() == 0:
        _parts.add_child(UI.label("Katalog untuk slot ini tidak terbaca. Cek parts_catalog.gd."))

## Aman dipanggil berulang: UI hanya diubah bila datanya berubah.
func set_android_status(connected: bool, phone: String, pair_code: String) -> void:
    if _status == null:
        return
    var ip := ""
    if connected and is_inside_tree():
        var gs := get_node_or_null("/root/GameState")
        if gs != null and "android_ip" in gs:
            ip = str(gs.get("android_ip"))
    var key := "%s|%s|%s|%s" % [connected, phone, pair_code, ip]
    if key == _status_key:
        return
    _status_key = key
    _pair.text = "ID PC: " + (pair_code if pair_code != "" else "------")
    var device := phone if phone != "" else "Android"
    if ip != "" and not ip in device:
        device += " (%s)" % ip
    _status.text = "● " + ("Terhubung: " + device if connected else "Android belum terhubung")
    _status.tooltip_text = _status.text
    _status.add_theme_color_override("font_color", COLOR_ONLINE if connected else COLOR_OFFLINE)

func set_ip_list(ips: Array) -> void:
    var current := _ips.get_item_text(_ips.selected) if _ips.selected >= 0 else ""
    var existing: Array = []
    for i in _ips.item_count:
        existing.append(_ips.get_item_text(i))
    if existing == ips:
        return
    _ips.clear()
    for ip in ips:
        _ips.add_item(str(ip))
    if not ips.is_empty():
        _ips.select(maxi(0, ips.find(current)))

func set_auto_accept(enabled: bool, available: bool) -> void:
    _auto_accept.set_pressed_no_signal(enabled)
    _auto_accept.disabled = not available
    if available:
        _auto_accept.tooltip_text = "Terima otomatis HP yang memasukkan ID PC yang cocok."
    else:
        _auto_accept.tooltip_text = "Auto-Accept belum tersedia di GameState."

func set_blueprint_list(files: Array) -> void:
    _files.clear()
    for f in files:
        _files.add_item(str(f))

func show_message(text: String) -> void:
    if _toast == null:
        return
    _toast.text = text
    _toast_token += 1
    var token := _toast_token
    if not is_inside_tree():
        return
    get_tree().create_timer(4.0).timeout.connect(func():
        if is_instance_valid(_toast) and _toast_token == token:
            _toast.text = "")

func _selected_file() -> String:
    return _files.get_item_text(_files.get_selected_items()[0])

func _on_delete_pressed(btn: Button) -> void:
    if not _files.is_anything_selected():
        return
    if btn.text == "Hapus":
        btn.text = "Tekan lagi untuk hapus"
        return
    btn.text = "Hapus"
    delete_blueprint_requested.emit(_selected_file())
