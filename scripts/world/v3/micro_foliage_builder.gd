class_name MicroFoliageBuilder
extends RefCounted
## Detail kecil v3.0: rumput, bunga, semak/pakis, kerikil, dan pot trotoar.
## MultiMesh per sel 120 m, tanpa collider, tanpa bayangan.

const CELL_SIZE: float = 80.0
const GROUND_Y: float = 2.0
const V6_03_HELPER: String = "res://scripts/visuals/v6_03_foliage.gd"
const SEA_LEVEL: float = 0.0
const CITY_LIMIT: float = 330.0
const CORNER_CUT: float = 540.0
const CITY_ROADS: Array[float] = [-320.0, -240.0, -160.0, -80.0, 0.0, 80.0, 160.0, 240.0, 320.0]
const ROAD_CLEAR: float = 9.0

const KIND_GRASS: int = 0
const KIND_FLOWER: int = 1
const KIND_SHRUB: int = 2
const KIND_PEBBLE: int = 3
const KIND_POT: int = 4
const RANGES: Array[float] = [95.0, 85.0, 95.0, 70.0, 90.0]
const NAMES: Array[String] = ["Grass", "Flower", "Shrub", "Pebble", "Pot"]

# [pusat, ukuran grid, yaw], sama dengan RICE_FIELD_CLUSTERS.
const RICE: Array[Array] = [
	[Vector2(-360.0, -640.0), Vector2i(4, 4), 0.12],
	[Vector2(180.0, -680.0), Vector2i(3, 4), -0.08],
	[Vector2(430.0, -660.0), Vector2i(2, 4), 0.25],
	[Vector2(560.0, -120.0), Vector2i(4, 4), 0.05],
	[Vector2(680.0, 60.0), Vector2i(2, 2), -0.15],
	[Vector2(-240.0, 820.0), Vector2i(4, 4), 0.08],
	[Vector2(220.0, 920.0), Vector2i(3, 4), -0.10],
	[Vector2(-40.0, 1020.0), Vector2i(2, 4), 0.04],
	[Vector2(-720.0, -160.0), Vector2i(3, 4), 0.18],
	[Vector2(-600.0, 100.0), Vector2i(2, 2), -0.12]
]

const WORSHIP: Array[Vector2] = [
	Vector2(-200.0, -200.0), Vector2(120.0, 640.0), Vector2(200.0, -200.0), Vector2(-620.0, -80.0),
	Vector2(-200.0, 200.0), Vector2(460.0, -340.0), Vector2(200.0, 200.0), Vector2(-180.0, -560.0),
	Vector2(40.0, -280.0), Vector2(360.0, 680.0)
]
const VILLAGES: Array[Vector2] = [
	Vector2(120.0, 640.0), Vector2(-620.0, -80.0), Vector2(460.0, -340.0),
	Vector2(-180.0, -560.0), Vector2(360.0, 680.0)
]
const HOLLOW: Array[Vector2] = [Vector2(-40.0, -120.0), Vector2(120.0, 40.0), Vector2(-40.0, 120.0)]

const DESERT_RECT: Rect2 = Rect2(544.0, -1292.0, 782.0, 782.0)
const APRON_RECT: Rect2 = Rect2(640.0, 780.0, 320.0, 75.0)
const LAKE_CENTER: Vector2 = Vector2(-816.0, 544.0)
const LAKE_RADIUS: float = 290.0
const POOL_CENTER: Vector2 = Vector2(-1065.0, -975.0)
const POOL_RADIUS: float = 38.0
const STREAM: Array[Vector2] = [
	Vector2(-1065, -975), Vector2(-1140, -760), Vector2(-1170, -480), Vector2(-1120, -180),
	Vector2(-1030, 80), Vector2(-940, 290), Vector2(-880, 400)
]

var _terrain: Object = null
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _cells: Dictionary = {}
var _world_seed: int = 20261226


