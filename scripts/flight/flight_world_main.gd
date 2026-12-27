class_name FlightWorldMain
extends Node3D

const KeyboardScript = preload("res://scripts/flight/keyboard_fallback.gd")
const CameraScript = preload("res://scripts/flight/camera_rig.gd")
const HudScript = preload("res://scripts/flight/flight_hud.gd")
const Minimap = preload("res://scripts/flight/minimap_widget.gd")

const PATHS := {
    "world": "res://scripts/world/world_manager.gd",
    "traffic": "res://scripts/entities/traffic_manager.gd",
    "npc": "res://scripts/entities/npc_crowd_manager.gd",
    "fish": "res://scripts/entities/wildlife_fish_manager.gd",
    "impact": "res://scripts/combat/impact_damage_system.gd",
    "audio": "res://scripts/audio/procedural_audio.gd",
    "drone": "res://scripts/physics/drone_physics_body.gd",
    "fc": "res://scripts/fc/flight_controller.gd",
    "mesh": "res://scripts/visuals/drone_mesh_builder.gd",
    "server": "res://scripts/net/pc_net_server.gd",
    "trust": "res://scripts/net/trust_prompt_ui.gd",
    "bridge": "res://scripts/net/input_bridge.gd",
    "parts": "res://scripts/data/parts_catalog.gd",
    "presets": "res://scripts/data/presets_catalog.gd",
}
const ACTIONS: Array[String] = ["trigger_payload", "cam_next", "respawn", "world_reset", "return_to_workbench"]
const CONTROL_METHODS := ["set_control_input", "apply_control_input", "set_control",
    "apply_control", "set_input", "set_controls"]
const ZONE_ALIASES := {"kota": "city", "hutan": "forest", "militer": "military",
    "danau": "lake", "gurun": "desert", "base": "military"}
const FLIGHT_MODES: Array[String] = ["ANGLE", "HORIZON", "ACRO"]
const DEFAULT_SEED := 20261226
const NET_FRESH_MS := 1000
const STATUS_INTERVAL_MS := 2000
const SMOOTH_NET_INPUT := true
const SMOOTH_RATE := 25.0
const SMOOTH_KEYS: Array[String] = ["roll", "pitch", "yaw", "throttle"]
const TELEMETRY_METHODS := ["get_telemetry", "get_telemetry_data", "get_status"]
const MESH_LEGACY := ["update_visuals", "update_visual_state", "animate_props"]
const ARM_THROTTLE_LIMIT := 0.12

var zones := {
    "city": Vector3(0, 2, 0),
    "forest": Vector3(-220, 2, -180),
    "military": Vector3(220, 2, -180),
    "lake": Vector3(0, 2, 240),
    "desert": Vector3(220, 2, 180),
}
var _zone_yaw := {}

var _systems: Array[Node] = []
var _world: Node = null
var _impact: Node = null
var _audio: Node = null
var _drone: Node3D = null
var _fc: Node = null
var _mesh: Node3D = null
var _server: Variant = null
var _bridge: Variant = null
var _keyboard: Node
var _camera: Node3D
var _hud: CanvasLayer

var _config := {}
var _home := Vector3(0, 2, 0)
var _zone_index := 0
var _home_yaw := 0.0
var _last_pos := Vector3.ZERO
var _speed := 0.0
var _prev_actions := {}
var _net_input := {}
var _net_time := 0
var _status := {}
var _status_time := -STATUS_INTERVAL_MS
var _telemetry_timer := 0.0
var _stats := {}
var _stats_timer := 0.0
var _stats_ready := false
var _payload_cooldown := 0.0
var _warned_control := false
var _arm_fail_time := 0.0
var _arm_block_reason := ""

# Cache method: {"call": Callable, "argc": int}. Diisi sekali, dipakai di hot loop.
var _cb_server := {}
var _cb_control := {}
var _cb_telemetry := {}
var _cb_arm_reason: Array[Dictionary] = []
var _cb_mesh_rpm := {}
var _cb_mesh_legacy := {}
var _cb_mesh_throttle := {}
var _cb_motor_rpms := {}
var _cb_audio := {}
var _is_analog := false
var _vtx_range_m := 500.0
var _smooth := {}


