class_name CityBuilder
extends RefCounted
# Akun 4 - kota organik: inti oktagonal, ring road, gang suburb, gedung variatif, taman.

const ROADS: Array[float] = [-320.0, -240.0, -160.0, -80.0, 0.0, 80.0, 160.0, 240.0, 320.0]
const ROAD_WIDTH: float = 14.0
const GROUND_Y: float = 2.0
const PARK_CENTER: Vector2 = Vector2(40.0, 40.0)
const CHUNK_SIZE: float = 160.0
const LOT_SIZE: float = 26.0
const BUILDING_RANGE: float = 340.0
const BILLBOARD_RANGE: float = 280.0
const HOUSE_RANGE: float = 380.0
const CITY_LIMIT: float = 330.0
const BIOME_PATH: String = "res://scripts/world/biome_layout.gd"
const PARKS_PATH: String = "res://scripts/world/city_parks_props.gd"
const V6City := preload("res://scripts/visuals/v6_06_city.gd")
# Garis potong sudut grid: |x| + |z| = CORNER_CUT.
const CORNER_CUT: float = 540.0
const GRID_HALF: float = 320.0
const BLOCK_COUNT: int = 8
const BLOCK_START: float = -280.0
const COAST_LIMIT_Z: float = 1190.0
const FLAGS_PATH: String = "res://scripts/world/v3_feature_flags.gd"
const MONORAIL_HALF: float = 120.0
const MONORAIL_MAX_HEIGHT: float = 13.0
const HOLLOW_CLEAR: float = 28.0
const WORSHIP_CITY_CLEAR: float = 26.0
const HOLLOW_SITES: Array[Vector2] = [Vector2(-40, -120), Vector2(120, 40), Vector2(-40, 120)]
const WORSHIP_CITY: Array[Vector2] = [
	Vector2(-200, -200), Vector2(200, -200), Vector2(-200, 200), Vector2(200, 200), Vector2(40, -280)
]
const WORSHIP_VILLAGE: Array[Vector2] = [
	Vector2(120, 640), Vector2(-620, -80), Vector2(460, -340), Vector2(-180, -560), Vector2(360, 680)
]
# Cadangan bila V3FeatureFlags belum ada: (x, z, kolom, baris) dan yaw per klaster.
const RICE_FALLBACK: Array[Vector4] = [
	Vector4(-360, -640, 4, 4), Vector4(180, -680, 3, 4), Vector4(430, -660, 2, 4), Vector4(560, -120, 4, 4),
	Vector4(680, 60, 2, 2), Vector4(-240, 820, 4, 4), Vector4(220, 920, 3, 4), Vector4(-40, 1020, 2, 4),
	Vector4(-720, -160, 3, 4), Vector4(-600, 100, 2, 2)
]
const RICE_YAW: Array[float] = [0.12, -0.08, 0.25, 0.05, -0.15, 0.08, -0.10, 0.04, 0.18, -0.12]
const ROAD_CHUNK: float = 320.0
const HASH_CELL: float = 32.0
const HIGHWAY_WIDTH: float = 14.0
# Kavling kosong (blok x, blok z, offset x, offset z) untuk gedung destructible.
const EMPTY_LOTS: Array[Vector4i] = [
	Vector4i(1, 2, 1, 1), Vector4i(2, 5, 1, -1), Vector4i(3, 3, -1, -1), Vector4i(3, 6, 1, 1),
	Vector4i(4, 1, -1, 1), Vector4i(5, 3, 1, -1), Vector4i(5, 5, -1, 1), Vector4i(6, 4, -1, -1)
]

const WINDOW_SHADER: String = """
shader_type spatial;
render_mode diffuse_lambert, specular_disabled;
uniform vec3 facade : source_color;
uniform vec3 glass : source_color;
uniform float ground_y = 2.0;
varying vec2 cell_pos;
varying float side;
void vertex() {
	vec3 wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	side = 1.0 - abs(wn.y);
	float u = dot(wpos.xz, vec2(-wn.z, wn.x));
	cell_pos = vec2(u / 3.0, (wpos.y - ground_y) / 3.5);
}
void fragment() {
	vec2 f = fract(cell_pos);
	float shop = step(cell_pos.y, 1.0);
	vec2 w = step(vec2(0.18, 0.22), f) * step(f, vec2(0.82, 0.80));
	float win = w.x * w.y * side;
	vec2 id = floor(cell_pos);
	float lit = max(step(0.72, fract(id.x * 0.381 + id.y * 0.627)), shop);
	ALBEDO = mix(facade * mix(0.45, 1.0, side), glass, win);
	EMISSION = vec3(0.26, 0.21, 0.12) * (win * lit);
	ROUGHNESS = 0.9;
}
"""

var _mats: Dictionary = {}
var _boxes: Dictionary = {}
var _park_trunks: Array[Transform3D] = []
var _park_crowns: Array[Transform3D] = []
var _biome: Script
var _biome_funcs: Dictionary = {}
var _flags: Script
var _flag_funcs: Dictionary = {}
var _terrain: TerrainChunkBuilder
var _seed: int = 0
var _road_hash: Dictionary = {}
var _house_hash: Dictionary = {}
var _road_tools: Dictionary = {}
var _chunk_bodies: Dictionary = {}
var _streets: Array[PackedVector2Array] = []
var _street_widths: PackedFloat32Array = PackedFloat32Array()


func get_road_waypoints() -> Array[Vector3]:
	var points: Array[Vector3] = []
	for x: float in ROADS:
		for z: float in ROADS:
			if absf(x) + absf(z) <= CORNER_CUT:
				points.append(Vector3(x, GROUND_Y + 0.1, z))
	return points


func build(world_seed: int, terrain: TerrainChunkBuilder = null) -> Dictionary:
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = world_seed + 101
	_seed = world_seed
	_road_hash.clear()
	_house_hash.clear()
	_road_tools.clear()
	_chunk_bodies.clear()
	_park_trunks.clear()
	_park_crowns.clear()
	_streets.clear()
	_street_widths.clear()
	_terrain = terrain if terrain != null else TerrainChunkBuilder.new()
	_load_biome()
	_load_flags()
	var root: Node3D = Node3D.new()
	root.name = "City"
	var slots: Array = []
	var sidewalks: Array = []
	var spots: Array[Vector3] = []
	var parks: Array = []
	_build_roads(root)
	_build_crosswalks(root)
	_build_blocks(root, rng, slots, sidewalks, spots, parks)
	_multimesh(root, _box_mesh(Vector3(0.5, 3.0, 0.5), _mat(Color(0.35, 0.22, 0.12))), _park_trunks, 160.0, false)
	_multimesh(root, _tree_mesh(false), _park_crowns, 170.0, false)
	_build_lamps(root)
	_build_street_props(root, rng)
	_build_highways(root)
	_build_local_roads(rng)
	_commit_roads(root)
	_build_suburbs(root, rng)
	_decorate_parks(root, parks)
	_add_occluders(slots)
	V6City.apply(root, _terrain, world_seed)
	return {
		"root": root,
		"road_grid_coords": ROADS.filter(func(c: float) -> bool: return CORNER_CUT - absf(c) >= 240.0),
		"building_slots": slots,
		"sidewalk_segments": sidewalks,
		"ground_y": GROUND_Y,
		"park_center": PARK_CENTER,
		"city_spots": spots
	}


# Occluder hanya di menara kotak penuh (bukan L/chamfer/bolong), maksimal 28.
func _add_occluders(slots: Array) -> void:
	var picks: Array = []
	for s: Dictionary in slots:
		var size: Vector3 = s["size"]
		var pos: Vector3 = s["pos"]
		var hollow: bool = false
		for site: Vector2 in HOLLOW_SITES:
			hollow = hollow or site.distance_to(Vector2(pos.x, pos.z)) < HOLLOW_CLEAR
		if size.y < 28.0 or hollow:
			continue
		for child: Node in (s["node"] as Node).get_children():
			if child is CollisionShape3D:
				var shape: Shape3D = (child as CollisionShape3D).shape
				if shape is BoxShape3D and (shape as BoxShape3D).size.is_equal_approx(size):
					picks.append(s)
				break
	picks.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["size"].x * a["size"].y * a["size"].z > b["size"].x * b["size"].y * b["size"].z)
	for s: Dictionary in picks.slice(0, 16):
		var size: Vector3 = s["size"]
		var box: BoxOccluder3D = BoxOccluder3D.new()
		box.size = size * Vector3(0.8, 0.9, 0.8)
		var occ: OccluderInstance3D = OccluderInstance3D.new()
		occ.occluder = box
		(s["node"] as Node).add_child(occ)


# ---------- BiomeLayout ----------
func _load_biome() -> void:
	_biome = null
	_biome_funcs.clear()
	if not ResourceLoader.exists(BIOME_PATH):
		return
	_biome = load(BIOME_PATH) as Script
	if _biome == null or not _biome.can_instantiate():
		_biome = null
		return
	for m: Dictionary in _biome.get_script_method_list():
		_biome_funcs[String(m["name"])] = true


# ---------- V3FeatureFlags dan clearance v3.0 ----------
func _load_flags() -> void:
	_flags = null
	_flag_funcs.clear()
	if not ResourceLoader.exists(FLAGS_PATH):
		return
	var res: Resource = load(FLAGS_PATH)
	if not (res is GDScript) or not (res as GDScript).can_instantiate():
		return
	_flags = res as Script
	for m: Dictionary in _flags.get_script_method_list():
		_flag_funcs[String(m["name"])] = true


