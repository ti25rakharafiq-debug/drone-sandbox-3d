class_name RiceFieldsBuilder
extends RefCounted
## Persawahan v3.0: 10 klaster petak 12x12 m, pematang, irigasi, dan saung bambu.
## Tidak mengubah terrain; hanya menempel di atas permukaannya.

const V609 := preload("res://scripts/visuals/v6_09_landmarks.gd")
# v6_09-patched
const TILE: float = 12.0
const GROUND_Y: float = 2.0
const SKIRT: float = 3.5
const SOIL_LIFT: float = 0.08
const BUND_WIDTH: float = 0.9
const BUND_RISE: float = 0.34
const LAND_RANGE: float = 185.0
const CLUMP_RANGE: float = 95.0
const SAUNG_RANGE: float = 95.0

const PHASE_PLOW: int = 0
const PHASE_SEEDLING: int = 1
const PHASE_LUSH: int = 2
const PHASE_HARVEST: int = 3

const CLUSTERS: Array[Dictionary] = [
	{"pos": Vector2(-360.0, -640.0), "grid": Vector2i(4, 4), "yaw": 0.12},
	{"pos": Vector2(180.0, -680.0), "grid": Vector2i(3, 4), "yaw": -0.08},
	{"pos": Vector2(430.0, -660.0), "grid": Vector2i(2, 4), "yaw": 0.25},
	{"pos": Vector2(560.0, -120.0), "grid": Vector2i(4, 4), "yaw": 0.05},
	{"pos": Vector2(680.0, 60.0), "grid": Vector2i(2, 2), "yaw": -0.15},
	{"pos": Vector2(-240.0, 820.0), "grid": Vector2i(4, 4), "yaw": 0.08},
	{"pos": Vector2(220.0, 920.0), "grid": Vector2i(3, 4), "yaw": -0.10},
	{"pos": Vector2(-40.0, 1020.0), "grid": Vector2i(2, 4), "yaw": 0.04},
	{"pos": Vector2(-720.0, -160.0), "grid": Vector2i(3, 4), "yaw": 0.18},
	{"pos": Vector2(-600.0, 100.0), "grid": Vector2i(2, 2), "yaw": -0.12}
]

var _terrain: Object = null
var _world_seed: int = 20261226
var _box: BoxMesh = null
var _matte: StandardMaterial3D = null
var _water: StandardMaterial3D = null
var _leaf: StandardMaterial3D = null
var _clumps: Array[ArrayMesh] = []
var _saung: ArrayMesh = null


func build(world_seed: int, terrain: Object) -> Node3D:
	_terrain = terrain
	_world_seed = world_seed
	_prepare_resources()
	var root: Node3D = Node3D.new()
	root.name = "RiceFields"
	var solids: StaticBody3D = StaticBody3D.new()
	solids.name = "SaungBodies"
	solids.collision_layer = 1
	solids.collision_mask = 0
	root.add_child(solids)
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	for i in range(CLUSTERS.size()):
		rng.seed = hash("rice_%d_%d" % [world_seed, i])
		_build_cluster(root, solids, i, rng)
	return root


func _prepare_resources() -> void:
	_box = BoxMesh.new()
	_box.size = Vector3.ONE
	_matte = V609.surface_mat("concrete", 0.95, 0.5, false)
	_water = _material(0.08, 0.35)
	_leaf = _material(0.9, 0.0)
	_clumps = [_clump_mesh(0.34, 0.11), _clump_mesh(0.72, 0.20), _clump_mesh(0.82, 0.24)]
	_saung = _saung_mesh()


func _material(roughness: float, metallic: float) -> StandardMaterial3D:
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.roughness = roughness
	mat.metallic = metallic
	return mat


func _height(x: float, z: float) -> float:
	if _terrain != null and _terrain.has_method("sample_height"):
		var h: Variant = _terrain.call("sample_height", x, z, _world_seed)
		return float(h)
	return GROUND_Y


func _on_road(p: Vector2) -> bool:
	var info: Dictionary = BiomeLayout.get_road_info(p.x, p.y)
	var factor: float = float(info.get("factor", 0.0))
	return factor > 0.08


func _to_world(center: Vector2, basis: Basis, lx: float, lz: float) -> Vector2:
	var r: Vector3 = basis * Vector3(lx, 0.0, lz)
	return center + Vector2(r.x, r.z)


