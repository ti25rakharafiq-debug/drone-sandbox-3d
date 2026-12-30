class_name V606City
extends RefCounted
## V6.0 Akun 06: atlas fasad Indonesia, AO dasar gedung, warung, pot, dan toren.
## Idempotent: tekstur/mesh/material di-cache static, node V6_06_* lama dihapus dulu.

const Layout := preload("res://scripts/world/biome_layout.gd")
const GROUND_Y: float = 2.0
const WALK_Y: float = 2.095
const BLOCK_COUNT: int = 8
const BLOCK_START: float = -280.0
const CORNER_CUT: float = 540.0
const PARK_CENTER: Vector2 = Vector2(40.0, 40.0)
const CHUNK: float = 160.0
const PROP_RANGE: float = 120.0
const SKIRT_RANGE: float = 160.0
const TOREN_RANGE: float = 130.0
# Kolom atlas per gaya gedung CityBuilder.
const STYLE_COLUMN: Dictionary = {"glass": 0, "concrete": 1, "brick": 2, "sand": 3, "slate": 0}
# Font 3x5 (baris atas ke bawah, bit kiri = 4) untuk papan nama toko.
const GLYPHS: Dictionary = {
	"A": [2, 5, 7, 5, 5], "B": [6, 5, 6, 5, 6], "E": [7, 4, 6, 4, 7], "G": [3, 4, 5, 5, 3],
	"I": [7, 2, 2, 2, 7], "K": [5, 5, 6, 5, 5], "L": [4, 4, 4, 4, 7], "M": [5, 7, 7, 5, 5],
	"N": [6, 5, 5, 5, 5], "O": [2, 5, 5, 5, 2], "P": [6, 5, 6, 4, 4], "R": [6, 5, 6, 5, 5],
	"T": [7, 2, 2, 2, 2], "U": [5, 5, 5, 5, 7], "W": [5, 5, 7, 7, 2]
}

const FACADE_SHADER: String = """
shader_type spatial;
render_mode diffuse_lambert, specular_schlick_ggx;
uniform vec3 facade : source_color;
uniform float column = 0.0;
uniform float ground_y = 2.0;
uniform sampler2D atlas : filter_linear_mipmap, repeat_disable;
uniform sampler2D surf : filter_linear_mipmap, repeat_disable;
varying vec2 cell_pos;
varying float side;
varying vec3 tang_u;
varying vec3 tang_v;
void vertex() {
	vec3 wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	side = 1.0 - step(0.5, abs(wn.y));
	float u = dot(wpos.xz, vec2(wn.z, -wn.x));
	cell_pos = vec2(u / 3.0, (wpos.y - ground_y) / 3.5);
	tang_u = (VIEW_MATRIX * vec4(wn.z, 0.0, -wn.x, 0.0)).xyz;
	tang_v = (VIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz;
}
void fragment() {
	vec2 id = floor(cell_pos + vec2(0.001));
	vec2 f = fract(cell_pos);
	float shop = step(cell_pos.y, 1.0);
	float h = fract(sin(dot(id, vec2(12.9898, 78.233))) * 43758.5453);
	float row = mix(step(0.72, h), 2.0 + step(0.5, h), shop);
	vec2 local = vec2(f.x, 1.0 - f.y) * 0.96875 + 0.015625;
	vec2 uv = (vec2(column, row) + local) * 0.25;
	vec2 grad_x = dFdx(cell_pos) * vec2(0.25, -0.25);
	vec2 grad_y = dFdy(cell_pos) * vec2(0.25, -0.25);
	vec4 tex = textureGrad(atlas, uv, grad_x, grad_y);
	vec3 data = textureGrad(surf, uv, grad_x, grad_y).rgb;
	float glass = clamp(1.0 - abs(tex.a - 0.5) * 2.0, 0.0, 1.0) * side;
	float paint = clamp(1.0 - tex.a * 2.0, 0.0, 1.0) * side;
	vec3 wall = facade * mix(1.0, tex.r * 1.25, side);
	vec3 base = mix(wall, tex.rgb, max(glass, paint));
	float ao = mix(0.5, 1.0, smoothstep(0.0, 4.5, cell_pos.y * 3.5));
	ALBEDO = base * ao * mix(0.55, 1.0, side);
	float lit = glass * max(step(0.70, fract(h * 7.31)), shop);
	EMISSION = vec3(0.62, 0.44, 0.19) * lit * (0.25 + tex.g);
	ROUGHNESS = mix(0.95, data.b, side);
	SPECULAR = mix(0.08, 0.6, glass);
	vec2 bend = (data.rg * 2.0 - 1.0) * side;
	NORMAL = normalize(NORMAL + tang_u * bend.x + tang_v * bend.y);
}
"""