func _flag(flag_name: String, fallback: bool) -> bool:
	if _flags == null:
		return fallback
	var value: Variant = _flags.get_script_constant_map().get(flag_name, fallback)
	return bool(value)


func _in_rice(p: Vector2, pad: float) -> bool:
	if _flag_funcs.has("is_in_rice_field"):
		var hit: Variant = _flags.call("is_in_rice_field", p.x, p.y, pad)
		return bool(hit)
	for i in range(RICE_FALLBACK.size()):
		var f: Vector4 = RICE_FALLBACK[i]
		var local: Vector2 = (p - Vector2(f.x, f.y)).rotated(-RICE_YAW[i])
		if absf(local.x) <= f.z * 6.0 + pad and absf(local.y) <= f.w * 6.0 + pad:
			return true
	return false


# Area milik modul v3.0: sawah, rumah ibadah desa, dan laut.
func _reserved(p: Vector2, pad: float) -> bool:
	if p.y > COAST_LIMIT_Z or _in_rice(p, pad):
		return true
	for site: Vector2 in WORSHIP_VILLAGE:
		if p.distance_to(site) < 24.0 + pad:
			return true
	return false


func _rect_distance(p: Vector2, rect: Rect2) -> float:
	return p.distance_to(p.clamp(rect.position, rect.end))


func _lot_reserved(rect: Rect2) -> bool:
	for site: Vector2 in HOLLOW_SITES:
		if _rect_distance(site, rect) < HOLLOW_CLEAR:
			return true
	for site: Vector2 in WORSHIP_CITY:
		if _rect_distance(site, rect) < WORSHIP_CITY_CLEAR:
			return true
	return false


# Jalur loop monorel x = +-120 dan z = +-120, jarak aman 10 m dari tapak gedung.
func _near_monorail(rect: Rect2) -> bool:
	var r: Rect2 = rect.grow(10.0)
	for s: float in [-MONORAIL_HALF, MONORAIL_HALF]:
		if r.position.x <= s and r.end.x >= s and r.position.y <= MONORAIL_HALF and r.end.y >= -MONORAIL_HALF:
			return true
		if r.position.y <= s and r.end.y >= s and r.position.x <= MONORAIL_HALF and r.end.x >= -MONORAIL_HALF:
			return true
	return false


# true bila tapak di pinggir grid tertabrak jalan raya BiomeLayout.
func _on_highway(rect: Rect2) -> bool:
	var mid: Vector2 = rect.get_center()
	if maxf(absf(mid.x), absf(mid.y)) < 215.0:
		return false
	for ix in range(3):
		for iz in range(3):
			var p: Vector2 = rect.position + rect.size * Vector2(ix, iz) * 0.5
			if float(_road_info(p.x, p.y).get("factor", 0.0)) > 0.9:
				return true
	return false


# Badan jalan rel tram: loop x/z = +-160 dan shuttle z = -240.
func _on_tram(p: Vector2) -> bool:
	if absf(absf(p.x) - 160.0) < 5.0 and absf(p.y) <= 165.0:
		return true
	if absf(absf(p.y) - 160.0) < 5.0 and absf(p.x) <= 165.0:
		return true
	return absf(p.y + 240.0) < 5.0 and absf(p.x) <= 225.0


func _density(x: float, z: float) -> float:
	if _biome_funcs.has("get_city_density"):
		var d: float = _biome.call("get_city_density", x, z)
		return clampf(d, 0.0, 1.0)
	return 1.0 - smoothstep(120.0, 640.0, Vector2(x, z).length())


func _road_info(x: float, z: float) -> Dictionary:
	if _biome_funcs.has("get_road_info"):
		var info: Variant = _biome.call("get_road_info", x, z)
		if info is Dictionary:
			return info
	return {}


func _blocked(x: float, z: float) -> bool:
	if _terrain.get_zone_at(x, z) in ["lake", "military", "desert"]:
		return true
	if _biome_funcs.has("get_weights"):
		var w: Dictionary = _biome.call("get_weights", x, z)
		for key: String in ["lake", "military", "desert"]:
			if float(w.get(key, 0.0)) > 0.35:
				return true
	return false


func _ground(x: float, z: float) -> float:
	if absf(x) < 335.0 and absf(z) < 335.0:
		return GROUND_Y
	return _terrain.sample_height(x, z, _seed)


# ---------- Helper ----------
func _mat(color: Color, emission: float = 0.0) -> StandardMaterial3D:
	var key: String = "%s_%s" % [color.to_html(), emission]
	if not _mats.has(key):
		var m: StandardMaterial3D = StandardMaterial3D.new()
		m.albedo_color = color
		m.roughness = 0.85
		if emission > 0.0:
			m.emission_enabled = true
			m.emission = color
			m.emission_energy_multiplier = emission
		_mats[key] = m
	return _mats[key]


func _box_mesh(size: Vector3, mat: Material) -> BoxMesh:
	var key: Array = [size, mat]
	if not _boxes.has(key):
		var mesh: BoxMesh = BoxMesh.new()
		mesh.size = size
		mesh.material = mat
		_boxes[key] = mesh
	return _boxes[key]


func _set_range(node: GeometryInstance3D, view_range: float) -> void:
	if view_range > 0.0:
		node.visibility_range_end = view_range
		node.visibility_range_end_margin = 40.0 if view_range >= HOUSE_RANGE else 20.0


func _set_shadow(node: GeometryInstance3D, shadow: bool) -> void:
	if not shadow:
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _mesh_node(parent: Node3D, mesh: Mesh, pos: Vector3, view_range: float = 0.0, shadow: bool = true) -> MeshInstance3D:
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	_set_range(mi, view_range)
	_set_shadow(mi, shadow)
	parent.add_child(mi)
	return mi


func _box(parent: Node3D, pos: Vector3, size: Vector3, mat: Material, view_range: float = 0.0, shadow: bool = true) -> MeshInstance3D:
	return _mesh_node(parent, _box_mesh(size, mat), pos, view_range, shadow)


func _body(parent: Node3D, pos: Vector3) -> StaticBody3D:
	var body: StaticBody3D = StaticBody3D.new()
	body.position = pos
	body.collision_layer = 1
	body.collision_mask = 0
	parent.add_child(body)
	return body


func _shape(body: StaticBody3D, shape: Shape3D, pos: Vector3, basis: Basis = Basis()) -> void:
	var col: CollisionShape3D = CollisionShape3D.new()
	col.shape = shape
	col.transform = Transform3D(basis, pos)
	body.add_child(col)


func _box_shape(body: StaticBody3D, pos: Vector3, size: Vector3, basis: Basis = Basis()) -> void:
	var shape: BoxShape3D = BoxShape3D.new()
	shape.size = size
	_shape(body, shape, pos, basis)


func _solid(parent: Node3D, pos: Vector3, size: Vector3, mat: Material, view_range: float = 0.0, shadow: bool = true) -> StaticBody3D:
	var body: StaticBody3D = _body(parent, pos)
	_box(body, Vector3.ZERO, size, mat, view_range, shadow)
	_box_shape(body, Vector3.ZERO, size)
	return body


# MultiMesh dipecah per petak supaya frustum culling dan visibility range bekerja.
func _multimesh(parent: Node3D, mesh: Mesh, xforms: Array, view_range: float, shadow: bool = true) -> void:
	var cells: Dictionary = {}
	for t: Transform3D in xforms:
		var key: Vector2i = Vector2i(floori(t.origin.x / CHUNK_SIZE), floori(t.origin.z / CHUNK_SIZE))
		if not cells.has(key):
			cells[key] = []
		cells[key].append(t)
	for key: Vector2i in cells:
		var list: Array = cells[key]
		var center: Vector3 = Vector3((key.x + 0.5) * CHUNK_SIZE, GROUND_Y, (key.y + 0.5) * CHUNK_SIZE)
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
		_set_range(node, view_range + CHUNK_SIZE * 0.75)
		_set_shadow(node, shadow)
		parent.add_child(node)


# ---------- Poligon (denah selalu searah: luas bertanda positif di bidang x,z) ----------
func _rect_outline(hx: float, hz: float) -> PackedVector2Array:
	return PackedVector2Array([Vector2(-hx, -hz), Vector2(hx, -hz), Vector2(hx, hz), Vector2(-hx, hz)])


func _chamfer_outline(hx: float, hz: float, c: float) -> PackedVector2Array:
	return PackedVector2Array([
		Vector2(-hx + c, -hz), Vector2(hx - c, -hz), Vector2(hx, -hz + c), Vector2(hx, hz - c),
		Vector2(hx - c, hz), Vector2(-hx + c, hz), Vector2(-hx, hz - c), Vector2(-hx, -hz + c)
	])


# Potong poligon dengan setengah bidang n.dot(p) <= limit.
func _clip(poly: PackedVector2Array, n: Vector2, limit: float) -> PackedVector2Array:
	var out: PackedVector2Array = PackedVector2Array()
	for i in range(poly.size()):
		var a: Vector2 = poly[i]
		var b: Vector2 = poly[(i + 1) % poly.size()]
		var da: float = n.dot(a) - limit
		var db: float = n.dot(b) - limit
		if da <= 0.0:
			out.append(a)
		if (da < 0.0 and db > 0.0) or (da > 0.0 and db < 0.0):
			out.append(a.lerp(b, da / (da - db)))
	return out


