class_name ForestWaterBuilder
extends RefCounted
# Akun 5 - hutan berlapis, batu, danau/sungai, pantai, dermaga, menara, base militer.
# Ukuran dan posisi mengikuti BiomeLayout bila ada; jika belum, mengikuti terrain lama.

const TerrainB := preload("res://scripts/world/terrain_chunk_builder.gd")
const TERRAIN_PATH: String = "res://scripts/world/terrain_chunk_builder.gd"
const LAYOUT_PATH: String = "res://scripts/world/biome_layout.gd"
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
const SHORE_SEGMENTS: int = 128

const WATER_SHADER: String = """
shader_type spatial;
render_mode blend_mix, cull_disabled;
uniform vec3 deep_color : source_color = vec3(0.02, 0.17, 0.38);
uniform vec3 shallow_color : source_color = vec3(0.10, 0.62, 0.62);
uniform vec3 sky_color : source_color = vec3(0.45, 0.66, 0.80);
uniform vec3 foam_color : source_color = vec3(0.82, 0.90, 0.90);
varying vec3 wpos;
void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	VERTEX.y += sin(wpos.x * 0.11 + TIME * 1.1) * 0.06 + sin(wpos.z * 0.15 - TIME * 0.9) * 0.04;
}
void fragment() {
	float a = cos(dot(wpos.xz, vec2(0.71, 0.53)) + TIME * 1.7) * 0.05;
	float b = cos(dot(wpos.xz, vec2(-0.43, 0.89)) + TIME * 2.1) * 0.05;
	NORMAL = mat3(VIEW_MATRIX) * normalize(vec3(a - b * 0.5, 1.0, a * 0.5 + b));
	float f = 1.0 - clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0);
	float fres = f * f * f;
	float edge = smoothstep(0.50, 0.97, UV.x);
	float ripple = sin((wpos.x + wpos.z) * 0.35 + TIME * 1.4) * 0.014;
	float foam = smoothstep(0.945, 0.98, UV.x + ripple) * (1.0 - smoothstep(1.02, 1.06, UV.x));
	vec3 water = mix(mix(deep_color, shallow_color, edge), sky_color, fres * 0.7);
	ALBEDO = mix(water, foam_color, foam * 0.75);
	ALPHA = max(mix(mix(0.90, 0.68, edge), 0.93, fres), foam * 0.9);
	ROUGHNESS = 0.08;
	METALLIC = 0.15;
	SPECULAR = 0.6;
}
"""

var _mats: Dictionary = {}
var _towers: Array[Vector3] = []
var _layout: Script = null
var _layout_checked: bool = false
var _mil_y: float = MIL_Y
var _vmat: StandardMaterial3D = null


func build(world_seed: int, terrain: TerrainB) -> Node3D:
	var root: Node3D = Node3D.new()
	root.name = "ForestWater"
	_towers = []
	var mil: Rect2 = get_military_bounds()
	var mc: Vector2 = mil.get_center()
	_mil_y = terrain.sample_height(mc.x, mc.y, world_seed)
	var shore: PackedFloat32Array = _shore_radii(world_seed, terrain)
	_build_water(root, shore)
	_build_shore(root, world_seed, terrain, shore)
	_build_dock(root)
	_build_lake_road(root, world_seed, terrain)
	var k: float = _world_scale()
	_build_tower(root, Vector2(-640.0, -520.0) * k, world_seed, terrain)
	_build_tower(root, Vector2(520.0, -600.0) * k, world_seed, terrain)
	_build_military(root)
	_build_gate_road(root, world_seed, terrain)

	# Vegetasi dan batu dicicil per frame agar load tidak freeze.
	var scatter: Scatter = Scatter.new()
	scatter.name = "Scatter"
	scatter.setup(root, world_seed, terrain, {
		"pine": _pine_mesh(),
		"broad": _broadleaf_mesh(),
		"bush": _bush_mesh(),
		"rock": _mossy_rock_mesh(),
		"half": _terrain_half(),
		"layout": _get_layout(),
		"spawn": _forest_spawn(),
		"lake": _lake_center(),
		"lake_radius": _lake_radius(),
		"military": mil,
		"desert": _layout_const("DESERT_RECT", TerrainB.DESERT_RECT),
		"city_clear": _city_edge() + 32.0
	})
	root.add_child(scatter)
	root.set_meta("metadata", get_metadata())
	return root


func get_metadata() -> Dictionary:
	var mil: Rect2 = get_military_bounds()
	var mc: Vector2 = mil.get_center()
	var k: float = _world_scale()
	var lc: Vector3 = _lake_center()
	return {
		"lake_info": get_lake_info(),
		"military_bounds": mil,
		"military_bases": [Vector3(mc.x, _mil_y, mc.y)],
		"tank_patrol_routes": get_tank_patrol_routes(),
		"forest_bounds": Rect2(FOREST_BOUNDS.position * k, FOREST_BOUNDS.size * k),
		"forest_spawn": _forest_spawn(),
		"towers": _towers.duplicate(),
		"dock": Vector3(lc.x + _lake_radius() * 1.02, 0.8, lc.z)
	}


func get_lake_info() -> Dictionary:
	return {"center": _lake_center(), "radius": _lake_radius(), "surface_y": 0.0}


func get_military_bounds() -> Rect2:
	return _layout_const("MILITARY_RECT", Rect2(300.0, 160.0, 360.0, 360.0))


