class_name FlightWorldMain
extends Node3D

const KeyboardScript = preload("res://scripts/flight/keyboard_fallback.gd")
const CameraScript = preload("res://scripts/flight/camera_rig.gd")
const HudScript = preload("res://scripts/flight/flight_hud.gd")
const Minimap = preload("res://scripts/flight/minimap_widget.gd")
const TerrainScript = preload("res://scripts/world/terrain_chunk_builder.gd")
const Layout = preload("res://scripts/world/biome_layout.gd")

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
const NET_HOLD_MS := 1500
const SMOOTH_NET_INPUT := true
const SMOOTH_RATE := 25.0
const SMOOTH_KEYS: Array[String] = ["roll", "pitch", "yaw", "throttle"]
const TELEMETRY_METHODS := ["get_telemetry", "get_telemetry_data", "get_status"]
const MESH_LEGACY := ["update_visuals", "update_visual_state", "animate_props"]
const ARM_THROTTLE_LIMIT := 0.12
const FUSE_SEC := 0.2
const BLAST_RADIUS := 26.0
const BLAST_DAMAGE := 150.0
const FAST_IMPACT_SPEED := 9.0
const SPAWN_GRACE_MS := 800
const EXPLOSION_FX_PATH := "res://scripts/combat/explosion_fx.gd"
const WRECK_REASON := "Drone meledak - tekan Respawn"
const BEACON_MIN_HEIGHT := 12.0
const BEACON_MAX_WIDTH := 3.0
const SPAWN_CLEARANCE := 2.2
const SETTLE_FRAMES := 4
const SPAWN_SEARCH_RADII: Array[float] = [0.0, 6.0, 12.0, 20.0, 32.0]
const FALL_THROUGH_DEPTH := 0.6
const TANK_TARGET := 6
const TANK_PATH := "res://scripts/combat/tank_actor.gd"
# Titik jaga di dalam MILITARY_RECT. Dua pertama mengapit gerbang barat, di luar badan jalan.
# Koordinat acuan di rect lama; dipetakan proporsional ke Layout.MILITARY_RECT.
const MIL_REF_RECT := Rect2(510.0, 272.0, 612.0, 612.0)
const TANK_POSTS: Array[Vector2] = [Vector2(540, 556), Vector2(540, 600), Vector2(660, 360),
    Vector2(980, 380), Vector2(980, 700), Vector2(660, 700), Vector2(900, 660), Vector2(740, 480)]
# Apron pangkalan udara harus bebas tank.
const AIRBASE_APRON_RECT := Rect2(640.0, 780.0, 320.0, 75.0)
const APRON_PATROL_MAX_Z := 755.5
# Cabang dunia yang lampu/ornamennya tidak boleh disembunyikan _remove_beacons().
const PROTECTED_PROPS: Array[String] = ["tunnelglow", "monorail", "lighthouse", "mercusuar",
    "coast", "worship", "streetlamp", "lamppost", "candi", "temple", "pyramid",
    "station", "radar", "runway", "beaconok"]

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
var _home_pos := Vector3.ZERO
var _last_pos := Vector3.ZERO
var _speed := 0.0
var _prev_actions := {}
var _net_input := {}
var _net_time := 0
var _frame_no := -1
var _frame_ms := 0
var _frame_gap_ms := 0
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
var _fx_script: Variant = null
var _fx_has_blast := false
var _fuse_left := -1.0
var _wrecked := false
var _blast_cause := "payload"
var _blast_origin := Vector3.ZERO
var _blast_velocity := Vector3.ZERO
var _wreck_root: Node3D = null
var _spawn_ms := 0
var _restore_cam_mode := ""
var _terrain: Variant = null
var _own_terrain: Variant = null
var _seed_used := DEFAULT_SEED
var _settle_frames := 0
var _guards_pending := false
# True bila DronePhysicsBody sendiri yang menggerakkan baling-baling.
var _drone_drives_props := false
var _wants_object_cache := {}
var _tel_args: Array = [{}]
var _tel_last_ms := 0

# v3.7
const V37_SPAWN_GRACE_FRAMES := 90
const V37_AIRBORNE_AGL := 1.0
const V37_HOVER_THR := 0.5
const V37_K_VOLTAGE := ["battery_voltage", "voltage", "vbat"]
const V37_K_PERCENT := ["battery_percent", "battery_pct"]
const V37_K_CURRENT := ["current_a", "battery_current", "amps"]
const V37_K_ESC_TEMP := ["esc_temp", "esc_temp_c"]
const V37_K_INTEGRITY := ["integrity", "integrity_pct", "health"]
const V37_K_AMMO := ["payload_ammo", "ammo"]
const V37_K_ARMED := ["armed", "is_armed"]
const V37_PACKET_KEYS := ["voltage", "percent", "current", "esc_temp", "integrity", "ammo",
    "armed", "mode", "altitude", "speed_kmh", "home_distance",
    "throttle", "roll_rad", "pitch_rad", "arm_block_reason"]
var _v37_grace_frames := 0
var _v37_was_net := false
var _v37_last_armed := false
var _v37_agl := 0.0
var _v37_failsafe_on := false
var _v37_data := {}
var _v37_no_telemetry := {}

