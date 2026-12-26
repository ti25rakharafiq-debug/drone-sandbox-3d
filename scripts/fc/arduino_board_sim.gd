class_name ArduinoBoardSim
extends RefCounted

const PROFILES: Dictionary = {
    "UNO": {"label": "Arduino Uno (ATmega328P 16MHz)", "loop_hz": 250.0, "latency": 0.016, "jitter": 0.35, "gyro_noise": 0.025, "accel_noise": 0.35},
    "F4": {"label": "STM32 F4 (168MHz)", "loop_hz": 4000.0, "latency": 0.002, "jitter": 0.05, "gyro_noise": 0.006, "accel_noise": 0.10},
    "H7": {"label": "STM32 H7 (480MHz)", "loop_hz": 8000.0, "latency": 0.0, "jitter": 0.0, "gyro_noise": 0.002, "accel_noise": 0.04},
}
const UNO_PINS: Array = ["D3", "D5", "D6", "D9", "D10", "D11", "D7", "D8"]
const STM_PINS: Array = ["B0", "B1", "A0", "A1", "A2", "A3", "B6", "B7"]

var motor_count: int = 4
var mcu_key: String = "F4"
var _wiring: Dictionary = {}
var _rng := RandomNumberGenerator.new()
var _queue: Array = []
var _time: float = 0.0
var _loop_timer: float = 0.0
var _held: Dictionary = {}

func configure(fc_part: Dictionary, wiring: Dictionary) -> void:
    _wiring = wiring.duplicate(true)
    var text: String = ""
    for key: String in ["mcu", "mcu_type", "id", "name"]:
        text += str(fc_part.get(key, "")).to_upper() + " "
    if "H7" in text:
        mcu_key = "H7"
    elif "UNO" in text or "NANO" in text or "ATMEGA" in text:
        mcu_key = "UNO"
    else:
        mcu_key = "F4"
    _rng.seed = 5005
    _queue.clear()
    _held = {}
    _time = 0.0
    _loop_timer = 0.0

func _pin_name(value: Variant) -> String:
    if value == null:
        return ""
    if value is int or value is float:
        return "D%d" % int(value) if int(value) >= 0 else ""
    var s: String = str(value).strip_edges().to_upper()
    return "D" + s if s.is_valid_int() else s

func validate_wiring() -> Dictionary:
    var errors: Array = []
    var warnings: Array = []
    var mapped: Dictionary = {}
    var used: Dictionary = {}
    var auto: bool = bool(_wiring.get("auto_wired", false))
    var defaults: Array = UNO_PINS if mcu_key == "UNO" else STM_PINS

    var imu: String = str(_wiring.get("imu_bus", "")).strip_edges().to_upper()
    if imu in ["", "NONE", "FALSE"]:
        if auto:
            imu = "I2C"
        else:
            errors.append("IMU belum terpasang (imu_bus)")
    if mcu_key == "UNO" and "I2C" in imu:
        used["A4"] = "IMU SDA"
        used["A5"] = "IMU SCL"

    var rx: String = _pin_name(_wiring.get("rx_pin"))
    if rx == "" and auto:
        rx = "D2" if mcu_key == "UNO" else "A10"
    if rx == "":
        errors.append("Receiver belum terhubung (rx_pin)")
    elif used.has(rx):
        errors.append("rx_pin %s bentrok dengan %s" % [rx, used[rx]])
    else:
        used[rx] = "RX"

    for i: int in motor_count:
        var label: String = "M%d" % (i + 1)
        var pin: String = _pin_name(_wiring.get("m%d_pin" % (i + 1)))
        if pin == "" and auto:
            for candidate: String in defaults:
                if not used.has(candidate):
                    pin = candidate
                    break
        if pin == "":
            errors.append(label + " belum punya pin")
            continue
        if used.has(pin):
            errors.append("%s: pin %s bentrok dengan %s" % [label, pin, used[pin]])
            continue
        used[pin] = label
        mapped[label] = pin
        if mcu_key == "UNO" and pin in ["D0", "D1"]:
            warnings.append(label + " memakai pin Serial (D0/D1), upload bisa gagal")

    if auto:
        warnings.append("auto_wired: pin kosong diisi otomatis")
    if mcu_key == "UNO":
        warnings.append("Uno: loop 250Hz, latensi dan noise lebih tinggi")
        if motor_count > 4:
            warnings.append("Uno kewalahan untuk lebih dari 4 motor")
    return {"ok": errors.is_empty(), "warnings": warnings, "errors": errors, "pwm_mapped": mapped}