func get_tank_patrol_routes() -> Array:
	var outer: Array[Vector3] = [_mp(40, 70), _mp(300, 70), _mp(300, 290), _mp(40, 290)]
	var inner: Array[Vector3] = [_mp(100, 120), _mp(250, 120), _mp(250, 240), _mp(100, 240)]
	return [outer, inner]


# ---------- Akses layout ----------

func _get_layout() -> Script:
	if not _layout_checked:
		_layout_checked = true
		if ResourceLoader.exists(LAYOUT_PATH):
			_layout = load(LAYOUT_PATH) as Script
	return _layout


func _layout_const(key: String, fallback: Variant) -> Variant:
	var layout: Script = _get_layout()
	if layout == null:
		return fallback
	return layout.get_script_constant_map().get(key, fallback)


func _terrain_half() -> float:
	var script: Script = load(TERRAIN_PATH) as Script
	return float(script.get_script_constant_map().get("WORLD_HALF", 1024.0))


func _world_scale() -> float:
	return maxf(_terrain_half() / 1024.0, 1.0)


func _lake_center() -> Vector3:
	var c: Vector2 = _layout_const("LAKE_CENTER", Vector2(LAKE_CENTER.x, LAKE_CENTER.z))
	return Vector3(c.x, 0.0, c.y)


func _lake_radius() -> float:
	return float(_layout_const("LAKE_RADIUS", LAKE_RADIUS))


func _city_edge() -> float:
	return 268.0 if _get_layout() == null else maxf(float(_layout_const("SUBURB_RADIUS", 268.0)) * 0.6, 268.0)


func _forest_spawn() -> Vector2:
	return FOREST_SPAWN * _world_scale()


# Titik base militer dari koordinat desain 360x360.
func _mp(u: float, v: float, lift: float = 0.0) -> Vector3:
	var r: Rect2 = get_military_bounds()
	return Vector3(r.position.x + u * r.size.x / 360.0, _mil_y + lift, r.position.y + v * r.size.y / 360.0)


# ---------- Utilitas mesh ----------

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
	return _vmat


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


func _sphere(segments: int, rings: int) -> SphereMesh:
	var mesh: SphereMesh = SphereMesh.new()
	mesh.radius = 1.0
	mesh.height = 2.0
	mesh.radial_segments = segments
	mesh.rings = rings
	return mesh


func _cone(radius: float, height: float, top: float, segments: int) -> CylinderMesh:
	var mesh: CylinderMesh = CylinderMesh.new()
	mesh.bottom_radius = radius
	mesh.top_radius = top
	mesh.height = height
	mesh.radial_segments = segments
	mesh.rings = 1
	return mesh


# Gabungkan banyak primitif menjadi satu surface berwarna vertex (1 draw call per petak).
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


func _at(pos: Vector3, scl: Vector3 = Vector3.ONE, yaw: float = 0.0) -> Transform3D:
	return Transform3D(Basis(Vector3.UP, yaw) * Basis.from_scale(scl), pos)


func _pine_mesh() -> ArrayMesh:
	var bark: Color = Color(0.31, 0.20, 0.12)
	return _compose([
		[_cone(0.45, 4.0, 0.3, 6), _at(Vector3(0, 2.0, 0)), bark],
		[_cone(3.0, 3.8, 0.4, 7), _at(Vector3(0, 4.2, 0)), Color(0.07, 0.24, 0.12)],
		[_cone(2.5, 3.4, 0.3, 7), _at(Vector3(0, 6.1, 0), Vector3.ONE, 0.45), Color(0.09, 0.29, 0.14)],
		[_cone(1.9, 3.0, 0.2, 7), _at(Vector3(0, 7.9, 0), Vector3.ONE, 0.9), Color(0.12, 0.34, 0.16)],
		[_cone(1.3, 2.8, 0.0, 7), _at(Vector3(0, 9.6, 0), Vector3.ONE, 1.35), Color(0.16, 0.40, 0.18)]
	])


func _broadleaf_mesh() -> ArrayMesh:
	return _compose([
		[_cone(0.55, 4.6, 0.35, 6), _at(Vector3(0, 2.3, 0)), Color(0.36, 0.25, 0.15)],
		[_sphere(7, 4), _at(Vector3(0, 6.4, 0), Vector3(3.2, 2.4, 3.2)), Color(0.17, 0.38, 0.13)],
		[_sphere(6, 3), _at(Vector3(2.0, 5.4, 0.6), Vector3(2.0, 1.6, 2.0), 0.4), Color(0.14, 0.33, 0.12)],
		[_sphere(6, 3), _at(Vector3(-1.8, 5.8, -0.9), Vector3(2.1, 1.7, 2.1), 1.1), Color(0.21, 0.43, 0.15)],
		[_sphere(6, 3), _at(Vector3(0.3, 8.3, -0.4), Vector3(2.0, 1.5, 2.0), 0.8), Color(0.25, 0.48, 0.17)]
	])


func _bush_mesh() -> ArrayMesh:
	return _compose([
		[_sphere(6, 3), _at(Vector3(0, 0.55, 0), Vector3(1.1, 0.8, 1.1)), Color(0.18, 0.37, 0.13)],
		[_sphere(5, 3), _at(Vector3(0.85, 0.4, 0.3), Vector3(0.75, 0.6, 0.75)), Color(0.23, 0.43, 0.15)],
		[_sphere(5, 3), _at(Vector3(-0.6, 0.35, -0.6), Vector3(0.7, 0.55, 0.7)), Color(0.15, 0.31, 0.11)]
	])


