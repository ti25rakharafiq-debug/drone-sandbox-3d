class_name WorldGenerator
extends Node3D
# Akun 9 - orkestrator dunia. Kontrak untuk Akun 10, 11, 14.

signal world_generated(data: Dictionary)

const TerrainB := preload("res://scripts/world/terrain_chunk_builder.gd")
const CityB := preload("res://scripts/world/city_builder.gd")
const ForestB := preload("res://scripts/world/forest_water_builder.gd")

@export var auto_generate: bool = false
@export var world_seed: int = 20261226

var _terrain: TerrainB = TerrainB.new()
var _root: Node3D
var _data: Dictionary = {}


func _ready() -> void:
    if auto_generate and _root == null:
        generate_world(world_seed)


func generate_world(seed_val: int = 20261226) -> void:
    reset_world()
    world_seed = seed_val
    _root = Node3D.new()
    _root.name = "GeneratedWorld"
    add_child(_root)
    _setup_environment()
    _root.add_child(_terrain.build(world_seed))
    var city: CityB = CityB.new()
    var city_data: Dictionary = city.build(world_seed)
    _root.add_child(city_data["root"])
    var forest: ForestB = ForestB.new()
    _root.add_child(forest.build(world_seed, _terrain))
    _data = {
        "road_grid_coords": city_data["road_grid_coords"],
        "road_waypoints": city.get_road_waypoints(),
        "sidewalk_segments": city_data["sidewalk_segments"],
        "building_slots": city_data["building_slots"],
        "lake_info": forest.get_lake_info(),
        "military_bounds": forest.get_military_bounds(),
        "forest_bounds": [Rect2(-1024.0, -1024.0, 2048.0, 724.0), Rect2(-1024.0, -300.0, 724.0, 1324.0)],
        "tank_patrol_routes": forest.get_tank_patrol_routes(),
        "world_size": 2048.0,
        "water_y": 0.0,
        "seed": world_seed
    }
    world_generated.emit(_data)


func get_height_at(x: float, z: float) -> float:
    return _terrain.sample_height(x, z, world_seed)


func get_spawn_point(zone_name: String) -> Vector3:
    var p: Vector2 = Vector2(40.0, 62.0)
    match zone_name:
        "forest":
            p = Vector2(-430.0, -390.0)
        "military":
            p = Vector2(480.0, 340.0)
        "lake":
            p = Vector2(-270.0, 320.0)
    var top: float = 0.0
    for ox: float in [-3.0, 0.0, 3.0]:
        for oz: float in [-3.0, 0.0, 3.0]:
            top = maxf(top, get_height_at(p.x + ox, p.y + oz))
    return Vector3(p.x, top + 4.0, p.y)


func get_world_data() -> Dictionary:
    return _data


func reset_world() -> void:
    if is_instance_valid(_root):
        remove_child(_root)
        _root.queue_free()
    _root = null
    _data = {}


func _setup_environment() -> void:
    var sun: DirectionalLight3D = DirectionalLight3D.new()
    sun.rotation_degrees = Vector3(-52.0, -35.0, 0.0)
    sun.light_color = Color(1.0, 0.95, 0.85)
    sun.light_energy = 1.1
    sun.shadow_enabled = true
    sun.shadow_blur = 1.5
    sun.directional_shadow_max_distance = 180.0
    _root.add_child(sun)
    var sky_mat: ProceduralSkyMaterial = ProceduralSkyMaterial.new()
    sky_mat.sky_top_color = Color(0.25, 0.48, 0.82)
    sky_mat.sky_horizon_color = Color(0.70, 0.80, 0.90)
    sky_mat.ground_horizon_color = Color(0.70, 0.80, 0.90)
    var sky: Sky = Sky.new()
    sky.sky_material = sky_mat
    var env: Environment = Environment.new()
    env.background_mode = Environment.BG_SKY
    env.sky = sky
    env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
    env.ambient_light_energy = 0.8
    env.fog_enabled = true
    env.fog_light_color = Color(0.70, 0.80, 0.90)
    env.fog_density = 0.0009
    env.fog_sky_affect = 0.2
    var world_env: WorldEnvironment = WorldEnvironment.new()
    world_env.environment = env
    _root.add_child(world_env)
