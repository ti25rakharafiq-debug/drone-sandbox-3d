class_name FlightController
extends Node

const PidScript := preload("res://scripts/fc/pid_axis.gd")
const MixerScript := preload("res://scripts/fc/motor_mixer.gd")
const BoardScript := preload("res://scripts/fc/arduino_board_sim.gd")

const DEFAULT_TUNING: Dictionary = {
    "pid": {
        "roll": {"p": 0.12, "i": 0.15, "d": 0.002},
        "pitch": {"p": 0.12, "i": 0.15, "d": 0.002},
        "yaw": {"p": 0.20, "i": 0.15, "d": 0.0},
    },
    "rates": {
        "roll": {"center": 200.0, "max": 670.0, "expo": 0.3},
        "pitch": {"center": 200.0, "max": 670.0, "expo": 0.3},
        "yaw": {"center": 150.0, "max": 500.0, "expo": 0.2},
    },
    "angle_limit_deg": 40.0,
    "level_strength": 6.0,
    "hover_throttle": 0.5,
    "stick_deadband": 0.02,
    "d_cutoff_hz": 40.0,
    "failsafe": "LAND",
    "rth_altitude_m": 8.0,
    "rth_speed_ms": 5.0,
    "prop_direction_reversed": false,
}

var _config: Dictionary = {}
var _ext_layout: Array = []
var _tuning: Dictionary = {}
var _mixer := MixerScript.new()
var _board := BoardScript.new()
var _pid_roll := PidScript.new()
var _pid_pitch := PidScript.new()
var _pid_yaw := PidScript.new()
var _pid_climb := PidScript.new()

var _has_gps: bool = false
var _has_baro: bool = false
var _has_flow: bool = false
var _report: Dictionary = {}

var _armed: bool = false
var _prev_arm_switch: bool = false
var _block_reason: String = "Belum arm"
var _mode: String = "ANGLE"
var _home: Vector3 = Vector3.ZERO
var _home_set: bool = false
var _alt_hold: bool = false
var _alt_target: float = 0.0
var _prev_alt: float = 0.0
var _has_prev_alt: bool = false
var _landing_time: float = 0.0
var _debug: Dictionary = {}

## Layout asli dari DronePhysicsBody (urutan dan arah motor harus sama dengan fisika).
func set_motor_layout(layout: Array) -> void:
    _ext_layout = layout.duplicate(true)
    if not _config.is_empty():
        configure(_config)

func force_disarm(reason: String) -> void:
    _disarm(reason)

func configure(drone_config: Dictionary, fc_part: Dictionary = {}) -> void:
    _config = drone_config.duplicate(true)
    var part: Dictionary = fc_part
    var parts: Variant = _config.get("parts", {})
    if part.is_empty() and parts is Dictionary:
        var candidate: Variant = parts.get("fc", parts.get("flight_controller", {}))
        if candidate is Dictionary:
            part = candidate
    if part.is_empty():
        var fc_id: Variant = _config.get("fc", parts.get("fc") if parts is Dictionary else null)
        if fc_id is String and ResourceLoader.exists("res://scripts/data/parts_catalog.gd"):
            var catalog: Variant = load("res://scripts/data/parts_catalog.gd").new()
            var found: Variant = catalog.call("get_part", "fc", fc_id)
            part = found if found is Dictionary else {"id": fc_id}
            if catalog is Node:
                catalog.free()
    _has_gps = _feature(part, "has_gps")
    _has_baro = _feature(part, "has_baro")
    _has_flow = _feature(part, "has_optical_flow")

    _tuning = DEFAULT_TUNING.duplicate(true)
    _merge(_tuning, _config.get("tuning", {}))

    var count: int = int(_config.get("motor_count", 4))
    var layout: Array = _ext_layout if not _ext_layout.is_empty() else _config.get("motor_layout", [])
    if layout.is_empty():
        for i: int in count:
            var a: float = TAU * (float(i) + 0.5) / float(count)
            layout.append({"pos": [sin(a) * 0.2, 0.0, -cos(a) * 0.2], "dir": 1 if i % 2 == 0 else -1})
    _config["motor_layout"] = layout
    _config["motor_count"] = layout.size()

    var wiring: Dictionary = _config.get("wiring", {"auto_wired": true})
    _board.motor_count = layout.size()
    _board.configure(part, wiring)
    _report = _board.validate_wiring()
    _apply_tuning()
    _armed = false
    _prev_arm_switch = false
    _block_reason = "Belum arm"
    _home_set = false
    reset_controllers()

