class_name BiomeLayout
extends RefCounted
## Sumber kebenaran tunggal tata letak peta 3600x3600 m. Utara = -Z.
## Semua method static dan deterministik (tanpa RNG).

const Flags := preload("res://scripts/world/v3_feature_flags.gd")

const COMPACT_SCALE: float = 0.85
const WORLD_SIZE: float = 3600.0
const HALF_EXTENT: float = 1800.0

const CITY_CENTER: Vector2 = Vector2(0.0, 0.0)
const CITY_CORE_RADIUS: float = 310.0
const CITY_MID_RADIUS: float = 520.0
const SUBURB_RADIUS: float = 760.0
const RURAL_RADIUS: float = 960.0
const CITY_DENSE_RADIUS: float = 220.0

# Skala 1.7x dari repo lama: danau barat daya, gurun timur laut, militer tenggara.
const LAKE_CENTER: Vector2 = Vector2(-816.0, 544.0) * COMPACT_SCALE
const LAKE_RADIUS: float = 290.0 * COMPACT_SCALE
const DESERT_RECT: Rect2 = Rect2(Vector2(544.0, -1292.0) * COMPACT_SCALE, Vector2(782.0, 782.0) * COMPACT_SCALE)
const DESERT_CAMP: Vector2 = Vector2(935.0, -901.0) * COMPACT_SCALE
const MILITARY_RECT: Rect2 = Rect2(Vector2(510.0, 272.0) * COMPACT_SCALE, Vector2(612.0, 612.0) * COMPACT_SCALE)
const MILITARY_CENTER: Vector2 = Vector2(816.0, 578.0) * COMPACT_SCALE
const FOREST_TRAILHEAD: Vector2 = Vector2(-731.0, -663.0) * COMPACT_SCALE

# Landmark.
const PYRAMID_CENTER: Vector2 = Vector2(1150.0, -1090.0) * COMPACT_SCALE
const OASIS_CENTER: Vector2 = Vector2(730.0, -1110.0) * COMPACT_SCALE
const CANDI_CENTER: Vector2 = Vector2(-900.0, -850.0) * COMPACT_SCALE
const MILITARY_GATE: Vector2 = Vector2(510.0, 578.0) * COMPACT_SCALE
const LAKE_BEACH: Vector2 = Vector2(-548.0, 365.0) * COMPACT_SCALE

const HIGHWAY_HALF_WIDTH: float = 8.0
const HIGHWAY_BLEND_WIDTH: float = 22.0
const CITY_WARP_M: float = 55.0

const DIRT_WIDTH: float = 9.0
const PARK_LOOP_WIDTH: float = 6.0
const ROAD_SHOULDER: float = HIGHWAY_BLEND_WIDTH - HIGHWAY_HALF_WIDTH
const SPLINE_STEP: float = 18.0

# Batas kota organik (setara radius CITY_MID_RADIUS): multi-lobe dengan sudut semi-lancip.
const CITY_POLY: Array[Vector2] = [
	Vector2(-126, -560), Vector2(112, -588), Vector2(210, -462), Vector2(420, -476),
	Vector2(546, -322), Vector2(476, -126), Vector2(616, 0), Vector2(580, 180),
	Vector2(450, 310), Vector2(252, 406), Vector2(168, 602), Vector2(-84, 616),
	Vector2(-238, 448), Vector2(-434, 504), Vector2(-540, 336), Vector2(-504, 126),
	Vector2(-630, -56), Vector2(-602, -280), Vector2(-406, -350), Vector2(-336, -518),
]

static var _roads: Array[Dictionary] = []
static var _road_bounds: Array[Rect2] = []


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
	if r <= CITY_DENSE_RADIUS:
		density = 1.0
	elif r <= CITY_MID_RADIUS:
		density = lerpf(1.0, 0.65, smoothstep(CITY_DENSE_RADIUS, CITY_MID_RADIUS, r))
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
	special = maxf(special, get_sea_weight(x, z))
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

	# Pita kota yang saling melengkapi: city + suburb + rural + alam = 1.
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


