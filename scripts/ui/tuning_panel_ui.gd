class_name TuningPanelUI
extends Control
## Editor tuning sesuai skema DroneConfig v2.

signal tuning_changed(new_tuning: Dictionary)

const UI := preload("res://scripts/ui/preset_browser_ui.gd")
const PROFILES_PATH := "res://scripts/data/arduino_firmware_profiles.gd"
const AXES := ["roll", "pitch", "yaw"]
const MODES := ["ANGLE", "HORIZON", "ACRO"]
const FAILSAFES := ["LAND", "RTH", "DROP", "DISARM"]
const DEFAULTS := {
    "flight_mode_default": "ANGLE",
    "pid": {
        "roll": {"p": 0.12, "i": 0.15, "d": 0.002},
        "pitch": {"p": 0.12, "i": 0.15, "d": 0.002},
        "yaw": {"p": 0.20, "i": 0.15, "d": 0.0}
    },
    "rates": {
        "roll": {"center": 200.0, "max": 670.0, "expo": 0.3},
        "pitch": {"center": 200.0, "max": 670.0, "expo": 0.3},
        "yaw": {"center": 150.0, "max": 500.0, "expo": 0.2}
    },
    "angle_limit_deg": 40.0,
    "level_strength": 6.0,
    "hover_throttle": 0.5,
    "stick_deadband": 0.02,
    "d_cutoff_hz": 40.0,
    "failsafe_action": "LAND",
    "rth_altitude_m": 15.0,
    "rth_speed_ms": 5.0,
    "prop_direction_reversed": false,
    "low_batt_volt_per_cell": 3.5
}
# key, judul, min, max, step
const SCALARS := [
    ["angle_limit_deg", "Batas sudut (deg)", 10.0, 80.0, 1.0],
    ["level_strength", "Level strength", 1.0, 12.0, 0.1],
    ["hover_throttle", "Hover throttle", 0.2, 0.8, 0.01],
    ["stick_deadband", "Stick deadband", 0.0, 0.15, 0.005],
    ["d_cutoff_hz", "D cutoff (Hz)", 10.0, 120.0, 1.0],
    ["rth_altitude_m", "Tinggi RTH (m)", 3.0, 100.0, 1.0],
    ["rth_speed_ms", "Kecepatan RTH (m/s)", 1.0, 20.0, 0.5],
    ["low_batt_volt_per_cell", "Alarm baterai (V/sel)", 3.2, 3.8, 0.05]
]

class RateGraph extends Control:
    var rates: Dictionary = {}
    func _draw() -> void:
        draw_rect(Rect2(Vector2.ZERO, size), Color("0b0e13"))
        var mid := size / 2.0
        draw_line(Vector2(0, mid.y), Vector2(size.x, mid.y), Color("39424f"))
        draw_line(Vector2(mid.x, 0), Vector2(mid.x, size.y), Color("39424f"))
        var colors := {"roll": Color("ff5a5a"), "pitch": Color("4ade80"), "yaw": Color("4aa8ff")}
        for axis in colors:
            if not rates.has(axis):
                continue
            var r: Dictionary = rates[axis]
            var center := float(r.center)
            var stick_range := maxf(0.0, float(r.max) - center)
            var expo := float(r.expo)
            var pts := PackedVector2Array()
            for i in 61:
                var x := i / 30.0 - 1.0
                var curve := absf(x) * (pow(x, 5.0) * expo + x * (1.0 - expo))
                var deg := x * center + stick_range * curve
                pts.append(Vector2(i / 60.0 * size.x, mid.y - deg / 1200.0 * (mid.y - 4.0)))
            draw_polyline(pts, colors[axis], 2.0, true)
        draw_string(get_theme_default_font(), Vector2(6, 14), "Rate: merah=roll hijau=pitch biru=yaw", HORIZONTAL_ALIGNMENT_LEFT, -1, 11)

var _tuning: Dictionary = DEFAULTS.duplicate(true)
var _sliders: Dictionary = {}
var _values: Dictionary = {}
var _mode: OptionButton
var _failsafe: OptionButton
var _reversed: CheckButton
var _graph: RateGraph
var _profiles: Array = []

static func _merge(base: Dictionary, over: Dictionary) -> void:
    for k in over:
        if base.get(k) is Dictionary and over[k] is Dictionary:
            _merge(base[k], over[k])
        elif not (base.get(k) is Dictionary):
            base[k] = over[k]

## Lengkapi tuning dan konversi key format lama ke skema v2.
static func normalize(source: Variant) -> Dictionary:
    var out: Dictionary = DEFAULTS.duplicate(true)
    if not source is Dictionary:
        return out
    var src: Dictionary = source.duplicate(true)
    var renames := {"flight_mode": "flight_mode_default", "failsafe": "failsafe_action", "low_batt_cell_v": "low_batt_volt_per_cell", "props_out": "prop_direction_reversed"}
    for old in renames:
        if src.has(old) and not src.has(renames[old]):
            src[renames[old]] = src[old]
        src.erase(old)
    # PID skala lama (mis. P=45) tidak kompatibel: pakai default
    if src.get("pid") is Dictionary:
        for axis in AXES:
            var a: Variant = src.pid.get(axis)
            if a is Dictionary and float(a.get("p", 0.0)) > 2.0:
                src.pid.erase(axis)
    if src.get("rates") is Dictionary:
        for axis in AXES:
            var r: Variant = src.rates.get(axis)
            if r is float or r is int:
                src.rates[axis] = {"max": float(r)}
    _merge(out, src)
    out.flight_mode_default = str(out.flight_mode_default).to_upper()
    out.failsafe_action = str(out.failsafe_action).to_upper()
    return out

