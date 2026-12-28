class_name CityParksProps
extends RefCounted
# Dekorasi taman kota ringan: satu MultiMesh per jenis per taman, mesh dan material di-cache.

const LAYOUT_PATH: String = "res://scripts/world/biome_layout.gd"
const DEFAULT_GROUND: float = 2.0
const SMALL_RANGE: float = 160.0
const MID_RANGE: float = 220.0
const BIG_RANGE: float = 280.0
const FLOWER_COLORS: Array[Color] = [
	Color(0.85, 0.12, 0.10), Color(0.96, 0.80, 0.12), Color(0.55, 0.22, 0.72), Color(0.93, 0.93, 0.90)
]

static var _meshes: Dictionary = {}
static var _mats: Dictionary = {}
static var _road_methods: Dictionary = {}


# parks menerima Vector2, Vector3, Rect2, atau Dictionary {center|pos|position, size|radius|rect, y}.
# Mengembalikan jumlah objek dekorasi yang dibuat.
static func build_park_decor(parent: Node3D, parks: Array, terrain_script: Variant = null) -> int:
	if parent == null or parks.is_empty():
		return 0
	var layout: Script = null
	if ResourceLoader.exists(LAYOUT_PATH):
		layout = load(LAYOUT_PATH) as Script
	var total: int = 0
	var index: int = 0
	for entry: Variant in parks:
		var info: Dictionary = _parse_park(entry, terrain_script)
		if not info.is_empty():
			total += _build_one(parent, info, index, layout)
			index += 1
	return total


static func _parse_park(entry: Variant, terrain_script: Variant) -> Dictionary:
	var center: Vector2 = Vector2.ZERO
	var size: Vector2 = Vector2(40.0, 40.0)
	var y: float = NAN
	if entry is Vector2:
		center = entry
	elif entry is Vector3:
		var v: Vector3 = entry
		center = Vector2(v.x, v.z)
		y = v.y
	elif entry is Rect2:
		var r: Rect2 = entry
		center = r.get_center()
		size = r.size
	elif entry is Dictionary:
		var d: Dictionary = entry
		if d.get("rect") is Rect2:
			var rect: Rect2 = d["rect"]
			center = rect.get_center()
			size = rect.size
		else:
			var raw: Variant = d.get("center", d.get("pos", d.get("position")))
			if raw is Vector2:
				center = raw
			elif raw is Vector3:
				var v3: Vector3 = raw
				center = Vector2(v3.x, v3.z)
				y = v3.y
			else:
				return {}
		var s: Variant = d.get("size")
		if s is Vector2:
			size = s
		elif s is Vector3:
			var s3: Vector3 = s
			size = Vector2(s3.x, s3.z)
		elif s is float or s is int:
			size = Vector2(float(s), float(s))
		elif d.has("radius"):
			size = Vector2.ONE * float(d["radius"]) * 2.0
		if d.has("y"):
			y = float(d["y"])
	else:
		return {}
	if is_nan(y):
		y = _ground_height(terrain_script, center)
	var half: Vector2 = Vector2(clampf(size.x * 0.5, 9.0, 40.0), clampf(size.y * 0.5, 9.0, 40.0))
	return {"center": center, "half": half, "y": y}


# Hanya memanggil sample_height bila static; instance terrain tidak disentuh agar tidak rebuild.
static func _ground_height(terrain_script: Variant, p: Vector2) -> float:
	if terrain_script is Script:
		var script: Script = terrain_script
		for method: Dictionary in script.get_script_method_list():
			if method["name"] == "sample_height" and (int(method["flags"]) & METHOD_FLAG_STATIC) != 0:
				var args: Array = method["args"]
				if args.size() == 2:
					return float(script.call("sample_height", p.x, p.y))
		return float(script.get_script_constant_map().get("CITY_HEIGHT", DEFAULT_GROUND))
	return DEFAULT_GROUND


static func _clear_of_road(layout: Script, x: float, z: float) -> bool:
	if layout == null:
		return true
	var key: int = layout.get_instance_id()
	if not _road_methods.has(key):
		var found: String = ""
		for method: Dictionary in layout.get_script_method_list():
			var method_name: String = String(method["name"])
			if method_name == "get_road_info" or (method_name == "get_road_factor" and found == ""):
				found = method_name
		_road_methods[key] = found
	var use: String = _road_methods[key]
	if use == "get_road_info":
		var info: Dictionary = layout.call("get_road_info", x, z)
		return float(info.get("factor", 0.0)) < 0.2
	if use == "get_road_factor":
		return float(layout.call("get_road_factor", x, z)) < 0.2
	return true