static var _albedo: ImageTexture
static var _surface: ImageTexture
static var _facades: Dictionary = {}
static var _cache: Dictionary = {}


static func facade_material(tint: Color, style: String) -> ShaderMaterial:
	_ensure_atlas()
	var key: String = "%s_%s" % [tint.to_html(), style]
	if not _facades.has(key):
		if not _cache.has("shader"):
			var shader: Shader = Shader.new()
			shader.code = FACADE_SHADER
			_cache["shader"] = shader
		var mat: ShaderMaterial = ShaderMaterial.new()
		mat.shader = _cache["shader"]
		mat.set_shader_parameter("facade", tint)
		mat.set_shader_parameter("column", float(STYLE_COLUMN.get(style, 1)))
		mat.set_shader_parameter("ground_y", GROUND_Y)
		mat.set_shader_parameter("atlas", _albedo)
		mat.set_shader_parameter("surf", _surface)
		_facades[key] = mat
	return _facades[key]


# Alpha atlas: 1 = dinding (ikut warna gedung), 0.5 = kaca, 0 = cat (warna asli).
static func _ensure_atlas() -> void:
	if _albedo != null:
		return
	var img: Image = Image.create(512, 512, false, Image.FORMAT_RGBA8)
	var height: Image = Image.create(512, 512, false, Image.FORMAT_RGBA8)
	var rough: Image = Image.create(512, 512, false, Image.FORMAT_RGBA8)
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = 6060
	for y in range(0, 512, 4):
		for x in range(0, 512, 4):
			var v: float = 0.80 + rng.randf_range(-0.035, 0.035)
			img.fill_rect(Rect2i(x, y, 4, 4), Color(v, v, v, 1.0))
	height.fill(Color(0.5, 0.5, 0.5, 1.0))
	rough.fill(Color(0.92, 0.92, 0.92, 1.0))
	for col in range(4):
		for row in range(4):
			var o: Vector2i = Vector2i(col * 128, row * 128)
			if row < 2:
				_paint_floor(img, height, rough, o, col, row)
			else:
				_paint_shop(img, height, rough, o, col, row)
	img.generate_mipmaps()
	_albedo = ImageTexture.create_from_image(img)
	_surface = ImageTexture.create_from_image(_surface_from(height, rough))


static func _rect(img: Image, o: Vector2i, x: int, y: int, w: int, h: int, color: Color) -> void:
	img.fill_rect(Rect2i(o.x + x, o.y + y, w, h), color)


static func _window(img: Image, height: Image, rough: Image, o: Vector2i, x: int, y: int, w: int, h: int, mirror: bool) -> void:
	_rect(height, o, x - 4, y - 4, w + 8, h + 8, Color(0.75, 0.75, 0.75))
	_rect(img, o, x - 3, y - 3, w + 6, h + 6, Color(0.88, 0.88, 0.86, 0.0))
	_rect(height, o, x, y, w, h, Color(0.25, 0.25, 0.25))
	_rect(rough, o, x, y, w, h, Color(0.3, 0.3, 0.3) if not mirror else Color(0.12, 0.12, 0.12))
	for i in range(h):
		var t: float = float(i) / float(h)
		var sky: Color = Color(0.36, 0.52, 0.66, 0.5) if mirror else Color(0.16, 0.22, 0.30, 0.5)
		_rect(img, o, x, y + i, w, 1, sky.darkened(t * 0.55))
	if not mirror:
		# Interior palsu: gorden di kiri-kanan dan lampu plafon.
		_rect(img, o, x, y, int(w / 5.0), h, Color(0.55, 0.42, 0.34, 0.5))
		_rect(img, o, x + w - int(w / 5.0), y, int(w / 5.0), h, Color(0.50, 0.38, 0.32, 0.5))
		_rect(img, o, x + int(w / 2.0) - 8, y + 3, 16, 5, Color(0.90, 0.85, 0.65, 0.5))
	_rect(img, o, x + int(w / 2.0) - 1, y, 3, h, Color(0.82, 0.82, 0.80, 0.0))
	_rect(img, o, x - 6, y + h + 3, w + 12, 5, Color(0.62, 0.62, 0.60, 0.0))
	_rect(height, o, x - 6, y + h + 3, w + 12, 5, Color(0.9, 0.9, 0.9))


