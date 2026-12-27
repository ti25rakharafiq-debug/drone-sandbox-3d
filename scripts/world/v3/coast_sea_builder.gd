class_name CoastSeaBuilder
extends RefCounted
## v3.0 Akun 04 - laut pesisir selatan, dermaga feri, gudang, mercusuar, karang, pelampung.

const SEA_LEVEL: float = 0.0
const Z_START: float = 1220.0
const Z_END: float = 1800.0
const HALF_X: float = 1800.0
const HARBOR: Vector2 = Vector2(-780.0, 1235.0)

const SEA_SHADER: String = """
shader_type spatial;
render_mode blend_mix, cull_disabled;
varying vec3 wpos;
void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	VERTEX.y += sin(wpos.x * 0.009 + TIME * 0.9) * 0.12 + sin(wpos.z * 0.02 - TIME * 1.1) * 0.10;
}
void fragment() {
	float a = cos(dot(wpos.xz, vec2(0.11, 0.07)) + TIME * 1.3);
	float b = cos(dot(wpos.xz, vec2(-0.05, 0.16)) + TIME * 1.8);
	NORMAL = normalize((VIEW_MATRIX * vec4(normalize(vec3(a * 0.07, 1.0, b * 0.07)), 0.0)).xyz);
	float deep = smoothstep(1260.0, 1360.0, wpos.z);
	vec3 col = mix(vec3(0.10, 0.66, 0.64), vec3(0.02, 0.18, 0.40), deep);
	float wobble = sin(wpos.x * 0.07 + TIME * 0.8) * 3.0 + sin(wpos.x * 0.023 - TIME * 0.5) * 4.0;
	float foam_a = 1.0 - smoothstep(1.5, 5.0, abs(wpos.z - 1236.0 - wobble));
	float foam_b = 1.0 - smoothstep(0.5, 2.5, abs(wpos.z - 1250.0 - wobble - sin(TIME * 0.9) * 6.0));
	float foam = clamp(foam_a + foam_b * 0.6, 0.0, 1.0);
	ALBEDO = mix(col, vec3(0.90, 0.96, 0.97), foam);
	ALPHA = max(mix(0.72, 0.95, deep), foam * 0.95);
	ROUGHNESS = 0.12;
	METALLIC = 0.1;
}
"""

var _seed: int = 0
var _terrain: Object = null
var _mats: Dictionary = {}
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()


func build(world_seed: int, terrain: Object) -> Node3D:
	_seed = world_seed
	_terrain = terrain
	_mats = {}
	_rng.seed = world_seed + 4141
	var root: Node3D = Node3D.new()
	root.name = "CoastSea"
	_build_sea(root)
	_build_harbor(root)
	_build_lighthouse(root)
	_build_rocks(root)
	_build_buoys(root)
	return root


func _ground(x: float, z: float) -> float:
	if _terrain == null:
		return 2.0
	var h: float = float(_terrain.call("sample_height", x, z, _seed))
	return h


func _mat(color: Color, glow: float = 0.0) -> StandardMaterial3D:
	var key: String = "%s_%.1f" % [color.to_html(), glow]
	if not _mats.has(key):
		var m: StandardMaterial3D = StandardMaterial3D.new()
		m.albedo_color = color
		m.roughness = 0.9
		if glow > 0.0:
			m.emission_enabled = true
			m.emission = color
			m.emission_energy_multiplier = glow
		_mats[key] = m
	var out: StandardMaterial3D = _mats[key]
	return out


func _mesh(root: Node3D, mesh: Mesh, mat: Material, pos: Vector3, range_end: float) -> MeshInstance3D:
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.visibility_range_end = range_end
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(mi)
	return mi


func _collider(root: Node3D, shape: Shape3D, pos: Vector3) -> void:
	var body: StaticBody3D = StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	body.position = pos
	var cs: CollisionShape3D = CollisionShape3D.new()
	cs.shape = shape
	body.add_child(cs)
	root.add_child(body)


