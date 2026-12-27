class_name ForestWaterBuilder
extends RefCounted
# Akun 9 - hutan, batu, danau/sungai, tepi pantai, dermaga, menara, base militer.

const TerrainB := preload("res://scripts/world/terrain_chunk_builder.gd")
const TREE_COUNT: int = 850
const ROCK_COUNT: int = 220
const FOREST_SPAWN: Vector2 = Vector2(-430.0, -390.0)
const FOREST_BOUNDS: Rect2 = Rect2(-980.0, -980.0, 660.0, 660.0)
const MIL_Y: float = 4.0
const LAKE_CENTER: Vector3 = Vector3(-480.0, 0.0, 320.0)
const LAKE_RADIUS: float = 170.0
const WATER_RADIUS: float = 194.0
const FRAME_BUDGET_USEC: int = 4000
const WATER_RANGE: float = 950.0
const BUILDING_RANGE: float = 900.0
const TOWER_RANGE: float = 700.0

const WATER_SHADER: String = """
shader_type spatial;
render_mode blend_mix, cull_disabled;
uniform vec3 deep_color : source_color = vec3(0.03, 0.22, 0.42);
uniform vec3 shallow_color : source_color = vec3(0.12, 0.52, 0.62);
varying vec3 wpos;
void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	VERTEX.y += sin(wpos.x * 0.11 + TIME * 1.1) * 0.07 + sin(wpos.z * 0.15 - TIME * 0.9) * 0.05;
}
void fragment() {
	float a = cos(dot(wpos.xz, vec2(0.71, 0.53)) + TIME * 1.7) * 0.06;
	float b = cos(dot(wpos.xz, vec2(-0.43, 0.89)) + TIME * 2.1) * 0.06;
	NORMAL = mat3(VIEW_MATRIX) * normalize(vec3(a - b * 0.5, 1.0, a * 0.5 + b));
	float f = 1.0 - clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0);
	float fres = f * f * f;
	ALBEDO = mix(deep_color, shallow_color, fres);
	ALPHA = mix(0.72, 0.92, fres);
	ROUGHNESS = 0.08;
	METALLIC = 0.2;
	SPECULAR = 0.7;
}
"""

var _mats: Dictionary = {}
var _towers: Array[Vector3] = []


func build(world_seed: int, terrain: TerrainB) -> Node3D:
	var root: Node3D = Node3D.new()
	root.name = "ForestWater"
	_towers = []
	_build_water(root)
	_build_dock(root)
	_build_tower(root, Vector2(-640.0, -520.0), world_seed, terrain)
	_build_tower(root, Vector2(520.0, -600.0), world_seed, terrain)
	_build_military(root)

	# Pohon, batu, dan tepi danau dicicil per frame agar load tidak freeze.
	var scatter: Scatter = Scatter.new()
	scatter.name = "Scatter"
	scatter.setup(root, world_seed, terrain, {
		"tree": _tree_mesh(),
		"rock": _rock_mesh(),
		"reed": _cylinder(0.18, 1.8, Color(0.36, 0.50, 0.18), 0.02, 4),
		"pebble": _rock_mesh(Color(0.58, 0.55, 0.50)),
		"sand": _mat(Color(0.76, 0.68, 0.47))
	})
	root.add_child(scatter)
	root.set_meta("metadata", get_metadata())
	return root


func get_metadata() -> Dictionary:
	return {
		"lake_info": get_lake_info(),
		"military_bounds": get_military_bounds(),
		"military_bases": [Vector3(480.0, MIL_Y, 340.0)],
		"tank_patrol_routes": get_tank_patrol_routes(),
		"forest_bounds": FOREST_BOUNDS,
		"forest_spawn": FOREST_SPAWN,
		"towers": _towers.duplicate(),
		"dock": Vector3(-307.0, 0.8, 320.0)
	}


func get_lake_info() -> Dictionary:
	return {"center": LAKE_CENTER, "radius": LAKE_RADIUS, "surface_y": 0.0}


func get_military_bounds() -> Rect2:
	return Rect2(300.0, 160.0, 360.0, 360.0)


