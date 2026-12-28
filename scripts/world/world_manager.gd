class_name WorldManager
extends Node3D
# Orkestrator dunia: lingkungan, terrain, kota, hutan/air, gurun, lalu semua manager entitas.

signal world_generated(data: Dictionary)

const TerrainB := preload("res://scripts/world/terrain_chunk_builder.gd")
const DesertB := preload("res://scripts/world/desert_zone_builder.gd")
# Dimuat saat runtime agar error parse di satu modul tidak mematikan seluruh dunia.
const CITY_PATH: String = "res://scripts/world/city_builder.gd"
const FOREST_PATH: String = "res://scripts/world/forest_water_builder.gd"
# Dibaca lewat konstanta saat runtime: dunia tetap jalan walau modul layout belum ter-push.
const LAYOUT_PATH: String = "res://scripts/world/biome_layout.gd"
const V3_FLAGS_PATH: String = "res://scripts/world/v3_feature_flags.gd"
# Urutan build modul statis v3.0: [path, nama flag].
const V3_BUILDERS: Array = [
    ["res://scripts/world/v3/waterfall_mountain_builder.gd", "ENABLE_WATERFALL_MOUNTAIN"],
    ["res://scripts/world/v3/coast_sea_builder.gd", "ENABLE_COAST_SEA"],
    ["res://scripts/world/v3/worship_buildings_builder.gd", "ENABLE_WORSHIP_BUILDINGS"],
    ["res://scripts/world/v3/rural_housing_builder.gd", "ENABLE_RURAL_HOUSING"],
    ["res://scripts/world/v3/rice_fields_builder.gd", "ENABLE_RICE_FIELDS"],
    ["res://scripts/world/v3/micro_foliage_builder.gd", "ENABLE_MICRO_FOLIAGE"],
    ["res://scripts/world/v3/city_tram_system.gd", "ENABLE_TRAM_LONDON"],
    ["res://scripts/world/v3/elevated_monorail_system.gd", "ENABLE_MONORAIL_CHINA"],
]
const V3_JET_PATH: String = "res://scripts/entities/v3/parked_fighter_jet.gd"
const V3_WATERCRAFT_PATH: String = "res://scripts/entities/v3/watercraft_manager.gd"
const COAST_Z: float = 1250.0
const HLOD_PATH: String = "res://scripts/world/hlod_proxy_manager.gd"
# Nama builder v3 -> perlu kotak proxy atau tidak.
const HLOD_V3: Dictionary = {
    "worship_buildings_builder.gd": true,
    "rural_housing_builder.gd": true,
    "rice_fields_builder.gd": false,
    "micro_foliage_builder.gd": false,
    "waterfall_mountain_builder.gd": false,
    "coast_sea_builder.gd": false,
}
const SEA_LEVEL: float = 0.0
const SEA_HARBOR_CENTER: Vector2 = Vector2(-780.0, 1235.0)
const SEA_SHIP_LANES: Array = [1380.0, 1520.0, 1660.0]
const BASE_WORLD_SIZE: float = 2048.0
const DESERT_MARGIN: float = 20.0
# Satu warna untuk horizon langit, horizon tanah, dan kabut agar tidak ada garis potong.
const HORIZON_COLOR: Color = Color(0.50, 0.56, 0.64)
const FOG_BEGIN: float = 115.0
const FOG_END: float = 275.0
# Zona disembunyikan bila jarak horizontal kamera ke isinya melebihi nilai ini.
const ZONE_HIDE_DIST: float = 285.0
const MANAGERS: Dictionary = {
    "traffic": "res://scripts/entities/traffic_manager.gd",
    "npc": "res://scripts/entities/npc_crowd_manager.gd",
    "wildlife": "res://scripts/entities/wildlife_fish_manager.gd",
    "impact": "res://scripts/combat/impact_damage_system.gd",
}
const MIL_Y: float = 4.0
const ROADS: Array = [-320.0, -240.0, -160.0, -80.0, 0.0, 80.0, 160.0, 240.0, 320.0]

@export var auto_generate: bool = false
@export var world_seed: int = 20261226