# v6.0
const V6_HELPERS: Array[String] = ["01_terrain_polish", "02_atmosphere", "03_foliage",
    "04_water", "05_roads", "06_city", "07_transit", "08_military", "09_landmarks",
    "10_life", "11_polish"]
const V6_QUALITY_NAMES: Array[String] = ["KENTANG", "SEIMBANG", "TINGGI"]
# SEIMBANG sama dengan nilai bawaan WorldManager.
const V6_SHADOW_DIST: Array[float] = [20.0, 34.0, 55.0]
const V6_FOG_BEGIN: Array[float] = [90.0, 115.0, 135.0]
const V6_FOG_END: Array[float] = [220.0, 275.0, 285.0]
var _v6_quality: int = 1


func _ready() -> void:
    Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
    _config = _load_config()
    _v6_quality = clampi(int(Engine.get_meta("v6_quality", 1)), 0, 2)
    Engine.set_meta("v6_quality", _v6_quality)

    _audio = _make_node("audio")
    if _audio != null:
        add_child(_audio)
    _cache_fx()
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
    _drone_drives_props = _detect_drone_prop_driver()
    _cb_audio = _bind(_audio, ["update_motor_sound", "update_motor", "update_motors",
        "set_throttle"], [0.0, 0.0])


# Cegah update_visuals dipanggil dua kali per frame.
# Di build tanpa source (token biner) dianggap drone yang menggerakkan.
func _detect_drone_prop_driver() -> bool:
    if _drone == null:
        return false
    var script: Script = _drone.get_script() as Script
    while script != null:
        var source: String = script.source_code
        if source.is_empty():
            return true
        for line in source.split("\n"):
            if line.get_slice("#", 0).contains("update_visuals"):
                return true
        script = script.get_base_script()
    return false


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
        _seed_used = _world_seed()
        _world.build_world(active_zone, _seed_used)
        _terrain = _resolve_terrain()
        _impact = _world.get_impact_system()
        for zone_name in zones.keys():
            var spawn: Transform3D = _world.get_spawn_transform(zone_name)
            var origin := spawn.origin
            origin.y = _ground_y(origin.x, origin.z, origin.y - SPAWN_CLEARANCE) + SPAWN_CLEARANCE
            zones[zone_name] = origin
            _zone_yaw[zone_name] = spawn.basis.get_euler().y
    _home = zones[active_zone]
    _home_yaw = _zone_yaw.get(active_zone, 0.0)

    if _world == null:
        _terrain = null
        _add_fallback_ground()
    else:
        _remove_beacons()
        _guards_pending = true
    if find_children("*", "DirectionalLight3D", true, false).is_empty():
        var sun := DirectionalLight3D.new()
        sun.rotation_degrees = Vector3(-55, 30, 0)
        add_child(sun)
        _systems.append(sun)
    _give_terrain_sampler()


# Tiang putih vertikal di area kota disembunyikan. Dijalankan sekali per dunia.
func _remove_beacons() -> void:
    var hidden := 0
    for node in _world.find_children("*", "MeshInstance3D", true, false):
        var visual := node as MeshInstance3D
        if visual.mesh == null or visual.mesh.get_surface_count() == 0:
            continue
        var at := visual.global_position
        if Vector2(at.x, at.z).distance_to(Layout.CITY_CENTER) > Layout.SUBURB_RADIUS:
            continue
        var extent := visual.mesh.get_aabb().size * visual.global_transform.basis.get_scale().abs()
        if extent.y < BEACON_MIN_HEIGHT or maxf(extent.x, extent.z) > BEACON_MAX_WIDTH:
            continue
        if _is_protected_prop(visual):
            continue
        if not str(visual.name).to_lower().contains("beacon"):
            var material := visual.get_active_material(0) as BaseMaterial3D
            if material == null:
                continue
            # Hanya yang menyala/unshaded/transparan, supaya antena atap biasa tetap ada.
            var glowing := material.emission_enabled \
                or material.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED \
                or material.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED
            var color := material.emission if material.emission_enabled else material.albedo_color
            if not glowing or color.v < 0.8 or color.s > 0.5:
                continue
        visual.visible = false
        hidden += 1
    if hidden > 0:
        print("[Flight] Tiang beacon disembunyikan: %d" % hidden)


func _is_protected_prop(node: Node) -> bool:
    var current: Node = node
    while current != null and current != _world:
        var label := str(current.name).to_lower().replace("_", "")
        for word in PROTECTED_PROPS:
            if label.contains(word):
                return true
        current = current.get_parent()
    return false


# ---------- Terrain dan spawn aman ----------

# Pakai builder milik WorldManager bila ada; kalau tidak, buat sendiri sekali.
func _resolve_terrain() -> Variant:
    for info in _world.get_property_list():
        var value: Variant = _world.get(info["name"])
        if value is Object and is_instance_valid(value) and value.get_script() == TerrainScript:
            return value
    if _own_terrain == null:
        _own_terrain = TerrainScript.new()
    return _own_terrain


