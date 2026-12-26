class_name FlightWorldMain
extends Node3D

const KeyboardScript = preload("res://scripts/flight/keyboard_fallback.gd")
const CameraScript = preload("res://scripts/flight/camera_rig.gd")
const HudScript = preload("res://scripts/flight/flight_hud.gd")
const Minimap = preload("res://scripts/flight/minimap_widget.gd")

const PATHS := {
    "world": "res://scripts/world/world_generator.gd",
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

# Titik spawn (x, z) dan tinggi tanah cadangan per zona resmi.
const ZONE_SPAWNS := {
    "city": Vector3(0, 2.0, 0),
    "forest": Vector3(-430, 0.0, -390),
    "military": Vector3(320, 4.0, 340),
    "lake": Vector3(-307, 0.8, 320),
    "desert": Vector3(550, 0.0, -530),
}
const ZONE_ALIASES := {"kota": "city", "hutan": "forest", "militer": "military", "base": "military",
    "danau": "lake", "gurun": "desert"}
const SPAWN_CLEARANCE := 0.5

var zones := ZONE_SPAWNS.duplicate()

var _systems: Array[Node] = []
var _world: Node = null
var _impact: Node = null
var _audio: Node = null
var _drone: Node3D = null
var _fc: Node = null
var _mesh: Node3D = null
var _server: Node = null
var _bridge: Variant = null
var _keyboard: Node
var _camera: Node3D
var _hud: CanvasLayer

var _config := {}
var _home := Vector3(0, 2.5, 0)
var _zone := "city"
var _settle_frames := 0
var _using_net := false
var _zone_index := 0
var _last_pos := Vector3.ZERO
var _speed := 0.0
var _prev_actions := {}
var _net_input := {}
var _net_time := 0
var _telemetry_timer := 0.0
var _stats := {}
var _stats_timer := 0.0
var _stats_ready := false
var _payload_cooldown := 0.0
var _warned_control := false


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
    _zone = _requested_zone()
    _zone_index = zones.keys().find(_zone)
    _home = zones[_zone] + Vector3(0, SPAWN_CLEARANCE, 0)
    var tuning: Variant = _config.get("tuning", {})
    if tuning is Dictionary:
        _keyboard.flight_mode = str(tuning.get("flight_mode_default", "ANGLE")).to_upper()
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
    if not (obj is Object) or not is_instance_valid(obj):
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
    if obj is Object and is_instance_valid(obj):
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


# ---------- Zona dan tinggi tanah ----------

func _normalize_zone(zone_name: String) -> String:
    var key := zone_name.to_lower()
    key = ZONE_ALIASES.get(key, key)
    return key if zones.has(key) else ""


func _requested_zone() -> String:
    var state := get_node_or_null("/root/GameState")
    var value: Variant = _call_any(state, ["get_spawn_zone"])
    if value == null:
        value = _prop(state, ["spawn_zone", "current_spawn_zone", "selected_zone"])
    var key := _normalize_zone(str(value)) if value != null else ""
    return key if key != "" else "city"


func _world_data() -> Dictionary:
    var data: Variant = _call_any(_world, ["get_world_data"])
    if data == null:
        data = _prop(_world, ["world_data"])
    return data if data is Dictionary else {}


func _ground_height(zone_name: String) -> float:
    var spot: Vector3 = zones[zone_name]
    if _world == null:
        return 0.0
    var ground: float = spot.y
    var top: float = 400.0
    var fn: Variant = _world_data().get("height_fn")
    if fn is Callable and fn.is_valid():
        var h: Variant = fn.call(spot.x, spot.z)
        if h is float or h is int:
            # Dermaga berada di atas permukaan air, bukan dasar danau.
            ground = maxf(float(h), spot.y) if zone_name == "lake" else float(h)
            top = ground + 3.0
    var query := PhysicsRayQueryParameters3D.create(
        Vector3(spot.x, top, spot.z), Vector3(spot.x, -100.0, spot.z), 1)
    if _drone is CollisionObject3D:
        query.exclude = [_drone.get_rid()]
    var hit := get_world_3d().direct_space_state.intersect_ray(query)
    if not hit.is_empty():
        var y: float = hit["position"].y
        ground = maxf(ground, y) if top < 400.0 else y
    return ground


# Dipanggil setelah collision dunia sudah terdaftar di server fisika.
func _finish_spawn() -> void:
    _home = zones[_zone]
    _home.y = _ground_height(_zone) + SPAWN_CLEARANCE
    if _drone.has_method("repair_and_reset"):
        _drone.call("repair_and_reset", _home, 0.0)
        _drone.set("freeze", false)
    else:
        _drone.global_position = _home
    _call_any(_fc, ["reset_controllers"])
    _call_any(_fc, ["set_home_position", "set_home"], [_home])
    _last_pos = _home


# ---------- Konfigurasi ----------

func _load_config() -> Dictionary:
    var config: Variant = _call_any(get_node_or_null("/root/GameState"), ["get_drone_config"])
    if config is Dictionary and not config.is_empty():
        return config.duplicate(true)
    var presets: Variant = _make("presets")
    var preset: Variant = _call_any(presets, ["get_default_preset"])
    if presets is Node:
        presets.free()
    if preset is Dictionary:
        return preset.get("config", preset).duplicate(true)
    return {}


func _setup_camera_spec() -> void:
    var fov: Variant = _search(_config, ["fov", "fov_deg", "camera_fov"])
    if fov == null:
        var parts: Variant = _make("parts")
        var parts_cfg: Variant = _config.get("parts", {})
        var camera_id: Variant = parts_cfg.get("camera") if parts_cfg is Dictionary else _config.get("camera")
        if camera_id is String:
            var spec: Variant = _call_any(parts, ["get_part", "get_part_by_id"], [camera_id])
            if spec == null:
                spec = _call_any(parts, ["get_part", "get_part_by_id"], ["camera", camera_id])
            fov = _search(spec, ["fov", "fov_deg"])
        if parts is Node:
            parts.free()
    if fov is float or fov is int:
        _camera.set_fpv_fov(float(fov))


# ---------- Dunia ----------

func _build_world() -> void:
    _world = _add_system("world", [])
    if _world != null and _world.get_child_count() == 0:
        _call_any(_world, ["generate_world", "generate", "build_world", "build"])
    for key in ["traffic", "npc", "fish"]:
        _add_system(key, [_world])
    _impact = _add_system("impact", [_world])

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
    if _drone is RigidBody3D:
        _drone.set("freeze", true)
    add_child(_drone)

    if _drone.has_method("configure"):
        _drone.call("configure", _config, _fc)
    if _fc != null:
        _call_any(_fc, ["configure"], [_config])
    if _drone.has_signal("payload_detonated"):
        _drone.connect("payload_detonated", _on_payload_detonated)
    _settle_frames = 2
    _call_any(_mesh, ["build_from_config", "build", "build_drone", "apply_config"], [_config])

    for signal_name in ["crashed", "impacted", "collision_impact"]:
        if _drone.has_signal(signal_name):
            _drone.connect(signal_name, _on_drone_impact)

    _last_pos = at
    _speed = 0.0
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
    if key == "":
        push_warning("[Flight] Zona tidak dikenal: " + zone_name)
        return
    _zone_index = zones.keys().find(key)
    _zone = key
    _home = zones[key] + Vector3(0, SPAWN_CLEARANCE, 0)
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
    if not _drone.has_method("trigger_payload"):
        return
    var result: Variant = _drone.call("trigger_payload")
    if result is Dictionary and not result.get("ok", false):
        _hud.notify_event("Payload kosong")


func _on_payload_detonated(pos: Vector3, radius: float, damage: float) -> void:
    if damage > 0.0:
        _call_any(_impact, ["trigger_explosion"], [pos, radius, damage])
        _call_any(_audio, ["play_explosion"])
        var distance := pos.distance_to(_drone.global_position)
        _camera.add_shake(clampf(1.0 - distance / 60.0, 0.15, 1.0))


# ---------- Jaringan dan input ----------

func _setup_network() -> void:
    _server = _make_node("server")
    if _server != null:
        add_child(_server)
        if not _truthy(_call_any(_server, ["is_running", "is_listening"])):
            _call_any(_server, ["start_server", "start"])
        for signal_name in ["control_received", "input_received", "control_input_received"]:
            if _server.has_signal(signal_name):
                _server.connect(signal_name, _on_net_input)
    var trust := _make_node("trust")
    if trust != null:
        add_child(trust)
        _call_any(trust, ["setup", "bind_server", "attach_server"], [_server])
    _bridge = _make("bridge")
    if _bridge is Node:
        add_child(_bridge)


func _on_net_input(data: Variant = null) -> void:
    if data is Dictionary:
        _net_input = data
        _net_time = Time.get_ticks_msec()


func _is_connected() -> bool:
    var state: Variant = _call_any(_server, ["is_client_connected", "has_client", "is_device_connected"])
    if state == null:
        state = _prop(_server, ["client_connected"])
    if state == null:
        return Time.get_ticks_msec() - _net_time < 1000 and _net_time > 0
    return _truthy(state)


func _gather_input(delta: float, connected: bool) -> Dictionary:
    var keys: Dictionary = _keyboard.poll_input(delta)
    var pulled: Variant = _call_any(_server, ["get_latest_input", "get_control_input", "get_last_input"])
    if pulled is Dictionary and not pulled.is_empty():
        _net_input = pulled
        _net_time = Time.get_ticks_msec()
    # Input basi (> 500 ms) tidak dipakai.
    if not connected or _net_input.is_empty() or Time.get_ticks_msec() - _net_time > 500:
        # HP sedang memegang kendali lalu hilang: jalankan failsafe,
        # kecuali pilot PC mengambil alih dengan menekan R.
        if _using_net and not keys.get("arm", false):
            var lost := _net_input.duplicate()
            lost["signal_ok"] = false
            lost["source"] = "android"
            for action in ACTIONS:
                lost[action] = keys.get(action, false)
            return lost
        _using_net = false
        return keys
    _using_net = true

    var merged: Variant = _call_any(_bridge,
        ["merge_inputs", "merge", "resolve_input", "resolve"], [keys, _net_input])
    var out: Dictionary
    if merged is Dictionary and not merged.is_empty():
        out = merged.duplicate()
    else:
        out = _net_input.duplicate()
        out["source"] = "android"
    for action in ACTIONS:
        out[action] = _truthy(out.get(action, false)) or _truthy(keys.get(action, false))
    out["signal_ok"] = true
    return out


func _send_control(control: Dictionary) -> void:
    for target in [_drone, _fc]:
        var found := _find_method(target, CONTROL_METHODS, [control])
        if not found.is_empty():
            target.callv(found["name"], found["args"])
            return
    var state := get_node_or_null("/root/GameState")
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
            var state := get_node_or_null("/root/GameState")
            if _find_method(state, ["set_mode"], ["workbench"]).is_empty():
                push_warning("[Flight] GameState.set_mode tidak tersedia.")
            else:
                state.call("set_mode", "workbench")


func _exit_tree() -> void:
    AudioServer.set_bus_mute(0, false)


# ---------- Notifikasi dan statistik ----------

func _connect_events() -> void:
    var bus := get_node_or_null("/root/EventBus")
    if bus == null:
        return
    for signal_name in ["target_destroyed", "object_destroyed", "entity_destroyed", "kill_feed"]:
        if bus.has_signal(signal_name):
            bus.connect(signal_name, _on_destroyed)


func _on_destroyed(a: Variant = null, _b: Variant = null, _c: Variant = null) -> void:
    var label := "Target"
    if a is String or a is StringName:
        label = str(a)
    elif a is Node:
        label = Minimap.classify(a)
    _hud.notify_event(label.to_upper() + " HANCUR!")


func _update_stats() -> void:
    var counts := {"tank": 0, "kendaraan": 0, "gedung": 0, "npc": 0}
    for node in get_tree().get_nodes_in_group("damageable"):
        var kind := Minimap.classify(node)
        if counts.has(kind) and Minimap.is_alive(node):
            counts[kind] += 1
    if _stats_ready:
        for kind in counts:
            if counts[kind] < _stats.get(kind, 0):
                _hud.notify_event(kind.to_upper() + " HANCUR!")
    _stats = counts
    _stats_ready = true


# ---------- Loop utama ----------

func _physics_process(delta: float) -> void:
    if _drone == null or not is_instance_valid(_drone):
        return
    if _settle_frames > 0:
        _settle_frames -= 1
        if _settle_frames == 0:
            _finish_spawn()
        return
    # Jaring pengaman bila drone menembus lantai.
    if _drone.global_position.y < -60.0:
        respawn()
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

    var armed := _truthy(control.get("arm", control.get("armed", false)))
    if _drone.has_method("get_is_armed"):
        armed = _drone.call("get_is_armed")
    var throttle := float(control.get("throttle", 0.0))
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

    _call_any(_mesh, ["update_visuals", "update_visual_state", "animate_props", "set_throttle"],
        [delta, motor])
    if _find_method(_mesh, ["update_visuals", "update_visual_state", "animate_props"], [delta, motor]).is_empty():
        _call_any(_mesh, ["set_throttle", "set_motor_speed"], [motor])
    _call_any(_audio, ["update_motor_sound", "update_motor", "update_motors", "set_throttle"],
        [motor, _speed])

    _stats_timer -= delta
    if _stats_timer <= 0.0:
        _stats_timer = 0.5
        _update_stats()

    var data := _build_data(control, connected, armed, pos)
    _hud.update_hud(data)

    _telemetry_timer += delta
    if _telemetry_timer >= 1.0 / 15.0:
        _telemetry_timer = fmod(_telemetry_timer, 1.0 / 15.0)
        var packet := {}
        for key in ["voltage", "percent", "current", "esc_temp", "integrity", "ammo",
                "armed", "mode", "altitude", "speed_kmh", "home_distance"]:
            packet[key] = data[key]
        _call_any(_server, ["send_telemetry"], [packet])


func _build_data(control: Dictionary, connected: bool, armed: bool, pos: Vector3) -> Dictionary:
    var raw: Variant = _call_any(_drone, ["get_telemetry", "get_telemetry_data", "get_status"])
    var telemetry: Dictionary = raw if raw is Dictionary else {}
    var read := func(keys: Array) -> Variant:
        for key in keys:
            if telemetry.has(key):
                return telemetry[key]
        return _prop(_drone, keys)

    var source := "KEYBOARD"
    if str(control.get("source", "keyboard")).to_lower() != "keyboard":
        var device: Variant = _call_any(_server, ["get_client_name", "get_device_name"])
        if device == null:
            device = _prop(_server, ["client_name", "device_name"], "HP")
        source = "ANDROID: " + str(device)

    var pairing: Variant = _call_any(_server, ["get_pairing_id", "get_pair_id", "get_pairing_code"])
    if pairing == null:
        pairing = _prop(_server, ["pairing_id", "pairing_code"], "")

    var range_m: Variant = _search(_config, ["range_m", "vtx_range_m"])
    var basis_now := _drone.global_transform.basis.orthonormalized()
    var forward := -basis_now.z

    return {
        "voltage": read.call(["battery_v", "battery_voltage", "voltage", "vbat"]),
        "percent": read.call(["battery_percent", "battery_pct"]),
        "current": read.call(["current_a", "battery_current", "amps"]),
        "esc_temp": read.call(["esc_temp", "esc_temp_c"]),
        "integrity": float(telemetry.get("integrity", 1.0)) * 100.0,
        "block_reason": "" if armed else str(telemetry.get("arm_block_reason", "")),
        "ammo": read.call(["payload_ammo", "ammo"]),
        "armed": armed,
        "mode": str(_fc.call("get_active_mode")) if _fc != null else "ANGLE",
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
        "range_m": float(range_m) if (range_m is float or range_m is int) else 500.0,
        "analog": str(_config).to_lower().contains("analog"),
    }