func get_tank_patrol_routes() -> Array:
	var outer: Array[Vector3] = [Vector3(340, MIL_Y, 230), Vector3(600, MIL_Y, 230), Vector3(600, MIL_Y, 450), Vector3(340, MIL_Y, 450)]
	var inner: Array[Vector3] = [Vector3(400, MIL_Y, 280), Vector3(550, MIL_Y, 280), Vector3(550, MIL_Y, 400), Vector3(400, MIL_Y, 400)]
	return [outer, inner]


func _mat(color: Color) -> StandardMaterial3D:
	var key: String = color.to_html()
	if not _mats.has(key):
		var m: StandardMaterial3D = StandardMaterial3D.new()
		m.albedo_color = color
		m.roughness = 0.9
		_mats[key] = m
	return _mats[key]


func _set_range(node: GeometryInstance3D, view_range: float) -> void:
	node.visibility_range_end = view_range
	node.visibility_range_end_margin = 50.0 if view_range >= 500.0 else 20.0


func _box(parent: Node3D, pos: Vector3, size: Vector3, color: Color, solid: bool = true, view_range: float = 0.0, shadow: bool = true) -> Node3D:
	var mesh: BoxMesh = BoxMesh.new()
	mesh.size = size
	mesh.material = _mat(color)
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.mesh = mesh
	if view_range > 0.0:
		_set_range(mi, view_range)
	if not shadow:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if not solid:
		mi.position = pos
		parent.add_child(mi)
		return mi
	var body: StaticBody3D = StaticBody3D.new()
	body.position = pos
	body.collision_layer = 1
	body.collision_mask = 0
	body.add_child(mi)
	var shape: BoxShape3D = BoxShape3D.new()
	shape.size = size
	var col: CollisionShape3D = CollisionShape3D.new()
	col.shape = shape
	body.add_child(col)
	parent.add_child(body)
	return body


func _cylinder(radius: float, height: float, color: Color, top: float = -1.0, segments: int = 8) -> CylinderMesh:
	var mesh: CylinderMesh = CylinderMesh.new()
	mesh.bottom_radius = radius
	mesh.top_radius = radius if top < 0.0 else top
	mesh.height = height
	mesh.radial_segments = segments
	mesh.rings = 1
	mesh.material = _mat(color)
	return mesh


func _rock_mesh(color: Color = Color(0.40, 0.39, 0.38)) -> SphereMesh:
	var mesh: SphereMesh = SphereMesh.new()
	mesh.radius = 1.0
	mesh.height = 2.0
	mesh.radial_segments = 6
	mesh.rings = 3
	mesh.material = _mat(color)
	return mesh


func _tree_mesh() -> ArrayMesh:
	var trunk: SurfaceTool = SurfaceTool.new()
	trunk.append_from(_cylinder(0.45, 4.0, Color.WHITE, 0.3, 6), 0, Transform3D(Basis(), Vector3(0.0, 2.0, 0.0)))
	var mesh: ArrayMesh = trunk.commit()
	var cones: Array[Vector3] = [Vector3(3.0, 4.5, 4.5), Vector3(2.3, 4.0, 6.7), Vector3(1.6, 3.5, 8.8)]
	var shades: Array[Color] = [Color(0.07, 0.25, 0.12), Color(0.10, 0.32, 0.15), Color(0.15, 0.40, 0.18)]
	for i in range(cones.size()):
		var c: Vector3 = cones[i]
		var leaves: SurfaceTool = SurfaceTool.new()
		leaves.append_from(_cylinder(c.x, c.y, Color.WHITE, 0.0, 7), 0, Transform3D(Basis(), Vector3(0.0, c.z, 0.0)))
		leaves.commit(mesh)
		mesh.surface_set_material(i + 1, _mat(shades[i]))
	mesh.surface_set_material(0, _mat(Color(0.33, 0.21, 0.12)))
	return mesh