func _ready() -> void:
    Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
    _config = _load_config()

    _audio = _make_node("audio")
    if _audio != null:
        add_child(_audio)
    _build_world()

    _keyboard = KeyboardScript.new()
    add_child(_keyboard)
    _camera = CameraScript.new()
    add_child(_camera)
    _hud = HudScript.new()
    add_child(_hud)
    _hud.set_zones(zones)
    _hud.action_requested.connect(_on_action)

    _setup_network()
    _spawn_drone(_home)
    _setup_camera_spec()
    _connect_events()


# ---------- Pemuatan aman ----------

func _make(key: String) -> Variant:
    var path: String = PATHS[key]
    if ResourceLoader.exists(path):
        var script: Variant = load(path)
        if script is GDScript and script.can_instantiate():
            return script.new()
    push_warning("[Flight] Modul tidak tersedia: " + path)
    return null


func _make_node(key: String) -> Node:
    var instance: Variant = _make(key)
    if instance is Node:
        return instance
    return null


func _find_method(obj: Variant, names: Array, args: Array) -> Dictionary:
    if not is_instance_valid(obj):
        return {}
    for method_name in names:
        if not obj.has_method(method_name):
            continue
        for info in obj.get_method_list():
            if info["name"] != method_name:
                continue
            var params: Array = info["args"]
            var required: int = params.size() - info["default_args"].size()
            if required <= args.size() and _types_ok(params, args):
                return {"name": method_name, "args": args.slice(0, mini(args.size(), params.size()))}
            break
    return {}


func _types_ok(params: Array, args: Array) -> bool:
    for i in mini(params.size(), args.size()):
        var want: int = params[i]["type"]
        var got := typeof(args[i])
        if want == TYPE_NIL or want == got:
            continue
        if want in [TYPE_INT, TYPE_FLOAT] and got in [TYPE_INT, TYPE_FLOAT]:
            continue
        if want in [TYPE_STRING, TYPE_STRING_NAME] and got in [TYPE_STRING, TYPE_STRING_NAME]:
            continue
        if want == TYPE_OBJECT and got == TYPE_NIL:
            continue
        return false
    return true


func _call_any(obj: Variant, names: Array, args: Array = []) -> Variant:
    var found := _find_method(obj, names, args)
    if found.is_empty():
        return null
    return obj.callv(found["name"], found["args"])


func _prop(obj: Variant, names: Array, fallback: Variant = null) -> Variant:
    if is_instance_valid(obj):
        for property in names:
            var value: Variant = obj.get(property)
            if value != null:
                return value
    return fallback


func _truthy(value: Variant) -> bool:
    if value is bool:
        return value
    if value is int or value is float:
        return value != 0
    return false


func _search(data: Variant, keys: Array) -> Variant:
    if data is Dictionary:
        for key in keys:
            if data.has(key):
                return data[key]
        for value in data.values():
            var found: Variant = _search(value, keys)
            if found != null:
                return found
    return null


func _state() -> Node:
    return get_node_or_null("/root/GameState")


# ---------- Cache method ----------

func _bind(obj: Variant, names: Array, sample_args: Array = []) -> Dictionary:
    var found := _find_method(obj, names, sample_args)
    if found.is_empty():
        return {}
    var picked: Array = found["args"]
    return {"call": Callable(obj, found["name"]), "argc": picked.size()}


func _invoke(cached: Dictionary, args: Array = []) -> Variant:
    if cached.is_empty():
        return null
    var method: Callable = cached["call"]
    if not method.is_valid():
        return null
    return method.callv(args.slice(0, cached["argc"]))


func _cache_server_methods() -> void:
    _cb_server.clear()
    if not is_instance_valid(_server):
        return
    for method_name in ["is_client_connected", "get_status", "get_last_input_age_ms",
            "get_latest_input", "get_client_name", "get_pairing_id"]:
        _cb_server[method_name] = _bind(_server, [method_name])
    _cb_server["send_telemetry"] = _bind(_server, ["send_telemetry"], [{}])


