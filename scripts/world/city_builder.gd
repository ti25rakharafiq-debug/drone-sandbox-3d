class_name CityBuilder
extends RefCounted
# Akun 4 - kota organik: downtown, mid-rise, suburb, jalan raya, pohon rimbun.

const ROADS: Array[float] = [-240.0, -160.0, -80.0, 0.0, 80.0, 160.0, 240.0]
const ROAD_WIDTH: float = 14.0
const GROUND_Y: float = 2.0
const PARK_CENTER: Vector2 = Vector2(40.0, 40.0)
const CHUNK_SIZE: float = 160.0
const LOT_SIZE: float = 26.0
const BUILDING_RANGE: float = 900.0
const BILLBOARD_RANGE: float = 320.0
const HOUSE_RANGE: float = 550.0
const CITY_LIMIT: float = 247.0
const BIOME_PATH: String = "res://scripts/world/biome_layout.gd"
# Kavling kosong (blok x, blok z, offset x, offset z) untuk gedung destructible.
const EMPTY_LOTS: Array[Vector4i] = [
	Vector4i(0, 1, 1, 1), Vector4i(1, 4, 1, -1), Vector4i(2, 2, -1, -1), Vector4i(2, 5, 1, 1),
	Vector4i(3, 0, -1, 1), Vector4i(4, 2, 1, -1), Vector4i(4, 4, -1, 1), Vector4i(5, 3, -1, -1)
]

const WINDOW_SHADER: String = """
shader_type spatial;
uniform vec3 facade : source_color;
uniform vec3 glass : source_color;
uniform float ground_y = 2.0;
varying vec2 cell_pos;
varying float side;
void vertex() {
	vec3 wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	side = 1.0 - abs(NORMAL.y);
	float u = mix(wpos.x, wpos.z, abs(NORMAL.x));
	cell_pos = vec2(u / 3.0, (wpos.y - ground_y) / 3.5);
}
void fragment() {
	vec2 f = fract(cell_pos);
	vec2 aa = clamp(fwidth(cell_pos), vec2(0.001), vec2(0.5));
	float shop = step(cell_pos.y, 1.0);
	vec2 lo = vec2(0.18, mix(0.24, 0.09, shop));
	vec2 hi = vec2(0.82, 0.80);
	vec2 w = smoothstep(lo - aa, lo + aa, f) * (vec2(1.0) - smoothstep(hi - aa, hi + aa, f));
	float win = w.x * w.y * side;
	vec2 id = floor(cell_pos);
	float rnd = fract(id.x * 0.381 + id.y * 0.627 + id.x * id.y * 0.173);
	float lit = max(step(0.72, rnd), shop);
	float band = (1.0 - step(0.07, f.y)) * side;
	float awning = step(0.8, cell_pos.y) * step(cell_pos.y, 0.97) * side;
	vec3 wall = facade * (1.0 - 0.3 * band) * mix(0.45, 1.0, side);
	wall = mix(wall, facade.brg * 0.8, awning);
	ALBEDO = mix(wall, glass + vec3(0.04, 0.07, 0.10) * f.y, win);
	EMISSION = vec3(1.0, 0.82, 0.48) * (win * lit * mix(0.30, 0.18, shop));
	ROUGHNESS = mix(0.9, 0.18, win);
	METALLIC = 0.35 * win;
}
"""

var _mats: Dictionary = {}
var _boxes: Dictionary = {}
var _biome: Script
var _biome_funcs: Dictionary = {}
var _terrain: TerrainChunkBuilder
var _seed: int = 0
var _road_cells: Dictionary = {}
var _taken: Dictionary = {}
var _chunk_bodies: Dictionary = {}


func get_road_waypoints() -> Array[Vector3]:
	var points: Array[Vector3] = []
	for x: float in ROADS:
		for z: float in ROADS:
			points.append(Vector3(x, GROUND_Y + 0.1, z))
	return points


func build(world_seed: int) -> Dictionary:
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = world_seed + 101
	_seed = world_seed
	_road_cells.clear()
	_taken.clear()
	_chunk_bodies.clear()
	_terrain = TerrainChunkBuilder.new()
	_load_biome()
	var root: Node3D = Node3D.new()
	root.name = "City"
	var slots: Array = []
	var sidewalks: Array = []
	var spots: Array[Vector3] = []
	_build_roads(root)
	_build_crosswalks(root)
	_build_blocks(root, rng, slots, sidewalks, spots)
	_build_lamps(root)
	_build_street_props(root, rng)
	_build_outer_roads(root, rng)
	_build_suburbs(root, rng)
	return {
		"root": root,
		"road_grid_coords": ROADS.duplicate(),
		"building_slots": slots,
		"sidewalk_segments": sidewalks,
		"ground_y": GROUND_Y,
		"park_center": PARK_CENTER,
		"city_spots": spots
	}


# ---------- BiomeLayout (opsional, dengan fallback) ----------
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


func _warped_radius(x: float, z: float) -> float:
	var w: float = sin(x * 0.019 + z * 0.007) * 0.6 + sin(z * 0.023 - x * 0.011) * 0.4
	if _biome_funcs.has("warp_noise"):
		w = _biome.call("warp_noise", x, z)
	if absf(w) <= 1.0:
		w *= 45.0
	return Vector2(x, z).length() + clampf(w, -60.0, 60.0)