func _feature(part: Dictionary, key: String) -> bool:
    for source: Variant in [part, part.get("specs", {}), part.get("stats", {})]:
        if source is Dictionary and bool(source.get(key, false)):
            return true
    return false

func _merge(base: Dictionary, extra: Dictionary) -> void:
    for key: Variant in extra:
        if base.get(key) is Dictionary and extra[key] is Dictionary:
            _merge(base[key], extra[key])
        else:
            base[key] = extra[key]

func _apply_tuning() -> void:
    var pids: Dictionary = {"roll": _pid_roll, "pitch": _pid_pitch, "yaw": _pid_yaw}
    for axis: String in pids:
        var pid: RefCounted = pids[axis]
        var g: Dictionary = _tuning["pid"][axis]
        pid.set_gains(float(g.get("p", 0.1)), float(g.get("i", 0.0)), float(g.get("d", 0.0)))
        pid.set_limits(0.5, 0.25)
        pid.d_cutoff_hz = float(_tuning["d_cutoff_hz"])
    _pid_climb.set_gains(0.18, 0.12, 0.0)
    _pid_climb.set_limits(0.45, 0.3)
    _mixer.build_matrix(_config.get("motor_layout", []), bool(_tuning["prop_direction_reversed"]))

func update_tuning(new_tuning: Dictionary) -> void:
    if _tuning.is_empty():
        _tuning = DEFAULT_TUNING.duplicate(true)
    _merge(_tuning, new_tuning)
    _config["tuning"] = _tuning.duplicate(true)
    _apply_tuning()

func set_home_position(pos: Vector3) -> void:
    _home = pos
    _home_set = true

func get_arm_state() -> bool:
    return _armed

func get_arm_block_reason() -> String:
    return _block_reason

func get_active_mode() -> String:
    return _mode

func get_wiring_report() -> Dictionary:
    var report: Dictionary = _report.duplicate(true)
    if report.has("warnings"):
        report["warnings"].append_array(_mixer.warnings)
    return report

func get_debug_state() -> Dictionary:
    return _debug.duplicate(true)

func reset_controllers() -> void:
    _pid_roll.reset()
    _pid_pitch.reset()
    _pid_yaw.reset()
    _pid_climb.reset()
    _alt_hold = false
    _has_prev_alt = false
    _landing_time = 0.0

func _disarm(reason: String) -> void:
    _armed = false
    _block_reason = reason
    reset_controllers()

func _update_arming(cmd: Dictionary, throttle: float, signal_ok: bool) -> void:
    if not signal_ok:
        if not _armed:
            _block_reason = "Sinyal RC hilang"
        return
    var switch_on: bool = bool(cmd.get("arm", cmd.get("armed", false)))
    var rising: bool = switch_on and not _prev_arm_switch
    _prev_arm_switch = switch_on
    if not switch_on:
        if _armed or _block_reason == "":
            _disarm("Belum arm")
        return
    if _armed or not rising:
        return
    if not bool(_report.get("ok", false)):
        var errors: Array = _report.get("errors", [])
        _block_reason = "Wiring: " + (str(errors[0]) if not errors.is_empty() else "belum dikonfigurasi")
    elif throttle >= 0.12:
        _block_reason = "Turunkan throttle ke bawah 12% dulu"
    else:
        reset_controllers()
        _armed = true
        _block_reason = ""

# Actual rates: center sensitivity + max rate + expo, hasil rad/s
func _rate(stick: float, axis: String) -> float:
    var r: Dictionary = _tuning["rates"][axis]
    var center: float = float(r.get("center", 200.0))
    var peak: float = float(r.get("max", 670.0))
    var expo: float = clampf(float(r.get("expo", 0.0)), 0.0, 1.0)
    var curve: float = absf(stick) * (pow(stick, 5.0) * expo + stick * (1.0 - expo))
    return deg_to_rad(stick * center + maxf(peak - center, 0.0) * curve)

func _stick(cmd: Dictionary, key: String) -> float:
    var v: float = clampf(float(cmd.get(key, 0.0)), -1.0, 1.0)
    var db: float = clampf(float(_tuning["stick_deadband"]), 0.0, 0.5)
    if absf(v) <= db:
        return 0.0
    return signf(v) * (absf(v) - db) / (1.0 - db)