func _server_call(method_name: String, args: Array = []) -> Variant:
    return _invoke(_cb_server.get(method_name, {}), args)


func _motor_rpms() -> Array:
    var value: Variant = _invoke(_cb_motor_rpms)
    if value is Array:
        return value
    if value is PackedFloat32Array or value is PackedFloat64Array or value is PackedInt32Array:
        return Array(value)
    return []


func _cache_drone_methods() -> void:
    _cb_control = {}
    for target in [_drone, _fc]:
        _cb_control = _bind(target, CONTROL_METHODS, [{}])
        if not _cb_control.is_empty():
            break
    _cb_arm_reason.clear()
    for target in [_fc, _drone]:
        _cb_arm_reason.append(_bind(target, ["get_arm_block_reason"]))
    _cb_telemetry = _bind(_drone, TELEMETRY_METHODS)
    _cb_motor_rpms = _bind(_drone, ["get_motor_rpms"])
    _cb_mesh_rpm = {}
    if not _cb_motor_rpms.is_empty():
        # Kontrak: update_visuals(rpms, delta, armed, integrity, esc_temp).
        var bound := _bind(_mesh, ["update_visuals"], [_motor_rpms(), 0.016, false, 100.0, 25.0])
        if not bound.is_empty() and bound["argc"] == 5:
            _cb_mesh_rpm = bound
    _cb_mesh_legacy = _bind(_mesh, MESH_LEGACY, [0.016, 0.0])
    _cb_mesh_throttle = _bind(_mesh, ["set_throttle", "set_motor_speed"], [0.0])
    _cb_audio = _bind(_audio, ["update_motor_sound", "update_motor", "update_motors",
        "set_throttle"], [0.0, 0.0])


# ---------- Konfigurasi ----------

func _load_config() -> Dictionary:
    var result := {}
    var config: Variant = _call_any(_state(), ["get_drone_config"])
    if config is Dictionary and not config.is_empty():
        result = config.duplicate(true)
    else:
        var presets: Variant = _make("presets")
        var preset: Variant = _call_any(presets, ["get_default_preset"])
        if presets is Node:
            presets.free()
        if preset is Dictionary:
            result = preset.get("config", preset).duplicate(true)
    # Dihitung sekali di sini, bukan di loop 60 Hz.
    _is_analog = str(result).to_lower().contains("analog")
    var range_m: Variant = _search(result, ["range_m", "vtx_range_m"])
    _vtx_range_m = float(range_m) if (range_m is float or range_m is int) else 500.0
    return result


func _setup_camera_spec() -> void:
    var fov: Variant = null
    var slots: Variant = _config.get("parts", {})
    var camera_id: Variant = null
    if slots is Dictionary:
        camera_id = slots.get("camera")
    if camera_id == null:
        camera_id = _config.get("camera", _config.get("camera_id"))
    if camera_id is String and camera_id != "cam_none":
        var parts: Variant = _make("parts")
        var spec: Variant = _call_any(parts, ["get_part"], ["camera", camera_id])
        fov = _search(spec, ["fov", "fov_deg", "camera_fov"])
        if parts is Node:
            parts.free()
    if fov == null:
        fov = _search(_config, ["fov", "fov_deg", "camera_fov"])
    if fov is float or fov is int:
        _camera.set_fpv_fov(float(fov))


# ---------- Dunia ----------

func _normalize_zone(zone_name: String) -> String:
    var key := zone_name.strip_edges().to_lower()
    return ZONE_ALIASES.get(key, key)


func _selected_zone() -> String:
    var value: Variant = _prop(_state(), ["active_zone", "selected_spawn_zone"], "city")
    var key := _normalize_zone(str(value))
    return key if zones.has(key) else "city"


func _world_seed() -> int:
    var value: Variant = _prop(_state(), ["world_seed"], DEFAULT_SEED)
    if (value is int or value is float) and int(value) != 0:
        return int(value)
    return DEFAULT_SEED