# Argumen disusun mengikuti signature asli set_terrain_sampler milik drone.
func _give_terrain_sampler() -> void:
    if _terrain == null or _drone == null or not is_instance_valid(_drone):
        return
    if not _drone.has_method("set_terrain_sampler"):
        return
    var wants_object := false
    var script: Script = _drone.get_script() as Script
    if script != null:
        if not _wants_object_cache.has(script):
            _wants_object_cache[script] = script.source_code.contains(".sample_height(")
        wants_object = _wants_object_cache[script]
    for info in _drone.get_method_list():
        if info["name"] != "set_terrain_sampler":
            continue
        var params: Array = info["args"]
        var needed: int = params.size() - info["default_args"].size()
        var args: Array = []
        for i in maxi(needed, mini(params.size(), 2)):
            var hint: String = str(params[i]["name"]).to_lower()
            var type: int = int(params[i]["type"])
            if type == TYPE_CALLABLE:
                args.append(Callable(self, "_ground_y"))
            elif type == TYPE_OBJECT:
                args.append(_terrain)
            elif type == TYPE_INT or hint.contains("seed"):
                args.append(_seed_used)
            elif wants_object or hint.contains("terrain") or hint.contains("builder"):
                args.append(_terrain)
            else:
                args.append(Callable(self, "_ground_y"))
        _drone.callv("set_terrain_sampler", args)
        return


func _ground_y(x: float, z: float, fallback: float = 0.0) -> float:
    if _terrain == null:
        return fallback
    var height: float = _terrain.sample_height(x, z, _seed_used)
    return height


# Cari titik dekat "at" yang tidak berada di dalam pohon/rumah (yang punya collision).
func _safe_spawn(at: Vector3) -> Vector3:
    var space := get_world_3d().direct_space_state
    var skip: Array[RID] = []
    if _drone is CollisionObject3D:
        skip.append((_drone as CollisionObject3D).get_rid())
    var probe := SphereShape3D.new()
    probe.radius = 1.2
    var fallback := at
    for radius in SPAWN_SEARCH_RADII:
        var steps := 1 if radius == 0.0 else 8
        for i in steps:
            var angle := TAU * float(i) / float(steps)
            var x: float = at.x + cos(angle) * radius
            var z: float = at.z + sin(angle) * radius
            var ground := _ground_y(x, z, at.y - SPAWN_CLEARANCE)
            var ray := PhysicsRayQueryParameters3D.create(
                Vector3(x, ground + 60.0, z), Vector3(x, ground - 5.0, z))
            ray.exclude = skip
            var hit := space.intersect_ray(ray)
            var surface := ground
            if not hit.is_empty():
                var hit_pos: Vector3 = hit["position"]
                surface = maxf(ground, hit_pos.y)
            if radius == 0.0:
                fallback = Vector3(x, surface + SPAWN_CLEARANCE, z)
            if surface - ground > 0.6:
                continue
            var point := Vector3(x, surface + SPAWN_CLEARANCE, z)
            var query := PhysicsShapeQueryParameters3D.new()
            query.shape = probe
            query.transform = Transform3D(Basis.IDENTITY, point)
            query.exclude = skip
            if space.intersect_shape(query, 1).is_empty():
                return point
    return fallback


func _place_drone(at: Vector3) -> void:
    _drone.global_position = at
    var body := _drone as RigidBody3D
    if body != null:
        body.linear_velocity = Vector3.ZERO
        body.angular_velocity = Vector3.ZERO
    _last_pos = at
    _speed = 0.0


# Dipanggil setelah collision terrain terdaftar di physics server.
func _finish_spawn() -> void:
    if _guards_pending:
        _guards_pending = false
        _reinforce_military()
        # Sekali per dunia (awal dan setelah reset_world).
        _v6_apply_helpers()
    _home = _safe_spawn(_home)
    _home_pos = _home
    _place_drone(_home)
    for target in [_drone, _fc]:
        _call_any(target, ["set_home_position", "set_home"], [_home])
    var body := _drone as RigidBody3D
    if body != null:
        body.freeze = false
    _spawn_ms = Time.get_ticks_msec()
    _v37_grace_frames = V37_SPAWN_GRACE_FRAMES


# Jaring pengaman: trimesh terrain satu sisi, jadi drone yang lolos diangkat lagi.
func _guard_fall_through() -> void:
    if _wrecked or _terrain == null:
        return
    var pos := _drone.global_position
    var ground := _ground_y(pos.x, pos.z)
    if pos.y < ground - FALL_THROUGH_DEPTH:
        _place_drone(Vector3(pos.x, ground + SPAWN_CLEARANCE, pos.z))


# ---------- Penjaga markas militer ----------

func _reinforce_military() -> void:
    var count := 0
    var script: Variant = null
    for node in get_tree().get_nodes_in_group("damageable"):
        if Minimap.classify(node) != "tank" or not Minimap.is_alive(node) or not (node is Node3D):
            continue
        var at: Vector3 = (node as Node3D).global_position
        if Layout.MILITARY_RECT.has_point(Vector2(at.x, at.z)):
            count += 1
        if script == null:
            script = node.get_script()
    if script == null and ResourceLoader.exists(TANK_PATH):
        script = load(TANK_PATH)
    if not (script is GDScript) or not script.can_instantiate():
        push_warning("[Flight] Script TankActor tidak ditemukan, penjaga tidak ditambah.")
        return
    var post := 0
    while count < TANK_TARGET and post < TANK_POSTS.size():
        if not _spawn_guard_tank(script, _mil_point(TANK_POSTS[post]), post):
            break
        count += 1
        post += 1
    print("[Flight] Tank di markas militer: %d" % count)