func _tri(st: SurfaceTool, normal: Vector3, a: Vector3, b: Vector3, c: Vector3) -> void:
	for v: Vector3 in [a, b, c]:
		st.set_normal(normal)
		st.add_vertex(v)


# Prisma tegak berpusat di y=0: surface 0 dinding, surface 1 tutup atas.
func _prism(poly: PackedVector2Array, height: float, side_mat: Material, top_mat: Material) -> ArrayMesh:
	var key: Array = ["prism", poly, height, side_mat, top_mat]
	if _boxes.has(key):
		return _boxes[key]
	var h: float = height * 0.5
	var walls: SurfaceTool = SurfaceTool.new()
	walls.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(poly.size()):
		var a: Vector2 = poly[i]
		var b: Vector2 = poly[(i + 1) % poly.size()]
		var d: Vector2 = (b - a).normalized()
		var n: Vector3 = Vector3(d.y, 0.0, -d.x)
		_tri(walls, n, Vector3(b.x, h, b.y), Vector3(a.x, h, a.y), Vector3(a.x, -h, a.y))
		_tri(walls, n, Vector3(b.x, h, b.y), Vector3(a.x, -h, a.y), Vector3(b.x, -h, b.y))
	var top: SurfaceTool = SurfaceTool.new()
	top.begin(Mesh.PRIMITIVE_TRIANGLES)
	var ids: PackedInt32Array = Geometry2D.triangulate_polygon(poly)
	for i in range(0, ids.size(), 3):
		var a: Vector2 = poly[ids[i]]
		var b: Vector2 = poly[ids[i + 1]]
		var c: Vector2 = poly[ids[i + 2]]
		if (b - a).cross(c - a) < 0.0:
			var swap: Vector2 = b
			b = c
			c = swap
		_tri(top, Vector3.UP, Vector3(a.x, h, a.y), Vector3(b.x, h, b.y), Vector3(c.x, h, c.y))
	var mesh: ArrayMesh = walls.commit()
	top.commit(mesh)
	_boxes[key] = mesh
	mesh.surface_set_material(0, side_mat)
	mesh.surface_set_material(1, top_mat)
	return mesh


# ---------- Grid inti (sudut dipotong diagonal) ----------
func _build_roads(root: Node3D) -> void:
	var asphalt: StandardMaterial3D = _mat(Color(0.13, 0.13, 0.14))
	var along_z: Array[Transform3D] = []
	var along_x: Array[Transform3D] = []
	for c: float in ROADS:
		var ext: float = minf(GRID_HALF, CORNER_CUT - absf(c))
		var length: float = ext * 2.0 + ROAD_WIDTH
		_box(root, Vector3(c, GROUND_Y + 0.02, 0.0), Vector3(ROAD_WIDTH, 0.1, length), asphalt, 0.0, false)
		_box(root, Vector3(0.0, GROUND_Y - 0.01, c), Vector3(length, 0.1, ROAD_WIDTH), asphalt, 0.0, false)
		_register_road(Vector2(c, -ext), Vector2(c, ext), ROAD_WIDTH * 0.5)
		_register_road(Vector2(-ext, c), Vector2(ext, c), ROAD_WIDTH * 0.5)
		var t: float = -ext + 4.0
		while t < ext:
			if absf(t - roundf(t / 80.0) * 80.0) >= 14.0:
				along_z.append(Transform3D(Basis(), Vector3(c, GROUND_Y + 0.105, t)))
				along_x.append(Transform3D(Basis(), Vector3(t, GROUND_Y + 0.075, c)))
			t += 8.0
	var paint: StandardMaterial3D = _mat(Color(0.95, 0.80, 0.20))
	_multimesh(root, _box_mesh(Vector3(0.25, 0.02, 4.0), paint), along_z, 200.0, false)
	_multimesh(root, _box_mesh(Vector3(4.0, 0.02, 0.25), paint), along_x, 200.0, false)
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			var a: Vector2 = Vector2(GRID_HALF * sx, (CORNER_CUT - GRID_HALF) * sz)
			var b: Vector2 = Vector2((CORNER_CUT - GRID_HALF) * sx, GRID_HALF * sz)
			var d: Vector2 = b - a
			var mid: Vector2 = (a + b) * 0.5
			var mi: MeshInstance3D = _box(root, Vector3(mid.x, GROUND_Y + 0.005, mid.y), Vector3(ROAD_WIDTH, 0.1, d.length() + 6.0), asphalt, 0.0, false)
			mi.rotation.y = atan2(d.x, d.y)
			_register_road(a, b, ROAD_WIDTH * 0.5)


# Zebra cross hanya di persimpangan dalam, tidak pernah mengarah ke rumput.
func _build_crosswalks(root: Node3D) -> void:
	var across_x: Array[Transform3D] = []
	var across_z: Array[Transform3D] = []
	for x: float in ROADS:
		for z: float in ROADS:
			if absf(x) > 250.0 or absf(z) > 250.0:
				continue
			for side: float in [-9.5, 9.5]:
				for i in range(7):
					var off: float = -5.4 + i * 1.8
					across_x.append(Transform3D(Basis(), Vector3(x + off, GROUND_Y + 0.105, z + side)))
					across_z.append(Transform3D(Basis(), Vector3(x + side, GROUND_Y + 0.075, z + off)))
	var white: StandardMaterial3D = _mat(Color(0.92, 0.92, 0.90))
	_multimesh(root, _box_mesh(Vector3(0.9, 0.02, 3.0), white), across_x, 180.0, false)
	_multimesh(root, _box_mesh(Vector3(3.0, 0.02, 0.9), white), across_z, 180.0, false)


# ---------- Blok kota ----------
func _build_blocks(root: Node3D, rng: RandomNumberGenerator, slots: Array, sidewalks: Array, spots: Array[Vector3], parks: Array) -> void:
	var styles: Array[String] = ["glass", "concrete", "brick", "sand", "slate"]
	var facades: Array[Color] = [Color(0.25, 0.42, 0.55), Color(0.60, 0.60, 0.58), Color(0.60, 0.30, 0.22), Color(0.78, 0.66, 0.46), Color(0.28, 0.30, 0.36)]
	var window_mats: Array[ShaderMaterial] = []
	for i in range(facades.size()):
		window_mats.append(V6City.facade_material(facades[i], styles[i]))

	var walk: StandardMaterial3D = _mat(Color(0.62, 0.61, 0.58))
	var curb: StandardMaterial3D = _mat(Color(0.45, 0.45, 0.43))
	var billboards: int = 0
	var helipads: int = 0
	for bx in range(BLOCK_COUNT):
		for bz in range(BLOCK_COUNT):
			var cx: float = BLOCK_START + bx * 80.0
			var cz: float = BLOCK_START + bz * 80.0
			var corner: bool = absf(cx) + absf(cz) > CORNER_CUT - 20.0
			# Batas potong diagonal dalam koordinat lokal blok.
			var cut: float = CORNER_CUT - absf(cx) - absf(cz)
			var quad: Vector2 = Vector2(signf(cx), signf(cz))
			var curb_poly: PackedVector2Array = _chamfer_outline(33.0, 33.0, 8.0)
			var walk_poly: PackedVector2Array = _chamfer_outline(32.4, 32.4, 7.8)
			var loop: PackedVector2Array = _chamfer_outline(31.5, 31.5, 7.5)
			if cut - 10.0 < 58.0:
				curb_poly = _clip(curb_poly, quad, cut - 10.0)
				walk_poly = _clip(walk_poly, quad, cut - 11.0)
				loop = _clip(loop, quad, cut - 12.5)
			_merge_flat(_prism(curb_poly, 0.1, curb, curb), Vector3(cx, GROUND_Y + 0.01, cz), "curb")
			_merge_flat(_prism(walk_poly, 0.12, walk, walk), Vector3(cx, GROUND_Y + 0.03, cz), "walk")
			for i in range(loop.size()):
				var a: Vector2 = loop[i]
				var b: Vector2 = loop[(i + 1) % loop.size()]
				sidewalks.append([Vector3(cx + a.x, GROUND_Y + 0.1, cz + a.y), Vector3(cx + b.x, GROUND_Y + 0.1, cz + b.y)])
			if Vector2(cx, cz).is_equal_approx(PARK_CENTER):
				_build_park(root, cx, cz, parks)
				continue
			if corner:
				# Sisa segitiga kecil: satu gedung sayap diagonal sejajar jalan chamfer.
				var base: Vector3 = Vector3(quad.x * 258.5, GROUND_Y, quad.y * 258.5)
				var yaw: float = atan2(quad.x, quad.y)
				var idx: int = rng.randi_range(0, styles.size() - 1)
				_add_building(root, base, 18.0, 10.0, rng.randf_range(16.0, 24.0), yaw, 0, window_mats[idx], styles[idx], slots, rng)
				continue
			for ox: int in [-1, 1]:
				for oz: int in [-1, 1]:
					var base: Vector3 = Vector3(cx + ox * 15.0, GROUND_Y, cz + oz * 15.0)
					if EMPTY_LOTS.has(Vector4i(bx, bz, ox, oz)):
						_box(root, base + Vector3(0.0, 0.11, 0.0), Vector3(LOT_SIZE, 0.02, LOT_SIZE), _mat(Color(0.50, 0.42, 0.34)), 0.0, false)
						spots.append(base)
						continue
					if absf(base.x) + absf(base.z) > CORNER_CUT - 36.0:
						continue
					var lot: Rect2 = Rect2(base.x - 12.5, base.z - 12.5, 25.0, 25.0)
					if _lot_reserved(lot) or _on_highway(lot):
						continue
					var dense: float = _density(base.x, base.z)
					var core: bool = Vector2(base.x, base.z).length() < 190.0
					var park_chance: float = 0.06 if core else 0.30
					if rng.randf() < park_chance:
						_pocket_park(root, base, rng, parks)
						continue
					var height: float = rng.randf_range(10.0, 20.0)
					if core:
						height = rng.randf_range(22.0, 38.0) + dense * rng.randf_range(4.0, 28.0)
					elif Vector2(base.x, base.z).length() < 270.0:
						height = rng.randf_range(14.0, 28.0)
					var w: float = rng.randf_range(18.0, 25.0)
					var d: float = rng.randf_range(18.0, 25.0)
					var idx: int = rng.randi_range(0, styles.size() - 1)
					var roll: float = rng.randf()
					var kind: int = 0
					if roll > 0.80:
						kind = 3
					elif roll > 0.58:
						kind = 2
					elif roll > 0.34:
						kind = 1
					var id: int = slots.size()
					var special: int = 0
					var side_len: float = maxf(w, d)
					var low_only: bool = _near_monorail(Rect2(base.x - side_len * 0.5, base.z - side_len * 0.5, side_len, side_len))
					if low_only:
						height = minf(height, MONORAIL_MAX_HEIGHT)
					if not low_only and id % 11 == 5 and billboards < 4:
						kind = 0
						special = 1
						billboards += 1
					elif height > 36.0 and helipads < 4 and id % 3 == 0:
						kind = 0
						special = 2
						helipads += 1
					_add_building(root, base, w, d, height, 0.0, kind, window_mats[idx], styles[idx], slots, rng, special)


