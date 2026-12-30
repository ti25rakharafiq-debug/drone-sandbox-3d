extends RefCounted
# v6_09 landmarks: cache tekstur prosedural, material, dan dekorasi Candi + Curug.
# Idempotent: tekstur dibuat sekali, node V6_09_Landmarks lama dibuang sebelum spawn ulang.

const Layout := preload("res://scripts/world/biome_layout.gd")
const TerrainB := preload("res://scripts/world/terrain_chunk_builder.gd")
const ROOT_NAME: String = "V6_09_Landmarks"
const TEX_SIZE: int = 256
const DETAIL_RANGE: float = 175.0

static var _tex: Dictionary = {}
static var _mats: Dictionary = {}


static func apply(world_root: Node, terrain: Variant = null, world_seed: int = 20261226) -> void:
	if world_root == null or not is_instance_valid(world_root):
		return
	var old: Node = world_root.get_node_or_null(ROOT_NAME)
	if old != null:
		world_root.remove_child(old)
		old.queue_free()
	var sampler: Object = null
	if terrain is Object and (terrain as Object).has_method("sample_height"):
		sampler = terrain
	if sampler == null:
		push_warning("[V6_09] apply() butuh terrain dengan sample_height()")
		return
	var holder: Node3D = Node3D.new()
	holder.name = ROOT_NAME
	_skin_candi(world_root, Layout.CANDI_CENTER)
	_candi_dressing(holder, sampler, world_seed)
	_curug_rocks(holder, sampler, world_seed)
	world_root.add_child(holder)


# ---------- Tekstur dan material ----------

static func _lattice(cells: int, rng: RandomNumberGenerator) -> PackedFloat32Array:
	var out: PackedFloat32Array = PackedFloat32Array()
	out.resize(cells * cells)
	for i in range(cells * cells):
		out[i] = rng.randf()
	return out


static func _noise(lat: PackedFloat32Array, cells: int, u: float, v: float) -> float:
	var gx: float = u * cells
	var gy: float = v * cells
	var x0: int = int(gx) % cells
	var y0: int = int(gy) % cells
	var x1: int = (x0 + 1) % cells
	var y1: int = (y0 + 1) % cells
	var fx: float = smoothstep(0.0, 1.0, gx - floorf(gx))
	var fy: float = smoothstep(0.0, 1.0, gy - floorf(gy))
	var top: float = lerpf(lat[y0 * cells + x0], lat[y0 * cells + x1], fx)
	var bottom: float = lerpf(lat[y1 * cells + x0], lat[y1 * cells + x1], fx)
	return lerpf(top, bottom, fy)


