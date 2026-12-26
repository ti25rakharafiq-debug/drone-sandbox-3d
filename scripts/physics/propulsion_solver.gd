class_name PropulsionSolver
extends RefCounted
## Model propulsi per rotor (SI). Frame lokal: +X kanan, +Y atas, -Z depan.

const RHO0: float = 1.225
const SCALE_HEIGHT: float = 8500.0

var motor_positions: Array = []
var motor_dirs: Array = []
var prop_diameter: float = 0.127
var prop_pitch: float = 0.109
var k_t: float = 1.0e-6
var k_q: float = 1.0e-8
var kv: float = 1950.0
var motor_res: float = 0.08
var motor_tau: float = 0.035
var idle_current: float = 0.5
var loss_w: float = 4.0
var esc_eff: float = 0.90
var burst_a: float = 50.0
var drag_cd: float = 1.0
var cross_section: float = 0.012
var linear_drag: float = 0.05

var _omega: Array = []
var _time: float = 0.0

static func num(d: Dictionary, keys: Array, def: float) -> float:
	for k in keys:
		if d.has(k):
			var v: Variant = d[k]
			if typeof(v) == TYPE_FLOAT or typeof(v) == TYPE_INT:
				if is_finite(float(v)):
					return float(v)
	return def

static func air_density(altitude: float) -> float:
	return RHO0 * exp(-clampf(altitude, -500.0, 30000.0) / SCALE_HEIGHT)

func setup(positions: Array, dirs: Array, frame: Dictionary, motor: Dictionary, prop: Dictionary, esc: Dictionary) -> void:
	motor_positions = positions.duplicate()
	motor_dirs = dirs.duplicate()
	prop_diameter = num(prop, ["diameter_m"], num(prop, ["diameter_in", "size_in", "diameter_inch", "diameter"], 5.0) * 0.0254)
	prop_diameter = clampf(prop_diameter, 0.03, 1.0)
	prop_pitch = num(prop, ["pitch_m"], num(prop, ["pitch_in", "pitch_inch", "pitch"], 4.3) * 0.0254)
	prop_pitch = clampf(prop_pitch, 0.01, 0.6)
	var ct: float = num(prop, ["ct"], 0.12)
	var cp: float = num(prop, ["cp"], 0.06)
	k_t = num(prop, ["k_t", "kt"], ct * RHO0 * pow(prop_diameter, 4.0) / (4.0 * PI * PI))
	k_q = num(prop, ["k_q", "kq"], cp * RHO0 * pow(prop_diameter, 5.0) / (8.0 * PI * PI * PI))
	kv = clampf(num(motor, ["kv", "KV"], 1950.0), 50.0, 30000.0)
	motor_res = clampf(num(motor, ["resistance_ohm", "r_ohm"], 0.08), 0.005, 2.0)
	var motor_mass: float = num(motor, ["mass_kg"], num(motor, ["mass_g", "weight_g"], 32.0) * 0.001)
	motor_tau = clampf(num(motor, ["motor_tau_sec", "tau_sec"], 0.025 + (prop_diameter - 0.076) * 0.2 + motor_mass * 0.1), 0.025, 0.09)
	idle_current = num(motor, ["idle_current_a", "i_idle_a"], 0.5)
	loss_w = num(motor, ["loss_w"], 4.0)
	esc_eff = clampf(num(esc, ["efficiency", "eta"], 0.90), 0.5, 0.99)
	burst_a = maxf(num(esc, ["burst_a", "burst_current_a"], 50.0), 1.0)
	drag_cd = num(frame, ["drag_cd", "cd"], 1.0)
	cross_section = num(frame, ["cross_section", "cross_section_m2"], 0.012)
	linear_drag = num(frame, ["linear_drag"], 0.05)
	reset()

func reset() -> void:
	_omega = []
	for i in range(motor_positions.size()):
		_omega.append(0.0)
	_time = 0.0