func _density(x: float, z: float) -> float:
	if _biome_funcs.has("get_city_density"):
		var d: float = _biome.call("get_city_density", x, z)
		return clampf(d, 0.0, 1.0)
	return 1.0 - smoothstep(120.0, 640.0, _warped_radius(x, z))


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
	if absf(x) < 262.0 and absf(z) < 262.0:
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


func _solid(parent: Node3D, pos: Vector3, size: Vector3, mat: Material, view_range: float = 0.0, shadow: bool = true) -> StaticBody3D:
	var body: StaticBody3D = _body(parent, pos)
	_box(body, Vector3.ZERO, size, mat, view_range, shadow)
	var shape: BoxShape3D = BoxShape3D.new()
	shape.size = size
	_shape(body, shape, Vector3.ZERO)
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


# ---------- Jalan kota ----------
func _build_roads(root: Node3D) -> void:
	var asphalt: StandardMaterial3D = _mat(Color(0.13, 0.13, 0.14))
	var length: float = 480.0 + ROAD_WIDTH
	for c: float in ROADS:
		_box(root, Vector3(c, GROUND_Y + 0.02, 0.0), Vector3(ROAD_WIDTH, 0.1, length), asphalt, 0.0, false)
		_box(root, Vector3(0.0, GROUND_Y - 0.01, c), Vector3(length, 0.1, ROAD_WIDTH), asphalt, 0.0, false)
	var along_z: Array[Transform3D] = []
	var along_x: Array[Transform3D] = []
	for c: float in ROADS:
		var t: float = -236.0
		while t < 240.0:
			if absf(t - roundf(t / 80.0) * 80.0) >= 14.0:
				along_z.append(Transform3D(Basis(), Vector3(c, GROUND_Y + 0.095, t)))
				along_x.append(Transform3D(Basis(), Vector3(t, GROUND_Y + 0.065, c)))
			t += 8.0
	var paint: StandardMaterial3D = _mat(Color(0.95, 0.80, 0.20))
	_multimesh(root, _box_mesh(Vector3(0.25, 0.02, 4.0), paint), along_z, 200.0, false)
	_multimesh(root, _box_mesh(Vector3(4.0, 0.02, 0.25), paint), along_x, 200.0, false)


# Zebra cross hanya di persimpangan dalam, tidak pernah mengarah ke rumput.
func _build_crosswalks(root: Node3D) -> void:
	var across_x: Array[Transform3D] = []
	var across_z: Array[Transform3D] = []
	for x: float in ROADS:
		for z: float in ROADS:
			if absf(x) > 170.0 or absf(z) > 170.0:
				continue
			for side: float in [-9.5, 9.5]:
				for i in range(7):
					var off: float = -5.4 + i * 1.8
					across_x.append(Transform3D(Basis(), Vector3(x + off, GROUND_Y + 0.095, z + side)))
					across_z.append(Transform3D(Basis(), Vector3(x + side, GROUND_Y + 0.065, z + off)))
	var white: StandardMaterial3D = _mat(Color(0.92, 0.92, 0.90))
	_multimesh(root, _box_mesh(Vector3(0.9, 0.02, 3.0), white), across_x, 180.0, false)
	_multimesh(root, _box_mesh(Vector3(3.0, 0.02, 0.9), white), across_z, 180.0, false)