func _box(root: Node3D, size: Vector3, pos: Vector3, color: Color, solid: bool) -> void:
	var mesh: BoxMesh = BoxMesh.new()
	mesh.size = size
	_mesh(root, mesh, _mat(color), pos, 900.0)
	if solid:
		var shape: BoxShape3D = BoxShape3D.new()
		shape.size = size
		_collider(root, shape, pos)


func _cylinder(root: Node3D, bottom: float, top: float, height: float, pos: Vector3, mat: Material, range_end: float) -> void:
	var mesh: CylinderMesh = CylinderMesh.new()
	mesh.bottom_radius = bottom
	mesh.top_radius = top
	mesh.height = height
	mesh.radial_segments = 10
	mesh.rings = 1
	_mesh(root, mesh, mat, pos, range_end)


func _build_sea(root: Node3D) -> void:
	var mesh: PlaneMesh = PlaneMesh.new()
	mesh.size = Vector2(HALF_X * 2.0, Z_END - Z_START)
	mesh.subdivide_width = 23
	mesh.subdivide_depth = 11
	var shader: Shader = Shader.new()
	shader.code = SEA_SHADER
	var mat: ShaderMaterial = ShaderMaterial.new()
	mat.shader = shader
	var sea: MeshInstance3D = _mesh(root, mesh, mat, Vector3(0.0, SEA_LEVEL, (Z_START + Z_END) * 0.5), 2400.0)
	sea.name = "Sea"


func _build_harbor(root: Node3D) -> void:
	var x: float = HARBOR.x
	var deck_y: float = maxf(1.6, _ground(x, 1215.0) + 0.3)
	var wood: Color = Color(0.45, 0.31, 0.19)
	var concrete: Color = Color(0.58, 0.58, 0.55)
	_box(root, Vector3(10.0, 0.6, 80.0), Vector3(x, deck_y - 0.3, 1255.0), wood, true)
	_box(root, Vector3(36.0, 0.8, 10.0), Vector3(x, deck_y - 0.4, 1298.0), concrete, true)
	for i in range(9):
		var z: float = 1218.0 + float(i) * 9.5
		for side: float in [-4.2, 4.2]:
			_cylinder(root, 0.45, 0.45, 6.0, Vector3(x + side, deck_y - 3.6, z), _mat(wood.darkened(0.35)), 500.0)
	for i in range(6):
		var bz: float = 1232.0 + float(i) * 12.0
		for side: float in [-4.4, 4.4]:
			_cylinder(root, 0.35, 0.45, 0.8, Vector3(x + side, deck_y + 0.4, bz), _mat(Color(0.12, 0.12, 0.13)), 400.0)
	for ex: float in [-16.0, -6.0, 6.0, 16.0]:
		_cylinder(root, 0.4, 0.5, 1.0, Vector3(x + ex, deck_y + 0.5, 1301.5), _mat(Color(0.12, 0.12, 0.13)), 400.0)

	# Gudang di timur muara, di luar badan sungai.
	var wx: float = -752.0
	var wz: float = 1204.0
	var gy: float = _ground(wx, wz)
	_box(root, Vector3(18.0, 7.0, 12.0), Vector3(wx, gy + 3.5, wz), Color(0.72, 0.66, 0.55), true)
	var roof: PrismMesh = PrismMesh.new()
	roof.size = Vector3(13.0, 3.5, 19.0)
	var cap: MeshInstance3D = _mesh(root, roof, _mat(Color(0.55, 0.22, 0.16)), Vector3(wx, gy + 8.75, wz), 900.0)
	cap.rotation.y = PI * 0.5
	var roof_shape: BoxShape3D = BoxShape3D.new()
	roof_shape.size = Vector3(19.0, 1.8, 9.0)
	_collider(root, roof_shape, Vector3(wx, gy + 7.9, wz))
	_box(root, Vector3(4.0, 4.5, 0.2), Vector3(wx, gy + 2.25, wz + 6.1), Color(0.24, 0.20, 0.18), false)