func build(world_seed: int, terrain: Object) -> Node3D:
	_terrain = terrain
	_world_seed = world_seed
	_cells = {}
	_rng.seed = hash("micro_foliage_%d" % world_seed)
	var root: Node3D = Node3D.new()
	root.name = "MicroFoliage"
	_scatter_city()
	_scatter_villages()
	_scatter_rice_edges()
	_scatter_stream_and_lake()
	_scatter_forest_edge()
	_scatter_river_and_coast()
	_commit(root)
	_cells = {}
	_v6_03_extra(root, world_seed)
	return root


# Dimuat saat runtime: error di helper tidak mematikan detail kecil lama.
func _v6_03_extra(root: Node3D, world_seed: int) -> void:
	var script: GDScript = load(V6_03_HELPER) as GDScript
	if script != null and script.can_instantiate():
		script.call("apply", root, _terrain, world_seed)


func _height(x: float, z: float) -> float:
	if _terrain != null:
		# sample_height() milik TerrainChunkBuilder wajib menerima seed.
		if _terrain.has_method("sample_height"):
			return float(_terrain.call("sample_height", x, z, _world_seed))
		for method: String in ["get_height", "height_at", "get_height_at"]:
			if _terrain.has_method(method):
				var h: Variant = _terrain.call(method, x, z)
				if h is float or h is int:
					return float(h)
	return GROUND_Y


func _river_x(z: float) -> float:
	return -816.0 + 40.0 * sin((z - 544.0) / 110.0)


func _on_city_grid(p: Vector2) -> bool:
	var ax: float = absf(p.x)
	var az: float = absf(p.y)
	var limit: float = CITY_LIMIT + ROAD_CLEAR
	if ax > limit or az > limit or ax + az > CORNER_CUT + ROAD_CLEAR:
		return false
	for r: float in CITY_ROADS:
		if absf(p.x - r) < ROAD_CLEAR or absf(p.y - r) < ROAD_CLEAR:
			return true
	return false


func _in_rice(p: Vector2, pad: float) -> bool:
	for c: Array in RICE:
		var center: Vector2 = c[0]
		var grid: Vector2i = c[1]
		var yaw: float = c[2]
		var d: Vector2 = p - center
		var lx: float = d.x * cos(yaw) - d.y * sin(yaw)
		var lz: float = d.x * sin(yaw) + d.y * cos(yaw)
		if absf(lx) <= grid.x * 6.0 + pad and absf(lz) <= grid.y * 6.0 + pad:
			return true
	return false


func _stream_distance(p: Vector2) -> float:
	var best: float = INF
	for i in range(STREAM.size() - 1):
		var q: Vector2 = Geometry2D.get_closest_point_to_segment(p, STREAM[i], STREAM[i + 1])
		best = minf(best, p.distance_to(q))
	return best


func _allowed(p: Vector2) -> bool:
	if absf(p.x) > 1790.0 or p.y < -1790.0 or p.y > 1220.0:
		return false
	if DESERT_RECT.grow(10.0).has_point(p) or APRON_RECT.grow(3.0).has_point(p):
		return false
	if p.distance_to(LAKE_CENTER) < LAKE_RADIUS + 24.0:
		return false
	if p.y >= 732.0 and absf(p.x - _river_x(p.y)) < 12.0:
		return false
	if p.distance_to(POOL_CENTER) < POOL_RADIUS + 3.0 or _stream_distance(p) < 7.0:
		return false
	# 2.2 m = di luar saluran irigasi.
	if _in_rice(p, 2.2):
		return false
	for w: Vector2 in WORSHIP:
		if p.distance_to(w) < 24.0:
			return false
	for b: Vector2 in HOLLOW:
		if p.distance_to(b) < 26.0:
			return false
	if _on_city_grid(p):
		return false
	var info: Dictionary = BiomeLayout.get_road_info(p.x, p.y)
	var factor: float = float(info.get("factor", 0.0))
	return factor <= 0.08


