class_name DroneSpecs
extends RefCounted
## Default, sanitasi, dan validasi schema DroneConfig.

const PRESET_PRICES: Dictionary = {
    "custom": 0,
    "tier_100k": 100000,
    "tier_500k": 500000,
    "tier_2m": 2000000,
    "tier_5m": 5000000,
    "tier_12m": 12000000,
    "tier_25m": 25000000,
}
const DEFAULT_PARTS: Dictionary = {
    "frame": "frame_quad_5in",
    "motor": "motor_2207",
    "propeller": "prop_5043",
    "esc": "esc_4in1_45a",
    "fc": "fc_f405",
    "battery": "lipo_4s_1500",
    "camera": "cam_fpv",
    "vtx": "vtx_analog",
    "receiver": "rx_elrs",
    "payload": "none",
}
const WIRING_DEFAULTS: Dictionary = {
    "m1_pin": "M1",
    "m2_pin": "M2",
    "m3_pin": "M3",
    "m4_pin": "M4",
    "m5_pin": "M5",
    "m6_pin": "M6",
    "imu_bus": "SPI1",
    "rx_pin": "UART2_RX",
    "payload_pin": "AUX1",
    "vbat_adc": "ADC1",
}
const MOTOR_COUNTS: Array[int] = [4, 6, 8]
const FAILSAFE_ACTIONS: Array[String] = ["LAND", "DROP", "RTH"]
const TUNING_KEYS: Array[String] = [
    "flight_mode_default", "pid_roll", "pid_pitch", "pid_yaw", "rates", "expo",
    "hover_throttle_trim", "prop_direction_reversed", "failsafe_action",
    "low_batt_volt_per_cell",
]
const REQUIRED_KEYS: Array[String] = [
    "id", "name", "preset_tier", "price_ref_idr", "parts", "motor_count",
    "motor_layout", "battery_offset", "wiring", "tuning",
]
const DEFAULT_ARM_M: float = 0.11
const DEFAULT_PROP_Y_M: float = 0.02


static func make_default_config() -> Dictionary:
    var wiring: Dictionary = WIRING_DEFAULTS.duplicate()
    wiring["auto_wired"] = true
    return {
        "id": "cfg_" + NetProtocol.generate_token(),
        "name": "Drone Baru",
        "preset_tier": "custom",
        "price_ref_idr": 0,
        "parts": DEFAULT_PARTS.duplicate(),
        "motor_count": 4,
        "motor_layout": generate_quad_layout(DEFAULT_ARM_M, DEFAULT_PROP_Y_M, false),
        "battery_offset": [0.0, 0.0, 0.0],
        "wiring": wiring,
        "tuning": _default_tuning(),
    }


static func _default_tuning() -> Dictionary:
    return {
        "flight_mode_default": "ANGLE",
        "pid_roll": {"p": 45.0, "i": 80.0, "d": 30.0},
        "pid_pitch": {"p": 47.0, "i": 84.0, "d": 32.0},
        "pid_yaw": {"p": 45.0, "i": 80.0, "d": 0.0},
        "rates": {"roll": 670.0, "pitch": 670.0, "yaw": 500.0},
        "expo": {"roll": 0.2, "pitch": 0.2, "yaw": 0.1},
        "hover_throttle_trim": 0.0,
        "prop_direction_reversed": false,
        "failsafe_action": "LAND",
        "low_batt_volt_per_cell": 3.5,
    }


static func _motor(idx: int, x: float, y: float, z: float, dir: int) -> Dictionary:
    return {"idx": idx, "pos": [x, y, z], "dir": dir, "pin": "M%d" % idx}


## Urutan Betaflight: M1 belakang kanan, M2 depan kanan,
## M3 belakang kiri, M4 depan kiri. arm_len_m = jarak pusat ke motor.
static func generate_quad_layout(arm_len_m: float, prop_y_m: float, is_props_out: bool) -> Array:
    var d: float = arm_len_m * sqrt(0.5)
    var s: int = -1 if is_props_out else 1
    return [
        _motor(1, d, prop_y_m, d, -s),
        _motor(2, d, prop_y_m, -d, s),
        _motor(3, -d, prop_y_m, d, s),
        _motor(4, -d, prop_y_m, -d, -s),
    ]