func _mil_point(ref: Vector2) -> Vector2:
    var rel: Vector2 = (ref - MIL_REF_RECT.position) / MIL_REF_RECT.size
    return Layout.MILITARY_RECT.position + rel * Layout.MILITARY_RECT.size


func _spawn_guard_tank(script: GDScript, spot: Vector2, index: int) -> bool:
    var tank: Variant = script.new()
    if not (tank is Node3D):
        if tank is Node:
            tank.free()
        return false
    var at := Vector3(spot.x, _ground_y(spot.x, spot.y, 4.0), spot.y)
    var patrol := PackedVector3Array()
    var ratio: Vector2 = Layout.MILITARY_RECT.size / MIL_REF_RECT.size
    var inner: Rect2 = Layout.MILITARY_RECT.grow(-4.0)
    var apron_from: float = _mil_point(AIRBASE_APRON_RECT.position).x
    var apron_to: float = _mil_point(AIRBASE_APRON_RECT.end).x
    var patrol_max_z: float = _mil_point(Vector2(MIL_REF_RECT.position.x, APRON_PATROL_MAX_Z)).y
    for offset in [Vector2.ZERO, Vector2(36, 0), Vector2(36, 36), Vector2(0, 36)]:
        var p: Vector2 = spot + offset * ratio
        p = p.clamp(inner.position, inner.end)
        if p.x >= apron_from and p.x <= apron_to:
            p.y = minf(p.y, patrol_max_z)
        patrol.append(Vector3(p.x, _ground_y(p.x, p.y, 4.0), p.y))
    tank.position = at
    # Argumen setup disusun mengikuti signature asli TankActor (tipe, lalu nama).
    var setup_name := ""
    var setup_args: Array = []
    for info in tank.get_method_list():
        if info["name"] in ["setup", "initialize", "configure"]:
            setup_name = info["name"]
            var params: Array = info["args"]
            var needed: int = params.size() - info["default_args"].size()
            for i in needed:
                setup_args.append(_tank_argument(params[i], at, patrol, index))
            break
    add_child(tank)
    if not setup_name.is_empty():
        tank.callv(setup_name, setup_args)
    if tank.find_children("*", "MeshInstance3D", true, false).is_empty():
        push_warning("[Flight] TankActor tambahan tidak membentuk mesh; cek signature setup().")
        tank.queue_free()
        return false
    if not tank.is_in_group("damageable"):
        tank.add_to_group("damageable")
    _systems.append(tank)
    return true


func _tank_argument(param: Dictionary, at: Vector3, patrol: PackedVector3Array, index: int) -> Variant:
    var hint: String = str(param["name"]).to_lower()
    match int(param["type"]):
        TYPE_VECTOR3:
            return at
        TYPE_VECTOR2:
            return Vector2(at.x, at.z)
        TYPE_PACKED_VECTOR3_ARRAY:
            return patrol
        TYPE_ARRAY:
            return Array(patrol)
        TYPE_INT:
            return _seed_used if hint.contains("seed") else index
        TYPE_FLOAT:
            return at.y if hint.contains("height") or hint == "y" else 0.0
        TYPE_BOOL:
            return true
        TYPE_STRING:
            return "military"
        TYPE_CALLABLE:
            return Callable(self, "_ground_y")
    if hint.contains("terrain") or hint.contains("builder"):
        return _terrain
    if hint.contains("seed"):
        return _seed_used
    if hint.contains("patrol") or hint.contains("path") or hint.contains("point"):
        return patrol
    if hint.contains("pos") or hint.contains("spawn") or hint.contains("origin"):
        return at
    if hint.contains("world") or hint.contains("parent"):
        return _world
    return null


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


func _reset_watercraft() -> void:
    if _world == null or not is_instance_valid(_world):
        return
    var craft: Variant = _prop(_world, ["watercraft", "_watercraft", "watercraft_manager"])
    if not (craft is Node):
        craft = _world.find_child("*atercraft*", true, false)
    if craft is Node and is_instance_valid(craft) and craft.has_method("reset_all"):
        craft.call("reset_all")


func reset_world() -> void:
    _reset_watercraft()
    for node in _systems:
        if is_instance_valid(node):
            remove_child(node)
            node.queue_free()
    _systems.clear()
    _world = null
    _impact = null
    _terrain = null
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
    _give_terrain_sampler()
    # Dibekukan sampai collision siap; CCD mencegah tembus tanah saat menukik cepat.
    _settle_frames = SETTLE_FRAMES
    var rigid := _drone as RigidBody3D
    if rigid != null:
        rigid.continuous_cd = true
        rigid.freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
        rigid.freeze = true

    for target in [_drone, _fc]:
        _call_any(target, ["apply_config", "setup", "configure", "set_config", "load_config"], [_config])
        _call_any(target, ["set_home_position", "set_home"], [_home])
    _call_any(_mesh, ["build_from_config", "build", "build_drone", "apply_config"], [_config])

    for signal_name in ["crashed", "impacted", "collision_impact"]:
        if _drone.has_signal(signal_name):
            _drone.connect(signal_name, _on_drone_impact)
    if _drone.has_signal("impact_entity_hit"):
        _drone.connect("impact_entity_hit", _on_impact_entity_hit)
    _spawn_ms = Time.get_ticks_msec()

    _cache_drone_methods()
    _smooth.clear()
    _v37_grace_frames = V37_SPAWN_GRACE_FRAMES
    _v37_was_net = false
    _v37_last_armed = false
    _v37_failsafe_on = false
    _v37_agl = 0.0
    _home_pos = at
    _last_pos = at
    _speed = 0.0
    _arm_fail_time = 0.0
    _arm_block_reason = ""
    _camera.attach_target(_drone, _mesh)