# ---------- Blok kota ----------
func _build_blocks(root: Node3D, rng: RandomNumberGenerator, slots: Array, sidewalks: Array, spots: Array[Vector3]) -> void:
	var styles: Array[String] = ["glass", "concrete", "brick", "sand", "slate"]
	var facades: Array[Color] = [Color(0.25, 0.42, 0.55), Color(0.60, 0.60, 0.58), Color(0.60, 0.30, 0.22), Color(0.78, 0.66, 0.46), Color(0.28, 0.30, 0.36)]
	var shader: Shader = Shader.new()
	shader.code = WINDOW_SHADER
	var window_mats: Array[ShaderMaterial] = []
	for color: Color in facades:
		var sm: ShaderMaterial = ShaderMaterial.new()
		sm.shader = shader
		sm.set_shader_parameter("facade", color)
		sm.set_shader_parameter("glass", Color(0.08, 0.12, 0.18))
		sm.set_shader_parameter("ground_y", GROUND_Y)
		window_mats.append(sm)

	var walk: StandardMaterial3D = _mat(Color(0.62, 0.61, 0.58))
	var curb: StandardMaterial3D = _mat(Color(0.45, 0.45, 0.43))
	var billboards: int = 0
	var helipads: int = 0
	for bx in range(6):
		for bz in range(6):
			var cx: float = -200.0 + bx * 80.0
			var cz: float = -200.0 + bz * 80.0
			_box(root, Vector3(cx, GROUND_Y + 0.01, cz), Vector3(66.0, 0.1, 66.0), curb, 0.0, false)
			_box(root, Vector3(cx, GROUND_Y + 0.03, cz), Vector3(64.8, 0.12, 64.8), walk, 0.0, false)
			_add_sidewalk_loop(sidewalks, cx, cz)
			if Vector2(cx, cz).is_equal_approx(PARK_CENTER):
				_build_park(root, cx, cz)
				continue
			for ox: int in [-1, 1]:
				for oz: int in [-1, 1]:
					var base: Vector3 = Vector3(cx + ox * 15.0, GROUND_Y, cz + oz * 15.0)
					if EMPTY_LOTS.has(Vector4i(bx, bz, ox, oz)):
						_box(root, base + Vector3(0.0, 0.11, 0.0), Vector3(LOT_SIZE, 0.02, LOT_SIZE), _mat(Color(0.50, 0.42, 0.34)), 0.0, false)
						spots.append(base)
						continue
					var radius: float = _warped_radius(base.x, base.z)
					var core: bool = radius < 210.0
					# Pinggiran dan sebagian mid-rise jadi taman kecil agar siluet tidak kotak.
					if (radius > 310.0 and rng.randf() < 0.7) or (not core and rng.randf() < 0.14):
						_pocket_park(root, base, rng)
						continue
					var dense: float = _density(base.x, base.z)
					var height: float = rng.randf_range(10.0, 20.0)
					if core:
						height = rng.randf_range(22.0, 38.0) + dense * rng.randf_range(4.0, 28.0)
					elif radius > 290.0:
						height = rng.randf_range(7.0, 11.0)
					var size: Vector3 = Vector3(rng.randf_range(18.0, 25.0), height, rng.randf_range(18.0, 25.0))
					var idx: int = rng.randi_range(0, styles.size() - 1)
					var id: int = slots.size()
					var body: StaticBody3D = _solid(root, base + Vector3(0.0, height * 0.5, 0.0), size, window_mats[idx], BUILDING_RANGE)
					body.name = "Building_%d" % id
					body.set_meta("slot_id", id)
					body.set_meta("style", styles[idx])
					body.add_to_group("city_building")
					if id % 31 == 5 and billboards < 4:
						_add_billboard(body, size, billboards)
						billboards += 1
					elif height > 36.0 and helipads < 4 and id % 3 == 0:
						_add_helipad(body, size)
						helipads += 1
					else:
						_add_roof(body, size, rng, window_mats[idx])
					slots.append({"id": id, "pos": base, "size": size, "style": styles[idx], "yaw": 0.0, "node": body})


func _add_roof(body: StaticBody3D, size: Vector3, rng: RandomNumberGenerator, facade: Material) -> void:
	var top: float = size.y * 0.5
	var hx: float = size.x * 0.5
	var hz: float = size.z * 0.5
	_box(body, Vector3(0.0, top + 0.06, 0.0), Vector3(size.x - 0.9, 0.06, size.z - 0.9), _mat(Color(0.22, 0.22, 0.23)), BUILDING_RANGE, false)
	var rim: SurfaceTool = SurfaceTool.new()
	for s: float in [-1.0, 1.0]:
		rim.append_from(_box_mesh(Vector3(size.x + 0.4, 1.1, 0.5), null), 0, Transform3D(Basis(), Vector3(0.0, 0.55, s * (hz - 0.1))))
		rim.append_from(_box_mesh(Vector3(0.5, 1.1, size.z - 0.7), null), 0, Transform3D(Basis(), Vector3(s * (hx - 0.1), 0.55, 0.0)))
	var rim_mesh: ArrayMesh = rim.commit()
	rim_mesh.surface_set_material(0, _mat(Color(0.34, 0.30, 0.28)))
	_mesh_node(body, rim_mesh, Vector3(0.0, top, 0.0), BUILDING_RANGE)
	if size.y > 30.0 and rng.randf() < 0.6:
		var tier: Vector3 = Vector3(size.x * 0.6, rng.randf_range(5.0, 11.0), size.z * 0.6)
		var pos: Vector3 = Vector3(0.0, top + tier.y * 0.5 + 0.1, 0.0)
		_box(body, pos, tier, facade, BUILDING_RANGE)
		var tier_shape: BoxShape3D = BoxShape3D.new()
		tier_shape.size = tier
		_shape(body, tier_shape, pos)
		_box(body, pos + Vector3(0.0, tier.y * 0.5 + 0.2, 0.0), Vector3(tier.x + 0.6, 0.4, tier.z + 0.6), _mat(Color(0.30, 0.31, 0.33)), BUILDING_RANGE, false)
		_box(body, pos + Vector3(0.0, tier.y * 0.5 + 4.4, 0.0), Vector3(0.25, 8.0, 0.25), _mat(Color(0.18, 0.18, 0.2)), 420.0, false)
		_box(body, pos + Vector3(0.0, tier.y * 0.5 + 8.6, 0.0), Vector3(0.5, 0.4, 0.5), _mat(Color(1.0, 0.15, 0.1), 1.5), 420.0, false)
		return
	var units: SurfaceTool = SurfaceTool.new()
	for i in range(rng.randi_range(2, 4)):
		var unit: Vector3 = Vector3(rng.randf_range(2.0, 3.6), rng.randf_range(0.9, 1.8), rng.randf_range(2.0, 3.6))
		var p: Vector3 = Vector3(rng.randf_range(-hx + 3.0, hx - 3.0), unit.y * 0.5 + 0.1, rng.randf_range(-hz + 3.0, hz - 3.0))
		units.append_from(_box_mesh(unit, null), 0, Transform3D(Basis(), p))
		units.append_from(_box_mesh(Vector3(0.45, 1.8, 0.45), null), 0, Transform3D(Basis(), p + Vector3(unit.x * 0.5 + 0.5, 0.9 - unit.y * 0.5, 0.0)))
	var unit_mesh: ArrayMesh = units.commit()
	unit_mesh.surface_set_material(0, _mat(Color(0.48, 0.50, 0.52)))
	_mesh_node(body, unit_mesh, Vector3(0.0, top, 0.0), 420.0, false)