static func _radial_layout(count: int, start_deg: float, arm_len_m: float, prop_y_m: float) -> Array:
    var layout: Array = []
    var step_deg: float = 360.0 / float(count)
    for i: int in count:
        var angle: float = deg_to_rad(start_deg + step_deg * float(i))
        var dir: int = 1 if i % 2 == 0 else -1
        layout.append(_motor(i + 1, arm_len_m * sin(angle), prop_y_m, -arm_len_m * cos(angle), dir))
    return layout


static func generate_hexa_layout(arm_len_m: float, prop_y_m: float) -> Array:
    return _radial_layout(6, 30.0, arm_len_m, prop_y_m)


static func generate_octo_layout(arm_len_m: float, prop_y_m: float) -> Array:
    return _radial_layout(8, 22.5, arm_len_m, prop_y_m)


static func _layout_for(count: int, props_out: bool) -> Array:
    if count == 4:
        return generate_quad_layout(DEFAULT_ARM_M, DEFAULT_PROP_Y_M, props_out)
    var layout: Array = []
    if count == 6:
        layout = generate_hexa_layout(0.16, DEFAULT_PROP_Y_M)
    else:
        layout = generate_octo_layout(0.2, DEFAULT_PROP_Y_M)
    if props_out:
        for motor: Dictionary in layout:
            var dir: int = motor["dir"]
            motor["dir"] = -dir
    return layout


static func _is_number(value: Variant) -> bool:
    if value is int:
        return true
    if value is float:
        var number: float = value
        return is_finite(number)
    return false


static func _is_vec3(value: Variant) -> bool:
    var arr: Array = NetProtocol.read_array(value)
    return arr.size() == 3 and _is_number(arr[0]) and _is_number(arr[1]) and _is_number(arr[2])


static func _vec3(value: Variant, limit: float) -> Array:
    var out: Array = [0.0, 0.0, 0.0]
    var arr: Array = NetProtocol.read_array(value)
    if arr.size() == 3:
        for i: int in 3:
            out[i] = NetProtocol.read_float(arr[i], 0.0, -limit, limit)
    return out


static func _is_motor(value: Variant) -> bool:
    var motor: Dictionary = NetProtocol.read_dict(value)
    if not _is_number(motor.get("idx")) or not _is_vec3(motor.get("pos")):
        return false
    if not _is_number(motor.get("dir")):
        return false
    return is_equal_approx(absf(NetProtocol.read_float(motor.get("dir"), 0.0, -2.0, 2.0)), 1.0)


static func _sanitize_layout(value: Variant, count: int, wiring: Dictionary, props_out: bool) -> Array:
    var source: Array = NetProtocol.read_array(value)
    var valid: bool = source.size() == count
    if valid:
        for item: Variant in source:
            if not _is_motor(item):
                valid = false
                break
    if not valid:
        source = _layout_for(count, props_out)
    var out: Array = []
    for i: int in count:
        var motor: Dictionary = NetProtocol.read_dict(source[i])
        var idx: int = i + 1
        var default_pin: String = NetProtocol.read_string(wiring.get("m%d_pin" % idx), "M%d" % idx, 24)
        var pin: String = default_pin
        if valid:
            pin = NetProtocol.read_string(motor.get("pin"), default_pin, 24)
        out.append({
            "idx": idx,
            "pos": _vec3(motor.get("pos"), 2.0),
            "dir": 1 if NetProtocol.read_float(motor.get("dir"), 1.0, -1.0, 1.0) > 0.0 else -1,
            "pin": pin,
        })
    return out


static func _sanitize_axes(value: Variant, defaults: Dictionary, hi: float) -> Dictionary:
    var source: Dictionary = NetProtocol.read_dict(value)
    var out: Dictionary = {}
    for key: String in defaults:
        var fallback: float = defaults[key]
        out[key] = NetProtocol.read_float(source.get(key), fallback, 0.0, hi)
    return out