func _ready() -> void:
    var v := UI.scroll_box(self)
    v.get_parent().set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    _mode = _option(v, "Flight mode default", MODES)
    _profiles = UI.to_list(UI.read_data(PROFILES_PATH, ["get_all_profiles", "get_profiles", "get_all"], ["PROFILES"]))
    if not _profiles.is_empty():
        var names := ["Custom"]
        for p in _profiles:
            names.append(str(p.get("name", p.get("id", "Profil"))))
        var profile := _option(v, "Profil firmware (terapkan tuning)", names)
        profile.item_selected.connect(_on_profile)
    for axis in AXES:
        v.add_child(UI.label("PID " + axis.capitalize(), Color("ffb020")))
        _slider(v, "pid/%s/p" % axis, "P", 0.0, 1.0, 0.001)
        _slider(v, "pid/%s/i" % axis, "I", 0.0, 1.0, 0.001)
        _slider(v, "pid/%s/d" % axis, "D", 0.0, 0.05, 0.0001)
    for axis in AXES:
        v.add_child(UI.label("Rates " + axis.capitalize(), Color("ffb020")))
        _slider(v, "rates/%s/center" % axis, "Center (deg/s)", 50.0, 400.0, 5.0)
        _slider(v, "rates/%s/max" % axis, "Max (deg/s)", 100.0, 1200.0, 5.0)
        _slider(v, "rates/%s/expo" % axis, "Expo", 0.0, 0.9, 0.01)
    _graph = RateGraph.new()
    _graph.custom_minimum_size = Vector2(0, 160)
    v.add_child(_graph)
    for s in SCALARS:
        _slider(v, s[0], s[1], s[2], s[3], s[4])
    _failsafe = _option(v, "Failsafe action", FAILSAFES)
    _reversed = CheckButton.new()
    _reversed.text = "Balik arah prop (props-out)"
    _reversed.toggled.connect(func(on: bool):
        _tuning.prop_direction_reversed = on
        _emit())
    v.add_child(_reversed)
    _mode.item_selected.connect(func(i: int):
        _tuning.flight_mode_default = MODES[i]
        _emit())
    _failsafe.item_selected.connect(func(i: int):
        _tuning.failsafe_action = FAILSAFES[i]
        _emit())
    v.add_child(UI.button("Reset tuning", func():
        load_tuning(DEFAULTS)
        _emit()))
    load_tuning(_tuning)

func _option(parent: Node, title: String, items: Array) -> OptionButton:
    parent.add_child(UI.label(title))
    var o := OptionButton.new()
    for item in items:
        o.add_item(str(item))
    parent.add_child(o)
    return o

func _slider(parent: Node, path: String, title: String, lo: float, hi: float, step: float) -> void:
    var row := HBoxContainer.new()
    parent.add_child(row)
    row.add_child(UI.label(title))
    var value := Label.new()
    row.add_child(value)
    var s := HSlider.new()
    s.min_value = lo
    s.max_value = hi
    s.step = step
    s.allow_greater = true
    s.scrollable = false
    parent.add_child(s)
    s.value_changed.connect(func(x: float):
        value.text = str(snappedf(x, step))
        _write(path, x)
        _update_graph()
        _emit())
    _sliders[path] = s
    _values[path] = value

func _write(path: String, x: float) -> void:
    var keys := path.split("/")
    var node: Dictionary = _tuning
    for i in keys.size() - 1:
        node = node[keys[i]]
    node[keys[keys.size() - 1]] = x

func _read(path: String) -> float:
    var node: Variant = _tuning
    for k in path.split("/"):
        node = node[k]
    return float(node)

func _on_profile(index: int) -> void:
    if index <= 0 or index > _profiles.size():
        return
    var p: Dictionary = _profiles[index - 1]
    var merged: Dictionary = _tuning.duplicate(true)
    _merge(merged, normalize_partial(p.get("tuning", p)))
    load_tuning(merged)
    _emit()

## Hanya key skema v2 yang benar-benar ada di profil.
func normalize_partial(source: Variant) -> Dictionary:
    var out := {}
    if source is Dictionary:
        for k in DEFAULTS:
            if source.has(k):
                out[k] = source[k]
    return out

func load_tuning(tuning: Dictionary) -> void:
    _tuning = normalize(tuning)
    if _graph == null:
        return
    for path in _sliders:
        var s: HSlider = _sliders[path]
        s.set_value_no_signal(_read(path))
        _values[path].text = str(snappedf(s.value, s.step))
    _mode.select(maxi(0, MODES.find(_tuning.flight_mode_default)))
    _failsafe.select(maxi(0, FAILSAFES.find(_tuning.failsafe_action)))
    _reversed.set_pressed_no_signal(bool(_tuning.prop_direction_reversed))
    _update_graph()

func get_tuning() -> Dictionary:
    return _tuning.duplicate(true)

func _update_graph() -> void:
    if _graph == null:
        return
    _graph.rates = _tuning.rates
    _graph.queue_redraw()

func _emit() -> void:
    tuning_changed.emit(get_tuning())