func _add(kind: int, p: Vector2, scale_min: float, scale_max: float, color: Color) -> bool:
	if not _allowed(p):
		return false
	var y: float = _height(p.x, p.y)
	if y < SEA_LEVEL + 0.3:
		return false
	var s: float = _rng.randf_range(scale_min, scale_max)
	var basis: Basis = Basis(Vector3.UP, _rng.randf() * TAU) * Basis.from_scale(Vector3(s, s, s))
	var shade: Color = color * _rng.randf_range(0.9, 1.1)
	shade.a = 1.0
	var key: Vector3i = Vector3i(floori(p.x / CELL_SIZE), floori(p.y / CELL_SIZE), kind)
	if not _cells.has(key):
		_cells[key] = []
	var list: Array = _cells[key]
	list.append([Transform3D(basis, Vector3(p.x, y, p.y)), shade])
	return true


# Sebaran bergerombol di cincin [r_min, r_max]; percobaan dibatasi agar pasti selesai.
func _ring(kind: int, center: Vector2, r_min: float, r_max: float, count: int, colors: Array[Color], s_min: float, s_max: float) -> void:
	var placed: int = 0
	var tries: int = 0
	while placed < count and tries < count * 4:
		tries += 1
		var a: float = _rng.randf() * TAU
		var r: float = sqrt(_rng.randf_range(r_min * r_min, r_max * r_max))
		var hub: Vector2 = center + Vector2(cos(a), sin(a)) * r
		var color: Color = colors[_rng.randi_range(0, colors.size() - 1)]
		for i in range(mini(5, count - placed)):
			var p: Vector2 = hub + Vector2(_rng.randf_range(-1.8, 1.8), _rng.randf_range(-1.8, 1.8))
			if _add(kind, p, s_min, s_max, color):
				placed += 1


func _greens() -> Array[Color]:
	return [Color(0.30, 0.56, 0.16), Color(0.40, 0.63, 0.19), Color(0.24, 0.48, 0.15)]


func _flowers() -> Array[Color]:
	return [Color(0.95, 0.18, 0.20), Color(1.0, 0.84, 0.10), Color(0.66, 0.28, 0.88), Color(0.97, 0.97, 0.94)]


func _scatter_city() -> void:
	var greens: Array[Color] = _greens()
	# Jalur hijau di kedua sisi jalan grid.
	for i in range(1400):
		var road: float = CITY_ROADS[_rng.randi_range(0, CITY_ROADS.size() - 1)]
		var offset: float = road + _rng.randf_range(9.2, 12.5) * (1.0 if _rng.randf() < 0.5 else -1.0)
		var along: float = _rng.randf_range(-CITY_LIMIT, CITY_LIMIT)
		var p: Vector2 = Vector2(offset, along) if i % 2 == 0 else Vector2(along, offset)
		if absf(p.x) + absf(p.y) > CORNER_CUT:
			continue
		_add(KIND_GRASS, p, 0.7, 1.1, greens[_rng.randi_range(0, 2)])
	# Pot trotoar.
	for i in range(340):
		var road: float = CITY_ROADS[_rng.randi_range(0, CITY_ROADS.size() - 1)]
		var offset: float = road + (9.4 if _rng.randf() < 0.5 else -9.4)
		var along: float = _rng.randf_range(-310.0, 310.0)
		var p: Vector2 = Vector2(offset, along) if i % 2 == 0 else Vector2(along, offset)
		_add(KIND_POT, p, 0.85, 1.15, Color.WHITE)
	# Celah taman di dalam blok dan sabuk suburb.
	_ring(KIND_GRASS, Vector2.ZERO, 20.0, 330.0, 500, greens, 0.8, 1.2)
	_ring(KIND_GRASS, Vector2.ZERO, 340.0, 700.0, 900, greens, 0.9, 1.4)


func _scatter_villages() -> void:
	for v: Vector2 in VILLAGES:
		_ring(KIND_GRASS, v, 25.0, 100.0, 160, _greens(), 0.9, 1.4)
		_ring(KIND_FLOWER, v, 26.0, 85.0, 120, _flowers(), 0.8, 1.3)
		_ring(KIND_SHRUB, v, 40.0, 120.0, 30, _greens(), 0.7, 1.1)