# kind: "andesite", "sandstone", "concrete". Hasil: {"albedo": ImageTexture, "normal": ImageTexture}.
static func _textures(kind: String) -> Dictionary:
	if _tex.has(kind):
		return _tex[kind]
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = hash("v6_09_" + kind)
	var coarse: PackedFloat32Array = _lattice(8, rng)
	var fine: PackedFloat32Array = _lattice(64, rng)
	var height: PackedFloat32Array = PackedFloat32Array()
	height.resize(TEX_SIZE * TEX_SIZE)
	var albedo: Image = Image.create(TEX_SIZE, TEX_SIZE, false, Image.FORMAT_RGB8)
	for y in range(TEX_SIZE):
		var v: float = float(y) / TEX_SIZE
		for x in range(TEX_SIZE):
			var u: float = float(x) / TEX_SIZE
			var big: float = _noise(coarse, 8, u, v)
			var grain: float = _noise(fine, 64, u, v)
			var tone: float = 0.82 + grain * 0.18
			var h: float = grain * 0.35 + big * 0.2
			var tint: Color = Color.WHITE
			if kind != "concrete":
				var rows: int = 8 if kind == "sandstone" else 6
				var row: int = int(v * rows)
				var shifted: float = u * 4.0 + 0.5 * float(row % 2)
				var joint: bool = fposmod(v * rows, 1.0) < 0.08 or fposmod(shifted, 1.0) < 0.04
				if joint:
					tone *= 0.62
					h -= 0.6
				if kind == "andesite" and big > 0.62:
					tint = Color(0.72, 0.95, 0.55)
			height[y * TEX_SIZE + x] = h
			albedo.set_pixel(x, y, Color(tone * tint.r, tone * tint.g, tone * tint.b))
	var normal: Image = Image.create(TEX_SIZE, TEX_SIZE, false, Image.FORMAT_RGB8)
	for y in range(TEX_SIZE):
		for x in range(TEX_SIZE):
			var dx: float = height[y * TEX_SIZE + (x + 1) % TEX_SIZE] - height[y * TEX_SIZE + (x + TEX_SIZE - 1) % TEX_SIZE]
			var dy: float = height[((y + 1) % TEX_SIZE) * TEX_SIZE + x] - height[((y + TEX_SIZE - 1) % TEX_SIZE) * TEX_SIZE + x]
			var n: Vector3 = Vector3(-dx * 1.6, dy * 1.6, 1.0).normalized()
			normal.set_pixel(x, y, Color(n.x * 0.5 + 0.5, n.y * 0.5 + 0.5, n.z * 0.5 + 0.5))
	albedo.generate_mipmaps()
	normal.generate_mipmaps(true)
	var out: Dictionary = {"albedo": ImageTexture.create_from_image(albedo), "normal": ImageTexture.create_from_image(normal)}
	_tex[kind] = out
	return out


# Material triplanar dunia; warna vertex tetap dipakai, tekstur hanya memberi detail.
static func surface_mat(kind: String, roughness: float = 0.9, tiling: float = 0.25, use_albedo: bool = true) -> StandardMaterial3D:
	var key: String = "%s_%.2f_%.2f_%s" % [kind, roughness, tiling, str(use_albedo)]
	if _mats.has(key):
		return _mats[key]
	var maps: Dictionary = _textures(kind)
	var m: StandardMaterial3D = StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.vertex_color_is_srgb = true
	m.roughness = roughness
	if use_albedo:
		m.albedo_texture = maps["albedo"]
	m.normal_enabled = true
	m.normal_texture = maps["normal"]
	m.uv1_triplanar = true
	m.uv1_world_triplanar = true
	m.uv1_scale = Vector3.ONE * tiling
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	_mats[key] = m
	return m


# Daun palem alpha-cutout: tulang tengah + anak daun miring.
static func palm_leaf_mat() -> StandardMaterial3D:
	if _mats.has("palm_leaf"):
		return _mats["palm_leaf"]
	var img: Image = Image.create(256, 128, false, Image.FORMAT_RGBA8)
	for y in range(128):
		var side: float = absf(float(y) - 63.5) / 63.5
		for x in range(256):
			var u: float = float(x) / 255.0
			var reach: float = 1.0 - u * u * 0.75
			var slant: float = fposmod(u * 18.0 - side * 3.0, 1.0)
			var leaf: bool = side < reach and slant < 0.68
			var rib: bool = side < 0.05
			var shade: float = lerpf(0.62, 1.0, clampf(side * 1.4 + u * 0.4, 0.0, 1.0))
			var tone: Color = Color(0.24 * shade, 0.54 * shade, 0.17 * shade, 1.0 if (leaf or rib) else 0.0)
			if rib:
				tone = Color(0.50, 0.55, 0.22, 1.0)
			img.set_pixel(x, y, tone)
	img.generate_mipmaps()
	var m: StandardMaterial3D = StandardMaterial3D.new()
	m.albedo_texture = ImageTexture.create_from_image(img)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	m.alpha_scissor_threshold = 0.45
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.roughness = 0.85
	_mats["palm_leaf"] = m
	return m


# ---------- Candi ----------

