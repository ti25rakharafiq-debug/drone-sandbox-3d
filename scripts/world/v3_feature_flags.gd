class_name V3FeatureFlags
extends RefCounted
## Saklar fitur, koordinat global v3.0, dan helper area. Utara = -Z, Selatan = +Z.

# Saklar ON/OFF
const ENABLE_WATERFALL_MOUNTAIN := true
const ENABLE_COAST_SEA := true
const ENABLE_WORSHIP_BUILDINGS := true
const ENABLE_WORSHIP_SOFT_EFFECT := false
const ENABLE_RURAL_HOUSING := true
const ENABLE_RICE_FIELDS := true
const ENABLE_MICRO_FOLIAGE := true
const ENABLE_TRAM_LONDON := true
const ENABLE_MONORAIL_CHINA := true
const ENABLE_FIGHTER_JETS := true
const ENABLE_WATERCRAFT := true
const WORSHIP_CLEAR_RADIUS := 24.0
const RICE_TILE_SIZE := 12.0

# Dunia
const WORLD_SIZE: float = 3600.0
const HALF_EXTENT: float = 1800.0
const GROUND_Y: float = 2.0
const SEA_LEVEL: float = 0.0

# Kota 1.5x
const CITY_CENTER: Vector2 = Vector2(0.0, 0.0)
const CITY_ROADS: Array[float] = [-320.0, -240.0, -160.0, -80.0, 0.0, 80.0, 160.0, 240.0, 320.0]
const CITY_LIMIT: float = 330.0
const CORNER_CUT: float = 540.0
const CITY_CORE_RADIUS: float = 310.0
const CITY_MID_RADIUS: float = 520.0
const SUBURB_RADIUS: float = 760.0
const RURAL_RADIUS: float = 960.0

# Danau lama
const LAKE_CENTER: Vector2 = Vector2(-816.0, 544.0)
const LAKE_RADIUS: float = 290.0
const LAKE_BEACH: Vector2 = Vector2(-548.0, 365.0)

# Laut selatan
const COAST_Z: float = 1250.0
const SEA_HARBOR_CENTER: Vector2 = Vector2(-780.0, 1235.0)
const SEA_SHIP_LANES: Array[float] = [1380.0, 1520.0, 1660.0]

# Markas militer
const MILITARY_RECT: Rect2 = Rect2(510.0, 272.0, 612.0, 612.0)
const MILITARY_CENTER: Vector2 = Vector2(816.0, 578.0)
const MILITARY_GATE: Vector2 = Vector2(510.0, 578.0)
const AIRBASE_APRON_RECT: Rect2 = Rect2(640.0, 780.0, 320.0, 75.0)

# Gurun dan candi
const DESERT_RECT: Rect2 = Rect2(544.0, -1292.0, 782.0, 782.0)
const DESERT_CAMP: Vector2 = Vector2(935.0, -901.0)
const PYRAMID_CENTER: Vector2 = Vector2(1150.0, -1090.0)
const OASIS_CENTER: Vector2 = Vector2(730.0, -1110.0)
const CANDI_CENTER: Vector2 = Vector2(-900.0, -850.0)
const FOREST_TRAILHEAD: Vector2 = Vector2(-731.0, -663.0)

# Gunung dan curug
const MOUNTAIN_CENTER: Vector2 = Vector2(-1280.0, -1200.0)
const MOUNTAIN_RADIUS: float = 360.0
const MOUNTAIN_PEAK_Y: float = 138.0
const WATERFALL_TOP: Vector3 = Vector3(-1135.0, 92.0, -1045.0)
const POOL_CENTER: Vector2 = Vector2(-1065.0, -975.0)
const POOL_RADIUS: float = 38.0
const POOL_Y: float = 12.0
const WATERFALL_STREAM_POINTS: Array[Vector2] = [
	Vector2(-1065.0, -975.0), Vector2(-1140.0, -760.0), Vector2(-1170.0, -480.0),
	Vector2(-1120.0, -180.0), Vector2(-1030.0, 80.0), Vector2(-940.0, 290.0),
	Vector2(-880.0, 400.0),
]

# Tram dan monorel
const TRAM_LOOP_HALF: float = 160.0
const TRAM_SHUTTLE_Z: float = -240.0
const MONORAIL_Y: float = 22.0
const MONORAIL_LOOP_HALF: float = 120.0
const HOLLOW_BUILDING_SITES: Array[Dictionary] = [
	{"pos": Vector3(-40.0, 2.0, -120.0), "axis": "x", "size": Vector3(34.0, 44.0, 28.0), "tunnel_w": 14.0, "tunnel_h": 11.0},
	{"pos": Vector3(120.0, 2.0, 40.0), "axis": "z", "size": Vector3(28.0, 48.0, 34.0), "tunnel_w": 14.0, "tunnel_h": 11.0},
	{"pos": Vector3(-40.0, 2.0, 120.0), "axis": "x", "size": Vector3(34.0, 46.0, 28.0), "tunnel_w": 14.0, "tunnel_h": 11.0},
]

