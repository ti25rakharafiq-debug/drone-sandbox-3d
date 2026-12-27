class_name DesertZoneBuilder
extends RefCounted
# Gurun: pita sabana kering, kaktus, batu merah, mesa, lengkungan, camp, dan jalan tanah.

const TerrainB := preload("res://scripts/world/terrain_chunk_builder.gd")
const TERRAIN_PATH: String = "res://scripts/world/terrain_chunk_builder.gd"
const LAYOUT_PATH: String = "res://scripts/world/biome_layout.gd"
const CACTUS_COUNT: int = 140
const ROCK_COUNT: int = 110
const GRASS_COUNT: int = 900
const SCRUB_COUNT: int = 260
const ACACIA_COUNT: int = 90
const CELL_SIZE: float = 160.0
const CACTUS_RANGE: float = 520.0
const CACTUS_MARGIN: float = 30.0
const ROCK_RANGE: float = 420.0
const ROCK_MARGIN: float = 25.0
const GRASS_RANGE: float = 220.0
const LANDMARK_RANGE: float = 900.0

var _mats: Dictionary = {}
var _layout: Script = null
var _vmat: StandardMaterial3D = null
var _rect: Rect2 = TerrainB.DESERT_RECT
var _camp: Vector2 = TerrainB.DESERT_CAMP
var _road_end: Vector2 = Vector2.ZERO
var _half: float = 1024.0


func build(world_seed: int, terrain: TerrainB) -> Node3D:
	_read_layout()
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = world_seed + 303
	var root: Node3D = Node3D.new()
	root.name = "Desert"
	var solids: StaticBody3D = StaticBody3D.new()
	solids.name = "DesertColliders"
	solids.collision_layer = 1
	solids.collision_mask = 0
	root.add_child(solids)
	_build_cacti(root, solids, rng, world_seed, terrain)
	_build_rocks(root, solids, rng, world_seed, terrain)
	_build_savanna(root, solids, rng, world_seed, terrain)
	_build_landmarks(root, solids, world_seed, terrain)
	_build_camp(root, solids, world_seed, terrain)
	_build_road(root, world_seed, terrain)
	return root


func _read_layout() -> void:
	var terrain_script: Script = load(TERRAIN_PATH) as Script
	_half = float(terrain_script.get_script_constant_map().get("WORLD_HALF", 1024.0))
	var edge: float = 268.0
	if ResourceLoader.exists(LAYOUT_PATH):
		_layout = load(LAYOUT_PATH) as Script
	if _layout != null:
		var consts: Dictionary = _layout.get_script_constant_map()
		_rect = consts.get("DESERT_RECT", _rect)
		_camp = consts.get("DESERT_CAMP", _camp)
		edge = maxf(float(consts.get("SUBURB_RADIUS", 268.0)) * 0.6, 268.0)
	_road_end = Vector2(clampf(_camp.x, -edge, edge), clampf(_camp.y, -edge, edge))


func _mat(color: Color) -> StandardMaterial3D:
	var key: String = color.to_html()
	if not _mats.has(key):
		var m: StandardMaterial3D = StandardMaterial3D.new()
		m.albedo_color = color
		m.roughness = 0.9
		_mats[key] = m
	return _mats[key]


func _vertex_mat() -> StandardMaterial3D:
	if _vmat == null:
		_vmat = StandardMaterial3D.new()
		_vmat.vertex_color_use_as_albedo = true
		_vmat.vertex_color_is_srgb = true
		_vmat.roughness = 0.95
		_vmat.cull_mode = BaseMaterial3D.CULL_DISABLED
	return _vmat


func _road_distance(p: Vector2) -> float:
	return p.distance_to(Geometry2D.get_closest_point_to_segment(p, _camp, _road_end))


func _random_spot(rng: RandomNumberGenerator) -> Vector2:
	var r: Rect2 = _rect.grow(-12.0)
	for attempt in range(30):
		var p: Vector2 = Vector2(rng.randf_range(r.position.x, r.end.x), rng.randf_range(r.position.y, r.end.y))
		if p.distance_to(_camp) > 70.0 and _road_distance(p) > 10.0 and absf(p.x) < _half and absf(p.y) < _half:
			return p
	return r.position


