class_name ForestWaterBuilder
extends RefCounted
# Akun 6 - hutan Indonesia, candi, danau tropis, pantai, dermaga, menara, markas militer.
# Ukuran dan posisi mengikuti BiomeLayout bila ada; jika belum, mengikuti terrain lama.

const TerrainB := preload("res://scripts/world/terrain_chunk_builder.gd")
const TERRAIN_PATH: String = "res://scripts/world/terrain_chunk_builder.gd"
const LAYOUT_PATH: String = "res://scripts/world/biome_layout.gd"
const TREE_COUNT: int = 3600
const ROCK_COUNT: int = 220
const FOREST_SPAWN: Vector2 = Vector2(-430.0, -390.0)
const FOREST_BOUNDS: Rect2 = Rect2(-980.0, -980.0, 660.0, 660.0)
const MIL_Y: float = 4.0
const LAKE_CENTER: Vector3 = Vector3(-480.0, 0.0, 320.0)
const LAKE_RADIUS: float = 170.0
const WATER_RADIUS: float = 194.0
const FRAME_BUDGET_USEC: int = 4000
const WATER_RANGE: float = 280.0
const BUILDING_RANGE: float = 420.0
const TOWER_RANGE: float = 400.0
const SHORE_SEGMENTS: int = 128
const CANDI_FALLBACK: Vector2 = Vector2(-560.0, -330.0)
const CANDI_CLEAR_RADIUS: float = 56.0
const ROAD_LIMIT: float = 0.15
const APRON_RECT: Rect2 = Rect2(640.0, 780.0, 320.0, 75.0)
const APRON_MARGIN: float = 8.0
const COAST_Z: float = 1250.0

const WATER_SHADER: String = """
shader_type spatial;
render_mode cull_back, diffuse_lambert, specular_disabled;
uniform vec3 deep_color : source_color = vec3(0.02, 0.17, 0.38);
uniform vec3 shallow_color : source_color = vec3(0.10, 0.62, 0.62);
uniform vec3 sky_color : source_color = vec3(0.45, 0.66, 0.80);
uniform vec3 foam_color : source_color = vec3(0.82, 0.90, 0.90);
varying vec3 wpos;
void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}
void fragment() {
	float w = sin((wpos.x + wpos.z) * 0.35 + TIME * 1.4);
	NORMAL = normalize((VIEW_MATRIX * vec4(w * 0.05, 1.0, w * 0.03, 0.0)).xyz);
	float f = 1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0);
	float edge = smoothstep(0.50, 0.97, UV.x);
	float foam = smoothstep(0.945, 0.98, UV.x + w * 0.014) * (1.0 - smoothstep(1.02, 1.06, UV.x));
	vec3 water = mix(mix(deep_color, shallow_color, edge), sky_color, f * f * 0.65);
	ALBEDO = mix(water, foam_color, foam * 0.75);
	ROUGHNESS = 0.3;
}
"""

