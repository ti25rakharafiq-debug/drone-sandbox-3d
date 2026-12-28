class_name BatteryThermalSim
extends RefCounted
## SoC (Coulomb counting), OCV non-linear, voltage sag, dan suhu ESC/motor.

const AMBIENT_C: float = 28.0
const OCV_CURVE: Array = [
	[0.00, 3.00], [0.05, 3.30], [0.20, 3.62], [0.35, 3.70], [0.50, 3.78],
	[0.70, 3.92], [0.80, 3.99], [0.90, 4.08], [1.00, 4.20]
]

var soc: float = 1.0
var cells: int = 4
var capacity_ah: float = 1.5
var r_int_total: float = 0.022
var esc_continuous_a: float = 40.0
var esc_temp_c: float = AMBIENT_C
var motor_temp_c: float = AMBIENT_C
var esc_burned: bool = false
var health: float = 1.0
var current_a: float = 0.0
var v_ocv: float = 16.8
var v_loaded: float = 16.8
var mah_used: float = 0.0

static func _num(d: Dictionary, keys: Array, def: float) -> float:
	for k in keys:
		if d.has(k):
			var v: Variant = d[k]
			if typeof(v) == TYPE_FLOAT or typeof(v) == TYPE_INT:
				if is_finite(float(v)):
					return float(v)
	return def

static func ocv_per_cell(charge: float) -> float:
	var s: float = clampf(charge, 0.0, 1.0)
	for i in range(1, OCV_CURVE.size()):
		if s <= float(OCV_CURVE[i][0]):
			var t: float = inverse_lerp(float(OCV_CURVE[i - 1][0]), float(OCV_CURVE[i][0]), s)
			return lerpf(float(OCV_CURVE[i - 1][1]), float(OCV_CURVE[i][1]), t)
	return 4.20

func reset(batt_part: Dictionary, esc_part: Dictionary) -> void:
	cells = clampi(int(_num(batt_part, ["cells", "cell_count", "s"], 4.0)), 1, 14)
	capacity_ah = _num(batt_part, ["capacity_ah"], _num(batt_part, ["capacity_mah", "mah"], 1500.0) * 0.001)
	capacity_ah = maxf(capacity_ah, 0.05)
	var default_r: float = 0.004 * float(cells) + 0.006
	r_int_total = _num(batt_part, ["r_int_total_ohm", "r_int_ohm"], _num(batt_part, ["r_int_mohm"], default_r * 1000.0) * 0.001)
	r_int_total = clampf(r_int_total, 0.001, 1.0)
	esc_continuous_a = maxf(_num(esc_part, ["continuous_a", "current_a", "rating_a"], 40.0), 1.0)
	soc = 1.0
	esc_temp_c = AMBIENT_C
	motor_temp_c = AMBIENT_C
	esc_burned = false
	health = 1.0
	current_a = 0.0
	mah_used = 0.0
	v_ocv = ocv_per_cell(1.0) * float(cells)
	v_loaded = v_ocv

func set_health(value: float) -> void:
	health = clampf(value, 0.0, 1.0)

## max_esc_a: rating kontinu TOTAL (rating per channel x jumlah motor)
func step(dt: float, current_draw_a: float, airspeed_ms: float, max_esc_a: float) -> Dictionary:
	dt = clampf(dt, 0.0, 0.05)
	var amps: float = current_draw_a if is_finite(current_draw_a) else 0.0
	amps = clampf(amps, 0.0, 2000.0)
	if soc <= 0.0:
		amps = 0.0
	current_a = amps
	soc = clampf(soc - amps * dt / (capacity_ah * 3600.0), 0.0, 1.0)
	mah_used += amps * dt / 3.6
	v_ocv = ocv_per_cell(soc) * float(cells)
	var resistance: float = r_int_total * (1.0 + (1.0 - health) * 3.0)
	v_loaded = clampf(v_ocv - amps * resistance, 0.0, v_ocv)

	var ratio: float = clampf(amps / maxf(max_esc_a, 1.0), 0.0, 4.0)
	var air: float = absf(airspeed_ms) if is_finite(airspeed_ms) else 0.0
	var cooling: float = 0.06 + 0.006 * minf(air, 40.0) + 0.03 * minf(ratio * 3.0, 1.0)
	esc_temp_c += (6.0 * ratio * ratio - cooling * (esc_temp_c - AMBIENT_C)) * dt
	motor_temp_c += (5.0 * ratio * ratio - cooling * (motor_temp_c - AMBIENT_C)) * dt
	esc_temp_c = clampf(esc_temp_c, AMBIENT_C, 250.0)
	motor_temp_c = clampf(motor_temp_c, AMBIENT_C, 250.0)
	if esc_temp_c > 115.0:
		esc_burned = true
	return get_state()

func get_throttle_limit() -> float:
	if esc_burned or soc <= 0.0:
		return 0.0
	var limit: float = 1.0
	if esc_temp_c > 100.0:
		limit = lerpf(1.0, 0.5, clampf((esc_temp_c - 100.0) / 15.0, 0.0, 1.0))
	if v_loaded / float(cells) < 3.0:
		limit = minf(limit, 0.5)
	return limit

func get_state() -> Dictionary:
	var out: Dictionary = {}
	v37_fill_state(out)
	return out

func v37_fill_state(out: Dictionary) -> void:
	var per_cell: float = v_loaded / float(cells)
	out["soc"] = soc
	out["cells"] = cells
	out["v_ocv"] = v_ocv
	out["v_loaded"] = v_loaded
	out["cell_v"] = per_cell
	out["current_a"] = current_a
	out["mah_used"] = mah_used
	out["esc_temp_c"] = esc_temp_c
	out["motor_temp_c"] = motor_temp_c
	out["esc_burned"] = esc_burned
	out["low_voltage"] = per_cell < 3.3
	out["cutoff"] = per_cell < 3.0
	out["thermal_throttle"] = esc_temp_c > 100.0
	out["battery_warning"] = health < 0.4
	out["battery_smoking"] = health < 0.2