func respawn() -> void:
    # Bangun drone baru: integrity, baterai, dan ammo kembali penuh.
    _clear_blast_state()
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


# PAYLOAD = ledakan diri: fuse -> ledakan -> bangkai, sampai pemain Respawn.
func _fire_payload() -> void:
    if _payload_cooldown > 0.0 or _drone == null or not is_instance_valid(_drone):
        return
    _start_detonation("payload", _drone.global_position)


func _on_impact_entity_hit(_collider: Node, hit_pos: Vector3, speed: float) -> void:
    # Grace dihitung per frame fisika juga, supaya load yang macet tidak menghabiskannya.
    if speed < FAST_IMPACT_SPEED or _v37_grace_frames > 0 \
            or Time.get_ticks_msec() - _spawn_ms < SPAWN_GRACE_MS:
        return
    _start_detonation("collision", hit_pos)


func _start_detonation(cause: String, origin: Vector3) -> void:
    if _wrecked or _fuse_left >= 0.0:
        return
    _payload_cooldown = 0.6
    _blast_cause = cause
    _blast_origin = origin
    var body := _drone as RigidBody3D
    _blast_velocity = body.linear_velocity if body != null else Vector3.ZERO
    _fuse_left = FUSE_SEC
    _set_armed_flash(true, 0.0)
    if _audio != null and _audio.has_method("play_payload_fuse"):
        _audio.call("play_payload_fuse")


func _tick_fuse(delta: float) -> void:
    if _fuse_left < 0.0:
        return
    _fuse_left -= delta
    if _fuse_left > 0.0:
        _set_armed_flash(true, 1.0 - _fuse_left / FUSE_SEC)
        return
    _fuse_left = -1.0
    _detonate()


func _set_armed_flash(active: bool, pulse_t: float) -> void:
    if _mesh != null and is_instance_valid(_mesh) and _mesh.has_method("set_payload_armed_flash"):
        _mesh.call("set_payload_armed_flash", active, pulse_t)


func _detonate() -> void:
    _wrecked = true
    var origin := _blast_origin
    # Ledakan payload mengikuti posisi drone saat fuse habis; tabrakan tetap di titik kena.
    if _blast_cause == "payload":
        origin = _drone.global_position
    var result := _apply_blast_damage(origin)
    if _fx_has_blast:
        _fx_script.call("spawn_target_blast", self, origin, "drone", 1.4)
    if _audio != null and _audio.has_method("play_explosion"):
        _audio.call("play_explosion", "drone")

    _set_armed_flash(false, 0.0)
    if _mesh != null and is_instance_valid(_mesh):
        if _mesh.has_method("set_destroyed_visual"):
            _mesh.call("set_destroyed_visual", true)
        else:
            _mesh.visible = false
        if _mesh.has_method("spawn_wreck_parts"):
            _wreck_root = Node3D.new()
            add_child(_wreck_root)
            _mesh.call("spawn_wreck_parts", _wreck_root, _drone.global_position,
                _blast_velocity * 0.5 + Vector3.UP * 8.0)

    _keyboard.disarm()
    if _fc != null and _fc.has_method("force_disarm"):
        _fc.call("force_disarm", WRECK_REASON)
    if _drone.has_method("detonate_reset"):
        _drone.call("detonate_reset")
    elif _drone is RigidBody3D:
        var body := _drone as RigidBody3D
        body.linear_velocity = Vector3.ZERO
        body.angular_velocity = Vector3.ZERO
        body.set_deferred("freeze", true)

    _shake_camera(1.0, 0.55)
    if _camera.has_method("set_blast_focus"):
        _camera.call("set_blast_focus", true, origin)
    elif _camera.get_mode() == "FPV":
        _restore_cam_mode = "FPV"
        _camera.set_mode("CHASE")

    _hud.flash_explosion(origin)
    _hud.show_blast_result(_blast_cause, result)


func _apply_blast_damage(origin: Vector3) -> Dictionary:
    if _impact == null or not is_instance_valid(_impact):
        return {}
    var result: Variant = null
    if _impact.has_method("trigger_payload_blast"):
        result = _impact.call("trigger_payload_blast", origin, BLAST_RADIUS, BLAST_DAMAGE, _blast_cause)
    elif _impact.has_method("trigger_explosion"):
        result = _impact.call("trigger_explosion", _impact.get_parent(), origin,
            BLAST_RADIUS, BLAST_DAMAGE, "warhead")
    return result if result is Dictionary else {}