func _scatter_rice_edges() -> void:
	var flowers: Array[Color] = _flowers()
	var greens: Array[Color] = _greens()
	for c: Array in RICE:
		var center: Vector2 = c[0]
		var grid: Vector2i = c[1]
		var yaw: float = c[2]
		var basis: Basis = Basis(Vector3.UP, yaw)
		var hx: float = grid.x * 6.0
		var hz: float = grid.y * 6.0
		for i in range(110):
			var margin: float = _rng.randf_range(2.4, 6.0)
			var side: float = 1.0 if _rng.randf() < 0.5 else -1.0
			var local: Vector3
			if i % 2 == 0:
				local = Vector3(side * (hx + margin), 0.0, _rng.randf_range(-hz - margin, hz + margin))
			else:
				local = Vector3(_rng.randf_range(-hx - margin, hx + margin), 0.0, side * (hz + margin))
			var r: Vector3 = basis * local
			var p: Vector2 = center + Vector2(r.x, r.z)
			if i % 5 < 2:
				_add(KIND_FLOWER, p, 0.8, 1.2, flowers[_rng.randi_range(0, 3)])
			else:
				_add(KIND_GRASS, p, 0.8, 1.3, greens[_rng.randi_range(0, 2)])


func _scatter_stream_and_lake() -> void:
	var ferns: Array[Color] = [Color(0.16, 0.45, 0.14), Color(0.22, 0.52, 0.17)]
	var stones: Array[Color] = [Color(0.52, 0.50, 0.46), Color(0.40, 0.39, 0.37)]
	for i in range(STREAM.size() - 1):
		var a: Vector2 = STREAM[i]
		var b: Vector2 = STREAM[i + 1]
		var normal: Vector2 = (b - a).orthogonal().normalized()
		for j in range(70):
			var side: float = 1.0 if j % 2 == 0 else -1.0
			var p: Vector2 = a.lerp(b, _rng.randf()) + normal * side * _rng.randf_range(7.5, 18.0)
			_add(KIND_SHRUB, p, 0.7, 1.3, ferns[_rng.randi_range(0, 1)])
	for i in range(450):
		var a: float = TAU * _rng.randf()
		var dir: Vector2 = Vector2(cos(a), sin(a))
		_add(KIND_SHRUB, LAKE_CENTER + dir * _rng.randf_range(LAKE_RADIUS + 28.0, LAKE_RADIUS + 55.0), 0.7, 1.3, ferns[_rng.randi_range(0, 1)])
		if i % 3 == 0:
			_add(KIND_PEBBLE, LAKE_CENTER + dir * _rng.randf_range(LAKE_RADIUS + 25.0, LAKE_RADIUS + 34.0), 0.7, 1.6, stones[_rng.randi_range(0, 1)])
	_ring(KIND_PEBBLE, POOL_CENTER, POOL_RADIUS + 4.0, POOL_RADIUS + 12.0, 80, stones, 0.8, 2.0)


func _scatter_forest_edge() -> void:
	var ferns: Array[Color] = [Color(0.15, 0.40, 0.13), Color(0.24, 0.50, 0.16)]
	_ring(KIND_SHRUB, Vector2(-731.0, -663.0), 10.0, 120.0, 200, ferns, 0.8, 1.4)
	_ring(KIND_SHRUB, Vector2(-900.0, -850.0), 45.0, 140.0, 160, ferns, 0.8, 1.4)
	_ring(KIND_SHRUB, Vector2(-520.0, -520.0), 0.0, 130.0, 160, ferns, 0.7, 1.2)