# Danau dan sungai dipisah agar jarak pandang masing-masing dihitung dari pusatnya sendiri.
func _build_water(root: Node3D) -> void:
	var shader: Shader = Shader.new()
	shader.code = WATER_SHADER
	var mat: ShaderMaterial = ShaderMaterial.new()
	mat.shader = shader

	var lake: SurfaceTool = SurfaceTool.new()
	lake.begin(Mesh.PRIMITIVE_TRIANGLES)
	lake.set_normal(Vector3.UP)
	var segments: int = 48
	var rings: int = 12
	for r in range(rings):
		var r0: float = WATER_RADIUS * r / rings
		var r1: float = WATER_RADIUS * (r + 1) / rings
		for i in range(segments):
			var a0: float = TAU * i / segments
			var a1: float = TAU * (i + 1) / segments
			var d0: Vector3 = Vector3(cos(a0), 0.0, sin(a0))
			var d1: Vector3 = Vector3(cos(a1), 0.0, sin(a1))
			_quad(lake, d0 * r0, d0 * r1, d1 * r0, d1 * r1)
	_add_water(root, "Water", lake, LAKE_CENTER, mat)

	var river: SurfaceTool = SurfaceTool.new()
	river.begin(Mesh.PRIMITIVE_TRIANGLES)
	river.set_normal(Vector3.UP)
	var origin: Vector3 = Vector3(LAKE_CENTER.x, 0.0, 767.0)
	var z: float = 510.0
	while z < 1024.0:
		var z2: float = minf(z + 8.0, 1024.0)
		for k in range(6):
			var o0: float = -27.0 + k * 9.0
			var o1: float = o0 + 9.0
			var x0: float = TerrainB.river_x(z)
			var x1: float = TerrainB.river_x(z2)
			_quad(river, Vector3(x0 + o0, 0.0, z) - origin, Vector3(x0 + o1, 0.0, z) - origin, Vector3(x1 + o0, 0.0, z2) - origin, Vector3(x1 + o1, 0.0, z2) - origin)
		z = z2
	_add_water(root, "River", river, origin, mat)


func _add_water(root: Node3D, node_name: String, st: SurfaceTool, origin: Vector3, mat: Material) -> void:
	var water: MeshInstance3D = MeshInstance3D.new()
	water.name = node_name
	water.mesh = st.commit()
	water.position = origin
	water.material_override = mat
	water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_set_range(water, WATER_RANGE)
	root.add_child(water)


func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	for v: Vector3 in [a, b, c, b, d, c]:
		st.add_vertex(v)


func _build_dock(root: Node3D) -> void:
	var wood: Color = Color(0.45, 0.30, 0.16)
	_box(root, Vector3(-307.0, 0.8, 320.0), Vector3(48.0, 0.3, 6.0), wood)
	for i in range(6):
		for side: float in [-2.6, 2.6]:
			_box(root, Vector3(-329.0 + i * 8.0, -1.5, 320.0 + side), Vector3(0.5, 5.0, 0.5), wood, false, 300.0)


func _build_tower(root: Node3D, at: Vector2, world_seed: int, terrain: TerrainB) -> void:
	var h: float = terrain.sample_height(at.x, at.y, world_seed)
	_towers.append(Vector3(at.x, h, at.y))
	var wood: Color = Color(0.40, 0.27, 0.15)
	for ox: float in [-2.5, 2.5]:
		for oz: float in [-2.5, 2.5]:
			_box(root, Vector3(at.x + ox, h + 6.0, at.y + oz), Vector3(0.5, 20.0, 0.5), wood)
	_box(root, Vector3(at.x, h + 16.0, at.y), Vector3(8.0, 0.5, 8.0), wood)
	_box(root, Vector3(at.x, h + 20.0, at.y), Vector3(9.0, 0.6, 9.0), Color(0.45, 0.14, 0.10))
	for ox: float in [-3.5, 3.5]:
		for oz: float in [-3.5, 3.5]:
			_box(root, Vector3(at.x + ox, h + 18.0, at.y + oz), Vector3(0.3, 3.6, 0.3), wood, false, 400.0)


