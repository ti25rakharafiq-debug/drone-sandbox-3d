class_name DroneSpecs
extends RefCounted
## Default, sanitasi, migrasi, dan cek schema DroneConfig v2.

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
	"frame": "freestyle_5in_cf",
	"motor": "bl_2207_1950kv",
	"propeller": "prop_5x43x3_freestyle",
	"esc": "esc_4in1_55a_blheli",
	"fc": "stm32_f722_pro",
	"battery": "lipo_6s_1300mah_120c",
	"camera": "cam_hd_digital_o3",
	"vtx": "vtx_digital_hd_1w",
	"receiver": "rx_elrs_24g",
	"payload": "none",
}
## ID fiktif dari versi lama -> ID katalog.
const LEGACY_PART_IDS: Dictionary = {
	"frame_quad_5in": "freestyle_5in_cf",
	"motor_2207": "bl_2207_1950kv",
	"prop_5043": "prop_5x43x3_freestyle",
	"esc_4in1_45a": "esc_4in1_55a_blheli",
	"fc_f405": "stm32_f405_fpv",
	"lipo_4s_1500": "lipo_4s_1500mah_100c",
	"cam_fpv": "cam_analog_1200tvl",
	"vtx_analog": "vtx_analog_600mw",
	"rx_elrs": "rx_elrs_24g",
}
const WIRING_DEFAULTS: Dictionary = {
	"m1_pin": "M1",
	"m2_pin": "M2",
	"m3_pin": "M3",
	"m4_pin": "M4",
	"imu_bus": "SPI1",
	"rx_pin": "RX2",
	"payload_pin": "AUX1",
	"vbat_adc": "ADC1",
}
const MOTOR_COUNTS: Array[int] = [4, 6, 8]
const FLIGHT_MODES: Array[String] = ["ANGLE", "HORIZON", "ACRO"]
const FAILSAFE_ACTIONS: Array[String] = ["LAND", "RTH", "DROP", "DISARM"]
const TUNING_KEYS: Array[String] = [
	"flight_mode_default", "pid", "rates", "angle_limit_deg", "level_strength",
	"hover_throttle", "stick_deadband", "d_cutoff_hz", "failsafe_action",
	"rth_altitude_m", "rth_speed_ms", "prop_direction_reversed", "low_batt_volt_per_cell",
]
const REQUIRED_KEYS: Array[String] = [
	"id", "name", "preset_tier", "price_ref_idr", "parts", "motor_count",
	"motor_layout", "battery_offset", "wiring", "tuning",
]
const DEFAULT_PROP_Y_M: float = 0.02


static func make_default_config() -> Dictionary:
	return {
		"id": "cfg_" + str(NetProtocol.generate_token()),
		"name": "Drone Baru",
		"preset_tier": "custom",
		"price_ref_idr": 0,
		"parts": DEFAULT_PARTS.duplicate(),
		"motor_count": 4,
		"motor_layout": generate_quad_layout(0.112, DEFAULT_PROP_Y_M, false),
		"battery_offset": [0.0, 0.0, 0.0],
		"wiring": wiring_for("stm32_f722_pro", 4, "rx_elrs_24g"),
		"tuning": _default_tuning(),
	}


static func _default_tuning() -> Dictionary:
	return {
		"flight_mode_default": "ANGLE",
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
		"failsafe_action": "LAND",
		"rth_altitude_m": 15.0,
		"rth_speed_ms": 5.0,
		"prop_direction_reversed": false,
		"low_batt_volt_per_cell": 3.5,
	}


## Keluarga MCU: "avr" (Uno/Nano), "esp32", atau "stm32" (termasuk FC pintar).
static func mcu_family(fc_id: String) -> String:
	if fc_id.begins_with("arduino"):
		return "avr"
	if fc_id.begins_with("esp32"):
		return "esp32"
	return "stm32"


