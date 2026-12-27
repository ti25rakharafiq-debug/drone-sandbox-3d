class_name CityBuilder
extends RefCounted
# Akun 9 - kota grid: jalan 14 m, zebra cross, trotoar, gedung, atap, pohon, lampu, taman, billboard.

const ROADS: Array[float] = [-240.0, -160.0, -80.0, 0.0, 80.0, 160.0, 240.0]
const ROAD_WIDTH: float = 14.0
const GROUND_Y: float = 2.0
const PARK_CENTER: Vector2 = Vector2(40.0, 40.0)
const CHUNK_SIZE: float = 160.0
const LOT_SIZE: float = 26.0
const BUILDING_RANGE: float = 900.0
const BILLBOARD_RANGE: float = 320.0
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
	// Gedung tidak dirotasi, jadi normal lokal cukup.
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
	vec3 wall = facade * (1.0 - 0.3 * band) * mix(0.6, 1.0, side);
	wall = mix(wall, facade.brg * 0.8, awning);
	ALBEDO = mix(wall, glass + vec3(0.04, 0.07, 0.10) * f.y, win);
	EMISSION = vec3(1.0, 0.82, 0.48) * (win * lit * mix(0.30, 0.18, shop));
	ROUGHNESS = mix(0.9, 0.18, win);
	METALLIC = 0.35 * win;
}
"""

var _mats: Dictionary = {}
var _boxes: Dictionary = {}


func get_road_waypoints() -> Array[Vector3]:
	var points: Array[Vector3] = []
	for x: float in ROADS:
		for z: float in ROADS:
			points.append(Vector3(x, GROUND_Y + 0.1, z))
	return points


func build(world_seed: int) -> Dictionary:
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = world_seed + 101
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
	return {
		"root": root,
		"road_grid_coords": ROADS.duplicate(),
		"building_slots": slots,
		"sidewalk_segments": sidewalks,
		"ground_y": GROUND_Y,
		"park_center": PARK_CENTER,
		"city_spots": spots
	}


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
		node.visibility_range_end_margin = 40.0 if view_range >= BUILDING_RANGE else 20.0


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


func _shape(body: StaticBody3D, shape: Shape3D, pos: Vector3) -> void:
	var col: CollisionShape3D = CollisionShape3D.new()
	col.shape = shape
	col.position = pos
	body.add_child(col)


func _solid(parent: Node3D, pos: Vector3, size: Vector3, mat: Material, view_range: float = 0.0, shadow: bool = true) -> StaticBody3D:
	var body: StaticBody3D = _body(parent, pos)
	_box(body, Vector3.ZERO, size, mat, view_range, shadow)
	var shape: BoxShape3D = BoxShape3D.new()
	shape.size = size
	_shape(body, shape, Vector3.ZERO)
	return body


# MultiMesh dipecah per petak supaya frustum culling dan visibility range bekerja.
func _multimesh(parent: Node3D, mesh: Mesh, xforms: Array[Transform3D], view_range: float, shadow: bool = true) -> void:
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
		# Tambahan 0.75 petak agar instance di tepi petak tidak hilang terlalu dini.
		_set_range(node, view_range + CHUNK_SIZE * 0.75)
		_set_shadow(node, shadow)
		parent.add_child(node)


# Tinggi permukaan (relatif GROUND_Y): jalan X 0.02, jalan Z 0.04, marka/zebra +0.02 di atasnya.
func _build_roads(root: Node3D) -> void:
	var asphalt: StandardMaterial3D = _mat(Color(0.13, 0.13, 0.14))
	var length: float = 480.0 + ROAD_WIDTH
	for c: float in ROADS:
		_box(root, Vector3(c, GROUND_Y - 0.01, 0.0), Vector3(ROAD_WIDTH, 0.1, length), asphalt, 0.0, false)
		_box(root, Vector3(0.0, GROUND_Y - 0.03, c), Vector3(length, 0.1, ROAD_WIDTH), asphalt, 0.0, false)
	var along_z: Array[Transform3D] = []
	var along_x: Array[Transform3D] = []
	for c: float in ROADS:
		var t: float = -236.0
		while t < 240.0:
			if absf(t - roundf(t / 80.0) * 80.0) >= 14.0:
				along_z.append(Transform3D(Basis(), Vector3(c, GROUND_Y + 0.05, t)))
				along_x.append(Transform3D(Basis(), Vector3(t, GROUND_Y + 0.03, c)))
			t += 8.0
	var paint: StandardMaterial3D = _mat(Color(0.95, 0.80, 0.20))
	_multimesh(root, _box_mesh(Vector3(0.25, 0.02, 4.0), paint), along_z, 200.0, false)
	_multimesh(root, _box_mesh(Vector3(4.0, 0.02, 0.25), paint), along_x, 200.0, false)
	var walk: StandardMaterial3D = _mat(Color(0.62, 0.61, 0.58))
	for s: float in [-1.0, 1.0]:
		_box(root, Vector3(s * 248.5, GROUND_Y + 0.03, 0.0), Vector3(3.0, 0.1, 500.0), walk, 0.0, false)
		_box(root, Vector3(0.0, GROUND_Y + 0.03, s * 248.5), Vector3(494.0, 0.1, 3.0), walk, 0.0, false)


func _build_crosswalks(root: Node3D) -> void:
	var across_x: Array[Transform3D] = []
	var across_z: Array[Transform3D] = []
	for x: float in ROADS:
		for z: float in ROADS:
			for side: float in [-9.5, 9.5]:
				for i in range(7):
					var off: float = -5.4 + i * 1.8
					if absf(z + side) < 245.0:
						across_x.append(Transform3D(Basis(), Vector3(x + off, GROUND_Y + 0.05, z + side)))
					if absf(x + side) < 245.0:
						across_z.append(Transform3D(Basis(), Vector3(x + side, GROUND_Y + 0.03, z + off)))
	var white: StandardMaterial3D = _mat(Color(0.92, 0.92, 0.90))
	_multimesh(root, _box_mesh(Vector3(0.9, 0.02, 3.0), white), across_x, 180.0, false)
	_multimesh(root, _box_mesh(Vector3(3.0, 0.02, 0.9), white), across_z, 180.0, false)


func _build_blocks(root: Node3D, rng: RandomNumberGenerator, slots: Array, sidewalks: Array, spots: Array[Vector3]) -> void:
	var styles: Array[String] = ["glass", "concrete", "brick", "sand", "slate"]
	var facades: Array[Color] = [Color(0.25, 0.42, 0.55), Color(0.68, 0.68, 0.66), Color(0.60, 0.30, 0.22), Color(0.78, 0.66, 0.46), Color(0.28, 0.30, 0.36)]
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
			_box(root, Vector3(cx, GROUND_Y + 0.02, cz), Vector3(64.8, 0.12, 64.8), walk, 0.0, false)
			_add_sidewalk_loop(sidewalks, cx, cz)
			if Vector2(cx, cz).is_equal_approx(PARK_CENTER):
				_build_park(root, cx, cz)
				continue
			for ox: int in [-1, 1]:
				for oz: int in [-1, 1]:
					var base: Vector3 = Vector3(cx + ox * 15.0, GROUND_Y, cz + oz * 15.0)
					if EMPTY_LOTS.has(Vector4i(bx, bz, ox, oz)):
						_box(root, base + Vector3(0.0, 0.09, 0.0), Vector3(LOT_SIZE, 0.02, LOT_SIZE), _mat(Color(0.50, 0.42, 0.34)), 0.0, false)
						spots.append(base)
						continue
					var bonus: float = clampf(1.0 - Vector2(cx, cz).length() / 290.0, 0.0, 1.0)
					var height: float = clampf(rng.randf_range(12.0, 34.0) + bonus * rng.randf_range(5.0, 36.0), 12.0, 65.0)
					var size: Vector3 = Vector3(rng.randf_range(20.0, 26.0), height, rng.randf_range(20.0, 26.0))
					var idx: int = rng.randi_range(0, styles.size() - 1)
					var id: int = slots.size()
					var body: StaticBody3D = _solid(root, base + Vector3(0.0, height * 0.5, 0.0), size, window_mats[idx], BUILDING_RANGE)
					body.name = "Building_%d" % id
					body.set_meta("slot_id", id)
					body.set_meta("style", styles[idx])
					body.add_to_group("city_building")
					# Semua dekorasi atap anak gedung, jadi ikut hilang saat gedung dihancurkan.
					if id % 31 == 5 and billboards < 4:
						_add_billboard(body, size, billboards)
						billboards += 1
					elif height > 38.0 and helipads < 4 and id % 3 == 0:
						_add_helipad(body, size)
						helipads += 1
					else:
						_add_roof(body, size, rng)
					slots.append({"id": id, "pos": base, "size": size, "style": styles[idx], "yaw": 0.0, "node": body})


func _add_roof(body: StaticBody3D, size: Vector3, rng: RandomNumberGenerator) -> void:
	var st: SurfaceTool = SurfaceTool.new()
	var hx: float = size.x * 0.5
	var hz: float = size.z * 0.5
	for s: float in [-1.0, 1.0]:
		st.append_from(_box_mesh(Vector3(size.x, 0.9, 0.4), null), 0, Transform3D(Basis(), Vector3(0.0, 0.45, s * (hz - 0.2))))
		st.append_from(_box_mesh(Vector3(0.4, 0.9, size.z - 0.8), null), 0, Transform3D(Basis(), Vector3(s * (hx - 0.2), 0.45, 0.0)))
	for i in range(rng.randi_range(1, 3)):
		var unit: Vector3 = Vector3(rng.randf_range(2.0, 4.0), rng.randf_range(1.0, 2.2), rng.randf_range(2.0, 4.0))
		var pos: Vector3 = Vector3(rng.randf_range(-hx + 3.0, hx - 3.0), unit.y * 0.5, rng.randf_range(-hz + 3.0, hz - 3.0))
		st.append_from(_box_mesh(unit, null), 0, Transform3D(Basis(), pos))
	var mesh: ArrayMesh = st.commit()
	mesh.surface_set_material(0, _mat(Color(0.48, 0.50, 0.52)))
	_mesh_node(body, mesh, Vector3(0.0, size.y * 0.5, 0.0), BUILDING_RANGE)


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
		_box(body, Vector3(ox, top + 0.33, 0.0), Vector3(1.0, 0.05, 7.0), yellow, BUILDING_RANGE, false)
	_box(body, Vector3(0.0, top + 0.33, 0.0), Vector3(4.0, 0.05, 1.0), yellow, BUILDING_RANGE, false)
	# Collider pad agar drone bisa mendarat di permukaannya.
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


func _build_park(root: Node3D, cx: float, cz: float) -> void:
	var y: float = GROUND_Y
	_box(root, Vector3(cx, y + 0.07, cz), Vector3(56.0, 0.08, 56.0), _mat(Color(0.25, 0.52, 0.22)), 0.0, false)
	var path: StandardMaterial3D = _mat(Color(0.74, 0.66, 0.50))
	_box(root, Vector3(cx, y + 0.125, cz), Vector3(56.0, 0.03, 4.0), path, 0.0, false)
	_box(root, Vector3(cx, y + 0.145, cz), Vector3(4.0, 0.03, 56.0), path, 0.0, false)
	_box(root, Vector3(cx + 13.0, y + 0.13, cz + 13.0), Vector3(14.0, 0.04, 12.0), _mat(Color(0.15, 0.45, 0.70)), 0.0, false)
	var stone: StandardMaterial3D = _mat(Color(0.85, 0.83, 0.76))
	_solid(root, Vector3(cx, y + 1.0, cz), Vector3(8.0, 2.0, 8.0), stone, BUILDING_RANGE, false)
	_solid(root, Vector3(cx, y + 14.0, cz), Vector3(2.4, 24.0, 2.4), stone, BUILDING_RANGE, false)
	_box(root, Vector3(cx, y + 27.0, cz), Vector3(3.2, 2.0, 3.2), _mat(Color(1.0, 0.75, 0.2), 0.8), BUILDING_RANGE, false)
	var leaf: SphereMesh = SphereMesh.new()
	leaf.radius = 3.0
	leaf.height = 6.0
	leaf.radial_segments = 8
	leaf.rings = 4
	leaf.material = _mat(Color(0.18, 0.45, 0.18))
	var trunk: StandardMaterial3D = _mat(Color(0.35, 0.22, 0.12))
	for ox: float in [-22.0, 22.0]:
		for oz: float in [-22.0, -9.0, 9.0, 22.0]:
			_solid(root, Vector3(cx + ox, y + 2.0, cz + oz), Vector3(0.7, 4.0, 0.7), trunk, 320.0, false)
			_mesh_node(root, leaf, Vector3(cx + ox, y + 6.0, cz + oz), 320.0, false)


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
		label.billboard = BaseMaterial3D.BILLBOARD_DISABLED
		label.double_sided = false
		label.shaded = false
		label.alpha_cut = Label3D.ALPHA_CUT_DISCARD
		label.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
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
						poles.append(Transform3D(Basis(), Vector3(p.x, GROUND_Y + 3.0, p.y)))
						heads.append(Transform3D(Basis(), Vector3(p.x, GROUND_Y + 6.1, p.y)))
	_multimesh(root, _box_mesh(Vector3(0.2, 6.0, 0.2), _mat(Color(0.2, 0.21, 0.23))), poles, 190.0, false)
	_multimesh(root, _box_mesh(Vector3(0.7, 0.3, 0.7), _mat(Color(1.0, 0.9, 0.6), 1.2)), heads, 200.0, false)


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
					var s: float = rng.randf_range(0.8, 1.15)
					trunks.append(Transform3D(Basis(), c + local + Vector3(0.0, 1.4, 0.0)))
					crowns.append(Transform3D(Basis.from_scale(Vector3(s, s, s)), c + local + Vector3(0.0, 3.6, 0.0)))
					_shape(body, tree_shape, local + Vector3(0.0, 2.5, 0.0))
				benches.append(Transform3D(turn, c + turn * Vector3(-3.0, 0.55, 29.6)))
				backs.append(Transform3D(turn, c + turn * Vector3(-3.0, 0.95, 29.25)))
				bins.append(Transform3D(Basis(), c + turn * Vector3(3.0, 0.55, 29.6)))
	var crown: SphereMesh = SphereMesh.new()
	crown.radius = 1.5
	crown.height = 3.0
	crown.radial_segments = 8
	crown.rings = 4
	crown.material = _mat(Color(0.20, 0.48, 0.20))
	var wood: StandardMaterial3D = _mat(Color(0.48, 0.30, 0.15))
	_multimesh(root, _box_mesh(Vector3(0.35, 2.8, 0.35), _mat(Color(0.35, 0.22, 0.12))), trunks, 200.0)
	_multimesh(root, crown, crowns, 200.0)
	_multimesh(root, _box_mesh(Vector3(2.4, 0.2, 0.8), wood), benches, 100.0, false)
	_multimesh(root, _box_mesh(Vector3(2.4, 0.6, 0.12), wood), backs, 100.0, false)
	_multimesh(root, _box_mesh(Vector3(0.6, 0.9, 0.6), _mat(Color(0.10, 0.35, 0.25))), bins, 100.0, false)