func _build_world() -> void:
    # WorldManager sendiri yang membuat dan men-setup traffic, NPC, satwa, dan impact.
    var active_zone := _selected_zone()
    _zone_index = zones.keys().find(active_zone)
    _world = _add_system("world", [])
    _impact = null
    if _world != null:
        _world.build_world(active_zone, _world_seed())
        _impact = _world.get_impact_system()
        for zone_name in zones.keys():
            var spawn: Transform3D = _world.get_spawn_transform(zone_name)
            zones[zone_name] = spawn.origin
            _zone_yaw[zone_name] = spawn.basis.get_euler().y
    _home = zones[active_zone]
    _home_yaw = _zone_yaw.get(active_zone, 0.0)

    if _world == null:
        _add_fallback_ground()
    if find_children("*", "DirectionalLight3D", true, false).is_empty():
        var sun := DirectionalLight3D.new()
        sun.rotation_degrees = Vector3(-55, 30, 0)
        add_child(sun)
        _systems.append(sun)


func _add_system(key: String, setup_args: Array) -> Node:
    var node := _make_node(key)
    if node == null:
        return null
    add_child(node)
    _systems.append(node)
    if not setup_args.is_empty():
        _call_any(node, ["setup", "initialize", "init_manager"], setup_args)
    return node


func _add_fallback_ground() -> void:
    var body := StaticBody3D.new()
    var shape := CollisionShape3D.new()
    var box := BoxShape3D.new()
    box.size = Vector3(800, 1, 800)
    shape.shape = box
    body.add_child(shape)
    var visual := MeshInstance3D.new()
    var mesh := BoxMesh.new()
    mesh.size = box.size
    visual.mesh = mesh
    body.add_child(visual)
    body.position.y = -0.5
    add_child(body)
    _systems.append(body)


func reset_world() -> void:
    for node in _systems:
        if is_instance_valid(node):
            remove_child(node)
            node.queue_free()
    _systems.clear()
    _stats_ready = false
    _stats_timer = 0.0
    _hud.set_tanks(PackedVector3Array())
    _build_world()
    _hud.set_zones(zones)
    respawn()
    _hud.notify_event("Dunia dibangun ulang")


# ---------- Drone ----------

func _spawn_drone(at: Vector3) -> void:
    var body := _make_node("drone")
    if body is Node3D:
        _drone = body
    else:
        _drone = Node3D.new()

    _fc = _make_node("fc")
    if _fc != null:
        _drone.add_child(_fc)
        if "flight_controller" in _drone:
            _drone.set("flight_controller", _fc)
    var visual := _make_node("mesh")
    _mesh = visual as Node3D
    if _mesh != null:
        _drone.add_child(_mesh)

    _drone.position = at
    _drone.rotation.y = _home_yaw
    add_child(_drone)

    for target in [_drone, _fc]:
        _call_any(target, ["apply_config", "setup", "configure", "set_config", "load_config"], [_config])
        _call_any(target, ["set_home_position", "set_home"], [_home])
    _call_any(_mesh, ["build_from_config", "build", "build_drone", "apply_config"], [_config])

    for signal_name in ["crashed", "impacted", "collision_impact"]:
        if _drone.has_signal(signal_name):
            _drone.connect(signal_name, _on_drone_impact)

    _cache_drone_methods()
    _smooth.clear()
    _last_pos = at
    _speed = 0.0
    _arm_fail_time = 0.0
    _arm_block_reason = ""
    _camera.attach_target(_drone, _mesh)


func respawn() -> void:
    # Bangun drone baru: integrity, baterai, dan ammo kembali penuh.
    if _drone != null and is_instance_valid(_drone):
        remove_child(_drone)
        _drone.queue_free()
    _keyboard.disarm()
    _spawn_drone(_home)


func switch_zone(zone_name: String) -> void:
    var key := _normalize_zone(zone_name)
    if not zones.has(key):
        push_warning("[Flight] Zona tidak dikenal: " + zone_name)
        return
    _zone_index = zones.keys().find(key)
    _home = zones[key]
    _home_yaw = _zone_yaw.get(key, 0.0)
    # Disimpan agar "Reset Dunia" tetap di zona ini.
    var state := _state()
    if state != null and "active_zone" in state:
        state.set("active_zone", key)
    respawn()
    _hud.notify_event("Zona: " + key.to_upper())