# Kamera lama hanya menerima 1 argumen; kamera V2 menerima (strength, duration).
func _shake_camera(strength: float, duration: float) -> void:
    if _camera.has_method("set_blast_focus"):
        _camera.call("add_shake", strength, duration)
    else:
        _camera.add_shake(strength)


func _clear_blast_state() -> void:
    _fuse_left = -1.0
    _wrecked = false
    if _mesh != null and is_instance_valid(_mesh):
        _set_armed_flash(false, 0.0)
        if _mesh.has_method("set_destroyed_visual"):
            _mesh.call("set_destroyed_visual", false)
    if _drone != null and is_instance_valid(_drone) and _drone.has_method("restore_from_wreck"):
        _drone.call("restore_from_wreck")
    if _camera.has_method("set_blast_focus"):
        _camera.call("set_blast_focus", false, Vector3.ZERO)
    if not _restore_cam_mode.is_empty():
        _camera.set_mode(_restore_cam_mode)
        _restore_cam_mode = ""
    if _wreck_root != null and is_instance_valid(_wreck_root):
        _wreck_root.queue_free()
    _wreck_root = null


func _cache_fx() -> void:
    if not ResourceLoader.exists(EXPLOSION_FX_PATH):
        return
    _fx_script = load(EXPLOSION_FX_PATH)
    if _fx_script is GDScript:
        for info in _fx_script.get_script_method_list():
            if info["name"] == "spawn_target_blast":
                _fx_has_blast = true


func _unhandled_key_input(event: InputEvent) -> void:
    var key := event as InputEventKey
    if key != null and key.pressed and not key.echo and key.keycode == KEY_F4 \
            and not (key.ctrl_pressed or key.alt_pressed or key.meta_pressed):
        _v6_cycle_quality()
        return
    if key != null and key.pressed and not key.echo \
            and not (key.ctrl_pressed or key.alt_pressed or key.meta_pressed) \
            and (key.physical_keycode == KEY_B or key.physical_keycode == KEY_G) \
            and _keyboard.v37_accepts_detonate():
        _on_action("trigger_payload")


# ---------- v6.0: helper visual dan preset kualitas ----------

func _v6_world_root() -> Node:
    if _world == null or not is_instance_valid(_world):
        return null
    var generated: Node = _world.get_node_or_null("GeneratedWorld")
    return generated if generated != null else _world


func _v6_find_env() -> WorldEnvironment:
    var host: Node = _v6_world_root()
    if host == null:
        return null
    var found: Array[Node] = host.find_children("*", "WorldEnvironment", true, false)
    if found.is_empty():
        return null
    return found[0] as WorldEnvironment


func _v6_find_sun() -> DirectionalLight3D:
    var host: Node = _v6_world_root()
    if host == null:
        return null
    for item: Node in host.find_children("*", "DirectionalLight3D", true, false):
        var lamp: DirectionalLight3D = item as DirectionalLight3D
        if lamp.shadow_enabled:
            return lamp
    return null


func _v6_apply_quality() -> void:
    var world_env: WorldEnvironment = _v6_find_env()
    if world_env != null and world_env.environment != null:
        var settings: Environment = world_env.environment
        settings.fog_depth_begin = V6_FOG_BEGIN[_v6_quality]
        settings.fog_depth_end = V6_FOG_END[_v6_quality]
        settings.glow_enabled = _v6_quality == 2
        settings.glow_intensity = 0.4
        settings.glow_bloom = 0.0
    var sun_light: DirectionalLight3D = _v6_find_sun()
    if sun_light != null:
        sun_light.directional_shadow_max_distance = V6_SHADOW_DIST[_v6_quality]


# File yang belum ada atau tidak cocok dilewati, jadi urutan push bebas.
func _v6_call_helper(suffix: String) -> void:
    var host: Node = _v6_world_root()
    var path: String = "res://scripts/visuals/v6_%s.gd" % suffix
    if host == null or not ResourceLoader.exists(path):
        return
    var helper: Variant = load(path)
    if not (helper is GDScript) or not helper.can_instantiate():
        push_warning("[V6] Gagal dimuat: " + path)
        return
    var args: Array = [host, _terrain, _seed_used]
    if suffix == "02_atmosphere":
        args = [host, _v6_find_env(), _v6_find_sun(), _v6_quality]
    var script_res: GDScript = helper
    for info: Dictionary in script_res.get_script_method_list():
        if info["name"] != "apply":
            continue
        var params: Array = info["args"]
        var defaults: Array = info["default_args"]
        var is_static: bool = (int(info["flags"]) & METHOD_FLAG_STATIC) != 0
        if is_static and params.size() - defaults.size() <= args.size() and _types_ok(params, args):
            script_res.callv("apply", args.slice(0, mini(args.size(), params.size())))
        else:
            push_warning("[V6] Signature apply() tidak cocok: " + path)
        return
    push_warning("[V6] apply() tidak ditemukan: " + path)


func _v6_apply_helpers() -> void:
    # Preset dulu, supaya v6_02_atmosphere punya kata akhir.
    _v6_apply_quality()
    for suffix: String in V6_HELPERS:
        _v6_call_helper(suffix)


