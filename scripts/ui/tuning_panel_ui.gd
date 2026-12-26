class_name TuningPanelUI
extends Control

signal tuning_changed(new_tuning: Dictionary)

const UI := preload("res://scripts/ui/preset_browser_ui.gd")
const PROFILES_PATH := "res://scripts/data/arduino_firmware_profiles.gd"
const AXES := ["roll", "pitch", "yaw"]
const MODES := ["ANGLE", "HORIZON", "ACRO"]
const FAILSAFES := ["DISARM", "LAND", "RTH"]

class RateGraph extends Control:
    var rates := {"roll": 670.0, "pitch": 670.0, "yaw": 500.0}
    var expo := 0.2
    func _draw() -> void:
        draw_rect(Rect2(Vector2.ZERO, size), Color("0e1116"))
        var mid := size / 2.0
        draw_line(Vector2(0, mid.y), Vector2(size.x, mid.y), Color("39424f"))
        draw_line(Vector2(mid.x, 0), Vector2(mid.x, size.y), Color("39424f"))
        var colors := {"roll": Color("ff5a5a"), "pitch": Color("4ade80"), "yaw": Color("4aa8ff")}
        for axis in colors:
            var pts := PackedVector2Array()
            for i in 61:
                var x := i / 30.0 - 1.0
                var y: float = (x * (1.0 - expo) + x * x * x * expo) * rates[axis] / 1200.0
                pts.append(Vector2(i / 60.0 * size.x, mid.y - y * (mid.y - 4.0)))
            draw_polyline(pts, colors[axis], 2.0, true)
        var font := get_theme_default_font()
        draw_string(font, Vector2(6, 16), "R %d  P %d  Y %d deg/s" % [rates.roll, rates.pitch, rates.yaw], HORIZONTAL_ALIGNMENT_LEFT, -1, 12)

var _sliders := {}
var _values := {}
var _options := {}
var _props_out: CheckButton
var _graph: RateGraph
var _profiles: Array = []

func _ready() -> void:
    theme = UI.make_theme()
    var v := UI.scroll_box(self)
    v.get_parent().set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    _option(v, "flight_mode", "Flight Mode Default", MODES)
    _profiles = UI.to_list(UI.read_data(PROFILES_PATH, ["get_all_profiles", "get_profiles", "get_all"], ["PROFILES"]))
    var names := ["Custom"]
    for p in _profiles:
        names.append(str(p.get("name", p.get("id", "Profile"))))
    _option(v, "firmware_profile", "Firmware Profile", names)
    for axis in AXES:
        v.add_child(UI.label("PID " + axis.capitalize(), Color("ffb020")))
        _slider(v, axis + "_p", "P", 0, 200, 0.01, 45)
        _slider(v, axis + "_i", "I", 0, 200, 0.01, 40)
        _slider(v, axis + "_d", "D", 0, 100, 0.01, 25)
    v.add_child(UI.label("Rates dan expo", Color("ffb020")))
    for axis in AXES:
        _slider(v, "rate_" + axis, "Rate " + axis.capitalize(), 100, 1200, 5, 500 if axis == "yaw" else 670)
    _slider(v, "expo", "Expo", 0.0, 0.8, 0.01, 0.2)
    _graph = RateGraph.new()
    _graph.custom_minimum_size = Vector2(0, 170)
    v.add_child(_graph)
    _slider(v, "hover_throttle", "Hover Throttle Trim", 0.2, 0.8, 0.01, 0.5)
    _slider(v, "low_batt_cell_v", "Alarm baterai per cell (V)", 3.2, 3.7, 0.01, 3.5)
    _props_out = CheckButton.new()
    _props_out.text = "Reverse Prop Direction (Props-Out)"
    _props_out.toggled.connect(func(_on): _emit())
    v.add_child(_props_out)
    _option(v, "failsafe", "Failsafe Action", FAILSAFES)
    _update_graph()

func _option(parent: Node, key: String, title: String, items: Array) -> void:
    parent.add_child(UI.label(title))
    var o := OptionButton.new()
    for item in items:
        o.add_item(item)
    o.item_selected.connect(_on_option.bind(key))
    parent.add_child(o)
    _options[key] = o

func _slider(parent: Node, key: String, title: String, lo: float, hi: float, step: float, start: float) -> void:
    var row := HBoxContainer.new()
    parent.add_child(row)
    row.add_child(UI.label(title))
    var value := Label.new()
    row.add_child(value)
    var s := HSlider.new()
    s.min_value = lo
    s.max_value = hi
    s.step = step
    s.value = start
    parent.add_child(s)
    value.text = str(s.value)
    s.value_changed.connect(func(x: float):
        value.text = str(snappedf(x, step))
        _update_graph()
        _emit())
    _sliders[key] = s
    _values[key] = value

func _on_option(index: int, key: String) -> void:
    if key == "firmware_profile" and index > 0:
        var p: Dictionary = _profiles[index - 1]
        var t: Dictionary = p.get("tuning", p).duplicate(true)
        t.erase("firmware_profile")
        load_tuning(t)
    _emit()

func _set_value(key: String, x: Variant) -> void:
    if x == null or not _sliders.has(key):
        return
    _sliders[key].set_value_no_signal(float(x))
    _values[key].text = str(snappedf(_sliders[key].value, _sliders[key].step))

func load_tuning(tuning: Dictionary) -> void:
    if _graph == null:
        return
    var pid: Dictionary = tuning.get("pid", tuning)
    var rates: Variant = tuning.get("rates", {})
    for axis in AXES:
        var a: Variant = pid.get(axis, pid.get("pid_" + axis))
        if a is Dictionary:
            for k in ["p", "i", "d"]:
                _set_value(axis + "_" + k, a.get(k, a.get(k.to_upper())))
        elif a is Vector3:
            _set_value(axis + "_p", a.x)
            _set_value(axis + "_i", a.y)
            _set_value(axis + "_d", a.z)
        if rates is Dictionary:
            _set_value("rate_" + axis, rates.get(axis, tuning.get("rate_" + axis)))
    for k in ["expo", "hover_throttle", "low_batt_cell_v"]:
        _set_value(k, tuning.get(k))
    for key in _options:
        if tuning.has(key):
            var o: OptionButton = _options[key]
            for i in o.item_count:
                if o.get_item_text(i).to_upper() == str(tuning[key]).to_upper():
                    o.select(i)
    _props_out.set_pressed_no_signal(bool(tuning.get("props_out", _props_out.button_pressed)))
    _update_graph()

func get_tuning() -> Dictionary:
    var out := {"pid": {}, "rates": {}, "props_out": _props_out.button_pressed}
    for axis in AXES:
        out.pid[axis] = {}
        for k in ["p", "i", "d"]:
            out.pid[axis][k] = _sliders[axis + "_" + k].value
        out.rates[axis] = _sliders["rate_" + axis].value
    for k in ["expo", "hover_throttle", "low_batt_cell_v"]:
        out[k] = _sliders[k].value
    for key in _options:
        out[key] = _options[key].get_item_text(_options[key].selected)
    return out

func _update_graph() -> void:
    if _graph == null:
        return
    for axis in AXES:
        _graph.rates[axis] = _sliders["rate_" + axis].value
    _graph.expo = _sliders.expo.value
    _graph.queue_redraw()

func _emit() -> void:
    if _props_out != null:
        tuning_changed.emit(get_tuning())