var _terrain: TerrainB = TerrainB.new()
var _root: Node3D
var _data: Dictionary = {}
var _managers: Dictionary = {}
var _zone: String = "city"
var _layout: Dictionary = {}
var _desert_filter: Rect2 = Rect2()
var _v3_flags: Dictionary = {}
# Menahan referensi builder v3 (RefCounted) selama dunia hidup.
var _v3_builders: Array = []
var _hlod_queue: Array = []
# Container visual per zona: {"node": Node3D, "rect": Rect2}.
var _zones: Array[Dictionary] = []
var _zone_timer: float = 0.0
var _zone_scan_timer: float = 0.0
var _zone_scan_index: int = 0


func _ready() -> void:
    add_to_group("world_manager")
    if auto_generate and _root == null:
        build_world("city", world_seed)


func build_world(zone_id: String = "city", seed_val: int = 20261226) -> Dictionary:
    reset_world()
    world_seed = seed_val
    _zone = _normalize_zone(zone_id)
    _root = Node3D.new()
    _root.name = "GeneratedWorld"
    add_child(_root)
    _load_layout()
    _load_v3_flags()
    _setup_environment()
    _terrain.load_tick = _wm_net_tick
    _wm_net_tick()
    _root.add_child(_terrain.build(world_seed))
    _wm_net_tick()

    var city_data: Dictionary = {}
    var city: Object = _instantiate(CITY_PATH)
    if city != null and city.has_method("build"):
        city_data = city.call("build", world_seed, _terrain)
        if city_data.get("root") is Node:
            _root.add_child(city_data["root"])

    _wm_net_tick()
    var forest: Object = _instantiate(FOREST_PATH)
    if forest != null and forest.has_method("build"):
        var forest_root: Variant = forest.call("build", world_seed, _terrain)
        if forest_root is Node3D:
            _root.add_child(forest_root)
            _clear_desert_vegetation(forest_root)
            _hlod_queue.append([forest_root, false])

    _wm_net_tick()
    var desert_root: Node = DesertB.new().build(world_seed, _terrain)
    _root.add_child(desert_root)
    _hlod_queue.append([desert_root, false])
    _wm_net_tick()
    _build_v3_modules()
    _setup_hlod(city_data)
    _setup_zones()
    _data = _make_world_data(city_data, forest)
    _spawn_fighter_jets()
    _spawn_managers()
    _spawn_watercraft()
    world_generated.emit(_data)
    return _data


func _wm_net_tick() -> void:
    if is_instance_valid(PCNetServer.primary):
        PCNetServer.primary.net_pump_loading()


func generate_world(seed_val: int = 20261226) -> void:
    build_world(_zone, seed_val)


func reset_world() -> void:
    _managers.clear()
    _v3_builders.clear()
    _hlod_queue.clear()
    _zones.clear()
    _zone_scan_index = 0
    if is_instance_valid(_root):
        remove_child(_root)
        _root.queue_free()
    _root = null
    _data = {}


func get_height_at(x: float, z: float) -> float:
    return _terrain.sample_height(x, z, world_seed)


func get_world_data() -> Dictionary:
    return _data


func get_manager(key: String) -> Node:
    return _managers.get(key)


func get_impact_system() -> Node:
    return _managers.get("impact")


func get_spawn_transform(zone_id: String) -> Transform3D:
    var p: Vector2 = Vector2(0.0, 62.0)
    var yaw: float = 0.0  # 0 = menghadap utara (-Z)
    var min_y: float = 0.0
    _load_layout()
    match _normalize_zone(zone_id):
        "forest":
            p = Vector2(-430.0, -390.0)
            yaw = 0.8
        "military":
            p = _military_center()
        "lake":
            p = _lake_center() + Vector2(_lake_radius() + 3.0, 0.0)
            yaw = PI * 0.5
            min_y = 0.95  # permukaan dermaga
        "desert":
            p = _desert_camp() + Vector2(0.0, 40.0)
    var top: float = min_y
    for ox: float in [-2.0, 0.0, 2.0]:
        for oz: float in [-2.0, 0.0, 2.0]:
            top = maxf(top, get_height_at(p.x + ox, p.y + oz))
    return Transform3D(Basis(Vector3.UP, yaw), Vector3(p.x, top + 1.5, p.y))