# kind: 0 kotak, 1 menara chamfer, 2 bentuk L, 3 sayap menyempit.
# special: 0 atap biasa, 1 billboard, 2 helipad.
func _add_building(root: Node3D, base: Vector3, w: float, d: float, height: float, yaw: float, kind: int, facade: Material, style: String, slots: Array, rng: RandomNumberGenerator, special: int = 0) -> void:
	var hx: float = w * 0.5
	var hz: float = d * 0.5
	var id: int = slots.size()
	var body: StaticBody3D = _body(root, base + Vector3(0.0, height * 0.5, 0.0))
	body.rotation.y = yaw
	body.name = "Building_%d" % id
	body.set_meta("slot_id", id)
	body.set_meta("style", style)
	body.add_to_group("city_building")

	var outline: PackedVector2Array = _rect_outline(hx, hz)
	var zones: Array[Rect2] = [Rect2(-hx, -hz, w, d)]
	var turn: int = rng.randi_range(0, 3)
	if kind == 1:
		var c: float = minf(hx, hz) * 0.42
		outline = _chamfer_outline(hx, hz, c)
		zones = [Rect2(-hx + c * 0.5, -hz + c * 0.5, w - c, d - c)]
	elif kind == 2:
		var rot: float = turn * PI * 0.5
		var raw: PackedVector2Array = PackedVector2Array([Vector2(-hx, -hz), Vector2(hx, -hz), Vector2(hx, 0.0), Vector2(0.0, 0.0), Vector2(0.0, hz), Vector2(-hx, hz)])
		outline = PackedVector2Array()
		for p: Vector2 in raw:
			outline.append(p.rotated(rot))
		zones = [_rotated_rect(Rect2(-hx, -hz, w, hz), rot), _rotated_rect(Rect2(-hx, 0.0, hx, hz), rot)]
	elif kind == 3:
		var narrow: float = hx * 0.62
		outline = PackedVector2Array([Vector2(-narrow, -hz), Vector2(narrow, -hz), Vector2(hx, hz), Vector2(-hx, hz)])
		zones = [Rect2(-narrow, -hz, narrow * 2.0, d)]

	_mesh_node(body, _prism(outline, height, facade, _mat(Color(0.22, 0.22, 0.23))), Vector3.ZERO, BUILDING_RANGE, height >= 28.0)
	var size: Vector3 = Vector3(w, height, d)
	if kind == 2:
		var lo: Vector2 = outline[0]
		var hi: Vector2 = outline[0]
		for p: Vector2 in outline:
			lo = lo.min(p)
			hi = hi.max(p)
		size = Vector3(hi.x - lo.x, height, hi.y - lo.y)
		for zone: Rect2 in zones:
			var mid: Vector2 = zone.get_center()
			_box_shape(body, Vector3(mid.x, 0.0, mid.y), Vector3(zone.size.x, height, zone.size.y))
	elif kind == 0:
		_box_shape(body, Vector3.ZERO, size)
	else:
		var points: PackedVector3Array = PackedVector3Array()
		for p: Vector2 in outline:
			points.append(Vector3(p.x, -height * 0.5, p.y))
			points.append(Vector3(p.x, height * 0.5, p.y))
		var hull: ConvexPolygonShape3D = ConvexPolygonShape3D.new()
		hull.points = points
		_shape(body, hull, Vector3.ZERO)

	if special == 1:
		_add_parapet(body, outline, height * 0.5)
		_add_billboard(body, size, id % 4)
	elif special == 2:
		_add_helipad(body, size)
	else:
		_add_parapet(body, outline, height * 0.5)
		_add_roof(body, zones, height, rng, facade)
	slots.append({"id": id, "pos": base, "size": size, "style": style, "yaw": yaw, "node": body})


func _rotated_rect(r: Rect2, angle: float) -> Rect2:
	var a: Vector2 = r.position.rotated(angle)
	var b: Vector2 = r.end.rotated(angle)
	return Rect2(a, b - a).abs()


func _add_parapet(body: StaticBody3D, outline: PackedVector2Array, top: float) -> void:
	var rim: SurfaceTool = SurfaceTool.new()
	for i in range(outline.size()):
		var a: Vector2 = outline[i]
		var b: Vector2 = outline[(i + 1) % outline.size()]
		var d: Vector2 = b - a
		var mid: Vector2 = (a + b) * 0.5
		var turn: Basis = Basis(Vector3.UP, atan2(-d.y, d.x))
		rim.append_from(_box_mesh(Vector3(d.length() + 0.4, 1.1, 0.5), null), 0, Transform3D(turn, Vector3(mid.x, 0.55, mid.y)))
	var mesh: ArrayMesh = rim.commit()
	mesh.surface_set_material(0, _mat(Color(0.34, 0.30, 0.28)))
	_mesh_node(body, mesh, Vector3(0.0, top, 0.0), 150.0, false)


# Penthouse bertingkat + antena untuk menara, unit AC untuk sisanya.
func _add_roof(body: StaticBody3D, zones: Array[Rect2], height: float, rng: RandomNumberGenerator, facade: Material) -> void:
	var top: float = height * 0.5
	var main: Rect2 = zones[0]
	if height > 30.0 and rng.randf() < 0.6:
		var tier: Vector3 = Vector3(main.size.x * 0.6, rng.randf_range(5.0, 11.0), main.size.y * 0.6)
		var mid: Vector2 = main.get_center()
		var pos: Vector3 = Vector3(mid.x, top + tier.y * 0.5 + 0.1, mid.y)
		var outline: PackedVector2Array = _chamfer_outline(tier.x * 0.5, tier.z * 0.5, minf(tier.x, tier.z) * 0.18)
		_mesh_node(body, _prism(outline, tier.y, facade, _mat(Color(0.30, 0.31, 0.33))), pos, BUILDING_RANGE, false)
		_box_shape(body, pos, tier)
		_box(body, pos + Vector3(0.0, tier.y * 0.5 + 4.0, 0.0), Vector3(0.25, 8.0, 0.25), _mat(Color(0.18, 0.18, 0.2)), 130.0, false)
		_box(body, pos + Vector3(0.0, tier.y * 0.5 + 8.2, 0.0), Vector3(0.5, 0.4, 0.5), _mat(Color(1.0, 0.15, 0.1), 1.5), 130.0, false)
		return
	# Sekitar separuh atap datar rendah mendapat toren; tidak memakai rng agar denah tetap.
	if height < 28.0 and posmod(int(body.position.x + body.position.z * 3.0), 2) == 0:
		var spot: Vector2 = main.get_center() - main.size * 0.22
		body.set_meta("v6_toren", Vector3(spot.x, top, spot.y))
	var units: SurfaceTool = SurfaceTool.new()
	for i in range(rng.randi_range(2, 4)):
		var zone: Rect2 = zones[i % zones.size()].grow(-2.6)
		var unit: Vector3 = Vector3(rng.randf_range(2.0, 3.2), rng.randf_range(0.9, 1.8), rng.randf_range(2.0, 3.2))
		var p: Vector3 = Vector3(zone.position.x + rng.randf() * maxf(zone.size.x, 0.0), unit.y * 0.5 + 0.05, zone.position.y + rng.randf() * maxf(zone.size.y, 0.0))
		units.append_from(_box_mesh(unit, null), 0, Transform3D(Basis(), p))
		units.append_from(_box_mesh(Vector3(0.4, 1.8, 0.4), null), 0, Transform3D(Basis(), p + Vector3(unit.x * 0.5 + 0.3, 0.9 - unit.y * 0.5, 0.0)))
	var mesh: ArrayMesh = units.commit()
	mesh.surface_set_material(0, _mat(Color(0.48, 0.50, 0.52)))
	_mesh_node(body, mesh, Vector3(0.0, top, 0.0), 130.0, false)