static func _paint_floor(img: Image, height: Image, rough: Image, o: Vector2i, col: int, row: int) -> void:
	# Garis lantai beton.
	_rect(img, o, 0, 120, 128, 8, Color(0.62, 0.62, 0.62, 1.0))
	_rect(height, o, 0, 120, 128, 8, Color(0.8, 0.8, 0.8))
	match col:
		0:
			_window(img, height, rough, o, 7, 12, 114, 100, true)
			_rect(img, o, 42, 12, 3, 100, Color(0.6, 0.66, 0.7, 0.0))
			_rect(img, o, 83, 12, 3, 100, Color(0.6, 0.66, 0.7, 0.0))
		1:
			_window(img, height, rough, o, 22, 28, 84, 68, false)
		2:
			_window(img, height, rough, o, 16, 24, 40, 76, false)
			_window(img, height, rough, o, 72, 24, 40, 76, false)
		_:
			_window(img, height, rough, o, 18, 40, 92, 60, false)
			# Lubang angin (roster) di atas jendela.
			for i in range(7):
				_rect(img, o, 20 + i * 13, 12, 9, 14, Color(0.20, 0.17, 0.15, 0.0))
				_rect(height, o, 20 + i * 13, 12, 9, 14, Color(0.2, 0.2, 0.2))
	if row == 1 and col != 0:
		# AC outdoor menempel di dinding.
		_rect(img, o, 78, 94, 36, 24, Color(0.82, 0.83, 0.80, 0.0))
		_rect(img, o, 84, 98, 16, 16, Color(0.30, 0.32, 0.33, 0.0))
		_rect(height, o, 78, 94, 36, 24, Color(0.95, 0.95, 0.95))


static func _paint_shop(img: Image, height: Image, rough: Image, o: Vector2i, col: int, row: int) -> void:
	var names: Array = [["BLOK A", "BLOK M"], ["WARUNG", "APOTEK"], ["BLOK M", "WARUNG"], ["BLOK A", "BATIK"]]
	var boards: Array[Color] = [Color(0.08, 0.30, 0.62), Color(0.74, 0.14, 0.12), Color(0.95, 0.62, 0.08), Color(0.08, 0.46, 0.30)]
	var board: Color = boards[(col + row) % 4]
	board.a = 0.0
	_rect(img, o, 4, 8, 120, 30, board)
	_rect(height, o, 4, 8, 120, 30, Color(0.85, 0.85, 0.85))
	_text(img, o, String(names[col][row - 2]), 64, 13, 4)
	# Kanopi bergaris dan etalase kaca.
	for i in range(8):
		var stripe: Color = board if i % 2 == 0 else Color(0.93, 0.91, 0.84, 0.0)
		_rect(img, o, 4 + i * 15, 40, 15, 14, stripe)
	_rect(height, o, 4, 40, 120, 14, Color(0.95, 0.95, 0.95))
	_window(img, height, rough, o, 12, 62, 66, 56, false)
	_rect(img, o, 86, 60, 32, 68, Color(0.34, 0.22, 0.14, 0.0))
	_rect(height, o, 86, 60, 32, 68, Color(0.2, 0.2, 0.2))


static func _text(img: Image, o: Vector2i, text: String, center_x: int, y: int, scale_px: int) -> void:
	var x: int = center_x - int(text.length() * scale_px * 2.0)
	for c in range(text.length()):
		var letter: String = text.substr(c, 1)
		if GLYPHS.has(letter):
			var rows: Array = GLYPHS[letter]
			for r in range(5):
				for b in range(3):
					if (int(rows[r]) & (4 >> b)) != 0:
						_rect(img, o, x + b * scale_px, y + r * scale_px, scale_px, scale_px, Color(0.97, 0.97, 0.94, 0.0))
		x += scale_px * 4