func _v6_cycle_quality() -> void:
    _v6_quality = (_v6_quality + 1) % V6_QUALITY_NAMES.size()
    Engine.set_meta("v6_quality", _v6_quality)
    _v6_apply_quality()
    _v6_call_helper("02_atmosphere")
    _hud.notify_event("Kualitas: " + V6_QUALITY_NAMES[_v6_quality])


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

    if get_tree().root.find_child("TrustPromptUI", true, false) == null:
        var trust := _make_node("trust")
        if trust != null:
            trust.name = "TrustPromptUI"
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
    if age is int and age >= 0 and age <= NET_FRESH_MS and Time.get_ticks_msec() - _net_time > 100:
        var pulled: Variant = _server_call("get_latest_input")
        if pulled is Dictionary:
            _on_net_input(pulled)
    # Paket dibaca sekali per frame, jadi umur wajar ikut durasi frame.
    var slack := clampi(_frame_gap_ms, 0, 4500)
    var held := _net_time > 0 and Time.get_ticks_msec() - _net_time <= NET_HOLD_MS + slack
    if not connected or _net_input.is_empty() or not (held or _net_fresh()):
        _smooth.clear()
        var lost := _v37_was_net
        _v37_was_net = false
        return _v37_link_failsafe(keys, lost)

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
    # Tombol yang sudah tertahan saat link baru tersambung tidak dianggap tekanan baru.
    if not _v37_was_net:
        for action in ACTIONS:
            _prev_actions[action] = out[action]
    if _v37_failsafe_on:
        # HP tersambung lagi tetapi belum arm: tetap turun terkendali sampai pilot arm.
        if not armed and _v37_last_armed:
            _keyboard.disarm()
            _v37_was_net = true
            var hold := _v37_failsafe_control(keys)
            for action in ACTIONS:
                hold[action] = out[action]
            return hold
        _v37_failsafe_on = false
    _v37_was_net = true
    if SMOOTH_NET_INPUT:
        _smooth_input(out, armed, delta)
    # Saat HP memegang kendali, keyboard tetap disarm agar tidak "melompat" bila HP putus.
    _keyboard.disarm()
    return out


# Link HP putus saat drone armed di udara: jangan potong motor. signal_lost mengaktifkan
# failsafe FlightController (default LAND). Z di keyboard mengambil alih.
func _v37_link_failsafe(keys: Dictionary, lost: bool) -> Dictionary:
    if not _v37_failsafe_on:
        if not (lost and _v37_last_armed and _v37_agl > V37_AIRBORNE_AGL and not _wrecked):
            return keys
        _v37_failsafe_on = true
        _hud.notify_event("NO LINK - mendarat otomatis (Z: ambil alih)")
        return _v37_failsafe_control(keys)
    if not _v37_last_armed:
        _v37_failsafe_on = false
        return keys
    if _truthy(keys.get("arm", false)):
        _v37_failsafe_on = false
        _keyboard.throttle = V37_HOVER_THR
        keys["throttle"] = V37_HOVER_THR
        return keys
    return _v37_failsafe_control(keys)


func _v37_failsafe_control(control: Dictionary) -> Dictionary:
    control["arm"] = true
    control["armed"] = true
    control["throttle"] = V37_HOVER_THR
    control["roll"] = 0.0
    control["pitch"] = 0.0
    control["yaw"] = 0.0
    control["rth"] = false
    control["mode"] = "ANGLE"
    control["flight_mode"] = "ANGLE"
    control["signal_lost"] = true
    return control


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
    var counts := {"tank": 0, "kendaraan": 0, "gedung": 0, "npc": 0, "aircraft": 0, "boat": 0}
    var labels := {"aircraft": "PESAWAT", "boat": "KAPAL"}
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
                _hud.notify_event(str(labels.get(kind, kind.to_upper())) + " HANCUR!")
    _stats = counts
    _stats_ready = true
    _hud.set_tanks(tanks)


# ---------- Status arming ----------

func _actual_armed() -> Variant:
    for target in [_fc, _drone]:
        var value: Variant = _prop(target, V37_K_ARMED)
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
    var t0 := Time.get_ticks_usec()
    if Engine.get_process_frames() != _frame_no:
        var ms := Time.get_ticks_msec()
        _frame_gap_ms = ms - _frame_ms if _frame_no >= 0 else 0
        _frame_no = Engine.get_process_frames()
        _frame_ms = ms
    _flight_step(delta)
    var perf: Dictionary = Engine.get_meta("perf_ms", {})
    perf["flight"] = float(Time.get_ticks_usec() - t0) / 1000.0
    Engine.set_meta("perf_ms", perf)