func _scatter_river_and_coast() -> void:
	var stones: Array[Color] = [Color(0.58, 0.54, 0.47), Color(0.44, 0.42, 0.39), Color(0.67, 0.63, 0.54)]
	for i in range(320):
		var z: float = _rng.randf_range(850.0, 1212.0)
		var side: float = 1.0 if i % 2 == 0 else -1.0
		_add(KIND_PEBBLE, Vector2(_river_x(z) + side * _rng.randf_range(12.5, 17.0), z), 0.6, 1.6, stones[_rng.randi_range(0, 2)])
	for i in range(320):
		var p: Vector2 = Vector2(_rng.randf_range(-1300.0, 900.0), _rng.randf_range(1207.0, 1219.0))
		_add(KIND_PEBBLE, p, 0.6, 1.5, stones[_rng.randi_range(0, 2)])


func _commit(root: Node3D) -> void:
	var meshes: Array[ArrayMesh] = [_grass_mesh(), _flower_mesh(), _shrub_mesh(), _pebble_mesh(), _pot_mesh()]
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.roughness = 0.95
	for key: Vector3i in _cells:
		var list: Array = _cells[key]
		var kind: int = key.z
		var sum_y: float = 0.0
		for item: Array in list:
			var t: Transform3D = item[0]
			sum_y += t.origin.y
		var origin: Vector3 = Vector3((key.x + 0.5) * CELL_SIZE, sum_y / list.size(), (key.y + 0.5) * CELL_SIZE)
		var mm: MultiMesh = MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = meshes[kind]
		mm.instance_count = list.size()
		for i in range(list.size()):
			var entry: Array = list[i]
			var xf: Transform3D = entry[0]
			var color: Color = entry[1]
			xf.origin -= origin
			mm.set_instance_transform(i, xf)
			mm.set_instance_color(i, color)
		var inst: MultiMeshInstance3D = MultiMeshInstance3D.new()
		inst.name = "%s_%d_%d" % [NAMES[kind], key.x, key.y]
		inst.position = origin
		inst.multimesh = mm
		inst.material_override = mat
		inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		inst.visibility_range_end = RANGES[kind]
		root.add_child(inst)


func _begin() -> SurfaceTool:
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	return st


# Segitiga dua sisi dengan normal ke atas (daun/kelopak).
func _leaf_tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, color: Color) -> void:
	for v: Vector3 in [a, b, c, a, c, b]:
		st.set_color(color)
		st.set_normal(Vector3.UP)
		st.add_vertex(v)


# Segitiga benda padat; winding dibuat menghadap keluar dari center.
func _solid_tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, center: Vector3, color: Color) -> void:
	var n: Vector3 = (b - a).cross(c - a).normalized()
	var order: Array[Vector3] = [a, b, c]
	if n.dot((a + b + c) / 3.0 - center) > 0.0:
		order = [a, c, b]
	else:
		n = -n
	for v: Vector3 in order:
		st.set_color(color)
		st.set_normal(n)
		st.add_vertex(v)


# Gumpalan low-poly 12 segitiga.
func _blob(st: SurfaceTool, center: Vector3, radius: Vector3, color: Color) -> void:
	var top: Vector3 = center + Vector3(0.0, radius.y, 0.0)
	var bottom: Vector3 = center - Vector3(0.0, radius.y, 0.0)
	for i in range(6):
		var a: float = TAU * i / 6.0
		var b: float = TAU * (i + 1) / 6.0
		var p: Vector3 = center + Vector3(cos(a) * radius.x, 0.0, sin(a) * radius.z)
		var q: Vector3 = center + Vector3(cos(b) * radius.x, 0.0, sin(b) * radius.z)
		_solid_tri(st, top, p, q, center, color)
		_solid_tri(st, bottom, p, q, center, color * 0.75)


func _grass_mesh() -> ArrayMesh:
	var st: SurfaceTool = _begin()
	for i in range(6):
		var a: float = TAU * i / 6.0
		var dir: Vector3 = Vector3(cos(a), 0.0, sin(a))
		var side: Vector3 = Vector3(-dir.z, 0.0, dir.x) * 0.07
		var base: Vector3 = dir * 0.16
		var tip: Vector3 = dir * 0.42 + Vector3(0.0, 0.42 + 0.1 * float(i % 3), 0.0)
		_leaf_tri(st, base - side, tip, base + side, Color.WHITE)
	return st.commit()