func _build_lighthouse(root: Node3D) -> void:
	var x: float = -722.0
	var z: float = 1226.0
	var y: float = _ground(x, z)
	_cylinder(root, 6.0, 5.5, 2.0, Vector3(x, y + 1.0, z), _mat(Color(0.52, 0.52, 0.50)), 1800.0)
	for i in range(5):
		var color: Color = Color(0.82, 0.12, 0.10) if i % 2 == 0 else Color(0.94, 0.93, 0.89)
		var r0: float = 3.8 - float(i) * 0.35
		_cylinder(root, r0, r0 - 0.35, 5.0, Vector3(x, y + 4.5 + float(i) * 5.0, z), _mat(color), 1800.0)
	_cylinder(root, 3.2, 3.2, 0.5, Vector3(x, y + 27.25, z), _mat(Color(0.15, 0.15, 0.16)), 1800.0)
	_cylinder(root, 1.6, 1.6, 2.6, Vector3(x, y + 28.8, z), _mat(Color(1.0, 0.88, 0.45), 2.5), 2200.0)
	_cylinder(root, 2.4, 0.2, 1.8, Vector3(x, y + 31.0, z), _mat(Color(0.72, 0.10, 0.09)), 1800.0)
	var shape: CylinderShape3D = CylinderShape3D.new()
	shape.radius = 3.8
	shape.height = 32.0
	_collider(root, shape, Vector3(x, y + 16.0, z))


func _multi(root: Node3D, mesh: Mesh, mat: Material, items: Array[Transform3D], origin: Vector3) -> void:
	if items.is_empty():
		return
	var mm: MultiMesh = MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = items.size()
	for i in range(items.size()):
		mm.set_instance_transform(i, items[i])
	var node: MultiMeshInstance3D = MultiMeshInstance3D.new()
	node.multimesh = mm
	node.material_override = mat
	node.position = origin
	node.visibility_range_end = 900.0
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(node)


func _river_x(z: float) -> float:
	return -816.0 + 40.0 * sin((z - 544.0) / 110.0)


func _build_rocks(root: Node3D) -> void:
	var rock: SphereMesh = SphereMesh.new()
	rock.radius = 1.0
	rock.height = 2.0
	rock.radial_segments = 6
	rock.rings = 3
	for chunk in range(6):
		var cx: float = -1500.0 + float(chunk) * 600.0
		var origin: Vector3 = Vector3(cx, 0.0, 1268.0)
		var items: Array[Transform3D] = []
		for i in range(45):
			var x: float = cx + _rng.randf_range(-300.0, 300.0)
			var z: float = _rng.randf_range(1245.0, 1290.0)
			if absf(x - _river_x(z)) < 38.0 or absf(x - HARBOR.x) < 65.0:
				continue
			var s: float = _rng.randf_range(0.8, 3.2)
			var basis: Basis = Basis(Vector3.UP, _rng.randf() * TAU) * Basis.from_scale(Vector3(s, s * _rng.randf_range(0.4, 0.8), s * 0.8))
			items.append(Transform3D(basis, Vector3(x, SEA_LEVEL, z) - origin))
		_multi(root, rock, _mat(Color(0.30, 0.29, 0.27)), items, origin)


func _build_buoys(root: Node3D) -> void:
	var buoy: CylinderMesh = CylinderMesh.new()
	buoy.bottom_radius = 1.1
	buoy.top_radius = 0.35
	buoy.height = 3.0
	buoy.radial_segments = 8
	buoy.rings = 1
	for chunk in range(6):
		var cx: float = -1500.0 + float(chunk) * 600.0
		var origin: Vector3 = Vector3(cx, 0.0, 1285.0)
		var red: Array[Transform3D] = []
		var white: Array[Transform3D] = []
		for i in range(4):
			var x: float = cx - 225.0 + float(i) * 150.0
			if absf(x - HARBOR.x) < 45.0:
				continue
			var t: Transform3D = Transform3D(Basis.IDENTITY, Vector3(x, SEA_LEVEL + 1.1, 1285.0) - origin)
			if i % 2 == 0:
				red.append(t)
			else:
				white.append(t)
		_multi(root, buoy, _mat(Color(0.86, 0.16, 0.10)), red, origin)
		_multi(root, buoy, _mat(Color(0.92, 0.92, 0.88)), white, origin)