static func _mat(color: Color, glow: float = 0.0) -> StandardMaterial3D:
	var key: String = "%s_%.1f" % [color.to_html(), glow]
	if not _mats.has(key):
		var m: StandardMaterial3D = StandardMaterial3D.new()
		m.albedo_color = color
		m.roughness = 0.85
		if glow > 0.0:
			m.emission_enabled = true
			m.emission = color
			m.emission_energy_multiplier = glow
		_mats[key] = m
	return _mats[key]


static func _vertex_mat() -> StandardMaterial3D:
	if not _mats.has("vertex"):
		var m: StandardMaterial3D = StandardMaterial3D.new()
		m.vertex_color_use_as_albedo = true
		m.vertex_color_is_srgb = true
		m.roughness = 0.9
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		_mats["vertex"] = m
	return _mats["vertex"]


static func _box(size: Vector3) -> BoxMesh:
	var mesh: BoxMesh = BoxMesh.new()
	mesh.size = size
	return mesh


static func _cyl(bottom: float, top: float, height: float, segments: int) -> CylinderMesh:
	var mesh: CylinderMesh = CylinderMesh.new()
	mesh.bottom_radius = bottom
	mesh.top_radius = top
	mesh.height = height
	mesh.radial_segments = segments
	mesh.rings = 1
	return mesh


static func _ball(radius: float) -> SphereMesh:
	var mesh: SphereMesh = SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 2.0
	mesh.radial_segments = 6
	mesh.rings = 3
	return mesh


static func _at(pos: Vector3, yaw: float = 0.0, tilt: float = 0.0, scl: Vector3 = Vector3.ONE) -> Transform3D:
	return Transform3D(Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, tilt) * Basis.from_scale(scl), pos)


static func _compose(parts: Array) -> ArrayMesh:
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
		var tri: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var base: int = verts.size()
		var nb: Basis = xf.basis.inverse().transposed()
		for i in range(pv.size()):
			verts.append(xf * pv[i])
			normals.append((nb * pn[i]).normalized())
			colors.append(color)
		for i in range(tri.size()):
			indices.append(base + tri[i])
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