## Pemetaan pin otomatis. Kombinasi yang tidak didukung FC ditolak oleh validator.
static func wiring_for(fc_id: String, count: int, receiver_id: String) -> Dictionary:
	var out: Dictionary = {"auto_wired": true}
	var pins: Array = []
	match mcu_family(fc_id):
		"avr":
			pins = ["D3", "D9", "D10", "D11"] if count <= 4 else ["D3", "D5", "D6", "D9", "D10", "D11", "D7", "D8"]
			out["imu_bus"] = "I2C"
			out["rx_pin"] = "D0"
			out["payload_pin"] = "D5" if count <= 4 else "A1"
			out["vbat_adc"] = "A0"
		"esp32":
			pins = ["GPIO12", "GPIO13", "GPIO14", "GPIO15", "GPIO16", "GPIO17", "GPIO25", "GPIO26"]
			out["imu_bus"] = "I2C"
			out["rx_pin"] = "GPIO16" if count <= 4 else "GPIO27"
			if receiver_id == "rx_wifi_udp_builtin":
				out["rx_pin"] = "WIFI"
			out["payload_pin"] = "GPIO17" if count <= 4 else "GPIO32"
			out["vbat_adc"] = "GPIO34"
		_:
			for i in count:
				pins.append("M%d" % (i + 1))
			out["imu_bus"] = "SPI1"
			out["rx_pin"] = "RX2"
			out["payload_pin"] = "AUX1"
			out["vbat_adc"] = "ADC1"
	for i in count:
		out["m%d_pin" % (i + 1)] = pins[i]
	return out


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
	for i in count:
		var angle: float = deg_to_rad(start_deg + step_deg * float(i))
		var dir: int = 1 if i % 2 == 0 else -1
		layout.append(_motor(i + 1, arm_len_m * sin(angle), prop_y_m, -arm_len_m * cos(angle), dir))
	return layout


static func generate_hexa_layout(arm_len_m: float, prop_y_m: float) -> Array:
	return _radial_layout(6, 30.0, arm_len_m, prop_y_m)


static func generate_octo_layout(arm_len_m: float, prop_y_m: float) -> Array:
	return _radial_layout(8, 22.5, arm_len_m, prop_y_m)


static func _layout_for(count: int, arm_len_m: float, props_out: bool) -> Array:
	if count == 4:
		return generate_quad_layout(arm_len_m, DEFAULT_PROP_Y_M, props_out)
	var layout: Array = generate_hexa_layout(arm_len_m, DEFAULT_PROP_Y_M) if count == 6 else generate_octo_layout(arm_len_m, DEFAULT_PROP_Y_M)
	if props_out:
		for motor in layout:
			motor["dir"] = -int(motor["dir"])
	return layout


static func _is_number(value: Variant) -> bool:
	if value is int:
		return true
	return value is float and is_finite(value)


static func _num(value: Variant, fallback: float, lo: float, hi: float) -> float:
	if _is_number(value):
		return clampf(float(value), lo, hi)
	return fallback


static func _text(value: Variant, fallback: String, max_len: int) -> String:
	if value is String or value is StringName:
		return str(value).left(max_len)
	return fallback


static func _dict(value: Variant) -> Dictionary:
	if value is Dictionary:
		return value
	return {}


static func _array(value: Variant) -> Array:
	if value is Array:
		return value
	return []


static func _flag(value: Variant, fallback: bool) -> bool:
	if value is bool:
		return value
	if _is_number(value):
		return float(value) != 0.0
	return fallback


## Menerima Vector3, [x,y,z], atau {x,y,z}; selalu mengembalikan Array[3].
static func _vec3(value: Variant, limit: float) -> Array:
	var src: Array = []
	if value is Vector3:
		src = [value.x, value.y, value.z]
	elif value is Dictionary:
		src = [value.get("x"), value.get("y"), value.get("z")]
	else:
		src = _array(value)
	var out: Array = [0.0, 0.0, 0.0]
	if src.size() >= 3:
		for i in 3:
			out[i] = _num(src[i], 0.0, -limit, limit)
	return out