func _on_drone_impact(a: Variant = null, _b: Variant = null, _c: Variant = null) -> void:
    var power := 0.4
    if a is float or a is int:
        power = clampf(float(a) / 20.0, 0.1, 1.0)
    _camera.add_shake(power)


func _fire_payload() -> void:
    if _payload_cooldown > 0.0:
        return
    _payload_cooldown = 0.6
    var result: Variant = null
    if _drone.has_method("trigger_payload"):
        result = _drone.call("trigger_payload")
    if result is bool and not result:
        _hud.notify_event("Payload kosong")
        return

    var pos := _drone.global_position
    var query := PhysicsRayQueryParameters3D.create(pos, pos + Vector3.DOWN * 200.0)
    if _drone is CollisionObject3D:
        query.exclude = [_drone.get_rid()]
    var hit := get_world_3d().direct_space_state.intersect_ray(query)
    if not hit.is_empty():
        pos = hit["position"]
    var radius := 8.0
    var damage := 100.0
    if result is Dictionary:
        pos = result.get("position", pos)
        radius = result.get("radius", radius)
        damage = result.get("damage", damage)

    _call_any(_impact, ["trigger_explosion"], [pos, radius, damage])
    _call_any(_audio, ["play_explosion"])
    var distance := pos.distance_to(_drone.global_position)
    _camera.add_shake(clampf(1.0 - distance / 60.0, 0.15, 1.0))


# ---------- Jaringan dan input ----------

func _find_server() -> Node:
    if is_instance_valid(PCNetServer.primary):
        return PCNetServer.primary
    for node in get_tree().get_nodes_in_group("pc_net_server"):
        if node.has_method("is_running") and _truthy(node.call("is_running")):
            return node
    return null


func _setup_network() -> void:
    var bus := get_node_or_null("/root/EventBus")
    if bus != null and not bus.is_connected("controller_input_updated", _on_net_input):
        bus.connect("controller_input_updated", _on_net_input)

    _server = _find_server()
    if _server == null:
        _server = _make_node("server")
        if _server != null:
            add_child(_server)
            _call_any(_server, ["start_server", "start"])
    if is_instance_valid(_server) and _server.has_signal("control_received") \
            and not _server.is_connected("control_received", _on_net_input):
        _server.connect("control_received", _on_net_input)

    _cache_server_methods()

    var trust := _make_node("trust")
    if trust != null:
        add_child(trust)
        _call_any(trust, ["setup", "bind_server", "attach_server"], [_server])
    _bridge = _make("bridge")
    if _bridge is Node:
        add_child(_bridge)


func _on_net_input(data: Variant = null) -> void:
    if not (data is Dictionary) or data.is_empty():
        return
    if _truthy(data.get("signal_lost", false)):
        # Koneksi putus: buang stik terakhir agar tidak terus dipakai.
        _net_input = {}
        _net_time = 0
        return
    if str(data.get("source", "android")) == "keyboard":
        return
    _net_input = data.duplicate()
    _net_time = Time.get_ticks_msec()


func _server_status() -> Dictionary:
    # get_status() memindai IP LAN, jadi hasilnya disimpan sebentar.
    var now := Time.get_ticks_msec()
    if now - _status_time >= STATUS_INTERVAL_MS:
        _status_time = now
        var raw: Variant = _server_call("get_status")
        _status = raw if raw is Dictionary else {}
    return _status


func _net_fresh() -> bool:
    return _net_time > 0 and Time.get_ticks_msec() - _net_time <= NET_FRESH_MS


func _is_connected() -> bool:
    if not is_instance_valid(_server):
        _server = _find_server()
        _cache_server_methods()
        if is_instance_valid(_server) and _server.has_signal("control_received") \
                and not _server.is_connected("control_received", _on_net_input):
            _server.connect("control_received", _on_net_input)
    var state: Variant = _server_call("is_client_connected")
    if state == null:
        state = _server_status().get("connected")
    if state == null:
        return _net_fresh()
    return _truthy(state)


