class_name DronePhysicsBody
extends RigidBody3D
## Input cmd: throttle 0..1, roll/pitch/yaw -1..1, arm (bool).

signal impact_occurred(info: Dictionary)
signal payload_detonated(world_pos: Vector3, blast_radius: float, damage: float)
signal impact_entity_hit(collider: Node, hit_pos: Vector3, speed: float)

# Drag kuadratik tambahan (percepatan = k * v^2) dan batas kecepatan mutlak.
const QUAD_DRAG_K: float = 0.016
const MAX_SPEED_MS: float = 61.0 # +- 220 km/h
const QUAD_DRAG_START_MS: float = 15.0 # di bawah ini drag tambahan nol
const HARD_IMPACT_SPEED: float = 7.0
# Di bawah ini sentuhan hanya memberi energi kinetik murni (hampir tanpa damage).
const RAM_DAMAGE_SPEED: float = 5.0
const MIN_CONTACTS: int = 8
const ENTITY_GROUPS: Array[String] = ["damageable", "vehicle", "tank", "npc", "animal", "building"]

# Pengaman anti-tembus tanah (lapis kedua setelah collision dan CCD).
# Pemicu sedikit di BAWAH permukaan: drone yang parkir hanya ~0.035 m di atas tanah,
# jadi ambang di atas permukaan akan membuatnya memantul terus.
const FLOOR_TRIGGER_M: float = -0.02
const FLOOR_REST_M: float = 0.35
const FLOOR_SNAP_DEPTH_M: float = 1.5
const FLOOR_LIFT_SPEED_MS: float = 12.0
const FLOOR_RAY_TOP: float = 600.0
const FLOOR_RAY_BOTTOM: float = -1000.0
const GROUND_EFFECT_MAX_AGL: float = 30.0

const PropulsionScript = preload("res://scripts/physics/propulsion_solver.gd")
const BatteryScript = preload("res://scripts/physics/battery_thermal_sim.gd")
const DamageScript = preload("res://scripts/physics/damage_model.gd")
const CATALOG_PATH: String = "res://scripts/data/parts_catalog.gd"
const PAYLOADS: Dictionary = {
    "firecracker_drop": {"ammo": 6, "radius": 3.0, "damage": 30.0, "mass_kg": 0.012},
    "he_warhead": {"ammo": 1, "radius": 8.0, "damage": 200.0, "mass_kg": 0.25},
    "smoke_pod": {"ammo": 3, "radius": 5.0, "damage": 0.0, "mass_kg": 0.04}
}

var propulsion = PropulsionScript.new()
var battery = BatteryScript.new()
var damage_model = DamageScript.new()
var flight_controller: Node = null
var _floor_q: PhysicsRayQueryParameters3D
var _agl_off := 0.0

var _motor_pos: Array = []
var _motor_dirs: Array = []
var _rpms: Array = []
var _parts: Dictionary = {}
var _config: Dictionary = {}
var _input: Dictionary = {}
var _wind: Vector3 = Vector3.ZERO
var _armed: bool = false
var _has_bumper: bool = false
var _payload_id: String = ""
var _ammo: int = 0
var _configured: bool = false
var _prev_vel: Vector3 = Vector3.ZERO
var _prev_ang: Vector3 = Vector3.ZERO
var _accel_local: Vector3 = Vector3.ZERO
var _contact_cooldown: Dictionary = {}
var _flight_time: float = 0.0
var _agl: float = 0.0
var _block_reason: String = "Belum arm"
var _prev_arm_switch: bool = false
var _home: Vector3 = Vector3.ZERO
var _home_set: bool = false
var _wrecked: bool = false
var _mesh_ref: Node = null
var _terrain_sampler: Object = null
var _terrain_seed: int = 20261226
var _sampler_argc: int = 0
var _v37_tel: Dictionary = {}
var _v37_rpm_view: Array = []

func _init() -> void:
    add_to_group("drone")
    _ensure_contact_setup()
    continuous_cd = true
    can_sleep = false
    linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
    linear_damp = 0.0
    angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
    angular_damp = 0.0

## Dipanggil ulang setelah masuk tree dan respawn: scene bisa menimpa nilai dari _init().
func _ensure_contact_setup() -> void:
    collision_layer = 2
    collision_mask = 1 | 4 | 8 | 16 | 32
    contact_monitor = true
    max_contacts_reported = maxi(max_contacts_reported, MIN_CONTACTS)

func _ready() -> void:
    _ensure_contact_setup()
    if not _configured:
        configure({}, flight_controller)
    if find_children("*", "CollisionShape3D", false, false).is_empty():
        var shape := CollisionShape3D.new()
        var box := BoxShape3D.new()
        var r: float = 0.11
        if not _motor_pos.is_empty():
            var p: Vector3 = _motor_pos[0]
            r = maxf(Vector2(p.x, p.z).length(), 0.05)
        box.size = Vector3(r * 2.0, 0.07, r * 2.0)
        shape.shape = box
        add_child(shape)

# ---------- konfigurasi ----------
## Dipakai FlightWorldMain; mempertahankan flight_controller yang sudah dipasang.
func apply_config(drone_config: Dictionary) -> void:
    configure(drone_config, flight_controller)

func set_home_position(pos: Vector3) -> void:
    _home = pos
    _home_set = true