## Bobot laut selatan 0..1: pantai landai z=1210..1260. Terpisah dari get_weights().
static func get_sea_weight(_x: float, z: float) -> float:
	return smoothstep(Flags.COAST_Z - 40.0, Flags.COAST_Z + 10.0, z)


## Bobot gunung 0..1: 1 di sekitar puncak, 0 di luar MOUNTAIN_RADIUS.
static func get_mountain_weight(x: float, z: float) -> float:
	var d: float = Vector2(x, z).distance_to(Flags.MOUNTAIN_CENTER)
	return 1.0 - smoothstep(Flags.MOUNTAIN_RADIUS * 0.35, Flags.MOUNTAIN_RADIUS, d)


static func get_city_roads() -> Array[float]:
	return Flags.CITY_ROADS.duplicate()


## Info jalan terdekat. factor 1.0 di badan jalan, melandai ke 0 di bahu.
## width = lebar penuh (m), dir = arah jalan (satuan). Di luar jalan semuanya nol/false.
static func get_road_info(x: float, z: float) -> Dictionary:
	_ensure_roads()
	var p: Vector2 = Vector2(x, z)
	var best_edge: float = ROAD_SHOULDER
	var best_road: int = -1
	var best_dir: Vector2 = Vector2.ZERO
	for r in range(_roads.size()):
		if not _road_bounds[r].has_point(p):
			continue
		var points: PackedVector2Array = _roads[r]["points"]
		var half: float = float(_roads[r]["width"]) * 0.5
		for i in range(points.size() - 1):
			var a: Vector2 = points[i]
			var ab: Vector2 = points[i + 1] - a
			var t: float = clampf((p - a).dot(ab) / maxf(ab.length_squared(), 0.0001), 0.0, 1.0)
			var edge: float = p.distance_to(a + ab * t) - half
			if edge < best_edge:
				best_edge = edge
				best_road = r
				best_dir = ab.normalized()
	if best_road < 0:
		return {"factor": 0.0, "width": 0.0, "is_highway": false, "is_dirt": false, "dir": Vector2.ZERO}
	var kind: String = _roads[best_road]["kind"]
	return {
		"factor": 1.0 - smoothstep(0.0, ROAD_SHOULDER, best_edge),
		"width": float(_roads[best_road]["width"]),
		"is_highway": kind == "highway",
		"is_dirt": kind == "dirt",
		"dir": best_dir,
	}


## 1.0 di badan jalan, melandai ke 0 di bahu; dipakai untuk meratakan terrain.
static func get_road_factor(x: float, z: float) -> float:
	return float(get_road_info(x, z)["factor"])


## Array Dictionary {id, kind, width, points}. kind: "highway", "dirt", "park_loop".
## Jalan raya berawal dari tepi grid kota (bukan pusat) sehingga tidak dobel.
static func get_highways() -> Array:
	_ensure_roads()
	var out: Array = []
	for road: Dictionary in _roads:
		var copy: Dictionary = road.duplicate()
		var points: PackedVector2Array = road["points"]
		copy["points"] = points.duplicate()
		out.append(copy)
	return out