# Tinggi tertinggi dari pusat dan empat sudut agar terrain tidak menembus petak.
func _tile_top(center: Vector2, basis: Basis, lx: float, lz: float) -> float:
	var top: float = -INF
	for off: Vector2 in [Vector2.ZERO, Vector2(-6, -6), Vector2(6, -6), Vector2(-6, 6), Vector2(6, 6)]:
		var p: Vector2 = _to_world(center, basis, lx + off.x, lz + off.y)
		top = maxf(top, _height(p.x, p.y))
	return top + SOIL_LIFT


func _push(list: Array, basis: Basis, local_pos: Vector3, size: Vector3, color: Color) -> void:
	list.append([Transform3D(basis * Basis.from_scale(size), basis * local_pos), color])


func _build_cluster(root: Node3D, solids: StaticBody3D, index: int, rng: RandomNumberGenerator) -> void:
	var data: Dictionary = CLUSTERS[index]
	var center: Vector2 = data["pos"]
	var grid: Vector2i = data["grid"]
	var yaw: float = data["yaw"]
	var basis: Basis = Basis(Vector3.UP, yaw)
	var base_y: float = _height(center.x, center.y)
	var half: Vector2 = Vector2(grid.x, grid.y) * TILE * 0.5

	var node: Node3D = Node3D.new()
	node.name = "Cluster%02d" % (index + 1)
	node.position = Vector3(center.x, base_y, center.y)
	root.add_child(node)

	var land: Array = []
	var water: Array = []
	var clumps: Array = [[], [], []]
	var tops: Dictionary = {}
	var offset: int = rng.randi_range(0, 3)

	for col in range(grid.x):
		for row in range(grid.y):
			var lx: float = -half.x + (col + 0.5) * TILE
			var lz: float = -half.y + (row + 0.5) * TILE
			if _on_road(_to_world(center, basis, lx, lz)):
				continue
			var top: float = _tile_top(center, basis, lx, lz) - base_y
			tops[Vector2i(col, row)] = top
			var phase: int = (offset + col + row * 2) % 4
			if rng.randf() < 0.2:
				phase = rng.randi_range(0, 3)
			_add_tile(land, water, basis, lx, lz, top, phase, rng)
			if phase != PHASE_PLOW:
				_add_clumps(clumps[phase - 1], basis, lx, lz, top, phase, rng)

	_add_bunds(land, basis, grid, half, tops)
	_add_channel(land, water, center, basis, half, base_y)

	_spawn(node, "Land", _box, land, _matte, LAND_RANGE)
	_spawn(node, "Water", _box, water, _water, LAND_RANGE)
	for i in range(3):
		_spawn(node, "Rice%d" % (i + 1), _clumps[i], clumps[i], _leaf, CLUMP_RANGE)

	_add_saung(node, solids, center, basis, half, base_y, grid.x * grid.y >= 12, rng)


func _add_tile(land: Array, water: Array, basis: Basis, lx: float, lz: float, top: float, phase: int, rng: RandomNumberGenerator) -> void:
	var soils: Array[Color] = [Color(0.36, 0.25, 0.16), Color(0.30, 0.27, 0.15), Color(0.21, 0.29, 0.11), Color(0.55, 0.42, 0.17)]
	var depth: float = SKIRT
	_push(land, basis, Vector3(lx, top - depth * 0.5, lz), Vector3(TILE, depth, TILE), soils[phase])
	if phase == PHASE_PLOW:
		_push(water, basis, Vector3(lx, top + 0.02, lz), Vector3(TILE - 0.3, 0.02, TILE - 0.3), Color(0.33, 0.37, 0.40))
		for f in range(7):
			var fx: float = -4.5 + f * 1.5 + rng.randf_range(-0.15, 0.15)
			_push(land, basis, Vector3(lx + fx, top + 0.035, lz), Vector3(0.28, 0.05, TILE - 1.6), Color(0.40, 0.28, 0.17))
	elif phase == PHASE_SEEDLING:
		_push(water, basis, Vector3(lx, top + 0.02, lz), Vector3(TILE - 0.3, 0.02, TILE - 0.3), Color(0.38, 0.47, 0.40))