## Opsional: sumber tinggi terrain dengan sample_height(x, z) atau (x, z, seed).
## Tanpa ini, tinggi tanah dibaca dari collision chunk terrain.
func set_terrain_sampler(sampler: Object, world_seed: int = 20261226) -> void:
    _terrain_sampler = sampler if sampler != null and sampler.has_method("sample_height") else null
    if world_seed != 0:
        _terrain_seed = world_seed
    elif _terrain_seed == 0:
        _terrain_seed = 20261226
    _sampler_argc = 0
    if _terrain_sampler != null:
        for m in _terrain_sampler.get_method_list():
            if m["name"] == "sample_height":
                _sampler_argc = (m["args"] as Array).size()
                break

func _has_fc() -> bool:
    return flight_controller != null and is_instance_valid(flight_controller) and flight_controller.has_method("compute_motor_outputs")

func _has_slot(slot: String) -> bool:
    var parts: Variant = _config.get("parts", null)
    return _config.has(slot) or (parts is Dictionary and parts.has(slot))

func _resolve(slot: String) -> Dictionary:
    var v: Variant = _config.get(slot, null)
    if v == null and _config.get("parts", null) is Dictionary:
        v = _config["parts"].get(slot, null)
    if v is Dictionary:
        return v
    if v is String or v is StringName:
        var found: Dictionary = {}
        if ResourceLoader.exists(CATALOG_PATH):
            var script: Script = load(CATALOG_PATH)
            if script != null and script.can_instantiate():
                var catalog: Object = script.new()
                var res: Variant = catalog.call("get_part", slot, String(v))
                if res is Dictionary:
                    found = res.duplicate()
                if catalog is Node:
                    catalog.free()
        if not found.has("id"):
            found["id"] = String(v)
        return found
    return {}

static func _mass_of(part: Dictionary, def_kg: float) -> float:
    for k in ["mass_kg", "weight_kg"]:
        if part.has(k):
            return maxf(float(part[k]), 0.0)
    for k in ["mass_g", "weight_g"]:
        if part.has(k):
            return maxf(float(part[k]) * 0.001, 0.0)
    return def_kg

static func _to_vec3(v: Variant, def: Vector3) -> Vector3:
    if v is Vector3:
        return v
    if v is Array and v.size() >= 3:
        return Vector3(float(v[0]), float(v[1]), float(v[2]))
    if v is Dictionary and (v.has("x") or v.has("z")):
        return Vector3(float(v.get("x", 0.0)), float(v.get("y", 0.0)), float(v.get("z", 0.0)))
    return def

func _build_layout(frame: Dictionary) -> void:
    _motor_pos = []
    _motor_dirs = []
    var layout: Variant = _config.get("motor_layout", frame.get("motor_layout", null))
    if layout is Array and layout.size() >= 3:
        for i in range(mini(layout.size(), 8)):
            var item: Variant = layout[i]
            var pos: Vector3 = _to_vec3(item, Vector3.ZERO)
            var dir: int = 0
            if item is Dictionary:
                pos = _to_vec3(item.get("pos", item.get("position", item)), pos)
                var d: Variant = item.get("dir", item.get("spin", 0))
                if d is String:
                    dir = 1 if d.to_upper() == "CW" else -1
                else:
                    dir = int(signf(float(d)))
            if dir == 0:
                dir = -1 if pos.x * pos.z < 0.0 else 1
            _motor_pos.append(pos)
            _motor_dirs.append(dir)
        return
    var radius: float = PropulsionScript.num(frame, ["arm_len_m", "arm_length_m"], PropulsionScript.num(frame, ["wheelbase_mm", "size_mm"], 220.0) * 0.0005)
    var count: int = clampi(int(PropulsionScript.num(frame, ["motor_count", "motors"], 4.0)), 3, 8)
    if count == 4:
        var s: float = radius * 0.7071
        # FR, RL (CCW) lalu FL, RR (CW)
        _motor_pos = [Vector3(s, 0.01, -s), Vector3(-s, 0.01, s), Vector3(-s, 0.01, -s), Vector3(s, 0.01, s)]
        _motor_dirs = [-1, -1, 1, 1]
        return
    for i in range(count):
        var ang: float = TAU * (float(i) + 0.5) / float(count)
        _motor_pos.append(Vector3(sin(ang) * radius, 0.01, -cos(ang) * radius))
        _motor_dirs.append(1 if i % 2 == 0 else -1)

func configure(drone_config: Dictionary, flight_controller_node: Node = null) -> void:
    _config = drone_config.duplicate(true)
    flight_controller = flight_controller_node
    _parts = {}
    for slot in ["frame", "motor", "prop", "battery", "esc", "camera"]:
        _parts[slot] = _resolve(slot)
    # Kontrak memakai slot "propeller"; "prop" tetap diterima.
    if _has_slot("propeller"):
        _parts["prop"] = _resolve("propeller")
    _build_layout(_parts["frame"])

    _has_bumper = bool(_config.get("has_bumper", false))
    _payload_id = ""
    _ammo = 0
    var list: Array = []
    for key in ["payload", "payloads", "bumper"]:
        var v: Variant = _config.get(key, null)
        if v == null and _config.get("parts", null) is Dictionary:
            v = _config["parts"].get(key, null)
        if v is Array:
            list.append_array(v)
        elif v != null and not (v is bool):
            list.append(v)
        elif v is bool and v and key == "bumper":
            _has_bumper = true
    for item in list:
        var id: String = String(item.get("id", "")) if item is Dictionary else String(item)
        if id.begins_with("bumper"):
            _has_bumper = true
        elif PAYLOADS.has(id):
            _payload_id = id
            var part: Dictionary = item if item is Dictionary else {}
            _ammo = int(part.get("ammo", PAYLOADS[id]["ammo"]))

    propulsion.setup(_motor_pos, _motor_dirs, _parts["frame"], _parts["motor"], _parts["prop"], _parts["esc"])
    _reset_systems()
    _recompute_mass()
    _configured = true
    if _has_fc() and flight_controller.has_method("set_motor_layout"):
        var layout: Array = []
        for i in range(_motor_pos.size()):
            layout.append({"pos": (_motor_pos[i] as Vector3) - center_of_mass, "dir": _motor_dirs[i]})
        flight_controller.call("set_motor_layout", layout)