func _add_helipad(body: StaticBody3D, size: Vector3) -> void:
	var top: float = size.y * 0.5
	var pad: CylinderMesh = CylinderMesh.new()
	pad.top_radius = 8.0
	pad.bottom_radius = 8.0
	pad.height = 0.3
	pad.radial_segments = 24
	pad.rings = 1
	pad.material = _mat(Color(0.18, 0.19, 0.20))
	_mesh_node(body, pad, Vector3(0.0, top + 0.15, 0.0), BUILDING_RANGE)
	var yellow: StandardMaterial3D = _mat(Color(1.0, 0.82, 0.1), 0.4)
	for ox: float in [-2.5, 2.5]:
		_box(body, Vector3(ox, top + 0.355, 0.0), Vector3(1.0, 0.05, 7.0), yellow, BUILDING_RANGE, false)
	_box(body, Vector3(0.0, top + 0.355, 0.0), Vector3(4.0, 0.05, 1.0), yellow, BUILDING_RANGE, false)
	var hx: float = size.x * 0.5 - 0.3
	var hz: float = size.z * 0.5 - 0.3
	var rim: StandardMaterial3D = _mat(Color(0.34, 0.30, 0.28))
	for s: float in [-1.0, 1.0]:
		_box(body, Vector3(0.0, top + 0.5, s * hz), Vector3(size.x, 1.0, 0.5), rim, BUILDING_RANGE, false)
		_box(body, Vector3(s * hx, top + 0.5, 0.0), Vector3(0.5, 1.0, size.z - 1.2), rim, BUILDING_RANGE, false)
	var shape: CylinderShape3D = CylinderShape3D.new()
	shape.radius = 8.0
	shape.height = 0.3
	_shape(body, shape, Vector3(0.0, top + 0.15, 0.0))


func _add_sidewalk_loop(sidewalks: Array, cx: float, cz: float) -> void:
	var y: float = GROUND_Y + 0.1
	var r: float = 31.5
	var corners: Array[Vector3] = [Vector3(cx - r, y, cz - r), Vector3(cx + r, y, cz - r), Vector3(cx + r, y, cz + r), Vector3(cx - r, y, cz + r)]
	for i in range(4):
		var segment: Array = [corners[i], corners[(i + 1) % 4]]
		sidewalks.append(segment)


func _pocket_park(root: Node3D, base: Vector3, rng: RandomNumberGenerator) -> void:
	_box(root, base + Vector3(0.0, 0.09, 0.0), Vector3(24.0, 0.06, 24.0), _mat(Color(0.25, 0.50, 0.22)), 0.0, false)
	var wood: StandardMaterial3D = _mat(Color(0.48, 0.30, 0.15))
	_box(root, base + Vector3(0.0, 0.6, 7.0), Vector3(2.4, 0.2, 0.8), wood, 140.0, false)
	_box(root, base + Vector3(0.0, 1.0, 7.45), Vector3(2.4, 0.6, 0.12), wood, 140.0, false)
	var tree: ArrayMesh = _tree_mesh(false)
	var trunk: StandardMaterial3D = _mat(Color(0.35, 0.22, 0.12))
	for off: Vector3 in [Vector3(-7.0, 0.0, -6.0), Vector3(7.0, 0.0, -2.0), Vector3(-5.0, 0.0, 7.0)]:
		_solid(root, base + off + Vector3(0.0, 1.5, 0.0), Vector3(0.5, 3.0, 0.5), trunk, 320.0, false)
		var mi: MeshInstance3D = _mesh_node(root, tree, base + off + Vector3(0.0, 4.0, 0.0), 320.0, false)
		mi.rotation.y = rng.randf() * TAU