# Rumah ibadah
const WORSHIP_SITES: Array[Dictionary] = [
	{"type": "masjid", "pos": Vector2(-200.0, -200.0), "zone": "city"},
	{"type": "masjid", "pos": Vector2(120.0, 640.0), "zone": "village_south"},
	{"type": "gereja", "pos": Vector2(200.0, -200.0), "zone": "city"},
	{"type": "gereja", "pos": Vector2(-620.0, -80.0), "zone": "village_west"},
	{"type": "kelenteng", "pos": Vector2(-200.0, 200.0), "zone": "city"},
	{"type": "kelenteng", "pos": Vector2(460.0, -340.0), "zone": "village_east"},
	{"type": "vihara", "pos": Vector2(200.0, 200.0), "zone": "city"},
	{"type": "vihara", "pos": Vector2(-180.0, -560.0), "zone": "village_north"},
	{"type": "pura", "pos": Vector2(40.0, -280.0), "zone": "city"},
	{"type": "pura", "pos": Vector2(360.0, 680.0), "zone": "village_southeast"},
]

# Persawahan
const RICE_FIELD_CLUSTERS: Array[Dictionary] = [
	{"pos": Vector2(-360.0, -640.0), "grid": Vector2i(4, 4), "yaw": 0.12},
	{"pos": Vector2(180.0, -680.0), "grid": Vector2i(3, 4), "yaw": -0.08},
	{"pos": Vector2(430.0, -660.0), "grid": Vector2i(2, 4), "yaw": 0.25},
	{"pos": Vector2(560.0, -120.0), "grid": Vector2i(4, 4), "yaw": 0.05},
	{"pos": Vector2(680.0, 60.0), "grid": Vector2i(2, 2), "yaw": -0.15},
	{"pos": Vector2(-240.0, 820.0), "grid": Vector2i(4, 4), "yaw": 0.08},
	{"pos": Vector2(220.0, 920.0), "grid": Vector2i(3, 4), "yaw": -0.10},
	{"pos": Vector2(-40.0, 1020.0), "grid": Vector2i(2, 4), "yaw": 0.04},
	{"pos": Vector2(-720.0, -160.0), "grid": Vector2i(3, 4), "yaw": 0.18},
	{"pos": Vector2(-600.0, 100.0), "grid": Vector2i(2, 2), "yaw": -0.12},
]


static func is_in_rice_field(x: float, z: float, pad: float = 0.0) -> bool:
	for cluster: Dictionary in RICE_FIELD_CLUSTERS:
		var center: Vector2 = cluster["pos"]
		var grid: Vector2i = cluster["grid"]
		var yaw: float = cluster["yaw"]
		var dx: float = x - center.x
		var dz: float = z - center.y
		# Kebalikan rotasi Basis(Vector3.UP, yaw).
		var local_x: float = dx * cos(yaw) - dz * sin(yaw)
		var local_z: float = dx * sin(yaw) + dz * cos(yaw)
		var half_x: float = float(grid.x) * RICE_TILE_SIZE * 0.5 + pad
		var half_z: float = float(grid.y) * RICE_TILE_SIZE * 0.5 + pad
		if absf(local_x) <= half_x and absf(local_z) <= half_z:
			return true
	return false


static func is_near_worship(x: float, z: float, radius: float = 24.0) -> bool:
	var p: Vector2 = Vector2(x, z)
	for site: Dictionary in WORSHIP_SITES:
		var pos: Vector2 = site["pos"]
		if p.distance_to(pos) <= radius:
			return true
	return false


static func is_near_hollow_building(x: float, z: float, radius: float = 26.0) -> bool:
	var p: Vector2 = Vector2(x, z)
	for site: Dictionary in HOLLOW_BUILDING_SITES:
		var pos: Vector3 = site["pos"]
		if p.distance_to(Vector2(pos.x, pos.z)) <= radius:
			return true
	return false


static func is_in_airbase_apron(x: float, z: float, pad: float = 0.0) -> bool:
	return AIRBASE_APRON_RECT.grow(pad).has_point(Vector2(x, z))


static func distance_to_waterfall_stream(x: float, z: float) -> float:
	var p: Vector2 = Vector2(x, z)
	var best: float = INF
	for i in range(WATERFALL_STREAM_POINTS.size() - 1):
		var a: Vector2 = WATERFALL_STREAM_POINTS[i]
		var b: Vector2 = WATERFALL_STREAM_POINTS[i + 1]
		best = minf(best, p.distance_to(Geometry2D.get_closest_point_to_segment(p, a, b)))
	return best


static func is_in_sea(z: float, margin: float = 0.0) -> bool:
	return z >= COAST_Z - margin