# Hanya mengganti material kotak abu-abu polos di sekitar pusat candi.
static func _skin_candi(node: Node, center: Vector2) -> void:
	for child: Node in node.get_children():
		_skin_candi(child, center)
	var mi: MeshInstance3D = node as MeshInstance3D
	if mi == null or not mi.is_inside_tree() or not (mi.mesh is BoxMesh):
		return
	var at: Vector3 = mi.global_position
	if Vector2(at.x, at.z).distance_to(center) > 45.0:
		return
	var source: Material = mi.material_override
	if source == null:
		source = mi.get_active_material(0)
	var std: StandardMaterial3D = source as StandardMaterial3D
	if std == null or std.albedo_texture != null or std.albedo_color.s > 0.25:
		return
	var stone: StandardMaterial3D = surface_mat("andesite", 0.95, 0.3).duplicate()
	stone.vertex_color_use_as_albedo = false
	stone.albedo_color = std.albedo_color.darkened(0.35)
	mi.material_override = stone


static func _tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, ca: Color, cb: Color, cc: Color) -> void:
	st.set_normal(Vector3.UP)
	st.set_color(ca)
	st.add_vertex(a)
	st.set_color(cb)
	st.add_vertex(b)
	st.set_color(cc)
	st.add_vertex(c)


static func _on_ground(sampler: Object, p: Vector2, world_seed: int, lift: float) -> Vector3:
	var h: float = float(sampler.call("sample_height", p.x, p.y, world_seed))
	return Vector3(p.x, h + lift, p.y)


# Alas lumut/tanah mengikuti terrain agar pelataran menyatu dengan rumput.
static func _moss_apron(holder: Node3D, sampler: Object, world_seed: int) -> void:
	var c: Vector2 = Layout.CANDI_CENTER
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = world_seed + 909
	var radii: Array[float] = [0.0, 8.0, 16.0, 23.0, 29.0, 34.0]
	var tones: Array[Color] = [Color(0.20, 0.23, 0.14), Color(0.22, 0.26, 0.14), Color(0.20, 0.30, 0.12), Color(0.25, 0.28, 0.15), Color(0.17, 0.29, 0.11), Color(0.13, 0.27, 0.11)]
	var segments: int = 40
	var grid: Array = []
	for r in range(radii.size()):
		var ring: Array[Vector3] = []
		for s in range(segments):
			var a: float = TAU * s / segments
			var radius: float = radii[r]
			if r >= 4:
				radius += rng.randf_range(-2.0, 2.0)
			ring.append(_on_ground(sampler, c + Vector2(cos(a), sin(a)) * radius, world_seed, 0.07))
		grid.append(ring)
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for r in range(radii.size() - 1):
		for s in range(segments):
			var t: int = (s + 1) % segments
			var inner: Array[Vector3] = grid[r]
			var outer: Array[Vector3] = grid[r + 1]
			_tri(st, inner[s], outer[s], outer[t], tones[r], tones[r + 1], tones[r + 1])
			_tri(st, inner[s], outer[t], inner[t], tones[r], tones[r + 1], tones[r])
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.name = "CandiApron"
	mi.mesh = st.commit()
	mi.material_override = surface_mat("concrete", 0.98, 0.35)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visibility_range_end = DETAIL_RANGE
	holder.add_child(mi)


static func _part(parent: Node3D, shape_mesh: PrimitiveMesh, at: Vector3, tint: Color) -> void:
	var mat: StandardMaterial3D = surface_mat("andesite", 0.95, 0.45).duplicate()
	mat.vertex_color_use_as_albedo = false
	mat.albedo_color = tint
	var mi: MeshInstance3D = MeshInstance3D.new()
	mi.mesh = shape_mesh
	mi.material_override = mat
	mi.position = at
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visibility_range_end = DETAIL_RANGE
	parent.add_child(mi)


static func _block(parent: Node3D, at: Vector3, size: Vector3, tint: Color) -> void:
	var box: BoxMesh = BoxMesh.new()
	box.size = size
	_part(parent, box, at, tint)


