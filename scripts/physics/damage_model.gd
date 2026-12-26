class_name DamageModel
extends RefCounted
## Integritas komponen 0..1 dan dampak benturan.

var motor_count: int = 4
var parts: Dictionary = {}
var _layout: Array = []
var _time: float = 0.0

func _init() -> void:
	reset(4)

func reset(motor_count_in: int) -> void:
	motor_count = clampi(motor_count_in, 1, 8)
	parts = {"frame": 1.0, "battery": 1.0, "esc": 1.0, "camera": 1.0}
	for i in range(8):
		parts["motor_%d" % i] = 1.0
		parts["prop_%d" % i] = 1.0
	_layout = []
	for i in range(motor_count):
		var ang: float = TAU * (float(i) + 0.5) / float(motor_count)
		_layout.append(Vector3(sin(ang), 0.0, -cos(ang)) * 0.11)

func set_layout(positions: Array) -> void:
	_layout = positions.duplicate()

func _hurt(key: String, amount: float, damaged: Array) -> void:
	if amount <= 0.001:
		return
	parts[key] = clampf(float(parts[key]) - amount, 0.0, 1.0)
	damaged.append(key)

func apply_collision(local_pos: Vector3, impact_speed: float, total_mass_kg: float, has_bumper: bool) -> Dictionary:
	var damaged: Array = []
	if not is_finite(impact_speed) or not local_pos.is_finite():
		return {"energy_j": 0.0, "severity": 0.0, "damaged": damaged, "destroyed": is_destroyed()}
	var speed: float = clampf(impact_speed, 0.0, 200.0)
	var energy: float = 0.5 * maxf(total_mass_kg, 0.05) * speed * speed
	if has_bumper and speed < 8.0:
		energy *= 0.4
	var severity: float = 0.0
	if speed > 2.5:
		severity = clampf((energy - 3.0) / 60.0, 0.0, 1.0)
	if severity > 0.0:
		var nearest: int = 0
		var best: float = INF
		for i in range(mini(_layout.size(), motor_count)):
			var p: Vector3 = _layout[i]
			var dist: float = p.distance_squared_to(local_pos)
			if dist < best:
				best = dist
				nearest = i
		_hurt("prop_%d" % nearest, severity * 1.4, damaged)
		_hurt("motor_%d" % nearest, severity * 0.8, damaged)
		_hurt("frame", severity * 0.5, damaged)
		if local_pos.z < -0.03 and absf(local_pos.x) < 0.08:
			_hurt("camera", severity, damaged)
		if Vector2(local_pos.x, local_pos.z).length() < 0.07:
			_hurt("battery", severity * 0.7, damaged)
			_hurt("esc", severity * 0.4, damaged)
	return {
		"energy_j": energy,
		"severity": severity,
		"damaged": damaged,
		"destroyed": is_destroyed(),
		"battery_warning": float(parts["battery"]) < 0.4,
		"battery_smoke": float(parts["battery"]) < 0.2
	}

func is_destroyed() -> bool:
	return float(parts["frame"]) <= 0.05 or float(parts["battery"]) <= 0.05

func get_component(key: String) -> float:
	return float(parts.get(key, 0.0))

func get_overall_integrity() -> float:
	var motors: float = 0.0
	var props: float = 0.0
	for i in range(motor_count):
		motors += get_motor_health(i)
		props += get_prop_health(i)
	var n: float = float(motor_count)
	return clampf(0.35 * float(parts["frame"]) + 0.2 * motors / n + 0.2 * props / n
		+ 0.1 * float(parts["battery"]) + 0.1 * float(parts["esc"]) + 0.05 * float(parts["camera"]), 0.0, 1.0)

func get_motor_health(idx: int) -> float:
	if idx < 0 or idx >= motor_count:
		return 0.0
	# Arm (bagian frame) rusak ikut membatasi output motor
	var arm: float = lerpf(0.6, 1.0, clampf(float(parts["frame"]) * 2.0, 0.0, 1.0))
	return float(parts["motor_%d" % idx]) * arm

func get_prop_health(idx: int) -> float:
	if idx < 0 or idx >= motor_count:
		return 0.0
	return float(parts["prop_%d" % idx])

func advance(dt: float) -> void:
	_time = fmod(_time + dt, 1000.0)

func get_vibration_torque() -> Vector3:
	var bent: float = 0.0
	for i in range(motor_count):
		var h: float = get_prop_health(i)
		if h > 0.02:
			bent += 1.0 - h
	if bent <= 0.001:
		return Vector3.ZERO
	return Vector3(sin(_time * 233.0), 0.4 * sin(_time * 177.0 + 1.3), cos(_time * 211.0)) * minf(bent, 2.0) * 0.03