static func _sanitize_tuning(value: Variant) -> Dictionary:
    var src: Dictionary = NetProtocol.read_dict(value)
    var def: Dictionary = _default_tuning()
    var failsafe: String = NetProtocol.read_string(src.get("failsafe_action"), "LAND", 8).to_upper()
    if not FAILSAFE_ACTIONS.has(failsafe):
        failsafe = "LAND"
    return {
        "flight_mode_default": NetProtocol.read_mode(src.get("flight_mode_default")),
        "pid_roll": _sanitize_axes(src.get("pid_roll"), def["pid_roll"], 500.0),
        "pid_pitch": _sanitize_axes(src.get("pid_pitch"), def["pid_pitch"], 500.0),
        "pid_yaw": _sanitize_axes(src.get("pid_yaw"), def["pid_yaw"], 500.0),
        "rates": _sanitize_axes(src.get("rates"), def["rates"], 2000.0),
        "expo": _sanitize_axes(src.get("expo"), def["expo"], 1.0),
        "hover_throttle_trim": NetProtocol.read_float(src.get("hover_throttle_trim"), 0.0, -0.5, 0.5),
        "prop_direction_reversed": NetProtocol.read_bool(src.get("prop_direction_reversed")),
        "failsafe_action": failsafe,
        "low_batt_volt_per_cell": NetProtocol.read_float(src.get("low_batt_volt_per_cell"), 3.5, 2.8, 4.0),
    }


static func sanitize_config(raw: Dictionary) -> Dictionary:
    var cfg: Dictionary = make_default_config()
    var default_id: String = cfg["id"]
    var id: String = NetProtocol.read_string(raw.get("id"), default_id, 48).strip_edges()
    cfg["id"] = default_id if id.is_empty() else id
    var title: String = NetProtocol.read_string(raw.get("name"), "Drone Baru", 48).strip_edges()
    cfg["name"] = "Drone Baru" if title.is_empty() else title

    var tier: String = NetProtocol.read_string(raw.get("preset_tier"), "custom", 16)
    if not PRESET_PRICES.has(tier):
        tier = "custom"
    cfg["preset_tier"] = tier
    var tier_price: int = PRESET_PRICES[tier]
    cfg["price_ref_idr"] = NetProtocol.read_int(raw.get("price_ref_idr"), tier_price, 0, 2000000000)

    var raw_parts: Dictionary = NetProtocol.read_dict(raw.get("parts"))
    var parts: Dictionary = {}
    for key: String in DEFAULT_PARTS:
        var fallback: String = DEFAULT_PARTS[key]
        parts[key] = NetProtocol.read_string(raw_parts.get(key), fallback, 48)
    cfg["parts"] = parts

    var layout_size: int = NetProtocol.read_array(raw.get("motor_layout")).size()
    var inferred: int = layout_size if MOTOR_COUNTS.has(layout_size) else 4
    var count: int = NetProtocol.read_int(raw.get("motor_count"), inferred, 0, 16)
    if not MOTOR_COUNTS.has(count):
        count = inferred
    cfg["motor_count"] = count

    var raw_wiring: Dictionary = NetProtocol.read_dict(raw.get("wiring"))
    var wiring: Dictionary = {}
    for key: String in WIRING_DEFAULTS:
        var fallback: String = WIRING_DEFAULTS[key]
        wiring[key] = NetProtocol.read_string(raw_wiring.get(key), fallback, 24)
    wiring["auto_wired"] = NetProtocol.read_bool(raw_wiring.get("auto_wired"), true)
    cfg["wiring"] = wiring

    var tuning: Dictionary = _sanitize_tuning(raw.get("tuning"))
    cfg["tuning"] = tuning
    var props_out: bool = tuning["prop_direction_reversed"]
    cfg["motor_layout"] = _sanitize_layout(raw.get("motor_layout"), count, wiring, props_out)
    cfg["battery_offset"] = _vec3(raw.get("battery_offset"), 0.5)
    return cfg


static func serialize_to_json(cfg: Dictionary) -> String:
    return JSON.stringify(sanitize_config(cfg), "\t")