func _mossy_rock_mesh() -> ArrayMesh:
	return _compose([
		[_sphere(6, 3), _at(Vector3.ZERO), Color(0.40, 0.39, 0.37)],
		[_sphere(6, 3), _at(Vector3(0.05, 0.55, 0.0), Vector3(0.78, 0.5, 0.78), 0.5), Color(0.23, 0.36, 0.14)]
	])


# ---------- Air dan pantai ----------

# Radius garis air tiap sudut, dicari dengan menyusur keluar dari pusat.
func _shore_radii(world_seed: int, terrain: TerrainB) -> PackedFloat32Array:
	var c: Vector3 = _lake_center()
	var radius: float = _lake_radius()
	var out: PackedFloat32Array = PackedFloat32Array()
	out.resize(SHORE_SEGMENTS)
	for i in range(SHORE_SEGMENTS):
		var a: float = TAU * i / SHORE_SEGMENTS
		var r: float = radius * 0.85
		while r < radius * 1.3:
			if terrain.sample_height(c.x + cos(a) * r, c.z + sin(a) * r, world_seed) > 0.05:
				break
			r += 2.0
		out[i] = r
	return out


# Danau dan sungai dipisah agar jarak pandang masing-masing dihitung dari pusatnya sendiri.
func _build_water(root: Node3D, shore: PackedFloat32Array) -> void:
	var shader: Shader = Shader.new()
	shader.code = WATER_SHADER
	var mat: ShaderMaterial = ShaderMaterial.new()
	mat.shader = shader
	var center: Vector3 = _lake_center()
	var outer: float = _lake_radius() * WATER_RADIUS / LAKE_RADIUS

	var lake: SurfaceTool = SurfaceTool.new()
	lake.begin(Mesh.PRIMITIVE_TRIANGLES)
	lake.set_normal(Vector3.UP)
	var rings: int = 12
	for r in range(rings):
		var r0: float = outer * r / rings
		var r1: float = outer * (r + 1) / rings
		for i in range(SHORE_SEGMENTS):
			var j: int = (i + 1) % SHORE_SEGMENTS
			var a0: float = TAU * i / SHORE_SEGMENTS
			var a1: float = TAU * (i + 1) / SHORE_SEGMENTS
			var d0: Vector3 = Vector3(cos(a0), 0.0, sin(a0))
			var d1: Vector3 = Vector3(cos(a1), 0.0, sin(a1))
			_water_quad(lake, [d0 * r0, d0 * r1, d1 * r0, d1 * r1], [r0 / shore[i], r1 / shore[i], r0 / shore[j], r1 / shore[j]])
	_add_water(root, "Water", lake, center, mat)

	var script: Script = load(TERRAIN_PATH) as Script
	var half: float = _terrain_half()
	var river: SurfaceTool = SurfaceTool.new()
	river.begin(Mesh.PRIMITIVE_TRIANGLES)
	river.set_normal(Vector3.UP)
	var z: float = center.z + _lake_radius() + 20.0
	var origin: Vector3 = Vector3(center.x, 0.0, (z + half) * 0.5)
	while z < half:
		var z2: float = minf(z + 8.0, half)
		var x0: float = float(script.call("river_x", z))
		var x1: float = float(script.call("river_x", z2))
		for k in range(6):
			var o0: float = -27.0 + k * 9.0
			var o1: float = o0 + 9.0
			var u0: float = absf(o0) / 24.0
			var u1: float = absf(o1) / 24.0
			_water_quad(river, [Vector3(x0 + o0, 0.0, z) - origin, Vector3(x0 + o1, 0.0, z) - origin, Vector3(x1 + o0, 0.0, z2) - origin, Vector3(x1 + o1, 0.0, z2) - origin], [u0, u1, u0, u1])
		z = z2
	_add_water(root, "River", river, origin, mat)


func _water_quad(st: SurfaceTool, p: Array, u: Array) -> void:
	for i: int in [0, 1, 2, 1, 3, 2]:
		st.set_uv(Vector2(u[i], 0.0))
		st.add_vertex(p[i])


func _add_water(root: Node3D, node_name: String, st: SurfaceTool, origin: Vector3, mat: Material) -> void:
	var water: MeshInstance3D = MeshInstance3D.new()
	water.name = node_name
	water.mesh = st.commit()
	water.position = origin
	water.material_override = mat
	water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_set_range(water, WATER_RANGE + _lake_radius())
	root.add_child(water)


func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	for v: Vector3 in [a, b, c, b, d, c]:
		st.add_vertex(v)


func _commit_flat(root: Node3D, node_name: String, st: SurfaceTool, color: Color) -> void:
	var mesh: ArrayMesh = st.commit()
	if mesh.get_surface_count() == 0:
		return
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = mesh
	var mat: StandardMaterial3D = _mat(color).duplicate()
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(mi)


func _scatter_multimesh(root: Node3D, mesh: Mesh, list: Array[Transform3D], center: Vector3, view_range: float) -> void:
	if list.is_empty():
		return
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
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_set_range(node, view_range)
	root.add_child(node)