func _build_park(root: Node3D, cx: float, cz: float) -> void:
	var y: float = GROUND_Y
	_box(root, Vector3(cx, y + 0.08, cz), Vector3(56.0, 0.08, 56.0), _mat(Color(0.25, 0.52, 0.22)), 0.0, false)
	var path: StandardMaterial3D = _mat(Color(0.74, 0.66, 0.50))
	_box(root, Vector3(cx, y + 0.135, cz), Vector3(56.0, 0.03, 4.0), path, 0.0, false)
	_box(root, Vector3(cx, y + 0.17, cz), Vector3(4.0, 0.03, 56.0), path, 0.0, false)
	_box(root, Vector3(cx + 13.0, y + 0.13, cz + 13.0), Vector3(14.0, 0.04, 12.0), _mat(Color(0.15, 0.45, 0.70)), 0.0, false)
	var stone: StandardMaterial3D = _mat(Color(0.85, 0.83, 0.76))
	_solid(root, Vector3(cx, y + 1.0, cz), Vector3(8.0, 2.0, 8.0), stone, BUILDING_RANGE, false)
	_solid(root, Vector3(cx, y + 14.0, cz), Vector3(2.4, 24.0, 2.4), stone, BUILDING_RANGE, false)
	_box(root, Vector3(cx, y + 27.0, cz), Vector3(3.2, 2.0, 3.2), _mat(Color(1.0, 0.75, 0.2), 0.8), BUILDING_RANGE, false)
	var tree: ArrayMesh = _tree_mesh(false)
	var trunk: StandardMaterial3D = _mat(Color(0.35, 0.22, 0.12))
	for ox: float in [-22.0, 22.0]:
		for oz: float in [-22.0, -9.0, 9.0, 22.0]:
			_solid(root, Vector3(cx + ox, y + 2.0, cz + oz), Vector3(0.7, 4.0, 0.7), trunk, 320.0, false)
			_mesh_node(root, tree, Vector3(cx + ox, y + 5.5, cz + oz), 320.0, false)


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


func _build_lamps(root: Node3D) -> void:
	var poles: Array[Transform3D] = []
	var heads: Array[Transform3D] = []
	for road: float in ROADS:
		for block in range(6):
			var center: float = -200.0 + block * 80.0
			for off: float in [-20.0, 20.0]:
				for side: float in [-8.2, 8.2]:
					if absf(road + side) > 248.0:
						continue
					for p: Vector2 in [Vector2(road + side, center + off), Vector2(center + off, road + side)]:
						if p.length() > 250.0 and off > 0.0:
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
	var tree_shape: CylinderShape3D = CylinderShape3D.new()
	tree_shape.radius = 0.8
	tree_shape.height = 5.0
	for bx in range(6):
		for bz in range(6):
			var c: Vector3 = Vector3(-200.0 + bx * 80.0, GROUND_Y, -200.0 + bz * 80.0)
			var body: StaticBody3D = _body(root, c)
			body.name = "StreetTrees_%d_%d" % [bx, bz]
			for side in range(4):
				var turn: Basis = Basis(Vector3.UP, side * PI * 0.5)
				for along: float in [-25.0, -11.0, 11.0, 25.0]:
					var local: Vector3 = turn * Vector3(along, 0.0, 29.6)
					var s: float = rng.randf_range(0.75, 1.1)
					trunks.append(Transform3D(Basis(), c + local + Vector3(0.0, 1.4, 0.0)))
					crowns.append(Transform3D(Basis(Vector3.UP, rng.randf() * TAU) * Basis.from_scale(Vector3(s, s, s)), c + local + Vector3(0.0, 3.7, 0.0)))
					_shape(body, tree_shape, local + Vector3(0.0, 2.5, 0.0))
				benches.append(Transform3D(turn, c + turn * Vector3(-3.0, 0.55, 29.6)))
				backs.append(Transform3D(turn, c + turn * Vector3(-3.0, 0.95, 29.25)))
				bins.append(Transform3D(Basis(), c + turn * Vector3(3.0, 0.55, 29.6)))
	var wood: StandardMaterial3D = _mat(Color(0.48, 0.30, 0.15))
	_multimesh(root, _box_mesh(Vector3(0.35, 2.8, 0.35), _mat(Color(0.35, 0.22, 0.12))), trunks, 200.0, false)
	_multimesh(root, _tree_mesh(false), crowns, 220.0)
	_multimesh(root, _box_mesh(Vector3(2.4, 0.2, 0.8), wood), benches, 100.0, false)
	_multimesh(root, _box_mesh(Vector3(2.4, 0.6, 0.12), wood), backs, 100.0, false)
	_multimesh(root, _box_mesh(Vector3(0.6, 0.9, 0.6), _mat(Color(0.10, 0.35, 0.25))), bins, 100.0, false)


# ---------- Jalan luar kota ----------
func _highways() -> Array:
	var result: Array = []
	if _biome_funcs.has("get_highways"):
		var raw: Array = _biome.call("get_highways")
		for item: Variant in raw:
			var pts: PackedVector2Array = _to_points(item)
			if pts.size() >= 2:
				result.append(pts)
	if result.is_empty():
		var lake: Vector2 = TerrainChunkBuilder.LAKE_CENTER
		result.append(PackedVector2Array([Vector2(-247, 80), Vector2(-300, 120), lake + Vector2(185, -110)]))
		result.append(PackedVector2Array([Vector2(160, -247), Vector2(280, -340), TerrainChunkBuilder.DESERT_CAMP + Vector2(-70, 50)]))
		result.append(PackedVector2Array([Vector2(247, 160), Vector2(275, 250), Vector2(300, 300)]))
		result.append(PackedVector2Array([Vector2(-80, -247), Vector2(-150, -380), Vector2(-260, -520)]))
	return result


func _to_points(item: Variant) -> PackedVector2Array:
	var out: PackedVector2Array = PackedVector2Array()
	var src: Variant = item
	if src is Dictionary:
		var d: Dictionary = src
		src = d.get("points", d.get("path", [d.get("from"), d.get("to")]))
	if src is Array or src is PackedVector2Array or src is PackedVector3Array:
		for p: Variant in src:
			if p is Vector2:
				out.append(p)
			elif p is Vector3:
				out.append(Vector2(p.x, p.z))
	return out