func _level_rate(target: float, current: float, axis: String) -> float:
    var limit: float = deg_to_rad(float(_tuning["rates"][axis].get("max", 670.0)))
    return clampf(wrapf(target - current, -PI, PI) * float(_tuning["level_strength"]), -limit, limit)

func _climb_throttle(vz_target: float, vz: float, tilt_cos: float, dt: float) -> float:
    var correction: float = _pid_climb.update(vz_target, vz, dt)
    return clampf((float(_tuning["hover_throttle"]) + correction) / maxf(tilt_cos, 0.6), 0.0, 0.9)

func compute_motor_outputs(sensors: Dictionary, cmd: Dictionary, dt: float) -> Array:
    if _tuning.is_empty():
        configure({})
    var idle: Array = []
    idle.resize(_mixer.motor_count)
    idle.fill(0.0)
    if dt <= 0.0:
        return idle

    var signal_ok: bool = bool(sensors.get("signal_ok", true))
    var throttle: float = clampf(float(cmd.get("throttle", 0.0)), 0.0, 1.0)
    var pos: Vector3 = sensors.get("pos", Vector3.ZERO)
    var was_armed: bool = _armed
    if cmd.get("home_position") is Vector3:
        set_home_position(cmd["home_position"])
    _update_arming(cmd, throttle, signal_ok)
    if _armed and not was_armed and not _home_set and sensors.has("pos"):
        set_home_position(pos)

    var imu: Dictionary = _board.apply_mcu_characteristics(
        sensors.get("gyro_rad", Vector3.ZERO), sensors.get("accel", Vector3.ZERO), dt)
    var gyro: Vector3 = imu["gyro"]
    # Konversi dari konvensi Godot ke konvensi pilot
    var rate_roll: float = -gyro.z
    var rate_pitch: float = -gyro.x
    var rate_yaw: float = -gyro.y
    var roll: float = -float(sensors.get("roll_rad", 0.0))
    var pitch: float = -float(sensors.get("pitch_rad", 0.0))
    var heading: float = float(sensors.get("yaw_rad", 0.0))

    var alt: float = float(sensors.get("alt_m", pos.y))
    var vel: Vector3 = sensors.get("vel", Vector3.ZERO)
    var vz: float = vel.y
    if not sensors.has("vel") and _has_prev_alt:
        vz = (alt - _prev_alt) / dt
    _prev_alt = alt
    _has_prev_alt = true

    var raw_mode: Variant = cmd.get("flight_mode", cmd.get("mode", "ANGLE"))
    var requested: String = str(raw_mode).to_upper()
    if raw_mode is int or raw_mode is float:
        requested = ["ANGLE", "HORIZON", "ACRO"][clampi(int(raw_mode), 0, 2)]
    _mode = requested if requested in ["ACRO", "ANGLE", "HORIZON"] else "ANGLE"

    if not _armed:
        _debug = {"armed": false, "mode": _mode, "block_reason": _block_reason}
        return idle

    var failsafe: String = "" if signal_ok else str(_tuning["failsafe"]).to_upper()
    if failsafe == "DISARM":
        _disarm("Failsafe: sinyal hilang")
        return idle

    var can_rth: bool = _has_gps and _home_set and sensors.has("pos")
    var wants_rth: bool = failsafe == "RTH" or (signal_ok and bool(cmd.get("rth", false)))
    if wants_rth and can_rth:
        _mode = "RTH"
    elif failsafe != "":
        _mode = "LAND"

    var tilt_cos: float = cos(roll) * cos(pitch)
    var agl: float = float(sensors.get("agl_m", alt))
    var altitude_ok: bool = _has_baro or (_has_flow and agl < 8.0)
    var limit: float = deg_to_rad(clampf(float(_tuning["angle_limit_deg"]), 35.0, 45.0))
    var sp_roll: float = 0.0
    var sp_pitch: float = 0.0
    var sp_yaw: float = 0.0
    var thr: float = throttle

    if _mode == "RTH" or _mode == "LAND":
        var target_roll: float = 0.0
        var target_pitch: float = 0.0
        var vz_target: float = -0.8
        var landing: bool = true
        if _mode == "RTH":
            var delta: Vector3 = _home - pos
            delta.y = 0.0
            var safe_y: float = _home.y + float(_tuning["rth_altitude_m"])
            if delta.length() > 1.5:
                landing = false
                vz_target = clampf(safe_y - pos.y, -0.5, 2.0)
            var cruise: Vector3 = Vector3.ZERO
            if landing or pos.y > safe_y - 1.0:
                cruise = (delta * 0.6).limit_length(float(_tuning["rth_speed_ms"]))
            var accel_cmd: Vector3 = (cruise - Vector3(vel.x, 0.0, vel.z)) * 1.2
            var forward: Vector3 = Vector3(-sin(heading), 0.0, -cos(heading))
            var right: Vector3 = Vector3(cos(heading), 0.0, -sin(heading))
            target_pitch = clampf(accel_cmd.dot(forward) / 9.81, -0.35, 0.35)
            target_roll = clampf(accel_cmd.dot(right) / 9.81, -0.35, 0.35)
        sp_roll = _level_rate(target_roll, roll, "roll")
        sp_pitch = _level_rate(target_pitch, pitch, "pitch")
        # Failsafe selalu memakai kontrol laju turun, juga tanpa baro, agar tidak menghantam tanah.
        if _mode == "RTH" or altitude_ok or failsafe != "":
            thr = _climb_throttle(vz_target, vz, tilt_cos, dt)
        else:
            thr = float(_tuning["hover_throttle"]) * 0.9
        if landing:
            _landing_time += dt
            var height: float = pos.y - _home.y if _mode == "RTH" else agl
            # Batas waktu tidak boleh mematikan motor saat masih tinggi.
            if (height < 0.2 and absf(vz) < 0.3) or (_landing_time > 60.0 and height < 1.5) \
                    or _landing_time > 300.0:
                _disarm("Mendarat otomatis (%s)" % _mode)
                return idle
        _alt_hold = false
    else:
        _landing_time = 0.0
        var s_roll: float = _stick(cmd, "roll")
        var s_pitch: float = _stick(cmd, "pitch")
        sp_yaw = _rate(_stick(cmd, "yaw"), "yaw")
        if _mode == "ACRO":
            sp_roll = _rate(s_roll, "roll")
            sp_pitch = _rate(s_pitch, "pitch")
        else:
            sp_roll = _level_rate(s_roll * limit, roll, "roll")
            sp_pitch = _level_rate(s_pitch * limit, pitch, "pitch")
            if _mode == "HORIZON":
                var blend: float = smoothstep(0.3, 1.0, maxf(absf(s_roll), absf(s_pitch)))
                sp_roll = lerpf(sp_roll, _rate(s_roll, "roll"), blend)
                sp_pitch = lerpf(sp_pitch, _rate(s_pitch, "pitch"), blend)

        var hold: bool = _mode != "ACRO" and altitude_ok and agl > 0.3 and throttle >= 0.45 and throttle <= 0.55
        if hold:
            if not _alt_hold:
                _alt_target = alt
                _pid_climb.reset()
                _pid_climb.preload_integral(throttle * maxf(tilt_cos, 0.6) - float(_tuning["hover_throttle"]))
            thr = _climb_throttle(clampf((_alt_target - alt) * 1.2, -2.0, 2.0), vz, tilt_cos, dt)
        _alt_hold = hold

    # Cegah I-term menumpuk saat diam di tanah
    if thr < 0.05:
        _pid_roll.reset_integral()
        _pid_pitch.reset_integral()
        _pid_yaw.reset_integral()

    var out_roll: float = _pid_roll.update(sp_roll, rate_roll, dt)
    var out_pitch: float = _pid_pitch.update(sp_pitch, rate_pitch, dt)
    var out_yaw: float = _pid_yaw.update(sp_yaw, rate_yaw, dt)
    var motors: Array = _mixer.mix(thr, out_roll, out_pitch, out_yaw)

    _debug = {
        "armed": true, "mode": _mode, "throttle": thr, "alt_hold": _alt_hold,
        "setpoint": Vector3(sp_roll, sp_pitch, sp_yaw),
        "gyro": Vector3(rate_roll, rate_pitch, rate_yaw),
        "pid_out": Vector3(out_roll, out_pitch, out_yaw),
        "motors": motors.duplicate(), "batt_v": float(sensors.get("batt_v", 0.0)),
        "board": _board.get_status_label(),
    }
    return motors