func _reset_systems() -> void:
    battery.reset(_parts.get("battery", {}), _parts.get("esc", {}))
    damage_model.reset(_motor_pos.size())
    damage_model.set_layout(_motor_pos)
    propulsion.reset()
    _rpms = []
    for i in range(_motor_pos.size()):
        _rpms.append(0.0)
    _armed = false
    _prev_arm_switch = false
    _block_reason = "Belum arm"
    if _has_fc() and flight_controller.has_method("force_disarm"):
        flight_controller.call("force_disarm", "Belum arm")
    _input = {}
    _flight_time = 0.0
    _prev_vel = Vector3.ZERO
    _prev_ang = Vector3.ZERO
    _accel_local = Vector3.ZERO
    _contact_cooldown = {}

func _recompute_mass() -> void:
    var frame: Dictionary = _parts.get("frame", {})
    var batt: Dictionary = _parts.get("battery", {})
    var offset: Vector3 = _to_vec3(_config.get("battery_offset", frame.get("battery_offset", null)), Vector3(0.0, 0.03, 0.0))
    var arm: float = 0.11
    if not _motor_pos.is_empty():
        var first: Vector3 = _motor_pos[0]
        arm = Vector2(first.x, first.z).length()

    # [massa, posisi, ukuran box]
    var items: Array = [
        [_mass_of(frame, 0.12), Vector3.ZERO, Vector3(arm * 1.4, 0.03, arm * 1.4)],
        [_mass_of(batt, 0.19), offset, Vector3(0.038, 0.035, 0.075)],
        [_mass_of(_parts.get("esc", {}), 0.015), Vector3.ZERO, Vector3(0.036, 0.008, 0.036)],
        [_mass_of(_parts.get("camera", {}), 0.02), Vector3(0.0, 0.01, -arm * 0.8), Vector3(0.02, 0.02, 0.02)]
    ]
    var per_motor: float = _mass_of(_parts.get("motor", {}), 0.032) + _mass_of(_parts.get("prop", {}), 0.004)
    for p in _motor_pos:
        items.append([per_motor, p, Vector3(0.028, 0.02, 0.028)])
    if _has_bumper:
        items.append([0.03, Vector3.ZERO, Vector3(arm * 2.4, 0.02, arm * 2.4)])
    if _payload_id != "" and _ammo > 0:
        items.append([float(PAYLOADS[_payload_id]["mass_kg"]) * float(_ammo), Vector3(0.0, -0.04, 0.0), Vector3(0.04, 0.03, 0.05)])

    var total: float = 0.0
    var weighted: Vector3 = Vector3.ZERO
    for it in items:
        total += float(it[0])
        weighted += (it[1] as Vector3) * float(it[0])
    total = maxf(total, 0.05)
    var com: Vector3 = weighted / total
    var tensor: Vector3 = Vector3.ZERO
    for it in items:
        var m: float = it[0]
        var r: Vector3 = (it[1] as Vector3) - com
        var s: Vector3 = it[2]
        tensor.x += m * (r.y * r.y + r.z * r.z + (s.y * s.y + s.z * s.z) / 12.0)
        tensor.y += m * (r.x * r.x + r.z * r.z + (s.x * s.x + s.z * s.z) / 12.0)
        tensor.z += m * (r.x * r.x + r.y * r.y + (s.x * s.x + s.y * s.y) / 12.0)
    mass = total
    center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
    center_of_mass = com
    inertia = tensor.max(Vector3.ONE * 0.0001)

# ---------- input ----------
func set_control_input(input: Dictionary) -> void:
    if _input != input:
        _input.clear()
        _input.merge(input)

func set_wind(wind_vec: Vector3) -> void:
    if wind_vec.is_finite():
        _wind = wind_vec.limit_length(60.0)

func _axis(key: String, lo: float, hi: float) -> float:
    var v: float = float(_input.get(key, 0.0))
    return clampf(v, lo, hi) if is_finite(v) else 0.0

# ---------- simulasi ----------
## Aturan arm saat tidak ada FlightController.
func _update_basic_arming() -> void:
    var has_switch: bool = _input.has("arm") or _input.has("armed")
    var on: bool = bool(_input.get("arm", _input.get("armed", false)))
    var rising: bool = on and not _prev_arm_switch
    _prev_arm_switch = on
    if not has_switch:
        return
    if not on:
        _armed = false
    elif rising:
        if _axis("throttle", 0.0, 1.0) >= 0.12:
            _block_reason = "Turunkan throttle ke bawah 12% dulu"
        else:
            _armed = true
            _block_reason = ""