func get_spawn_point(zone_name: String) -> Vector3:
    return get_spawn_transform(zone_name).origin


func get_zone_position(zone_name: String) -> Vector3:
    return get_spawn_transform(zone_name).origin


func _normalize_zone(zone_name: String) -> String:
    var names: Dictionary = {"kota": "city", "hutan": "forest", "militer": "military", "danau": "lake", "gurun": "desert"}
    var key: String = zone_name.to_lower()
    return names.get(key, key)


func _instantiate(path: String) -> Object:
    if not ResourceLoader.exists(path):
        push_error("[World] File modul tidak ada: " + path)
        return null
    var script: Variant = load(path)
    if not (script is GDScript):
        push_error("[World] Script gagal di-load (cek parse error): " + path)
        return null
    if not script.can_instantiate():
        push_error("[World] Script tidak bisa di-instantiate: " + path)
        return null
    return script.new()


func _load_layout() -> void:
    _layout = {}
    if ResourceLoader.exists(LAYOUT_PATH):
        var script: Variant = load(LAYOUT_PATH)
        if script is GDScript:
            _layout = script.get_script_constant_map()
    _desert_filter = _desert_rect().grow(DESERT_MARGIN)


func _world_size() -> float:
    return _layout.get("WORLD_SIZE", BASE_WORLD_SIZE)


func _desert_rect() -> Rect2:
    return _layout.get("DESERT_RECT", TerrainB.DESERT_RECT)


func _desert_camp() -> Vector2:
    return _layout.get("DESERT_CAMP", TerrainB.DESERT_CAMP)


func _lake_center() -> Vector2:
    return _layout.get("LAKE_CENTER", TerrainB.LAKE_CENTER)


func _lake_radius() -> float:
    return _layout.get("LAKE_RADIUS", TerrainB.LAKE_RADIUS)


func _military_rect() -> Rect2:
    return _layout.get("MILITARY_RECT", Rect2(510.0, 272.0, 612.0, 612.0))


func _military_center() -> Vector2:
    return _layout.get("MILITARY_CENTER", Vector2(816.0, 578.0))


# Pohon dan batu dari ForestWaterBuilder tidak boleh tumbuh di gurun.
# Scatter menambah node bertahap, jadi node yang datang belakangan juga disaring.
func _clear_desert_vegetation(forest_root: Node3D) -> void:
    for child in forest_root.get_children():
        _filter_forest_node(child)
    forest_root.child_entered_tree.connect(_filter_forest_node)


func _in_desert(p: Vector3) -> bool:
    return _desert_filter.has_point(Vector2(p.x, p.z))


func _filter_forest_node(node: Node) -> void:
    if node is MultiMeshInstance3D:
        _filter_multimesh(node as MultiMeshInstance3D)
    elif node is StaticBody3D:
        var body: StaticBody3D = node as StaticBody3D
        if String(body.name).begins_with("TreeColliders_"):
            for child in body.get_children():
                _filter_tree_shape(child)
            body.child_entered_tree.connect(_filter_tree_shape)
        elif body.get_child_count() == 1 and _in_desert(body.position):
            # Hanya collider batu (bola tanpa mesh); menara di gurun tetap ada.
            var col: CollisionShape3D = body.get_child(0) as CollisionShape3D
            if col != null and col.shape is SphereShape3D:
                body.queue_free()


func _filter_tree_shape(node: Node) -> void:
    if node is CollisionShape3D and _in_desert((node as CollisionShape3D).position):
        node.queue_free()


