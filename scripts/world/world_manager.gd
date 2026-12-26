class_name WorldManager
extends Node3D
# Orkestrator dunia: lingkungan, terrain, kota, hutan/air, gurun, lalu semua manager entitas.

signal world_generated(data: Dictionary)

const TerrainB := preload("res://scripts/world/terrain_chunk_builder.gd")
const DesertB := preload("res://scripts/world/desert_zone_builder.gd")
# Dimuat saat runtime agar error parse di satu modul tidak mematikan seluruh dunia.
const CITY_PATH: String = "res://scripts/world/city_builder.gd"
const FOREST_PATH: String = "res://scripts/world/forest_water_builder.gd"
const MANAGERS: Dictionary = {
    "traffic": "res://scripts/entities/traffic_manager.gd",
    "npc": "res://scripts/entities/npc_crowd_manager.gd",
    "wildlife": "res://scripts/entities/wildlife_fish_manager.gd",
    "impact": "res://scripts/combat/impact_damage_system.gd",
}
const MIL_Y: float = 4.0
const ROADS: Array = [-240.0, -160.0, -80.0, 0.0, 80.0, 160.0, 240.0]

@export var auto_generate: bool = false
@export var world_seed: int = 20261226

var _terrain: TerrainB = TerrainB.new()
var _root: Node3D
var _data: Dictionary = {}
var _managers: Dictionary = {}
var _zone: String = "city"


func _ready() -> void:
    if auto_generate and _root == null:
        build_world("city", world_seed)


func build_world(zone_id: String = "city", seed_val: int = 20261226) -> Dictionary:
    reset_world()
    world_seed = seed_val
    _zone = _normalize_zone(zone_id)
    _root = Node3D.new()
    _root.name = "GeneratedWorld"
    add_child(_root)
    _setup_environment()
    _root.add_child(_terrain.build(world_seed))

    var city_data: Dictionary = {}
    var city: Object = _instantiate(CITY_PATH)
    if city != null:
        city_data = city.call("build", world_seed)
        if city_data.get("root") is Node:
            _root.add_child(city_data["root"])

    var forest: Object = _instantiate(FOREST_PATH)
    if forest != null:
        var forest_root: Variant = forest.call("build", world_seed, _terrain)
        if forest_root is Node3D:
            _root.add_child(forest_root)
            _clear_desert_vegetation(forest_root)

    _root.add_child(DesertB.new().build(world_seed, _terrain))
    _data = _make_world_data(city_data, forest)
    _spawn_managers()
    world_generated.emit(_data)
    return _data


func generate_world(seed_val: int = 20261226) -> void:
    build_world(_zone, seed_val)


func reset_world() -> void:
    _managers.clear()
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
    match _normalize_zone(zone_id):
        "forest":
            p = Vector2(-430.0, -390.0)
            yaw = 0.8
        "military":
            p = Vector2(480.0, 340.0)
        "lake":
            p = Vector2(-307.0, 320.0)
            yaw = PI * 0.5
            min_y = 0.95  # permukaan dermaga
        "desert":
            p = Vector2(550.0, -490.0)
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
    if ResourceLoader.exists(path):
        var script: Variant = load(path)
        if script is GDScript and script.can_instantiate():
            return script.new()
    push_error("[World] Modul gagal dimuat: " + path)
    return null


# Pohon dan batu dari ForestWaterBuilder tidak boleh tumbuh di gurun.
func _clear_desert_vegetation(forest_root: Node3D) -> void:
    for child in forest_root.get_children():
        if not (child is MultiMeshInstance3D):
            continue
        var old: MultiMesh = child.multimesh
        var keep: Array[Transform3D] = []
        for i in range(old.instance_count):
            var t: Transform3D = old.get_instance_transform(i)
            if not TerrainB.DESERT_RECT.grow(20.0).has_point(Vector2(t.origin.x, t.origin.z)):
                keep.append(t)
        if keep.size() == old.instance_count:
            continue
        var mm: MultiMesh = MultiMesh.new()
        mm.transform_format = MultiMesh.TRANSFORM_3D
        mm.mesh = old.mesh
        mm.instance_count = keep.size()
        for i in range(keep.size()):
            mm.set_instance_transform(i, keep[i])
        child.multimesh = mm


func _make_world_data(city_data: Dictionary, forest: Object) -> Dictionary:
    var sidewalks: Array = []
    for s in city_data.get("sidewalk_segments", []):
        if s.size() >= 2:
            sidewalks.append([s[0], s[1]])
    var spots: Array = []
    for x: float in ROADS:
        for z: float in ROADS:
            spots.append(Vector3(x, 2.1, z))
    var routes: Array = []
    if forest != null:
        for route in forest.call("get_tank_patrol_routes"):
            var points: Array[Vector3] = []
            for p: Vector3 in route:
                points.append(p)
            routes.append(points)
    var towers: Array = []
    for at: Vector2 in [Vector2(-640.0, -520.0), Vector2(520.0, -600.0)]:
        towers.append(Vector3(at.x, get_height_at(at.x, at.y) + 16.0, at.y))
    var terrain: TerrainB = _terrain
    var seed_now: int = world_seed
    var height_fn: Callable = func(x: float, z: float) -> float:
        return terrain.sample_height(x, z, seed_now)
    return {
        "height_fn": height_fn,
        "road_grid_coords": city_data.get("road_grid_coords", ROADS.duplicate()),
        "road_waypoints": spots.duplicate(),
        "sidewalk_segments": sidewalks,
        "building_slots": city_data.get("building_slots", []),
        "city_spots": spots,
        "lake_info": {"center": Vector3(-480.0, 0.0, 320.0), "radius": 170.0, "surface_y": 0.0},
        "forest_bounds": Rect2(-980.0, -980.0, 660.0, 660.0),
        "desert_bounds": TerrainB.DESERT_RECT,
        "military_bounds": Rect2(300.0, 160.0, 360.0, 360.0),
        "military_bases": [Vector3(480.0, MIL_Y, 340.0)],
        "tank_patrol_routes": routes,
        "towers": towers,
        "world_size": 2048.0,
        "water_y": 0.0,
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
        _invoke(instance, "setup")
        if key == "impact":
            _invoke(instance, "spawn_destructible_targets")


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
    var sun: DirectionalLight3D = DirectionalLight3D.new()
    sun.rotation_degrees = Vector3(-50.0, -35.0, 0.0)
    sun.light_color = Color(1.0, 0.95, 0.85)
    sun.light_energy = 1.2
    sun.shadow_enabled = true
    sun.directional_shadow_max_distance = 200.0
    _root.add_child(sun)
    var sky_mat: ProceduralSkyMaterial = ProceduralSkyMaterial.new()
    sky_mat.sky_top_color = Color(0.22, 0.46, 0.85)
    sky_mat.sky_horizon_color = Color(0.70, 0.82, 0.94)
    sky_mat.ground_horizon_color = Color(0.70, 0.82, 0.94)
    sky_mat.ground_bottom_color = Color(0.35, 0.32, 0.28)
    var sky: Sky = Sky.new()
    sky.sky_material = sky_mat
    var env: Environment = Environment.new()
    env.background_mode = Environment.BG_SKY
    env.sky = sky
    env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
    env.ambient_light_energy = 0.8
    env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
    env.fog_enabled = true
    env.fog_light_color = Color(0.70, 0.82, 0.94)
    env.fog_density = 0.00045
    env.fog_sky_affect = 0.15
    var world_env: WorldEnvironment = WorldEnvironment.new()
    world_env.environment = env
    _root.add_child(world_env)
