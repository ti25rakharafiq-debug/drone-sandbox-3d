class_name DesertZoneBuilder
extends RefCounted
# Kaktus, batu merah, tenda, dan target latihan untuk zona gurun.

const TerrainB := preload("res://scripts/world/terrain_chunk_builder.gd")
const CACTUS_COUNT: int = 140
const ROCK_COUNT: int = 110
const CELL_SIZE: float = 140.0
const CACTUS_RANGE: float = 520.0
const CACTUS_MARGIN: float = 30.0
const ROCK_RANGE: float = 420.0
const ROCK_MARGIN: float = 25.0

var _mats: Dictionary = {}


func build(world_seed: int, terrain: TerrainB) -> Node3D:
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
	_build_camp(root, solids, world_seed, terrain)
	return root


func _mat(color: Color) -> StandardMaterial3D:
	var key: String = color.to_html()
	if not _mats.has(key):
		var m: StandardMaterial3D = StandardMaterial3D.new()
		m.albedo_color = color
		m.roughness = 0.9
		_mats[key] = m
	return _mats[key]


func _random_spot(rng: RandomNumberGenerator) -> Vector2:
	var r: Rect2 = TerrainB.DESERT_RECT.grow(-12.0)
	for attempt in range(30):
		var p: Vector2 = Vector2(rng.randf_range(r.position.x, r.end.x), rng.randf_range(r.position.y, r.end.y))
		if p.distance_to(TerrainB.DESERT_CAMP) > 70.0:
			return p
	return r.position


func _cell_of(pos: Vector3) -> Vector2i:
	var origin: Vector2 = TerrainB.DESERT_RECT.position
	return Vector2i(floori((pos.x - origin.x) / CELL_SIZE), floori((pos.z - origin.y) / CELL_SIZE))


func _set_range(node: GeometryInstance3D, distance: float, margin: float) -> void:
	node.visibility_range_end = distance
	node.visibility_range_end_margin = margin


# Satu MultiMesh per petak. Node diletakkan di pusat petak agar jarak dan culling akurat.
func _multimesh(parent: Node3D, mesh: Mesh, xforms: Array, cell: Vector2i, distance: float, margin: float, shadow: bool) -> void:
	var origin: Vector2 = TerrainB.DESERT_RECT.position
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
	_set_range(node, distance, margin)
	if not shadow:
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(node)


func _collider(body: StaticBody3D, shape: Shape3D, pos: Vector3) -> void:
	var col: CollisionShape3D = CollisionShape3D.new()
	col.shape = shape
	col.position = pos
	body.add_child(col)


func _cactus_mesh() -> ArrayMesh:
	var st: SurfaceTool = SurfaceTool.new()
	var trunk: CylinderMesh = CylinderMesh.new()
	trunk.top_radius = 0.45
	trunk.bottom_radius = 0.5
	trunk.height = 5.0
	trunk.radial_segments = 7
	st.append_from(trunk, 0, Transform3D(Basis(), Vector3(0.0, 2.5, 0.0)))
	var arm: BoxMesh = BoxMesh.new()
	arm.size = Vector3(1.2, 0.45, 0.45)
	var tip: BoxMesh = BoxMesh.new()
	tip.size = Vector3(0.45, 1.6, 0.45)
	for side: float in [-1.0, 1.0]:
		var y: float = 2.4 if side < 0.0 else 3.1
		st.append_from(arm, 0, Transform3D(Basis(), Vector3(side * 0.8, y, 0.0)))
		st.append_from(tip, 0, Transform3D(Basis(), Vector3(side * 1.3, y + 0.8, 0.0)))
	var mesh: ArrayMesh = st.commit()
	mesh.surface_set_material(0, _mat(Color(0.20, 0.45, 0.22)))
	return mesh


