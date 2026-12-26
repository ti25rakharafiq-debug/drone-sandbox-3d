class_name PresetBrowserUI
extends Control

signal preset_selected(preset_config: Dictionary)

const CATALOG_PATH := "res://scripts/data/presets_catalog.gd"
const TIERS := ["Semua", "Rp100rb-an", "Rp500rb-an", "Rp2-3jt", "Rp5-8jt", "Rp12-15jt", "Rp20jt+"]

var _grid: GridContainer
var _tier := 0

static func make_theme() -> Theme:
    var t := Theme.new()
    t.default_font_size = 13
    var states := {"normal": "252b35", "hover": "313a48", "pressed": "b36b00", "focus": "00000000"}
    for type in ["Button", "OptionButton"]:
        for s in states:
            t.set_stylebox(s, type, box(Color(states[s])))
    t.set_stylebox("panel", "PanelContainer", box(Color("151920ee")))
    t.set_stylebox("normal", "LineEdit", box(Color("0e1116")))
    return t

static func box(c: Color) -> StyleBoxFlat:
    var s := StyleBoxFlat.new()
    s.bg_color = c
    s.set_corner_radius_all(4)
    s.set_content_margin_all(6)
    return s

# Baca data katalog lewat method statis tanpa argumen atau konstanta
static func read_data(path: String, methods: Array, consts: Array) -> Variant:
    if not ResourceLoader.exists(path):
        return null
    var script: Script = load(path)
    for wanted in methods:
        for m in script.get_script_method_list():
            if m.name == wanted and m.args.size() == m.default_args.size():
                return script.call(wanted)
    var map := script.get_script_constant_map()
    for c in consts:
        if map.has(c):
            return map[c]
    return null

static func to_list(data: Variant) -> Array:
    var out := []
    if data is Array:
        for v in data:
            if v is Dictionary:
                out.append(v)
    elif data is Dictionary:
        for k in data:
            if data[k] is Dictionary:
                var d: Dictionary = data[k].duplicate(true)
                if not d.has("id"):
                    d["id"] = str(k)
                out.append(d)
    return out

static func label(text: String, color := Color("d7dde8")) -> Label:
    var l := Label.new()
    l.text = text
    l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    l.add_theme_color_override("font_color", color)
    return l

static func button(text: String, action: Callable) -> Button:
    var b := Button.new()
    b.text = text
    b.pressed.connect(action)
    return b

static func scroll_box(parent: Node) -> VBoxContainer:
    var s := ScrollContainer.new()
    s.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
    s.size_flags_vertical = Control.SIZE_EXPAND_FILL
    s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    parent.add_child(s)
    var v := VBoxContainer.new()
    v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    s.add_child(v)
    return v

func _ready() -> void:
    theme = make_theme()
    var root := VBoxContainer.new()
    add_child(root)
    root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    var flow := HFlowContainer.new()
    root.add_child(flow)
    var group := ButtonGroup.new()
    for i in TIERS.size():
        var b := button(TIERS[i], _set_tier.bind(i))
        b.toggle_mode = true
        b.button_group = group
        b.button_pressed = i == 0
        flow.add_child(b)
    _grid = GridContainer.new()
    _grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    scroll_box(root).add_child(_grid)
    resized.connect(func(): _grid.columns = maxi(1, int(size.x / 300.0)))
    refresh_presets()

func _set_tier(i: int) -> void:
    _tier = i
    refresh_presets()

func _price(p: Dictionary) -> float:
    for k in ["price_idr", "price_ref_idr", "price"]:
        if p.get(k) is int or p.get(k) is float:
            return float(p[k])
    var s := str(p.get("price_label", p.get("price", ""))).to_lower().replace("rp", "").replace(",", ".")
    var mult := 1000000.0 if "jt" in s else (1000.0 if "rb" in s else 1.0)
    if mult == 1.0:
        s = s.replace(".", "")
    return s.to_float() * mult

func _tier_of(price: float) -> int:
    var limits := [300000.0, 1500000.0, 4000000.0, 10000000.0, 18000000.0]
    for i in limits.size():
        if price < limits[i]:
            return i + 1
    return 6

func refresh_presets() -> void:
    if _grid == null:
        return
    for c in _grid.get_children():
        c.queue_free()
    var data: Variant = read_data(CATALOG_PATH, ["get_all_presets", "get_presets", "get_all"], ["PRESETS", "CATALOG"])
    for p in to_list(data):
        if _tier == 0 or _tier_of(_price(p)) == _tier:
            _grid.add_child(_card(p))
    if _grid.get_child_count() == 0:
        _grid.add_child(label("Belum ada preset di tier ini. Cek presets_catalog.gd atau pilih Semua."))

func _card(p: Dictionary) -> Control:
    var card := PanelContainer.new()
    card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    card.add_theme_stylebox_override("panel", box(Color("1d222b")))
    var v := VBoxContainer.new()
    card.add_child(v)
    v.add_child(label(str(p.get("name", p.get("id", "Drone")))))
    var row := HBoxContainer.new()
    v.add_child(row)
    var price_text := str(p.get("price_label", "Rp%drb" % int(_price(p) / 1000.0)))
    row.add_child(label(price_text, Color("ffb020")))
    var free := Label.new()
    free.text = " FREE "
    free.add_theme_stylebox_override("normal", box(Color("17863b")))
    row.add_child(free)
    var parts: Dictionary = p.get("parts", {})
    var motors: Variant = p.get("motor_count", p.get("motors", "?"))
    var fc: Variant = p.get("mcu", p.get("fc", parts.get("fc", "?")))
    var cells: Variant = p.get("cells", p.get("battery_s", "?"))
    var mah: Variant = p.get("mah", p.get("capacity_mah", "?"))
    var load_g: Variant = p.get("payload_g", p.get("payload", parts.get("payload", "-")))
    v.add_child(label("Motor: %s | FC: %s\nBaterai: %sS %s mAh\nPayload: %s" % [motors, fc, cells, mah, load_g], Color("93a0b4")))
    v.add_child(button("Pakai Preset", func(): preset_selected.emit(p.duplicate(true))))
    return card