## Key hilang -> default. Key ada tapi kosong/asing dibiarkan agar validator melapor.
static func _sanitize_parts(value: Variant) -> Dictionary:
	var src: Dictionary = PartsCatalog.normalize_parts(value)
	var out: Dictionary = {}
	for slot in DEFAULT_PARTS:
		var part_id: String = str(src.get(slot, DEFAULT_PARTS[slot])).left(48)
		if part_id.is_empty() and PartsCatalog.OPTIONAL_NONE.has(slot):
			part_id = PartsCatalog.OPTIONAL_NONE[slot]
		out[slot] = str(LEGACY_PART_IDS.get(part_id, part_id))
	return out


## Format lama: Array of {"from": "FC D3", "to": "ESC M1", "type": "signal"}.
static func _wiring_from_array(links: Array) -> Dictionary:
	var out: Dictionary = {}
	for link in links:
		var d: Dictionary = _dict(link)
		var from: String = str(d.get("from", ""))
		var to: String = str(d.get("to", ""))
		if to.begins_with("ESC M") and (from.begins_with("FC ") or from.begins_with("NANO ")):
			out["m%d_pin" % to.trim_prefix("ESC M").to_int()] = from.get_slice(" ", 1)
		elif from == "RECEIVER TX" and to.begins_with("FC "):
			out["rx_pin"] = to.get_slice(" ", 1)
	return out


static func _sanitize_wiring(value: Variant, fc_id: String, count: int, receiver_id: String, layout: Array) -> Dictionary:
	var auto: Dictionary = wiring_for(fc_id, count, receiver_id)
	var src: Dictionary = {}
	var is_auto: bool = true
	if value is Array:
		src = _wiring_from_array(value)
		# Array lama dianggap manual hanya bila pin motornya menyimpang dari auto.
		for key in src:
			if str(key).begins_with("m") and auto.has(key) and src[key] != auto[key]:
				is_auto = false
	else:
		src = _dict(value)
		var has_pins: bool = src.has("m1_pin")
		is_auto = _flag(src.get("auto_wired", src.get("auto")), not has_pins)
	if is_auto:
		return auto
	var out: Dictionary = {"auto_wired": false}
	for i in count:
		var key: String = "m%d_pin" % (i + 1)
		var from_layout: String = ""
		if i < layout.size():
			from_layout = _text(_dict(layout[i]).get("pin"), "", 24)
		out[key] = _text(src.get(key), from_layout, 24)
	for key in ["imu_bus", "rx_pin", "payload_pin", "vbat_adc"]:
		# Array lama tidak menyimpan bus/ADC, jadi dilengkapi dari auto.
		var fallback: String = auto[key] if value is Array else ""
		out[key] = _text(src.get(key), fallback, 24)
	return out


static func _sort_by_idx(a: Variant, b: Variant) -> bool:
	return float(a.get("idx", 0)) < float(b.get("idx", 0))


## Urutkan menurut idx lalu nomori ulang 1..N (menangani format lama 0..N-1).
static func _sanitize_layout(value: Variant, count: int, arm_len_m: float, props_out: bool) -> Array:
	var source: Array = _array(value).duplicate(true)
	var valid: bool = source.size() == count
	if valid:
		for item in source:
			if not (item is Dictionary and _is_number(item.get("idx")) and _is_number(item.get("dir")) and item.has("pos")):
				valid = false
				break
	if valid:
		source.sort_custom(_sort_by_idx)
	else:
		source = _layout_for(count, arm_len_m, props_out)
	var out: Array = []
	for i in count:
		var motor: Dictionary = source[i]
		out.append({
			"idx": i + 1,
			"pos": _vec3(motor.get("pos"), 2.0),
			"dir": 1 if float(motor.get("dir", 1)) > 0.0 else -1,
			"pin": _text(motor.get("pin"), "M%d" % (i + 1), 24),
		})
	return out