# Titik di pita transisi di luar gurun; makin jauh makin jarang. Vector2.INF bila gagal.
func _band_spot(rng: RandomNumberGenerator, width: float) -> Vector2:
	var r: Rect2 = _rect.grow(width)
	for attempt in range(30):
		var p: Vector2 = Vector2(rng.randf_range(r.position.x, r.end.x), rng.randf_range(r.position.y, r.end.y))
		var dx: float = maxf(maxf(_rect.position.x - p.x, p.x - _rect.end.x), 0.0)
		var dz: float = maxf(maxf(_rect.position.y - p.y, p.y - _rect.end.y), 0.0)
		var d: float = Vector2(dx, dz).length()
		var inside: float = minf(minf(p.x - _rect.position.x, _rect.end.x - p.x), minf(p.y - _rect.position.y, _rect.end.y - p.y))
		if inside > 45.0 or rng.randf() < d / width:
			continue
		if absf(p.x) > _half - 8.0 or absf(p.y) > _half - 8.0:
			continue
		if maxf(absf(p.x), absf(p.y)) < 300.0 or p.distance_to(_camp) < 75.0 or _road_distance(p) < 10.0:
			continue
		if _layout != null:
			var consts: Dictionary = _layout.get_script_constant_map()
			var mil: Rect2 = consts.get("MILITARY_RECT", Rect2(300.0, 160.0, 360.0, 360.0))
			if mil.grow(30.0).has_point(p):
				continue
		return p
	return Vector2.INF


func _cell_of(pos: Vector3) -> Vector2i:
	var origin: Vector2 = _rect.position
	return Vector2i(floori((pos.x - origin.x) / CELL_SIZE), floori((pos.z - origin.y) / CELL_SIZE))


func _set_range(node: GeometryInstance3D, distance: float, margin: float) -> void:
	node.visibility_range_end = distance
	node.visibility_range_end_margin = margin


func _group_add(group: Dictionary, xform: Transform3D) -> void:
	var cell: Vector2i = _cell_of(xform.origin)
	if not group.has(cell):
		group[cell] = []
	group[cell].append(xform)


# Satu MultiMesh per petak. Node diletakkan di pusat petak agar jarak dan culling akurat.
func _multimesh(parent: Node3D, mesh: Mesh, xforms: Array, cell: Vector2i, distance: float, margin: float, shadow: bool) -> void:
	var origin: Vector2 = _rect.position
	var center: Vector3 = Vector3(origin.x + (cell.x + 0.5) * CELL_SIZE, 0.0, origin.y + (cell.y + 0.5) * CELL_SIZE)
	var mm: MultiMesh = MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = xforms.size()
	for i in range(xforms.size()):
		var xform: Transform3D = xforms[i]
		xform.origin -= center
		mm.set_instance_transform(i, xform)
	var node: MultiMeshInstance3D = MultiMeshInstance3D.new()
	node.multimesh = mm
	node.position = center
	_set_range(node, distance + CELL_SIZE * 0.5, margin)
	if not shadow:
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(node)


func _emit(parent: Node3D, mesh: Mesh, group: Dictionary, distance: float, margin: float, shadow: bool) -> void:
	for cell: Vector2i in group:
		_multimesh(parent, mesh, group[cell], cell, distance, margin, shadow)


func _collider(body: StaticBody3D, shape: Shape3D, pos: Vector3) -> void:
	var col: CollisionShape3D = CollisionShape3D.new()
	col.shape = shape
	col.position = pos
	body.add_child(col)


func _cyl(bottom: float, top: float, height: float, segments: int) -> CylinderMesh:
	var mesh: CylinderMesh = CylinderMesh.new()
	mesh.bottom_radius = bottom
	mesh.top_radius = top
	mesh.height = height
	mesh.radial_segments = segments
	mesh.rings = 1
	return mesh


func _ball(segments: int, rings: int) -> SphereMesh:
	var mesh: SphereMesh = SphereMesh.new()
	mesh.radius = 1.0
	mesh.height = 2.0
	mesh.radial_segments = segments
	mesh.rings = rings
	return mesh


func _at(pos: Vector3, scl: Vector3 = Vector3.ONE, yaw: float = 0.0, tilt: float = 0.0) -> Transform3D:
	return Transform3D(Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, tilt) * Basis.from_scale(scl), pos)


