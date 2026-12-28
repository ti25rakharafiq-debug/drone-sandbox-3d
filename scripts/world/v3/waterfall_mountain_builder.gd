class_name WaterfallMountainBuilder
extends RefCounted
## v3.0 Akun 04 - gunung curug barat laut: tebing, air terjun, kolam, sungai menuju danau.

const CENTER: Vector2 = Vector2(-1280.0, -1200.0)
const RADIUS: float = 360.0
const PEAK_Y: float = 138.0
const DIR: Vector2 = Vector2(0.6834, 0.7300)
const SIDE: Vector2 = Vector2(-0.7300, 0.6834)
const POOL: Vector2 = Vector2(-1065.0, -975.0)
const POOL_RADIUS: float = 38.0
const POOL_Y: float = 12.0
const CANDI: Vector2 = Vector2(-900.0, -850.0)
const LAKE: Vector2 = Vector2(-816.0, 544.0)
const CELL: float = 7.5
const HALF_GRID: float = 435.0
const RANGE_MOUNTAIN: float = 270.0
const RANGE_FALL: float = 270.0
const RANGE_BANK: float = 270.0
const STREAM: Array[Vector2] = [
	Vector2(-1065, -975), Vector2(-1140, -760), Vector2(-1170, -480), Vector2(-1120, -180),
	Vector2(-1030, 80), Vector2(-940, 290), Vector2(-880, 400)
]

const FALL_SHADER: String = """
shader_type spatial;
render_mode unshaded, cull_back;
uniform float speed = 1.6;
float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
void fragment() {
	vec2 p = vec2(UV.x * 18.0, UV.y * 2.2 - TIME * speed * 3.0);
	vec2 i = floor(p);
	float n = mix(hash(i), hash(i + vec2(0.0, 1.0)), fract(p.y));
	ALBEDO = mix(vec3(0.20, 0.66, 0.72), vec3(0.94, 0.98, 1.0), smoothstep(0.5, 0.85, n));
}
"""

const POOL_SHADER: String = """
shader_type spatial;
render_mode unshaded, cull_back;
uniform vec2 impact = vec2(0.0, 0.0);
varying vec2 local_pos;
void vertex() {
	local_pos = VERTEX.xz;
}
void fragment() {
	float d = distance(local_pos, impact);
	vec3 col = mix(vec3(0.04, 0.34, 0.40), vec3(0.14, 0.58, 0.60), smoothstep(10.0, 37.0, length(local_pos)));
	float ring = smoothstep(0.55, 0.95, sin(d * 1.7 - TIME * 5.0)) * (1.0 - smoothstep(4.0, 14.0, d));
	float foam = clamp(ring + 1.0 - smoothstep(2.0, 7.0, d), 0.0, 1.0);
	ALBEDO = mix(col, vec3(0.93, 0.98, 1.0), foam);
}
"""

var _seed: int = 0
var _terrain: Object = null
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _noise: FastNoiseLite = FastNoiseLite.new()
var _vmat: StandardMaterial3D = null


# Partikel CPU tetap disimulasikan walau di luar visibility_range, jadi dimatikan manual.
class MistGate extends Timer:
	var fx: CPUParticles3D = null

	func _ready() -> void:
		wait_time = 0.5
		timeout.connect(_tick)
		start()

	func _tick() -> void:
		if not is_instance_valid(fx):
			return
		var cam: Camera3D = get_viewport().get_camera_3d()
		var near: bool = cam != null and cam.global_position.distance_to(fx.global_position) < 140.0
		if fx.visible != near:
			fx.visible = near
			fx.process_mode = Node.PROCESS_MODE_INHERIT if near else Node.PROCESS_MODE_DISABLED


func build(world_seed: int, terrain: Object) -> Node3D:
	_seed = world_seed
	_terrain = terrain
	_rng.seed = world_seed + 4040
	_noise.seed = world_seed + 404
	_noise.frequency = 0.012
	_vmat = StandardMaterial3D.new()
	_vmat.vertex_color_use_as_albedo = true
	_vmat.vertex_color_is_srgb = true
	_vmat.roughness = 0.95
	_vmat.cull_mode = BaseMaterial3D.CULL_BACK

	var root: Node3D = Node3D.new()
	root.name = "WaterfallMountain"
	_build_mountain(root)
	_build_cliff_rocks(root)
	_build_falls(root)
	_build_pool(root)
	_build_mist(root)
	_build_stream(root)
	_build_banks(root)
	_build_mountain_forest(root)
	return root