func _physics_process(delta: float) -> void:
    var t0 := Time.get_ticks_usec()
    step_physics_manual(delta)
    var perf: Dictionary = Engine.get_meta("perf_ms", {})
    perf["drone"] = float(Time.get_ticks_usec() - t0) / 1000.0
    Engine.set_meta("perf_ms", perf)

var _ray_q: PhysicsRayQueryParameters3D = null

func _ray_distance(from: Vector3, length: float, mask: int) -> float:
    if _ray_q == null:
        _ray_q = PhysicsRayQueryParameters3D.new()
        _ray_q.exclude = [get_rid()]
    _ray_q.from = from
    _ray_q.to = from + Vector3.DOWN * length
    _ray_q.collision_mask = mask
    var hit: Dictionary = get_world_3d().direct_space_state.intersect_ray(_ray_q)
    if hit.is_empty():
        return -1.0
    return from.distance_to(hit["position"])

func step_physics_manual(delta: float) -> void:
    if not is_inside_tree() or not _configured or freeze:
        return
    var dt: float = clampf(delta, 0.0001, 0.05)
    var xf: Transform3D = global_transform
    if not xf.origin.is_finite() or not linear_velocity.is_finite() or not angular_velocity.is_finite():
        linear_velocity = Vector3.ZERO
        angular_velocity = Vector3.ZERO
        return
    var basis_w: Basis = xf.basis.orthonormalized()
    for key in _contact_cooldown.keys():
        var entry: Dictionary = _contact_cooldown[key]
        entry["time"] = float(entry["time"]) - dt
        if float(entry["time"]) <= 0.0:
            _contact_cooldown.erase(key)

    var accel_world: Vector3 = (linear_velocity - _prev_vel) / dt
    _accel_local = (basis_w.inverse() * (accel_world - get_gravity())).limit_length(400.0)
    _prev_vel = linear_velocity
    _prev_ang = angular_velocity

    var agl: float = _agl
    var ter: float = NAN
    if _terrain_sampler != null and is_instance_valid(_terrain_sampler):
        if _agl > 28.0:
            ter = _ground_height(get_world_3d().direct_space_state, xf.origin.x, xf.origin.z)
    if is_finite(ter) and Engine.get_physics_frames() % 3 != 0:
        # _agl_off = tinggi atap di atas terrain dari raycast terakhir.
        agl = maxf(xf.origin.y - ter - _agl_off, 0.0)
        _agl = agl
    else:
        agl = _ray_distance(xf.origin, 500.0, 1 | 4)
        _agl = agl if agl >= 0.0 else maxf(xf.origin.y, 0.0)
        _agl_off = xf.origin.y - ter - _agl if is_finite(ter) else 0.0

    var blocked: String = ""
    if damage_model.is_destroyed():
        blocked = "Drone rusak berat, lakukan respawn"
    elif battery.esc_burned:
        blocked = "ESC terbakar, lakukan respawn"
    elif battery.soc <= 0.0:
        blocked = "Baterai habis, lakukan respawn"
    if not _has_fc():
        _update_basic_arming()
    if blocked != "":
        _armed = false
        _block_reason = blocked
        if _has_fc() and flight_controller.has_method("force_disarm"):
            flight_controller.call("force_disarm", blocked)

    var motor_health: Array = []
    var prop_health: Array = []
    var ground: Array = []
    var ground_len: float = propulsion.prop_diameter * 1.5
    # Raycast ground-effect per motor hanya saat armed dan cukup rendah.
    var need_ground: bool = _armed and _agl < GROUND_EFFECT_MAX_AGL
    for i in range(_motor_pos.size()):
        motor_health.append(damage_model.get_motor_health(i) * damage_model.get_component("esc"))
        prop_health.append(damage_model.get_prop_health(i))
        var lp: Vector3 = _motor_pos[i]
        ground.append(_ray_distance(xf.origin + basis_w * lp, ground_len, 1 | 4 | 8 | 16) if need_ground else -1.0)

    var wind_now: Vector3 = propulsion.wind_at(_wind, _agl, dt)
    var outputs: Array = _motor_commands(dt, basis_w)
    var limit: float = battery.get_throttle_limit()
    for i in range(outputs.size()):
        outputs[i] = float(outputs[i]) * limit

    var com_off: Vector3 = basis_w * center_of_mass
    var results: Array = propulsion.step(dt, outputs, {
        "basis": basis_w, "velocity": linear_velocity, "angular_velocity": angular_velocity,
        "wind": wind_now, "com_offset": com_off, "altitude": xf.origin.y,
        "v_loaded": battery.v_loaded, "armed": _armed, "ground_dist": ground,
        "motor_health": motor_health, "prop_health": prop_health
    })

    var up: Vector3 = basis_w.y
    var max_force: float = mass * 9.81 * 8.0
    var total_current: float = 0.0
    var yaw_sum: float = 0.0
    var rpm_frac: float = 0.0
    for i in range(results.size()):
        var r: Dictionary = results[i]
        var thrust: float = r["thrust_n"]
        if is_finite(thrust):
            apply_force(up * clampf(thrust, 0.0, max_force), basis_w * (r["local_pos"] as Vector3))
        if is_finite(float(r["torque_nm"])):
            yaw_sum += float(r["torque_nm"])
        total_current += float(r["current_a"])
        _rpms[i] = r["rpm"]
        rpm_frac = maxf(rpm_frac, clampf(float(r["rpm"]) / 20000.0, 0.0, 1.0))
    var max_torque: float = mass * 20.0
    apply_torque(up * clampf(yaw_sum, -max_torque, max_torque))

    var drag: Vector3 = propulsion.body_drag(basis_w, linear_velocity, wind_now, xf.origin.y)
    if drag.is_finite():
        apply_central_force(drag.limit_length(max_force))
    var air_vel: Vector3 = linear_velocity - wind_now
    var air_speed: float = air_vel.length()
    if air_speed > QUAD_DRAG_START_MS:
        # Dibatasi agar drag tidak pernah membalik arah gerak dalam satu langkah.
        var decel: float = minf(QUAD_DRAG_K * (air_speed * air_speed - QUAD_DRAG_START_MS * QUAD_DRAG_START_MS), air_speed * 0.5 / dt)
        apply_central_force(-air_vel / air_speed * decel * mass)
    var damp: Vector3 = -angular_velocity * inertia.y * 0.6
    apply_torque(damp.limit_length(max_torque))

    damage_model.advance(dt)
    var shake: Vector3 = damage_model.get_vibration_torque() * rpm_frac * mass
    apply_torque(basis_w * shake)

    battery.set_health(damage_model.get_component("battery"))
    var airspeed: float = (linear_velocity - wind_now).length()
    battery.step(dt, total_current, airspeed, battery.esc_continuous_a * float(_motor_pos.size()))
    if _armed:
        _flight_time += dt
    _animate_visual(dt)