func _compose(parts: Array) -> ArrayMesh:
	var verts: PackedVector3Array = PackedVector3Array()
	var normals: PackedVector3Array = PackedVector3Array()
	var colors: PackedColorArray = PackedColorArray()
	var indices: PackedInt32Array = PackedInt32Array()
	for part: Array in parts:
		var prim: PrimitiveMesh = part[0]
		var xf: Transform3D = part[1]
		var color: Color = part[2]
		var arrays: Array = prim.get_mesh_arrays()
		var pv: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var pn: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var pi: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var base: int = verts.size()
		var nb: Basis = xf.basis.inverse().transposed()
		for i in range(pv.size()):
			verts.append(xf * pv[i])
			normals.append((nb * pn[i]).normalized())
			colors.append(color)
		for i in range(pi.size()):
			indices.append(base + pi[i])
	var out: Array = []
	out.resize(Mesh.ARRAY_MAX)
	out[Mesh.ARRAY_VERTEX] = verts
	out[Mesh.ARRAY_NORMAL] = normals
	out[Mesh.ARRAY_COLOR] = colors
	out[Mesh.ARRAY_INDEX] = indices
	var mesh: ArrayMesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, out)
	mesh.surface_set_material(0, _vertex_mat())
	return mesh


func _cactus_mesh() -> ArrayMesh:
	var green: Color = Color(0.20, 0.45, 0.22)
	var arm: BoxMesh = BoxMesh.new()
	arm.size = Vector3(1.2, 0.45, 0.45)
	var tip: BoxMesh = BoxMesh.new()
	tip.size = Vector3(0.45, 1.6, 0.45)
	var parts: Array = [[_cyl(0.5, 0.45, 5.0, 7), _at(Vector3(0.0, 2.5, 0.0)), green]]
	for side: float in [-1.0, 1.0]:
		var y: float = 2.4 if side < 0.0 else 3.1
		parts.append([arm, _at(Vector3(side * 0.8, y, 0.0)), green])
		parts.append([tip, _at(Vector3(side * 1.3, y + 0.8, 0.0)), green])
	return _compose(parts)


func _grass_mesh() -> ArrayMesh:
	var parts: Array = []
	for i in range(5):
		var a: float = TAU * i / 5.0
		var pos: Vector3 = Vector3(cos(a) * 0.25, 0.45, sin(a) * 0.25)
		parts.append([_cyl(0.09, 0.0, 1.0, 3), _at(pos, Vector3.ONE, -a, 0.3), Color(0.72, 0.62, 0.30)])
	return _compose(parts)


func _scrub_mesh() -> ArrayMesh:
	return _compose([
		[_ball(5, 3), _at(Vector3(0.0, 0.5, 0.0), Vector3(1.0, 0.7, 1.0)), Color(0.45, 0.44, 0.22)],
		[_ball(5, 3), _at(Vector3(0.7, 0.35, 0.3), Vector3(0.65, 0.5, 0.65)), Color(0.55, 0.48, 0.25)]
	])


func _acacia_mesh() -> ArrayMesh:
	var bark: Color = Color(0.34, 0.24, 0.15)
	return _compose([
		[_cyl(0.4, 0.28, 3.8, 6), _at(Vector3(0.0, 1.9, 0.0)), bark],
		[_cyl(0.22, 0.14, 2.8, 5), _at(Vector3(0.0, 4.5, 0.8), Vector3.ONE, 0.0, 0.65), bark],
		[_cyl(0.22, 0.14, 2.8, 5), _at(Vector3(0.0, 4.5, -0.8), Vector3.ONE, PI, 0.65), bark],
		[_ball(8, 3), _at(Vector3(0.0, 6.0, 1.3), Vector3(3.4, 0.7, 3.4)), Color(0.36, 0.43, 0.17)],
		[_ball(7, 3), _at(Vector3(0.0, 6.6, -1.5), Vector3(2.7, 0.6, 2.7)), Color(0.42, 0.47, 0.20)]
	])


func _area_factor() -> float:
	return clampf(_rect.get_area() / (460.0 * 460.0), 1.0, 2.6)