static func _mesh(kind: String) -> Mesh:
	if _meshes.has(kind):
		return _meshes[kind]
	var wood: Color = Color(0.48, 0.30, 0.15)
	var iron: Color = Color(0.14, 0.16, 0.17)
	var stone: Color = Color(0.72, 0.68, 0.60)
	var leaf: Color = Color(0.20, 0.46, 0.16)
	var water: Color = Color(0.25, 0.62, 0.82)
	var parts: Array = []
	if kind == "grass":
		for i in range(5):
			var a: float = TAU * i / 5.0
			parts.append([_cyl(0.07, 0.0, 0.55, 3), _at(Vector3(cos(a) * 0.18, 0.24, sin(a) * 0.18), -a, 0.3), Color(0.34, 0.66, 0.20)])
	elif kind.begins_with("flower"):
		var color: Color = FLOWER_COLORS[clampi(int(kind.substr(7)), 0, FLOWER_COLORS.size() - 1)]
		for offset: Vector3 in [Vector3(0.0, 0.0, 0.0), Vector3(0.28, 0.0, 0.16), Vector3(-0.2, 0.0, 0.26)]:
			parts.append([_box(Vector3(0.05, 0.4, 0.05)), _at(offset + Vector3(0.0, 0.2, 0.0)), leaf])
			parts.append([_ball(0.13), _at(offset + Vector3(0.0, 0.44, 0.0)), color])
	elif kind == "soil":
		parts.append([_box(Vector3(1.0, 0.12, 1.0)), _at(Vector3(0.0, 0.05, 0.0)), Color(0.33, 0.22, 0.13)])
	elif kind == "path":
		parts.append([_box(Vector3(1.0, 0.08, 1.0)), _at(Vector3(0.0, 0.04, 0.0)), Color(0.68, 0.62, 0.50)])
	elif kind == "hedge":
		parts.append([_box(Vector3(2.0, 0.75, 0.7)), _at(Vector3(0.0, 0.38, 0.0)), Color(0.14, 0.36, 0.13)])
		parts.append([_box(Vector3(1.9, 0.15, 0.6)), _at(Vector3(0.0, 0.82, 0.0)), leaf])
	elif kind == "shrub":
		for offset: Vector3 in [Vector3(0.0, 0.3, 0.0), Vector3(0.34, 0.22, 0.14), Vector3(-0.28, 0.22, -0.18)]:
			parts.append([_ball(0.34), _at(offset, 0.0, 0.0, Vector3(1.0, 0.85, 1.0)), Color(0.18, 0.42, 0.14)])
	elif kind == "bench":
		for i in range(3):
			parts.append([_box(Vector3(2.2, 0.08, 0.2)), _at(Vector3(0.0, 0.55, -0.22 + i * 0.23)), wood])
		for i in range(2):
			parts.append([_box(Vector3(2.2, 0.2, 0.07)), _at(Vector3(0.0, 0.85 + i * 0.27, -0.4), 0.0, -0.15), wood])
		for x: float in [-0.95, 0.95]:
			parts.append([_box(Vector3(0.1, 0.55, 0.65)), _at(Vector3(x, 0.27, 0.0)), iron])
			parts.append([_box(Vector3(0.1, 0.8, 0.1)), _at(Vector3(x, 0.9, -0.42), 0.0, -0.15), iron])
	elif kind == "lamp":
		parts.append([_cyl(0.28, 0.18, 0.35, 6), _at(Vector3(0.0, 0.17, 0.0)), iron])
		parts.append([_cyl(0.09, 0.07, 3.6, 6), _at(Vector3(0.0, 2.1, 0.0)), iron])
		parts.append([_cyl(0.42, 0.05, 0.28, 6), _at(Vector3(0.0, 4.55, 0.0)), iron])
	elif kind == "pergola":
		for x: float in [-2.4, 2.4]:
			for z: float in [-1.8, 1.8]:
				parts.append([_box(Vector3(0.22, 2.9, 0.22)), _at(Vector3(x, 1.45, z)), wood])
		for z: float in [-1.8, 1.8]:
			parts.append([_box(Vector3(5.6, 0.24, 0.2)), _at(Vector3(0.0, 2.95, z)), wood])
		for i in range(7):
			parts.append([_box(Vector3(0.16, 0.16, 4.4)), _at(Vector3(-2.4 + i * 0.8, 3.14, 0.0)), wood])
		for i in range(6):
			parts.append([_ball(0.38), _at(Vector3(-2.2 + i * 0.9, 3.24, -1.6 + (i % 3) * 1.5), 0.0, 0.0, Vector3(1.3, 0.5, 1.1)), leaf])
	elif kind == "fountain":
		for i in range(14):
			var a: float = TAU * i / 14.0
			parts.append([_box(Vector3(1.45, 0.65, 0.4)), _at(Vector3(sin(a) * 3.0, 0.32, cos(a) * 3.0), a), stone])
			parts.append([_box(Vector3(1.5, 0.1, 0.55)), _at(Vector3(sin(a) * 3.0, 0.69, cos(a) * 3.0), a), Color(0.84, 0.80, 0.72)])
		parts.append([_cyl(2.85, 2.85, 0.1, 14), _at(Vector3(0.0, 0.45, 0.0)), water])
		parts.append([_cyl(0.75, 0.35, 1.2, 8), _at(Vector3(0.0, 1.0, 0.0)), stone])
		parts.append([_cyl(0.4, 1.5, 0.45, 12), _at(Vector3(0.0, 1.8, 0.0)), stone])
		parts.append([_cyl(1.35, 1.35, 0.08, 12), _at(Vector3(0.0, 2.02, 0.0)), water])
		parts.append([_cyl(0.22, 0.14, 0.8, 8), _at(Vector3(0.0, 2.4, 0.0)), stone])
		parts.append([_cyl(0.15, 0.62, 0.22, 10), _at(Vector3(0.0, 2.85, 0.0)), stone])
		parts.append([_cyl(0.1, 0.03, 1.1, 6), _at(Vector3(0.0, 3.45, 0.0)), Color(0.70, 0.88, 0.96)])
		for i in range(8):
			var a: float = TAU * i / 8.0
			for k in range(3):
				var reach: float = 0.55 + k * 0.4
				var height: float = 3.45 - k * k * 0.3
				parts.append([_ball(0.09), _at(Vector3(sin(a) * reach, height, cos(a) * reach)), Color(0.70, 0.88, 0.96)])
	var mesh: ArrayMesh = _compose(parts)
	_meshes[kind] = mesh
	return mesh