func _ground(x: float, z: float) -> float:
	if _terrain == null:
		return 2.0
	var h: float = float(_terrain.call("sample_height", x, z, _seed))
	return h


func _world(u: float, v: float) -> Vector2:
	return CENTER + DIR * u + SIDE * v


func _floor_profile(u: float) -> float:
	if u < 212.0:
		return 89.0
	if u < 246.0:
		return lerpf(89.0, 48.0, (u - 212.0) / 34.0)
	if u < 256.0:
		return lerpf(48.0, 47.0, (u - 246.0) / 10.0)
	if u < 282.0:
		return lerpf(47.0, 8.0, (u - 256.0) / 26.0)
	return 8.0


func _base_profile(r: float) -> float:
	if r < 100.0:
		return lerpf(PEAK_Y, 120.0, r / 100.0)
	if r < 212.0:
		return lerpf(120.0, 94.0, (r - 100.0) / 112.0)
	if r < 290.0:
		return lerpf(94.0, 40.0, (r - 212.0) / 78.0)
	return lerpf(40.0, -2.0, clampf((r - 290.0) / (RADIUS - 290.0), 0.0, 1.0))


func _stream_water_y(p: Vector2) -> float:
	var s: float = p.distance_to(POOL)
	var low: float = _ground(p.x, p.y) + 0.35
	return maxf(low, lerpf(POOL_Y, low, smoothstep(40.0, 100.0, s)))


func _mountain_height(x: float, z: float) -> float:
	var p: Vector2 = Vector2(x, z)
	var rel: Vector2 = p - CENTER
	var r: float = rel.length()
	var u: float = rel.dot(DIR)
	var v: float = rel.dot(SIDE)
	var ground: float = _ground(x, z)
	var h: float = _base_profile(r)
	var notch: float = 0.0
	if u > 170.0:
		notch = 1.0 - smoothstep(50.0, 110.0, absf(v))
		h = lerpf(h, minf(h, _floor_profile(u)), notch)
	var bump: float = _noise.get_noise_2d(x, z) * 14.0
	h += bump * (1.0 - notch) * smoothstep(0.0, 60.0, r) * (1.0 - smoothstep(260.0, RADIUS, r))

	var d: float = p.distance_to(POOL)
	if u > 282.0:
		if d < 38.0:
			h = 8.0
		elif d < 48.0:
			h = 12.8
		elif d < 80.0:
			h = maxf(h, lerpf(12.8, ground - 1.5, (d - 48.0) / 32.0))

	# Parit aliran keluar dari kolam.
	if d > 34.0 and d < 120.0:
		var near: Vector2 = Geometry2D.get_closest_point_to_segment(p, STREAM[0], STREAM[1])
		if p.distance_to(near) < 11.0:
			h = minf(h, _stream_water_y(near) - 1.0)

	return maxf(h, ground - 1.5)