## state: basis, velocity (world), angular_velocity (world), wind (world), altitude, v_loaded,
## armed, com_offset (world), ground_dist (Array m), motor_health (Array), prop_health (Array)
func step(dt: float, throttles: Array, state: Dictionary) -> Array:
	var out: Array = []
	var basis: Basis = state.get("basis", Basis.IDENTITY)
	var vel: Vector3 = state.get("velocity", Vector3.ZERO)
	var ang: Vector3 = state.get("angular_velocity", Vector3.ZERO)
	var wind: Vector3 = state.get("wind", Vector3.ZERO)
	var com_off: Vector3 = state.get("com_offset", Vector3.ZERO)
	var altitude: float = state.get("altitude", 0.0)
	var volts: float = maxf(state.get("v_loaded", 0.0), 0.0)
	var armed: bool = state.get("armed", false)
	var ground: Array = state.get("ground_dist", [])
	var m_health: Array = state.get("motor_health", [])
	var p_health: Array = state.get("prop_health", [])
	var density_ratio: float = air_density(altitude) / RHO0
	var up: Vector3 = basis.y.normalized()
	var kv_rad: float = kv * TAU / 60.0

	for i in range(motor_positions.size()):
		var local_pos: Vector3 = motor_positions[i]
		var dir: int = motor_dirs[i]
		var mh: float = 1.0 if i >= m_health.size() else float(m_health[i])
		var ph: float = 1.0 if i >= p_health.size() else float(p_health[i])
		var cmd: float = 0.0
		if armed and i < throttles.size():
			cmd = float(throttles[i])
		if not is_finite(cmd):
			cmd = 0.0
		cmd = clampf(cmd, 0.0, 1.0)

		# Kurva beban: w + Kv^2*R*kQ*w^2 = Kv*V
		var v_motor: float = cmd * volts * mh
		var a: float = kv_rad * kv_rad * motor_res * k_q * density_ratio
		var target: float = kv_rad * v_motor
		if a > 1.0e-12:
			target = (-1.0 + sqrt(1.0 + 4.0 * a * kv_rad * v_motor)) / (2.0 * a)
		var omega: float = _omega[i]
		omega += (target - omega) * (1.0 - exp(-dt / motor_tau))
		if not is_finite(omega) or mh <= 0.01:
			omega = 0.0
		omega = clampf(omega, 0.0, 20000.0)
		_omega[i] = omega

		var thrust: float = k_t * density_ratio * omega * omega * ph

		# Ground effect hingga +22% di bawah 1.5x diameter
		var limit: float = 1.5 * prop_diameter
		if i < ground.size():
			var h: float = ground[i]
			if h >= 0.0 and h < limit:
				var near: float = 1.0 - h / limit
				thrust *= 1.0 + 0.22 * near * near

		# Inflow reduction saat naik cepat searah sumbu rotor
		var r_world: Vector3 = basis * local_pos - com_off
		var v_axial: float = (vel + ang.cross(r_world) - wind).dot(up)
		var pitch_speed: float = prop_pitch * omega / TAU
		if v_axial > 0.0 and pitch_speed > 0.1:
			thrust *= clampf(1.0 - 0.7 * v_axial / pitch_speed, 0.25, 1.0)

		var torque: float = float(dir) * k_q * density_ratio * omega * omega
		var current: float = 0.0
		if armed and volts > 1.0 and mh > 0.01:
			current = maxf(idle_current, (absf(torque) * omega + loss_w * cmd) / (volts * esc_eff))
			current = minf(current, burst_a)

		out.append({
			"thrust_n": thrust,
			"torque_nm": torque,
			"rpm": omega * 60.0 / TAU,
			"current_a": current,
			"local_pos": local_pos,
			"dir": dir
		})
	return out

## Angin per ketinggian (profil pangkat) + gust turbulence
func wind_at(base_wind: Vector3, height: float, dt: float) -> Vector3:
	_time += dt
	var strength: float = base_wind.length()
	if strength < 0.01:
		return Vector3.ZERO
	var profile: float = clampf(pow(maxf(height, 0.5) / 10.0, 0.2), 0.4, 1.8)
	var gust := Vector3(
		sin(_time * 1.7) + 0.5 * sin(_time * 4.3 + 1.0),
		0.4 * sin(_time * 2.9 + 2.0),
		sin(_time * 1.3 + 4.0) + 0.5 * sin(_time * 5.1))
	return base_wind * profile + gust * strength * 0.12

## Drag kuadratik + linear, anisotropik pada sumbu lokal
func body_drag(basis: Basis, velocity: Vector3, wind: Vector3, altitude: float) -> Vector3:
	var rel: Vector3 = basis.inverse() * (velocity - wind)
	var q: float = 0.5 * air_density(altitude) * drag_cd * cross_section
	var f := Vector3(
		-q * rel.x * absf(rel.x),
		-q * 2.2 * rel.y * absf(rel.y),
		-q * rel.z * absf(rel.z))
	f -= rel * linear_drag
	return basis * f