static func _emit(root: Node3D, mesh: Mesh, xforms: Array, distance: float, shadow: bool) -> int:
	if xforms.is_empty():
		return 0
	var mm: MultiMesh = MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = xforms.size()
	for i in range(xforms.size()):
		mm.set_instance_transform(i, xforms[i])
	var node: MultiMeshInstance3D = MultiMeshInstance3D.new()
	node.multimesh = mm
	node.visibility_range_end = distance
	node.visibility_range_end_margin = 30.0
	if not shadow:
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(node)
	return xforms.size()


static func _collider(body: StaticBody3D, shape: Shape3D, pos: Vector3) -> void:
	var col: CollisionShape3D = CollisionShape3D.new()
	col.shape = shape
	col.position = pos
	body.add_child(col)


# Semua transform bersifat lokal terhadap pusat taman.
static func _build_one(parent: Node3D, info: Dictionary, index: int, layout: Script) -> int:
	var center: Vector2 = info["center"]
	var half: Vector2 = info["half"]
	var ground: float = info["y"]
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 7100 + index * 977

	var root: Node3D = Node3D.new()
	root.name = "ParkDecor_%d" % index
	root.position = Vector3(center.x, ground, center.y)
	parent.add_child(root)
	var body: StaticBody3D = StaticBody3D.new()
	body.name = "ParkColliders"
	body.collision_layer = 1
	body.collision_mask = 0
	root.add_child(body)

	var ok: Callable = func(p: Vector2) -> bool:
		return _clear_of_road(layout, center.x + p.x, center.y + p.y)

	var count: int = 0
	var small: float = minf(half.x, half.y)

	var paths: Array = []
	for i in range(int(half.x)):
		var p: Vector2 = Vector2(-half.x + 1.0 + i * 2.0, 0.0)
		if absf(p.x) > 3.5 and ok.call(p):
			paths.append(_at(Vector3(p.x, 0.0, p.y), 0.0, 0.0, Vector3(2.0, 1.0, 2.4)))
	for i in range(int(half.y)):
		var p: Vector2 = Vector2(0.0, -half.y + 1.0 + i * 2.0)
		if absf(p.y) > 3.5 and ok.call(p):
			paths.append(_at(Vector3(p.x, 0.0, p.y), 0.0, 0.0, Vector3(2.4, 1.0, 2.0)))
	count += _emit(root, _mesh("path"), paths, MID_RANGE, false)

	if ok.call(Vector2.ZERO):
		count += _emit(root, _mesh("fountain"), [_at(Vector3.ZERO)], BIG_RANGE, true)
		var basin: CylinderShape3D = CylinderShape3D.new()
		basin.radius = 3.2
		basin.height = 0.8
		_collider(body, basin, Vector3(0.0, 0.4, 0.0))
		var column: CylinderShape3D = CylinderShape3D.new()
		column.radius = 0.8
		column.height = 2.6
		_collider(body, column, Vector3(0.0, 1.6, 0.0))

	var has_pergola: bool = small >= 12.0
	var pergola_at: Vector2 = Vector2(-half.x * 0.55, -half.y * 0.55)
	if has_pergola and ok.call(pergola_at):
		count += _emit(root, _mesh("pergola"), [_at(Vector3(pergola_at.x, 0.0, pergola_at.y))], BIG_RANGE, true)
		var post: BoxShape3D = BoxShape3D.new()
		post.size = Vector3(0.25, 2.9, 0.25)
		for x: float in [-2.4, 2.4]:
			for z: float in [-1.8, 1.8]:
				_collider(body, post, Vector3(pergola_at.x + x, 1.45, pergola_at.y + z))
	else:
		has_pergola = false

	var benches: Array = []
	var reach: float = minf(5.6, small - 2.0)
	for i in range(4):
		var a: float = PI * 0.25 + PI * 0.5 * i
		var p: Vector2 = Vector2(sin(a), cos(a)) * reach
		if ok.call(p):
			# Depan bangku (+Z lokal) menghadap air mancur.
			benches.append(_at(Vector3(p.x, 0.0, p.y), a + PI))
	count += _emit(root, _mesh("bench"), benches, BIG_RANGE, true)

	var lamps: Array = []
	var bulbs: Array = []
	var lamp_spots: Array[Vector2] = [
		Vector2(half.x - 1.5, 2.2), Vector2(-half.x + 1.5, -2.2), Vector2(2.2, half.y - 1.5), Vector2(-2.2, -half.y + 1.5),
		Vector2(half.x * 0.6, -half.y * 0.6), Vector2(-half.x * 0.6, half.y * 0.6)
	]
	var pole: CylinderShape3D = CylinderShape3D.new()
	pole.radius = 0.15
	pole.height = 4.6
	for p: Vector2 in lamp_spots:
		if ok.call(p):
			lamps.append(_at(Vector3(p.x, 0.0, p.y)))
			bulbs.append(_at(Vector3(p.x, 4.18, p.y)))
			_collider(body, pole, Vector3(p.x, 2.3, p.y))
	count += _emit(root, _mesh("lamp"), lamps, BIG_RANGE, true)
	var bulb: SphereMesh = _ball(0.27)
	bulb.material = _mat(Color(1.0, 0.88, 0.55), 1.2)
	count += _emit(root, bulb, bulbs, BIG_RANGE, false)

	var hedges: Array = []
	for i in range(int(half.x)):
		var x: float = -half.x + 1.0 + i * 2.0
		for z: float in [-half.y, half.y]:
			if absf(x) > 3.0 and ok.call(Vector2(x, z)):
				hedges.append(_at(Vector3(x, 0.0, z)))
	for i in range(int(half.y)):
		var z: float = -half.y + 1.0 + i * 2.0
		for x: float in [-half.x, half.x]:
			if absf(z) > 3.0 and ok.call(Vector2(x, z)):
				hedges.append(_at(Vector3(x, 0.0, z), PI * 0.5))
	count += _emit(root, _mesh("hedge"), hedges, MID_RANGE, true)

	var soils: Array = []
	var flowers: Array = [[], [], [], []]
	var beds: Array[Vector2] = [
		Vector2(half.x * 0.55, half.y * 0.55), Vector2(half.x * 0.55, -half.y * 0.55),
		Vector2(-half.x * 0.55, half.y * 0.55), Vector2(-half.x * 0.55, -half.y * 0.55)
	]
	var bed: float = clampf(small * 0.28, 2.0, 5.0)
	for b in range(beds.size()):
		var c: Vector2 = beds[b]
		if (has_pergola and b == 3) or not ok.call(c):
			continue
		soils.append(_at(Vector3(c.x, 0.0, c.y), 0.0, 0.0, Vector3(bed, 1.0, bed)))
		var side: int = maxi(3, int(bed / 0.8))
		for ix in range(side):
			for iz in range(side):
				var off: Vector2 = Vector2(float(ix) + 0.5, float(iz) + 0.5) / float(side) * bed - Vector2.ONE * bed * 0.5
				flowers[(ix + b) % 4].append(_at(Vector3(c.x + off.x, 0.08, c.y + off.y), rng.randf() * TAU))
	count += _emit(root, _mesh("soil"), soils, MID_RANGE, false)
	var grass: Array = []
	var wanted: int = clampi(int(half.x * half.y * 0.8), 110, 520)
	for i in range(wanted):
		var p: Vector2 = Vector2(rng.randf_range(-half.x + 0.8, half.x - 0.8), rng.randf_range(-half.y + 0.8, half.y - 0.8))
		if p.length() < 4.0 or absf(p.x) < 1.6 or absf(p.y) < 1.6 or not ok.call(p):
			continue
		var s: float = rng.randf_range(0.7, 1.35)
		grass.append(_at(Vector3(p.x, 0.0, p.y), rng.randf() * TAU, 0.0, Vector3.ONE * s))
	count += _emit(root, _mesh("grass"), grass, SMALL_RANGE, false)

	var shrubs: Array = []
	for i in range(clampi(int(small * 3.0), 24, 80)):
		var p: Vector2 = Vector2(rng.randf_range(-half.x + 1.2, half.x - 1.2), rng.randf_range(-half.y + 1.2, half.y - 1.2))
		if p.length() < 4.5 or absf(p.x) < 2.0 or absf(p.y) < 2.0 or not ok.call(p):
			continue
		if i % 3 == 0:
			shrubs.append(_at(Vector3(p.x, 0.0, p.y), rng.randf() * TAU, 0.0, Vector3.ONE * rng.randf_range(0.8, 1.2)))
		else:
			flowers[i % 4].append(_at(Vector3(p.x, 0.0, p.y), rng.randf() * TAU))
	count += _emit(root, _mesh("shrub"), shrubs, SMALL_RANGE, false)
	for i in range(4):
		count += _emit(root, _mesh("flower_%d" % i), flowers[i], SMALL_RANGE, false)
	return count