func _build_mountain(root: Node3D) -> void:
	var count: int = int(HALF_GRID * 2.0 / CELL) + 1
	var heights: PackedFloat32Array = PackedFloat32Array()
	var hidden: PackedByteArray = PackedByteArray()
	heights.resize(count * count)
	hidden.resize(count * count)
	for j in range(count):
		for i in range(count):
			var x: float = CENTER.x - HALF_GRID + float(i) * CELL
			var z: float = CENTER.y - HALF_GRID + float(j) * CELL
			var h: float = _mountain_height(x, z)
			heights[j * count + i] = h
			hidden[j * count + i] = 1 if h <= _ground(x, z) - 1.0 else 0

	var mountain: Node3D = Node3D.new()
	mountain.name = "Mountain"
	mountain.position = Vector3(CENTER.x, 0.0, CENTER.y)
	root.add_child(mountain)
	for cj in range(0, count - 1, 16):
		for ci in range(0, count - 1, 16):
			var mid: Vector3 = Vector3(-HALF_GRID + float(ci + 8) * CELL, 0.0, -HALF_GRID + float(cj + 8) * CELL)
			var st: SurfaceTool = SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			var used: int = 0
			for j in range(cj, mini(cj + 16, count - 1)):
				for i in range(ci, mini(ci + 16, count - 1)):
					var a: int = j * count + i
					var b: int = a + 1
					var c: int = a + count
					var e: int = c + 1
					if hidden[a] == 1 and hidden[b] == 1 and hidden[c] == 1 and hidden[e] == 1:
						continue
					for idx: int in [a, b, e, a, e, c]:
						var gi: int = idx % count
						var gj: int = int(idx / float(count))
						var hl: float = heights[gj * count + maxi(gi - 1, 0)]
						var hr: float = heights[gj * count + mini(gi + 1, count - 1)]
						var hu: float = heights[maxi(gj - 1, 0) * count + gi]
						var hd: float = heights[mini(gj + 1, count - 1) * count + gi]
						var n: Vector3 = Vector3(hl - hr, CELL * 2.0, hu - hd).normalized()
						var pos: Vector3 = Vector3(-HALF_GRID + float(gi) * CELL, heights[idx], -HALF_GRID + float(gj) * CELL)
						var col: Color = Color(0.17, 0.34, 0.14)
						if n.y < 0.72:
							col = Color(0.36, 0.35, 0.33)
						elif pos.y > 105.0:
							col = Color(0.30, 0.40, 0.22)
						col = col.darkened(0.12 * absf(sin(pos.x * 0.07) * cos(pos.z * 0.09)))
						st.set_color(col)
						st.set_normal(n)
						st.add_vertex(pos - mid)
						used += 1
			if used > 0:
				_add_mesh(mountain, "Chunk_%d_%d" % [ci, cj], st.commit(), _vmat, mid, RANGE_MOUNTAIN)

	# Kolisi: blok 2x2 yang nyaris datar memakai satu quad, tebing tetap halus.
	var faces: PackedVector3Array = PackedVector3Array()
	for j in range(0, count - 1, 2):
		for i in range(0, count - 1, 2):
			var step: int = 2 if _is_flat(heights, count, i, j) else 1
			for sj in range(j, j + 2, step):
				for si in range(i, i + 2, step):
					var a: int = sj * count + si
					var b: int = a + step
					var c: int = a + step * count
					var e: int = c + step
					if step == 1 and hidden[a] == 1 and hidden[b] == 1 and hidden[c] == 1 and hidden[e] == 1:
						continue
					if hidden[a] == 1 and hidden[b] == 1 and hidden[c] == 1 and hidden[e] == 1 and hidden[a + count + 1] == 1:
						continue
					for idx: int in [a, b, e, a, e, c]:
						faces.append(Vector3(-HALF_GRID + float(idx % count) * CELL, heights[idx], -HALF_GRID + float(int(idx / float(count))) * CELL))

	var body: StaticBody3D = StaticBody3D.new()
	body.name = "MountainBody"
	body.collision_layer = 1
	body.collision_mask = 0
	body.position = mountain.position
	var shape: ConcavePolygonShape3D = ConcavePolygonShape3D.new()
	shape.backface_collision = true
	shape.set_faces(faces)
	var cs: CollisionShape3D = CollisionShape3D.new()
	cs.shape = shape
	body.add_child(cs)
	root.add_child(body)


func _is_flat(h: PackedFloat32Array, count: int, i: int, j: int) -> bool:
	var a: int = j * count + i
	var h00: float = h[a]
	var h20: float = h[a + 2]
	var h02: float = h[a + count * 2]
	var h22: float = h[a + count * 2 + 2]
	var err: float = absf(h[a + 1] - (h00 + h20) * 0.5)
	err = maxf(err, absf(h[a + count * 2 + 1] - (h02 + h22) * 0.5))
	err = maxf(err, absf(h[a + count] - (h00 + h02) * 0.5))
	err = maxf(err, absf(h[a + count + 2] - (h20 + h22) * 0.5))
	err = maxf(err, absf(h[a + count + 1] - (h00 + h22) * 0.5))
	return err <= 0.8