func _build_cacti(root: Node3D, solids: StaticBody3D, rng: RandomNumberGenerator, world_seed: int, terrain: TerrainB) -> void:
	var cells: Dictionary = {}
	var shape: CylinderShape3D = CylinderShape3D.new()
	shape.radius = 0.5
	shape.height = 5.0
	for i in range(CACTUS_COUNT):
		var p: Vector2 = _random_spot(rng)
		var s: float = rng.randf_range(0.8, 1.6)
		var pos: Vector3 = Vector3(p.x, terrain.sample_height(p.x, p.y, world_seed) - 0.2, p.y)
		var cell: Vector2i = _cell_of(pos)
		if not cells.has(cell):
			cells[cell] = []
		cells[cell].append(Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(s, s, s)), pos))
		_collider(solids, shape, pos + Vector3(0.0, 2.5, 0.0))
	var mesh: ArrayMesh = _cactus_mesh()
	for cell: Vector2i in cells:
		_multimesh(root, mesh, cells[cell], cell, CACTUS_RANGE, CACTUS_MARGIN, true)


func _build_rocks(root: Node3D, solids: StaticBody3D, rng: RandomNumberGenerator, world_seed: int, terrain: TerrainB) -> void:
	var big: Dictionary = {}
	var small: Dictionary = {}
	for i in range(ROCK_COUNT):
		var p: Vector2 = _random_spot(rng)
		var s: Vector3 = Vector3(rng.randf_range(1.0, 4.0), rng.randf_range(0.8, 5.0), rng.randf_range(1.0, 4.0))
		var pos: Vector3 = Vector3(p.x, terrain.sample_height(p.x, p.y, world_seed), p.y)
		var group: Dictionary = big if s.y > 2.5 else small
		var cell: Vector2i = _cell_of(pos)
		if not group.has(cell):
			group[cell] = []
		group[cell].append(Transform3D(Basis(Vector3.UP, rng.randf() * TAU) * Basis.from_scale(s), pos))
		if s.y > 2.5:
			var shape: SphereShape3D = SphereShape3D.new()
			shape.radius = minf(s.x, s.z) * 0.8
			_collider(solids, shape, pos)
	var mesh: SphereMesh = SphereMesh.new()
	mesh.radius = 1.0
	mesh.height = 2.0
	mesh.radial_segments = 6
	mesh.rings = 3
	mesh.material = _mat(Color(0.66, 0.27, 0.15))
	for cell: Vector2i in big:
		_multimesh(root, mesh, big[cell], cell, ROCK_RANGE, ROCK_MARGIN, true)
	for cell: Vector2i in small:
		_multimesh(root, mesh, small[cell], cell, ROCK_RANGE, ROCK_MARGIN, false)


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


func _build_camp(root: Node3D, solids: StaticBody3D, world_seed: int, terrain: TerrainB) -> void:
	var c: Vector2 = TerrainB.DESERT_CAMP
	var y: float = terrain.sample_height(c.x, c.y, world_seed)
	for ox: float in [-24.0, 0.0, 24.0]:
		var tent: PrismMesh = PrismMesh.new()
		tent.size = Vector3(10.0, 4.5, 12.0)
		var tent_node: MeshInstance3D = _solid_mesh(root, solids, tent, Vector3(c.x + ox, y + 2.25, c.y - 18.0), Vector3(8.0, 4.5, 12.0), Color(0.50, 0.47, 0.30))
		_set_range(tent_node, CACTUS_RANGE, CACTUS_MARGIN)
	for i in range(5):
		var x: float = c.x - 24.0 + i * 12.0
		var post: BoxMesh = BoxMesh.new()
		post.size = Vector3(0.3, 2.0, 0.3)
		var post_node: MeshInstance3D = _solid_mesh(root, solids, post, Vector3(x, y + 1.0, c.y + 12.0), post.size, Color(0.35, 0.22, 0.12))
		_set_range(post_node, ROCK_RANGE, ROCK_MARGIN)
		var rings: Array[Color] = [Color(0.95, 0.95, 0.95), Color(0.85, 0.08, 0.05), Color(1.0, 0.85, 0.1)]
		for r in range(3):
			var board: BoxMesh = BoxMesh.new()
			var w: float = 3.0 - r * 1.0
			board.size = Vector3(w, w, 0.2 + r * 0.04)
			var board_node: MeshInstance3D = _solid_mesh(root, solids, board, Vector3(x, y + 3.4, c.y + 12.0), board.size, rings[r])
			board_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_set_range(board_node, ROCK_RANGE, ROCK_MARGIN)
