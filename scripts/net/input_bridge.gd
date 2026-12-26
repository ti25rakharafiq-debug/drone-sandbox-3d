class_name InputBridge
extends Node

const FRESH_MS := 1000
const AXES := ["throttle", "yaw", "pitch", "roll"]
const EDGES := ["trigger_payload", "cam_next", "respawn"]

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
    _android_ms = Time.get_ticks_msec()
    _connected = true
    _latch_edges(_android, _prev_android)


func set_keyboard_input(inp: Dictionary) -> void:
    var was_armed := bool(_keyboard.get("arm", false))
    _keyboard = inp.duplicate()
    if _keyboard.has("camera"):
        _keyboard["cam_next"] = _keyboard["camera"]
    _latch_edges(_keyboard, _prev_keyboard)
    if _keyboard.get("disarm", false) or _keyboard.get("emergency_disarm", false):
        _estop = true
    elif get_active_source() == "keyboard" and bool(_keyboard.get("arm", false)) and not was_armed:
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


func consume_merged_input() -> Dictionary:
    var source := get_active_source()
    var active: Dictionary = _android if source == "android" else _keyboard
    var out := {"source": source}
    for axis in AXES:
        out[axis] = float(active.get(axis, 0.0))
    out["arm"] = bool(active.get("arm", false))
    out["mode"] = active.get("mode", _keyboard.get("mode", 0))
    out["rth"] = bool(active.get("rth", false))
    for key in EDGES:
        out[key] = _pending_edges.has(key)
    _pending_edges.clear()
    # Setelah emergency disarm, HP harus kirim arm=false dulu sebelum bisa arm lagi.
    if _estop and source == "android" and not out["arm"]:
        _estop = false
        out["arm"] = false
    elif _estop:
        out["arm"] = false
        out["throttle"] = 0.0
    out["emergency_disarm"] = _estop
    return out


func _latch_edges(inp: Dictionary, previous: Dictionary) -> void:
    for key in EDGES:
        var now := bool(inp.get(key, false))
        if now and not previous.get(key, false):
            _pending_edges[key] = true
        previous[key] = now