# Batu low-poly (ikosahedron bergerigi) ditambahkan ke SurfaceTool.
func _add_blob(st: SurfaceTool, at: Vector3, size: Vector3, color: Color, moss: bool) -> void:
	var t: float = 1.618
	var base: Array[Vector3] = [
		Vector3(-1, t, 0), Vector3(1, t, 0), Vector3(-1, -t, 0), Vector3(1, -t, 0),
		Vector3(0, -1, t), Vector3(0, 1, t), Vector3(0, -1, -t), Vector3(0, 1, -t),
		Vector3(t, 0, -1), Vector3(t, 0, 1), Vector3(-t, 0, -1), Vector3(-t, 0, 1)
	]
	var idx: Array[int] = [
		0, 11, 5, 0, 5, 1, 0, 1, 7, 0, 7, 10, 0, 10, 11,
		1, 5, 9, 5, 11, 4, 11, 10, 2, 10, 7, 6, 7, 1, 8,
		3, 9, 4, 3, 4, 2, 3, 2, 6, 3, 6, 8, 3, 8, 9,
		4, 9, 5, 2, 4, 11, 6, 2, 10, 8, 6, 7, 9, 8, 1
	]
	var verts: Array[Vector3] = []
	var yaw: Basis = Basis(Vector3.UP, _rng.randf() * TAU)
	for p: Vector3 in base:
		var q: Vector3 = p.normalized() * _rng.randf_range(0.78, 1.18)
		verts.append(yaw * q * size + at)
	for f in range(0, idx.size(), 3):
		var a: Vector3 = verts[idx[f]]
		var b: Vector3 = verts[idx[f + 1]]
		var c: Vector3 = verts[idx[f + 2]]
		var out: Vector3 = (a + b + c) / 3.0 - at
		var n: Vector3 = (b - a).cross(c - a).normalized()
		if n.dot(out) > 0.0:
			var tmp: Vector3 = b
			b = c
			c = tmp
		else:
			n = -n
		var col: Color = color.darkened(_rng.randf() * 0.15)
		if moss and n.y > 0.5:
			col = Color(0.20, 0.36, 0.13).darkened(_rng.randf() * 0.2)
		for v: Vector3 in [a, b, c]:
			st.set_color(col)
			st.set_normal(n)
			st.add_vertex(v)


func _build_cliff_rocks(root: Node3D) -> void:
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var body: StaticBody3D = StaticBody3D.new()
	body.name = "CliffBody"
	body.collision_layer = 1
	body.collision_mask = 0
	var origin: Vector3 = Vector3(_world(250.0, 0.0).x, 0.0, _world(250.0, 0.0).y)
	body.position = origin
	for k in range(100):
		var u: float = lerpf(206.0, 278.0, float(k % 20) / 19.0) + _rng.randf_range(-3.0, 3.0)
		var side: float = -1.0 if k % 2 == 0 else 1.0
		var s: float = _rng.randf_range(3.5, 7.5)
		var v: float = side * (10.0 + s * 1.2 + _rng.randf() * 30.0)
		var w: Vector2 = _world(u, v)
		var y: float = _floor_profile(u) + _rng.randf_range(-1.0, 5.0)
		var pos: Vector3 = Vector3(w.x, y, w.y) - origin
		var gray: float = _rng.randf_range(0.27, 0.42)
		var size: Vector3 = Vector3(s, s * 0.65, s)
		_add_blob(st, pos, size, Color(gray, gray * 0.98, gray * 0.94), true)
		var box: BoxShape3D = BoxShape3D.new()
		box.size = size * 1.4
		var cs: CollisionShape3D = CollisionShape3D.new()
		cs.shape = box
		cs.position = pos
		body.add_child(cs)
	# Lapisan batu gelap di belakang tirai air.
	for k in range(30):
		var u2: float = lerpf(212.0, 280.0, float(k) / 29.0)
		var w2: Vector2 = _world(u2, _rng.randf_range(-8.0, 8.0))
		var pos2: Vector3 = Vector3(w2.x, _floor_profile(u2) - 3.0, w2.y) - origin
		_add_blob(st, pos2, Vector3(5.0, 2.5, 5.0), Color(0.19, 0.20, 0.20), false)
	# Batu tepi kolam (celah di sisi aliran keluar).
	var out_angle: float = (STREAM[1] - POOL).angle()
	for k in range(48):
		var ang: float = TAU * float(k) / 48.0
		var w3: Vector2 = POOL + Vector2(cos(ang), sin(ang)) * (POOL_RADIUS + 2.0)
		if (w3 - CENTER).dot(DIR) < 284.0 or absf(angle_difference(ang, out_angle)) < 0.24:
			continue
		var s3: float = _rng.randf_range(2.0, 4.0)
		var pos3: Vector3 = Vector3(w3.x, POOL_Y + 0.3, w3.y) - origin
		_add_blob(st, pos3, Vector3(s3, s3 * 0.7, s3), Color(0.38, 0.37, 0.35), true)
	_add_mesh(root, "CliffRocks", st.commit(), _vmat, origin, RANGE_FALL)
	root.add_child(body)