static func _round(parent: Node3D, at: Vector3, bottom: float, top: float, height: float, tint: Color) -> void:
	var cyl: CylinderMesh = CylinderMesh.new()
	cyl.bottom_radius = bottom
	cyl.top_radius = top
	cyl.height = height
	cyl.radial_segments = 10
	cyl.rings = 1
	_part(parent, cyl, at, tint)


static func _stupa(parent: Node3D, at: Vector3) -> void:
	var dark: Color = Color(0.22, 0.23, 0.21)
	var moss: Color = Color(0.21, 0.29, 0.14)
	_block(parent, at + Vector3(0.0, 0.1, 0.0), Vector3(2.4, 1.4, 2.4), moss)
	_round(parent, at + Vector3(0.0, 1.05, 0.0), 1.1, 1.0, 0.5, dark)
	_round(parent, at + Vector3(0.0, 1.85, 0.0), 0.95, 0.55, 1.1, dark)
	_block(parent, at + Vector3(0.0, 2.6, 0.0), Vector3(0.7, 0.4, 0.7), dark)
	_round(parent, at + Vector3(0.0, 3.35, 0.0), 0.25, 0.04, 1.1, dark)


# Gerbang paduraksa di ujung jalan tanah candi, plus deretan stupa kecil.
static func _candi_dressing(holder: Node3D, sampler: Object, world_seed: int) -> void:
	_moss_apron(holder, sampler, world_seed)
	var c: Vector2 = Layout.CANDI_CENTER
	var road_end: Vector2 = c + Vector2(35.0, 40.0)
	for road: Dictionary in Layout.get_highways():
		if String(road["id"]) == "candi":
			var points: PackedVector2Array = road["points"]
			road_end = points[points.size() - 1]
	var front: Vector2 = (road_end - c).normalized()
	var at: Vector2 = c + front * maxf(c.distance_to(road_end) - 6.0, 30.0)
	var gate: Node3D = Node3D.new()
	gate.name = "Paduraksa"
	gate.position = _on_ground(sampler, at, world_seed, 0.0)
	gate.rotation.y = atan2(front.x, front.y)
	holder.add_child(gate)
	var solids: StaticBody3D = StaticBody3D.new()
	solids.collision_layer = 1
	solids.collision_mask = 0
	gate.add_child(solids)
	var dark: Color = Color(0.24, 0.25, 0.23)
	var trim: Color = Color(0.33, 0.33, 0.30)
	var moss: Color = Color(0.21, 0.29, 0.14)
	for x: float in [-6.5, 6.5]:
		_block(gate, Vector3(x, 0.0, 0.0), Vector3(3.8, 2.0, 3.0), moss)
		_block(gate, Vector3(x, 3.6, 0.0), Vector3(3.0, 5.4, 2.2), dark)
		_block(gate, Vector3(x, 6.4, 0.0), Vector3(3.6, 0.4, 2.8), trim)
		var shape: BoxShape3D = BoxShape3D.new()
		shape.size = Vector3(3.0, 7.6, 2.2)
		var col: CollisionShape3D = CollisionShape3D.new()
		col.shape = shape
		col.position = Vector3(x, 2.8, 0.0)
		solids.add_child(col)
	_block(gate, Vector3(0.0, 7.2, 0.0), Vector3(16.0, 1.2, 2.4), dark)
	var lintel: BoxShape3D = BoxShape3D.new()
	lintel.size = Vector3(16.0, 1.2, 2.4)
	var top_col: CollisionShape3D = CollisionShape3D.new()
	top_col.shape = lintel
	top_col.position = Vector3(0.0, 7.2, 0.0)
	solids.add_child(top_col)
	var widths: Array[float] = [11.0, 8.0, 5.5, 3.2]
	for i in range(widths.size()):
		_block(gate, Vector3(0.0, 8.2 + i * 0.95, 0.0), Vector3(widths[i], 0.7, 2.6 - i * 0.3), dark)
		_block(gate, Vector3(0.0, 8.65 + i * 0.95, 0.0), Vector3(widths[i] + 0.4, 0.2, 2.9 - i * 0.3), trim)
	_round(gate, Vector3(0.0, 12.5, 0.0), 0.7, 0.05, 1.4, dark)
	var side: Vector2 = front.orthogonal()
	for offset: float in [-17.0, -13.0, -9.8, 9.8, 13.0, 17.0]:
		_stupa(holder, _on_ground(sampler, at + side * offset, world_seed, 0.0))