# RG = kemiringan normal dari peta tinggi, B = roughness.
static func _surface_from(height: Image, rough: Image) -> Image:
	height.resize(256, 256, Image.INTERPOLATE_BILINEAR)
	rough.resize(256, 256, Image.INTERPOLATE_BILINEAR)
	var src: PackedByteArray = height.get_data()
	var glossy: PackedByteArray = rough.get_data()
	var out: PackedByteArray = PackedByteArray()
	out.resize(256 * 256 * 3)
	for y in range(256):
		for x in range(256):
			var dx: int = int(src[(y * 256 + mini(x + 1, 255)) * 4]) - int(src[(y * 256 + maxi(x - 1, 0)) * 4])
			var dy: int = int(src[(mini(y + 1, 255) * 256 + x) * 4]) - int(src[(maxi(y - 1, 0) * 256 + x) * 4])
			var i: int = (y * 256 + x) * 3
			out[i] = clampi(128 - int(dx * 0.35), 0, 255)
			out[i + 1] = clampi(128 + int(dy * 0.35), 0, 255)
			out[i + 2] = glossy[(y * 256 + x) * 4]
	var img: Image = Image.create_from_data(256, 256, false, Image.FORMAT_RGB8, out)
	img.generate_mipmaps()
	return img


# ---------- Fake AO di tanah ----------
static func skirt_mesh() -> PlaneMesh:
	if not _cache.has("skirt"):
		var img: Image = Image.create(64, 64, false, Image.FORMAT_RGBA8)
		for y in range(64):
			for x in range(64):
				var edge: float = float(mini(mini(x, 63 - x), mini(y, 63 - y))) / 63.0
				img.set_pixel(x, y, Color(0.0, 0.0, 0.0, 0.55 * smoothstep(0.0, 0.13, edge)))
		img.generate_mipmaps()
		var mat: StandardMaterial3D = StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.albedo_texture = ImageTexture.create_from_image(img)
		var plane: PlaneMesh = PlaneMesh.new()
		plane.size = Vector2.ONE
		plane.material = mat
		_cache["skirt"] = plane
	return _cache["skirt"]


# ---------- Mesh prop (1 material vertex color bersama) ----------
static func _vertex_mat() -> StandardMaterial3D:
	if not _cache.has("vertex"):
		var mat: StandardMaterial3D = StandardMaterial3D.new()
		mat.vertex_color_use_as_albedo = true
		mat.vertex_color_is_srgb = true
		mat.roughness = 0.9
		_cache["vertex"] = mat
	return _cache["vertex"]


static func _part(st: SurfaceTool, source: PrimitiveMesh, at: Vector3, color: Color) -> void:
	var arrays: Array = source.get_mesh_arrays()
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	for index: int in indices:
		st.set_color(color)
		st.set_normal(normals[index])
		st.add_vertex(verts[index] + at)


static func _cube(st: SurfaceTool, at: Vector3, size: Vector3, color: Color) -> void:
	var mesh: BoxMesh = BoxMesh.new()
	mesh.size = size
	_part(st, mesh, at, color)


static func _round(st: SurfaceTool, at: Vector3, bottom: float, top: float, height: float, color: Color) -> void:
	var mesh: CylinderMesh = CylinderMesh.new()
	mesh.bottom_radius = bottom
	mesh.top_radius = top
	mesh.height = height
	mesh.radial_segments = 8
	mesh.rings = 1
	_part(st, mesh, at, color)


static func _finish(key: String, st: SurfaceTool) -> ArrayMesh:
	var mesh: ArrayMesh = st.commit()
	mesh.surface_set_material(0, _vertex_mat())
	_cache[key] = mesh
	return mesh