func _mode_name(value: Variant) -> String:
    if value is int or value is float:
        return FLIGHT_MODES[clampi(int(value), 0, 2)]
    var text := str(value).to_upper()
    if text.is_valid_int():
        return FLIGHT_MODES[clampi(text.to_int(), 0, 2)]
    return text if FLIGHT_MODES.has(text) else "ANGLE"


func _gather_input(delta: float, connected: bool) -> Dictionary:
    var keys: Dictionary = _keyboard.poll_input(delta)
    # Polling hanya dipakai bila umur paket diketahui, supaya input lama tidak dianggap baru.
    var age: Variant = _server_call("get_last_input_age_ms")
    if age is int and age >= 0 and age <= NET_FRESH_MS:
        var pulled: Variant = _server_call("get_latest_input")
        if pulled is Dictionary:
            _on_net_input(pulled)
    if not connected or _net_input.is_empty() or not _net_fresh():
        _smooth.clear()
        return keys

    var out := _net_input.duplicate()
    out["source"] = "android"
    var mode := _mode_name(out.get("flight_mode", out.get("mode", 0)))
    out["mode"] = mode
    out["flight_mode"] = mode
    var armed := _truthy(out.get("arm", out.get("armed", false)))
    out["arm"] = armed
    out["armed"] = armed
    out["throttle"] = clampf(float(out.get("throttle", 0.0)), 0.0, 1.0)
    for action in ACTIONS:
        out[action] = _truthy(out.get(action, false)) or _truthy(keys.get(action, false))
    if SMOOTH_NET_INPUT:
        _smooth_input(out, armed, delta)
    # Saat HP memegang kendali, keyboard tetap disarm agar tidak "melompat" bila HP putus.
    _keyboard.disarm()
    return out


# Low-pass ringan agar burst Wi-Fi tidak menyentak. Saat disarm nilai mentah dipakai,
# dan penurunan throttle selalu langsung (tidak diperlambat).
func _smooth_input(out: Dictionary, armed: bool, delta: float) -> void:
    if not armed:
        _smooth.clear()
        return
    var alpha := 1.0 - exp(-SMOOTH_RATE * delta)
    for key in SMOOTH_KEYS:
        if not out.has(key):
            continue
        var target := float(out[key])
        var value := target
        if _smooth.has(key):
            var previous: float = _smooth[key]
            if key != "throttle" or target > previous:
                value = lerpf(previous, target, alpha)
        _smooth[key] = value
        out[key] = value


func _send_control(control: Dictionary) -> void:
    if not _cb_control.is_empty():
        _invoke(_cb_control, [control])
        return
    var state := _state()
    if state != null and "last_control_input" in state:
        state.set("last_control_input", control)
    if not _warned_control:
        _warned_control = true
        push_warning("[Flight] Tidak ada method kontrol di DronePhysicsBody/FlightController.")


func _on_action(action: String) -> void:
    match action:
        "trigger_payload":
            _fire_payload()
        "cam_next":
            _hud.notify_event("Kamera: " + _camera.cycle_mode())
        "respawn":
            respawn()
        "world_reset":
            reset_world()
        "next_zone":
            switch_zone(zones.keys()[(_zone_index + 1) % zones.size()])
        "mute":
            AudioServer.set_bus_mute(0, not AudioServer.is_bus_mute(0))
        "return_to_workbench":
            var state := _state()
            if state != null and "force_android_ui" in state:
                state.set("force_android_ui", false)
            if _find_method(state, ["set_mode"], ["workbench"]).is_empty():
                push_warning("[Flight] GameState.set_mode tidak tersedia.")
            else:
                state.call("set_mode", "workbench")


func _exit_tree() -> void:
    AudioServer.set_bus_mute(0, false)
    var bus := get_node_or_null("/root/EventBus")
    if bus != null:
        if bus.is_connected("controller_input_updated", _on_net_input):
            bus.disconnect("controller_input_updated", _on_net_input)
        if bus.has_signal("entity_destroyed") and bus.is_connected("entity_destroyed", _on_entity_destroyed):
            bus.disconnect("entity_destroyed", _on_entity_destroyed)
    if is_instance_valid(_server) and _server.has_signal("control_received") \
            and _server.is_connected("control_received", _on_net_input):
        _server.disconnect("control_received", _on_net_input)