## p > 1 berarti skala lama (9..84) yang tidak bisa dikonversi: pakai default.
static func _sanitize_pid(value: Variant, fallback: Dictionary) -> Dictionary:
	var p: Variant = null
	var i: Variant = null
	var d: Variant = null
	if value is Array and value.size() >= 3:
		p = value[0]
		i = value[1]
		d = value[2]
	elif value is Dictionary:
		p = value.get("p")
		i = value.get("i")
		d = value.get("d")
	if _is_number(p) and float(p) > 1.0:
		return fallback.duplicate()
	return {
		"p": _num(p, fallback["p"], 0.0, 1.0),
		"i": _num(i, fallback["i"], 0.0, 1.0),
		"d": _num(d, fallback["d"], 0.0, 0.05),
	}


static func _sanitize_tuning(value: Variant) -> Dictionary:
	var src: Dictionary = _dict(value)
	var out: Dictionary = _default_tuning()
	var mode: String = _text(src.get("flight_mode_default"), "ANGLE", 8).to_upper()
	if FLIGHT_MODES.has(mode):
		out["flight_mode_default"] = mode
	var failsafe: String = _text(src.get("failsafe_action"), "LAND", 8).to_upper()
	if FAILSAFE_ACTIONS.has(failsafe):
		out["failsafe_action"] = failsafe

	var pid: Dictionary = _dict(src.get("pid"))
	var rates: Dictionary = _dict(src.get("rates"))
	var legacy_expo: Variant = src.get("expo")
	for axis in ["roll", "pitch", "yaw"]:
		out["pid"][axis] = _sanitize_pid(pid.get(axis, src.get("pid_" + axis)), out["pid"][axis])
		var target: Dictionary = out["rates"][axis]
		var rate: Variant = rates.get(axis)
		if rate is Dictionary:
			target["center"] = _num(rate.get("center"), target["center"], 10.0, 2000.0)
			target["max"] = _num(rate.get("max"), target["max"], 10.0, 2000.0)
			target["expo"] = _num(rate.get("expo"), target["expo"], 0.0, 1.0)
		else:
			if _is_number(rate):
				target["max"] = clampf(float(rate), 10.0, 2000.0)
			elif _is_number(src.get("rate_deg_s")):
				var factor: float = 0.75 if axis == "yaw" else 1.0
				target["max"] = clampf(float(src["rate_deg_s"]) * factor, 10.0, 2000.0)
			var expo: Variant = legacy_expo.get(axis) if legacy_expo is Dictionary else legacy_expo
			target["expo"] = _num(expo, target["expo"], 0.0, 1.0)
		target["center"] = minf(target["center"], target["max"])

	var angle: Variant = src.get("angle_limit_deg", src.get("max_angle_deg"))
	out["angle_limit_deg"] = _num(angle, 40.0, 5.0, 85.0)
	var trim: float = _num(src.get("hover_throttle_trim"), 0.0, -0.5, 0.5)
	out["hover_throttle"] = _num(src.get("hover_throttle"), 0.5 + trim, 0.05, 0.95)
	var limits: Dictionary = {
		"level_strength": [0.0, 20.0], "stick_deadband": [0.0, 0.2], "d_cutoff_hz": [5.0, 200.0],
		"rth_altitude_m": [2.0, 120.0], "rth_speed_ms": [0.5, 20.0], "low_batt_volt_per_cell": [2.8, 4.0],
	}
	for key in limits:
		out[key] = _num(src.get(key), out[key], limits[key][0], limits[key][1])
	out["prop_direction_reversed"] = _flag(src.get("prop_direction_reversed"), false)
	return out


