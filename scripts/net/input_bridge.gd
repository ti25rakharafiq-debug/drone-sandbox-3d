class_name InputBridge
extends Node

const FRESH_MS := 1000
const AXES := ["throttle", "yaw", "pitch", "roll"]
const EDGES := ["trigger_payload", "cam_next", "respawn"]
const KEYBOARD_EDGES := ["trigger_payload", "cam_next", "respawn", "return_to_workbench", "world_reset"]

var _android: Dictionary = {}
var _keyboard: Dictionary = {}
var _connected := false
var _android_ms := 0
var _prev_android: Dictionary = {}
var _prev_keyboard: Dictionary = {}
var _pending_edges: Dictionary = {}
var _estop := false


func _ready() -> void:
    process_mode = Node.PROCESS_MODE_ALWAYS
    EventBus.controller_input_updated.connect(_on_controller_input)


func _on_controller_input(inp: Dictionary) -> void:
    if inp.get("signal_lost", false):
        set_android_connected(false)
    elif inp.get("source", "") == "android":
        set_android_input(inp)


func set_android_input(inp: Dictionary) -> void:
    _android = inp.duplicate()
    var now := Time.get_ticks_msec()
    # Pakai waktu paket agar data lama yang di-pull ulang tidak dianggap segar.
    var stamp := int(inp.get("timestamp_ms", 0))
    _android_ms = stamp if stamp > 0 and stamp <= now else now
    _connected = true
    _latch_edges(_android, _prev_android, EDGES)


func set_keyboard_input(inp: Dictionary) -> void:
    var was_armed := _read_arm(_keyboard)
    _keyboard = inp.duplicate()
    if _keyboard.has("camera"):
        _keyboard["cam_next"] = _keyboard["camera"]
    _latch_edges(_keyboard, _prev_keyboard, KEYBOARD_EDGES)
    if _keyboard.get("disarm", false) or _keyboard.get("emergency_disarm", false):
        _estop = true
    elif get_active_source() == "keyboard" and _read_arm(_keyboard) and not was_armed:
        _estop = false


func set_android_connected(connected: bool) -> void:
    _connected = connected
    if not connected:
        _android = {}
        _prev_android = {}


func get_active_source() -> String:
    if _connected and not _android.is_empty() and Time.get_ticks_msec() - _android_ms < FRESH_MS:
        return "android"
    return "keyboard"


## Gabungkan satu frame input keyboard dan jaringan.
func merge_inputs(keys: Dictionary, net: Dictionary) -> Dictionary:
    if net.get("signal_lost", false):
        set_android_connected(false)
    elif str(net.get("source", "")) == "android":
        set_android_input(net)
    set_keyboard_input(keys)
    return consume_merged_input()


func consume_merged_input() -> Dictionary:
    var source := get_active_source()
    var active: Dictionary = _android if source == "android" else _keyboard
    var out := {"source": source}
    for axis in AXES:
        out[axis] = float(active.get(axis, 0.0))
    out["throttle"] = clampf(out["throttle"], 0.0, 1.0)
    out["arm"] = _read_arm(active)
    var mode_value: Variant = active.get("mode", active.get("flight_mode", _keyboard.get("mode", 0)))
    var mode_str := PCNetServer.normalize_mode(mode_value)
    out["mode"] = mode_str
    out["flight_mode"] = mode_str
    out["rth"] = bool(active.get("rth", false))
    for key in KEYBOARD_EDGES:
        out[key] = _pending_edges.has(key)
    _pending_edges.clear()
    # Setelah emergency disarm, HP harus kirim arm=false dulu sebelum bisa arm lagi.
    if _estop and source == "android" and not out["arm"]:
        _estop = false
    elif _estop:
        out["arm"] = false
        out["throttle"] = 0.0
    out["armed"] = out["arm"]
    out["emergency_disarm"] = _estop
    # True saat HP masih tersambung tetapi datanya sudah basi.
    out["signal_lost"] = _connected and source == "keyboard"
    out["timestamp_ms"] = _android_ms if source == "android" else Time.get_ticks_msec()
    return out


func _read_arm(inp: Dictionary) -> bool:
    return NetProtocol.read_bool(inp.get("arm", inp.get("armed", false)))


func _latch_edges(inp: Dictionary, previous: Dictionary, keys: Array) -> void:
    for key in keys:
        var now := bool(inp.get(key, false))
        if now and not previous.get(key, false):
            _pending_edges[key] = true
        previous[key] = now