func _add_clumps(list: Array, basis: Basis, lx: float, lz: float, top: float, phase: int, rng: RandomNumberGenerator) -> void:
	var colors: Array[Color] = [Color(0.55, 0.86, 0.24), Color(0.11, 0.58, 0.20), Color(0.95, 0.74, 0.18)]
	var per_side: int = 6 if phase == PHASE_SEEDLING else 7
	var spacing: float = (TILE - 1.4) / float(per_side)
	for a in range(per_side):
		for b in range(per_side):
			var x: float = lx - (TILE - 1.4) * 0.5 + (a + 0.5) * spacing + rng.randf_range(-0.12, 0.12)
			var z: float = lz - (TILE - 1.4) * 0.5 + (b + 0.5) * spacing + rng.randf_range(-0.12, 0.12)
			var s: float = rng.randf_range(0.85, 1.15)
			var local: Basis = basis * Basis(Vector3.UP, rng.randf() * TAU) * Basis.from_scale(Vector3(s, s, s))
			var tint: Color = colors[phase - 1] * rng.randf_range(0.92, 1.08)
			tint.a = 1.0
			list.append([Transform3D(local, basis * Vector3(x, top, z)), tint])


# Pematang per sisi petak; sisi bersama hanya dibuat sekali.
func _add_bunds(land: Array, basis: Basis, grid: Vector2i, half: Vector2, tops: Dictionary) -> void:
	var color: Color = Color(0.37, 0.34, 0.16)
	for col in range(grid.x + 1):
		for row in range(grid.y):
			var top: float = _edge_top(tops, Vector2i(col - 1, row), Vector2i(col, row))
			if top == -INF:
				continue
			var pos: Vector3 = Vector3(-half.x + col * TILE, top + BUND_RISE - (SKIRT + BUND_RISE) * 0.5, -half.y + (row + 0.5) * TILE)
			_push(land, basis, pos, Vector3(BUND_WIDTH, SKIRT + BUND_RISE, TILE + BUND_WIDTH), color)
	for row in range(grid.y + 1):
		for col in range(grid.x):
			var top: float = _edge_top(tops, Vector2i(col, row - 1), Vector2i(col, row))
			if top == -INF:
				continue
			var pos: Vector3 = Vector3(-half.x + (col + 0.5) * TILE, top + BUND_RISE - (SKIRT + BUND_RISE) * 0.5 + 0.005, -half.y + row * TILE)
			_push(land, basis, pos, Vector3(TILE + BUND_WIDTH, SKIRT + BUND_RISE, BUND_WIDTH), color * 1.06)


func _edge_top(tops: Dictionary, a: Vector2i, b: Vector2i) -> float:
	var top: float = -INF
	for key: Vector2i in [a, b]:
		if tops.has(key):
			var value: float = tops[key]
			top = maxf(top, value)
	return top


# Saluran irigasi tipis di sisi -X dan -Z klaster.
func _add_channel(land: Array, water: Array, center: Vector2, basis: Basis, half: Vector2, base_y: float) -> void:
	for side in range(2):
		var length: float = half.y * 2.0 if side == 0 else half.x * 2.0
		var count: int = roundi(length / 6.0)
		for i in range(count):
			var along: float = -length * 0.5 + (i + 0.5) * 6.0
			var lx: float = -half.x - 1.2 if side == 0 else along
			var lz: float = along if side == 0 else -half.y - 1.2
			var p: Vector2 = _to_world(center, basis, lx, lz)
			if _on_road(p):
				continue
			var top: float = _height(p.x, p.y) + 0.12 - base_y
			var bed: Vector3 = Vector3(1.3, SKIRT, 6.05) if side == 0 else Vector3(6.05, SKIRT, 1.3)
			var flow: Vector3 = Vector3(0.7, 0.03, 6.0) if side == 0 else Vector3(6.0, 0.03, 0.7)
			_push(land, basis, Vector3(lx, top - SKIRT * 0.5, lz), bed, Color(0.31, 0.25, 0.15))
			_push(water, basis, Vector3(lx, top + 0.015, lz), flow, Color(0.30, 0.47, 0.55))


func _spawn(parent: Node3D, label: String, mesh: Mesh, list: Array, mat: Material, range_end: float) -> void:
	if list.is_empty():
		return
	var mm: MultiMesh = MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = list.size()
	for i in range(list.size()):
		var item: Array = list[i]
		var xf: Transform3D = item[0]
		var color: Color = item[1]
		mm.set_instance_transform(i, xf)
		mm.set_instance_color(i, color)
	var inst: MultiMeshInstance3D = MultiMeshInstance3D.new()
	inst.name = label
	inst.multimesh = mm
	inst.material_override = mat
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	inst.visibility_range_end = range_end
	parent.add_child(inst)