# Pantai pasir, pita kerikil, alang-alang, dan batu tepi. Dibagi 8 sektor agar bisa di-cull.
func _build_shore(root: Node3D, world_seed: int, terrain: TerrainB, shore: PackedFloat32Array) -> void:
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = world_seed + 505
	var c: Vector3 = _lake_center()
	var script: Script = load(TERRAIN_PATH) as Script
	var reed: CylinderMesh = _cylinder(0.14, 1.9, Color(0.38, 0.52, 0.18), 0.02, 4)
	var cattail: CylinderMesh = _cylinder(0.09, 2.4, Color(0.45, 0.33, 0.16), 0.05, 4)
	var pebble: SphereMesh = _sphere(5, 3)
	pebble.material = _mat(Color(0.58, 0.55, 0.50))
	var stone: ArrayMesh = _mossy_rock_mesh()
	var per_sector: int = SHORE_SEGMENTS / 8
	for sector in range(8):
		var sand: SurfaceTool = SurfaceTool.new()
		sand.begin(Mesh.PRIMITIVE_TRIANGLES)
		sand.set_normal(Vector3.UP)
		var gravel: SurfaceTool = SurfaceTool.new()
		gravel.begin(Mesh.PRIMITIVE_TRIANGLES)
		gravel.set_normal(Vector3.UP)
		var reeds: Array[Transform3D] = []
		var tails: Array[Transform3D] = []
		var pebbles: Array[Transform3D] = []
		var stones: Array[Transform3D] = []
		for n in range(per_sector):
			var i: int = sector * per_sector + n
			var j: int = (i + 1) % SHORE_SEGMENTS
			var a0: float = TAU * i / SHORE_SEGMENTS
			var a1: float = TAU * (i + 1) / SHORE_SEGMENTS
			var mid: Vector3 = _ground(c, shore[i], a0, world_seed, terrain)
			# Lewati dermaga (sudut 0) dan muara sungai.
			if absf(wrapf(a0, -PI, PI)) < 0.07 or float(script.call("river_distance", mid.x, mid.z)) < 30.0:
				continue
			var steps: Array[float] = [-5.0, 2.0, 8.0, 14.0]
			for s in range(3):
				var st: SurfaceTool = sand if s < 2 else gravel
				_quad(st, _ground(c, shore[i] + steps[s], a0, world_seed, terrain), _ground(c, shore[i] + steps[s + 1], a0, world_seed, terrain), _ground(c, shore[j] + steps[s], a1, world_seed, terrain), _ground(c, shore[j] + steps[s + 1], a1, world_seed, terrain))
			var span: float = TAU / SHORE_SEGMENTS
			if sin(a0 * 9.0) + sin(a0 * 4.0 + 1.7) > 0.1:
				for k in range(6):
					var p: Vector3 = _ground(c, shore[i] + rng.randf_range(-3.0, 1.0), a0 + rng.randf() * span, world_seed, terrain)
					var t: Transform3D = _at(p + Vector3(0.0, 0.7, 0.0), Vector3.ONE * rng.randf_range(0.7, 1.3), rng.randf() * TAU)
					if k == 0:
						tails.append(t)
					else:
						reeds.append(t)
			for k in range(3):
				var q: Vector3 = _ground(c, shore[i] + rng.randf_range(2.0, 14.0), a0 + rng.randf() * span, world_seed, terrain)
				var size: float = rng.randf_range(0.2, 0.7)
				pebbles.append(_at(q, Vector3(size, size * 0.55, size), rng.randf() * TAU))
			if rng.randf() < 0.3:
				var r: Vector3 = _ground(c, shore[i] + rng.randf_range(-1.0, 9.0), a0, world_seed, terrain)
				var big: float = rng.randf_range(0.8, 2.0)
				stones.append(_at(r, Vector3(big, big * 0.7, big), rng.randf() * TAU))
		_commit_flat(root, "Sand_%d" % sector, sand, Color(0.76, 0.68, 0.47))
		_commit_flat(root, "Gravel_%d" % sector, gravel, Color(0.57, 0.53, 0.43))
		var mid_angle: float = TAU * (sector + 0.5) / 8.0
		var center: Vector3 = c + Vector3(cos(mid_angle), 0.0, sin(mid_angle)) * _lake_radius()
		_scatter_multimesh(root, reed, reeds, center, 360.0)
		_scatter_multimesh(root, cattail, tails, center, 360.0)
		_scatter_multimesh(root, pebble, pebbles, center, 300.0)
		_scatter_multimesh(root, stone, stones, center, 450.0)


func _ground(c: Vector3, r: float, a: float, world_seed: int, terrain: TerrainB) -> Vector3:
	var x: float = c.x + cos(a) * r
	var z: float = c.z + sin(a) * r
	return Vector3(x, maxf(terrain.sample_height(x, z, world_seed), -0.3) + 0.15, z)


# Pita jalan yang mengikuti permukaan terrain.
func _ribbon(root: Node3D, node_name: String, from: Vector2, to: Vector2, width: float, color: Color, world_seed: int, terrain: TerrainB) -> void:
	var length: float = from.distance_to(to)
	if length < 4.0:
		return
	var steps: int = ceili(length / 5.0)
	var dir: Vector2 = (to - from) / length
	var side: Vector2 = Vector2(-dir.y, dir.x) * width * 0.5
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_normal(Vector3.UP)
	var last_l: Vector3 = Vector3.ZERO
	var last_r: Vector3 = Vector3.ZERO
	for i in range(steps + 1):
		var p: Vector2 = from.lerp(to, float(i) / steps)
		var l: Vector2 = p + side
		var r: Vector2 = p - side
		var vl: Vector3 = Vector3(l.x, maxf(terrain.sample_height(l.x, l.y, world_seed), 0.3) + 0.18, l.y)
		var vr: Vector3 = Vector3(r.x, maxf(terrain.sample_height(r.x, r.y, world_seed), 0.3) + 0.18, r.y)
		if i > 0:
			_quad(st, last_l, last_r, vl, vr)
		last_l = vl
		last_r = vr
	_commit_flat(root, node_name, st, color)