func _build_outer_roads(root: Node3D, rng: RandomNumberGenerator) -> void:
	for path: PackedVector2Array in _highways():
		_road_path(root, path, 10.0, true)
	# Jalan lingkungan berkelok, menyambung dari ujung grid.
	for dir: Vector2 in [Vector2.RIGHT, Vector2.LEFT, Vector2.DOWN, Vector2.UP]:
		for c: float in [-160.0, 0.0, 160.0]:
			var side: Vector2 = Vector2(absf(dir.y), absf(dir.x))
			var start: Vector2 = dir * CITY_LIMIT + side * c
			var path: PackedVector2Array = PackedVector2Array([start])
			var bend: float = rng.randf_range(-45.0, 45.0)
			var reach: float = rng.randf_range(130.0, 280.0)
			for i in range(1, 6):
				var f: float = i / 5.0
				path.append(start + dir * reach * f + side * (bend * f * f + c * 0.25 * f))
			_road_path(root, path, 6.0, false)


func _road_path(root: Node3D, path: PackedVector2Array, width: float, major: bool) -> void:
	var run: PackedVector2Array = PackedVector2Array()
	for k in range(path.size() - 1):
		var steps: int = maxi(1, ceili(path[k].distance_to(path[k + 1]) / 4.0))
		for i in range(steps):
			var p: Vector2 = path[k].lerp(path[k + 1], float(i) / steps)
			var outside: bool = maxf(absf(p.x), absf(p.y)) >= CITY_LIMIT - 0.5
			if outside and _ground(p.x, p.y) > 1.0:
				run.append(p)
				_mark_road(p)
			else:
				_road_run(root, run, width, major)
				run = PackedVector2Array()
	_road_run(root, run, width, major)


func _mark_road(p: Vector2) -> void:
	var key: Vector2i = Vector2i(floori(p.x / 24.0), floori(p.y / 24.0))
	if not _road_cells.has(key):
		_road_cells[key] = []
	_road_cells[key].append(p)


func _near_road(p: Vector2, dist: float) -> bool:
	var key: Vector2i = Vector2i(floori(p.x / 24.0), floori(p.y / 24.0))
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			for q: Vector2 in _road_cells.get(key + Vector2i(dx, dz), []):
				if p.distance_to(q) < dist:
					return true
	return false


func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	for v: Vector3 in [a, c, b, b, c, d]:
		st.set_normal(Vector3.UP)
		st.add_vertex(v)


func _lift(p: Vector2, lift: float, origin: Vector3) -> Vector3:
	return Vector3(p.x, _ground(p.x, p.y) + lift, p.y) - origin