# ---------- Notifikasi dan statistik ----------

func _connect_events() -> void:
    var bus := get_node_or_null("/root/EventBus")
    if bus == null or not bus.has_signal("entity_destroyed"):
        return
    if not bus.is_connected("entity_destroyed", _on_entity_destroyed):
        bus.connect("entity_destroyed", _on_entity_destroyed)


func _on_entity_destroyed(entity_type: String, at: Vector3, score_points: int) -> void:
    _hud.notify_event(entity_type.to_upper() + " HANCUR!")
    var state := _state()
    if state != null and state.has_method("record_kill"):
        state.call("record_kill", entity_type, score_points, at)


func _update_stats() -> void:
    var counts := {"tank": 0, "kendaraan": 0, "gedung": 0, "npc": 0}
    var tanks := PackedVector3Array()
    for node in get_tree().get_nodes_in_group("damageable"):
        var kind: String = Minimap.classify(node)
        if counts.has(kind) and Minimap.is_alive(node):
            counts[kind] += 1
            if kind == "tank" and node is Node3D:
                tanks.append(node.global_position)
    if _stats_ready:
        for kind in counts:
            if counts[kind] < _stats.get(kind, 0):
                _hud.notify_event(kind.to_upper() + " HANCUR!")
    _stats = counts
    _stats_ready = true
    _hud.set_tanks(tanks)


# ---------- Status arming ----------

func _actual_armed() -> Variant:
    for target in [_fc, _drone]:
        var value: Variant = _prop(target, ["armed", "is_armed"])
        if value is bool:
            return value
    return null


func _update_arm_block(delta: float, requested: bool, actual: Variant, throttle: float) -> void:
    var reason := ""
    var targets := [_fc, _drone]
    for i in targets.size():
        var value: Variant = null
        if i < _cb_arm_reason.size():
            value = _invoke(_cb_arm_reason[i])
        if value == null:
            value = _prop(targets[i], ["arm_block_reason"])
        if value is String and not value.is_empty():
            reason = value
            break
    if requested and actual is bool and not actual:
        _arm_fail_time += delta
    else:
        _arm_fail_time = 0.0
    if reason.is_empty() and _arm_fail_time > 0.2 and throttle >= ARM_THROTTLE_LIMIT:
        reason = "Turunkan THR ke <12%"
    if reason != _arm_block_reason and not reason.is_empty() and requested:
        _hud.notify_event(reason)
    _arm_block_reason = reason


# ---------- Loop utama ----------

func _physics_process(delta: float) -> void:
    if _drone == null or not is_instance_valid(_drone):
        return
    _payload_cooldown = maxf(_payload_cooldown - delta, 0.0)
    var connected := _is_connected()
    var control := _gather_input(delta, connected)

    # Aksi hanya dipicu saat tombol berubah dari lepas ke tekan.
    var fired: Array[String] = []
    for action in ACTIONS:
        var now := _truthy(control.get(action, false))
        if now and not _prev_actions.get(action, false):
            fired.append(action)
        _prev_actions[action] = now
    for action in fired:
        _on_action(action)
        if action in ["respawn", "world_reset", "return_to_workbench"]:
            return

    control["home_position"] = _home
    _send_control(control)

    var requested := _truthy(control.get("armed", control.get("arm", false)))
    var throttle := float(control.get("throttle", 0.0))
    var actual: Variant = _actual_armed()
    var armed: bool = actual if actual is bool else requested
    _update_arm_block(delta, requested, actual, throttle)
    if _drone.get_script() == null and armed:
        # Gerak sederhana hanya jika DronePhysicsBody tidak ada.
        _drone.rotate_y(-float(control.get("yaw", 0.0)) * 2.0 * delta)
        var move := Vector3(float(control.get("roll", 0.0)), 0.0, -float(control.get("pitch", 0.0)))
        _drone.position += _drone.basis * move * 12.0 * delta
        _drone.position.y = maxf(_drone.position.y + (throttle - 0.5) * 10.0 * delta, 0.2)

    var motor := throttle if armed else 0.0
    var pos := _drone.global_position
    _speed = lerpf(_speed, pos.distance_to(_last_pos) / delta, 0.2)
    _last_pos = pos

    _stats_timer -= delta
    if _stats_timer <= 0.0:
        _stats_timer = 0.33
        _update_stats()

    var data := _build_data(control, connected, armed, pos)
    _update_drone_fx(delta, armed, motor, data)
    _hud.update_hud(data)

    _telemetry_timer += delta
    if _telemetry_timer >= 1.0 / 15.0:
        _telemetry_timer = fmod(_telemetry_timer, 1.0 / 15.0)
        var packet := {}
        for key in ["voltage", "percent", "current", "esc_temp", "integrity", "ammo",
                "armed", "mode", "altitude", "speed_kmh", "home_distance",
                "throttle", "roll_rad", "pitch_rad", "arm_block_reason"]:
            packet[key] = data[key]
        _server_call("send_telemetry", [packet])