func _build_military(root: Node3D) -> void:
	var concrete: Color = Color(0.52, 0.52, 0.50)
	var wall: Color = Color(0.38, 0.40, 0.34)
	var dark: Color = Color(0.22, 0.24, 0.20)
	var white: Color = Color(0.96, 0.96, 0.92)
	_box(root, Vector3(480.0, MIL_Y - 0.01, 340.0), Vector3(360.0, 0.08, 360.0), concrete, false, 0.0, false)
	# Jalan dalam base dari gerbang barat
	_box(root, Vector3(390.0, MIL_Y + 0.05, 340.0), Vector3(180.0, 0.03, 12.0), Color(0.18, 0.18, 0.19), false, 0.0, false)
	# Perimeter, gerbang 30 m di sisi barat
	_box(root, Vector3(480.0, MIL_Y + 1.75, 160.0), Vector3(360.0, 3.5, 1.0), wall)
	_box(root, Vector3(480.0, MIL_Y + 1.75, 520.0), Vector3(360.0, 3.5, 1.0), wall)
	_box(root, Vector3(660.0, MIL_Y + 1.75, 340.0), Vector3(1.0, 3.5, 360.0), wall)
	_box(root, Vector3(300.0, MIL_Y + 1.75, 242.5), Vector3(1.0, 3.5, 165.0), wall)
	_box(root, Vector3(300.0, MIL_Y + 1.75, 437.5), Vector3(1.0, 3.5, 165.0), wall)
	for z: float in [324.0, 356.0]:
		_box(root, Vector3(300.0, MIL_Y + 3.0, z), Vector3(3.0, 6.0, 3.0), Color(0.85, 0.65, 0.10), true, 500.0)
	# Barak berjendela
	for x: float in [360.0, 420.0, 480.0]:
		_box(root, Vector3(x, MIL_Y + 4.0, 188.0), Vector3(40.0, 8.0, 20.0), Color(0.36, 0.42, 0.26), true, BUILDING_RANGE)
		_box(root, Vector3(x, MIL_Y + 8.4, 188.0), Vector3(42.0, 0.8, 22.0), dark, false, BUILDING_RANGE)
		for i in range(6):
			_box(root, Vector3(x - 15.0 + i * 6.0, MIL_Y + 4.5, 198.1), Vector3(2.5, 2.0, 0.2), Color(0.10, 0.18, 0.25), false, 250.0, false)
	# Hanggar terbuka menghadap utara (-Z), drone bisa masuk
	for x: float in [430.0, 500.0]:
		for side: float in [-21.5, 21.5]:
			_box(root, Vector3(x + side, MIL_Y + 5.0, 491.0), Vector3(1.0, 10.0, 30.0), wall, true, BUILDING_RANGE)
		_box(root, Vector3(x, MIL_Y + 5.0, 505.5), Vector3(42.0, 10.0, 1.0), wall, true, BUILDING_RANGE)
		_box(root, Vector3(x, MIL_Y + 10.4, 491.0), Vector3(45.0, 0.8, 31.0), dark, true, BUILDING_RANGE)
		_box(root, Vector3(x, MIL_Y + 11.4, 491.0), Vector3(30.0, 1.2, 31.0), dark, true, BUILDING_RANGE)
		_box(root, Vector3(x, MIL_Y + 0.07, 468.0), Vector3(30.0, 0.03, 1.0), Color(1.0, 0.8, 0.1), false, 250.0, false)
	# Menara jaga di empat sudut
	for p: Vector2 in [Vector2(308, 168), Vector2(652, 168), Vector2(308, 512), Vector2(652, 512)]:
		_towers.append(Vector3(p.x, MIL_Y, p.y))
		for ox: float in [-2.0, 2.0]:
			for oz: float in [-2.0, 2.0]:
				_box(root, Vector3(p.x + ox, MIL_Y + 5.0, p.y + oz), Vector3(0.4, 10.0, 0.4), dark, true, TOWER_RANGE)
				_box(root, Vector3(p.x + ox, MIL_Y + 11.8, p.y + oz), Vector3(0.25, 2.8, 0.25), dark, false, 350.0)
		_box(root, Vector3(p.x, MIL_Y + 10.2, p.y), Vector3(6.0, 0.5, 6.0), wall, true, TOWER_RANGE)
		_box(root, Vector3(p.x, MIL_Y + 13.4, p.y), Vector3(7.0, 0.5, 7.0), dark, true, TOWER_RANGE)
	# Tangki bahan bakar
	for z: float in [210.0, 240.0, 270.0]:
		var body: StaticBody3D = StaticBody3D.new()
		body.position = Vector3(632.0, MIL_Y + 5.0, z)
		body.collision_layer = 1
		body.collision_mask = 0
		var mi: MeshInstance3D = MeshInstance3D.new()
		mi.mesh = _cylinder(9.0, 10.0, Color(0.75, 0.10, 0.08), -1.0, 16)
		_set_range(mi, BUILDING_RANGE)
		body.add_child(mi)
		var shape: CylinderShape3D = CylinderShape3D.new()
		shape.radius = 9.0
		shape.height = 10.0
		var col: CollisionShape3D = CollisionShape3D.new()
		col.shape = shape
		body.add_child(col)
		root.add_child(body)
	# Helipad H dengan lingkaran dan lampu tepi
	var pad: MeshInstance3D = MeshInstance3D.new()
	pad.mesh = _cylinder(18.0, 0.1, Color(0.20, 0.21, 0.22), -1.0, 32)
	pad.position = Vector3(605.0, MIL_Y + 0.06, 490.0)
	pad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(pad)
	for ox: float in [-5.0, 5.0]:
		_box(root, Vector3(605.0 + ox, MIL_Y + 0.13, 490.0), Vector3(2.0, 0.05, 16.0), white, false, 500.0, false)
	_box(root, Vector3(605.0, MIL_Y + 0.13, 490.0), Vector3(8.0, 0.05, 2.0), white, false, 500.0, false)
	for i in range(16):
		var a: float = TAU * i / 16
		_box(root, Vector3(605.0 + cos(a) * 17.0, MIL_Y + 0.3, 490.0 + sin(a) * 17.0), Vector3(0.6, 0.4, 0.6), Color(1.0, 0.75, 0.1), false, 250.0, false)
	# Bunker, pos radar, menara radar berputar
	_box(root, Vector3(345.0, MIL_Y + 2.5, 492.0), Vector3(30.0, 5.0, 24.0), wall, true, BUILDING_RANGE)
	_box(root, Vector3(575.0, MIL_Y + 2.0, 185.0), Vector3(10.0, 4.0, 8.0), concrete, true, TOWER_RANGE)
	_box(root, Vector3(575.0, MIL_Y + 4.6, 185.0), Vector3(3.0, 1.2, 3.0), dark, false, 350.0)
	_box(root, Vector3(632.0, MIL_Y + 12.0, 182.0), Vector3(5.0, 24.0, 5.0), concrete, true, BUILDING_RANGE)
	var radar: Spinner = Spinner.new()
	radar.position = Vector3(632.0, MIL_Y + 26.0, 182.0)
	root.add_child(radar)
	var dish: MeshInstance3D = MeshInstance3D.new()
	dish.mesh = _cylinder(1.0, 2.5, white, 7.0, 16)
	dish.rotation_degrees = Vector3(50.0, 0.0, 0.0)
	_set_range(dish, BUILDING_RANGE)
	radar.add_child(dish)