func _road_run(root: Node3D, pts: PackedVector2Array, width: float, major: bool) -> void:
	var n: int = pts.size()
	if n < 2:
		return
	var hw: float = width * 0.5
	var posts: Array[Transform3D] = []
	var plates: Array[Transform3D] = []
	var rails: Array[Transform3D] = []
	var poles: Array[Transform3D] = []
	var heads: Array[Transform3D] = []
	var first: int = 0
	while first < n - 1:
		var last: int = mini(first + 40, n - 1)
		var mid: Vector2 = pts[(first + last) / 2]
		var origin: Vector3 = Vector3(mid.x, GROUND_Y, mid.y)
		var road: SurfaceTool = SurfaceTool.new()
		var gravel: SurfaceTool = SurfaceTool.new()
		var paint: SurfaceTool = SurfaceTool.new()
		road.begin(Mesh.PRIMITIVE_TRIANGLES)
		gravel.begin(Mesh.PRIMITIVE_TRIANGLES)
		paint.begin(Mesh.PRIMITIVE_TRIANGLES)
		for i in range(first, last):
			var dir: Vector2 = (pts[i + 1] - pts[i]).normalized()
			var dir2: Vector2 = (pts[mini(i + 2, n - 1)] - pts[i + 1]).normalized()
			if dir2 == Vector2.ZERO:
				dir2 = dir
			var r0: Vector2 = Vector2(-dir.y, dir.x)
			var r1: Vector2 = Vector2(-dir2.y, dir2.x)
			var l0: Vector3 = _lift(pts[i] - r0 * hw, 0.15, origin)
			var c0: Vector3 = _lift(pts[i], 0.15, origin)
			var e0: Vector3 = _lift(pts[i] + r0 * hw, 0.15, origin)
			var l1: Vector3 = _lift(pts[i + 1] - r1 * hw, 0.15, origin)
			var c1: Vector3 = _lift(pts[i + 1], 0.15, origin)
			var e1: Vector3 = _lift(pts[i + 1] + r1 * hw, 0.15, origin)
			_quad(road, l0, c0, l1, c1)
			_quad(road, c0, e0, c1, e1)
			_quad(gravel, _lift(pts[i] - r0 * (hw + 1.8), 0.09, origin), l0, _lift(pts[i + 1] - r1 * (hw + 1.8), 0.09, origin), l1)
			_quad(gravel, e0, _lift(pts[i] + r0 * (hw + 1.8), 0.09, origin), e1, _lift(pts[i + 1] + r1 * (hw + 1.8), 0.09, origin))
			if major:
				var up: Vector3 = Vector3(0.0, 0.04, 0.0)
				if i % 3 != 0:
					var w: float = 0.15 / hw
					_quad(paint, c0.lerp(l0, w) + up, c0.lerp(e0, w) + up, c1.lerp(l1, w) + up, c1.lerp(e1, w) + up)
				_quad(paint, c0.lerp(l0, 0.93) + up, c0.lerp(l0, 0.89) + up, c1.lerp(l1, 0.93) + up, c1.lerp(l1, 0.89) + up)
				_quad(paint, c0.lerp(e0, 0.89) + up, c0.lerp(e0, 0.93) + up, c1.lerp(e1, 0.89) + up, c1.lerp(e1, 0.93) + up)
				var yaw: Basis = Basis(Vector3.UP, atan2(dir.x, dir.y))
				if i % 25 == 12:
					var kp: Vector2 = pts[i] + r0 * (hw + 2.6)
					var ky: float = _ground(kp.x, kp.y)
					posts.append(Transform3D(yaw, Vector3(kp.x, ky + 0.5, kp.y)))
					plates.append(Transform3D(yaw, Vector3(kp.x, ky + 1.2, kp.y)))
				for s: float in [-1.0, 1.0]:
					var edge: Vector2 = pts[i] + r0 * s * (hw + 2.0)
					var far: Vector2 = pts[i] + r0 * s * (hw + 9.0)
					var ey: float = _ground(edge.x, edge.y)
					if ey - _ground(far.x, far.y) > 1.4:
						rails.append(Transform3D(yaw, Vector3(edge.x, ey + 0.7, edge.y)))
				# Lampu makin jarang menjauhi kota.
				var away: float = pts[i].length()
				if away < 500.0 and i % (10 if away < 360.0 else 22) == 0:
					var lp: Vector2 = pts[i] - r0 * (hw + 2.4)
					var ly: float = _ground(lp.x, lp.y)
					poles.append(Transform3D(Basis(), Vector3(lp.x, ly + 3.0, lp.y)))
					heads.append(Transform3D(Basis(), Vector3(lp.x, ly + 6.1, lp.y)))
		var asphalt: ArrayMesh = road.commit()
		asphalt.surface_set_material(0, _mat(Color(0.14, 0.14, 0.15)))
		_mesh_node(root, asphalt, origin, 700.0, false)
		var shoulder: ArrayMesh = gravel.commit()
		shoulder.surface_set_material(0, _mat(Color(0.48, 0.43, 0.35)))
		_mesh_node(root, shoulder, origin, 600.0, false)
		if major:
			var lines: ArrayMesh = paint.commit()
			lines.surface_set_material(0, _mat(Color(0.90, 0.90, 0.86)))
			_mesh_node(root, lines, origin, 260.0, false)
		first = last
	_multimesh(root, _box_mesh(Vector3(0.3, 1.0, 0.3), _mat(Color(0.86, 0.86, 0.82))), posts, 200.0, false)
	_multimesh(root, _box_mesh(Vector3(0.8, 0.5, 0.12), _mat(Color(0.08, 0.40, 0.22))), plates, 200.0, false)
	_multimesh(root, _box_mesh(Vector3(0.15, 0.35, 4.1), _mat(Color(0.65, 0.67, 0.70))), rails, 240.0, false)
	_multimesh(root, _box_mesh(Vector3(0.2, 6.0, 0.2), _mat(Color(0.2, 0.21, 0.23))), poles, 220.0, false)
	_multimesh(root, _box_mesh(Vector3(0.7, 0.3, 0.7), _mat(Color(1.0, 0.9, 0.6), 1.2)), heads, 240.0, false)


# ---------- Suburb dan pinggiran ----------
func _chunk_body(root: Node3D, x: float, z: float) -> StaticBody3D:
	var key: Vector2i = Vector2i(floori(x / CHUNK_SIZE), floori(z / CHUNK_SIZE))
	if not _chunk_bodies.has(key):
		_chunk_bodies[key] = _body(root, Vector3.ZERO)
	return _chunk_bodies[key]


func _build_suburbs(root: Node3D, rng: RandomNumberGenerator) -> void:
	var walls: Array = [[], [], [], []]
	var roofs: Array = [[], [], [], []]
	var fences: Array[Transform3D] = []
	var x: float = -680.0
	while x <= 680.0:
		var z: float = -680.0
		while z <= 680.0:
			_try_house(root, rng, x + rng.randf_range(-7.0, 7.0), z + rng.randf_range(-7.0, 7.0), walls, roofs, fences)
			z += 34.0
		x += 34.0
	var wall_colors: Array[Color] = [Color(0.86, 0.78, 0.62), Color(0.80, 0.55, 0.40), Color(0.72, 0.76, 0.66), Color(0.55, 0.44, 0.34)]
	var roof_colors: Array[Color] = [Color(0.62, 0.22, 0.14), Color(0.72, 0.38, 0.16), Color(0.42, 0.24, 0.18), Color(0.55, 0.45, 0.22)]
	for i in range(4):
		var prism: PrismMesh = PrismMesh.new()
		prism.size = Vector3.ONE
		prism.material = _mat(roof_colors[i])
		_multimesh(root, _box_mesh(Vector3.ONE, _mat(wall_colors[i])), walls[i], HOUSE_RANGE)
		_multimesh(root, prism, roofs[i], HOUSE_RANGE)
	_multimesh(root, _box_mesh(Vector3.ONE, _mat(Color(0.58, 0.46, 0.30))), fences, 180.0, false)
	_build_vegetation(root, rng)