func _add_mesh(root: Node3D, node_name: String, mesh: Mesh, mat: Material, pos: Vector3, range_end: float) -> void:
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.visibility_range_end = range_end
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(mi)


func _shader_mat(code: String) -> ShaderMaterial:
	var shader: Shader = Shader.new()
	shader.code = code
	var mat: ShaderMaterial = ShaderMaterial.new()
	mat.shader = shader
	return mat


func _ribbon(st: SurfaceTool, a: Vector3, b: Vector3, side_a: Vector3, side_b: Vector3, va: float, vb: float) -> void:
	var pts: Array[Vector3] = [a - side_a, b - side_b, a + side_a, a + side_a, b - side_b, b + side_b]
	var uvs: Array[Vector2] = [
		Vector2(0, va), Vector2(0, vb), Vector2(1, va),
		Vector2(1, va), Vector2(0, vb), Vector2(1, vb)
	]
	for i in range(6):
		st.set_uv(uvs[i])
		st.set_normal(Vector3.UP)
		st.add_vertex(pts[i])


func _build_falls(root: Node3D) -> void:
	var origin: Vector3 = Vector3(_world(250.0, 0.0).x, 0.0, _world(250.0, 0.0).y)
	# Tiap ruas: u awal, y awal, u akhir, y akhir, lebar awal, lebar akhir.
	var drops: Array = [
		[175.0, 91.5, 212.0, 92.0, 4.0, 6.0],
		[212.0, 92.0, 246.0, 51.0, 6.0, 9.0],
		[246.0, 51.0, 257.0, 50.0, 9.0, 8.0],
		[257.0, 50.0, 285.0, POOL_Y + 0.2, 8.0, 12.0]
	]
	for layer in range(1):
		var st: SurfaceTool = SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var along: float = 0.0
		var lift: float = float(layer) * 0.7
		var narrow: float = 1.0 - float(layer) * 0.4
		for d: Array in drops:
			var u0: float = d[0]
			var y0: float = d[1]
			var u1: float = d[2]
			var y1: float = d[3]
			var w0: float = d[4]
			var w1: float = d[5]
			var prev: Vector3 = Vector3.ZERO
			var prev_side: Vector3 = Vector3.ZERO
			var prev_v: float = along
			for i in range(11):
				var t: float = float(i) / 10.0
				var w: Vector2 = _world(lerpf(u0, u1, t) + lift, float(layer) * 1.5)
				var y: float = lerpf(y0, y1, t * t) + lift
				var pos: Vector3 = Vector3(w.x, y, w.y) - origin
				var side: Vector3 = Vector3(SIDE.x, 0.0, SIDE.y) * lerpf(w0, w1, t) * narrow
				if i > 0:
					along += prev.distance_to(pos) / 12.0
					_ribbon(st, prev, pos, prev_side, side, prev_v, along)
				prev = pos
				prev_side = side
				prev_v = along
		var mat: ShaderMaterial = _shader_mat(FALL_SHADER)
		mat.set_shader_parameter("speed", 1.6 + float(layer) * 0.7)
		_add_mesh(root, "Curug%d" % layer, st.commit(), mat, origin, RANGE_FALL)


func _build_pool(root: Node3D) -> void:
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in range(48):
		var a0: float = TAU * float(i) / 48.0
		var a1: float = TAU * float(i + 1) / 48.0
		for p: Vector3 in [Vector3.ZERO, Vector3(cos(a0), 0, sin(a0)) * POOL_RADIUS, Vector3(cos(a1), 0, sin(a1)) * POOL_RADIUS]:
			st.set_normal(Vector3.UP)
			st.add_vertex(p)
	var mat: ShaderMaterial = _shader_mat(POOL_SHADER)
	mat.set_shader_parameter("impact", _world(285.0, 0.0) - POOL)
	_add_mesh(root, "PlungePool", st.commit(), mat, Vector3(POOL.x, POOL_Y, POOL.y), RANGE_FALL)