static func sanitize_config(raw: Dictionary) -> Dictionary:
	var cfg: Dictionary = make_default_config()
	var id: String = _text(raw.get("id"), "", 48).strip_edges()
	if not id.is_empty():
		cfg["id"] = id
	var title: String = _text(raw.get("name"), "", 48).strip_edges()
	if not title.is_empty():
		cfg["name"] = title

	var tier: String = _text(raw.get("preset_tier"), "custom", 16)
	if not PRESET_PRICES.has(tier):
		tier = "custom"
	cfg["preset_tier"] = tier
	cfg["price_ref_idr"] = int(_num(raw.get("price_ref_idr"), PRESET_PRICES[tier], 0.0, 2.0e9))

	var parts: Dictionary = _sanitize_parts(raw.get("parts"))
	cfg["parts"] = parts
	var frame: Dictionary = PartsCatalog.get_part("frame", parts["frame"])

	var layout_size: int = _array(raw.get("motor_layout")).size()
	var count: int = int(_num(raw.get("motor_count"), 0.0, 0.0, 16.0))
	if not MOTOR_COUNTS.has(count):
		count = layout_size if MOTOR_COUNTS.has(layout_size) else int(frame.get("motor_count", 4))
	cfg["motor_count"] = count

	var tuning: Dictionary = _sanitize_tuning(raw.get("tuning"))
	cfg["tuning"] = tuning
	var arm: float = float(frame.get("arm_len_m", 0.112))
	var layout: Array = _sanitize_layout(raw.get("motor_layout"), count, arm, tuning["prop_direction_reversed"])
	var wiring: Dictionary = _sanitize_wiring(raw.get("wiring"), parts["fc"], count, parts["receiver"], layout)
	for i in count:
		layout[i]["pin"] = wiring["m%d_pin" % (i + 1)]
	cfg["wiring"] = wiring
	cfg["motor_layout"] = layout
	cfg["battery_offset"] = _vec3(raw.get("battery_offset"), 0.5)
	if raw.get("firmware_profile") is String:
		cfg["firmware_profile"] = raw["firmware_profile"]
	if raw.get("wiring_notes") is Array:
		cfg["wiring_notes"] = raw["wiring_notes"].duplicate(true)
	elif raw.get("wiring") is Array:
		cfg["wiring_notes"] = raw["wiring"].duplicate(true)
	return cfg


static func serialize_to_json(cfg: Dictionary) -> String:
	return JSON.stringify(sanitize_config(cfg), "\t")


static func deserialize_from_json(text: String) -> Dictionary:
	var json: JSON = JSON.new()
	if json.parse(text) != OK or not (json.data is Dictionary) or json.data.is_empty():
		return {}
	return sanitize_config(json.data)


## Cek bentuk schema saja. Kelayakan terbang ada di AssemblyValidator.
static func is_valid_config(cfg: Dictionary) -> Dictionary:
	var errors: Array = []
	for key in REQUIRED_KEYS:
		if not cfg.has(key):
			errors.append("Key wajib hilang: " + key)
	var parts: Dictionary = _dict(cfg.get("parts"))
	for slot in DEFAULT_PARTS:
		if str(parts.get(slot, "")).is_empty():
			errors.append("parts.%s kosong" % slot)
	var count: int = int(_num(cfg.get("motor_count"), 0.0, 0.0, 16.0))
	if not MOTOR_COUNTS.has(count):
		errors.append("motor_count harus 4, 6, atau 8")
	var layout: Array = _array(cfg.get("motor_layout"))
	if layout.size() != count:
		errors.append("jumlah motor_layout tidak sama dengan motor_count")
	var dir_sum: int = 0
	var used_idx: Array = []
	for item in layout:
		var motor: Dictionary = _dict(item)
		var idx: int = int(_num(motor.get("idx"), 0.0, 0.0, 99.0))
		if idx < 1 or idx > count or used_idx.has(idx):
			errors.append("idx motor di luar rentang atau ganda: %d" % idx)
		used_idx.append(idx)
		dir_sum += int(_num(motor.get("dir"), 0.0, -1.0, 1.0))
	if dir_sum != 0:
		errors.append("arah putar CW dan CCW tidak seimbang")
	var wiring: Variant = cfg.get("wiring")
	if not (wiring is Dictionary):
		errors.append("wiring harus Dictionary")
	elif not (wiring.get("auto_wired") is bool):
		errors.append("wiring.auto_wired harus bool")
	var tuning: Dictionary = _dict(cfg.get("tuning"))
	for key in TUNING_KEYS:
		if not tuning.has(key):
			errors.append("tuning.%s hilang" % key)
	return {"ok": errors.is_empty(), "errors": errors}
