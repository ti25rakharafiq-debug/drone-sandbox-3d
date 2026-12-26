class_name AssemblyValidator
extends RefCounted
## Validasi rakitan. Semua angka fisika berasal dari PartsCatalog.compute_drone_metrics().

const MAX_BATTERY_OFFSET_M: float = 0.0601


static func to_vec3(value: Variant) -> Vector3:
	if value is Vector3:
		return value
	if value is Array and value.size() >= 3:
		return Vector3(float(value[0]), float(value[1]), float(value[2]))
	if value is Dictionary:
		return Vector3(float(value.get("x", 0.0)), float(value.get("y", 0.0)), float(value.get("z", 0.0)))
	return Vector3.ZERO


static func get_part(cfg: Dictionary, slot: String) -> Dictionary:
	var clean: Dictionary = DroneSpecs.sanitize_config(cfg)
	var key: String = PartsCatalog.resolve_slot(slot)
	return PartsCatalog.get_part(key, str(clean["parts"].get(key, "")))


static func motor_count(cfg: Dictionary) -> int:
	return int(DroneSpecs.sanitize_config(cfg)["motor_count"])


static func pin_keys(cfg: Dictionary) -> Array:
	return _keys_for(DroneSpecs.sanitize_config(cfg))


static func pin_conflicts(cfg: Dictionary) -> Dictionary:
	return _conflicts_for(DroneSpecs.sanitize_config(cfg))


static func _keys_for(clean: Dictionary) -> Array:
	var keys: Array = []
	for i in int(clean["motor_count"]):
		keys.append("m%d_pin" % (i + 1))
	keys.append_array(["imu_bus", "rx_pin", "vbat_adc"])
	if clean["parts"]["payload"] != "none":
		keys.append("payload_pin")
	return keys


static func _expand_pin(value: String, family: String) -> Array:
	if value == "WIFI":
		return []
	if value == "I2C":
		if family == "avr":
			return ["A4", "A5"]
		if family == "esp32":
			return ["GPIO21", "GPIO22"]
		return ["SDA", "SCL"]
	if value.begins_with("SPI") and family == "avr":
		return ["D10", "D11", "D12", "D13"]
	if value == "UART2_RX":
		return ["RX2"]
	return [value]


static func _conflicts_for(clean: Dictionary) -> Dictionary:
	var family: String = DroneSpecs.mcu_family(clean["parts"]["fc"])
	var used: Dictionary = {}
	for key in _keys_for(clean):
		var value: String = str(clean["wiring"].get(key, ""))
		if value.is_empty():
			continue
		for pin in _expand_pin(value, family):
			if not used.has(pin):
				used[pin] = []
			used[pin].append(key)
	var result: Dictionary = {}
	for pin in used:
		if used[pin].size() > 1:
			result[pin] = used[pin]
	return result