func _add_helipad(body: StaticBody3D, size: Vector3) -> void:
	var top: float = size.y * 0.5
	var pad: CylinderMesh = CylinderMesh.new()
	pad.top_radius = 8.0
	pad.bottom_radius = 8.0
	pad.height = 0.3
	pad.radial_segments = 24
	pad.rings = 1
	pad.material = _mat(Color(0.18, 0.19, 0.20))
	_mesh_node(body, pad, Vector3(0.0, top + 0.15, 0.0), BUILDING_RANGE, false)
	var yellow: StandardMaterial3D = _mat(Color(1.0, 0.82, 0.1), 0.4)
	for ox: float in [-2.5, 2.5]:
		_box(body, Vector3(ox, top + 0.355, 0.0), Vector3(1.0, 0.05, 7.0), yellow, BUILDING_RANGE, false)
	_box(body, Vector3(0.0, top + 0.355, 0.0), Vector3(4.0, 0.05, 1.0), yellow, BUILDING_RANGE, false)
	_add_parapet(body, _rect_outline(size.x * 0.5 - 0.3, size.z * 0.5 - 0.3), top)
	var shape: CylinderShape3D = CylinderShape3D.new()
	shape.radius = 8.0
	shape.height = 0.3
	_shape(body, shape, Vector3(0.0, top + 0.15, 0.0))


func _add_billboard(body: StaticBody3D, size: Vector3, index: int) -> void:
	var texts: Array[String] = ["SKY DRONE", "KOPI NUSANTARA", "TERBANG AMAN", "DRONE CITY"]
	var top: float = size.y * 0.5
	_box(body, Vector3(0.0, top + 4.0, 0.0), Vector3(16.0, 6.0, 0.4), _mat(Color(0.05, 0.25, 0.55), 0.4), BILLBOARD_RANGE, false)
	for ox: float in [-6.0, 6.0]:
		_box(body, Vector3(ox, top + 0.5, 0.0), Vector3(0.4, 1.0, 0.4), _mat(Color(0.2, 0.2, 0.2)), BILLBOARD_RANGE, false)
	for side: float in [1.0, -1.0]:
		var label: Label3D = Label3D.new()
		label.text = texts[index % texts.size()]
		label.font_size = 96
		label.outline_size = 12
		label.pixel_size = 0.015
		label.double_sided = false
		label.shaded = false
		label.alpha_cut = Label3D.ALPHA_CUT_DISCARD
		label.position = Vector3(0.0, top + 4.0, 0.28 * side)
		label.rotation.y = 0.0 if side > 0.0 else PI
		_set_range(label, BILLBOARD_RANGE)
		_set_shadow(label, false)
		body.add_child(label)


# ---------- Taman ----------
func _add_tree(root: Node3D, pos: Vector3, yaw: float) -> void:
	var at: Vector3 = pos + Vector3(0.0, 1.5, 0.0)
	_box_shape(_chunk_body(root, pos.x, pos.z), at, Vector3(0.5, 3.0, 0.5))
	_park_trunks.append(Transform3D(Basis(), at))
	_park_crowns.append(Transform3D(Basis(Vector3.UP, yaw), pos + Vector3(0.0, 4.0, 0.0)))


func _pocket_park(root: Node3D, base: Vector3, rng: RandomNumberGenerator, parks: Array) -> void:
	_box(root, base + Vector3(0.0, 0.09, 0.0), Vector3(24.0, 0.06, 24.0), _mat(Color(0.25, 0.50, 0.22)), 0.0, false)
	for off: Vector3 in [Vector3(-9.5, 0.0, -9.5), Vector3(9.5, 0.0, -9.5), Vector3(-9.5, 0.0, 9.5)]:
		_add_tree(root, base + off, rng.randf() * TAU)
	parks.append({"center": base + Vector3(0.0, 0.12, 0.0), "size": Vector2(24.0, 24.0), "radius": 12.0})


func _build_park(root: Node3D, cx: float, cz: float, parks: Array) -> void:
	var y: float = GROUND_Y
	_box(root, Vector3(cx, y + 0.08, cz), Vector3(52.0, 0.08, 52.0), _mat(Color(0.25, 0.52, 0.22)), 0.0, false)
	var path: StandardMaterial3D = _mat(Color(0.74, 0.66, 0.50))
	_box(root, Vector3(cx, y + 0.135, cz), Vector3(52.0, 0.03, 4.0), path, 0.0, false)
	_box(root, Vector3(cx, y + 0.17, cz), Vector3(4.0, 0.03, 52.0), path, 0.0, false)
	for ox: float in [-23.0, 23.0]:
		for oz: float in [-23.0, -9.0, 9.0, 23.0]:
			_add_tree(root, Vector3(cx + ox, y, cz + oz), oz)
	parks.append({"center": Vector3(cx, y + 0.19, cz), "size": Vector2(52.0, 52.0), "radius": 26.0})


func _decorate_parks(root: Node3D, parks: Array) -> void:
	if ResourceLoader.exists(PARKS_PATH):
		var script: Script = load(PARKS_PATH) as Script
		if script != null and script.can_instantiate():
			for m: Dictionary in script.get_script_method_list():
				if String(m["name"]) == "build_park_decor":
					script.call("build_park_decor", root, parks, _terrain)
					return
	_fallback_park_decor(root, parks)


# Dipakai hanya bila CityParksProps belum ada: petak bunga, bangku, pergola, air mancur.
func _fallback_park_decor(root: Node3D, parks: Array) -> void:
	var flowers: Array[Transform3D] = []
	var benches: Array[Transform3D] = []
	var wood: StandardMaterial3D = _mat(Color(0.48, 0.30, 0.15))
	for park: Dictionary in parks:
		var c: Vector3 = park["center"]
		var r: float = park["radius"]
		for sx: float in [-1.0, 1.0]:
			for sz: float in [-1.0, 1.0]:
				flowers.append(Transform3D(Basis(), c + Vector3(sx * r * 0.45, 0.2, sz * r * 0.45)))
		benches.append(Transform3D(Basis(), c + Vector3(3.5, 0.5, r * 0.65)))
		if r > 20.0:
			var stone: StandardMaterial3D = _mat(Color(0.85, 0.83, 0.76))
			_box(root, c + Vector3(0.0, 0.3, 0.0), Vector3(8.0, 0.6, 8.0), stone, 300.0, false)
			_box(root, c + Vector3(0.0, 0.64, 0.0), Vector3(6.8, 0.1, 6.8), _mat(Color(0.20, 0.55, 0.80), 0.2), 300.0, false)
			_box(root, c + Vector3(0.0, 1.3, 0.0), Vector3(1.0, 1.4, 1.0), stone, 300.0, false)
			var pergola: Vector3 = c + Vector3(-13.0, 0.0, -13.0)
			for px: float in [-3.0, 3.0]:
				for pz: float in [-2.0, 2.0]:
					_box(root, pergola + Vector3(px, 1.4, pz), Vector3(0.25, 2.8, 0.25), wood, 200.0, false)
			for i in range(6):
				_box(root, pergola + Vector3(-3.0 + i * 1.2, 2.9, 0.0), Vector3(0.3, 0.15, 5.0), wood, 200.0, false)
	_multimesh(root, _box_mesh(Vector3(4.0, 0.3, 4.0), _mat(Color(0.80, 0.30, 0.45))), flowers, 180.0, false)
	_multimesh(root, _box_mesh(Vector3(2.4, 0.3, 0.8), wood), benches, 140.0, false)


func _build_lamps(root: Node3D) -> void:
	var poles: Array[Transform3D] = []
	var heads: Array[Transform3D] = []
	for road: float in ROADS:
		for block in range(BLOCK_COUNT):
			var center: float = BLOCK_START + block * 80.0
			for off: float in [-20.0, 20.0]:
				for side: float in [-8.2, 8.2]:
					if absf(road + side) > CITY_LIMIT:
						continue
					for p: Vector2 in [Vector2(road + side, center + off), Vector2(center + off, road + side)]:
						if absf(p.x) + absf(p.y) > CORNER_CUT - 12.0:
							continue
						if _on_tram(p):
							continue
						if maxf(absf(p.x), absf(p.y)) > 215.0 and float(_road_info(p.x, p.y).get("factor", 0.0)) > 0.6:
							continue
						poles.append(Transform3D(Basis(), Vector3(p.x, GROUND_Y + 3.0, p.y)))
						heads.append(Transform3D(Basis(), Vector3(p.x, GROUND_Y + 6.1, p.y)))
	_multimesh(root, _box_mesh(Vector3(0.2, 6.0, 0.2), _mat(Color(0.2, 0.21, 0.23))), poles, 190.0, false)
	_multimesh(root, _box_mesh(Vector3(0.7, 0.3, 0.7), _mat(Color(1.0, 0.9, 0.6), 1.2)), heads, 200.0, false)