func _filter_multimesh(node: MultiMeshInstance3D) -> void:
    var old: MultiMesh = node.multimesh
    if old == null or old.instance_count == 0:
        return
    # Early-exit: petak yang tidak menyentuh gurun tidak perlu diperiksa per instance.
    var box: AABB = node.transform * old.get_aabb()
    if box.has_surface():
        var area: Rect2 = Rect2(box.position.x, box.position.z, box.size.x, box.size.z)
        if not _desert_filter.intersects(area, true):
            return
    var keep: Array[int] = []
    for i in range(old.instance_count):
        # Transform instance bersifat lokal terhadap node, ubah dulu ke posisi dunia.
        if not _in_desert(node.transform * old.get_instance_transform(i).origin):
            keep.append(i)
    if keep.size() == old.instance_count:
        return
    var mm: MultiMesh = MultiMesh.new()
    mm.transform_format = old.transform_format
    mm.use_colors = old.use_colors
    mm.use_custom_data = old.use_custom_data
    mm.mesh = old.mesh
    mm.instance_count = keep.size()
    for i in range(keep.size()):
        var src: int = keep[i]
        mm.set_instance_transform(i, old.get_instance_transform(src))
        if old.use_colors:
            mm.set_instance_color(i, old.get_instance_color(src))
        if old.use_custom_data:
            mm.set_instance_custom_data(i, old.get_instance_custom_data(src))
    node.multimesh = mm


func _make_world_data(city_data: Dictionary, forest: Object) -> Dictionary:
    var sidewalks: Array = []
    for s in city_data.get("sidewalk_segments", []):
        if s.size() >= 2:
            sidewalks.append([s[0], s[1]])
    var road_points: Array = []
    for x: float in ROADS:
        for z: float in ROADS:
            road_points.append(Vector3(x, 2.1, z))
    # Titik gedung destructible: kavling kosong, bukan persimpangan jalan.
    var spots: Array = []
    for p in city_data.get("city_spots", []):
        spots.append(p)
    var routes: Array = []
    if forest != null and forest.has_method("get_tank_patrol_routes"):
        for route in forest.call("get_tank_patrol_routes"):
            var points: Array[Vector3] = []
            for p: Vector3 in route:
                points.append(p)
            routes.append(points)
    var towers: Array = []
    for at: Vector2 in [Vector2(-640.0, -520.0), Vector2(520.0, -600.0)]:
        towers.append(Vector3(at.x, get_height_at(at.x, at.y) + 16.0, at.y))
    var lake: Vector2 = _lake_center()
    var base: Vector2 = _military_center()
    var scale_f: float = _world_size() / BASE_WORLD_SIZE
    var terrain: TerrainB = _terrain
    var seed_now: int = world_seed
    var height_fn: Callable = func(x: float, z: float) -> float:
        return terrain.sample_height(x, z, seed_now)
    return {
        "height_fn": height_fn,
        "road_grid_coords": city_data.get("road_grid_coords", ROADS.duplicate()),
        "road_waypoints": road_points,
        "sidewalk_segments": sidewalks,
        "building_slots": city_data.get("building_slots", []),
        "city_spots": spots,
        "lake_info": {"center": Vector3(lake.x, 0.0, lake.y), "radius": _lake_radius(), "surface_y": 0.0},
        "forest_bounds": Rect2(Vector2(-980.0, -980.0) * scale_f, Vector2(660.0, 660.0) * scale_f),
        "desert_bounds": _desert_rect(),
        "military_bounds": _military_rect(),
        "military_bases": [Vector3(base.x, MIL_Y, base.y)],
        "tank_patrol_routes": routes,
        "towers": towers,
        "world_size": _world_size(),
        "water_y": 0.0,
        "coast_z": COAST_Z,
        "watercraft_info": {
            "coast_z": COAST_Z,
            "sea_level": SEA_LEVEL,
            "harbor": SEA_HARBOR_CENTER,
            "ship_lanes": SEA_SHIP_LANES.duplicate(),
            "lake_center": lake,
            "lake_radius": _lake_radius(),
        },
        "seed": world_seed,
    }


func _spawn_managers() -> void:
    for key: String in MANAGERS:
        var instance: Object = _instantiate(MANAGERS[key])
        if not (instance is Node):
            continue
        instance.name = key.capitalize() + "Manager"
        _root.add_child(instance)
        _managers[key] = instance
        _wm_net_tick()
        _invoke(instance, "setup")
        if key == "impact":
            _invoke(instance, "spawn_destructible_targets")


# --- Modul v3.0: semuanya opsional, kegagalan satu modul tidak menghentikan dunia. ---
func _load_v3_flags() -> void:
    _v3_flags = {}
    var script: GDScript = _optional_script(V3_FLAGS_PATH)
    if script != null:
        _v3_flags = script.get_script_constant_map()


