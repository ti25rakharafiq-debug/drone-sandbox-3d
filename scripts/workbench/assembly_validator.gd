class_name AssemblyValidator
extends RefCounted

const CATALOG_PATH = "res://scripts/data/parts_catalog.gd"

const DEFAULTS = {
    "frame": {"arm_count": 4, "arm_length_m": 0.11, "max_prop_inch": 5.1, "mass_g": 120.0},
    "motor": {"kv": 1950, "max_s": 6, "max_thrust_g": 1300.0, "max_current_a": 35.0, "mass_g": 32.0},
    "prop": {"diameter_m": 0.127},
    "esc": {"max_s": 6, "continuous_a": 45.0, "burst_a": 55.0, "mass_g": 15.0},
    "battery": {"cells": 4, "capacity_mah": 1500.0, "c_rating": 100.0, "mass_g": 180.0},
    "fc": {"mass_g": 30.0},
    "payload": {"mass_g": 0.0}
}

static func get_part(cfg: Dictionary, slot: String) -> Dictionary:
    var out: Dictionary = DEFAULTS.get(slot, {}).duplicate()
    var raw = cfg.get(slot)
    if raw is String and ResourceLoader.exists(CATALOG_PATH):
        var script = load(CATALOG_PATH)
        if script != null and script.can_instantiate():
            var cat = script.new()
            if cat.has_method("get_part"):
                var args = 0
                for m in script.get_script_method_list():
                    if m["name"] == "get_part":
                        args = m["args"].size()
                if args == 1:
                    raw = cat.call("get_part", raw)
                elif args == 2:
                    raw = cat.call("get_part", slot, raw)
            if cat is Node:
                cat.free()
    if raw is Dictionary:
        out.merge(raw, true)
    if slot == "prop" and raw is Dictionary and raw.has("diameter_inch") and not raw.has("diameter_m"):
        out["diameter_m"] = float(raw["diameter_inch"]) * 0.0254
    return out

static func to_vec3(v) -> Vector3:
    if v is Vector3:
        return v
    if v is Array and v.size() >= 3:
        return Vector3(float(v[0]), float(v[1]), float(v[2]))
    if v is Dictionary:
        return Vector3(float(v.get("x", 0.0)), float(v.get("y", 0.0)), float(v.get("z", 0.0)))
    return Vector3.ZERO

static func motor_count(cfg: Dictionary) -> int:
    var frame = get_part(cfg, "frame")
    return clampi(int(cfg.get("motor_count", frame.get("arm_count", 4))), 3, 6)

static func pin_keys(cfg: Dictionary) -> Array:
    var keys: Array = []
    for i in motor_count(cfg):
        keys.append("m%d_pin" % (i + 1))
    keys.append_array(["imu_bus", "rx_pin", "payload_pin", "vbat_adc"])
    return keys

static func pin_conflicts(cfg: Dictionary) -> Dictionary:
    var wiring: Dictionary = cfg.get("wiring", {})
    var used: Dictionary = {}
    for key in pin_keys(cfg):
        var value = str(wiring.get(key, ""))
        if value == "":
            continue
        var pins: Array = [value]
        if value == "I2C":
            pins = ["A4", "A5"]
        elif value == "SPI":
            pins = ["D10", "D11", "D12", "D13"]
        for p in pins:
            if not used.has(p):
                used[p] = []
            used[p].append(key)
    var result: Dictionary = {}
    for p in used:
        if used[p].size() > 1:
            result[p] = used[p]
    return result

static func validate(cfg: Dictionary) -> Dictionary:
    var errors: Array = []
    var warnings: Array = []
    var frame = get_part(cfg, "frame")
    var motor = get_part(cfg, "motor")
    var prop = get_part(cfg, "prop")
    var esc = get_part(cfg, "esc")
    var batt = get_part(cfg, "battery")
    var fc = get_part(cfg, "fc")
    var payload = get_part(cfg, "payload")
    var count = motor_count(cfg)

    var prop_d = float(prop["diameter_m"])
    var max_d = float(frame["max_prop_inch"]) * 0.0254
    if prop_d > max_d + 0.0001:
        errors.append("Prop terlalu besar: %.3f m, batas frame %.3f m." % [prop_d, max_d])

    var cells = int(batt["cells"])
    if cells > int(esc["max_s"]):
        warnings.append("BAHAYA: baterai %dS melebihi batas ESC %dS, ESC berisiko terbakar!" % [cells, int(esc["max_s"])])
    if cells > int(motor["max_s"]):
        warnings.append("BAHAYA: baterai %dS melebihi batas motor %dS, motor berisiko terbakar!" % [cells, int(motor["max_s"])])

    var motor_mass = float(motor["mass_g"]) * count
    var mass = float(frame["mass_g"]) + motor_mass + float(esc["mass_g"]) + float(batt["mass_g"])
    mass += float(fc["mass_g"]) + float(payload["mass_g"]) + 4.0 * count
    var thrust = float(motor["max_thrust_g"]) * count
    var twr = thrust / maxf(mass, 1.0)
    if twr < 1.15:
        errors.append("TWR %.2f < 1.15: drone gagal terbang." % twr)
    elif twr <= 1.5:
        warnings.append("TWR %.2f: drone terasa berat." % twr)

    var per_motor = float(motor["max_current_a"])
    var total_a = per_motor * count
    var batt_a = float(batt.get("max_c_amps", float(batt["capacity_mah"]) / 1000.0 * float(batt["c_rating"])))
    if per_motor > float(esc["burst_a"]):
        warnings.append("Arus motor %.0f A melebihi burst ESC %.0f A." % [per_motor, float(esc["burst_a"])])
    if total_a > batt_a:
        warnings.append("Total arus %.0f A melebihi kemampuan baterai %.0f A." % [total_a, batt_a])

    var offset = to_vec3(cfg.get("battery_offset", Vector3.ZERO))
    var com = offset * (float(batt["mass_g"]) / maxf(mass, 1.0))
    if offset.length() > 0.06:
        warnings.append("Offset baterai %.3f m > 0.06 m: CoM miring ekstrem." % offset.length())

    var wiring: Dictionary = cfg.get("wiring", {})
    var required: Array = []
    for i in count:
        required.append("m%d_pin" % (i + 1))
    required.append_array(["imu_bus", "rx_pin"])
    for key in required:
        if str(wiring.get(key, "")) == "":
            errors.append("Wiring belum dipetakan: %s." % key)
    var conflicts = pin_conflicts(cfg)
    for p in conflicts:
        errors.append("Pin %s bentrok: %s." % [p, ", ".join(PackedStringArray(conflicts[p]))])

    var score = 100.0 - errors.size() * 30.0 - warnings.size() * 8.0 - offset.length() * 400.0
    return {
        "can_fly": errors.is_empty(),
        "warnings": warnings,
        "errors": errors,
        "score_stability": clampf(score, 0.0, 100.0),
        "metrics": {
            "mass_g": mass, "thrust_g": thrust, "twr": twr, "motor_count": count,
            "total_current_a": total_a, "battery_max_a": batt_a,
            "com_offset": com, "battery_offset_m": offset.length()
        }
    }