func _build_dock(root: Node3D) -> void:
	var wood: Color = Color(0.45, 0.30, 0.16)
	var c: Vector3 = _lake_center()
	var radius: float = _lake_radius()
	var mid: float = c.x + radius * 1.02
	var length: float = radius * 0.3
	_box(root, Vector3(mid, 0.8, c.z), Vector3(length, 0.3, 6.0), wood)
	for i in range(7):
		var x: float = mid - length * 0.5 + 1.0 + i * (length - 2.0) / 6.0
		for side: float in [-2.6, 2.6]:
			_box(root, Vector3(x, -1.5, c.z + side), Vector3(0.5, 5.0, 0.5), wood, false, 300.0)
			_box(root, Vector3(x, 1.5, c.z + side), Vector3(0.25, 1.2, 0.25), wood, false, 200.0, false)
	_box(root, Vector3(mid - length * 0.5 + 2.0, 0.8, c.z), Vector3(5.0, 0.32, 12.0), wood)


func _build_lake_road(root: Node3D, world_seed: int, terrain: TerrainB) -> void:
	var c: Vector3 = _lake_center()
	var from: Vector2 = Vector2(c.x + _lake_radius() * 1.16, c.z)
	var edge: float = _city_edge()
	var to: Vector2 = Vector2(clampf(from.x, -edge, edge), clampf(from.y, -edge, edge))
	_ribbon(root, "LakeRoad", from, to, 7.0, Color(0.42, 0.34, 0.23), world_seed, terrain)


func _build_gate_road(root: Node3D, world_seed: int, terrain: TerrainB) -> void:
	var from: Vector3 = _mp(-8, 180)
	var edge: float = _city_edge()
	var to: Vector2 = Vector2(clampf(from.x, -edge, edge), clampf(from.z, -edge, edge))
	var corner: Vector2 = Vector2(minf(from.x, maxf(edge, from.x - 50.0)), from.z)
	_ribbon(root, "GateRoad", Vector2(from.x, from.z), corner, 11.0, Color(0.19, 0.19, 0.20), world_seed, terrain)
	_ribbon(root, "GateRoadCity", corner, to, 11.0, Color(0.19, 0.19, 0.20), world_seed, terrain)


func _build_tower(root: Node3D, at: Vector2, world_seed: int, terrain: TerrainB) -> void:
	var h: float = terrain.sample_height(at.x, at.y, world_seed)
	_towers.append(Vector3(at.x, h, at.y))
	var wood: Color = Color(0.40, 0.27, 0.15)
	for ox: float in [-2.5, 2.5]:
		for oz: float in [-2.5, 2.5]:
			_box(root, Vector3(at.x + ox, h + 6.0, at.y + oz), Vector3(0.5, 20.0, 0.5), wood, true, TOWER_RANGE)
	_box(root, Vector3(at.x, h + 16.0, at.y), Vector3(8.0, 0.5, 8.0), wood, true, TOWER_RANGE)
	_box(root, Vector3(at.x, h + 20.0, at.y), Vector3(9.0, 0.6, 9.0), Color(0.45, 0.14, 0.10), true, TOWER_RANGE)
	for ox: float in [-3.5, 3.5]:
		for oz: float in [-3.5, 3.5]:
			_box(root, Vector3(at.x + ox, h + 18.0, at.y + oz), Vector3(0.3, 3.6, 0.3), wood, false, 400.0)


# ---------- Markas militer ----------

func _tank(root: Node3D, pos: Vector3) -> void:
	var body: StaticBody3D = StaticBody3D.new()
	body.position = pos + Vector3(0.0, 5.0, 0.0)
	body.collision_layer = 1
	body.collision_mask = 0
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.mesh = _cylinder(9.0, 10.0, Color(0.70, 0.12, 0.09), -1.0, 16)
	_set_range(mi, BUILDING_RANGE)
	body.add_child(mi)
	var shape: CylinderShape3D = CylinderShape3D.new()
	shape.radius = 9.0
	shape.height = 10.0
	var col: CollisionShape3D = CollisionShape3D.new()
	col.shape = shape
	body.add_child(col)
	root.add_child(body)


func _barrack(root: Node3D, p: Vector3) -> void:
	_box(root, p + Vector3(0, 4.0, 0), Vector3(40.0, 8.0, 20.0), Color(0.36, 0.42, 0.26), true, BUILDING_RANGE)
	_box(root, p + Vector3(0, 8.4, 0), Vector3(42.0, 0.8, 22.0), Color(0.22, 0.24, 0.20), false, BUILDING_RANGE)
	for i in range(6):
		_box(root, p + Vector3(-15.0 + i * 6.0, 4.5, 10.1), Vector3(2.5, 2.0, 0.2), Color(0.10, 0.18, 0.25), false, 250.0, false)


