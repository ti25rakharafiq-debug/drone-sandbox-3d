class_name BiomeLayout
extends RefCounted
## Sumber kebenaran tunggal tata letak peta 3600x3600 m. Utara = -Z.
## Semua method static dan deterministik (tanpa RNG).

const WORLD_SIZE: float = 3600.0
const HALF_EXTENT: float = 1800.0

const CITY_CENTER: Vector2 = Vector2(0.0, 0.0)
const CITY_CORE_RADIUS: float = 210.0
const CITY_MID_RADIUS: float = 380.0
const SUBURB_RADIUS: float = 590.0
const RURAL_RADIUS: float = 780.0

# Skala 1.7x dari repo lama: danau barat daya, gurun timur laut, militer tenggara.
const LAKE_CENTER: Vector2 = Vector2(-816.0, 544.0)
const LAKE_RADIUS: float = 290.0
const DESERT_RECT: Rect2 = Rect2(544.0, -1292.0, 782.0, 782.0)
const DESERT_CAMP: Vector2 = Vector2(935.0, -901.0)
const MILITARY_RECT: Rect2 = Rect2(510.0, 272.0, 612.0, 612.0)
const MILITARY_CENTER: Vector2 = Vector2(816.0, 578.0)
const FOREST_TRAILHEAD: Vector2 = Vector2(-731.0, -663.0)

const HIGHWAY_HALF_WIDTH: float = 8.0
const HIGHWAY_BLEND_WIDTH: float = 22.0
const CITY_WARP_M: float = 55.0

# Tiap jalan raya adalah polyline titik (x, z). Ruas dalam kota mengikuti grid 80 m.
static var _highways: Array = [
    # Danau
    PackedVector2Array([Vector2(0, 0), Vector2(-240, 0), Vector2(-380, 240), Vector2(-495, 540)]),
    # Outpost gurun
    PackedVector2Array([Vector2(0, 0), Vector2(0, -240), Vector2(300, -360), Vector2(620, -600), DESERT_CAMP]),
    # Markas militer (gerbang barat)
    PackedVector2Array([Vector2(0, 0), Vector2(240, 0), Vector2(420, 380), Vector2(510, 578), MILITARY_CENTER]),
    # Trailhead hutan
    PackedVector2Array([Vector2(0, 0), Vector2(0, -160), Vector2(-240, -160), Vector2(-480, -480), FOREST_TRAILHEAD]),
]


## Noise halus multi-oktaf dalam rentang -1..1.
static func warp_noise(x: float, z: float) -> float:
    var a: float = sin(x * 0.0083 + 1.7 * sin(z * 0.0051))
    var b: float = cos(z * 0.0137 - x * 0.0061 + 2.1)
    var c: float = sin((x + z) * 0.029 + 0.6) * cos((x - z) * 0.023)
    return a * 0.55 + b * 0.30 + c * 0.15


## Kepadatan kota 0..1: 1 di downtown, melandai sampai 0 di luar rural.
static func get_city_density(x: float, z: float) -> float:
    var r: float = _warped_radius(x, z)
    var density: float = 0.0
    if r <= 150.0:
        density = 1.0
    elif r <= CITY_MID_RADIUS:
        density = lerpf(1.0, 0.65, smoothstep(150.0, CITY_MID_RADIUS, r))
    elif r <= SUBURB_RADIUS:
        density = lerpf(0.65, 0.30, smoothstep(CITY_MID_RADIUS, SUBURB_RADIUS, r))
    elif r <= RURAL_RADIUS:
        density = lerpf(0.30, 0.08, smoothstep(SUBURB_RADIUS, RURAL_RADIUS, r))
    else:
        density = lerpf(0.08, 0.0, smoothstep(RURAL_RADIUS, RURAL_RADIUS + 120.0, r))
    if density <= 0.0:
        return 0.0
    var special: float = maxf(_military_mask(x, z), _desert_mask(x, z))
    special = maxf(special, 1.0 - smoothstep(LAKE_RADIUS - 15.0, LAKE_RADIUS + 60.0, _lake_distance(x, z)))
    return density * (1.0 - special)