static func validate(cfg: Dictionary) -> Dictionary:
	var errors: Array[String] = []
	var warnings: Array[String] = []

	var raw_count: Variant = cfg.get("motor_count")
	if raw_count != null and not ((raw_count is int or raw_count is float) and DroneSpecs.MOTOR_COUNTS.has(int(raw_count))):
		errors.append("motor_count harus 4, 6, atau 8.")
	var clean: Dictionary = DroneSpecs.sanitize_config(cfg)
	var count: int = clean["motor_count"]
	var raw_layout: Variant = cfg.get("motor_layout")
	if raw_layout is Array and raw_layout.size() != count:
		warnings.append("motor_layout tidak cocok dengan %d motor; dibuat ulang otomatis." % count)

	var metrics: Dictionary = PartsCatalog.compute_drone_metrics(clean)
	if not metrics["valid"]:
		for message in metrics["errors"]:
			errors.append(str(message))
		return _report(errors, warnings, 0.0, _empty_stats())

	var parts: Dictionary = clean["parts"]
	var frame: Dictionary = PartsCatalog.get_part("frame", parts["frame"])
	var motor: Dictionary = PartsCatalog.get_part("motor", parts["motor"])
	var prop: Dictionary = PartsCatalog.get_part("propeller", parts["propeller"])
	var esc: Dictionary = PartsCatalog.get_part("esc", parts["esc"])
	var fc: Dictionary = PartsCatalog.get_part("fc", parts["fc"])
	var battery: Dictionary = PartsCatalog.get_part("battery", parts["battery"])
	var twr: float = metrics["twr"]
	var cells: int = battery["cells"]

	if twr < 1.15:
		errors.append("TWR %.2f < 1.15: drone gagal terbang." % twr)
	elif twr <= 1.5:
		warnings.append("TWR %.2f: drone terasa berat." % twr)
	if not metrics["prop_fits_frame"]:
		errors.append("Propeller %s terlalu besar untuk frame %s." % [prop["name"], frame["name"]])
	if not metrics["esc_voltage_ok"]:
		errors.append("Baterai %dS di luar rentang ESC %dS-%dS." % [cells, int(esc["min_s"]), int(esc["max_s"])])
	if not metrics["motor_voltage_ok"]:
		errors.append("Baterai %dS di luar rentang motor %dS-%dS." % [cells, int(motor["min_s"]), int(motor["max_s"])])
	if not metrics["frame_voltage_ok"]:
		warnings.append("Baterai %dS melebihi rekomendasi frame %dS." % [cells, int(frame["max_cells"])])
	if not metrics["esc_current_ok"]:
		warnings.append("Arus motor melebihi burst ESC.")
	if not metrics["battery_ok"]:
		warnings.append("Arus total %.0f A melebihi kemampuan baterai %.0f A." % [metrics["max_current_a"], metrics["battery_supply_a"]])
	if count != int(frame["motor_count"]):
		warnings.append("Frame dirancang untuk %d motor, dipasang %d." % [int(frame["motor_count"]), count])

	var wiring: Dictionary = clean["wiring"]
	for key in _keys_for(clean):
		if str(wiring.get(key, "")).is_empty():
			errors.append("Wiring belum dipetakan: %s." % key)
	var pins_available: Array = fc["pins_available"]
	for i in count:
		var pin: String = str(wiring.get("m%d_pin" % (i + 1), ""))
		if not pin.is_empty() and not pins_available.has(pin):
			errors.append("Motor %d memakai pin %s yang tidak tersedia di %s." % [i + 1, pin, fc["name"]])
	var conflicts: Dictionary = _conflicts_for(clean)
	for pin in conflicts:
		errors.append("Pin %s bentrok: %s." % [pin, ", ".join(PackedStringArray(conflicts[pin]))])

	var tuning: Dictionary = clean["tuning"]
	if tuning["flight_mode_default"] != "ANGLE" and not fc["supports_acro"]:
		warnings.append("%s tidak mendukung mode %s." % [fc["name"], tuning["flight_mode_default"]])
	if tuning["failsafe_action"] == "RTH" and not fc["supports_rth"]:
		warnings.append("%s tidak punya GPS untuk failsafe RTH." % fc["name"])

	var offset: Vector3 = to_vec3(clean["battery_offset"])
	if offset.length() > MAX_BATTERY_OFFSET_M:
		warnings.append("Offset baterai %.3f m > 0.06 m: CoM miring ekstrem." % offset.length())
	var mass: float = metrics["total_mass_kg"]
	var diagonal_mm: float = float(metrics["diagonal_m"]) * 1000.0
	var span_mm: float = diagonal_mm + float(prop["diameter_m"]) * 1000.0
	var stats: Dictionary = {
		"total_weight_g": mass * 1000.0,
		"max_thrust_n": float(metrics["max_thrust_n"]),
		"max_thrust_kgf": float(metrics["max_thrust_n"]) / PartsCatalog.GRAVITY,
		"twr": twr,
		"flight_time_min": float(metrics["flight_time_min"]),
		"nominal_voltage": float(metrics["nominal_voltage_v"]),
		"dimensions_mm": "diagonal %d, bentang %d" % [roundi(diagonal_mm), roundi(span_mm)],
		"max_current_a": float(metrics["max_current_a"]),
		"battery_supply_a": float(metrics["battery_supply_a"]),
		"com_offset": offset * (float(battery["mass_kg"]) / maxf(mass, 0.001)),
	}
	var score: float = 100.0 - errors.size() * 30.0 - warnings.size() * 8.0 - offset.length() * 400.0
	return _report(errors, warnings, clampf(score, 0.0, 100.0), stats)


static func _empty_stats() -> Dictionary:
	return {
		"total_weight_g": 0.0, "max_thrust_n": 0.0, "max_thrust_kgf": 0.0, "twr": 0.0,
		"flight_time_min": 0.0, "nominal_voltage": 0.0, "dimensions_mm": "-",
		"max_current_a": 0.0, "battery_supply_a": 0.0, "com_offset": Vector3.ZERO,
	}


static func _report(errors: Array[String], warnings: Array[String], score: float, stats: Dictionary) -> Dictionary:
	return {
		"can_fly": errors.is_empty(),
		"errors": errors,
		"warnings": warnings,
		"stability_score": score,
		"stats": stats,
	}