# Bila file flag belum ada, modul dianggap ON (sesuai default kontrak).
func _v3_enabled(flag: String) -> bool:
    var value: Variant = _v3_flags.get(flag, true)
    return bool(value)


func _optional_script(path: String) -> GDScript:
    if not ResourceLoader.exists(path):
        push_warning("[World] Modul v3 belum ada: " + path)
        return null
    var script: Variant = load(path)
    if not (script is GDScript and script.can_instantiate()):
        push_warning("[World] Modul v3 gagal dimuat (cek parse error): " + path)
        return null
    return script as GDScript


func _build_v3_modules() -> void:
    for entry: Array in V3_BUILDERS:
        var path: String = entry[0]
        var flag: String = entry[1]
        if _v3_enabled(flag):
            _build_v3_module(path)
            _wm_net_tick()


func _build_v3_module(path: String) -> void:
    var script: GDScript = _optional_script(path)
    if script == null:
        return
    var builder: Object = script.new()
    if builder == null or not builder.has_method("build"):
        push_warning("[World] Modul v3 tanpa method build(): " + path)
        if builder is Node:
            (builder as Node).free()
        return
    _v3_builders.append(builder)
    var result: Variant = builder.call("build", world_seed, _terrain)
    # Sistem bertipe Node (tram/monorel) ikut masuk tree agar _process-nya berjalan.
    if builder is Node and (builder as Node).get_parent() == null:
        _root.add_child(builder as Node)
    if result is Node3D:
        var node: Node3D = result as Node3D
        if node.get_parent() == null:
            _root.add_child(node)
        for tag: String in HLOD_V3:
            if path.ends_with(tag):
                _hlod_queue.append([node, HLOD_V3[tag]])
    else:
        push_warning("[World] build() tidak mengembalikan Node3D: " + path)


func _setup_hlod(city_data: Dictionary) -> void:
    var hlod: Object = _instantiate(HLOD_PATH)
    if not (hlod is Node3D):
        return
    _root.add_child(hlod as Node3D)
    if city_data.get("root") is Node3D:
        hlod.call("register_visuals", city_data["root"], false)
    hlod.call("register_buildings", city_data.get("building_slots", []))
    for entry: Array in _hlod_queue:
        hlod.call("register_visuals", entry[0], entry[1])
    hlod.call("finalize")


# --- Hibernasi visual per zona. Hanya visible container; collision tetap aktif. ---
func _setup_zones() -> void:
    if DisplayServer.get_name() == "headless":
        return
    for entry: Array in _hlod_queue:
        var node: Node3D = entry[0] as Node3D
        if node != null:
            _zones.append({"node": node, "rect": _visual_rect(node)})


# Luas XZ seluruh isi visual container, dihitung dari isinya (bukan tebakan koordinat).
func _visual_rect(root: Node3D) -> Rect2:
    var out: Rect2 = Rect2()
    var first: bool = true
    var stack: Array[Node] = [root]
    while not stack.is_empty():
        var node: Node = stack.pop_back()
        stack.append_array(node.get_children())
        var box: AABB = AABB()
        if node is MeshInstance3D:
            var mi: MeshInstance3D = node as MeshInstance3D
            if mi.mesh == null or mi.mesh.get_surface_count() == 0:
                continue
            box = mi.global_transform * mi.get_aabb()
        elif node is MultiMeshInstance3D:
            var mmi: MultiMeshInstance3D = node as MultiMeshInstance3D
            var mm: MultiMesh = mmi.multimesh
            if mm == null or mm.mesh == null or mm.mesh.get_surface_count() == 0:
                continue
            box = mmi.global_transform * mmi.get_aabb()
        else:
            continue
        var area: Rect2 = Rect2(box.position.x, box.position.z, box.size.x, box.size.z)
        out = area if first else out.merge(area)
        first = false
    # Container tanpa mesh dianggap seluas dunia agar tidak pernah tersembunyi.
    return Rect2(-1.0e6, -1.0e6, 2.0e6, 2.0e6) if first else out