func _build_mist(root: Node3D) -> void:
	var grad: Gradient = Gradient.new()
	grad.set_color(0, Color(1, 1, 1, 1))
	grad.set_color(1, Color(1, 1, 1, 0))
	var tex: GradientTexture2D = GradientTexture2D.new()
	tex.gradient = grad
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(1.0, 0.5)
	tex.width = 32
	tex.height = 32
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.billboard_keep_scale = true
	mat.vertex_color_use_as_albedo = true
	mat.albedo_texture = tex
	var quad: QuadMesh = QuadMesh.new()
	quad.size = Vector2(5.0, 5.0)
	quad.material = mat
	var fx: CPUParticles3D = CPUParticles3D.new()
	fx.name = "Mist"
	fx.mesh = quad
	fx.amount = 28
	fx.lifetime = 2.2
	fx.preprocess = 2.2
	fx.emission_shape = CPUParticles3D.EMISSION_SHAPE_BOX
	fx.emission_box_extents = Vector3(9.0, 0.5, 5.0)
	fx.direction = Vector3(DIR.x, 1.4, DIR.y).normalized()
	fx.spread = 40.0
	fx.initial_velocity_min = 3.0
	fx.initial_velocity_max = 8.0
	fx.gravity = Vector3(0.0, -4.0, 0.0)
	fx.scale_amount_min = 0.6
	fx.scale_amount_max = 1.8
	fx.color = Color(0.88, 0.95, 1.0, 0.45)
	var w: Vector2 = _world(285.0, 0.0)
	fx.position = Vector3(w.x, POOL_Y + 1.0, w.y)
	fx.visibility_range_end = 140.0
	fx.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	fx.visible = false
	fx.process_mode = Node.PROCESS_MODE_DISABLED
	root.add_child(fx)
	var gate: MistGate = MistGate.new()
	gate.fx = fx
	root.add_child(gate)


func _build_stream(root: Node3D) -> void:
	var mat: ShaderMaterial = _shader_mat(FALL_SHADER)
	mat.set_shader_parameter("speed", 0.45)
	var pts: Array[Vector2] = []
	for s in range(STREAM.size() - 1):
		var steps: int = maxi(1, ceili(STREAM[s].distance_to(STREAM[s + 1]) / 6.0))
		for i in range(steps):
			pts.append(STREAM[s].lerp(STREAM[s + 1], float(i) / float(steps)))
	pts.append(STREAM[STREAM.size() - 1])

	var along: float = 0.0
	var i0: int = 0
	var chunk: int = 0
	while i0 < pts.size() - 1:
		var i1: int = mini(i0 + 40, pts.size() - 1)
		var mid: Vector2 = pts[int((i0 + i1) / 2.0)]
		var origin: Vector3 = Vector3(mid.x, 0.0, mid.y)
		var st: SurfaceTool = SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		var used: int = 0
		for i in range(i0, i1):
			if pts[i].distance_to(POOL) < 35.0:
				continue
			var a: Vector3 = Vector3(pts[i].x, _stream_water_y(pts[i]), pts[i].y) - origin
			var b: Vector3 = Vector3(pts[i + 1].x, _stream_water_y(pts[i + 1]), pts[i + 1].y) - origin
			var len_ab: float = a.distance_to(b) / 9.0
			_ribbon(st, a, b, _stream_side(pts, i) * 6.0, _stream_side(pts, i + 1) * 6.0, along, along + len_ab)
			along += len_ab
			used += 1
		if used > 0:
			_add_mesh(root, "Stream%d" % chunk, st.commit(), mat, origin, RANGE_BANK)
		chunk += 1
		i0 = i1


func _stream_side(pts: Array[Vector2], i: int) -> Vector3:
	var d: Vector2 = (pts[mini(i + 1, pts.size() - 1)] - pts[maxi(i - 1, 0)]).normalized()
	return Vector3(-d.y, 0.0, d.x)


func _tree_mesh() -> ArrayMesh:
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_blob(st, Vector3(0, 3.0, 0), Vector3(0.5, 3.4, 0.5), Color(0.34, 0.24, 0.14), false)
	_add_blob(st, Vector3(0, 7.0, 0), Vector3(3.8, 3.0, 3.8), Color(0.12, 0.33, 0.12), false)
	_add_blob(st, Vector3(0.6, 9.6, 0.3), Vector3(2.6, 2.4, 2.6), Color(0.17, 0.40, 0.15), false)
	return st.commit()


func _add_multi(root: Node3D, node_name: String, mesh: Mesh, items: Array[Transform3D], origin: Vector3, range_end: float) -> void:
	if items.is_empty():
		return
	var mm: MultiMesh = MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = items.size()
	for i in range(items.size()):
		mm.set_instance_transform(i, items[i])
	var node: MultiMeshInstance3D = MultiMeshInstance3D.new()
	node.name = node_name
	node.multimesh = mm
	node.material_override = _vmat
	node.position = origin
	node.visibility_range_end = range_end
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(node)