# Gerobak/warung tenda bergaris, depan = +Z.
static func _warung_mesh(variant: int) -> ArrayMesh:
	var key: String = "warung_%d" % variant
	if _cache.has(key):
		return _cache[key]
	var paints: Array[Color] = [Color(0.10, 0.45, 0.72), Color(0.80, 0.18, 0.14), Color(0.10, 0.52, 0.32)]
	var paint: Color = paints[variant]
	var wood: Color = Color(0.55, 0.36, 0.20)
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_cube(st, Vector3(0.0, 0.65, 0.0), Vector3(2.0, 0.75, 0.95), paint)
	_cube(st, Vector3(0.0, 1.07, 0.04), Vector3(2.15, 0.09, 1.1), wood)
	_cube(st, Vector3(0.0, 1.33, -0.05), Vector3(1.7, 0.42, 0.55), Color(0.70, 0.86, 0.90))
	for x: float in [-0.98, 0.98]:
		_cube(st, Vector3(x, 1.65, -0.4), Vector3(0.07, 1.2, 0.07), wood)
	for i in range(6):
		var stripe: Color = paint if i % 2 == 0 else Color(0.95, 0.93, 0.85)
		_cube(st, Vector3(-1.0 + i * 0.4, 2.3, 0.0), Vector3(0.4, 0.08, 1.25), stripe)
		_cube(st, Vector3(-1.0 + i * 0.4, 2.17, 0.62), Vector3(0.4, 0.2, 0.04), stripe)
	for x: float in [-0.7, 0.7]:
		_cube(st, Vector3(x, 0.22, 0.45), Vector3(0.44, 0.44, 0.09), Color(0.08, 0.08, 0.09))
	return _finish(key, st)


static func _pot_mesh() -> ArrayMesh:
	if _cache.has("pot"):
		return _cache["pot"]
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_round(st, Vector3(0.0, 0.25, 0.0), 0.22, 0.34, 0.5, Color(0.72, 0.36, 0.20))
	_round(st, Vector3(0.0, 0.75, 0.0), 0.45, 0.05, 0.75, Color(0.16, 0.44, 0.18))
	_round(st, Vector3(0.0, 1.12, 0.0), 0.30, 0.02, 0.55, Color(0.22, 0.54, 0.22))
	return _finish("pot", st)


# Toren air oranye di rangka besi, khas atap Indonesia.
static func _toren_mesh() -> ArrayMesh:
	if _cache.has("toren"):
		return _cache["toren"]
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var iron: Color = Color(0.26, 0.27, 0.29)
	for x: float in [-0.7, 0.7]:
		for z: float in [-0.7, 0.7]:
			_cube(st, Vector3(x, 1.0, z), Vector3(0.12, 2.0, 0.12), iron)
	_cube(st, Vector3(0.0, 2.05, 0.0), Vector3(1.8, 0.12, 1.8), iron)
	_round(st, Vector3(0.0, 2.95, 0.0), 0.85, 0.85, 1.7, Color(0.92, 0.44, 0.08))
	_round(st, Vector3(0.0, 3.95, 0.0), 0.85, 0.25, 0.3, Color(0.80, 0.36, 0.06))
	return _finish("toren", st)


# ---------- Penempatan ----------
static func apply(world_root: Node, terrain: Variant = null, world_seed: int = 20261226) -> void:
	if world_root == null:
		return
	var city: Node = world_root
	if String(city.name) != "City":
		city = world_root.find_child("City", true, false)
	if city == null:
		return
	for old: Node in city.find_children("V6_06_*", "", true, false):
		if is_instance_valid(old) and old.get_parent() != null:
			old.get_parent().remove_child(old)
			old.queue_free()
	var holder: Node3D = Node3D.new()
	holder.name = "V6_06_CityProps"
	city.add_child(holder)
	_ground_buildings(city, holder)
	_street_stalls(holder, world_seed)