# ---------- Curug ----------

static func _rock_mesh() -> ArrayMesh:
	var ball: SphereMesh = SphereMesh.new()
	ball.radius = 1.0
	ball.height = 2.0
	ball.radial_segments = 7
	ball.rings = 3
	var st: SurfaceTool = SurfaceTool.new()
	st.create_from(ball, 0)
	return st.commit()


static func _rock_batch(holder: Node3D, label: String, xforms: Array[Transform3D], tints: Array[Color], roughness: float) -> void:
	if xforms.is_empty():
		return
	var mm: MultiMesh = MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = _rock_mesh()
	mm.instance_count = xforms.size()
	for i in range(xforms.size()):
		mm.set_instance_transform(i, xforms[i])
		mm.set_instance_color(i, tints[i])
	var inst: MultiMeshInstance3D = MultiMeshInstance3D.new()
	inst.name = label
	inst.multimesh = mm
	inst.material_override = surface_mat("concrete", roughness, 0.4)
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	inst.visibility_range_end = DETAIL_RANGE
	holder.add_child(inst)


# Lempeng batu pipih bertingkat di bibir kolam: basah gelap di bawah, abu kering di atas.
static func _curug_rocks(holder: Node3D, sampler: Object, world_seed: int) -> void:
	var c: Vector2 = TerrainB.POOL_CENTER
	var falls: Vector2 = (Vector2(TerrainB.WATERFALL_TOP.x, TerrainB.WATERFALL_TOP.z) - c).normalized()
	var outlet: Vector2 = (TerrainB.WATERFALL_STREAM_POINTS[1] - c).normalized()
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = world_seed + 919
	var wet_x: Array[Transform3D] = []
	var wet_c: Array[Color] = []
	var dry_x: Array[Transform3D] = []
	var dry_c: Array[Color] = []
	var rings: Array[float] = [0.88, 1.0, 1.13]
	for tier in range(rings.size()):
		for i in range(30):
			var a: float = TAU * (i + 0.5 * tier) / 30.0 + rng.randf_range(-0.06, 0.06)
			var out: Vector2 = Vector2(cos(a), sin(a))
			if out.dot(falls) > 0.8 or out.dot(outlet) > 0.9:
				continue
			var p: Vector2 = c + out * (TerrainB.POOL_RADIUS * rings[tier] + rng.randf_range(-1.2, 1.2))
			var at: Vector3 = _on_ground(sampler, p, world_seed, tier * 0.35)
			var wide: float = rng.randf_range(1.2, 3.0)
			var flat: Vector3 = Vector3(wide, wide * rng.randf_range(0.22, 0.38), wide * rng.randf_range(0.65, 0.9))
			var xf: Transform3D = Transform3D(Basis(Vector3.UP, rng.randf() * TAU) * Basis.from_scale(flat), at)
			var dryness: float = clampf((at.y - TerrainB.POOL_Y + 0.2) / 1.6, 0.0, 1.0)
			var tone: Color = Color(0.14, 0.16, 0.15).lerp(Color(0.50, 0.49, 0.46), dryness)
			if dryness < 0.45:
				wet_x.append(xf)
				wet_c.append(tone)
			else:
				dry_x.append(xf)
				dry_c.append(tone)
	_rock_batch(holder, "CurugWet", wet_x, wet_c, 0.3)
	_rock_batch(holder, "CurugDry", dry_x, dry_c, 0.95)