func apply_mcu_characteristics(gyro_rad: Vector3, accel: Vector3, dt: float) -> Dictionary:
    var prof: Dictionary = PROFILES[mcu_key]
    var period: float = 1.0 / float(prof["loop_hz"])
    var gn: float = float(prof["gyro_noise"])
    var an: float = float(prof["accel_noise"])
    _time += dt
    _loop_timer += dt
    _queue.append({
        "t": _time,
        "gyro": gyro_rad + Vector3(_rng.randfn(0.0, gn), _rng.randfn(0.0, gn), _rng.randfn(0.0, gn)),
        "accel": accel + Vector3(_rng.randfn(0.0, an), _rng.randfn(0.0, an), _rng.randfn(0.0, an)),
    })
    var latency: float = float(prof["latency"]) * (1.0 + _rng.randf_range(-1.0, 1.0) * float(prof["jitter"]))
    var sample: Dictionary = _queue[0]
    while _queue.size() > 1 and float(_queue[1]["t"]) <= _time - latency:
        _queue.pop_front()
        sample = _queue[0]
    var updated: bool = _held.is_empty() or _loop_timer >= period
    if updated:
        _loop_timer = fmod(_loop_timer, period)
        _held = {"gyro": sample["gyro"], "accel": sample["accel"]}
    return {"gyro": _held["gyro"], "accel": _held["accel"], "updated": updated, "loop_dt": maxf(dt, period)}

func get_status_label() -> String:
    var prof: Dictionary = PROFILES[mcu_key]
    var state: String = "OK" if bool(validate_wiring()["ok"]) else "WIRING ERROR"
    return "%s | %d Hz | %s" % [prof["label"], int(prof["loop_hz"]), state]

func generate_arduino_sketch_preview(config: Dictionary) -> String:
    var count: int = int(config.get("motor_count", motor_count))
    var report: Dictionary = validate_wiring()
    var pins: Dictionary = report["pwm_mapped"]
    var tuning: Dictionary = config.get("tuning", {})
    var pid: Dictionary = tuning.get("pid", {})
    var mixer: RefCounted = preload("res://scripts/fc/motor_mixer.gd").new()
    mixer.build_matrix(config.get("motor_layout", []), bool(tuning.get("prop_direction_reversed", false)))

    var out: PackedStringArray = PackedStringArray()
    out.append("// Cuplikan untuk " + str(PROFILES[mcu_key]["label"]))
    for err: String in report["errors"]:
        out.append("// ERROR: " + err)
    out.append("#include <Wire.h>")
    out.append("#include <Servo.h>")
    out.append("")
    for i: int in count:
        var pin: String = str(pins.get("M%d" % (i + 1), ""))
        if pin == "":
            out.append("#error \"M%d belum punya pin\"" % (i + 1))
            continue
        if mcu_key == "UNO":
            out.append("const int M%d_PIN = %s;" % [i + 1, pin.trim_prefix("D")])
        else:
            out.append("const int M%d_PIN = P%s;" % [i + 1, pin])
        out.append("Servo esc%d;" % (i + 1))
    out.append("")
    for axis: String in ["roll", "pitch", "yaw"]:
        var g: Dictionary = pid.get(axis, {})
        var yaw: bool = axis == "yaw"
        out.append("float %s_P = %.4f, %s_I = %.4f, %s_D = %.4f;" % [
            axis, float(g.get("p", 0.2 if yaw else 0.12)),
            axis, float(g.get("i", 0.15)),
            axis, float(g.get("d", 0.0 if yaw else 0.002))])
    out.append("""
struct Pid { float i = 0, prev = 0; };
Pid pr, pp, py;

float runPid(Pid &s, float sp, float meas, float P, float I, float D, float dt) {
  float err = sp - meas;
  s.i = constrain(s.i + I * err * dt, -0.3, 0.3);
  float d = -(meas - s.prev) / dt;   // D pada measurement
  s.prev = meas;
  return constrain(P * err + s.i + D * d, -0.5, 0.5);
}
""")
    out.append("void setup() {")
    out.append("  Wire.begin();")
    out.append("  Wire.beginTransmission(0x68); Wire.write(0x6B); Wire.write(0); Wire.endTransmission();")
    for i: int in count:
        out.append("  esc%d.attach(M%d_PIN, 1000, 2000); esc%d.writeMicroseconds(1000);" % [i + 1, i + 1, i + 1])
    out.append("}")
    out.append("")
    out.append("// Panggil dari loop() setelah membaca gyro & receiver")
    out.append("void writeMotors(float t, float r, float p, float y) {")
    for i: int in mini(count, mixer.motor_count):
        out.append("  esc%d.writeMicroseconds(1000 + 1000 * constrain(%.3f*t + %.3f*r + %.3f*p + %.3f*y, 0.0, 1.0));" % [
            i + 1, mixer.throttle_mix[i], mixer.roll_mix[i], mixer.pitch_mix[i], mixer.yaw_mix[i]])
    out.append("}")
    return "\n".join(out)