# ---------- Pohon rimbun ----------
func _tree_mesh(tiered: bool) -> ArrayMesh:
	var key: String = "tree_%s" % tiered
	if _boxes.has(key):
		return _boxes[key]
	var st: SurfaceTool = SurfaceTool.new()
	if tiered:
		for i in range(3):
			var cone: CylinderMesh = CylinderMesh.new()
			cone.top_radius = 0.0
			cone.bottom_radius = 2.3 - i * 0.5
			cone.height = 2.6
			cone.radial_segments = 7
			cone.rings = 1
			st.append_from(cone, 0, Transform3D(Basis(), Vector3(0.0, -0.6 + i * 1.3, 0.0)))
	else:
		var leaf: SphereMesh = SphereMesh.new()
		leaf.radius = 1.3
		leaf.height = 2.3
		leaf.radial_segments = 7
		leaf.rings = 3
		for p: Vector3 in [Vector3(0, 0.3, 0), Vector3(1.1, -0.3, 0.2), Vector3(-1.0, -0.2, 0.5), Vector3(0.1, -0.3, -1.1), Vector3(0.2, 1.3, 0.2)]:
			st.append_from(leaf, 0, Transform3D(Basis(), p))
	var mesh: ArrayMesh = st.commit()
	mesh.surface_set_material(0, _mat(Color(0.13, 0.34, 0.15) if tiered else Color(0.21, 0.45, 0.18)))
	_boxes[key] = mesh
	return mesh


func _build_street_props(root: Node3D, rng: RandomNumberGenerator) -> void:
	var trunks: Array[Transform3D] = []
	var crowns: Array[Transform3D] = []
	var benches: Array[Transform3D] = []
	var backs: Array[Transform3D] = []
	var bins: Array[Transform3D] = []
	var pots: Array[Transform3D] = []
	var blooms: Array[Transform3D] = []
	var tree_shape: BoxShape3D = BoxShape3D.new()
	tree_shape.size = Vector3(1.4, 5.0, 1.4)
	for bx in range(BLOCK_COUNT):
		for bz in range(BLOCK_COUNT):
			var c: Vector3 = Vector3(BLOCK_START + bx * 80.0, GROUND_Y, BLOCK_START + bz * 80.0)
			var body: StaticBody3D = _body(root, c)
			body.name = "StreetTrees_%d_%d" % [bx, bz]
			for side in range(4):
				var turn: Basis = Basis(Vector3.UP, side * PI * 0.5)
				for along: float in [-24.0, -16.0, -9.0, 9.0, 16.0, 24.0]:
					var local: Vector3 = turn * Vector3(along, 0.0, 29.6)
					if absf(c.x + local.x) + absf(c.z + local.z) > CORNER_CUT - 24.0:
						continue
					var at: Vector2 = Vector2(c.x + local.x, c.z + local.z)
					if maxf(absf(at.x), absf(at.y)) > 215.0 and float(_road_info(at.x, at.y).get("factor", 0.0)) > 0.6:
						continue
					var s: float = rng.randf_range(0.75, 1.1)
					trunks.append(Transform3D(Basis(), c + local + Vector3(0.0, 1.4, 0.0)))
					crowns.append(Transform3D(Basis(Vector3.UP, rng.randf() * TAU) * Basis.from_scale(Vector3(s, s, s)), c + local + Vector3(0.0, 3.7, 0.0)))
					_shape(body, tree_shape, local + Vector3(0.0, 2.5, 0.0))
				var spot: Vector3 = c + turn * Vector3(-3.0, 0.0, 29.6)
				if absf(spot.x) + absf(spot.z) > CORNER_CUT - 24.0:
					continue
				benches.append(Transform3D(turn, c + turn * Vector3(-3.0, 0.55, 29.6)))
				backs.append(Transform3D(turn, c + turn * Vector3(-3.0, 0.95, 29.25)))
				bins.append(Transform3D(Basis(), c + turn * Vector3(3.0, 0.55, 29.6)))
				for px: float in [-12.5, 12.5]:
					pots.append(Transform3D(turn, c + turn * Vector3(px, 0.4, 29.8)))
					blooms.append(Transform3D(turn, c + turn * Vector3(px, 0.82, 29.8)))
	var wood: StandardMaterial3D = _mat(Color(0.48, 0.30, 0.15))
	_multimesh(root, _box_mesh(Vector3(0.35, 2.8, 0.35), _mat(Color(0.35, 0.22, 0.12))), trunks, 200.0, false)
	_multimesh(root, _tree_mesh(false), crowns, 220.0, false)
	_multimesh(root, _box_mesh(Vector3(2.4, 0.2, 0.8), wood), benches, 100.0, false)
	_multimesh(root, _box_mesh(Vector3(2.4, 0.6, 0.12), wood), backs, 100.0, false)
	_multimesh(root, _box_mesh(Vector3(0.6, 0.9, 0.6), _mat(Color(0.10, 0.35, 0.25))), bins, 100.0, false)
	_multimesh(root, _box_mesh(Vector3(1.2, 0.6, 0.7), _mat(Color(0.55, 0.38, 0.28))), pots, 120.0, false)
	_multimesh(root, _box_mesh(Vector3(1.0, 0.3, 0.55), _mat(Color(0.82, 0.28, 0.42))), blooms, 120.0, false)


# ---------- Indeks jalan (dipakai clearance rumah dan pohon) ----------
func _cell(p: Vector2) -> Vector2i:
	return Vector2i(floori(p.x / HASH_CELL), floori(p.y / HASH_CELL))


func _register_road(a: Vector2, b: Vector2, half: float) -> void:
	var pad: Vector2 = Vector2.ONE * (half + 14.0)
	var lo: Vector2i = _cell(a.min(b) - pad)
	var hi: Vector2i = _cell(a.max(b) + pad)
	var seg: Array = [a, b, half]
	for x in range(lo.x, hi.x + 1):
		for y in range(lo.y, hi.y + 1):
			var key: Vector2i = Vector2i(x, y)
			if not _road_hash.has(key):
				_road_hash[key] = []
			_road_hash[key].append(seg)


# true bila p lebih dekat dari clear meter (maks 14) ke tepi jalan mana pun.
func _near_road(p: Vector2, clear: float) -> bool:
	for seg: Array in _road_hash.get(_cell(p), []):
		var a: Vector2 = seg[0]
		var b: Vector2 = seg[1]
		var half: float = seg[2]
		if Geometry2D.get_closest_point_to_segment(p, a, b).distance_to(p) < half + clear:
			return true
	return float(_road_info(p.x, p.y).get("factor", 0.0)) > 0.6


# ---------- Mesh jalan (digabung per petak dan material) ----------
func _road_tool(pos: Vector2, kind: String) -> SurfaceTool:
	var cell: Vector2i = Vector2i(floori(pos.x / ROAD_CHUNK), floori(pos.y / ROAD_CHUNK))
	var key: Array = [cell, kind]
	if not _road_tools.has(key):
		var st: SurfaceTool = SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		_road_tools[key] = st
	return _road_tools[key]


func _merge_flat(mesh: ArrayMesh, at: Vector3, kind: String) -> void:
	var st: SurfaceTool = _road_tool(Vector2(at.x, at.z), kind)
	for surface in range(2):
		st.append_from(mesh, surface, Transform3D(Basis(), at))


func _commit_roads(root: Node3D) -> void:
	var colors: Dictionary = {
		"asphalt": Color(0.14, 0.14, 0.15), "curb": Color(0.45, 0.45, 0.43), "walk": Color(0.62, 0.61, 0.58), "dirt": Color(0.45, 0.33, 0.21),
		"shoulder": Color(0.48, 0.43, 0.35), "paint": Color(0.90, 0.90, 0.86)
	}
	for key: Array in _road_tools:
		var cell: Vector2i = key[0]
		var kind: String = key[1]
		var st: SurfaceTool = _road_tools[key]
		var origin: Vector3 = Vector3((cell.x + 0.5) * ROAD_CHUNK, 0.0, (cell.y + 0.5) * ROAD_CHUNK)
		# Verteks digeser supaya titik asal node ada di tengah petak (visibility range akurat).
		var shifted: SurfaceTool = SurfaceTool.new()
		shifted.append_from(st.commit(), 0, Transform3D(Basis(), -origin))
		var mesh: ArrayMesh = shifted.commit()
		mesh.surface_set_material(0, _mat(colors[kind]))
		var reach: float = 260.0 if kind == "paint" else 700.0
		_mesh_node(root, mesh, origin, reach + ROAD_CHUNK * 0.75, false)
	_road_tools.clear()


func _resample(path: PackedVector2Array) -> PackedVector2Array:
	var out: PackedVector2Array = PackedVector2Array([path[0]])
	for k in range(path.size() - 1):
		var steps: int = maxi(1, ceili(path[k].distance_to(path[k + 1]) / 4.0))
		for i in range(1, steps + 1):
			out.append(path[k].lerp(path[k + 1], float(i) / steps))
	return out


func _v(p: Vector2, lift: float) -> Vector3:
	return Vector3(p.x, maxf(_ground(p.x, p.y), 0.6) + lift, p.y)


# Pita datar mengikuti terrain, dari offset samping o0 ke o1.
func _strip(st: SurfaceTool, a: Vector2, na: Vector2, b: Vector2, nb: Vector2, o0: float, o1: float, lift: float) -> void:
	var l0: Vector3 = _v(a + na * o0, lift)
	var r0: Vector3 = _v(a + na * o1, lift)
	var l1: Vector3 = _v(b + nb * o0, lift)
	var r1: Vector3 = _v(b + nb * o1, lift)
	_tri(st, Vector3.UP, l0, l1, r0)
	_tri(st, Vector3.UP, r0, l1, r1)