## Baling-baling dan LED DroneMeshBuilder digerakkan dengan RPM asli.
func _animate_visual(dt: float) -> void:
    var mesh: Node = _mesh_builder()
    if mesh != null:
        mesh.call("update_visuals", _rpms, dt, _armed,
            damage_model.get_overall_integrity(), battery.esc_temp_c)

func _mesh_builder() -> Node:
    if _mesh_ref != null and is_instance_valid(_mesh_ref) and _mesh_ref.get_parent() == self:
        return _mesh_ref
    _mesh_ref = null
    for child in get_children():
        if child.has_method("get_prop_nodes") and child.has_method("update_visuals"):
            _mesh_ref = child
            break
    return _mesh_ref

func _motor_commands(dt: float, basis_w: Basis) -> Array:
    var n: int = _motor_pos.size()
    var zero: Array = []
    zero.resize(n)
    zero.fill(0.0)
    var has_fc: bool = _has_fc()
    if not has_fc and not _armed:
        return zero
    var gyro: Vector3 = basis_w.inverse() * angular_velocity
    var cmd: Dictionary = {
        "throttle": _axis("throttle", 0.0, 1.0), "roll": _axis("roll", -1.0, 1.0),
        "pitch": _axis("pitch", -1.0, 1.0), "yaw": _axis("yaw", -1.0, 1.0), "armed": _armed
    }
    cmd.merge(_input, true)
    if has_fc:
        var rel_pos: Array = []
        for p in _motor_pos:
            rel_pos.append((p as Vector3) - center_of_mass)
        var sensors: Dictionary = {
            "gyro": gyro, "accel": _accel_local, "quat": basis_w.get_rotation_quaternion(),
            "basis": basis_w, "euler": basis_w.get_euler(),
            "altitude_baro": global_position.y, "altitude_agl": _agl,
            "velocity": linear_velocity, "velocity_local": basis_w.inverse() * linear_velocity,
            "position": global_position, "battery_voltage": battery.v_loaded,
            "motor_count": n, "motor_dirs": _motor_dirs.duplicate(), "motor_positions": rel_pos,
            "armed": _armed,
            # Kunci yang dibaca FlightController
            "gyro_rad": gyro, "roll_rad": atan2(basis_w.x.y, basis_w.y.y),
            "pitch_rad": asin(clampf(-basis_w.z.y, -1.0, 1.0)), "yaw_rad": basis_w.get_euler().y,
            "alt_m": global_position.y, "agl_m": _agl, "vel": linear_velocity, "pos": global_position,
            "batt_v": battery.v_loaded, "signal_ok": not bool(_input.get("signal_lost", false))
        }
        var res: Variant = flight_controller.call("compute_motor_outputs", sensors, cmd, dt)
        if flight_controller.has_method("get_arm_state"):
            _armed = bool(flight_controller.call("get_arm_state"))
            _block_reason = str(flight_controller.call("get_arm_block_reason"))
        if res is Array and res.size() >= n:
            return res.slice(0, n)
        return zero

    # Fallback: angle mode PD + mixer
    var thr: float = _axis("throttle", 0.0, 1.0)
    if thr < 0.03:
        return zero
    var pitch_now: float = asin(clampf(-basis_w.z.y, -1.0, 1.0))
    var roll_now: float = asin(clampf(basis_w.x.y, -1.0, 1.0))
    var ux: float = clampf(0.30 * (-_axis("pitch", -1.0, 1.0) * 0.6 - pitch_now) - 0.05 * gyro.x, -0.25, 0.25)
    var uz: float = clampf(0.30 * (-_axis("roll", -1.0, 1.0) * 0.6 - roll_now) - 0.05 * gyro.z, -0.25, 0.25)
    var uy: float = clampf(0.12 * (-_axis("yaw", -1.0, 1.0) * 2.5 - gyro.y), -0.2, 0.2)
    var rmax: float = 0.001
    for p in _motor_pos:
        var q: Vector3 = p
        rmax = maxf(rmax, maxf(absf(q.x), absf(q.z)))
    var out: Array = []
    for i in range(n):
        var r: Vector3 = (_motor_pos[i] as Vector3) - center_of_mass
        var v: float = thr - ux * r.z / rmax + uz * r.x / rmax + uy * float(_motor_dirs[i])
        out.append(clampf(v, 0.0, 1.0))
    return out

