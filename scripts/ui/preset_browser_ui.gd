class_name PresetBrowserUI
extends Control
## Daftar preset + helper UI/tema/katalog yang dipakai seluruh workbench.

signal preset_selected(preset_config: Dictionary)

const CATALOG_PATH := "res://scripts/data/presets_catalog.gd"
const PARTS_PATH := "res://scripts/data/parts_catalog.gd"
const TIERS := ["Semua", "Rp100rb-an", "Rp500rb-an", "Rp2-3jt", "Rp5-8jt", "Rp12-15jt", "Rp20jt+"]

var _grid: GridContainer
var _tier := 0

# ---------- Tema ----------
static func make_theme() -> Theme:
    var t := Theme.new()
    t.default_font_size = 13
    var states := {"normal": "222a36", "hover": "2e3949", "pressed": "1d5f99", "disabled": "181d25"}
    for type in ["Button", "OptionButton"]:
        for s in states:
            t.set_stylebox(s, type, box(Color(str(states[s]))))
        t.set_stylebox("focus", type, StyleBoxEmpty.new())
    t.set_stylebox("panel", "PanelContainer", box(Color("12161df2"), 8))
    t.set_stylebox("panel", "TabContainer", box(Color("171c25"), 6))
    t.set_stylebox("tab_selected", "TabContainer", box(Color("1d5f99")))
    t.set_stylebox("tab_unselected", "TabContainer", box(Color("1b212b")))
    t.set_stylebox("tab_hovered", "TabContainer", box(Color("2e3949")))
    t.set_stylebox("normal", "LineEdit", box(Color("0b0e13")))
    return t

static func box(c: Color, margin := 6) -> StyleBoxFlat:
    var s := StyleBoxFlat.new()
    s.bg_color = c
    s.set_corner_radius_all(5)
    s.set_content_margin_all(margin)
    return s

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
    b.focus_mode = Control.FOCUS_NONE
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

# ---------- Pembacaan katalog ----------
static func to_list(data: Variant) -> Array:
    var out := []
    if data is Array:
        for v in data:
            if v is Dictionary:
                out.append(v.duplicate(true))
    elif data is Dictionary:
        for k in data:
            if data[k] is Dictionary:
                var d: Dictionary = data[k].duplicate(true)
                if not d.has("id"):
                    d["id"] = str(k)
                out.append(d)
    return out

static func read_data(path: String, methods: Array, consts: Array) -> Variant:
    if not ResourceLoader.exists(path):
        return null
    var script: Script = load(path)
    if script == null:
        return null
    for wanted in methods:
        for m in script.get_script_method_list():
            if m.name == wanted and (int(m.flags) & METHOD_FLAG_STATIC) != 0 and m.args.size() == m.default_args.size():
                return script.call(wanted)
    var map := script.get_script_constant_map()
    for c in consts:
        if map.has(c):
            return map[c]
    return null

## Semua part untuk satu slot resmi DroneConfig v2, apa pun bentuk katalognya.
static func list_parts(slot: String) -> Array:
    if not ResourceLoader.exists(PARTS_PATH):
        return []
    var script: Script = load(PARTS_PATH)
    if script == null:
        return []
    # 1) method statis satu argumen
    for wanted in ["get_parts_for", "get_parts_by_category", "get_parts_by_slot", "get_category", "list_parts", "get_parts", "get_options"]:
        for m in script.get_script_method_list():
            if m.name == wanted and (int(m.flags) & METHOD_FLAG_STATIC) != 0 and m.args.size() >= 1 and m.args.size() - m.default_args.size() <= 1:
                var found := to_list(script.call(wanted, slot))
                if not found.is_empty():
                    return found
    # 2) konstanta / method tanpa argumen
    var plural: String = "batteries" if slot == "battery" else slot + "s"
    var names := [slot, plural]
    var map := script.get_script_constant_map()
    for c in map:
        if str(c).to_lower() in names:
            return to_list(map[c])
    var sources: Array = map.values()
    var whole: Variant = read_data(PARTS_PATH, ["get_all_parts", "get_parts", "get_all", "get_catalog"], [])
    if whole != null:
        sources.push_front(whole)
    for data in sources:
        if data is Dictionary:
            for key in data:
                if str(key).to_lower() in names:
                    return to_list(data[key])
        var flat := to_list(data).filter(func(p): return str(p.get("slot", p.get("category", p.get("type", "")))).to_lower() in names)
        if not flat.is_empty():
            return flat
    return []

static func list_presets() -> Array:
    return to_list(read_data(CATALOG_PATH, ["get_all_presets", "get_presets", "get_all"], ["PRESETS", "CATALOG"]))

# ---------- Browser preset ----------
func _ready() -> void:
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
        _grid.remove_child(c)
        c.queue_free()
    for p in list_presets():
        if _tier == 0 or _tier_of(_price(p)) == _tier:
            _grid.add_child(_card(p))
    if _grid.get_child_count() == 0:
        _grid.add_child(label("Belum ada preset di tier ini. Cek presets_catalog.gd atau pilih Semua."))

func _card(p: Dictionary) -> Control:
    var card := PanelContainer.new()
    card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    card.add_theme_stylebox_override("panel", box(Color("1d2430")))
    var v := VBoxContainer.new()
    card.add_child(v)
    v.add_child(label(str(p.get("name", p.get("id", "Drone")))))
    v.add_child(label(str(p.get("price_label", "Rp%drb" % int(_price(p) / 1000.0))), Color("ffb020")))
    var raw: Variant = p.get("parts", {})
    var parts: Dictionary = raw if raw is Dictionary else {}
    var info := PackedStringArray(["Motor: %s" % str(p.get("motor_count", p.get("motors", "?")))])
    for key in ["frame", "fc", "battery", "payload"]:
        if parts.has(key):
            info.append("%s: %s" % [key.capitalize(), str(parts[key])])
    v.add_child(label("\n".join(info), Color("93a0b4")))
    v.add_child(button("Pakai Preset", func(): preset_selected.emit(p.duplicate(true))))
    return card