func _xform(pos: Vector3, scale: float) -> Transform3D:
	var basis: Basis = Basis(Vector3.UP, _rng.randf() * TAU).scaled(Vector3.ONE * scale)
	return Transform3D(basis, pos)


func _build_banks(root: Node3D) -> void:
	var rock_st: SurfaceTool = SurfaceTool.new()
	rock_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_blob(rock_st, Vector3.ZERO, Vector3(1.4, 0.9, 1.4), Color(0.40, 0.39, 0.37), true)
	var rock: ArrayMesh = rock_st.commit()
	var tree: ArrayMesh = _tree_mesh()
	for s in range(STREAM.size() - 1):
		var a: Vector2 = STREAM[s]
		var b: Vector2 = STREAM[s + 1]
		var side: Vector2 = (b - a).normalized().orthogonal()
		var mid: Vector2 = a.lerp(b, 0.5)
		var origin: Vector3 = Vector3(mid.x, 0.0, mid.y)
		var rocks: Array[Transform3D] = []
		var trees: Array[Transform3D] = []
		var steps: int = int(a.distance_to(b) / 7.0)
		for i in range(steps):
			var on: Vector2 = a.lerp(b, float(i) / float(steps))
			for dir: float in [-1.0, 1.0]:
				var rp: Vector2 = on + side * dir * _rng.randf_range(6.0, 9.0)
				if rp.distance_to(POOL) > 48.0 and rp.distance_to(LAKE) > 295.0:
					rocks.append(_xform(Vector3(rp.x, _stream_water_y(rp) - 0.3, rp.y) - origin, _rng.randf_range(0.6, 1.8)))
				var tp: Vector2 = on + side * dir * _rng.randf_range(12.0, 36.0)
				if tp.distance_to(POOL) < 82.0 or tp.distance_to(CANDI) < 80.0 or tp.distance_to(LAKE) < 305.0:
					continue
				if _distance_to_stream(tp) < 10.0:
					continue
				trees.append(_xform(Vector3(tp.x, _ground(tp.x, tp.y) - 0.3, tp.y) - origin, _rng.randf_range(0.7, 1.35)))
		_add_multi(root, "BankRocks%d" % s, rock, rocks, origin, RANGE_BANK)
		_add_multi(root, "BankTrees%d" % s, tree, trees, origin, RANGE_BANK)


func _distance_to_stream(p: Vector2) -> float:
	var best: float = INF
	for s in range(STREAM.size() - 1):
		var near: Vector2 = Geometry2D.get_closest_point_to_segment(p, STREAM[s], STREAM[s + 1])
		best = minf(best, p.distance_to(near))
	return best


func _build_mountain_forest(root: Node3D) -> void:
	var cells: Dictionary = {}
	for k in range(900):
		var ang: float = _rng.randf() * TAU
		var p: Vector2 = CENTER + Vector2(cos(ang), sin(ang)) * sqrt(_rng.randf()) * (RADIUS - 25.0)
		var rel: Vector2 = p - CENTER
		if rel.dot(DIR) > 150.0 and absf(rel.dot(SIDE)) < 75.0:
			continue
		if p.distance_to(POOL) < 85.0 or _distance_to_stream(p) < 14.0:
			continue
		var h: float = _mountain_height(p.x, p.y)
		var key: Vector2i = Vector2i(floori(p.x / 120.0), floori(p.y / 120.0))
		if not cells.has(key):
			var fresh: Array[Transform3D] = []
			cells[key] = fresh
		var list: Array[Transform3D] = cells[key]
		var origin: Vector3 = Vector3((key.x + 0.5) * 120.0, 0.0, (key.y + 0.5) * 120.0)
		list.append(_xform(Vector3(p.x, h - 1.2, p.y) - origin, _rng.randf_range(0.8, 1.4)))
	var mesh: ArrayMesh = _tree_mesh()
	for key: Vector2i in cells:
		var items: Array[Transform3D] = cells[key]
		_add_multi(root, "MountainTrees_%d_%d" % [key.x, key.y], mesh, items, Vector3((key.x + 0.5) * 120.0, 0.0, (key.y + 0.5) * 120.0), RANGE_BANK)