# ---------- pengaman tanah ----------
## Tinggi terrain di (x, z); NAN bila tidak diketahui.
func _ground_height(space: PhysicsDirectSpaceState3D, x: float, z: float) -> float:
    if _terrain_sampler != null and is_instance_valid(_terrain_sampler):
        var v: Variant = null
        if _sampler_argc == 3:
            v = _terrain_sampler.call("sample_height", x, z, _terrain_seed)
        elif _sampler_argc == 2:
            v = _terrain_sampler.call("sample_height", x, z)
        if v is float and is_finite(v):
            return v

    var exclude: Array[RID] = [get_rid()]
    if _floor_q == null:
        _floor_q = PhysicsRayQueryParameters3D.new()
        _floor_q.collision_mask = 1
    var query := _floor_q
    query.from = Vector3(x, FLOOR_RAY_TOP, z)
    query.to = Vector3(x, FLOOR_RAY_BOTTOM, z)
    query.exclude = exclude
    # Lewati atap dan benda lain sampai ketemu chunk terrain.
    for i in 8:
        var hit: Dictionary = space.intersect_ray(query)
        if hit.is_empty():
            break
        var node: Node = hit["collider"] as Node
        if node != null and (node.is_in_group("terrain") or String(node.name).begins_with("Chunk_")):
            var point: Vector3 = hit["position"]
            return point.y
        exclude.append(hit["rid"])
        query.exclude = exclude
    return NAN

func _apply_floor_guard(state: PhysicsDirectBodyState3D) -> void:
    if _wrecked:
        return
    var xf: Transform3D = state.transform
    if not xf.origin.is_finite():
        return
    var ground_y: float = _ground_height(state.get_space_state(), xf.origin.x, xf.origin.z)
    if not is_finite(ground_y) or xf.origin.y >= ground_y + FLOOR_TRIGGER_M:
        return
    var target: float = ground_y + FLOOR_REST_M
    if target - xf.origin.y > FLOOR_SNAP_DEPTH_M:
        xf.origin.y = target
    else:
        xf.origin.y = move_toward(xf.origin.y, target, FLOOR_LIFT_SPEED_MS * state.step)
    state.transform = xf
    var vel: Vector3 = state.linear_velocity
    vel.y = maxf(vel.y, 0.0)
    state.linear_velocity = vel

# ---------- tabrakan ----------
func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
    if not state.linear_velocity.is_finite():
        state.linear_velocity = Vector3.ZERO
    if not state.angular_velocity.is_finite():
        state.angular_velocity = Vector3.ZERO
    state.linear_velocity = state.linear_velocity.limit_length(MAX_SPEED_MS)
    state.angular_velocity = state.angular_velocity.limit_length(60.0)

    # Satu collider bisa punya beberapa titik kontak: pakai yang paling keras.
    var best: Dictionary = {}
    for i in range(state.get_contact_count()):
        var collider: Object = state.get_contact_collider_object(i)
        if collider == null:
            continue
        var id: int = collider.get_instance_id()
        var hit: Vector3 = state.get_contact_local_position(i)
        var normal: Vector3 = state.get_contact_local_normal(i)
        var arm: Vector3 = hit - state.transform * center_of_mass
        var rel: Vector3 = _prev_vel + _prev_ang.cross(arm) - state.get_contact_collider_velocity_at_position(i)
        var along: float = absf(rel.dot(normal))
        var speed: float = along + 0.25 * (rel - normal * rel.dot(normal)).length()
        if not is_finite(speed) or speed < 2.0:
            continue
        # Cooldown dari senggolan pelan tidak boleh menahan hantaman yang merusak.
        if _contact_cooldown.has(id):
            var last: Dictionary = _contact_cooldown[id]
            if float(last["speed"]) >= RAM_DAMAGE_SPEED or speed < RAM_DAMAGE_SPEED:
                continue
        if best.has(id) and float(best[id]["speed"]) >= speed:
            continue
        best[id] = {"hit": hit, "rel": rel, "speed": speed}

    for id: int in best:
        var c: Dictionary = best[id]
        var speed: float = c["speed"]
        var hit: Vector3 = c["hit"]
        _contact_cooldown[id] = {"time": 0.25, "speed": speed}
        var local_hit: Vector3 = state.transform.affine_inverse() * hit
        # Ditunda agar tidak mengubah scene di dalam callback fisika
        _handle_impact.call_deferred(id, local_hit, hit, c["rel"], speed)

    _apply_floor_guard(state)