func _process(delta: float) -> void:
    if _zones.is_empty():
        return
    var cam: Camera3D = get_viewport().get_camera_3d()
    if cam == null:
        return
    var t0: int = Time.get_ticks_usec()
    var pos: Vector3 = cam.global_position
    var rig: Node = get_tree().get_first_node_in_group("camera_rig")
    if rig != null and rig.has_method("get_cam_pos"):
        pos = rig.call("get_cam_pos")
    # Scatter menambah mesh bertahap: hitung ulang satu zona tiap 2 detik.
    _zone_scan_timer += delta
    if _zone_scan_timer >= 2.0:
        _zone_scan_timer = 0.0
        _zone_scan_index = (_zone_scan_index + 1) % _zones.size()
        var item: Dictionary = _zones[_zone_scan_index]
        if is_instance_valid(item["node"]):
            item["rect"] = _visual_rect(item["node"])
    _zone_timer += delta
    if _zone_timer >= 0.2:
        _zone_timer = 0.0
        var p: Vector2 = Vector2(pos.x, pos.z)
        for zone: Dictionary in _zones:
            if not is_instance_valid(zone["node"]):
                continue
            var rect: Rect2 = zone["rect"]
            var near: Vector2 = p.clamp(rect.position, rect.end)
            (zone["node"] as Node3D).visible = p.distance_to(near) <= ZONE_HIDE_DIST
    var pm: Dictionary = Engine.get_meta("perf_ms") if Engine.has_meta("perf_ms") else {}
    pm["world"] = float(Time.get_ticks_usec() - t0) / 1000.0
    Engine.set_meta("perf_ms", pm)


func _spawn_fighter_jets() -> void:
    if not _v3_enabled("ENABLE_FIGHTER_JETS"):
        return
    var script: GDScript = _optional_script(V3_JET_PATH)
    if script == null:
        return
    for info: Dictionary in script.get_script_method_list():
        if info["name"] != "spawn_squadron":
            continue
        var result: Variant = script.call("spawn_squadron", _root, _military_rect(), _data["height_fn"])
        if result is Array:
            for jet: Variant in result:
                if jet is Node and (jet as Node).get_parent() == null:
                    _root.add_child(jet as Node)
        return
    push_warning("[World] spawn_squadron() tidak ditemukan: " + V3_JET_PATH)


func _spawn_watercraft() -> void:
    if not _v3_enabled("ENABLE_WATERCRAFT"):
        return
    var script: GDScript = _optional_script(V3_WATERCRAFT_PATH)
    if script == null:
        return
    var instance: Object = script.new()
    if not (instance is Node3D):
        push_warning("[World] WatercraftManager bukan Node3D: " + V3_WATERCRAFT_PATH)
        if instance is Node:
            (instance as Node).free()
        return
    var node: Node3D = instance as Node3D
    node.name = "WatercraftManager"
    _root.add_child(node)
    _managers["watercraft"] = node
    if node.has_method("setup"):
        node.call("setup", _data, _data["height_fn"])
    else:
        push_warning("[World] WatercraftManager tidak punya method setup")


# Menyusun argumen menurut tipe dan nama parameter, karena tanda tangan tiap manager bisa berbeda.
func _invoke(target: Object, method: String) -> void:
    for info: Dictionary in target.get_method_list():
        if info["name"] != method:
            continue
        var params: Array = info["args"]
        var required: int = params.size() - info["default_args"].size()
        var args: Array = []
        for param: Dictionary in params:
            var found: Array = _resolve(param)
            if found.is_empty():
                break
            args.append(found[0])
        if args.size() < required:
            push_error("[World] %s.%s: parameter tidak dikenal %s" % [target.name, method, params])
            return
        target.callv(method, args)
        return
    push_warning("[World] %s tidak punya method %s" % [target.name, method])