func _build_cacti(root: Node3D, solids: StaticBody3D, rng: RandomNumberGenerator, world_seed: int, terrain: TerrainB) -> void:
	var cells: Dictionary = {}
	var shape: CylinderShape3D = CylinderShape3D.new()
	shape.radius = 0.5
	shape.height = 5.0
	for i in range(int(CACTUS_COUNT * _area_factor())):
		var p: Vector2 = _random_spot(rng)
		var s: float = rng.randf_range(0.8, 1.6)
		var pos: Vector3 = Vector3(p.x, terrain.sample_height(p.x, p.y, world_seed) - 0.2, p.y)
		_group_add(cells, Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(s, s, s)), pos))
		_collider(solids, shape, pos + Vector3(0.0, 2.5, 0.0))
	_emit(root, _cactus_mesh(), cells, CACTUS_RANGE, CACTUS_MARGIN, true)


func _build_rocks(root: Node3D, solids: StaticBody3D, rng: RandomNumberGenerator, world_seed: int, terrain: TerrainB) -> void:
	var big: Dictionary = {}
	var small: Dictionary = {}
	for i in range(int(ROCK_COUNT * _area_factor())):
		var p: Vector2 = _random_spot(rng)
		var s: Vector3 = Vector3(rng.randf_range(1.0, 4.0), rng.randf_range(0.8, 5.0), rng.randf_range(1.0, 4.0))
		var pos: Vector3 = Vector3(p.x, terrain.sample_height(p.x, p.y, world_seed), p.y)
		var group: Dictionary = big if s.y > 2.5 else small
		_group_add(group, Transform3D(Basis(Vector3.UP, rng.randf() * TAU) * Basis.from_scale(s), pos))
		if s.y > 2.5:
			var shape: SphereShape3D = SphereShape3D.new()
			shape.radius = minf(s.x, s.z) * 0.8
			_collider(solids, shape, pos)
	var mesh: ArrayMesh = _compose([[_ball(6, 3), _at(Vector3.ZERO), Color(0.66, 0.29, 0.16)]])
	_emit(root, mesh, big, ROCK_RANGE, ROCK_MARGIN, true)
	_emit(root, mesh, small, ROCK_RANGE, ROCK_MARGIN, false)


func _build_savanna(root: Node3D, solids: StaticBody3D, rng: RandomNumberGenerator, world_seed: int, terrain: TerrainB) -> void:
	var width: float = 180.0 * maxf(_half / 1024.0, 1.0)
	var factor: float = _area_factor()
	var grass: Dictionary = {}
	var scrub: Dictionary = {}
	var acacia: Dictionary = {}
	var stones: Dictionary = {}
	var trunk: CylinderShape3D = CylinderShape3D.new()
	trunk.radius = 0.45
	trunk.height = 5.0
	for i in range(int(GRASS_COUNT * factor)):
		var p: Vector2 = _band_spot(rng, width)
		if p == Vector2.INF:
			continue
		var h: float = terrain.sample_height(p.x, p.y, world_seed)
		if h < 1.2 or h > 60.0:
			continue
		var s: float = rng.randf_range(0.7, 1.5)
		_group_add(grass, _at(Vector3(p.x, h - 0.05, p.y), Vector3.ONE * s, rng.randf() * TAU))
	for i in range(int(SCRUB_COUNT * factor)):
		var p: Vector2 = _band_spot(rng, width)
		if p == Vector2.INF:
			continue
		var h: float = terrain.sample_height(p.x, p.y, world_seed)
		if h < 1.2 or h > 60.0:
			continue
		var s: float = rng.randf_range(0.6, 1.4)
		_group_add(scrub, _at(Vector3(p.x, h - 0.1, p.y), Vector3.ONE * s, rng.randf() * TAU))
		if i % 3 == 0:
			var q: float = rng.randf_range(0.3, 1.1)
			_group_add(stones, _at(Vector3(p.x + 2.5, terrain.sample_height(p.x + 2.5, p.y, world_seed), p.y), Vector3(q, q * 0.6, q), rng.randf() * TAU))
	for i in range(int(ACACIA_COUNT * factor)):
		var p: Vector2 = _band_spot(rng, width)
		if p == Vector2.INF:
			continue
		var h: float = terrain.sample_height(p.x, p.y, world_seed)
		if h < 1.2 or h > 60.0 or terrain.sample_normal(p.x, p.y, world_seed).y < 0.8:
			continue
		var s: float = rng.randf_range(0.8, 1.3)
		var pos: Vector3 = Vector3(p.x, h - 0.2, p.y)
		_group_add(acacia, _at(pos, Vector3.ONE * s, rng.randf() * TAU))
		_collider(solids, trunk, pos + Vector3(0.0, 2.5, 0.0))
	_emit(root, _grass_mesh(), grass, GRASS_RANGE, ROCK_MARGIN, false)
	_emit(root, _scrub_mesh(), scrub, GRASS_RANGE + 60.0, ROCK_MARGIN, false)
	_emit(root, _acacia_mesh(), acacia, CACTUS_RANGE, CACTUS_MARGIN, true)
	var stone: ArrayMesh = _compose([[_ball(5, 3), _at(Vector3.ZERO), Color(0.60, 0.33, 0.20)]])
	_emit(root, stone, stones, GRASS_RANGE, ROCK_MARGIN, false)