## Bobot biome; total selalu 1.0.
static func get_weights(x: float, z: float) -> Dictionary:
    var military: float = _military_mask(x, z)
    var rest: float = 1.0 - military

    var lake_d: float = _lake_distance(x, z)
    var lake_edge: float = smoothstep(LAKE_RADIUS - 15.0, LAKE_RADIUS + 15.0, lake_d)
    var lake: float = rest * (1.0 - lake_edge)
    rest -= lake

    var desert: float = rest * _desert_mask(x, z)
    rest -= desert

    var wetland: float = rest * lake_edge * (1.0 - smoothstep(LAKE_RADIUS + 40.0, LAKE_RADIUS + 130.0, lake_d))
    rest -= wetland

    # Pita radial yang saling melengkapi: city + suburb + rural + alam = 1.
    var r: float = _warped_radius(x, z)
    var to_suburb: float = smoothstep(CITY_MID_RADIUS - 50.0, CITY_MID_RADIUS + 50.0, r)
    var to_rural: float = smoothstep(SUBURB_RADIUS - 50.0, SUBURB_RADIUS + 50.0, r)
    var to_wild: float = smoothstep(RURAL_RADIUS - 50.0, RURAL_RADIUS + 50.0, r)

    # Hutan di utara dan barat, sisanya savana.
    var bend: float = warp_noise(z * 0.8 + 311.0, x * 0.8 - 127.0) * 90.0
    var wood: float = maxf(smoothstep(220.0, 480.0, -z + bend), smoothstep(220.0, 480.0, -x + bend))
    var wild: float = rest * to_wild

    return {
        "city": rest * (1.0 - to_suburb),
        "suburb": rest * (to_suburb - to_rural),
        "rural": rest * (to_rural - to_wild),
        "forest": wild * wood,
        "savanna": wild * (1.0 - wood),
        "desert": desert,
        "wetland": wetland,
        "lake": lake,
        "military": military,
    }


static func get_zone_name(x: float, z: float) -> String:
    var weights: Dictionary = get_weights(x, z)
    var best: String = "city"
    var best_value: float = -1.0
    for key: String in weights:
        var value: float = weights[key]
        if value > best_value:
            best_value = value
            best = key
    return best


## 1.0 di badan jalan, melandai ke 0 di bahu; dipakai untuk meratakan terrain.
static func get_road_factor(x: float, z: float) -> float:
    # Tolak cepat titik di luar kotak pembatas seluruh jalan.
    if x < -760.0 or x > 960.0 or z < -930.0 or z > 610.0:
        return 0.0
    var px: float = x
    var pz: float = z
    var best_sq: float = HIGHWAY_BLEND_WIDTH * HIGHWAY_BLEND_WIDTH
    for line: PackedVector2Array in _highways:
        for i in range(line.size() - 1):
            var a: Vector2 = line[i]
            var abx: float = line[i + 1].x - a.x
            var abz: float = line[i + 1].y - a.y
            var t: float = clampf(((px - a.x) * abx + (pz - a.y) * abz) / (abx * abx + abz * abz), 0.0, 1.0)
            var dx: float = px - a.x - abx * t
            var dz: float = pz - a.y - abz * t
            best_sq = minf(best_sq, dx * dx + dz * dz)
    return 1.0 - smoothstep(HIGHWAY_HALF_WIDTH, HIGHWAY_BLEND_WIDTH, sqrt(best_sq))


## Array berisi PackedVector2Array (x, z), satu per jalan raya, berawal dari pusat kota.
static func get_highways() -> Array:
    return _highways.duplicate()


static func _warped_radius(x: float, z: float) -> float:
    var r: float = Vector2(x, z).distance_to(CITY_CENTER)
    return r + warp_noise(x, z) * CITY_WARP_M * smoothstep(60.0, CITY_CORE_RADIUS, r)


static func _lake_distance(x: float, z: float) -> float:
    return Vector2(x, z).distance_to(LAKE_CENTER) + warp_noise(x * 1.7, z * 1.7) * 22.0


# Jarak bertanda ke tepi Rect2: negatif di dalam, positif di luar.
static func _rect_sdf(x: float, z: float, rect: Rect2) -> float:
    var qx: float = maxf(rect.position.x - x, x - rect.end.x)
    var qz: float = maxf(rect.position.y - z, z - rect.end.y)
    return Vector2(maxf(qx, 0.0), maxf(qz, 0.0)).length() + minf(maxf(qx, qz), 0.0)


static func _desert_mask(x: float, z: float) -> float:
    var d: float = _rect_sdf(x, z, DESERT_RECT) + warp_noise(x * 1.4, z * 1.4) * 40.0
    return 1.0 - smoothstep(-40.0, 80.0, d)


static func _military_mask(x: float, z: float) -> float:
    return 1.0 - smoothstep(0.0, 70.0, _rect_sdf(x, z, MILITARY_RECT))