static func _ensure_roads() -> void:
	if not _roads.is_empty():
		return
	# Barat daya: tepi barat kota ke pantai danau.
	_add_road("danau", "highway", HIGHWAY_HALF_WIDTH * 2.0, [
		Vector2(-320, 80), Vector2(-348, 88), Vector2(-390, 142), Vector2(-428, 232), LAKE_BEACH,
	])
	# Timur laut: tepi timur kota ke kamp gurun, lanjut jalan tanah ke piramida.
	_add_road("gurun", "highway", HIGHWAY_HALF_WIDTH * 2.0, [
		Vector2(320, -240), Vector2(354, -272), Vector2(400, -350), Vector2(465, -440),
		Vector2(560, -540), Vector2(680, -655), DESERT_CAMP,
	])
	_add_road("piramida", "dirt", DIRT_WIDTH, [
		DESERT_CAMP, Vector2(850, -812), Vector2(922, -880),
	])
	# Tenggara: tepi timur kota ke gerbang barat markas.
	_add_road("militer", "highway", HIGHWAY_HALF_WIDTH * 2.0, [
		Vector2(320, 80), Vector2(355, 95), Vector2(388, 160), Vector2(392, 250),
		Vector2(396, 350), Vector2(405, 450), MILITARY_GATE,
	])
	# Barat laut: tepi utara kota ke trailhead, lanjut jalan tanah ke candi.
	_add_road("hutan", "highway", HIGHWAY_HALF_WIDTH * 2.0, [
		Vector2(-160, -320), Vector2(-172, -366), Vector2(-232, -412), Vector2(-325, -445),
		Vector2(-430, -485), Vector2(-540, -530), FOREST_TRAILHEAD,
	])
	_add_road("candi", "dirt", DIRT_WIDTH, [
		FOREST_TRAILHEAD, Vector2(-680, -616), Vector2(-735, -690),
	])
	# Taman utara: satu akses lurus lalu melingkar.
	_add_road("akses_taman", "park_loop", PARK_LOOP_WIDTH, [
		Vector2(0, -320), Vector2(0, -350),
	])
	var loop: Array[Vector2] = []
	for i in range(25):
		var angle: float = PI * 0.5 + TAU * float(i) / 24.0
		loop.append(Vector2(0.0, -420.0) + Vector2(cos(angle), sin(angle)) * 70.0)
	_add_road("taman_utara", "park_loop", PARK_LOOP_WIDTH, loop)


static func _add_road(id: String, kind: String, width: float, controls: Array) -> void:
	var points: PackedVector2Array = _spline(controls)
	var bounds: Rect2 = Rect2(points[0], Vector2.ZERO)
	for p: Vector2 in points:
		bounds = bounds.expand(p)
	_roads.append({"id": id, "kind": kind, "width": width, "points": points})
	_road_bounds.append(bounds.grow(width * 0.5 + ROAD_SHOULDER + 1.0))


# Catmull-Rom: kurva halus yang tetap melewati semua titik kontrol.
static func _spline(controls: Array) -> PackedVector2Array:
	var out: PackedVector2Array = PackedVector2Array()
	var last: int = controls.size() - 1
	for i in range(last):
		var p0: Vector2 = controls[maxi(i - 1, 0)]
		var p1: Vector2 = controls[i]
		var p2: Vector2 = controls[i + 1]
		var p3: Vector2 = controls[mini(i + 2, last)]
		var steps: int = maxi(1, ceili(p1.distance_to(p2) / SPLINE_STEP))
		for s in range(steps):
			var t: float = float(s) / float(steps)
			out.append(p1.cubic_interpolate(p2, p0, p3, t))
	out.append(controls[last])
	return out


# Jarak bertanda ke poligon kota: negatif di dalam, positif di luar.
static func _city_sdf(x: float, z: float) -> float:
	var p: Vector2 = Vector2(x, z)
	var best_sq: float = INF
	var inside: bool = false
	var count: int = CITY_POLY.size()
	var a: Vector2 = CITY_POLY[count - 1]
	for i in range(count):
		var b: Vector2 = CITY_POLY[i]
		var ab: Vector2 = b - a
		var t: float = clampf((p - a).dot(ab) / ab.length_squared(), 0.0, 1.0)
		best_sq = minf(best_sq, p.distance_squared_to(a + ab * t))
		if (a.y > p.y) != (b.y > p.y) and p.x < a.x + ab.x * (p.y - a.y) / ab.y:
			inside = not inside
		a = b
	return -sqrt(best_sq) if inside else sqrt(best_sq)


# "Radius" organik: CITY_MID_RADIUS tepat di tepi poligon.
static func _warped_radius(x: float, z: float) -> float:
	var sdf: float = _city_sdf(x, z)
	var warp: float = warp_noise(x, z) * CITY_WARP_M * 0.5
	warp *= smoothstep(60.0, CITY_CORE_RADIUS, Vector2(x, z).distance_to(CITY_CENTER))
	return maxf(CITY_MID_RADIUS + sdf + warp, 0.0)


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
