class_name PidAxis
extends RefCounted

var kp: float = 0.0
var ki: float = 0.0
var kd: float = 0.0
var output_limit: float = 1.0
var integral_limit: float = 0.3
var deadband: float = 0.0
var d_cutoff_hz: float = 40.0

var _i_term: float = 0.0
var _d_filtered: float = 0.0
var _prev_measured: float = 0.0
var _has_prev: bool = false

func set_gains(p: float, i: float, d: float) -> void:
    kp = maxf(p, 0.0)
    ki = maxf(i, 0.0)
    kd = maxf(d, 0.0)

func set_limits(out_limit: float, i_limit: float) -> void:
    output_limit = absf(out_limit)
    integral_limit = absf(i_limit)
    _i_term = clampf(_i_term, -integral_limit, integral_limit)

func reset() -> void:
    _i_term = 0.0
    _d_filtered = 0.0
    _has_prev = false

func reset_integral() -> void:
    _i_term = 0.0

func preload_integral(value: float) -> void:
    _i_term = clampf(value, -integral_limit, integral_limit)

func update(setpoint: float, measured: float, dt: float) -> float:
    if dt <= 0.0:
        return 0.0
    var error: float = setpoint - measured
    if absf(error) <= deadband:
        error = 0.0
    else:
        error -= signf(error) * deadband

    # D pada measurement: lompatan setpoint tidak menimbulkan derivative kick
    var d_raw: float = 0.0
    if _has_prev:
        d_raw = -(measured - _prev_measured) / dt
    _prev_measured = measured
    _has_prev = true
    var rc: float = 1.0 / (TAU * maxf(d_cutoff_hz, 1.0))
    _d_filtered += (dt / (rc + dt)) * (d_raw - _d_filtered)

    var p_term: float = kp * error
    var d_term: float = kd * _d_filtered
    var candidate: float = clampf(_i_term + ki * error * dt, -integral_limit, integral_limit)
    var unsat: float = p_term + candidate + d_term
    # Anti-windup: jangan integrasi kalau output jenuh ke arah error
    if absf(unsat) <= output_limit or signf(unsat) != signf(error):
        _i_term = candidate
    return clampf(p_term + _i_term + d_term, -output_limit, output_limit)