func _update_drone_fx(delta: float, armed: bool, motor: float, data: Dictionary) -> void:
    if not _cb_mesh_rpm.is_empty():
        var integrity: Variant = data.get("integrity")
        var esc_temp: Variant = data.get("esc_temp")
        _invoke(_cb_mesh_rpm, [_motor_rpms(), delta, armed,
            float(integrity) if (integrity is float or integrity is int) else 100.0,
            float(esc_temp) if (esc_temp is float or esc_temp is int) else 25.0])
    elif not _cb_mesh_legacy.is_empty():
        _invoke(_cb_mesh_legacy, [delta, motor])
    else:
        _invoke(_cb_mesh_throttle, [motor])
    _invoke(_cb_audio, [motor, _speed])


func _build_data(control: Dictionary, connected: bool, armed: bool, pos: Vector3) -> Dictionary:
    var raw: Variant = _invoke(_cb_telemetry)
    var telemetry: Dictionary = raw if raw is Dictionary else {}
    var read := func(keys: Array) -> Variant:
        for key in keys:
            if telemetry.has(key):
                return telemetry[key]
        return _prop(_drone, keys)

    var source := "KEYBOARD"
    if str(control.get("source", "keyboard")).to_lower() != "keyboard":
        var device: Variant = _server_call("get_client_name")
        if device == null:
            device = _server_status().get("dev_name", "HP")
        source = "ANDROID: " + str(device)

    var pairing: Variant = _server_call("get_pairing_id")
    if pairing == null:
        pairing = _prop(_state(), ["session_pair_code"], "")

    var basis_now := _drone.global_transform.basis.orthonormalized()
    var forward := -basis_now.z

    return {
        "voltage": read.call(["battery_voltage", "voltage", "vbat"]),
        "percent": read.call(["battery_percent", "battery_pct"]),
        "current": read.call(["current_a", "battery_current", "amps"]),
        "esc_temp": read.call(["esc_temp", "esc_temp_c"]),
        "integrity": read.call(["integrity", "integrity_pct", "health"]),
        "ammo": read.call(["payload_ammo", "ammo"]),
        "armed": armed,
        "arm_block_reason": _arm_block_reason,
        "throttle": float(control.get("throttle", 0.0)),
        "mode": _mode_name(control.get("flight_mode", control.get("mode", "ANGLE"))),
        "rth": _truthy(control.get("rth", false)),
        "camera": _camera.get_mode(),
        "source_text": source,
        "connected": connected,
        "pairing_id": str(pairing),
        "altitude": pos.y,
        "speed_kmh": _speed * 3.6,
        "home_distance": Vector2(pos.x - _home.x, pos.z - _home.z).length(),
        "stats": _stats,
        "position": pos,
        "forward": forward,
        "home": _home,
        "roll_rad": atan2(-basis_now.x.y, basis_now.y.y),
        "pitch_rad": asin(clampf(forward.y, -1.0, 1.0)),
        "range_m": _vtx_range_m,
        "analog": _is_analog,
    }