# Mengembalikan [nilai], atau [] jika parameter tidak dikenali.
func _resolve(param: Dictionary) -> Array:
    var pname: String = String(param["name"]).to_lower().trim_prefix("_")
    var type: int = param["type"]
    if type == TYPE_CALLABLE or (type == TYPE_NIL and (pname.contains("height") or pname.ends_with("fn"))):
        return [_data["height_fn"]]
    if pname.contains("seed"):
        return [world_seed]
    if type == TYPE_DICTIONARY or (type == TYPE_NIL and (pname.contains("data") or pname.contains("info"))):
        return [_data]
    if type == TYPE_OBJECT or type == TYPE_NIL:
        if pname.contains("parent") or pname.contains("root") or pname == "world" or pname.contains("container"):
            return [_root]
    if type == TYPE_ARRAY or type == TYPE_NIL:
        if pname.contains("slot") or pname.contains("building"):
            return [_data["building_slots"]]
        if pname.contains("route"):
            return [_data["tank_patrol_routes"]]
        if pname.contains("base"):
            return [_data["military_bases"]]
        if pname.contains("spot") or pname.contains("position"):
            return [_data["city_spots"]]
    return []


func _setup_environment() -> void:
    _setup_sun()
    var sky_mat: ProceduralSkyMaterial = ProceduralSkyMaterial.new()
    sky_mat.sky_top_color = Color(0.22, 0.45, 0.80)
    sky_mat.sky_horizon_color = HORIZON_COLOR
    sky_mat.sky_curve = 0.17
    sky_mat.ground_horizon_color = HORIZON_COLOR
    sky_mat.ground_bottom_color = Color(0.24, 0.27, 0.31)
    # Kurva landai: warna tanah tidak langsung muncul tepat di bawah horizon.
    sky_mat.ground_curve = 0.6
    # Cakram kecil bertepi lembut. light_angular_distance tetap 0 agar PCSS tidak aktif.
    sky_mat.sun_angle_max = 3.0
    sky_mat.sun_curve = 0.5
    var sky: Sky = Sky.new()
    sky.sky_material = sky_mat
    sky.radiance_size = Sky.RADIANCE_SIZE_128
    var env: Environment = Environment.new()
    env.background_mode = Environment.BG_SKY
    env.sky = sky
    env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
    env.ambient_light_color = Color(0.62, 0.69, 0.82)
    env.ambient_light_sky_contribution = 0.35
    env.ambient_light_energy = 0.50
    env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
    env.tonemap_exposure = 0.90
    env.tonemap_white = 6.0
    _setup_fog(env)
    var world_env: WorldEnvironment = WorldEnvironment.new()
    world_env.environment = env
    _root.add_child(world_env)


func _setup_sun() -> void:
    var sun: DirectionalLight3D = DirectionalLight3D.new()
    sun.rotation_degrees = Vector3(-50.0, -35.0, 0.0)
    sun.light_color = Color(1.0, 0.93, 0.82)
    sun.light_energy = 0.92
    sun.shadow_enabled = true
    # Satu split: paling ringan di iGPU, jarak pendek menjaga bayangan drone tajam.
    sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
    sun.directional_shadow_max_distance = 34.0
    sun.directional_shadow_fade_start = 0.85
    sun.shadow_bias = 0.06
    sun.shadow_normal_bias = 1.3
    _root.add_child(sun)


# Pantulan tanah hangat tanpa bayangan. Arahnya berlawanan dengan matahari dan sedikit
# ke atas, jadi hanya mengisi dinding gelap dan sisi bawah, tidak mencuci permukaan tanah.
func _setup_fill_light() -> void:
    var fill: DirectionalLight3D = DirectionalLight3D.new()
    fill.rotation_degrees = Vector3(18.0, 145.0, 0.0)
    fill.light_color = Color(0.93, 0.83, 0.70)
    fill.light_energy = 0.28
    fill.light_specular = 0.0
    fill.shadow_enabled = false
    # Jangan menggambar cakram matahari kedua di langit.
    fill.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
    _root.add_child(fill)


# Depth fog: nol sampai FOG_BEGIN, penuh di FOG_END. Di mode ini density = kepekatan maksimum.
func _setup_fog(env: Environment) -> void:
    env.fog_enabled = true
    env.fog_mode = Environment.FOG_MODE_DEPTH
    env.fog_light_color = HORIZON_COLOR
    env.fog_density = 1.0
    env.fog_depth_begin = FOG_BEGIN
    env.fog_depth_end = FOG_END
    env.fog_depth_curve = 1.2
    env.fog_aerial_perspective = 0.15
    env.fog_sky_affect = 0.0