class Spinner extends Node3D:
	func _process(delta: float) -> void:
		rotate_y(delta * 0.8)


class Scatter extends Node:
	const CHUNK: float = 220.0
	const CHUNK_MARGIN: float = 35.0

	var _root: Node3D
	var _seed: int = 0
	var _terrain: TerrainB
	var _assets: Dictionary = {}
	var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
	var _phase: int = 0
	var _attempts: int = 0
	var _count: int = 0
	var _cells: Dictionary = {}
	var _bodies: Dictionary = {}
	var _shore: Array[Vector3] = []
	var _small_rocks: Array[Transform3D] = []
	var _tree_shape: CylinderShape3D = CylinderShape3D.new()

	func setup(root: Node3D, world_seed: int, terrain: TerrainB, assets: Dictionary) -> void:
		_root = root
		_seed = world_seed
		_terrain = terrain
		_assets = assets
		_rng.seed = world_seed + 202
		_tree_shape.radius = 0.6
		_tree_shape.height = 8.0
		# Gugus di sekitar spawn dibuat langsung agar ada collider sejak frame pertama.
		while _count < 60 and _attempts < 400:
			_attempts += 1
			var a: float = _rng.randf() * TAU
			var r: float = _rng.randf_range(16.0, 70.0)
			_try_tree(FOREST_SPAWN.x + cos(a) * r, FOREST_SPAWN.y + sin(a) * r)
		_flush(_assets["tree"], 750.0)
		_attempts = 0

	func _process(_delta: float) -> void:
		var start: int = Time.get_ticks_usec()
		while _phase < 3 and Time.get_ticks_usec() - start < FRAME_BUDGET_USEC:
			match _phase:
				0: _step_tree()
				1: _step_rock()
				2: _step_shore()
		if _phase >= 3:
			_root.set_meta("scatter_done", true)
			set_process(false)

	func _next_phase() -> void:
		_phase += 1
		_attempts = 0
		_count = 0

	func _step_tree() -> void:
		if _count >= TREE_COUNT or _attempts >= 20000:
			_flush(_assets["tree"], 750.0)
			_next_phase()
			return
		_attempts += 1
		var x: float = _rng.randf_range(-1010.0, 1010.0)
		var z: float = _rng.randf_range(-1010.0, 1010.0)
		if not (z < -300.0 or x < -300.0) and _rng.randf() > 0.1:
			return
		_try_tree(x, z)

	func _try_tree(x: float, z: float) -> void:
		# Penolakan murah dulu, sampling terrain belakangan.
		if TerrainB.DESERT_RECT.grow(20.0).has_point(Vector2(x, z)):
			return
		if absf(x) < 300.0 and absf(z) < 300.0:
			return
		if x > 270.0 and x < 690.0 and z > 130.0 and z < 550.0:
			return
		if Vector2(x, z).distance_to(Vector2(LAKE_CENTER.x, LAKE_CENTER.z)) < 215.0:
			return
		if Vector2(x, z).distance_to(FOREST_SPAWN) < 16.0 or TerrainB.river_distance(x, z) < 32.0:
			return
		var h: float = _terrain.sample_height(x, z, _seed)
		if h < 1.2 or h > 95.0:
			return
		if _terrain.sample_normal(x, z, _seed).y <= 0.75:
			return
		var s: float = _rng.randf_range(0.75, 1.5)
		var basis: Basis = Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3(s, s, s))
		var key: Vector2i = _add(Transform3D(basis, Vector3(x, h - 0.3, z)))
		# Semua pohon punya collider, satu StaticBody per petak.
		if not _bodies.has(key):
			var body: StaticBody3D = StaticBody3D.new()
			body.name = "TreeColliders_%d_%d" % [key.x, key.y]
			body.collision_layer = 1
			body.collision_mask = 0
			_root.add_child(body)
			_bodies[key] = body
		var col: CollisionShape3D = CollisionShape3D.new()
		col.shape = _tree_shape
		col.position = Vector3(x, h + 4.0, z)
		_bodies[key].add_child(col)
		_count += 1

	func _step_rock() -> void:
		if _count >= ROCK_COUNT or _attempts >= 4000:
			_flush(_assets["rock"], 650.0)
			for t: Transform3D in _small_rocks:
				_add(t)
			_flush(_assets["rock"], 650.0, false)
			_small_rocks.clear()
			_next_phase()
			return
		_attempts += 1
		var x: float = _rng.randf_range(-1000.0, 1000.0)
		var z: float = _rng.randf_range(-1000.0, -310.0)
		if TerrainB.DESERT_RECT.grow(20.0).has_point(Vector2(x, z)):
			return
		if Vector2(x, z).distance_to(FOREST_SPAWN) < 20.0:
			return
		var h: float = _terrain.sample_height(x, z, _seed)
		if h < 14.0:
			return
		var size: Vector3 = Vector3(_rng.randf_range(1.0, 4.0), _rng.randf_range(0.8, 3.0), _rng.randf_range(1.0, 4.0))
		var basis: Basis = Basis(Vector3.UP, _rng.randf() * TAU) * Basis.from_scale(size)
		var xform: Transform3D = Transform3D(basis, Vector3(x, h, z))
		if maxf(size.x, maxf(size.y, size.z)) < 2.5:
			_small_rocks.append(xform)
		else:
			_add(xform)
		_count += 1
		var radius: float = minf(size.x, minf(size.y, size.z))
		if radius > 1.5:
			var body: StaticBody3D = StaticBody3D.new()
			body.position = Vector3(x, h, z)
			body.collision_layer = 1
			body.collision_mask = 0
			var shape: SphereShape3D = SphereShape3D.new()
			shape.radius = radius
			var col: CollisionShape3D = CollisionShape3D.new()
			col.shape = shape
			body.add_child(col)
			_root.add_child(body)

	# Satu langkah = satu sudut: cari garis air danau dengan menyusur keluar.
	func _step_shore() -> void:
		if _count >= 97:
			_build_shore()
			_next_phase()
			return
		var a: float = TAU * (_count % 96) / 96.0
		var dir: Vector3 = Vector3(cos(a), 0.0, sin(a))
		var r: float = 150.0
		while r < 215.0:
			var p: Vector3 = LAKE_CENTER + dir * r
			if _terrain.sample_height(p.x, p.z, _seed) > 0.1:
				break
			r += 3.0
		_shore.append(Vector3(r, a, 0.0))
		_count += 1

	func _ground(r: float, a: float) -> Vector3:
		var x: float = LAKE_CENTER.x + cos(a) * r
		var z: float = LAKE_CENTER.z + sin(a) * r
		return Vector3(x, _terrain.sample_height(x, z, _seed) + 0.15, z)

	func _build_shore() -> void:
		var st: SurfaceTool = SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		st.set_normal(Vector3.UP)
		var reeds: Array[Transform3D] = []
		var pebbles: Array[Transform3D] = []
		for i in range(96):
			var s0: Vector3 = _shore[i]
			var s1: Vector3 = _shore[i + 1]
			var a1: float = s0.y + TAU / 96.0
			var mid: Vector3 = _ground(s0.x, s0.y)
			# Lewati dermaga (sudut 0) dan muara sungai.
			if absf(wrapf(s0.y, -PI, PI)) < 0.08 or TerrainB.river_distance(mid.x, mid.z) < 30.0:
				continue
			var a: Vector3 = _ground(s0.x - 5.0, s0.y)
			var b: Vector3 = _ground(s0.x + 6.0, s0.y)
			var c: Vector3 = _ground(s1.x - 5.0, a1)
			var d: Vector3 = _ground(s1.x + 6.0, a1)
			for v: Vector3 in [a, b, c, b, d, c]:
				st.add_vertex(v)
			for k in range(3):
				var p: Vector3 = _ground(s0.x + _rng.randf_range(-3.0, 0.5), s0.y + _rng.randf() * TAU / 96.0)
				reeds.append(Transform3D(Basis(Vector3.UP, _rng.randf() * TAU), p + Vector3(0.0, 0.6, 0.0)))
			var q: Vector3 = _ground(s0.x + _rng.randf_range(1.0, 5.0), s0.y + _rng.randf() * TAU / 96.0)
			var size: float = _rng.randf_range(0.25, 0.9)
			pebbles.append(Transform3D(Basis.from_scale(Vector3(size, size * 0.6, size)), q))
		var sand: ArrayMesh = st.commit()
		if sand.get_surface_count() > 0:
			var mi: MeshInstance3D = MeshInstance3D.new()
			mi.name = "LakeShore"
			mi.mesh = sand
			var mat: StandardMaterial3D = _assets["sand"].duplicate()
			mat.cull_mode = BaseMaterial3D.CULL_DISABLED
			mi.material_override = mat
			_root.add_child(mi)
		for t: Transform3D in reeds:
			_add(t)
		_flush(_assets["reed"], 280.0, false)
		for t: Transform3D in pebbles:
			_add(t)
		_flush(_assets["pebble"], 280.0, false)

	func _add(t: Transform3D) -> Vector2i:
		var key: Vector2i = Vector2i(floori(t.origin.x / CHUNK), floori(t.origin.z / CHUNK))
		if not _cells.has(key):
			_cells[key] = []
		_cells[key].append(t)
		return key

	# Ubah isi _cells menjadi MultiMesh per petak, lalu kosongkan.
	func _flush(mesh: Mesh, view_range: float, shadows: bool = true) -> void:
		for key: Vector2i in _cells:
			var list: Array = _cells[key]
			var center: Vector3 = Vector3((key.x + 0.5) * CHUNK, 0.0, (key.y + 0.5) * CHUNK)
			var mm: MultiMesh = MultiMesh.new()
			mm.transform_format = MultiMesh.TRANSFORM_3D
			mm.mesh = mesh
			mm.instance_count = list.size()
			for i in range(list.size()):
				var t: Transform3D = list[i]
				t.origin -= center
				mm.set_instance_transform(i, t)
			var node: MultiMeshInstance3D = MultiMeshInstance3D.new()
			node.multimesh = mm
			node.position = center
			node.visibility_range_end = view_range + CHUNK * 0.75
			node.visibility_range_end_margin = CHUNK_MARGIN
			if not shadows:
				node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_root.add_child(node)
		_cells.clear()