func _handle_impact(collider_id: int, local_hit: Vector3, hit: Vector3, rel: Vector3, speed: float) -> void:
    # Jatuh dari titik spawn sebelum pernah arm bukan tabrakan.
    if _flight_time <= 0.0 and speed < 8.0:
        return
    var info: Dictionary = damage_model.apply_collision(local_hit, speed, mass, _has_bumper)
    info["impact_speed"] = speed
    info["world_pos"] = hit
    info["local_pos"] = local_hit
    info["source_type"] = "drone_kinetic"
    var node: Node = instance_from_id(collider_id) as Node if is_instance_id_valid(collider_id) else null
    if speed >= HARD_IMPACT_SPEED:
        var entity: Node = _find_entity(node)
        if entity != null:
            impact_entity_hit.emit(entity, hit, speed)
    # Listener impact_entity_hit bisa saja sudah membebaskan node.
    node = instance_from_id(collider_id) as Node if is_instance_id_valid(collider_id) else null
    var target: Node = _find_damage_target(node)
    if target != null:
        var dmg: float = _kinetic_damage(speed)
        info["target"] = target.name
        if target.has_method("apply_drone_impact"):
            info["target_result"] = target.call("apply_drone_impact", dmg, hit, rel * mass, "drone_kinetic")
        elif speed >= RAM_DAMAGE_SPEED:
            var count: Variant = target.call("on_blast_hit", hit, minf(speed, 18.0), dmg)
            info["target_result"] = {"hit": int(count) > 0}
    impact_occurred.emit(info)
    if float(info["severity"]) > 0.0:
        _emit_bus_damaged(info)

## Drone terlalu ringan untuk 1/2 m v^2, jadi tabrakan cepat diberi damage minimum.
func _kinetic_damage(speed: float) -> float:
    var energy: float = 0.5 * mass * speed * speed
    if speed < RAM_DAMAGE_SPEED:
        return energy
    var floor_dmg: float = 180.0 if speed >= HARD_IMPACT_SPEED else speed * 12.0
    return maxf(energy, maxf(speed * 16.0, floor_dmg))

## Dari collider naik ke induk: node pertama yang bisa menerima damage.
func _find_damage_target(node: Node) -> Node:
    while node != null and node != self:
        if node.has_method("apply_drone_impact"):
            return node
        if node.is_in_group("damageable") and node.has_method("on_blast_hit"):
            return node
        node = node.get_parent()
    return null

## Naik ke induk sampai menemukan aktor yang bisa dihantam; medan biasa diabaikan.
func _find_entity(node: Node) -> Node:
    while node != null and node != self:
        if node.has_method("on_blast_hit") or node.has_method("apply_drone_impact"):
            return node
        for group in ENTITY_GROUPS:
            if node.is_in_group(group):
                return node
        node = node.get_parent()
    return null

## Menyesuaikan argumen dengan deklarasi signal EventBus.drone_damaged
func _emit_bus_damaged(info: Dictionary) -> void:
    var bus: Node = get_node_or_null("/root/EventBus")
    if bus == null or not bus.has_signal("drone_damaged"):
        return
    for sig in bus.get_signal_list():
        if sig["name"] != "drone_damaged":
            continue
        var args: Array = ["drone_damaged"]
        for a in sig["args"]:
            match int(a["type"]):
                TYPE_DICTIONARY, TYPE_NIL:
                    args.append(info)
                TYPE_FLOAT:
                    if String(a["name"]).contains("integrity"):
                        args.append(damage_model.get_overall_integrity())
                    else:
                        args.append(float(info.get("severity", 0.0)))
                TYPE_INT:
                    args.append(0)
                TYPE_STRING, TYPE_STRING_NAME:
                    args.append(String(info.get("source_type", "collision")))
                TYPE_VECTOR3:
                    args.append(info.get("world_pos", global_position))
                TYPE_OBJECT:
                    args.append(self)
                TYPE_BOOL:
                    args.append(damage_model.is_destroyed())
                _:
                    push_warning("drone_damaged: tipe argumen tidak dikenal")
                    return
        bus.callv("emit_signal", args)
        return

func apply_explosion(world_pos: Vector3, energy_j: float) -> Dictionary:
    var speed: float = sqrt(2.0 * maxf(energy_j, 0.0) / maxf(mass, 0.05))
    var info: Dictionary = damage_model.apply_collision(to_local(world_pos), speed, mass, false)
    info["world_pos"] = world_pos
    info["source_type"] = "explosion"
    impact_occurred.emit(info)
    _emit_bus_damaged(info)
    return info

# ---------- payload ----------
## Mengembalikan false bila kosong (agar HUD menampilkan "Payload kosong"), selain itu Dictionary.
func trigger_payload() -> Variant:
    if _wrecked or _payload_id == "" or _ammo <= 0 or not is_inside_tree():
        return false
    var spec: Dictionary = PAYLOADS[_payload_id]
    var pos: Vector3 = global_position
    var fuse: float = 0.0
    _ammo -= 1
    _recompute_mass()
    if _payload_id == "firecracker_drop":
        var h: float = _ray_distance(pos, 500.0, 1 | 4 | 8 | 16)
        h = h if h >= 0.0 else maxf(pos.y, 0.0)
        var vy: float = linear_velocity.y
        fuse = clampf((vy + sqrt(vy * vy + 2.0 * 9.81 * h)) / 9.81, 0.1, 10.0)
        pos += Vector3(linear_velocity.x * fuse, -h, linear_velocity.z * fuse)
    if fuse > 0.0:
        get_tree().create_timer(fuse, false, true).timeout.connect(
            _detonate.bind(pos, float(spec["radius"]), float(spec["damage"]), _payload_id))
    else:
        _detonate(pos, float(spec["radius"]), float(spec["damage"]), _payload_id)
        if _payload_id == "he_warhead":
            apply_explosion(global_position, 400.0)
    return {"ok": true, "type": _payload_id, "ammo": _ammo, "world_pos": pos, "fuse_sec": fuse,
        "position": pos, "radius": spec["radius"], "blast_radius": spec["radius"], "damage": spec["damage"]}