func _side_normal(pts: PackedVector2Array, i: int) -> Vector2:
	var prev: Vector2 = pts[maxi(i - 1, 0)]
	var next: Vector2 = pts[mini(i + 1, pts.size() - 1)]
	var d: Vector2 = (next - prev).normalized()
	return Vector2(-d.y, d.x)


# mark: 0 tanpa marka, 1 garis tengah putus, 2 garis tengah dan tepi.
func _lay_road(pts: PackedVector2Array, width: float, lift: float, mark: int, dirt: bool = false) -> void:
	var hw: float = width * 0.5
	for i in range(pts.size() - 1):
		var a: Vector2 = pts[i]
		var b: Vector2 = pts[i + 1]
		var na: Vector2 = _side_normal(pts, i)
		var nb: Vector2 = _side_normal(pts, i + 1)
		var mid: Vector2 = (a + b) * 0.5
		var road: SurfaceTool = _road_tool(mid, "dirt" if dirt else "asphalt")
		_strip(road, a, na, b, nb, -hw, -hw * 0.5, lift)
		_strip(road, a, na, b, nb, -hw * 0.5, 0.0, lift)
		_strip(road, a, na, b, nb, 0.0, hw * 0.5, lift)
		_strip(road, a, na, b, nb, hw * 0.5, hw, lift)
		var shoulder: SurfaceTool = _road_tool(mid, "shoulder")
		_strip(shoulder, a, na, b, nb, -hw - 0.9, -hw, lift - 0.04)
		_strip(shoulder, a, na, b, nb, hw, hw + 0.9, lift - 0.04)
		if mark > 0 and not dirt:
			var paint: SurfaceTool = _road_tool(mid, "paint")
			if i % 3 != 0:
				_strip(paint, a, na, b, nb, -0.14, 0.14, lift + 0.03)
			if mark > 1:
				_strip(paint, a, na, b, nb, -hw + 0.4, -hw + 0.65, lift + 0.03)
				_strip(paint, a, na, b, nb, hw - 0.65, hw - 0.4, lift + 0.03)
		_register_road(a, b, hw)


func _add_street(path: PackedVector2Array, width: float, lift: float, mark: int) -> void:
	var pts: PackedVector2Array = _resample(path)
	_lay_road(pts, width, lift, mark)
	_streets.append(pts)
	_street_widths.append(width)


# ---------- Jalan raya: persis dari BiomeLayout.get_highways() ----------
func _build_highways(root: Node3D) -> void:
	if not _biome_funcs.has("get_highways"):
		return
	var posts: Array[Transform3D] = []
	var poles: Array[Transform3D] = []
	var heads: Array[Transform3D] = []
	var lines: Array = _biome.call("get_highways")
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
		var run: PackedVector2Array = PackedVector2Array()
		var pts: PackedVector2Array = _resample(line)
		for p: Vector2 in pts:
			# Bagian di dalam grid sudah diaspal oleh jalan grid.
			if maxf(absf(p.x), absf(p.y)) >= 240.0:
				run.append(p)
		if run.size() < 2:
			continue
		var probe: Vector2 = run[run.size() / 2]
		var info: Dictionary = _road_info(probe.x, probe.y)
		var width: float = float(info.get("width", 0.0))
		width = clampf(width, 9.0, 16.0) if width > 0.0 else HIGHWAY_WIDTH
		var dirt: bool = bool(info.get("is_dirt", false))
		_lay_road(run, width, 0.17, 2, dirt)
		_streets.append(run)
		_street_widths.append(width)
		for i in range(6, run.size() - 1):
			var n: Vector2 = _side_normal(run, i)
			if i % 25 == 12:
				var k: Vector2 = run[i] + n * (width * 0.5 + 2.0)
				posts.append(Transform3D(Basis(), _v(k, 0.5)))
			if run[i].length() < 760.0 and i % 12 == 0:
				var lp: Vector2 = run[i] - n * (width * 0.5 + 1.8)
				poles.append(Transform3D(Basis(), _v(lp, 3.0)))
				heads.append(Transform3D(Basis(), _v(lp, 6.1)))
	_multimesh(root, _box_mesh(Vector3(0.3, 1.0, 0.3), _mat(Color(0.86, 0.86, 0.82))), posts, 200.0, false)
	_multimesh(root, _box_mesh(Vector3(0.2, 6.0, 0.2), _mat(Color(0.2, 0.21, 0.23))), poles, 220.0, false)
	_multimesh(root, _box_mesh(Vector3(0.7, 0.3, 0.7), _mat(Color(1.0, 0.9, 0.6), 1.2)), heads, 240.0, false)


# ---------- Ring oktagonal, penghubung, kolektor suburb, dan gang ----------
func _ring_points() -> PackedVector2Array:
	var ring: PackedVector2Array = PackedVector2Array()
	for i in range(8):
		# Selalu di luar grid oktagonal 640 x 640 m.
		var r: float = 395.0 if i % 2 == 0 else 440.0
		if i % 4 == 2:
			r += 16.0
		ring.append(Vector2.from_angle(i * TAU / 8.0) * r)
	return ring


func _ring_hit(start: Vector2, dir: Vector2, ring: PackedVector2Array) -> Vector2:
	for i in range(ring.size()):
		var hit: Variant = Geometry2D.segment_intersects_segment(start, start + dir * 300.0, ring[i], ring[(i + 1) % ring.size()])
		if hit != null:
			return hit
	return Vector2.INF


func _buildable(p: Vector2) -> bool:
	return not _reserved(p, 8.0) and not _blocked(p.x, p.y) and _ground(p.x, p.y) > 1.4


# Titik-titik dari a ke arah b selama lahannya boleh dibangun.
func _reach(a: Vector2, b: Vector2) -> PackedVector2Array:
	var out: PackedVector2Array = PackedVector2Array([a])
	var steps: int = maxi(1, ceili(a.distance_to(b) / 12.0))
	for i in range(1, steps + 1):
		var p: Vector2 = a.lerp(b, float(i) / steps)
		if not _buildable(p):
			break
		out.append(p)
	return out


func _cul_de_sac(c: Vector2) -> void:
	var circle: PackedVector2Array = PackedVector2Array()
	for i in range(13):
		circle.append(c + Vector2.from_angle(i * TAU / 12.0) * 7.0)
	_lay_road(_resample(circle), 5.0, 0.12, 0)


func _build_local_roads(rng: RandomNumberGenerator) -> void:
	var ring: PackedVector2Array = _ring_points()
	var closed: PackedVector2Array = ring.duplicate()
	closed.append(ring[0])
	_add_street(closed, 11.0, 0.15, 1)
	# Setiap ujung grid tersambung ke ring, tidak ada jalan putus.
	for dir: Vector2 in [Vector2.RIGHT, Vector2.LEFT, Vector2.DOWN, Vector2.UP]:
		var side: Vector2 = Vector2(absf(dir.y), absf(dir.x))
		for c: float in [-240.0, -160.0, -80.0, 0.0, 80.0, 160.0, 240.0]:
			var start: Vector2 = dir * minf(GRID_HALF, CORNER_CUT - absf(c)) + side * c
			var hit: Vector2 = _ring_hit(start, dir, ring)
			if hit != Vector2.INF:
				_add_street(PackedVector2Array([start, hit]), 8.0, 0.13, 0)
	for i in range(4):
		var diag: Vector2 = Vector2.from_angle(PI * 0.25 + i * PI * 0.5)
		var start: Vector2 = Vector2(signf(diag.x), signf(diag.y)) * (CORNER_CUT * 0.5)
		_add_street(PackedVector2Array([start, ring[i * 2 + 1]]), 8.0, 0.13, 0)

	var ends: Array[Vector2] = []
	var linked: Array[bool] = []
	for i in range(8):
		var out: Vector2 = ring[i].normalized()
		var side: Vector2 = Vector2(-out.y, out.x)
		var bend: Vector2 = ring[i] + out * 70.0 + side * rng.randf_range(-24.0, 24.0)
		var far: Vector2 = out * rng.randf_range(640.0, 700.0)
		var path: PackedVector2Array = _reach(ring[i], bend)
		if path[path.size() - 1].distance_to(bend) < 1.0:
			var tail: PackedVector2Array = _reach(bend, far)
			path.append_array(tail.slice(1))
		if path.size() < 4:
			ends.append(Vector2.INF)
			linked.append(true)
			continue
		_add_street(path, 7.0, 0.14, 0)
		ends.append(path[path.size() - 1])
		linked.append(false)
		# Gang tegak lurus di tengah kolektor, ujungnya bundaran.
		var mid: Vector2 = path[path.size() / 2]
		for s: float in [-1.0, 1.0]:
			var lane: PackedVector2Array = _reach(mid, mid + side * s * rng.randf_range(48.0, 70.0))
			if lane.size() >= 4:
				_add_street(lane, 4.5, 0.11, 0)
				_cul_de_sac(lane[lane.size() - 1])

	# Lingkar luar menyambung ujung kolektor bertetangga.
	for i in range(8):
		var j: int = (i + 1) % 8
		if ends[i] == Vector2.INF or ends[j] == Vector2.INF:
			continue
		var mid: Vector2 = (ends[i] + ends[j]).normalized() * ((ends[i].length() + ends[j].length()) * 0.5)
		var first: PackedVector2Array = _reach(ends[i], mid)
		var second: PackedVector2Array = _reach(mid, ends[j])
		if first[first.size() - 1].distance_to(mid) > 1.0 or second[second.size() - 1].distance_to(ends[j]) > 1.0:
			continue
		first.append_array(second.slice(1))
		_add_street(first, 6.0, 0.12, 0)
		linked[i] = true
		linked[j] = true
	for i in range(8):
		if not linked[i]:
			_cul_de_sac(ends[i])