func _flight_step(delta: float) -> void:
    if _drone == null or not is_instance_valid(_drone):
        return
    delta = clampf(delta, 0.0001, 0.1)
    if _settle_frames > 0:
        _settle_frames -= 1
        if _settle_frames == 0:
            _finish_spawn()
        return
    _v37_grace_frames = maxi(_v37_grace_frames - 1, 0)
    _guard_fall_through()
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

    _tick_fuse(delta)
    if _wrecked:
        _keyboard.disarm()
        for key in ["arm", "armed"]:
            control[key] = false
        for key in SMOOTH_KEYS:
            control[key] = 0.0
        _smooth.clear()

    control["home_position"] = _home
    _send_control(control)

    var requested := _truthy(control.get("armed", control.get("arm", false)))
    var throttle := float(control.get("throttle", 0.0))
    var actual: Variant = _actual_armed()
    var armed: bool = actual if actual is bool else requested
    if _wrecked:
        armed = false
        _arm_block_reason = WRECK_REASON
    else:
        _update_arm_block(delta, requested, actual, throttle)
    if _drone.get_script() == null and armed:
        # Gerak sederhana hanya jika DronePhysicsBody tidak ada.
        _drone.rotate_y(-float(control.get("yaw", 0.0)) * 2.0 * delta)
        var move := Vector3(float(control.get("roll", 0.0)), 0.0, -float(control.get("pitch", 0.0)))
        _drone.position += _drone.basis * move * 12.0 * delta
        _drone.position.y = maxf(_drone.position.y + (throttle - 0.5) * 10.0 * delta, 0.2)

    # Status arm asli drone; "armed" di atas bisa hanya permintaan arm.
    _v37_last_armed = bool(_drone.call("get_is_armed")) if _drone.has_method("get_is_armed") else armed
    var motor := throttle if armed else 0.0
    var pos := _drone.global_position
    _speed = lerpf(_speed, pos.distance_to(_last_pos) / delta, 0.2)
    _last_pos = pos

    _stats_timer -= delta
    if _stats_timer <= 0.0:
        _stats_timer = 0.5
        _update_stats()

    var data := _build_data(control, connected, armed, pos)
    _update_drone_fx(delta, armed, motor, data)
    _hud.update_hud(data)

    # Waktu nyata, supaya jarak antar kirim tidak pernah di bawah batas server.
    var tel_now := Time.get_ticks_msec()
    if tel_now - _tel_last_ms >= 96:
        _tel_last_ms = tel_now
        var packet: Dictionary = _tel_args[0]
        for key in V37_PACKET_KEYS:
            packet[key] = data[key]
        _server_call("send_telemetry", _tel_args)


func _update_drone_fx(delta: float, armed: bool, motor: float, data: Dictionary) -> void:
    if _wrecked:
        _invoke(_cb_audio, [0.0, 0.0])
        return
    if _drone_drives_props:
        pass
    elif not _cb_mesh_rpm.is_empty():
        var integrity: Variant = data.get("integrity")
        var esc_temp: Variant = data.get("esc_temp")
        _invoke(_cb_mesh_rpm, [_motor_rpms(), delta, armed,
            clampf(float(integrity) / 100.0, 0.0, 1.0) if (integrity is float or integrity is int) else 1.0,
            float(esc_temp) if (esc_temp is float or esc_temp is int) else 25.0])
    elif not _cb_mesh_legacy.is_empty():
        _invoke(_cb_mesh_legacy, [delta, motor])
    else:
        _invoke(_cb_mesh_throttle, [motor])
    _invoke(_cb_audio, [motor, _speed])


func _build_data(control: Dictionary, connected: bool, armed: bool, pos: Vector3) -> Dictionary:
    var raw: Variant = _invoke(_cb_telemetry)
    var telemetry: Dictionary = raw if raw is Dictionary else _v37_no_telemetry
    var agl: Variant = telemetry.get("agl_m", pos.y)
    _v37_agl = float(agl) if (agl is float or agl is int) else pos.y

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

    # Dictionary dipakai ulang tiap tick; semua key selalu ditimpa.
    var data := _v37_data
    data["voltage"] = _v37_read(telemetry, V37_K_VOLTAGE)
    data["percent"] = _v37_read(telemetry, V37_K_PERCENT)
    data["current"] = _v37_read(telemetry, V37_K_CURRENT)
    data["esc_temp"] = _v37_read(telemetry, V37_K_ESC_TEMP)
    data["integrity"] = _v37_read(telemetry, V37_K_INTEGRITY)
    data["ammo"] = _v37_read(telemetry, V37_K_AMMO)
    data["armed"] = armed
    data["arm_block_reason"] = _arm_block_reason
    data["throttle"] = float(control.get("throttle", 0.0))
    data["mode"] = _mode_name(control.get("flight_mode", control.get("mode", "ANGLE")))
    data["rth"] = _truthy(control.get("rth", false))
    data["camera"] = _camera.get_mode()
    data["source_text"] = source
    data["connected"] = connected
    data["pairing_id"] = str(pairing)
    data["altitude"] = pos.y
    data["speed_kmh"] = _speed * 3.6
    data["home_distance"] = Vector2(pos.x - _home_pos.x, pos.z - _home_pos.z).length()
    data["stats"] = _stats
    data["position"] = pos
    data["forward"] = forward
    data["home"] = _home_pos
    data["roll_rad"] = atan2(-basis_now.x.y, basis_now.y.y)
    data["pitch_rad"] = asin(clampf(forward.y, -1.0, 1.0))
    data["range_m"] = _vtx_range_m
    data["analog"] = _is_analog
    return data


func _v37_read(telemetry: Dictionary, keys: Array) -> Variant:
    for key in keys:
        if telemetry.has(key):
            return telemetry[key]
    return _prop(_drone, keys)