# Skirt AO per gedung (MultiMesh per petak) dan toren di atap rendah.
static func _ground_buildings(city: Node, holder: Node3D) -> void:
	var skirts: Array[Transform3D] = []
	for node: Node in city.get_children():
		if not (node is StaticBody3D) or not node.has_meta("slot_id"):
			continue
		var body: StaticBody3D = node
		var box: AABB = AABB()
		for child: Node in body.get_children():
			if child is MeshInstance3D and (child as MeshInstance3D).mesh != null:
				box = (child as MeshInstance3D).mesh.get_aabb()
				break
		if box.size.x <= 0.0:
			continue
		var turn: Basis = Basis(Vector3.UP, body.rotation.y)
		var mid: Vector3 = box.get_center()
		var at: Vector3 = body.position + turn * Vector3(mid.x, 0.0, mid.z)
		at.y = body.position.y - box.size.y * 0.5 + 0.105
		skirts.append(Transform3D(turn * Basis.from_scale(Vector3(box.size.x + 3.2, 1.0, box.size.z + 3.2)), at))
		if body.has_meta("v6_toren"):
			var spot: Vector3 = body.get_meta("v6_toren")
			var tank: MeshInstance3D = MeshInstance3D.new()
			tank.name = "V6_06_Toren"
			tank.mesh = _toren_mesh()
			tank.position = spot
			tank.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			tank.visibility_range_end = TOREN_RANGE
			body.add_child(tank)
			var shape: BoxShape3D = BoxShape3D.new()
			shape.size = Vector3(1.8, 4.0, 1.8)
			var col: CollisionShape3D = CollisionShape3D.new()
			col.name = "V6_06_TorenCol"
			col.shape = shape
			col.position = spot + Vector3(0.0, 2.0, 0.0)
			body.add_child(col)
	_emit(holder, skirt_mesh(), skirts, SKIRT_RANGE)


# Dua warung per blok di sela pohon (lokal +-20 dari tengah sisi), plus pot tanaman.
static func _street_stalls(holder: Node3D, world_seed: int) -> void:
	var rng: RandomNumberGenerator = RandomNumberGenerator.new()
	rng.seed = world_seed + 606
	var stalls: Array = [[], [], []]
	var pots: Array[Transform3D] = []
	var body: StaticBody3D = StaticBody3D.new()
	body.name = "V6_06_StallBody"
	body.collision_layer = 1
	body.collision_mask = 0
	holder.add_child(body)
	var shape: BoxShape3D = BoxShape3D.new()
	shape.size = Vector3(2.2, 2.4, 1.1)
	for bx in range(BLOCK_COUNT):
		for bz in range(BLOCK_COUNT):
			var c: Vector3 = Vector3(BLOCK_START + bx * 80.0, WALK_Y, BLOCK_START + bz * 80.0)
			var first: int = rng.randi_range(0, 3)
			if Vector2(c.x, c.z).is_equal_approx(PARK_CENTER) or absf(c.x) + absf(c.z) > CORNER_CUT - 20.0:
				continue
			for k in range(2):
				var side: int = (first + k * 2) % 4
				var turn: Basis = Basis(Vector3.UP, side * PI * 0.5)
				var along: float = 20.0 if rng.randf() < 0.5 else -20.0
				var variant: int = rng.randi_range(0, 2)
				var at: Vector3 = c + turn * Vector3(along, 0.0, 29.6)
				if absf(at.x) + absf(at.z) > CORNER_CUT - 24.0:
					continue
				if maxf(absf(at.x), absf(at.z)) > 215.0 and float(Layout.get_road_info(at.x, at.z).get("factor", 0.0)) > 0.6:
					continue
				stalls[variant].append(Transform3D(turn, at))
				var col: CollisionShape3D = CollisionShape3D.new()
				col.shape = shape
				col.transform = Transform3D(turn, at + Vector3(0.0, 1.2, 0.0))
				body.add_child(col)
				for off: float in [-2.0, 2.0]:
					pots.append(Transform3D(turn, c + turn * Vector3(along + off, 0.0, 29.3)))
	for v in range(3):
		_emit(holder, _warung_mesh(v), stalls[v], PROP_RANGE)
	_emit(holder, _pot_mesh(), pots, PROP_RANGE)


static func _emit(holder: Node3D, mesh: Mesh, xforms: Array, view_range: float) -> void:
	var cells: Dictionary = {}
	for t: Transform3D in xforms:
		var key: Vector2i = Vector2i(floori(t.origin.x / CHUNK), floori(t.origin.z / CHUNK))
		if not cells.has(key):
			cells[key] = []
		cells[key].append(t)
	for key: Vector2i in cells:
		var list: Array = cells[key]
		var center: Vector3 = Vector3((key.x + 0.5) * CHUNK, GROUND_Y, (key.y + 0.5) * CHUNK)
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
		node.visibility_range_end = view_range + CHUNK * 0.75
		holder.add_child(node)