func _solid_mesh(root: Node3D, solids: StaticBody3D, mesh: PrimitiveMesh, pos: Vector3, box: Vector3, color: Color) -> MeshInstance3D:
	mesh.material = _mat(color)
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	root.add_child(mi)
	var shape: BoxShape3D = BoxShape3D.new()
	shape.size = box
	_collider(solids, shape, pos)
	return mi


func _block(root: Node3D, solids: StaticBody3D, pos: Vector3, size: Vector3, color: Color, distance: float) -> MeshInstance3D:
	var mesh: BoxMesh = BoxMesh.new()
	mesh.size = size
	var node: MeshInstance3D = _solid_mesh(root, solids, mesh, pos, size, color)
	_set_range(node, distance, ROCK_MARGIN)
	return node


# Mesa bertingkat dan lengkungan batu pada posisi relatif tetap di dalam gurun.
func _build_landmarks(root: Node3D, solids: StaticBody3D, world_seed: int, terrain: TerrainB) -> void:
	var red: Color = Color(0.62, 0.30, 0.17)
	var band: Color = Color(0.72, 0.42, 0.23)
	for uv: Vector2 in [Vector2(0.15, 0.18), Vector2(0.82, 0.72), Vector2(0.2, 0.8)]:
		var p: Vector2 = _rect.position + _rect.size * uv
		if p.distance_to(_camp) < 100.0 or _road_distance(p) < 40.0 or absf(p.x) > _half - 30.0 or absf(p.y) > _half - 30.0:
			continue
		var y: float = terrain.sample_height(p.x, p.y, world_seed) - 4.0
		var widths: Array[float] = [34.0, 26.0, 20.0]
		var level: float = y
		for i in range(3):
			var size: Vector3 = Vector3(widths[i], 9.0, widths[i] * 0.75)
			_block(root, solids, Vector3(p.x, level + 4.5, p.y), size, red if i % 2 == 0 else band, LANDMARK_RANGE)
			level += 9.0
	for uv: Vector2 in [Vector2(0.72, 0.2), Vector2(0.42, 0.62)]:
		var p: Vector2 = _rect.position + _rect.size * uv
		if p.distance_to(_camp) < 90.0 or _road_distance(p) < 30.0 or absf(p.x) > _half - 20.0 or absf(p.y) > _half - 20.0:
			continue
		var y: float = terrain.sample_height(p.x, p.y, world_seed) - 3.0
		# Celah 16 m, bisa diterbangi drone.
		for side: float in [-11.0, 11.0]:
			_block(root, solids, Vector3(p.x + side, y + 9.0, p.y), Vector3(6.0, 18.0, 7.0), red, LANDMARK_RANGE)
		_block(root, solids, Vector3(p.x, y + 20.0, p.y), Vector3(30.0, 4.5, 7.5), band, LANDMARK_RANGE)