func _add_saung(node: Node3D, solids: StaticBody3D, center: Vector2, basis: Basis, half: Vector2, base_y: float, large: bool, rng: RandomNumberGenerator) -> void:
	var wanted: int = 2 if large else 1
	var corners: Array[Vector2] = [Vector2(1, 1), Vector2(-1, -1), Vector2(1, -1), Vector2(-1, 1)]
	var start: int = rng.randi_range(0, 3)
	var placed: int = 0
	for i in range(4):
		if placed >= wanted:
			break
		var c: Vector2 = corners[(start + i) % 4]
		var lx: float = c.x * (half.x + 3.6)
		var lz: float = c.y * (half.y + 3.6)
		var p: Vector2 = _to_world(center, basis, lx, lz)
		if _on_road(p):
			continue
		var y: float = _height(p.x, p.y)
		var inst: MeshInstance3D = MeshInstance3D.new()
		inst.name = "Saung%d" % (placed + 1)
		inst.mesh = _saung
		inst.material_override = _matte
		inst.transform = Transform3D(basis, basis * Vector3(lx, 0.0, lz) + Vector3(0.0, y - base_y, 0.0))
		inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		inst.visibility_range_end = SAUNG_RANGE
		node.add_child(inst)
		var shape: CollisionShape3D = CollisionShape3D.new()
		var box: BoxShape3D = BoxShape3D.new()
		box.size = Vector3(3.6, 3.6, 3.6)
		shape.shape = box
		shape.transform = Transform3D(basis, Vector3(p.x, y + 1.8, p.y))
		solids.add_child(shape)
		placed += 1


func _clump_mesh(height: float, spread: float) -> ArrayMesh:
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(6):
		var a: float = TAU * i / 6.0
		var dir: Vector3 = Vector3(cos(a), 0.0, sin(a))
		var side: Vector3 = Vector3(-dir.z, 0.0, dir.x) * 0.09
		var base: Vector3 = dir * 0.08
		var tip: Vector3 = dir * spread * 1.6 + Vector3(0.0, height * (1.0 - 0.12 * float(i % 3)), 0.0)
		# Dua arah winding dengan normal ke atas: terang dari kedua sisi.
		for v: Vector3 in [base - side, tip, base + side, base + side, tip, base - side]:
			st.set_color(Color.WHITE if v.y > 0.01 else Color(0.62, 0.62, 0.62))
			st.set_normal(Vector3.UP)
			st.add_vertex(v)
	return st.commit()


func _saung_mesh() -> ArrayMesh:
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var bamboo: Color = Color(0.70, 0.55, 0.28)
	for x: float in [-1.4, 1.4]:
		for z: float in [-1.4, 1.4]:
			_add_box(st, Vector3(x, 0.6, z), Vector3(0.16, 3.6, 0.16), bamboo)
	_add_box(st, Vector3(0.0, 0.75, 0.0), Vector3(3.2, 0.14, 3.2), bamboo * 0.85)
	_add_box(st, Vector3(0.0, 1.35, -1.4), Vector3(2.9, 0.1, 0.1), bamboo)
	var apex: Vector3 = Vector3(0.0, 3.6, 0.0)
	var eaves: Array[Vector3] = [Vector3(-2.2, 2.35, -2.2), Vector3(2.2, 2.35, -2.2), Vector3(2.2, 2.35, 2.2), Vector3(-2.2, 2.35, 2.2)]
	var thatch: Color = Color(0.55, 0.42, 0.18)
	for i in range(4):
		var a: Vector3 = eaves[i]
		var b: Vector3 = eaves[(i + 1) % 4]
		var n: Vector3 = (b - apex).cross(a - apex).normalized()
		if n.y < 0.0:
			n = -n
		for v: Vector3 in [apex, a, b, apex, b, a]:
			st.set_color(thatch * (1.0 - 0.08 * float(i % 2)))
			st.set_normal(n)
			st.add_vertex(v)
	return st.commit()


func _add_box(st: SurfaceTool, pos: Vector3, size: Vector3, color: Color) -> void:
	var box: BoxMesh = BoxMesh.new()
	box.size = size
	var arrays: Array = box.get_mesh_arrays()
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	for i: int in indices:
		st.set_color(color)
		st.set_normal(normals[i])
		st.add_vertex(verts[i] + pos)