# Kelopak putih diwarnai per instance; tangkai gelap.
func _flower_mesh() -> ArrayMesh:
	var st: SurfaceTool = _begin()
	var stem: Color = Color(0.25, 0.60, 0.20)
	for i in range(4):
		var a: float = TAU * i / 4.0
		var head: Vector3 = Vector3(cos(a) * 0.28, 0.36 + 0.07 * float(i % 3), sin(a) * 0.28)
		var foot: Vector3 = Vector3(head.x * 0.4, 0.0, head.z * 0.4)
		_leaf_tri(st, foot + Vector3(-0.025, 0.0, 0.0), head, foot + Vector3(0.025, 0.0, 0.0), stem)
		for j in range(4):
			var b: float = TAU * j / 4.0
			var left: Vector3 = head + Vector3(cos(b - 0.6), 0.2, sin(b - 0.6)) * 0.12
			var right: Vector3 = head + Vector3(cos(b + 0.6), 0.2, sin(b + 0.6)) * 0.12
			_leaf_tri(st, head, left, right, Color.WHITE)
	return st.commit()


func _shrub_mesh() -> ArrayMesh:
	var st: SurfaceTool = _begin()
	_blob(st, Vector3(0.0, 0.35, 0.0), Vector3(0.65, 0.5, 0.65), Color.WHITE)
	# Pelepah pakis menjulur di sekeliling.
	for i in range(7):
		var a: float = TAU * i / 7.0
		var dir: Vector3 = Vector3(cos(a), 0.0, sin(a))
		var side: Vector3 = Vector3(-dir.z, 0.0, dir.x) * 0.2
		var mid: Vector3 = dir * 0.7 + Vector3(0.0, 0.75, 0.0)
		var tip: Vector3 = dir * 1.4 + Vector3(0.0, 0.3, 0.0)
		_leaf_tri(st, Vector3(0.0, 0.2, 0.0), mid + side, mid - side, Color(0.9, 0.9, 0.9))
		_leaf_tri(st, mid - side, mid + side, tip, Color.WHITE)
	return st.commit()


func _pebble_mesh() -> ArrayMesh:
	var st: SurfaceTool = _begin()
	_blob(st, Vector3(0.0, 0.08, 0.0), Vector3(0.28, 0.14, 0.22), Color.WHITE)
	_blob(st, Vector3(0.45, 0.05, 0.2), Vector3(0.16, 0.09, 0.18), Color(0.85, 0.85, 0.85))
	_blob(st, Vector3(-0.3, 0.04, -0.35), Vector3(0.12, 0.07, 0.11), Color(0.92, 0.92, 0.92))
	return st.commit()


func _pot_mesh() -> ArrayMesh:
	var st: SurfaceTool = _begin()
	var clay: Color = Color(0.67, 0.33, 0.19)
	var center: Vector3 = Vector3(0.0, 0.25, 0.0)
	for i in range(8):
		var a: float = TAU * i / 8.0
		var b: float = TAU * (i + 1) / 8.0
		var p0: Vector3 = Vector3(cos(a) * 0.24, 0.0, sin(a) * 0.24)
		var p1: Vector3 = Vector3(cos(b) * 0.24, 0.0, sin(b) * 0.24)
		var q0: Vector3 = Vector3(cos(a) * 0.36, 0.5, sin(a) * 0.36)
		var q1: Vector3 = Vector3(cos(b) * 0.36, 0.5, sin(b) * 0.36)
		_solid_tri(st, p0, p1, q1, center, clay)
		_solid_tri(st, p0, q1, q0, center, clay)
	_blob(st, Vector3(0.0, 0.66, 0.0), Vector3(0.38, 0.28, 0.38), Color(0.22, 0.50, 0.17))
	return st.commit()