static func deserialize_from_json(text: String) -> Dictionary:
    var json: JSON = JSON.new()
    if json.parse(text) != OK:
        return {}
    var data: Dictionary = NetProtocol.read_dict(json.data)
    if data.is_empty():
        return {}
    return sanitize_config(data)


static func is_valid_config(cfg: Dictionary) -> Dictionary:
    var errors: Array = []
    for key: String in REQUIRED_KEYS:
        if not cfg.has(key):
            errors.append("Key wajib hilang: " + key)

    if NetProtocol.read_string(cfg.get("id"), "", 48).strip_edges().is_empty():
        errors.append("id kosong atau bukan string")
    if NetProtocol.read_string(cfg.get("name"), "", 48).strip_edges().is_empty():
        errors.append("name kosong atau bukan string")
    if not PRESET_PRICES.has(NetProtocol.read_string(cfg.get("preset_tier"), "", 16)):
        errors.append("preset_tier tidak dikenal")
    if not _is_number(cfg.get("price_ref_idr")) or NetProtocol.read_float(cfg.get("price_ref_idr"), -1.0, -1.0, 2.0e9) < 0.0:
        errors.append("price_ref_idr harus angka >= 0")

    var parts: Dictionary = NetProtocol.read_dict(cfg.get("parts"))
    for key: String in DEFAULT_PARTS:
        if NetProtocol.read_string(parts.get(key), "", 48).is_empty():
            errors.append("parts.%s kosong" % key)

    var count: int = NetProtocol.read_int(cfg.get("motor_count"), 0, 0, 16)
    if not MOTOR_COUNTS.has(count):
        errors.append("motor_count harus 4, 6, atau 8")
    var layout: Array = NetProtocol.read_array(cfg.get("motor_layout"))
    if layout.size() != count:
        errors.append("jumlah motor_layout tidak sama dengan motor_count")
    var used_idx: Array[int] = []
    var used_pins: Array[String] = []
    var dir_sum: int = 0
    for item: Variant in layout:
        if not _is_motor(item):
            errors.append("entri motor_layout tidak valid")
            continue
        var motor: Dictionary = NetProtocol.read_dict(item)
        var idx: int = NetProtocol.read_int(motor.get("idx"), 0, 0, 99)
        if idx < 1 or idx > count or used_idx.has(idx):
            errors.append("idx motor di luar rentang atau ganda: %d" % idx)
        used_idx.append(idx)
        var pin: String = NetProtocol.read_string(motor.get("pin"), "", 24)
        if pin.is_empty() or used_pins.has(pin):
            errors.append("pin motor %d kosong atau bentrok" % idx)
        used_pins.append(pin)
        dir_sum += NetProtocol.read_int(motor.get("dir"), 0, -1, 1)
    if dir_sum != 0:
        errors.append("arah putar CW dan CCW tidak seimbang")

    if not _is_vec3(cfg.get("battery_offset")):
        errors.append("battery_offset harus [x,y,z]")

    var wiring: Dictionary = NetProtocol.read_dict(cfg.get("wiring"))
    for key: String in WIRING_DEFAULTS:
        # m5/m6 hanya wajib kalau motornya ada.
        if (key == "m5_pin" or key == "m6_pin") and count < 6:
            continue
        if NetProtocol.read_string(wiring.get(key), "", 24).is_empty():
            errors.append("wiring.%s kosong" % key)
    if not wiring.get("auto_wired") is bool:
        errors.append("wiring.auto_wired harus bool")

    var tuning: Dictionary = NetProtocol.read_dict(cfg.get("tuning"))
    for key: String in TUNING_KEYS:
        if not tuning.has(key):
            errors.append("tuning.%s hilang" % key)
    if not NetProtocol.FLIGHT_MODES.has(NetProtocol.read_string(tuning.get("flight_mode_default"), "", 8)):
        errors.append("tuning.flight_mode_default tidak valid")
    if not FAILSAFE_ACTIONS.has(NetProtocol.read_string(tuning.get("failsafe_action"), "", 8)):
        errors.append("tuning.failsafe_action tidak valid")

    return {"ok": errors.is_empty(), "errors": errors}