func _try_house(root: Node3D, rng: RandomNumberGenerator, x: float, z: float, walls: Array, roofs: Array, fences: Array[Transform3D]) -> void:
	if maxf(absf(x), absf(z)) < 268.0:
		return
	var radius: float = _warped_radius(x, z)
	if radius > 590.0 or rng.randf() > 0.3 + _density(x, z) * 0.6:
		return
	if _near_road(Vector2(x, z), 15.0) or _blocked(x, z):
		return
	var shed: bool = rng.randf() < 0.15
	var size: Vector3 = Vector3(rng.randf_range(7.0, 11.0), rng.randf_range(3.2, 5.0), rng.randf_range(8.0, 13.0))
	if shed:
		size = Vector3(5.0, 2.6, 7.0)
	var yaw: float = roundf(atan2(x, z) / (PI * 0.5)) * PI * 0.5 + rng.randf_range(-0.25, 0.25)
	var turn: Basis = Basis(Vector3.UP, yaw)
	var low: float = 1.0e9
	var high: float = -1.0e9
	for sx: float in [-0.5, 0.5]:
		for sz: float in [-0.5, 0.5]:
			var corner: Vector3 = turn * Vector3(size.x * sx, 0.0, size.z * sz)
			var h: float = _ground(x + corner.x, z + corner.z)
			low = minf(low, h)
			high = maxf(high, h)
	if low < 1.4 or high - low > 2.0:
		return
	var total: float = size.y + high - low + 0.6
	var center: Vector3 = Vector3(x, low - 0.6 + total * 0.5, z)
	var full: Vector3 = Vector3(size.x, total, size.z)
	var color: int = rng.randi_range(0, 3)
	walls[3 if shed else color].append(Transform3D(turn * Basis.from_scale(full), center))
	var roof_h: float = 1.2 if shed else rng.randf_range(2.0, 3.2)
	roofs[rng.randi_range(0, 3)].append(Transform3D(turn * Basis.from_scale(Vector3(size.x + 1.0, roof_h, size.z + 0.8)), Vector3(x, center.y + total * 0.5 + roof_h * 0.5, z)))
	var shape: BoxShape3D = BoxShape3D.new()
	shape.size = full + Vector3(0.0, roof_h * 0.6, 0.0)
	_shape(_chunk_body(root, x, z), shape, center + Vector3(0.0, roof_h * 0.3, 0.0), turn)
	_taken[Vector2i(floori(x / 12.0), floori(z / 12.0))] = true
	if shed or rng.randf() > 0.6:
		return
	for side: Vector3 in [Vector3(-1, 0, 0), Vector3(1, 0, 0), Vector3(0, 0, -1)]:
		var off: Vector3 = turn * Vector3(side.x * 9.0, 0.0, side.z * 10.0)
		var length: Vector3 = Vector3(0.15, 0.8, 18.0) if side.x != 0.0 else Vector3(18.0, 0.8, 0.15)
		var fy: float = _ground(x + off.x, z + off.z)
		if absf(fy - low) < 1.2:
			fences.append(Transform3D(turn * Basis.from_scale(length), Vector3(x + off.x, fy + 0.4, z + off.z)))


func _build_vegetation(root: Node3D, rng: RandomNumberGenerator) -> void:
	var trunks: Array[Transform3D] = []
	var broad: Array[Transform3D] = []
	var tiered: Array[Transform3D] = []
	var bushes: Array[Transform3D] = []
	var trunk_shape: CylinderShape3D = CylinderShape3D.new()
	trunk_shape.radius = 0.5
	trunk_shape.height = 3.0
	var x: float = -740.0
	while x <= 740.0:
		var z: float = -740.0
		while z <= 740.0:
			var p: Vector2 = Vector2(x + rng.randf_range(-9.0, 9.0), z + rng.randf_range(-9.0, 9.0))
			z += 19.0
			var radius: float = _warped_radius(p.x, p.y)
			if maxf(absf(p.x), absf(p.y)) < 262.0 or rng.randf() > 0.3 * (1.0 - smoothstep(590.0, 780.0, radius)):
				continue
			var cell: Vector2i = Vector2i(floori(p.x / 12.0), floori(p.y / 12.0))
			if _taken.has(cell) or _near_road(p, 10.0) or _blocked(p.x, p.y):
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
		x += 19.0
	_multimesh(root, _box_mesh(Vector3(0.45, 3.0, 0.45), _mat(Color(0.35, 0.22, 0.12))), trunks, 260.0, false)
	_multimesh(root, _tree_mesh(false), broad, 420.0, false)
	_multimesh(root, _tree_mesh(true), tiered, 420.0, false)
	_multimesh(root, _tree_mesh(false), bushes, 180.0, false)
