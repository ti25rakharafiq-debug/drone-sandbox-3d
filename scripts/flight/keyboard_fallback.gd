class_name KeyboardFallback
extends Node

const THROTTLE_RATE := 0.6
const STICK_RATE := 6.0
const CLICK_SLOP := 6.0

var armed := false
var throttle := 0.0
var flight_mode := "ANGLE"
var rth := false

var _roll := 0.0
var _pitch := 0.0
var _yaw := 0.0
var _pulses := {}
var _press_pos := Vector2.ZERO
var _pressing := false


func _unhandled_input(event: InputEvent) -> void:
    if event is InputEventKey and event.pressed and not event.echo:
        match event.physical_keycode:
            KEY_Z:
                armed = not armed
                throttle = 0.0
            KEY_1:
                flight_mode = "ANGLE"
            KEY_2:
                flight_mode = "HORIZON"
            KEY_3:
                flight_mode = "ACRO"
            KEY_H:
                rth = not rth
            KEY_F:
                _pulses["trigger_payload"] = true
            KEY_C:
                _pulses["cam_next"] = true
            KEY_R:
                _pulses["respawn"] = true
            KEY_T:
                _pulses["world_reset"] = true
            KEY_TAB, KEY_ESCAPE:
                _pulses["return_to_workbench"] = true
    elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
        # Klik = serang. Drag = putar kamera orbit (tidak menyerang).
        if event.pressed:
            _press_pos = event.position
            _pressing = true
        elif _pressing:
            _pressing = false
            if event.position.distance_to(_press_pos) < CLICK_SLOP:
                _pulses["trigger_payload"] = true


func _key(code: Key) -> bool:
    return Input.is_physical_key_pressed(code)


func _axis(neg: Key, pos: Key) -> float:
    return float(_key(pos)) - float(_key(neg))


func poll_input(delta: float) -> Dictionary:
    var up := _key(KEY_SHIFT) or _key(KEY_UP) or _key(KEY_SPACE)
    var down := _key(KEY_CTRL) or _key(KEY_DOWN)
    throttle = clampf(throttle + (float(up) - float(down)) * THROTTLE_RATE * delta, 0.0, 1.0)
    _roll = move_toward(_roll, _axis(KEY_A, KEY_D), STICK_RATE * delta)
    _pitch = move_toward(_pitch, _axis(KEY_S, KEY_W), STICK_RATE * delta)
    _yaw = move_toward(_yaw, _axis(KEY_Q, KEY_E), STICK_RATE * delta)

    var out := {
        "source": "keyboard",
        "throttle": throttle,
        "roll": _roll,
        "pitch": _pitch,
        "yaw": _yaw,
        "arm": armed,
        "armed": armed,
        "mode": flight_mode,
        "flight_mode": flight_mode,
        "rth": rth,
        "trigger_payload": false,
        "cam_next": false,
        "respawn": false,
        "world_reset": false,
        "return_to_workbench": false,
        "timestamp_ms": Time.get_ticks_msec(),
    }
    out.merge(_pulses, true)
    _pulses.clear()
    return out


func disarm() -> void:
    armed = false
    throttle = 0.0
    rth = false