func _build_camp(root: Node3D, solids: StaticBody3D, world_seed: int, terrain: TerrainB) -> void:
	var c: Vector2 = _camp
	var y: float = terrain.sample_height(c.x, c.y, world_seed)
	var spots: Array[Vector2] = [Vector2(-24, -18), Vector2(0, -18), Vector2(24, -18), Vector2(-30, -2), Vector2(30, -2)]
	for o: Vector2 in spots:
		var tent: PrismMesh = PrismMesh.new()
		tent.size = Vector3(10.0, 4.5, 12.0)
		var tent_node: MeshInstance3D = _solid_mesh(root, solids, tent, Vector3(c.x + o.x, y + 2.25, c.y + o.y), Vector3(8.0, 4.5, 12.0), Color(0.50, 0.47, 0.30))
		_set_range(tent_node, CACTUS_RANGE, CACTUS_MARGIN)
	# Menara komunikasi
	var steel: Color = Color(0.45, 0.46, 0.48)
	var mast: Vector3 = Vector3(c.x + 34.0, y, c.y - 32.0)
	_block(root, solids, mast + Vector3(0.0, 14.0, 0.0), Vector3(1.0, 28.0, 1.0), steel, LANDMARK_RANGE)
	for h: float in [16.0, 22.0, 27.0]:
		_block(root, solids, mast + Vector3(0.0, h, 0.0), Vector3(6.0, 0.3, 0.3), steel, CACTUS_RANGE)
	_block(root, solids, mast + Vector3(0.0, 28.6, 0.0), Vector3(1.2, 1.2, 1.2), Color(0.85, 0.12, 0.08), CACTUS_RANGE)
	_block(root, solids, mast + Vector3(-7.0, 1.5, 0.0), Vector3(6.0, 3.0, 5.0), Color(0.42, 0.40, 0.30), CACTUS_RANGE)
	# Peti dan drum persediaan
	for i in range(6):
		var pos: Vector3 = Vector3(c.x - 36.0 + (i % 3) * 2.4, y + 1.0 + floorf(i / 3.0) * 2.0, c.y - 30.0)
		_block(root, solids, pos, Vector3(2.0, 2.0, 2.0), Color(0.48, 0.34, 0.18), ROCK_RANGE)
	for i in range(4):
		var drum: CylinderMesh = _cyl(0.8, 0.8, 2.2, 8)
		var node: MeshInstance3D = _solid_mesh(root, solids, drum, Vector3(c.x + 18.0 + i * 2.0, y + 1.1, c.y - 32.0), Vector3(1.6, 2.2, 1.6), Color(0.28, 0.34, 0.22))
		_set_range(node, ROCK_RANGE, ROCK_MARGIN)
	# Lapangan target
	for i in range(5):
		var x: float = c.x - 24.0 + i * 12.0
		var post: BoxMesh = BoxMesh.new()
		post.size = Vector3(0.3, 2.0, 0.3)
		var post_node: MeshInstance3D = _solid_mesh(root, solids, post, Vector3(x, y + 1.0, c.y + 12.0), post.size, Color(0.35, 0.22, 0.12))
		_set_range(post_node, ROCK_RANGE, ROCK_MARGIN)
		post_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var rings: Array[Color] = [Color(0.95, 0.95, 0.95), Color(0.85, 0.08, 0.05), Color(1.0, 0.85, 0.1)]
		for r in range(3):
			var board: BoxMesh = BoxMesh.new()
			var w: float = 3.0 - r * 1.0
			board.size = Vector3(w, w, 0.2 + r * 0.04)
			var board_node: MeshInstance3D = _solid_mesh(root, solids, board, Vector3(x, y + 3.4, c.y + 12.0), board.size, rings[r])
			board_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_set_range(board_node, ROCK_RANGE, ROCK_MARGIN)


# Jalan tanah dari tepi kota ke camp, mengikuti bukit pasir.
func _build_road(root: Node3D, world_seed: int, terrain: TerrainB) -> void:
	var dir: Vector2 = (_road_end - _camp).normalized()
	var from: Vector2 = _camp + dir * 45.0
	var length: float = from.distance_to(_road_end)
	if length < 8.0:
		return
	var steps: int = ceili(length / 4.0)
	var side: Vector2 = Vector2(-dir.y, dir.x) * 4.0
	var mat: StandardMaterial3D = _mat(Color(0.52, 0.37, 0.22)).duplicate()
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var i: int = 0
	while i < steps:
		var last: int = mini(i + 30, steps)
		var st: SurfaceTool = SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		st.set_normal(Vector3.UP)
		for k in range(i, last):
			var p0: Vector2 = from.lerp(_road_end, float(k) / steps)
			var p1: Vector2 = from.lerp(_road_end, float(k + 1) / steps)
			var v: Array[Vector3] = []
			for q: Vector2 in [p0 + side, p0 - side, p1 + side, p1 - side]:
				v.append(Vector3(q.x, maxf(terrain.sample_height(q.x, q.y, world_seed), 0.3) + 0.22, q.y))
			for n: int in [0, 1, 2, 1, 3, 2]:
				st.add_vertex(v[n])
		var mi: MeshInstance3D = MeshInstance3D.new()
		mi.name = "DirtRoad_%d" % i
		mi.mesh = st.commit()
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(mi)
		i = last