var _mats: Dictionary = {}
var _box_meshes: Dictionary = {}
var _box_shapes: Dictionary = {}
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
	_build_lake_life(root, world_seed, terrain, shore)
	var candi_path: PackedVector2Array = _build_candi(root, world_seed, terrain)
	var k: float = _world_scale()
	_build_tower(root, Vector2(-640.0, -520.0) * k, world_seed, terrain)
	_build_tower(root, Vector2(520.0, -600.0) * k, world_seed, terrain)
	_build_military(root)
	_build_military_extras(root)

	# Vegetasi dan batu dicicil per frame agar load tidak freeze.
	var scatter: Scatter = Scatter.new()
	scatter.name = "Scatter"
	scatter.setup(root, world_seed, terrain, {
		"pine": _pine_mesh(),
		"broad": _broadleaf_mesh(),
		"jati": _jati_mesh(),
		"beringin": _beringin_mesh(),
		"bush": _bush_mesh(),
		"fern": _fern_mesh(),
		"grass": _grass_mesh(),
		"flower": _flower_mesh(),
		"candi": _candi_center(),
		"candi_path": candi_path,
		"towers": _towers.duplicate(),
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
		"candi": _candi_center(),
		"lake_beach": _lake_beach(),
		"dock": Vector3(lc.x + _lake_radius() * 1.02, 0.8, lc.z)
	}


func get_lake_info() -> Dictionary:
	return {"center": _lake_center(), "radius": _lake_radius(), "surface_y": 0.0}


func get_military_bounds() -> Rect2:
	return _layout_const("MILITARY_RECT", Rect2(300.0, 160.0, 360.0, 360.0))


# v3.0: kosong agar ImpactDamageSystem memakai TankActor.military_patrol_loops() resmi.
func get_tank_patrol_routes() -> Array:
	return []


# True bila tapak benda (pusat + ukuran XZ) menyentuh apron pesawat tempur.
func _on_apron(p: Vector3, size: Vector2) -> bool:
	var apron: Rect2 = _layout_const("AIRBASE_APRON_RECT", APRON_RECT)
	return apron.grow(APRON_MARGIN).intersects(Rect2(Vector2(p.x, p.z) - size * 0.5, size), true)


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


func _candi_center() -> Vector2:
	return _layout_const("CANDI_CENTER", CANDI_FALLBACK)


func _lake_beach() -> Vector2:
	var c: Vector3 = _lake_center()
	return _layout_const("LAKE_BEACH", Vector2(c.x + _lake_radius(), c.z + 60.0))


# Memakai get_road_info() bila sudah ada, jika belum memakai get_road_factor().
func _road_factor(x: float, z: float) -> float:
	var probe: RoadProbe = RoadProbe.new()
	probe.setup(_get_layout())
	return probe.factor(x, z)


# Titik terdekat di jalan raya dari sebuah posisi.
func _nearest_road_point(p: Vector2) -> Vector2:
	var layout: Script = _get_layout()
	var best: Vector2 = Vector2.ZERO
	var best_d: float = INF
	if layout == null:
		return best
	var lines: Array = layout.call("get_highways")
	for raw_line: Variant in lines:
		var line := PackedVector2Array()
		if raw_line is Dictionary:
			var pts: Variant = raw_line.get("points", PackedVector2Array())
			if pts is PackedVector2Array:
				line = pts
			elif pts is Array:
				for pt: Variant in pts:
					if pt is Vector2:
						line.append(pt)
		elif raw_line is PackedVector2Array:
			line = raw_line
		if line.size() < 2:
			continue
		for i in range(line.size() - 1):
			var q: Vector2 = Geometry2D.get_closest_point_to_segment(p, line[i], line[i + 1])
			var d: float = p.distance_squared_to(q)
			if d < best_d:
				best_d = d
				best = q
	return best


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
		m.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
		_mats[key] = m
	return _mats[key]


func _vertex_mat() -> StandardMaterial3D:
	if _vmat == null:
		_vmat = StandardMaterial3D.new()
		_vmat.vertex_color_use_as_albedo = true
		_vmat.vertex_color_is_srgb = true
		_vmat.roughness = 0.95
		_vmat.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	return _vmat


func _set_range(node: GeometryInstance3D, view_range: float) -> void:
	node.visibility_range_end = view_range
	node.visibility_range_end_margin = 50.0 if view_range >= 500.0 else 20.0


func _box(parent: Node3D, pos: Vector3, size: Vector3, color: Color, solid: bool = true, view_range: float = 0.0, shadow: bool = true) -> Node3D:
	var mkey: Array = [size, color]
	if not _box_meshes.has(mkey):
		var made: BoxMesh = BoxMesh.new()
		made.size = size
		made.material = _mat(color)
		_box_meshes[mkey] = made
	var mesh: BoxMesh = _box_meshes[mkey]
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.mesh = mesh
	if view_range <= 0.0:
		view_range = 320.0 + maxf(size.x, size.z) * 0.5
	_set_range(mi, view_range)
	if not shadow or maxf(size.x, maxf(size.y, size.z)) < 8.0:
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
	if not _box_shapes.has(size):
		var made_shape: BoxShape3D = BoxShape3D.new()
		made_shape.size = size
		_box_shapes[size] = made_shape
	var col: CollisionShape3D = CollisionShape3D.new()
	col.shape = _box_shapes[size]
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


# Primitif kotak untuk _compose().
func _pbox(pos: Vector3, size: Vector3, color: Color, yaw: float = 0.0) -> Array:
	var mesh: BoxMesh = BoxMesh.new()
	mesh.size = size
	return [mesh, Transform3D(Basis(Vector3.UP, yaw), pos), color]


# Daun/pelepah pipih: berpangkal di origin, mengarah ke yaw dengan sudut pitch.
func _blade(origin: Vector3, yaw: float, pitch: float, length: float, width: float, color: Color) -> Array:
	var rot: Basis = Basis(Vector3.UP, yaw) * Basis(Vector3(0.0, 0.0, 1.0), pitch - PI * 0.5)
	var dir: Vector3 = rot * Vector3.UP
	var xf: Transform3D = Transform3D(rot * Basis.from_scale(Vector3(0.22, 1.0, 1.0)), origin + dir * length * 0.5)
	return [_cone(width, length, 0.0, 4), xf, color]


# Silinder yang membentang dari titik a ke b.
func _limb(a: Vector3, b: Vector3, bottom: float, top: float, color: Color) -> Array:
	var d: Vector3 = b - a
	var up: Vector3 = d.normalized()
	var rot: Basis = Basis.IDENTITY
	var axis: Vector3 = Vector3.UP.cross(up)
	if axis.length() > 0.001:
		rot = Basis(axis.normalized(), Vector3.UP.angle_to(up))
	return [_cone(bottom, d.length(), top, 6), Transform3D(rot, (a + b) * 0.5), color]


func _jati_mesh() -> ArrayMesh:
	var bark: Color = Color(0.43, 0.30, 0.18)
	return _compose([
		_limb(Vector3.ZERO, Vector3(0.0, 8.5, 0.0), 0.45, 0.28, bark),
		_limb(Vector3(0.0, 5.8, 0.0), Vector3(2.0, 8.0, 0.4), 0.2, 0.1, bark),
		_limb(Vector3(0.0, 6.4, 0.0), Vector3(-1.8, 8.6, -0.5), 0.2, 0.1, bark),
		[_sphere(7, 3), _at(Vector3(0.0, 8.4, 0.0), Vector3(3.9, 1.1, 3.9)), Color(0.24, 0.42, 0.12)],
		[_sphere(7, 3), _at(Vector3(0.4, 9.9, -0.3), Vector3(3.0, 1.0, 3.0), 0.5), Color(0.29, 0.48, 0.14)],
		[_sphere(6, 3), _at(Vector3(-0.2, 11.2, 0.2), Vector3(1.9, 0.9, 1.9), 1.0), Color(0.36, 0.55, 0.17)]
	])


func _beringin_mesh() -> ArrayMesh:
	var bark: Color = Color(0.37, 0.29, 0.21)
	var parts: Array = [
		_limb(Vector3.ZERO, Vector3(0.0, 6.5, 0.0), 1.5, 0.9, bark),
		[_sphere(8, 4), _at(Vector3(0.0, 9.0, 0.0), Vector3(7.2, 3.0, 7.2)), Color(0.10, 0.30, 0.12)],
		[_sphere(7, 3), _at(Vector3(4.2, 8.0, 1.5), Vector3(4.2, 2.2, 4.2), 0.6), Color(0.13, 0.34, 0.13)],
		[_sphere(7, 3), _at(Vector3(-3.8, 8.2, -2.2), Vector3(4.4, 2.3, 4.4), 1.4), Color(0.09, 0.27, 0.11)],
		[_sphere(6, 3), _at(Vector3(0.5, 11.4, -0.5), Vector3(4.0, 1.8, 4.0), 0.3), Color(0.16, 0.38, 0.14)]
	]
	for i in range(7):
		var a: float = TAU * i / 7.0 + 0.3
		var r: float = 2.6 + 1.6 * float(i % 3)
		var foot: Vector3 = Vector3(cos(a) * r, 0.0, sin(a) * r)
		parts.append(_limb(foot, Vector3(cos(a) * r * 0.85, 7.6, sin(a) * r * 0.85), 0.16, 0.09, Color(0.46, 0.37, 0.26)))
		parts.append(_limb(Vector3(cos(a) * 0.9, 0.0, sin(a) * 0.9), Vector3(cos(a) * 0.4, 3.0, sin(a) * 0.4), 0.45, 0.15, bark))
	return _compose(parts)


func _fern_mesh() -> ArrayMesh:
	var parts: Array = []
	for i in range(8):
		var yaw: float = TAU * i / 8.0
		var shade: float = 0.04 * float(i % 3)
		parts.append(_blade(Vector3(0.0, 0.15, 0.0), yaw, 0.45 + 0.2 * float(i % 2), 1.7, 0.38, Color(0.14 + shade, 0.42 + shade, 0.12)))
	return _compose(parts)


func _grass_mesh() -> ArrayMesh:
	var parts: Array = []
	for i in range(7):
		var yaw: float = TAU * i / 7.0
		var origin: Vector3 = Vector3(cos(yaw) * 0.25, 0.0, -sin(yaw) * 0.25)
		parts.append(_blade(origin, yaw, 1.05 + 0.12 * float(i % 3), 1.0 + 0.2 * float(i % 2), 0.11, Color(0.30, 0.52 + 0.03 * float(i % 3), 0.13)))
	return _compose(parts)


func _flower_mesh() -> ArrayMesh:
	var parts: Array = []
	var petals: Array[Color] = [Color(0.95, 0.20, 0.25), Color(1.0, 0.82, 0.12), Color(0.93, 0.93, 0.95), Color(0.75, 0.30, 0.85), Color(1.0, 0.50, 0.10)]
	for i in range(5):
		var a: float = TAU * i / 5.0
		var top: Vector3 = Vector3(cos(a) * 0.45, 0.5 + 0.1 * float(i % 3), sin(a) * 0.45)
		parts.append(_limb(Vector3(top.x * 0.5, 0.0, top.z * 0.5), top, 0.035, 0.025, Color(0.20, 0.45, 0.14)))
		parts.append([_sphere(5, 2), _at(top, Vector3(0.17, 0.09, 0.17)), petals[i]])
	return _compose(parts)


# Kelapa melengkung: batang condong ke +X lokal.
func _palm_mesh() -> ArrayMesh:
	var parts: Array = []
	var prev: Vector3 = Vector3.ZERO
	for i in range(1, 6):
		var t: float = i / 5.0
		var p: Vector3 = Vector3(3.6 * t * t, 9.5 * t, 0.0)
		parts.append(_limb(prev, p, 0.42 - 0.035 * i, 0.39 - 0.035 * i, Color(0.47, 0.37, 0.23) if i % 2 == 0 else Color(0.40, 0.31, 0.19)))
		prev = p
	for i in range(9):
		var yaw: float = TAU * i / 9.0
		var pitch: float = 0.35 + 0.15 * float(i % 3)
		var mid: Vector3 = prev + Vector3(cos(yaw) * cos(pitch), sin(pitch), -sin(yaw) * cos(pitch)) * 2.3
		parts.append(_blade(prev, yaw, pitch, 2.7, 0.55, Color(0.17, 0.45, 0.14)))
		parts.append(_blade(mid, yaw, -0.55, 2.8, 0.55, Color(0.23, 0.52, 0.16)))
	for i in range(5):
		var a: float = TAU * i / 5.0
		parts.append([_sphere(6, 3), _at(prev + Vector3(cos(a) * 0.45, -0.45, sin(a) * 0.45), Vector3.ONE * 0.36), Color(0.45, 0.42, 0.13)])
	return _compose(parts)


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
	var end_z: float = minf(half, float(_layout_const("COAST_Z", COAST_Z)) + 10.0)
	var origin: Vector3 = Vector3(center.x, 0.0, (z + end_z) * 0.5)
	while z < end_z:
		var z2: float = minf(z + 8.0, end_z)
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
	if water.mesh != null:
		var ext: Vector3 = water.mesh.get_aabb().size
		_set_range(water, WATER_RANGE + maxf(ext.x, ext.z) * 0.5)
	root.add_child(water)


func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	for v: Vector3 in [a, b, c, b, d, c]:
		st.add_vertex(v)


func _commit_flat(root: Node3D, node_name: String, st: SurfaceTool, color: Color) -> void:
	var mesh: ArrayMesh = st.commit()
	if mesh == null or mesh.get_surface_count() == 0:
		return
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = mesh
	var key: String = color.to_html() + "_ds"
	if not _mats.has(key):
		var made: StandardMaterial3D = _mat(color).duplicate()
		made.cull_mode = BaseMaterial3D.CULL_DISABLED
		_mats[key] = made
	var mat: StandardMaterial3D = _mats[key]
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
	_set_range(node, minf(view_range, 360.0))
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
		_scatter_multimesh(root, reed, reeds, center, 220.0)
		_scatter_multimesh(root, cattail, tails, center, 220.0)
		_scatter_multimesh(root, pebble, pebbles, center, 200.0)
		_scatter_multimesh(root, stone, stones, center, 300.0)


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


# Mesh gabungan + collider kotak dalam satu StaticBody.
func _solid(root: Node3D, node_name: String, parts: Array, pos: Vector3, boxes: Array, view_range: float, yaw: float = 0.0) -> StaticBody3D:
	var body: StaticBody3D = StaticBody3D.new()
	body.name = node_name
	body.position = pos
	body.rotation.y = yaw
	body.collision_layer = 1
	body.collision_mask = 0
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.mesh = _compose(parts)
	_set_range(mi, view_range)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	body.add_child(mi)
	for item: Array in boxes:
		var shape: BoxShape3D = BoxShape3D.new()
		shape.size = item[1]
		var col: CollisionShape3D = CollisionShape3D.new()
		col.shape = shape
		col.position = item[0]
		body.add_child(col)
	root.add_child(body, true)
	return body


# ---------- Kehidupan danau ----------

func _build_lake_life(root: Node3D, world_seed: int, terrain: TerrainB, shore: PackedFloat32Array) -> void:
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = world_seed + 606
	var c: Vector3 = _lake_center()
	var script: Script = load(TERRAIN_PATH) as Script
	var probe: RoadProbe = RoadProbe.new()
	probe.setup(_get_layout())
	var palm: ArrayMesh = _palm_mesh()
	var grass: ArrayMesh = _grass_mesh()
	var flower: ArrayMesh = _flower_mesh()
	var nut: SphereMesh = _sphere(6, 3)
	nut.material = _mat(Color(0.36, 0.25, 0.11))
	var trunks: StaticBody3D = StaticBody3D.new()
	trunks.name = "PalmColliders"
	trunks.collision_layer = 1
	trunks.collision_mask = 0
	root.add_child(trunks)
	var trunk_shape: CylinderShape3D = CylinderShape3D.new()
	trunk_shape.radius = 0.45
	trunk_shape.height = 4.0
	var per_sector: int = SHORE_SEGMENTS / 8
	for sector in range(8):
		var palms: Array[Transform3D] = []
		var nuts: Array[Transform3D] = []
		var grasses: Array[Transform3D] = []
		var flowers: Array[Transform3D] = []
		for n in range(per_sector):
			var i: int = sector * per_sector + n
			var a: float = TAU * i / SHORE_SEGMENTS
			# Area dermaga dibiarkan terbuka.
			if absf(wrapf(a, -PI, PI)) < 0.11:
				continue
			if i % 2 == 0:
				var p: Vector3 = _ground(c, shore[i] + rng.randf_range(5.0, 13.0), a, world_seed, terrain)
				if probe.clear(p.x, p.z, 5.0) and float(script.call("river_distance", p.x, p.z)) > 30.0:
					var s: float = rng.randf_range(0.8, 1.25)
					var yaw: float = PI - a + rng.randf_range(-0.35, 0.35)
					palms.append(_at(p - Vector3(0.0, 0.3, 0.0), Vector3.ONE * s, yaw))
					var col: CollisionShape3D = CollisionShape3D.new()
					col.shape = trunk_shape
					col.position = p + Vector3(0.0, 2.0, 0.0)
					trunks.add_child(col)
					for k in range(rng.randi_range(1, 3)):
						var q: Vector3 = p + Vector3(rng.randf_range(-3.0, 3.0), 0.0, rng.randf_range(-3.0, 3.0))
						q.y = maxf(terrain.sample_height(q.x, q.z, world_seed), -0.1) + 0.3
						nuts.append(_at(q, Vector3(0.34, 0.3, 0.34), rng.randf() * TAU))
			for k in range(3):
				var g: Vector3 = _ground(c, shore[i] + rng.randf_range(15.0, 34.0), a + rng.randf() * TAU / SHORE_SEGMENTS, world_seed, terrain)
				if not probe.clear(g.x, g.z, 1.0) or float(script.call("river_distance", g.x, g.z)) < 30.0:
					continue
				var t: Transform3D = _at(g - Vector3(0.0, 0.15, 0.0), Vector3.ONE * rng.randf_range(0.8, 1.5), rng.randf() * TAU)
				if rng.randf() < 0.3:
					flowers.append(t)
				else:
					grasses.append(t)
		var mid_angle: float = TAU * (sector + 0.5) / 8.0
		var center: Vector3 = c + Vector3(cos(mid_angle), 0.0, sin(mid_angle)) * _lake_radius()
		_scatter_multimesh(root, palm, palms, center, 320.0)
		_scatter_multimesh(root, nut, nuts, center, 200.0)
		_scatter_multimesh(root, grass, grasses, center, 220.0)
		_scatter_multimesh(root, flower, flowers, center, 220.0)
	_build_beach_props(root, world_seed, terrain, shore)
	_build_dock_lamps(root)
	_build_boats(root)


func _build_beach_props(root: Node3D, world_seed: int, terrain: TerrainB, shore: PackedFloat32Array) -> void:
	var c: Vector3 = _lake_center()
	var wood: Color = Color(0.50, 0.34, 0.18)
	var tones: Array[Color] = [Color(0.90, 0.18, 0.15), Color(0.10, 0.45, 0.85), Color(0.98, 0.72, 0.10)]
	var angles: Array[float] = [-0.42, -0.32, -0.22, 0.22, 0.32, 0.42]
	for i in range(angles.size()):
		var a: float = angles[i]
		var index: int = posmod(roundi(a / TAU * SHORE_SEGMENTS), SHORE_SEGMENTS)
		var p: Vector3 = _ground(c, shore[index] + 8.0, a, world_seed, terrain)
		if _road_factor(p.x, p.z) >= ROAD_LIMIT:
			continue
		var tone: Color = tones[i % tones.size()]
		var parts: Array = [
			_limb(Vector3.ZERO, Vector3(0.0, 3.0, 0.0), 0.08, 0.08, Color(0.85, 0.85, 0.82)),
			[_cone(2.3, 0.9, 0.05, 10), _at(Vector3(0.0, 3.1, 0.0)), tone],
			[_cone(1.2, 0.5, 0.05, 10), _at(Vector3(0.0, 3.45, 0.0)), Color(0.95, 0.95, 0.90)],
			_pbox(Vector3(0.0, 0.55, 2.2), Vector3(3.0, 0.18, 0.9), wood),
			_pbox(Vector3(0.0, 1.05, 2.65), Vector3(3.0, 0.7, 0.15), wood),
			_pbox(Vector3(-1.2, 0.25, 2.2), Vector3(0.2, 0.5, 0.8), wood),
			_pbox(Vector3(1.2, 0.25, 2.2), Vector3(0.2, 0.5, 0.8), wood)
		]
		_solid(root, "BeachSet", parts, p, [[Vector3(0.0, 0.6, 2.4), Vector3(3.0, 1.2, 1.0)]], 380.0, PI * 0.5 - a)


func _build_dock_lamps(root: Node3D) -> void:
	var c: Vector3 = _lake_center()
	var radius: float = _lake_radius()
	var mid: float = c.x + radius * 1.02
	var length: float = radius * 0.3
	var glow: StandardMaterial3D = StandardMaterial3D.new()
	glow.albedo_color = Color(1.0, 0.85, 0.45)
	glow.emission_enabled = true
	glow.emission = Color(1.0, 0.75, 0.30)
	glow.emission_energy_multiplier = 2.0
	var bulb: SphereMesh = _sphere(6, 3)
	bulb.material = glow
	var post: BoxMesh = BoxMesh.new()
	post.size = Vector3(0.18, 3.0, 0.18)
	post.material = _mat(Color(0.16, 0.14, 0.12))
	var posts: Array[Transform3D] = []
	var bulbs: Array[Transform3D] = []
	for i in range(5):
		var x: float = mid - length * 0.5 + 6.0 + i * (length - 12.0) / 4.0
		for side: float in [-2.8, 2.8]:
			posts.append(_at(Vector3(x, 2.4, c.z + side)))
			bulbs.append(_at(Vector3(x, 4.05, c.z + side), Vector3.ONE * 0.28))
	var center: Vector3 = Vector3(mid, 0.0, c.z)
	_scatter_multimesh(root, post, posts, center, 420.0)
	_scatter_multimesh(root, bulb, bulbs, center, 600.0)


func _boat_mesh(hull: Color, roofed: bool) -> ArrayMesh:
	var trim: Color = Color(0.93, 0.90, 0.80)
	var deck: Color = Color(0.46, 0.30, 0.15)
	var parts: Array = [
		_pbox(Vector3(0.0, 0.35, 0.0), Vector3(6.0, 0.8, 2.4), hull),
		[_cone(1.7, 2.2, 0.0, 4), Transform3D(Basis(Vector3(0.0, 0.0, 1.0), -PI * 0.5) * Basis(Vector3.UP, PI * 0.25) * Basis.from_scale(Vector3(0.34, 1.0, 1.0)), Vector3(4.1, 0.35, 0.0)), hull],
		_pbox(Vector3(0.0, 0.8, 0.0), Vector3(6.2, 0.12, 2.6), trim),
		_pbox(Vector3(-0.3, 0.88, 0.0), Vector3(5.2, 0.08, 1.9), deck),
		_pbox(Vector3(-3.3, 0.8, 0.0), Vector3(0.6, 0.9, 0.7), Color(0.14, 0.14, 0.15))
	]
	if roofed:
		for x: float in [-2.0, 1.4]:
			for z: float in [-1.0, 1.0]:
				parts.append(_pbox(Vector3(x, 1.8, z), Vector3(0.12, 2.0, 0.12), trim))
		parts.append(_pbox(Vector3(-0.3, 2.85, 0.0), Vector3(4.2, 0.18, 2.5), Color(0.85, 0.22, 0.14)))
	else:
		parts.append(_pbox(Vector3(-1.0, 1.15, 0.0), Vector3(0.5, 0.15, 2.0), trim))
		parts.append(_pbox(Vector3(1.2, 1.15, 0.0), Vector3(0.5, 0.15, 2.0), trim))
	return _compose(parts)


# Tiga perahu berpatroli pelan, dua tertambat di dermaga.
func _build_boats(root: Node3D) -> void:
	# Armada bergerak v3.0 (WatercraftManager) menggantikan perahu statis lama.
	if V3Guard.new().flag("ENABLE_WATERCRAFT", false):
		return
	var c: Vector3 = _lake_center()
	var radius: float = _lake_radius()
	var life: LakeLife = LakeLife.new()
	life.name = "Boats"
	root.add_child(life)
	var hulls: Array[Color] = [Color(0.12, 0.36, 0.68), Color(0.78, 0.20, 0.12), Color(0.13, 0.52, 0.38), Color(0.55, 0.34, 0.16), Color(0.92, 0.66, 0.10)]
	for i in range(5):
		var boat: AnimatableBody3D = AnimatableBody3D.new()
		boat.collision_layer = 1
		boat.collision_mask = 0
		boat.sync_to_physics = false
		var mi: MeshInstance3D = MeshInstance3D.new()
		mi.mesh = _boat_mesh(hulls[i], i % 2 == 0)
		_set_range(mi, 360.0)
		boat.add_child(mi)
		var shape: BoxShape3D = BoxShape3D.new()
		shape.size = Vector3(7.0, 1.2, 2.5)
		var col: CollisionShape3D = CollisionShape3D.new()
		col.shape = shape
		col.position = Vector3(0.0, 0.5, 0.0)
		boat.add_child(col)
		life.add_child(boat)
		if i < 3:
			life.add_patrol(boat, c, radius * (0.34 + 0.16 * i), TAU * i / 3.0, 0.03 - 0.006 * i)
		else:
			var side: float = -8.0 if i == 3 else 8.0
			life.add_moored(boat, Vector3(c.x + radius * 0.96, 0.0, c.z + side))


# ---------- Candi peninggalan ----------

func _stupa(parts: Array, at: Vector3, s: float, stone: Color, moss: Color) -> void:
	parts.append([_cone(1.9 * s, 0.9 * s, 1.7 * s, 8), _at(at + Vector3(0.0, 0.45 * s, 0.0)), stone])
	parts.append([_cone(1.5 * s, 0.5 * s, 1.4 * s, 8), _at(at + Vector3(0.0, 1.15 * s, 0.0)), moss])
	parts.append([_sphere(8, 4), _at(at + Vector3(0.0, 2.1 * s, 0.0), Vector3(1.35, 1.15, 1.35) * s), stone])
	parts.append(_pbox(at + Vector3(0.0, 3.35 * s, 0.0), Vector3(0.9, 0.5, 0.9) * s, stone))
	parts.append([_cone(0.35 * s, 1.8 * s, 0.05, 6), _at(at + Vector3(0.0, 4.5 * s, 0.0)), stone])


# Membangun kompleks candi dan mengembalikan garis jalan setapaknya.
func _build_candi(root: Node3D, world_seed: int, terrain: TerrainB) -> PackedVector2Array:
	var c: Vector2 = _candi_center()
	var road: Vector2 = _nearest_road_point(c)
	var d: Vector2 = (road - c).normalized() if road.distance_to(c) > 1.0 else Vector2.RIGHT
	var yaw: float = atan2(-d.y, d.x)
	var low: float = INF
	var high: float = -INF
	for ix in range(-4, 5):
		for iz in range(-4, 5):
			var local: Vector2 = Vector2(ix * 8.0, iz * 8.0).rotated(d.angle())
			var h: float = terrain.sample_height(c.x + local.x, c.y + local.y, world_seed)
			low = minf(low, h)
			high = maxf(high, h)
	var top: float = high + 0.4

	var stone: Color = Color(0.37, 0.37, 0.36)
	var light: Color = Color(0.49, 0.48, 0.45)
	var dark: Color = Color(0.27, 0.27, 0.27)
	var moss: Color = Color(0.24, 0.38, 0.17)
	var brick: Color = Color(0.56, 0.29, 0.19)
	var parts: Array = []
	var boxes: Array = []
	# Koordinat lokal: y = 0 di permukaan pelataran dasar, +X menghadap jalan.
	var depth: float = top - low + 1.5
	parts.append(_pbox(Vector3(0.0, -depth * 0.5, 0.0), Vector3(64.0, depth, 64.0), dark))
	boxes.append([Vector3(0.0, -depth * 0.5, 0.0), Vector3(64.0, depth, 64.0)])
	parts.append(_pbox(Vector3(0.0, 0.05, 0.0), Vector3(62.0, 0.1, 62.0), stone))
	var tiers: Array[float] = [44.0, 28.0]
	for t in range(tiers.size()):
		var size: float = tiers[t]
		var y: float = 0.1 + t * 1.3
		parts.append(_pbox(Vector3(0.0, y + 0.65, 0.0), Vector3(size, 1.3, size), stone if t == 0 else light))
		parts.append(_pbox(Vector3(0.0, y + 1.32, 0.0), Vector3(size + 0.8, 0.14, size + 0.8), moss if t == 0 else dark))
		boxes.append([Vector3(0.0, y + 0.65, 0.0), Vector3(size, 1.3, size)])
		for k in range(3):
			parts.append(_pbox(Vector3(size * 0.5 + 1.8 - k * 0.7, y + 0.22 + k * 0.43, 0.0), Vector3(0.8, 0.43, 7.0), light))
	# Candi utama
	var base_y: float = 2.8
	var widths: Array[float] = [13.0, 10.5, 8.2, 6.2]
	var heights: Array[float] = [5.0, 3.6, 2.8, 2.2]
	var y_main: float = base_y
	for t in range(widths.size()):
		var w: float = widths[t]
		var h: float = heights[t]
		parts.append(_pbox(Vector3(0.0, y_main + h * 0.5, 0.0), Vector3(w, h, w), stone if t % 2 == 0 else light))
		parts.append(_pbox(Vector3(0.0, y_main + h + 0.2, 0.0), Vector3(w + 1.4, 0.4, w + 1.4), dark))
		parts.append(_pbox(Vector3(-w * 0.28, y_main + h + 0.45, w * 0.22), Vector3(w * 0.45, 0.12, w * 0.4), moss))
		for ox: float in [-1.0, 1.0]:
			for oz: float in [-1.0, 1.0]:
				parts.append([_cone(0.6, 1.4, 0.05, 6), _at(Vector3(ox * w * 0.55, y_main + h + 1.1, oz * w * 0.55)), light])
		boxes.append([Vector3(0.0, y_main + h * 0.5, 0.0), Vector3(w, h + 0.4, w)])
		y_main += h + 0.4
	_stupa(parts, Vector3(0.0, y_main, 0.0), 1.6, light, moss)
	boxes.append([Vector3(0.0, y_main + 3.0, 0.0), Vector3(4.0, 6.0, 4.0)])
	# Relung pintu menghadap depan
	parts.append(_pbox(Vector3(6.55, base_y + 1.8, 0.0), Vector3(0.2, 3.6, 2.8), Color(0.07, 0.07, 0.07)))
	parts.append(_pbox(Vector3(6.8, base_y + 4.0, 0.0), Vector3(0.8, 0.8, 4.4), light))
	# Stupa sudut
	for ox: float in [-18.0, 18.0]:
		for oz: float in [-18.0, 18.0]:
			_stupa(parts, Vector3(ox, 1.4, oz), 0.9, stone, moss)
			boxes.append([Vector3(ox, 3.2, oz), Vector3(3.2, 3.6, 3.2)])
	# Candi bentar: dua sisi cermin dengan celah tengah 7 m
	for side: float in [-1.0, 1.0]:
		var gy: float = 0.1
		var spans: Array[float] = [6.0, 4.8, 3.6, 2.5, 1.5]
		for t in range(spans.size()):
			var span: float = spans[t]
			var z: float = side * (3.5 + span * 0.5)
			parts.append(_pbox(Vector3(28.0, gy + 1.0, z), Vector3(3.2 - t * 0.35, 2.0, span), brick))
			parts.append(_pbox(Vector3(28.0, gy + 2.1, z + side * 0.2), Vector3(3.8 - t * 0.35, 0.25, span + 0.5), light))
			gy += 2.2
		parts.append([_cone(0.6, 1.8, 0.05, 4), _at(Vector3(28.0, gy + 0.8, side * 4.2)), light])
		boxes.append([Vector3(28.0, 5.6, side * 6.0), Vector3(3.0, 11.0, 5.0)])
	# Pilar patah dan reruntuhan
	var pillars: Array = [[-27.0, -26.0, 5.5], [-27.0, -13.0, 2.4], [-27.0, 0.0, 4.2], [-27.0, 13.0, 1.6], [-27.0, 26.0, 5.0], [-13.0, -27.0, 3.3], [13.0, 27.0, 2.2], [-13.0, 27.0, 4.6]]
	for item: Array in pillars:
		var at: Vector3 = Vector3(item[0], 0.1, item[1])
		var h: float = item[2]
		parts.append(_pbox(at + Vector3(0.0, 0.3, 0.0), Vector3(2.2, 0.6, 2.2), dark))
		parts.append([_cone(0.75, h, 0.65, 8), _at(at + Vector3(0.0, 0.6 + h * 0.5, 0.0)), stone])
		parts.append([_sphere(6, 3), _at(at + Vector3(0.0, 0.6 + h, 0.0), Vector3(0.75, 0.3, 0.75)), moss])
		boxes.append([at + Vector3(0.0, h * 0.5 + 0.6, 0.0), Vector3(1.5, h, 1.5)])
	parts.append(_limb(Vector3(-19.0, 0.8, -28.0), Vector3(-6.0, 0.8, -26.0), 0.7, 0.65, stone))
	for i in range(14):
		var a: float = i * 2.39996
		var rr: float = 25.0 + float(i % 4) * 1.5
		parts.append(_pbox(Vector3(cos(a) * rr, 0.5, sin(a) * rr), Vector3(1.4 + float(i % 3) * 0.4, 0.8, 1.2), moss if i % 3 == 0 else stone, a))
	# Tangga turun dari pelataran ke tanah
	var foot: Vector2 = c + d * 36.0
	var ground: float = terrain.sample_height(foot.x, foot.y, world_seed)
	var steps: int = clampi(ceili((top - ground) / 0.45), 1, 24)
	for i in range(steps):
		var sy: float = -(i + 1) * (top - ground) / steps
		parts.append(_pbox(Vector3(32.4 + i * 0.8, sy - 0.6, 0.0), Vector3(0.9, 1.2, 9.0), light))
	var stair_end: float = 32.4 + steps * 0.8
	# Lentera batu di sepanjang jalan masuk
	for lx: float in [17.0, 25.0, 31.0]:
		for lz: float in [-5.5, 5.5]:
			var at: Vector3 = Vector3(lx, 1.5 if lx < 22.0 else 0.1, lz)
			parts.append(_pbox(at + Vector3(0.0, 0.2, 0.0), Vector3(1.0, 0.4, 1.0), dark))
			parts.append(_pbox(at + Vector3(0.0, 1.0, 0.0), Vector3(0.4, 1.3, 0.4), stone))
			parts.append(_pbox(at + Vector3(0.0, 1.95, 0.0), Vector3(0.75, 0.6, 0.75), Color(1.0, 0.72, 0.28)))
			parts.append([_cone(0.8, 0.6, 0.05, 4), _at(at + Vector3(0.0, 2.55, 0.0), Vector3.ONE, PI * 0.25), dark])
	_solid(root, "Candi", parts, Vector3(c.x, top, c.y), boxes, BUILDING_RANGE, yaw)

	# Jalan setapak berhenti di bahu jalan raya agar tidak menyilang aspal.
	var from: Vector2 = c + d * stair_end
	var reach: float = from.distance_to(road) - 14.0
	if reach <= 4.0 or (road - from).dot(d) <= 0.0:
		return PackedVector2Array([c, from])
	var to: Vector2 = from + d * reach
	_ribbon(root, "CandiPath", from, to, 4.0, Color(0.44, 0.40, 0.33), world_seed, terrain)
	return PackedVector2Array([from, to])


# ---------- Markas militer ----------

func _tank(root: Node3D, pos: Vector3) -> void:
	if _on_apron(pos, Vector2(18.0, 18.0)):
		return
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
	if _on_apron(p, Vector2(42.0, 22.0)):
		return
	_box(root, p + Vector3(0, 4.0, 0), Vector3(40.0, 8.0, 20.0), Color(0.36, 0.42, 0.26), true, BUILDING_RANGE)
	_box(root, p + Vector3(0, 8.4, 0), Vector3(42.0, 0.8, 22.0), Color(0.22, 0.24, 0.20), false, BUILDING_RANGE)
	for i in range(6):
		_box(root, p + Vector3(-15.0 + i * 6.0, 4.5, 10.1), Vector3(2.5, 2.0, 0.2), Color(0.10, 0.18, 0.25), false, 250.0, false)


func _hangar(root: Node3D, p: Vector3) -> void:
	if _on_apron(p + Vector3(0.0, 0.0, -4.0), Vector2(45.0, 39.0)):
		return
	var wall: Color = Color(0.38, 0.40, 0.34)
	var dark: Color = Color(0.22, 0.24, 0.20)
	for side: float in [-21.5, 21.5]:
		_box(root, p + Vector3(side, 5.0, 0), Vector3(1.0, 10.0, 30.0), wall, true, BUILDING_RANGE)
	_box(root, p + Vector3(0, 5.0, 14.5), Vector3(42.0, 10.0, 1.0), wall, true, BUILDING_RANGE)
	_box(root, p + Vector3(0, 10.4, 0), Vector3(45.0, 0.8, 31.0), dark, true, BUILDING_RANGE)
	_box(root, p + Vector3(0, 11.4, 0), Vector3(30.0, 1.2, 31.0), dark, true, BUILDING_RANGE)
	_box(root, p + Vector3(0, 0.1, -23.0), Vector3(30.0, 0.03, 1.0), Color(1.0, 0.8, 0.1), false, 250.0, false)


func _build_military(root: Node3D) -> void:
	var concrete: Color = Color(0.52, 0.52, 0.50)
	var gravel: Color = Color(0.50, 0.46, 0.38)
	var wall: Color = Color(0.38, 0.40, 0.34)
	var dark: Color = Color(0.22, 0.24, 0.20)
	var white: Color = Color(0.96, 0.96, 0.92)
	var r: Rect2 = get_military_bounds()
	var big: bool = r.size.x >= 480.0
	var mid: Vector3 = _mp(180, 180)
	_box(root, mid + Vector3(0, 0.02, 0), Vector3(r.size.x, 0.08, r.size.y), concrete, false, 0.0, false)
	# Penyangga kerikil berupa empat pita di luar pagar, tidak menumpuk beton (bebas z-fighting).
	for dz: float in [-r.size.y * 0.5 - 4.0, r.size.y * 0.5 + 4.0]:
		_box(root, mid + Vector3(0, 0.0, dz), Vector3(r.size.x + 16.0, 0.08, 8.0), gravel, false, 0.0, false)
	for dx: float in [-r.size.x * 0.5 - 4.0, r.size.x * 0.5 + 4.0]:
		_box(root, mid + Vector3(dx, 0.0, 0), Vector3(8.0, 0.08, r.size.y), gravel, false, 0.0, false)
	# Jalan dalam base dari gerbang barat
	var road_len: float = r.size.x * 0.5
	_box(root, Vector3(r.position.x + road_len * 0.5, _mil_y + 0.08, mid.z), Vector3(road_len, 0.03, 12.0), Color(0.18, 0.18, 0.19), false, 0.0, false)
	# Perimeter, gerbang 30 m di sisi barat
	_box(root, Vector3(mid.x, _mil_y + 1.75, r.position.y), Vector3(r.size.x, 3.5, 1.0), wall)
	_box(root, Vector3(mid.x, _mil_y + 1.75, r.end.y), Vector3(r.size.x, 3.5, 1.0), wall)
	_box(root, Vector3(r.end.x, _mil_y + 1.75, mid.z), Vector3(1.0, 3.5, r.size.y), wall)
	var part: float = (r.size.y - 30.0) * 0.5
	_box(root, Vector3(r.position.x, _mil_y + 1.75, r.position.y + part * 0.5), Vector3(1.0, 3.5, part), wall)
	_box(root, Vector3(r.position.x, _mil_y + 1.75, r.end.y - part * 0.5), Vector3(1.0, 3.5, part), wall)
	for dz: float in [-16.0, 16.0]:
		_box(root, Vector3(r.position.x, _mil_y + 3.0, mid.z + dz), Vector3(3.0, 6.0, 3.0), Color(0.85, 0.65, 0.10), true, 400.0)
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
	if not _on_apron(_mp(45, 332), Vector2(30.0, 24.0)):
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


# Dinding karung pasir dua lapis; bag masuk ke satu MultiMesh.
func _sandbag_wall(bags: Array[Transform3D], body: StaticBody3D, from: Vector3, to: Vector3) -> void:
	if _on_apron((from + to) * 0.5, Vector2(absf(to.x - from.x) + 1.8, absf(to.z - from.z) + 1.8)):
		return
	var d: Vector3 = to - from
	var length: float = d.length()
	var dir: Vector3 = d / length
	var yaw: float = atan2(-dir.z, dir.x)
	var count: int = maxi(1, roundi(length / 1.9))
	for layer in range(2):
		for i in range(count - layer):
			var p: Vector3 = from + dir * ((i + 0.5 + layer * 0.5) * length / count)
			bags.append(_at(p + Vector3(0.0, 0.34 + layer * 0.62, 0.0), Vector3.ONE, yaw))
	var shape: BoxShape3D = BoxShape3D.new()
	shape.size = Vector3(length, 1.3, 1.1)
	var col: CollisionShape3D = CollisionShape3D.new()
	col.shape = shape
	col.position = (from + to) * 0.5 + Vector3(0.0, 0.65, 0.0)
	col.rotation.y = yaw
	body.add_child(col)


func _truck(root: Node3D, p: Vector3, yaw: float, cargo: bool) -> void:
	if _on_apron(p, Vector2(8.6, 8.6)):
		return
	var olive: Color = Color(0.28, 0.34, 0.18)
	var parts: Array = [
		_pbox(Vector3(0.0, 1.1, 0.0), Vector3(8.0, 0.5, 2.8), Color(0.16, 0.18, 0.14)),
		_pbox(Vector3(2.9, 2.3, 0.0), Vector3(2.2, 2.0, 3.0), olive),
		_pbox(Vector3(4.05, 2.7, 0.0), Vector3(0.15, 0.9, 2.5), Color(0.12, 0.22, 0.30))
	]
	if cargo:
		parts.append(_pbox(Vector3(-1.2, 2.4, 0.0), Vector3(5.4, 2.2, 3.0), Color(0.42, 0.40, 0.26)))
	else:
		parts.append(_pbox(Vector3(-1.2, 1.75, 0.0), Vector3(5.4, 0.8, 3.0), olive))
	for x: float in [-3.0, -1.0, 2.9]:
		for z: float in [-1.45, 1.45]:
			parts.append([_cone(0.75, 0.6, 0.75, 10), Transform3D(Basis(Vector3(1.0, 0.0, 0.0), PI * 0.5), Vector3(x, 0.75, z)), Color(0.06, 0.06, 0.06)])
	_solid(root, "Truck", parts, p, [[Vector3(0.0, 1.9, 0.0), Vector3(8.4, 3.4, 3.0)]], 420.0, yaw)


func _bunker(root: Node3D, p: Vector3, yaw: float) -> void:
	if _on_apron(p, Vector2(13.6, 13.6)):
		return
	var concrete: Color = Color(0.45, 0.45, 0.42)
	var parts: Array = [
		_pbox(Vector3(0.0, 1.6, 0.0), Vector3(12.0, 3.2, 9.0), concrete),
		_pbox(Vector3(0.0, 3.5, 0.0), Vector3(13.6, 0.7, 10.6), Color(0.30, 0.33, 0.24)),
		_pbox(Vector3(6.05, 2.1, 0.0), Vector3(0.2, 0.55, 6.0), Color(0.03, 0.03, 0.03)),
		_pbox(Vector3(-6.05, 1.2, 0.0), Vector3(0.2, 2.4, 2.0), Color(0.12, 0.14, 0.10))
	]
	_solid(root, "Bunker", parts, p, [[Vector3(0.0, 1.9, 0.0), Vector3(13.0, 3.8, 10.0)]], TOWER_RANGE, yaw)


func _ammo_store(root: Node3D, p: Vector3) -> void:
	if _on_apron(p, Vector2(23.5, 19.0)):
		return
	var parts: Array = [
		_pbox(Vector3(0.0, 2.4, 0.0), Vector3(22.0, 4.8, 14.0), Color(0.42, 0.38, 0.28)),
		_pbox(Vector3(0.0, 5.1, 0.0), Vector3(23.5, 0.6, 15.5), Color(0.20, 0.22, 0.18)),
		_pbox(Vector3(0.0, 1.9, -7.05), Vector3(6.0, 3.8, 0.2), Color(0.16, 0.18, 0.14)),
		_pbox(Vector3(0.0, 4.2, -7.1), Vector3(9.0, 0.7, 0.2), Color(0.95, 0.75, 0.08))
	]
	for i in range(5):
		parts.append(_pbox(Vector3(-8.0 + i * 1.9, 0.7, -9.0), Vector3(1.6, 1.4, 1.2), Color(0.30, 0.35, 0.16)))
	_solid(root, "AmmoStore", parts, p, [[Vector3(0.0, 2.7, 0.0), Vector3(22.0, 5.4, 14.0)]], BUILDING_RANGE)


func _fuel_tank(root: Node3D, p: Vector3) -> void:
	if _on_apron(p, Vector2(6.5, 15.0)):
		return
	var steel: Color = Color(0.74, 0.76, 0.72)
	var lay: Basis = Basis(Vector3(1.0, 0.0, 0.0), PI * 0.5)
	var parts: Array = [
		[_cone(3.2, 15.0, 3.2, 14), Transform3D(lay, Vector3(0.0, 4.0, 0.0)), steel],
		[_cone(3.25, 1.0, 3.25, 14), Transform3D(lay, Vector3(0.0, 4.0, 0.0)), Color(0.80, 0.16, 0.10)],
		_pbox(Vector3(0.0, 0.7, -5.0), Vector3(5.0, 1.4, 1.2), Color(0.30, 0.30, 0.30)),
		_pbox(Vector3(0.0, 0.7, 5.0), Vector3(5.0, 1.4, 1.2), Color(0.30, 0.30, 0.30))
	]
	_solid(root, "FuelTank", parts, p, [[Vector3(0.0, 3.6, 0.0), Vector3(6.4, 7.2, 15.0)]], BUILDING_RANGE)


func _tall_tower(root: Node3D, p: Vector3) -> void:
	var steel: Color = Color(0.24, 0.26, 0.22)
	var parts: Array = []
	for ox: float in [-1.0, 1.0]:
		for oz: float in [-1.0, 1.0]:
			parts.append(_limb(Vector3(ox * 4.0, 0.0, oz * 4.0), Vector3(ox * 2.4, 22.0, oz * 2.4), 0.3, 0.25, steel))
			parts.append(_pbox(Vector3(ox * 3.0, 23.8, oz * 3.0), Vector3(0.25, 2.8, 0.25), steel))
	for y: float in [7.0, 14.0]:
		var half: float = 4.0 - y * 1.6 / 22.0
		for side: float in [-1.0, 1.0]:
			parts.append(_pbox(Vector3(0.0, y, side * half), Vector3(half * 2.0, 0.25, 0.25), steel))
			parts.append(_pbox(Vector3(side * half, y, 0.0), Vector3(0.25, 0.25, half * 2.0), steel))
	parts.append(_pbox(Vector3(0.0, 22.3, 0.0), Vector3(7.0, 0.5, 7.0), Color(0.38, 0.40, 0.34)))
	parts.append(_pbox(Vector3(0.0, 25.4, 0.0), Vector3(8.0, 0.5, 8.0), Color(0.20, 0.22, 0.18)))
	parts.append(_pbox(Vector3(0.0, 27.4, 0.0), Vector3(0.2, 3.6, 0.2), steel))
	parts.append([_sphere(6, 3), _at(Vector3(0.0, 29.3, 0.0), Vector3.ONE * 0.45), Color(1.0, 0.15, 0.10)])
	_towers.append(p)
	_solid(root, "TallTower", parts, p, [[Vector3(0.0, 11.0, 0.0), Vector3(5.0, 22.0, 5.0)], [Vector3(0.0, 23.8, 0.0), Vector3(8.0, 3.8, 8.0)]], BUILDING_RANGE)


func _helicopter(root: Node3D, p: Vector3) -> void:
	var olive: Color = Color(0.22, 0.29, 0.15)
	var black: Color = Color(0.08, 0.08, 0.08)
	var parts: Array = [
		[_sphere(10, 6), _at(Vector3(0.6, 2.4, 0.0), Vector3(3.6, 1.6, 1.5)), olive],
		[_sphere(8, 5), _at(Vector3(2.8, 2.5, 0.0), Vector3(1.6, 1.15, 1.2)), Color(0.14, 0.28, 0.40)],
		_limb(Vector3(-2.2, 2.7, 0.0), Vector3(-8.2, 3.1, 0.0), 0.65, 0.25, olive),
		_pbox(Vector3(-8.3, 3.9, 0.0), Vector3(1.0, 2.2, 0.2), olive),
		_pbox(Vector3(-7.4, 3.0, 0.0), Vector3(0.8, 0.15, 2.8), olive),
		_pbox(Vector3(0.2, 4.2, 0.0), Vector3(0.5, 0.8, 0.5), black)
	]
	for z: float in [-1.6, 1.6]:
		parts.append(_pbox(Vector3(0.6, 0.15, z), Vector3(5.6, 0.2, 0.2), black))
		for x: float in [-0.8, 2.0]:
			parts.append(_limb(Vector3(x, 0.2, z), Vector3(x, 1.5, z * 0.55), 0.1, 0.1, black))
	_solid(root, "Helicopter", parts, p, [[Vector3(0.6, 2.2, 0.0), Vector3(7.0, 3.6, 3.2)]], TOWER_RANGE)
	var rotor: Spinner = Spinner.new()
	rotor.speed = 9.0
	rotor.position = p + Vector3(0.2, 4.7, 0.0)
	root.add_child(rotor)
	var blades: MeshInstance3D = MeshInstance3D.new()
	blades.mesh = _compose([
		_pbox(Vector3.ZERO, Vector3(14.0, 0.08, 0.5), black),
		_pbox(Vector3.ZERO, Vector3(0.5, 0.08, 14.0), black)
	])
	_set_range(blades, TOWER_RANGE)
	rotor.add_child(blades)
	var tail: Spinner = Spinner.new()
	tail.speed = 14.0
	tail.axis = Vector3(0.0, 0.0, 1.0)
	tail.position = p + Vector3(-8.3, 3.9, 0.3)
	root.add_child(tail)
	var tail_blades: MeshInstance3D = MeshInstance3D.new()
	tail_blades.mesh = _compose([
		_pbox(Vector3.ZERO, Vector3(2.4, 0.22, 0.06), black),
		_pbox(Vector3.ZERO, Vector3(0.22, 2.4, 0.06), black)
	])
	_set_range(tail_blades, 300.0)
	tail.add_child(tail_blades)


# Barak, amunisi, hanggar, BBM, menara, radar, heli, kendaraan, dan karung pasir tambahan.
# Posisi sengaja di luar rute patroli tank dan badan jalan.
func _build_military_extras(root: Node3D) -> void:
	var r: Rect2 = get_military_bounds()
	for u: float in [70.0, 140.0, 210.0]:
		_barrack(root, _mp(u, 95))
	for u: float in [65.0, 105.0, 145.0]:
		_ammo_store(root, _mp(u, 265))
	_hangar(root, _mp(140, 214))
	for u: float in [205.0, 222.0, 239.0]:
		_fuel_tank(root, _mp(u, 265))
	_tall_tower(root, _mp(228, 145))
	_tall_tower(root, _mp(18, 150))
	for u: float in [122.0, 142.0, 162.0]:
		_truck(root, _mp(u, 145), PI * 0.5, u < 150.0)
	_truck(root, _mp(65, 150), 0.0, false)
	_truck(root, _mp(70, 205), PI, true)
	_truck(root, _mp(274, 215), PI * 0.5, false)
	_bunker(root, _mp(68, 232), PI * 0.5)
	_bunker(root, _mp(275, 265), PI)
	_bunker(root, _mp(18, 50), PI)
	_bunker(root, _mp(18, 310), PI)
	_helicopter(root, _mp(305, 330, 0.15))

	# Radar kedua di atas pos radar timur
	_box(root, _mp(335, 245, 6.0), Vector3(2.0, 4.0, 2.0), Color(0.52, 0.52, 0.50), true, BUILDING_RANGE)
	var radar: Spinner = Spinner.new()
	radar.speed = -0.6
	radar.position = _mp(335, 245, 9.0)
	root.add_child(radar)
	var dish: MeshInstance3D = MeshInstance3D.new()
	dish.mesh = _cylinder(0.8, 1.8, Color(0.96, 0.96, 0.92), 4.5, 14)
	dish.rotation_degrees = Vector3(65.0, 0.0, 0.0)
	_set_range(dish, BUILDING_RANGE)
	radar.add_child(dish)

	# Karung pasir
	var body: StaticBody3D = StaticBody3D.new()
	body.name = "Sandbags"
	body.collision_layer = 1
	body.collision_mask = 0
	root.add_child(body)
	var bags: Array[Transform3D] = []
	# Gerbang: mengapit jalan raya yang datang dari barat laut.
	var gate: Vector2 = Vector2(r.position.x, r.get_center().y)
	gate = _layout_const("MILITARY_GATE", gate)
	var road: Vector2 = Vector2(-90.0, -198.0).normalized()
	var side: Vector2 = Vector2(-road.y, road.x)
	for i in range(3):
		for s: float in [-12.0, 12.0]:
			var a: Vector2 = gate + road * (16.0 + i * 14.0) + side * s
			var b: Vector2 = a + road * 7.0
			if _road_factor(a.x, a.y) < ROAD_LIMIT and _road_factor(b.x, b.y) < ROAD_LIMIT:
				_sandbag_wall(bags, body, Vector3(a.x, _mil_y, a.y), Vector3(b.x, _mil_y, b.y))
	for u: float in [65.0, 105.0, 145.0]:
		_sandbag_wall(bags, body, _mp(u - 7, 250), _mp(u + 7, 250))
	for p: Vector2 in [Vector2(18, 165), Vector2(228, 158), Vector2(305, 312)]:
		_sandbag_wall(bags, body, _mp(p.x - 6, p.y), _mp(p.x + 6, p.y))
	var bag: BoxMesh = BoxMesh.new()
	bag.size = Vector3(1.8, 0.6, 1.0)
	bag.material = _mat(Color(0.62, 0.53, 0.34))
	var mid: Vector3 = _mp(180, 180)
	_scatter_multimesh(root, bag, bags, mid, 800.0)


class V3Guard extends RefCounted:
	# Penjaga clearance v3.0: pakai helper V3FeatureFlags bila ada, jika tidak pakai konstanta kontrak.
	const FLAGS_PATH: String = "res://scripts/world/v3_feature_flags.gd"
	const RICE: Array = [
		[Vector2(-360.0, -640.0), Vector2i(4, 4), 0.12], [Vector2(180.0, -680.0), Vector2i(3, 4), -0.08],
		[Vector2(430.0, -660.0), Vector2i(2, 4), 0.25], [Vector2(560.0, -120.0), Vector2i(4, 4), 0.05],
		[Vector2(680.0, 60.0), Vector2i(2, 2), -0.15], [Vector2(-240.0, 820.0), Vector2i(4, 4), 0.08],
		[Vector2(220.0, 920.0), Vector2i(3, 4), -0.10], [Vector2(-40.0, 1020.0), Vector2i(2, 4), 0.04],
		[Vector2(-720.0, -160.0), Vector2i(3, 4), 0.18], [Vector2(-600.0, 100.0), Vector2i(2, 2), -0.12]
	]
	const WORSHIP: Array[Vector2] = [
		Vector2(-200.0, -200.0), Vector2(120.0, 640.0), Vector2(200.0, -200.0), Vector2(-620.0, -80.0), Vector2(-200.0, 200.0),
		Vector2(460.0, -340.0), Vector2(200.0, 200.0), Vector2(-180.0, -560.0), Vector2(40.0, -280.0), Vector2(360.0, 680.0)
	]
	const STREAM: Array[Vector2] = [
		Vector2(-1065.0, -975.0), Vector2(-1140.0, -760.0), Vector2(-1170.0, -480.0), Vector2(-1120.0, -180.0),
		Vector2(-1030.0, 80.0), Vector2(-940.0, 290.0), Vector2(-880.0, 400.0)
	]

	var _flags: Script = null
	var _methods: Dictionary = {}
	var _consts: Dictionary = {}

	func _init() -> void:
		if not ResourceLoader.exists(FLAGS_PATH):
			return
		var res: Resource = load(FLAGS_PATH)
		if res is GDScript and (res as GDScript).can_instantiate():
			_flags = res as Script
			_consts = _flags.get_script_constant_map()
			for method: Dictionary in _flags.get_script_method_list():
				_methods[method["name"]] = true

	func flag(key: String, fallback: bool) -> bool:
		var value: Variant = _consts.get(key, fallback)
		return bool(value)

	func in_rice(x: float, z: float, pad: float) -> bool:
		if not flag("ENABLE_RICE_FIELDS", true):
			return false
		if _methods.has("is_in_rice_field"):
			return bool(_flags.call("is_in_rice_field", x, z, pad))
		for item: Array in RICE:
			var center: Vector2 = item[0]
			var grid: Vector2i = item[1]
			var yaw: float = item[2]
			var local: Vector2 = (Vector2(x, z) - center).rotated(yaw)
			if absf(local.x) <= grid.x * 6.0 + pad and absf(local.y) <= grid.y * 6.0 + pad:
				return true
		return false

	func near_worship(x: float, z: float, radius: float) -> bool:
		if not flag("ENABLE_WORSHIP_BUILDINGS", true):
			return false
		if _methods.has("is_near_worship"):
			return bool(_flags.call("is_near_worship", x, z, radius))
		var p: Vector2 = Vector2(x, z)
		for site: Vector2 in WORSHIP:
			if p.distance_to(site) < radius:
				return true
		return false

	func stream_distance(x: float, z: float) -> float:
		if _methods.has("distance_to_waterfall_stream"):
			return float(_flags.call("distance_to_waterfall_stream", x, z))
		var p: Vector2 = Vector2(x, z)
		var best: float = INF
		for i in range(STREAM.size() - 1):
			best = minf(best, p.distance_to(Geometry2D.get_closest_point_to_segment(p, STREAM[i], STREAM[i + 1])))
		return best


class RoadProbe extends RefCounted:
	var _layout: Script = null
	var _has_info: bool = false
	var _has_factor: bool = false

	func setup(layout: Script) -> void:
		_layout = layout
		if layout == null:
			return
		for info: Dictionary in layout.get_script_method_list():
			if info["name"] == "get_road_info":
				_has_info = true
			elif info["name"] == "get_road_factor":
				_has_factor = true

	func factor(x: float, z: float) -> float:
		if _has_info:
			var info: Dictionary = _layout.call("get_road_info", x, z)
			return float(info.get("factor", 0.0))
		if _has_factor:
			return float(_layout.call("get_road_factor", x, z))
		return 0.0

	# Pusat dan empat tepi (radius) harus bebas jalan.
	func clear(x: float, z: float, radius: float) -> bool:
		if factor(x, z) >= ROAD_LIMIT:
			return false
		if radius <= 0.0:
			return true
		for offset: Vector2 in [Vector2(radius, 0.0), Vector2(-radius, 0.0), Vector2(0.0, radius), Vector2(0.0, -radius)]:
			if factor(x + offset.x, z + offset.y) >= ROAD_LIMIT:
				return false
		return true


class Spinner extends Node3D:
	var speed: float = 0.8
	var axis: Vector3 = Vector3.UP

	func _process(delta: float) -> void:
		rotate_object_local(axis, delta * speed)


class LakeLife extends Node3D:
	var _boats: Array[Dictionary] = []
	var _time: float = 0.0

	func add_patrol(boat: Node3D, center: Vector3, radius: float, angle: float, speed: float) -> void:
		_boats.append({"node": boat, "center": center, "radius": radius, "angle": angle, "speed": speed, "phase": angle})
		_place(_boats.size() - 1)

	func add_moored(boat: Node3D, pos: Vector3) -> void:
		_boats.append({"node": boat, "center": pos, "radius": 0.0, "angle": 0.0, "speed": 0.0, "phase": pos.z})
		_place(_boats.size() - 1)

	func _physics_process(delta: float) -> void:
		_time += delta
		for i in range(_boats.size()):
			_boats[i]["angle"] += float(_boats[i]["speed"]) * delta
			_place(i)

	func _place(i: int) -> void:
		var data: Dictionary = _boats[i]
		var node: Node3D = data["node"]
		var center: Vector3 = data["center"]
		var radius: float = data["radius"]
		var angle: float = data["angle"]
		var phase: float = data["phase"]
		var pos: Vector3 = center + Vector3(cos(angle) * radius, 0.0, sin(angle) * radius)
		pos.y = sin(_time * 1.3 + phase) * 0.12
		var yaw: float = atan2(-cos(angle), -sin(angle)) if radius > 0.0 else 0.0
		var roll: float = sin(_time * 1.1 + phase) * 0.035
		node.transform = Transform3D(Basis(Vector3.UP, yaw) * Basis(Vector3(1.0, 0.0, 0.0), roll), pos)


class Scatter extends Node:
	const CHUNK: float = 130.0
	const CHUNK_MARGIN: float = 30.0
	const PHASES: int = 4

	var _root: Node3D
	var _seed: int = 0
	var _terrain: TerrainB
	var _assets: Dictionary = {}
	var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
	var _noise: FastNoiseLite = FastNoiseLite.new()
	var _river: Script
	var _layout: Script = null
	var _road: RoadProbe = RoadProbe.new()
	var _has_weights: bool = false
	var _guard: V3Guard = V3Guard.new()
	var _phase: int = 0
	var _attempts: int = 0
	var _count: int = 0
	var _half: float = 1024.0
	var _tree_target: int = TREE_COUNT
	var _trees: Dictionary = {"pine": {}, "broad": {}, "jati": {}, "beringin": {}}
	var _low: Dictionary = {"bush": {}, "fern": {}, "grass": {}, "flower": {}}
	var _rock_big: Dictionary = {}
	var _rock_small: Dictionary = {}
	var _bodies: Dictionary = {}
	var _tree_shape: CylinderShape3D = CylinderShape3D.new()
	var _banyan_shape: CylinderShape3D = CylinderShape3D.new()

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
		_road.setup(_layout)
		if _layout != null:
			for info: Dictionary in _layout.get_script_method_list():
				if info["name"] == "get_weights":
					_has_weights = true
		_half = float(assets["half"]) - 14.0
		_tree_shape.radius = 0.6
		_tree_shape.height = 8.0
		_banyan_shape.radius = 1.6
		_banyan_shape.height = 8.0
		# Gugus di sekitar spawn dibuat langsung agar ada collider sejak frame pertama.
		var spawn: Vector2 = assets["spawn"]
		while _count < 60 and _attempts < 400:
			_attempts += 1
			var a: float = _rng.randf() * TAU
			var r: float = _rng.randf_range(16.0, 70.0)
			_try_tree(spawn.x + cos(a) * r, spawn.y + sin(a) * r, true)
		_attempts = 0

	func _process(_delta: float) -> void:
		var start: int = Time.get_ticks_usec()
		while _phase < PHASES and Time.get_ticks_usec() - start < FRAME_BUDGET_USEC:
			match _phase:
				0: _step_tree()
				1: _step_under("bush", "fern", 1800, 24000, 1)
				2: _step_under("grass", "flower", 3200, 24000, 4)
				3: _step_rock()
		if _phase >= PHASES:
			_root.set_meta("scatter_done", true)
			_assets.clear()
			_bodies.clear()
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

	# margin = radius tajuk/benda, dipakai untuk menjauhi jalan dan candi.
	func _blocked(x: float, z: float, margin: float) -> bool:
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
		var candi: Vector2 = _assets["candi"]
		if p.distance_to(candi) < CANDI_CLEAR_RADIUS + margin:
			return true
		var path: PackedVector2Array = _assets["candi_path"]
		if path.size() >= 2 and Geometry2D.get_closest_point_to_segment(p, path[0], path[1]).distance_to(p) < 3.0 + margin:
			return true
		for tower: Vector3 in _assets["towers"]:
			if p.distance_to(Vector2(tower.x, tower.z)) < 7.0 + margin:
				return true
		if not _road.clear(x, z, margin):
			return true
		# v3.0: laut, kolam curug, dinding air terjun, alur sungai, sawah, rumah ibadah.
		if z > 1205.0:
			return true
		if p.distance_to(Vector2(-1065.0, -975.0)) < 42.0 or p.distance_to(Vector2(-1135.0, -1045.0)) < 24.0 + margin:
			return true
		if _guard.stream_distance(x, z) < 16.0:
			return true
		if _guard.in_rice(x, z, 8.0) or _guard.near_worship(x, z, 24.0):
			return true
		var spawn: Vector2 = _assets["spawn"]
		return p.distance_to(spawn) < 16.0 or float(_river.call("river_distance", x, z)) < 32.0

	# Tinggi tanah bila lokasi layak ditanami, atau -INF.
	func _spot(x: float, z: float, margin: float) -> float:
		if _blocked(x, z, margin):
			return -INF
		var h: float = _terrain.sample_height(x, z, _seed)
		if h < 1.2 or h > 95.0 or _terrain.sample_normal(x, z, _seed).y <= 0.75:
			return -INF
		return h

	func _step_tree() -> void:
		if _count >= _tree_target or _attempts >= 40000:
			_flush_trees()
			_next_phase()
			return
		_attempts += 1
		_try_tree(_rng.randf_range(-_half, _half), _rng.randf_range(-_half, _half), false)

	# Jenis pohon mengelompok jadi rumpun agar tiap petak hanya butuh sedikit draw call.
	func _species(x: float, z: float) -> String:
		if _rng.randf() < 0.035:
			return "beringin"
		var n: float = _noise.get_noise_2d(x * 0.3 + 900.0, z * 0.3)
		if n < -0.22:
			return "pine"
		if n > 0.22:
			return "jati"
		return "broad"

	func _try_tree(x: float, z: float, forced: bool) -> void:
		# Penolakan murah dulu, sampling terrain belakangan.
		if not forced:
			# Kontras tinggi: rumpun rapat diselingi celah terbuka.
			var clump: float = clampf(0.6 + _noise.get_noise_2d(x, z) * 2.4, 0.03, 1.7)
			if _rng.randf() > _density(x, z) * clump:
				return
		var kind: String = _species(x, z)
		var h: float = _spot(x, z, 8.0 if kind == "beringin" else 3.0)
		if h == -INF:
			return
		var s: float = _rng.randf_range(0.75, 1.35)
		var basis: Basis = Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3(s, s, s))
		_add(_trees[kind], Transform3D(basis, Vector3(x, h - 0.3, z)))
		# Semua pohon punya collider, satu StaticBody per petak.
		var key: Vector2i = _key(x, z)
		if not _bodies.has(key):
			var body: StaticBody3D = StaticBody3D.new()
			body.name = "TreeColliders_%d_%d" % [key.x, key.y]
			body.collision_layer = 1
			body.collision_mask = 0
			_root.add_child(body)
			_bodies[key] = body
		var col: CollisionShape3D = CollisionShape3D.new()
		col.shape = _banyan_shape if kind == "beringin" else _tree_shape
		col.position = Vector3(x, h + 4.0, z)
		_bodies[key].add_child(col)
		_count += 1
		# Tumbuhan bawah di sekitar batang agar rumpun terlihat lebat.
		_under_tree(x, z, "bush" if _count % 2 == 0 else "fern")
		_under_tree(x, z, "flower" if _count % 7 == 0 else "grass")

	func _under_tree(x: float, z: float, kind: String) -> void:
		var a: float = _rng.randf() * TAU
		var r: float = _rng.randf_range(2.0, 7.0)
		var px: float = x + cos(a) * r
		var pz: float = z + sin(a) * r
		var h: float = _spot(px, pz, 1.0)
		if h == -INF:
			return
		var s: float = _rng.randf_range(0.8, 1.6)
		_add(_low[kind], Transform3D(Basis(Vector3.UP, a).scaled(Vector3(s, s, s)), Vector3(px, h - 0.1, pz)))

	# Semak/pakis (cluster 1) dan rumput/bunga (cluster 4).
	func _step_under(main: String, extra: String, target: int, limit: int, cluster: int) -> void:
		if _count >= target or _attempts >= limit:
			var view: float = 95.0 if cluster == 1 else 65.0
			_flush(_low[main], _assets[main], view, false)
			_flush(_low[extra], _assets[extra], view, false)
			_next_phase()
			return
		_attempts += 1
		var x: float = _rng.randf_range(-_half, _half)
		var z: float = _rng.randf_range(-_half, _half)
		if _rng.randf() > _density(x, z):
			return
		var kind: String = extra if _noise.get_noise_2d(x * 1.7 - 400.0, z * 1.7) > 0.12 else main
		for i in range(cluster):
			var px: float = x + (_rng.randf_range(-4.0, 4.0) if i > 0 else 0.0)
			var pz: float = z + (_rng.randf_range(-4.0, 4.0) if i > 0 else 0.0)
			var h: float = _spot(px, pz, 1.0)
			if h == -INF:
				continue
			var s: float = _rng.randf_range(0.7, 1.5)
			_add(_low[kind], Transform3D(Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3(s, s, s)), Vector3(px, h - 0.1, pz)))
			_count += 1

	func _step_rock() -> void:
		if _count >= ROCK_COUNT + 100 or _attempts >= 8000:
			_flush(_rock_big, _assets["rock"], 180.0, false)
			_flush(_rock_small, _assets["rock"], 90.0, false)
			_next_phase()
			return
		_attempts += 1
		var x: float = _rng.randf_range(-_half, _half)
		var z: float = _rng.randf_range(-_half, _half)
		var size: Vector3 = Vector3(_rng.randf_range(0.6, 4.0), _rng.randf_range(0.5, 3.0), _rng.randf_range(0.6, 4.0))
		if _density(x, z) < 0.4 or _blocked(x, z, maxf(size.x, size.z)):
			return
		var h: float = _terrain.sample_height(x, z, _seed)
		if h < 1.5:
			return
		var basis: Basis = Basis(Vector3.UP, _rng.randf() * TAU) * Basis.from_scale(size)
		var xform: Transform3D = Transform3D(basis, Vector3(x, h, z))
		if maxf(size.x, maxf(size.y, size.z)) < 2.2:
			_add(_rock_small, xform)
		else:
			_add(_rock_big, xform)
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
		for kind: String in _trees:
			_flush(_trees[kind], _assets[kind], 210.0, false)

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