func _detonate(pos: Vector3, radius: float, dmg: float, id: String = "warhead") -> void:
    payload_detonated.emit(pos, radius, dmg)
    if not is_inside_tree():
        return
    var impact: Node = get_tree().get_first_node_in_group("impact_damage_system")
    if impact != null and impact.has_method("trigger_explosion"):
        impact.call("trigger_explosion", impact.get_parent(), pos, radius, dmg, id)

# ---------- wreck ----------
## Putus thrust dan bekukan bangkai di tempat.
func detonate_reset() -> void:
    _wrecked = true
    _armed = false
    _block_reason = "Drone hancur, lakukan respawn"
    if _has_fc() and flight_controller.has_method("force_disarm"):
        flight_controller.call("force_disarm", _block_reason)
    _input = {}
    _rpms.fill(0.0)
    linear_velocity = Vector3.ZERO
    angular_velocity = Vector3.ZERO
    _prev_vel = Vector3.ZERO
    _prev_ang = Vector3.ZERO
    _accel_local = Vector3.ZERO
    freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
    freeze = true
    var mesh: Node = _mesh_builder()
    if mesh != null and mesh.has_method("set_destroyed_visual"):
        mesh.call("set_destroyed_visual", true)

## Pulihkan fisik, baterai, kerusakan, dan ammo (dipakai saat RESPAWN).
func restore_from_wreck() -> void:
    _wrecked = false
    freeze = false
    _ensure_contact_setup()
    sleeping = false
    linear_velocity = Vector3.ZERO
    angular_velocity = Vector3.ZERO
    if _payload_id != "":
        _ammo = int(PAYLOADS[_payload_id]["ammo"])
    _reset_systems()
    _recompute_mass()
    var mesh: Node = _mesh_builder()
    if mesh != null and mesh.has_method("set_destroyed_visual"):
        mesh.call("set_destroyed_visual", false)

# ---------- reset & telemetri ----------
func repair_and_reset(spawn_pos: Vector3, spawn_yaw: float = 0.0) -> void:
    if _wrecked:
        restore_from_wreck()
    _ensure_contact_setup()
    var xf := Transform3D(Basis(Vector3.UP, spawn_yaw), spawn_pos)
    global_transform = xf
    linear_velocity = Vector3.ZERO
    angular_velocity = Vector3.ZERO
    PhysicsServer3D.body_set_state(get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, xf)
    PhysicsServer3D.body_set_state(get_rid(), PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, Vector3.ZERO)
    PhysicsServer3D.body_set_state(get_rid(), PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY, Vector3.ZERO)
    if _payload_id != "":
        _ammo = int(PAYLOADS[_payload_id]["ammo"])
    _reset_systems()
    _recompute_mass()

## Dictionary dan array "rpms" dipakai ulang tiap panggilan; duplicate() bila perlu disimpan.
func get_telemetry() -> Dictionary:
    var t: Dictionary = _v37_tel
    battery.v37_fill_state(t)
    _v37_rpm_view.assign(_rpms)
    var b: Basis = global_transform.basis.orthonormalized()
    t["armed"] = _armed
    t["battery_v"] = battery.v_loaded
    t["battery_pct"] = battery.soc * 100.0
    t["altitude_m"] = global_position.y
    t["agl_m"] = _agl
    t["speed_ms"] = linear_velocity.length()
    t["vertical_speed_ms"] = linear_velocity.y
    t["position"] = global_position
    t["velocity"] = linear_velocity
    t["heading_deg"] = fposmod(-rad_to_deg(b.get_euler().y), 360.0)
    t["pitch_deg"] = rad_to_deg(asin(clampf(-b.z.y, -1.0, 1.0)))
    t["roll_deg"] = rad_to_deg(-asin(clampf(b.x.y, -1.0, 1.0)))
    t["g_force"] = _accel_local.length() / 9.81
    t["rpms"] = _v37_rpm_view
    t["integrity"] = damage_model.get_overall_integrity() * 100.0 # persen 0..100
    t["mass_kg"] = mass
    t["payload_type"] = _payload_id
    t["ammo"] = _ammo
    t["flight_time_s"] = _flight_time
    t["voltage"] = battery.v_loaded
    t["percent"] = battery.soc * 100.0
    t["current"] = battery.current_a
    t["esc_temp"] = battery.esc_temp_c
    t["arm_block_reason"] = "" if _armed else _block_reason
    t["mode"] = str(flight_controller.call("get_active_mode")) if _has_fc() and flight_controller.has_method("get_active_mode") else "ANGLE"
    t["altitude"] = global_position.y
    t["speed_kmh"] = linear_velocity.length() * 3.6
    t["home_distance"] = Vector2(global_position.x - _home.x, global_position.z - _home.z).length() if _home_set else 0.0
    t["roll_rad"] = -asin(clampf(b.x.y, -1.0, 1.0))
    t["pitch_rad"] = asin(clampf(-b.z.y, -1.0, 1.0))
    t["destroyed"] = _wrecked or damage_model.is_destroyed()
    if t["destroyed"]:
        t["integrity"] = 0.0
    return t

func get_motor_rpms() -> Array:
    return _rpms.duplicate()

func get_is_armed() -> bool:
    return _armed