func _hangar(root: Node3D, p: Vector3) -> void:
	var wall: Color = Color(0.38, 0.40, 0.34)
	var dark: Color = Color(0.22, 0.24, 0.20)
	for side: float in [-21.5, 21.5]:
		_box(root, p + Vector3(side, 5.0, 0), Vector3(1.0, 10.0, 30.0), wall, true, BUILDING_RANGE)
	_box(root, p + Vector3(0, 5.0, 14.5), Vector3(42.0, 10.0, 1.0), wall, true, BUILDING_RANGE)
	_box(root, p + Vector3(0, 10.4, 0), Vector3(45.0, 0.8, 31.0), dark, true, BUILDING_RANGE)
	_box(root, p + Vector3(0, 11.4, 0), Vector3(30.0, 1.2, 31.0), dark, true, BUILDING_RANGE)
	_box(root, p + Vector3(0, 0.07, -23.0), Vector3(30.0, 0.03, 1.0), Color(1.0, 0.8, 0.1), false, 250.0, false)


func _build_military(root: Node3D) -> void:
	var concrete: Color = Color(0.52, 0.52, 0.50)
	var gravel: Color = Color(0.50, 0.46, 0.38)
	var wall: Color = Color(0.38, 0.40, 0.34)
	var dark: Color = Color(0.22, 0.24, 0.20)
	var white: Color = Color(0.96, 0.96, 0.92)
	var r: Rect2 = get_military_bounds()
	var big: bool = r.size.x >= 480.0
	var mid: Vector3 = _mp(180, 180)
	_box(root, mid + Vector3(0, -0.01, 0), Vector3(r.size.x, 0.08, r.size.y), concrete, false, 0.0, false)
	# Penyangga kerikil berupa empat pita di luar pagar, tidak menumpuk beton (bebas z-fighting).
	for dz: float in [-r.size.y * 0.5 - 4.0, r.size.y * 0.5 + 4.0]:
		_box(root, mid + Vector3(0, 0.0, dz), Vector3(r.size.x + 16.0, 0.08, 8.0), gravel, false, 0.0, false)
	for dx: float in [-r.size.x * 0.5 - 4.0, r.size.x * 0.5 + 4.0]:
		_box(root, mid + Vector3(dx, 0.0, 0), Vector3(8.0, 0.08, r.size.y), gravel, false, 0.0, false)
	# Jalan dalam base dari gerbang barat
	var road_len: float = r.size.x * 0.5
	_box(root, Vector3(r.position.x + road_len * 0.5, _mil_y + 0.05, mid.z), Vector3(road_len, 0.03, 12.0), Color(0.18, 0.18, 0.19), false, 0.0, false)
	# Perimeter, gerbang 30 m di sisi barat
	_box(root, Vector3(mid.x, _mil_y + 1.75, r.position.y), Vector3(r.size.x, 3.5, 1.0), wall)
	_box(root, Vector3(mid.x, _mil_y + 1.75, r.end.y), Vector3(r.size.x, 3.5, 1.0), wall)
	_box(root, Vector3(r.end.x, _mil_y + 1.75, mid.z), Vector3(1.0, 3.5, r.size.y), wall)
	var part: float = (r.size.y - 30.0) * 0.5
	_box(root, Vector3(r.position.x, _mil_y + 1.75, r.position.y + part * 0.5), Vector3(1.0, 3.5, part), wall)
	_box(root, Vector3(r.position.x, _mil_y + 1.75, r.end.y - part * 0.5), Vector3(1.0, 3.5, part), wall)
	for dz: float in [-16.0, 16.0]:
		_box(root, Vector3(r.position.x, _mil_y + 3.0, mid.z + dz), Vector3(3.0, 6.0, 3.0), Color(0.85, 0.65, 0.10), true, 500.0)
	# Pos gerbang dan barikade zig-zag di luar
	_box(root, Vector3(r.position.x + 6.0, _mil_y + 2.0, mid.z - 24.0), Vector3(8.0, 4.0, 8.0), concrete, true, TOWER_RANGE)
	_box(root, Vector3(r.position.x + 6.0, _mil_y + 4.3, mid.z - 24.0), Vector3(10.0, 0.6, 10.0), dark, false, TOWER_RANGE)
	for i in range(4):
		var side: float = -5.0 if i % 2 == 0 else 5.0
		_box(root, Vector3(r.position.x - 12.0 - i * 9.0, _mil_y + 0.6, mid.z + side), Vector3(1.2, 1.2, 6.0), concrete, true, 400.0)
	# Barak
	for u: float in [60.0, 120.0, 180.0, 240.0]:
		_barrack(root, _mp(u, 28))
	# Hanggar terbuka menghadap utara (-Z), drone bisa masuk
	_hangar(root, _mp(130, 331))
	_hangar(root, _mp(200, 331))
	if big:
		_hangar(root, _mp(262, 331))
	# Menara jaga di empat sudut
	for p: Vector2 in [r.position + Vector2(8, 8), Vector2(r.end.x - 8.0, r.position.y + 8.0), Vector2(r.position.x + 8.0, r.end.y - 8.0), r.end - Vector2(8, 8)]:
		_towers.append(Vector3(p.x, _mil_y, p.y))
		for ox: float in [-2.0, 2.0]:
			for oz: float in [-2.0, 2.0]:
				_box(root, Vector3(p.x + ox, _mil_y + 5.0, p.y + oz), Vector3(0.4, 10.0, 0.4), dark, true, TOWER_RANGE)
				_box(root, Vector3(p.x + ox, _mil_y + 11.8, p.y + oz), Vector3(0.25, 2.8, 0.25), dark, false, 350.0)
		_box(root, Vector3(p.x, _mil_y + 10.2, p.y), Vector3(6.0, 0.5, 6.0), wall, true, TOWER_RANGE)
		_box(root, Vector3(p.x, _mil_y + 13.4, p.y), Vector3(7.0, 0.5, 7.0), dark, true, TOWER_RANGE)
	# Depot bahan bakar
	for v: float in [50.0, 80.0, 110.0]:
		_tank(root, _mp(332, v))
	if big:
		for v: float in [140.0, 170.0]:
			_tank(root, _mp(332, v))
	# Helipad H dengan lingkaran dan lampu tepi
	var hp: Vector3 = _mp(305, 330)
	var pad: MeshInstance3D = MeshInstance3D.new()
	pad.mesh = _cylinder(18.0, 0.1, Color(0.20, 0.21, 0.22), -1.0, 32)
	pad.position = hp + Vector3(0, 0.06, 0)
	pad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_set_range(pad, BUILDING_RANGE)
	root.add_child(pad)
	for ox: float in [-5.0, 5.0]:
		_box(root, hp + Vector3(ox, 0.13, 0), Vector3(2.0, 0.05, 16.0), white, false, 500.0, false)
	_box(root, hp + Vector3(0, 0.13, 0), Vector3(8.0, 0.05, 2.0), white, false, 500.0, false)
	for i in range(16):
		var a: float = TAU * i / 16
		_box(root, hp + Vector3(cos(a) * 17.0, 0.3, sin(a) * 17.0), Vector3(0.6, 0.4, 0.6), Color(1.0, 0.75, 0.1), false, 250.0, false)
	# Bunker, pos radar, menara radar berputar
	_box(root, _mp(45, 332, 2.5), Vector3(30.0, 5.0, 24.0), wall, true, BUILDING_RANGE)
	_box(root, _mp(335, 245, 2.0), Vector3(18.0, 4.0, 14.0), wall, true, BUILDING_RANGE)
	_box(root, _mp(275, 25, 2.0), Vector3(10.0, 4.0, 8.0), concrete, true, TOWER_RANGE)
	_box(root, _mp(275, 25, 4.6), Vector3(3.0, 1.2, 3.0), dark, false, 350.0)
	_box(root, _mp(332, 22, 12.0), Vector3(5.0, 24.0, 5.0), concrete, true, BUILDING_RANGE)
	var radar: Spinner = Spinner.new()
	radar.position = _mp(332, 22, 26.0)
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
	const CHUNK: float = 180.0
	const CHUNK_MARGIN: float = 35.0

	var _root: Node3D
	var _seed: int = 0
	var _terrain: TerrainB
	var _assets: Dictionary = {}
	var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
	var _noise: FastNoiseLite = FastNoiseLite.new()
	var _river: Script
	var _layout: Script = null
	var _has_weights: bool = false
	var _has_road: bool = false
	var _phase: int = 0
	var _attempts: int = 0
	var _count: int = 0
	var _half: float = 1024.0
	var _tree_target: int = 850
	var _cells: Dictionary = {}
	var _broad: Dictionary = {}
	var _bodies: Dictionary = {}
	var _tree_shape: CylinderShape3D = CylinderShape3D.new()

	func setup(root: Node3D, world_seed: int, terrain: TerrainB, assets: Dictionary) -> void:
		_root = root
		_seed = world_seed
		_terrain = terrain
		_assets = assets
		_rng.seed = world_seed + 202
		_noise.seed = world_seed + 77
		_noise.frequency = 0.011
		_river = load("res://scripts/world/terrain_chunk_builder.gd") as Script
		_layout = assets["layout"]
		if _layout != null:
			for info: Dictionary in _layout.get_script_method_list():
				if info["name"] == "get_weights":
					_has_weights = true
				elif info["name"] == "get_road_factor":
					_has_road = true
		_half = float(assets["half"]) - 14.0
		_tree_target = clampi(int(1100.0 * pow(float(assets["half"]) / 1024.0, 1.2)), 1100, 1900)
		_tree_shape.radius = 0.6
		_tree_shape.height = 8.0
		# Gugus di sekitar spawn dibuat langsung agar ada collider sejak frame pertama.
		var spawn: Vector2 = assets["spawn"]
		while _count < 60 and _attempts < 400:
			_attempts += 1
			var a: float = _rng.randf() * TAU
			var r: float = _rng.randf_range(16.0, 70.0)
			_try_tree(spawn.x + cos(a) * r, spawn.y + sin(a) * r, true)
		_flush_trees()
		_attempts = 0

	func _process(_delta: float) -> void:
		var start: int = Time.get_ticks_usec()
		while _phase < 3 and Time.get_ticks_usec() - start < FRAME_BUDGET_USEC:
			match _phase:
				0: _step_tree()
				1: _step_bush()
				2: _step_rock()
		if _phase >= 3:
			_root.set_meta("scatter_done", true)
			set_process(false)

	func _next_phase() -> void:
		_phase += 1
		_attempts = 0
		_count = 0

	# Kepadatan 0..1: meadow/suburb jarang, hutan lebat, menipis ke sabana/gurun.
	func _density(x: float, z: float) -> float:
		if _has_weights:
			var w: Dictionary = _layout.call("get_weights", x, z)
			var d: float = float(w.get("forest", 0.0)) + float(w.get("wetland", 0.0)) * 0.3
			d += float(w.get("rural", 0.0)) * 0.16 + float(w.get("suburb", 0.0)) * 0.07 + float(w.get("savanna", 0.0)) * 0.04
			var blocked: float = float(w.get("city", 0.0)) + float(w.get("desert", 0.0)) + float(w.get("lake", 0.0)) + float(w.get("military", 0.0))
			return clampf(d * (1.0 - blocked), 0.0, 1.0)
		var edge: float = maxf(-x, -z) + _noise.get_noise_2d(x * 0.5, z * 0.5) * 70.0
		return lerpf(0.07, 1.0, smoothstep(190.0, 440.0, edge))

	func _blocked(x: float, z: float) -> bool:
		if absf(x) > _half or absf(z) > _half:
			return true
		var p: Vector2 = Vector2(x, z)
		var desert: Rect2 = _assets["desert"]
		if desert.grow(20.0).has_point(p):
			return true
		var city: float = _assets["city_clear"]
		if absf(x) < city and absf(z) < city:
			return true
		var mil: Rect2 = _assets["military"]
		if mil.grow(30.0).has_point(p):
			return true
		var lake: Vector3 = _assets["lake"]
		var radius: float = _assets["lake_radius"]
		if p.distance_to(Vector2(lake.x, lake.z)) < radius * 1.27:
			return true
		# Koridor jalan menuju dermaga.
		if x > lake.x and x < -city + 20.0 and absf(z - lake.z) < 10.0:
			return true
		if _has_road and float(_layout.call("get_road_factor", x, z)) > 0.1:
			return true
		var spawn: Vector2 = _assets["spawn"]
		return p.distance_to(spawn) < 16.0 or float(_river.call("river_distance", x, z)) < 32.0

	# Tinggi tanah bila lokasi layak ditanami, atau -INF.
	func _spot(x: float, z: float) -> float:
		if _blocked(x, z):
			return -INF
		var h: float = _terrain.sample_height(x, z, _seed)
		if h < 1.2 or h > 95.0 or _terrain.sample_normal(x, z, _seed).y <= 0.75:
			return -INF
		return h

	func _step_tree() -> void:
		if _count >= _tree_target or _attempts >= 30000:
			_flush_trees()
			_next_phase()
			return
		_attempts += 1
		_try_tree(_rng.randf_range(-_half, _half), _rng.randf_range(-_half, _half), false)

	func _try_tree(x: float, z: float, forced: bool) -> void:
		# Penolakan murah dulu, sampling terrain belakangan.
		if not forced:
			var clump: float = 0.75 + _noise.get_noise_2d(x, z) * 0.7
			if _rng.randf() > _density(x, z) * clump:
				return
		var h: float = _spot(x, z)
		if h == -INF:
			return
		var s: float = _rng.randf_range(0.75, 1.45)
		var basis: Basis = Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3(s, s, s))
		var t: Transform3D = Transform3D(basis, Vector3(x, h - 0.3, z))
		var key: Vector2i = _key(x, z)
		var broad: bool = _noise.get_noise_2d(x * 0.6 + 900.0, z * 0.6) > 0.02
		var group: Dictionary = _broad if broad else _cells
		_add(group, t)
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

	func _step_bush() -> void:
		if _count >= _tree_target or _attempts >= 20000:
			_flush(_cells, _assets["bush"], 240.0, false)
			_next_phase()
			return
		_attempts += 1
		var x: float = _rng.randf_range(-_half, _half)
		var z: float = _rng.randf_range(-_half, _half)
		if _rng.randf() > _density(x, z):
			return
		var h: float = _spot(x, z)
		if h == -INF:
			return
		var s: float = _rng.randf_range(0.6, 1.5)
		_add(_cells, Transform3D(Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3(s, s, s)), Vector3(x, h - 0.1, z)))
		_count += 1

	func _step_rock() -> void:
		if _count >= ROCK_COUNT + 100 or _attempts >= 8000:
			_flush(_cells, _assets["rock"], 500.0, true)
			_flush(_broad, _assets["rock"], 260.0, false)
			_next_phase()
			return
		_attempts += 1
		var x: float = _rng.randf_range(-_half, _half)
		var z: float = _rng.randf_range(-_half, _half)
		if _density(x, z) < 0.4 or _blocked(x, z):
			return
		var h: float = _terrain.sample_height(x, z, _seed)
		if h < 1.5:
			return
		var size: Vector3 = Vector3(_rng.randf_range(0.6, 4.0), _rng.randf_range(0.5, 3.0), _rng.randf_range(0.6, 4.0))
		var basis: Basis = Basis(Vector3.UP, _rng.randf() * TAU) * Basis.from_scale(size)
		var xform: Transform3D = Transform3D(basis, Vector3(x, h, z))
		if maxf(size.x, maxf(size.y, size.z)) < 2.2:
			_add(_broad, xform)
		else:
			_add(_cells, xform)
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

	func _key(x: float, z: float) -> Vector2i:
		return Vector2i(floori(x / CHUNK), floori(z / CHUNK))

	func _add(group: Dictionary, t: Transform3D) -> void:
		var key: Vector2i = _key(t.origin.x, t.origin.z)
		if not group.has(key):
			group[key] = []
		group[key].append(t)

	func _flush_trees() -> void:
		_flush(_cells, _assets["pine"], 620.0, true)
		_flush(_broad, _assets["broad"], 620.0, true)

	# Ubah isi grup menjadi MultiMesh per petak, lalu kosongkan.
	func _flush(group: Dictionary, mesh: Mesh, view_range: float, shadows: bool) -> void:
		for key: Vector2i in group:
			var list: Array = group[key]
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
		group.clear()