# ---------- Suburb: rumah berjajar di tepi jalan dengan driveway ----------
func _chunk_body(root: Node3D, x: float, z: float) -> StaticBody3D:
	var key: Vector2i = Vector2i(floori(x / CHUNK_SIZE), floori(z / CHUNK_SIZE))
	if not _chunk_bodies.has(key):
		_chunk_bodies[key] = _body(root, Vector3.ZERO)
	return _chunk_bodies[key]


func _house_free(p: Vector2, radius: float) -> bool:
	if p.y > COAST_LIMIT_Z or _in_rice(p, 10.0) or _reserved(p, radius):
		return false
	var key: Vector2i = _cell(p)
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			for h: Vector3 in _house_hash.get(key + Vector2i(dx, dz), []):
				if p.distance_to(Vector2(h.x, h.y)) < radius + h.z:
					return false
	return true


func _build_suburbs(root: Node3D, rng: RandomNumberGenerator) -> void:
	var walls: Array = [[], [], [], []]
	var roofs: Array = [[], [], [], []]
	var fences: Array[Transform3D] = []
	var drives: Array[Transform3D] = []
	# Perumahan organik diisi rural_housing_builder.gd (Akun 6) bila saklarnya aktif.
	var old_houses: bool = not _flag("ENABLE_RURAL_HOUSING", true)
	var street_count: int = _streets.size() if old_houses else 0
	for s in range(street_count):
		var pts: PackedVector2Array = _streets[s]
		var half: float = _street_widths[s] * 0.5
		var i: int = 3
		while i < pts.size() - 1:
			var n: Vector2 = _side_normal(pts, i)
			for side: float in [-1.0, 1.0]:
				_try_house(root, rng, pts[i], n * side, half, walls, roofs, fences, drives)
			i += 5
	var wall_colors: Array[Color] = [Color(0.86, 0.78, 0.62), Color(0.80, 0.55, 0.40), Color(0.72, 0.76, 0.66), Color(0.55, 0.44, 0.34)]
	var roof_colors: Array[Color] = [Color(0.62, 0.22, 0.14), Color(0.72, 0.38, 0.16), Color(0.42, 0.24, 0.18), Color(0.55, 0.45, 0.22)]
	for i in range(4):
		var prism: PrismMesh = PrismMesh.new()
		prism.size = Vector3.ONE
		prism.material = _mat(roof_colors[i])
		_multimesh(root, _box_mesh(Vector3.ONE, _mat(wall_colors[i])), walls[i], HOUSE_RANGE, false)
		_multimesh(root, prism, roofs[i], HOUSE_RANGE, false)
	_multimesh(root, _box_mesh(Vector3.ONE, _mat(Color(0.58, 0.46, 0.30))), fences, 180.0, false)
	_multimesh(root, _box_mesh(Vector3.ONE, _mat(Color(0.30, 0.29, 0.28))), drives, 280.0, false)
	_build_vegetation(root, rng)


func _try_house(root: Node3D, rng: RandomNumberGenerator, street: Vector2, out: Vector2, half: float, walls: Array, roofs: Array, fences: Array[Transform3D], drives: Array[Transform3D]) -> void:
	var shed: bool = rng.randf() < 0.12
	var size: Vector3 = Vector3(rng.randf_range(7.0, 10.0), rng.randf_range(3.2, 5.0), rng.randf_range(7.0, 10.0))
	if shed:
		size = Vector3(5.0, 2.6, 6.0)
	var p: Vector2 = street + out * (half + 7.0 + size.z * 0.5)
	if maxf(absf(p.x), absf(p.y)) < 345.0 or p.length() > 780.0:
		return
	if rng.randf() > 0.4 + _density(p.x, p.y) * 0.7:
		return
	var radius: float = Vector2(size.x, size.z).length() * 0.5
	if not _house_free(p, radius + 0.4) or _near_road(p, radius + 1.0) or _blocked(p.x, p.y):
		return
	# Sumbu +Z lokal (depan rumah) menghadap jalan.
	var turn: Basis = Basis(Vector3.UP, atan2(-out.x, -out.y))
	var low: float = 1.0e9
	var high: float = -1.0e9
	for sx: float in [-0.5, 0.5]:
		for sz: float in [-0.5, 0.5]:
			var corner: Vector3 = turn * Vector3(size.x * sx, 0.0, size.z * sz)
			var h: float = _ground(p.x + corner.x, p.y + corner.z)
			low = minf(low, h)
			high = maxf(high, h)
	if low < 1.4 or high - low > 2.0:
		return
	var total: float = size.y + high - low + 0.6
	var center: Vector3 = Vector3(p.x, low - 0.6 + total * 0.5, p.y)
	var full: Vector3 = Vector3(size.x, total, size.z)
	var color: int = rng.randi_range(0, 3)
	walls[3 if shed else color].append(Transform3D(turn * Basis.from_scale(full), center))
	var roof_h: float = 1.2 if shed else rng.randf_range(2.0, 3.2)
	roofs[rng.randi_range(0, 3)].append(Transform3D(turn * Basis.from_scale(Vector3(size.x + 1.0, roof_h, size.z + 0.8)), Vector3(p.x, center.y + total * 0.5 + roof_h * 0.5, p.y)))
	_box_shape(_chunk_body(root, p.x, p.y), center + Vector3(0.0, roof_h * 0.3, 0.0), full + Vector3(0.0, roof_h * 0.6, 0.0), turn)
	var key: Vector2i = _cell(p)
	if not _house_hash.has(key):
		_house_hash[key] = []
	_house_hash[key].append(Vector3(p.x, p.y, radius))

	# Driveway dari tepi jalan sampai pintu depan.
	var from: Vector2 = street + out * (half - 0.2)
	var to: Vector2 = p - out * (size.z * 0.5 - 0.2)
	var a: Vector3 = _v(from, 0.09)
	var forward: Vector3 = _v(to, 0.09) - a
	var right: Vector3 = Vector3.UP.cross(forward).normalized()
	var up: Vector3 = forward.cross(right).normalized()
	drives.append(Transform3D(Basis(right * 2.4, up * 0.08, forward), a + forward * 0.5))
	_register_road(from, to, 1.2)

	if shed or rng.randf() > 0.5:
		return
	for sx: float in [-1.0, 1.0]:
		var off: Vector3 = turn * Vector3(sx * (size.x * 0.5 + 1.6), 0.0, 0.0)
		var fy: float = _ground(p.x + off.x, p.y + off.z)
		if absf(fy - low) < 1.2 and not _near_road(Vector2(p.x + off.x, p.y + off.z), 1.0):
			fences.append(Transform3D(turn * Basis.from_scale(Vector3(0.15, 0.8, size.z + 3.0)), Vector3(p.x + off.x, fy + 0.4, p.y + off.z)))


func _build_vegetation(root: Node3D, rng: RandomNumberGenerator) -> void:
	var trunks: Array[Transform3D] = []
	var broad: Array[Transform3D] = []
	var tiered: Array[Transform3D] = []
	var bushes: Array[Transform3D] = []
	var trunk_shape: BoxShape3D = BoxShape3D.new()
	trunk_shape.size = Vector3(0.9, 3.0, 0.9)
	var x: float = -880.0
	while x <= 880.0:
		var z: float = -880.0
		while z <= 880.0:
			var p: Vector2 = Vector2(x + rng.randf_range(-9.0, 9.0), z + rng.randf_range(-9.0, 9.0))
			z += 21.0
			if maxf(absf(p.x), absf(p.y)) < 342.0 or rng.randf() > 0.34 * (1.0 - smoothstep(720.0, 900.0, p.length())):
				continue
			if not _house_free(p, 2.0) or _near_road(p, 3.5) or _blocked(p.x, p.y):
				continue
			var y: float = _ground(p.x, p.y)
			if y < 1.4:
				continue
			var s: float = rng.randf_range(0.8, 1.35)
			var turn: Basis = Basis(Vector3.UP, rng.randf() * TAU)
			if rng.randf() < 0.45:
				bushes.append(Transform3D(turn * Basis.from_scale(Vector3(s * 0.55, s * 0.4, s * 0.55)), Vector3(p.x, y + 0.4 * s, p.y)))
				continue
			trunks.append(Transform3D(Basis(), Vector3(p.x, y + 1.3, p.y)))
			var crown: Transform3D = Transform3D(turn * Basis.from_scale(Vector3(s, s, s)), Vector3(p.x, y + 2.4 + s, p.y))
			if rng.randf() < 0.3:
				tiered.append(crown)
			else:
				broad.append(crown)
			_shape(_chunk_body(root, p.x, p.y), trunk_shape, Vector3(p.x, y + 1.5, p.y))
		x += 21.0
	_multimesh(root, _box_mesh(Vector3(0.45, 3.0, 0.45), _mat(Color(0.35, 0.22, 0.12))), trunks, 260.0, false)
	_multimesh(root, _tree_mesh(false), broad, 420.0, false)
	_multimesh(root, _tree_mesh(true), tiered, 420.0, false)
	_multimesh(root, _tree_mesh(false), bushes, 180.0, false)
